import Foundation

/// The words the person taught Hex to spell their way, for the cloud cleanup: it lists the ones
/// a dictation contains so the model keeps them, and rejects a reply that changed one anyway
/// ("Rakazo" must not become "Rakudo"). Only the words themselves are read and sent.
nonisolated enum TyprKnownWords {
    /// At most this many words, and this many bytes of them, go into one request.
    static let maxWords = 50
    static let maxBytes = 1024

    /// Custom vocabulary while it is on, then the words autocorrect learned to leave alone
    /// (`LearnedWordsStore`: the shared list and every language's own), newest first.
    static func stored(defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup)) -> [String] {
        guard let defaults else { return [] }
        var words = Array(CustomVocabularySettings(defaults: defaults).activeTerms.reversed())
        let scoped = defaults.dictionaryRepresentation().keys
            .filter { LearnedWordsStore.isScopedKey($0) }.sorted()
        for key in [LearnedWordsStore.defaultsKey] + scoped {
            guard let data = defaults.data(forKey: key),
                  let learned = try? JSONDecoder().decode([String].self, from: data) else { continue }
            words += learned.reversed()
        }
        return words
    }

    /// The known words `text` contains as whole words, ignoring case, spelled as in `text`:
    /// each once, in the order given, at most `maxWords` and `maxBytes` of them.
    static func relevant(_ words: [String], in text: String) -> [String] {
        let heard = tokens(in: text)
        let keys = heard.map(\.key)
        var seen = Set<[String]>()
        var result: [String] = []
        var bytes = 0
        for word in words {
            let wordKeys = tokens(in: word).map(\.key)
            guard !wordKeys.isEmpty, seen.insert(wordKeys).inserted,
                  let start = firstMatch(wordKeys, in: keys) else { continue }
            let range = heard[start].range.lowerBound..<heard[start + wordKeys.count - 1].range.upperBound
            let spelling = String(text[range])
            let cost = spelling.utf8.count + (result.isEmpty ? 0 : 2)
            guard bytes + cost <= maxBytes else { continue }
            result.append(spelling)
            bytes += cost
            if result.count == maxWords { break }
        }
        return result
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

    /// Runs of letters and digits, so "Rakazo-Repository" holds "Rakazo".
    private static func tokens(in text: String) -> [(key: String, range: Range<String.Index>)] {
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
