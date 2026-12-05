import Foundation

/// One cloud cleanup, as Settings › Typr › Cloud cleanup shows it: what was heard, what the
/// provider made of it, how it ended, and how long it took.
nonisolated struct TyprCloudCleanupEntry: Codable, Equatable, Identifiable, Sendable {
    nonisolated enum Source: String, Codable, Sendable {
        /// The app's dictation, also when the keyboard asked the app to dictate.
        case app
        /// The keyboard's own dictation.
        case keyboard
    }

    nonisolated enum Outcome: Codable, Equatable, Sendable {
        /// The cleaned text went in.
        case applied
        /// The provider changed nothing.
        case unchanged
        /// `TranscriptCleanupGuard` turned the reply down; the text went in as heard.
        case rejected
        /// No reply within `TyprCloudCleaner.timeBudget`; the text went in as heard.
        case timedOut
        /// An error (network, HTTP status, a cut-off reply); the text went in as heard.
        case failed(String)
        /// Nothing was sent (no API key); the app's own cleanup ran instead.
        case skipped
    }

    var id = UUID()
    /// When the request went out.
    var date: Date
    var source: Source
    var provider: String
    var model: String
    /// The text sent to the provider.
    var heard: String
    /// The provider's reply, unwrapped; nil without one.
    var reply: String?
    var outcome: Outcome
    /// From the end of the recording until the text was ready without the cloud, when known.
    var readyMS: Int?
    /// How long the cloud cleanup took.
    var cloudMS: Int
    /// Why the text went in as heard (`TyprCloudCleanupReason`); nil when it was cleaned, and
    /// in entries logged before reasons were kept.
    var reason: String? = nil

    /// The text that went in (before the style's formatting).
    var result: String {
        switch outcome {
        case .applied: reply ?? heard
        default: heard
        }
    }

    /// The one line that says why nothing changed; nil when the cleaned text went in.
    var explanation: String? {
        switch outcome {
        case .applied: nil
        case .unchanged: reason ?? TyprCloudCleanupReason.identical
        case .rejected: reason ?? TyprCloudCleanupReason.guarded
        case .timedOut: reason ?? TyprCloudCleanupReason.timedOut(TyprCloudCleaner.timeBudget)
        case .failed(let detail): reason ?? detail
        case .skipped: reason
        }
    }
}

/// The reasons the log shows for a cleanup that left the text as heard.
nonisolated enum TyprCloudCleanupReason {
    static let identical = "The model returned identical text."
    /// A rejection logged before reasons were kept.
    static let guarded = "A guard turned the reply down."

    /// `TranscriptCleanupGuard.rejection`'s reason, such as "a number changed".
    static func transcriptGuard(_ rejection: String) -> String {
        "Transcript guard: \(rejection)."
    }

    /// `TyprKnownWords.missing`'s word.
    static func learnedWordGuard(_ word: String) -> String {
        "Learned-word guard: “\(word)” was changed."
    }

    static func timedOut(_ budget: Duration) -> String {
        let seconds = Double(budget.components.seconds) + Double(budget.components.attoseconds) / 1e18
        return "No reply within \(String(format: "%g", seconds)) s."
    }

    static func noAPIKey(_ provider: TyprCloudProvider) -> String {
        "Skipped: no \(provider.name) API key."
    }
}

/// The last cloud cleanups, newest first, in one JSON file in the App Group so the app shows
/// the keyboard's too. Kept only on this iPhone; written only while cloud cleanup is on.
/// Every failure (no Full Access, a full disk) drops the entry silently.
nonisolated final class TyprCloudCleanupLog: Sendable {
    static let limit = 20
    static let fileName = "TyprCloudCleanupLog.json"

    static let shared = TyprCloudCleanupLog(
        url: FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup)?
            .appendingPathComponent(fileName)
    )

    let url: URL?

    init(url: URL?) {
        self.url = url
    }

    /// Newest first.
    func entries() -> [TyprCloudCleanupEntry] {
        guard let url else { return [] }
        var result: [TyprCloudCleanupEntry] = []
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { url in
            result = Self.read(url)
        }
        return result
    }

    func append(_ entry: TyprCloudCleanupEntry) {
        update { Array(([entry] + $0).prefix(Self.limit)) }
    }

    func clear() {
        update { _ in [] }
    }

    private func update(_ change: ([TyprCloudCleanupEntry]) -> [TyprCloudCleanupEntry]) {
        guard let url else { return }
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &error) { url in
            let next = change(Self.read(url))
            if next.isEmpty {
                try? FileManager.default.removeItem(at: url)
            } else if let data = try? JSONEncoder().encode(next) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private static func read(_ url: URL) -> [TyprCloudCleanupEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TyprCloudCleanupEntry].self, from: data)) ?? []
    }
}

/// Which words a cleanup changed, for highlighting them.
nonisolated enum TyprWordDiff {
    nonisolated struct Word: Equatable, Sendable {
        var text: String
        var changed: Bool
    }

    /// `before`'s words with the removed or replaced ones marked, and `after`'s with the
    /// inserted or replacing ones marked.
    static func compare(_ before: String, _ after: String) -> (before: [Word], after: [Word]) {
        let old = words(before)
        let new = words(after)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        return (
            old.enumerated().map { Word(text: $0.element, changed: removed.contains($0.offset)) },
            new.enumerated().map { Word(text: $0.element, changed: inserted.contains($0.offset)) }
        )
    }

    /// How many words changed: the larger of the removed and the inserted.
    static func changedCount(_ before: String, _ after: String) -> Int {
        let (old, new) = compare(before, after)
        return max(old.filter(\.changed).count, new.filter(\.changed).count)
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
