import Foundation
import Synchronization

/// The words the person taught Hex to spell their way, for the cloud cleanup: it lists the ones
/// a dictation contains so the model keeps them, and rejects a reply that changed one anyway
/// ("Rakazo" must not become "Rakudo"). Only the words themselves are read and sent.
nonisolated enum TyprKnownWords {
    /// At most this many words, and this many bytes of them, go into one request.
    static let maxWords = 50
    static let maxBytes = 1024
    /// `TypingJournal.fileName`, which is main-actor isolated.
    static let journalFileName = "typing-journal.json"

    /// Every stored word as a lookup, rebuilt only when a store changed since the last call:
    /// `stored(defaults:)`, then the meant words of learned dictation fixes (`journal`).
    static func current(
        defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup),
        journal: URL? = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup)?
            .appendingPathComponent(journalFileName)
    ) -> Index {
        guard let defaults else { return Index([]) }
        let stores = StoreVersion(defaults: defaults)
        let journalVersion = JournalVersion(url: journal, settings: TypingJournalSettings(defaults: defaults))
        return cache.withLock { state in
            if let cached = state, cached.stores == stores, cached.journal == journalVersion {
                return cached.index
            }
            let fixes = state.flatMap { $0.journal == journalVersion ? $0.fixWords : nil }
                ?? correctionWords(journal: journal, settings: TypingJournalSettings(defaults: defaults))
            let index = Index(stores.words + fixes)
            state = Cache(stores: stores, journal: journalVersion, fixWords: fixes, index: index)
            return index
        }
    }

    /// Custom vocabulary while it is on, then the words autocorrect learned to leave alone
    /// (`LearnedWordsStore`: the shared list and every language's own), newest first.
    static func stored(defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup)) -> [String] {
        guard let defaults else { return [] }
        return StoreVersion(defaults: defaults).words
    }

    /// The meant spellings of the learned dictation fixes Hex applies (every language's,
    /// without the ones switched off in Typing insights), newest first; empty while Learn how
    /// I type is off.
    static func correctionWords(journal: URL?, settings: TypingJournalSettings) -> [String] {
        guard settings.isEnabled, let journal, let data = try? Data(contentsOf: journal),
              let snapshot = try? JSONDecoder().decode(TypingJournalSnapshot.self, from: data) else { return [] }
        let fixes = settings.learnsPerLanguage
            ? snapshot.learnedDictationFixesByLanguage()
            : snapshot.learnedDictationFixes
        let disabled = settings.disabledDictationFixes
        return fixes.filter { !disabled.contains($0.id) }.map(\.meant).reversed()
    }

    /// The known words `text` contains as whole words, ignoring case, spelled as in `text`:
    /// each once, in the order given, at most `maxWords` and `maxBytes` of them.
    static func relevant(_ words: [String], in text: String) -> [String] {
        Index(words).relevant(in: text)
    }

    /// The prompt line that lists `words`, or nil without any.
    static func promptLine(_ words: [String]) -> String? {
        words.isEmpty ? nil : "Known words, keep these spellings exactly: " + words.joined(separator: ", ")
    }

    /// The first of `words` (all in the transcript) that `cleaned` no longer contains as a whole
    /// word, ignoring case, or nil when it kept every one.
    static func missing(_ words: [String], in cleaned: String) -> String? {
        let keys = tokens(in: cleaned).map(\.key)
        return words.first { word in
            let wordKeys = tokens(in: word).map(\.key)
            return !wordKeys.isEmpty && firstMatch(wordKeys, in: keys) == nil
        }
    }

    /// Known words by their first token, so a dictation is matched in the time of its own
    /// words, not of every stored one.
    nonisolated struct Index: Sendable {
        private struct Entry: Sendable {
            /// The word's place in the list it came from; the earliest of equal words wins.
            var rank: Int
            var keys: [String]
        }

        private var byFirstKey: [String: [Entry]] = [:]

        init(_ words: [String]) {
            var seen = Set<[String]>()
            for (rank, word) in words.enumerated() {
                let keys = TyprKnownWords.tokens(in: word).map(\.key)
                guard let first = keys.first, seen.insert(keys).inserted else { continue }
                byFirstKey[first, default: []].append(Entry(rank: rank, keys: keys))
            }
        }

        /// `TyprKnownWords.relevant(_:in:)` for the indexed words.
        func relevant(in text: String) -> [String] {
            guard !byFirstKey.isEmpty else { return [] }
            let heard = TyprKnownWords.tokens(in: text)
            let keys = heard.map(\.key)
            var firstPlace: [Int: Range<String.Index>] = [:]
            for (start, key) in keys.enumerated() {
                guard let entries = byFirstKey[key] else { continue }
                for entry in entries where firstPlace[entry.rank] == nil {
                    let end = start + entry.keys.count
                    guard end <= keys.count, keys[start..<end].elementsEqual(entry.keys) else { continue }
                    firstPlace[entry.rank] = heard[start].range.lowerBound..<heard[end - 1].range.upperBound
                }
            }
            var result: [String] = []
            var bytes = 0
            for rank in firstPlace.keys.sorted() {
                let spelling = String(text[firstPlace[rank]!])
                let cost = spelling.utf8.count + (result.isEmpty ? 0 : 2)
                guard bytes + cost <= TyprKnownWords.maxBytes else { continue }
                result.append(spelling)
                bytes += cost
                if result.count == TyprKnownWords.maxWords { break }
            }
            return result
        }
    }

    // MARK: Cache

    private struct Cache: Sendable {
        var stores: StoreVersion
        var journal: JournalVersion
        var fixWords: [String]
        var index: Index
    }

    private static let cache = Mutex<Cache?>(nil)

    /// The vocabulary and learned-word lists as stored, compared cheaply (the lists as raw data).
    private struct StoreVersion: Equatable, Sendable {
        var vocabulary: [String]
        /// `LearnedWordsStore`'s keys, the shared list first, and their JSON.
        var learnedKeys: [String] = []
        var learnedData: [Data] = []

        init(defaults: UserDefaults) {
            vocabulary = CustomVocabularySettings(defaults: defaults).activeTerms
            let scoped = defaults.dictionaryRepresentation().keys
                .filter { LearnedWordsStore.isScopedKey($0) }.sorted()
            for key in [LearnedWordsStore.defaultsKey] + scoped {
                guard let data = defaults.data(forKey: key) else { continue }
                learnedKeys.append(key)
                learnedData.append(data)
            }
        }

        var words: [String] {
            var words = Array(vocabulary.reversed())
            for data in learnedData {
                guard let learned = try? JSONDecoder().decode([String].self, from: data) else { continue }
                words += learned.reversed()
            }
            return words
        }
    }

    /// What decides the learned dictation fixes, without reading the journal itself: its
    /// settings and the file's size and modification date.
    private struct JournalVersion: Equatable, Sendable {
        var url: URL?
        var isEnabled: Bool
        var learnsPerLanguage: Bool
        var disabled: Set<String>
        var size: Int?
        var modified: Date?

        init(url: URL?, settings: TypingJournalSettings) {
            self.url = url
            isEnabled = settings.isEnabled
            learnsPerLanguage = settings.learnsPerLanguage
            disabled = settings.disabledDictationFixes
            let attributes = isEnabled ? url.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) } : nil
            size = (attributes?[.size] as? NSNumber)?.intValue
            modified = attributes?[.modificationDate] as? Date
        }
    }

    // MARK: Tokens

    /// Runs of letters and digits, so "Rakazo-Repository" holds "Rakazo".
    fileprivate static func tokens(in text: String) -> [(key: String, range: Range<String.Index>)] {
        var result: [(key: String, range: Range<String.Index>)] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character.isLetter || character.isNumber {
                if start == nil { start = index }
            } else if let begin = start {
                result.append((key: text[begin..<index].lowercased(), range: begin..<index))
                start = nil
            }
            index = text.index(after: index)
        }
        if let begin = start {
            result.append((key: text[begin...].lowercased(), range: begin..<text.endIndex))
        }
        return result
    }

    private static func firstMatch(_ needle: [String], in haystack: [String]) -> Int? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        return (0...(haystack.count - needle.count)).first { start in
            haystack[start..<(start + needle.count)].elementsEqual(needle)
        }
    }
}
