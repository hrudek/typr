import UIKit

/// Typr: the text a swipe left on the joined Typr key rewrites, read through the host's
/// `KeyboardTextTarget`, and how it goes back in. A keyboard can't select all, so a field is
/// read in the windows the host shows around the cursor: step back to its start, return,
/// step forward to its end, return. Every step is checked against what the host showed
/// before it; when any doesn't add up, the rewrite falls back to the cursor's paragraph and
/// says so, and never passes part of a field off as all of it.
nonisolated enum TyprRewrite {
    /// The most text one rewrite sends: about 1,500 tokens, which a provider rewrites well
    /// inside `TyprRewriter.timeout`.
    static let maxCharacters = 6000
    /// The most cursor moves one pass of the reader makes (a host showing 10 characters at a
    /// time still reads 2,000).
    static let maxSteps = 200

    /// Why a field takes no rewrite, or nil when it does. Secure fields (passwords, never read
    /// by design), and fields whose text isn't prose: web addresses and searches, e-mail
    /// addresses, numbers and phone numbers, one-time codes, user names, card numbers and
    /// postcodes. Rewriting any of these could only break them.
    @MainActor static func refusal(
        isSecure: Bool?,
        keyboardType: UIKeyboardType?,
        textContentType: UITextContentType?
    ) -> String? {
        if isSecure == true { return Message.secureField }
        let notProse: Set<UIKeyboardType> = [
            .URL, .webSearch, .emailAddress, .numberPad, .phonePad, .namePhonePad,
            .decimalPad, .asciiCapableNumberPad, .numbersAndPunctuation,
        ]
        if let keyboardType, notProse.contains(keyboardType) { return Message.notProse }
        let codes: Set<UITextContentType> = [
            .password, .newPassword, .oneTimeCode, .username, .emailAddress, .URL,
            .telephoneNumber, .creditCardNumber, .postalCode,
        ]
        if let textContentType, codes.contains(textContentType) { return Message.notProse }
        return nil
    }

    /// The short lines the strip shows.
    enum Message {
        static var rewriting: String { String(localized: "Rewriting…") }
        static var cancel: String { String(localized: "Cancel") }
        static var undo: String { String(localized: "Undo") }
        static var undoRewrite: String { String(localized: "Undo rewrite") }
        static var failed: String { String(localized: "Couldn't rewrite") }
        static var wholeText: String { String(localized: "The whole text") }
        static var selection: String { String(localized: "The selection") }
        static var paragraphUnreadable: String { String(localized: "This paragraph only: the field can't be read whole") }
        static var paragraphTooLong: String { String(localized: "This paragraph only: the text is too long") }
        static var rewroteParagraph: String { String(localized: "Rewrote this paragraph only") }
        static var secureField: String { String(localized: "Password fields are never rewritten") }
        static var notProse: String { String(localized: "This field takes no rewrite") }
        static var nothing: String { String(localized: "Nothing to rewrite") }
        static var unreadable: String { String(localized: "Can't read this field; select the text to rewrite") }
        static var tooLong: String { String(localized: "Too long; select up to 6,000 characters") }
        static var changed: String { String(localized: "The text changed meanwhile; left as it was") }
        static var noKey: String { String(localized: "Add an API key in Typr › Cloud cleanup") }
        static var timedOut: String { String(localized: "No answer in 25 seconds; left as it was") }
        static var noAnswer: String { String(localized: "No answer from the provider; left as it was") }
        static var rejected: String { String(localized: "The reply changed facts; left as it was") }
        static var partial: String { String(localized: "Stopped partway; check the text") }
        static var undoFailed: String { String(localized: "Can't undo: the text has changed") }
        static var unchanged: String { String(localized: "It already reads well; nothing changed") }
        static var rewriteAction: String { String(localized: "Rewrite text") }
    }

    /// What gets rewritten.
    struct Scope: Equatable {
        enum Kind: Equatable {
            case selection
            case field
            /// The cursor's paragraph, because the field couldn't be read whole (`reason`).
            case paragraph(reason: String)
        }

        var kind: Kind
        var text: String
        /// The host's view around the cursor when it was read; replacing checks it is still so.
        var context: Context
        /// UTF-16 moves from the cursor to the scope's end, in the host's windows (none for a
        /// selection, which is replaced where it is).
        var toEnd: [Int]
        /// UTF-16 units from the scope's end back to where the cursor was.
        var cursorFromEnd: Int { toEnd.reduce(0, +) }
    }

    enum Read: Equatable {
        case scope(Scope)
        case refused(String)
    }

    /// What the host shows around the cursor.
    struct Context: Equatable {
        var before: String
        /// nil: the host shows nothing after the cursor, not even that there is nothing.
        var after: String?
        var selected: String?

        @MainActor init(_ target: KeyboardTextTarget) {
            before = target.documentContextBeforeInput ?? ""
            after = target.documentContextAfterInput
            selected = target.selectedText.flatMap { $0.isEmpty ? nil : $0 }
        }

        init(before: String, after: String?, selected: String? = nil) {
            self.before = before
            self.after = after
            self.selected = selected
        }
    }

    /// How long the reader waits for the host to report a cursor move: a proxy can answer a
    /// move a run-loop turn or more later. A move that changes nothing in that time is a field
    /// that can't be read.
    static let settleTimeout: Duration = .milliseconds(300)
    static let settlePoll: Duration = .milliseconds(8)
}

/// Reads a scope and moves the cursor back where it was.
@MainActor
struct TyprRewriteReader {
    let target: KeyboardTextTarget
    var maxCharacters = TyprRewrite.maxCharacters
    var maxSteps = TyprRewrite.maxSteps
    var settleTimeout = TyprRewrite.settleTimeout

    private typealias Context = TyprRewrite.Context

    /// One direction's walk: the text passed and each move's UTF-16 length.
    private struct Walk {
        var text = ""
        var steps: [Int] = []
        var reachedEdge = false
        var failure: String?
    }

    func read() async -> TyprRewrite.Read {
        let start = Context(target)
        if let selected = start.selected {
            guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .refused(TyprRewrite.Message.nothing) }
            guard selected.count <= maxCharacters else { return .refused(TyprRewrite.Message.tooLong) }
            return .scope(.init(kind: .selection, text: selected, context: start, toEnd: []))
        }
        let back = await walk(from: start, forward: false, budget: maxCharacters)
        guard await returned(to: start, undoing: back.steps, forward: false) else { return .refused(TyprRewrite.Message.changed) }
        var ahead = Walk()
        if back.failure == nil {
            ahead = await walk(from: start, forward: true, budget: maxCharacters - back.text.count)
            guard await returned(to: start, undoing: ahead.steps, forward: true) else { return .refused(TyprRewrite.Message.changed) }
        }
        if back.failure == nil, ahead.failure == nil {
            let text = back.text + ahead.text
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .refused(TyprRewrite.Message.nothing) }
            return .scope(.init(kind: .field, text: text, context: start, toEnd: ahead.steps))
        }
        // The cursor's paragraph, from what was read (at least the host's first windows).
        let reason = back.failure ?? ahead.failure ?? TyprRewrite.Message.unreadable
        let known = back.failure == nil ? back : Walk(text: start.before, reachedEdge: false)
        guard let after = start.after else { return .refused(TyprRewrite.Message.unreadable) }
        let knownAfter = ahead.failure == nil && back.failure == nil ? ahead : Walk(text: after, reachedEdge: after.isEmpty)
        let head = known.text.lastIndex(of: "\n").map { String(known.text[known.text.index(after: $0)...]) }
            ?? (known.reachedEdge ? known.text : nil)
        let tail = knownAfter.text.firstIndex(of: "\n").map { String(knownAfter.text[..<$0]) }
            ?? (knownAfter.reachedEdge ? knownAfter.text : nil)
        guard let head, let tail, tail.utf16.count <= after.utf16.count else {
            return .refused(TyprRewrite.Message.unreadable)
        }
        let paragraph = head + tail
        guard !paragraph.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .refused(TyprRewrite.Message.nothing) }
        guard paragraph.count <= maxCharacters else { return .refused(TyprRewrite.Message.tooLong) }
        let toEnd = tail.isEmpty ? [] : [tail.utf16.count]
        return .scope(.init(kind: .paragraph(reason: reason), text: paragraph, context: start, toEnd: toEnd))
    }

    /// Steps the cursor through the host's windows until the field's edge, the budget or a
    /// window that doesn't add up.
    private func walk(from start: Context, forward: Bool, budget: Int) async -> Walk {
        var walk = Walk()
        var context = start
        while true {
            guard let shown = forward ? context.after : context.before else {
                walk.failure = TyprRewrite.Message.paragraphUnreadable
                return walk
            }
            if shown.isEmpty {
                walk.reachedEdge = true
                return walk
            }
            guard walk.text.count + shown.count <= budget else {
                walk.failure = TyprRewrite.Message.paragraphTooLong
                return walk
            }
            guard walk.steps.count < maxSteps, !Task.isCancelled,
                  let next = await move(forward ? shown.utf16.count : -shown.utf16.count, from: context) else {
                walk.failure = TyprRewrite.Message.paragraphUnreadable
                return walk
            }
            walk.steps.append(shown.utf16.count)
            walk.text = forward ? walk.text + shown : shown + walk.text
            // What the cursor passed must now be on its other side.
            let other = forward ? next.before : (next.after ?? "")
            let consistent = forward
                ? other.hasSuffix(shown) || (!other.isEmpty && shown.hasSuffix(other))
                : other.hasPrefix(shown) || (!other.isEmpty && shown.hasPrefix(other))
            guard consistent else {
                walk.failure = TyprRewrite.Message.paragraphUnreadable
                return walk
            }
            context = next
        }
    }

    /// Replays `steps` the other way; true when the host shows what it did at `start`.
    private func returned(to start: Context, undoing steps: [Int], forward: Bool) async -> Bool {
        var context = Context(target)
        for step in steps.reversed() {
            guard let next = await move(forward ? -step : step, from: context) else { return false }
            context = next
        }
        return context == start
    }

    /// Moves the cursor and waits for the host to show the move; nil when it never does.
    func move(_ offset: Int, from context: TyprRewrite.Context) async -> TyprRewrite.Context? {
        target.adjustTextPosition(byCharacterOffset: offset)
        let deadline = ContinuousClock.now + settleTimeout
        while true {
            let now = Context(target)
            if now != context { return now }
            if ContinuousClock.now >= deadline { return nil }
            // Not cancellable: a cancelled rewrite still waits for its moves home.
            await Task.detached { try? await Task.sleep(for: TyprRewrite.settlePoll) }.value
        }
    }
}

/// What Undo rewrite needs: the text before and after, and where the cursor was.
struct TyprRewriteUndo: Equatable {
    let original: String
    let rewritten: String
    /// UTF-16 units from the original's end back to the cursor.
    let cursorFromEnd: Int
    /// What the host showed after the rewritten text once it went in.
    let after: String?
}

/// The spans a rewrite changed, word by word, so only those are deleted and typed: a host
/// takes each `deleteBackward` as an edit of its own (3 to 12 ms each in UIKit's text views),
/// which made a whole-field delete of 6,000 characters take over 20 s.
nonisolated enum TyprRewriteDiff {
    /// `old`'s characters `start..<end` become `insert`.
    struct Hunk: Equatable {
        var start: Int
        var end: Int
        var insert: String
    }

    /// Changes closer than this many characters become one, saving the cursor moves between.
    static let mergeGap = 6

    /// The hunks, in order, that turn `old` into `new`.
    static func hunks(from old: String, to new: String) -> [Hunk] {
        let a = tokens(old)
        let b = tokens(new)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in b.difference(from: a) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        let characters = Array(old)
        var hunks: [Hunk] = []
        var i = 0, j = 0, at = 0
        while i < a.count || j < b.count {
            guard (i < a.count && removed.contains(i)) || (j < b.count && inserted.contains(j)) else {
                at += a[i].count
                i += 1
                j += 1
                continue
            }
            var hunk = Hunk(start: at, end: at, insert: "")
            while (i < a.count && removed.contains(i)) || (j < b.count && inserted.contains(j)) {
                if i < a.count, removed.contains(i) {
                    at += a[i].count
                    i += 1
                } else {
                    hunk.insert += b[j]
                    j += 1
                }
            }
            hunk.end = at
            if let last = hunks.last, hunk.start - last.end < mergeGap {
                hunk = Hunk(start: last.start, end: hunk.end, insert: last.insert + String(characters[last.end..<hunk.start]) + hunk.insert)
                hunks.removeLast()
            }
            hunks.append(hunk)
        }
        return hunks
    }

    /// Runs of letters and digits, and every other character on its own.
    static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var word = ""
        for character in text {
            if character.isLetter || character.isNumber {
                word.append(character)
            } else {
                if !word.isEmpty { tokens.append(word) }
                word = ""
                tokens.append(String(character))
            }
        }
        if !word.isEmpty { tokens.append(word) }
        return tokens
    }
}

/// Puts a rewrite in and takes it back out.
@MainActor
struct TyprRewriteEditor {
    let target: KeyboardTextTarget
    var reader: TyprRewriteReader { TyprRewriteReader(target: target) }

    enum Failure: Error, Equatable {
        /// The host no longer shows what it did when the scope was read; nothing changed.
        case changed
        /// A cursor move didn't take after part of the text was replaced.
        case partial
    }

    /// Replaces the scope with `rewritten`, cursor after it, when the host still shows what
    /// it showed when the scope was read.
    func replace(_ scope: TyprRewrite.Scope, with rewritten: String) async -> Result<TyprRewriteUndo, Failure> {
        var context = TyprRewrite.Context(target)
        guard context == scope.context else { return .failure(.changed) }
        if scope.kind == .selection {
            target.insertText(rewritten)
        } else {
            for step in scope.toEnd {
                guard let next = await reader.move(step, from: context) else { return .failure(.changed) }
                context = next
            }
            guard await transform(scope.text, into: rewritten, endingAt: rewritten.utf16.count) else { return .failure(.partial) }
        }
        return .success(TyprRewriteUndo(
            original: scope.text,
            rewritten: rewritten,
            cursorFromEnd: scope.cursorFromEnd,
            after: target.documentContextAfterInput
        ))
    }

    /// Puts the original back and the cursor where it was; false when the rewritten text
    /// isn't right before the cursor any more, or a move didn't take.
    func undo(_ undo: TyprRewriteUndo) async -> Bool {
        let before = target.documentContextBeforeInput ?? ""
        let after = target.documentContextAfterInput
        let atEnd = before.hasSuffix(undo.rewritten) || (!before.isEmpty && undo.rewritten.hasSuffix(before))
        let shown = after ?? "", was = undo.after ?? ""
        // Either may be cut short by the host's window.
        let sameAfter = shown == was || (!shown.isEmpty && !was.isEmpty && (shown.hasPrefix(was) || was.hasPrefix(shown)))
        guard atEnd, sameAfter, target.selectedText?.isEmpty ?? true else { return false }
        return await transform(undo.rewritten, into: undo.original, endingAt: undo.original.utf16.count - undo.cursorFromEnd)
    }

    /// With the cursor at the end of `old`, edits only its changed spans into `new`, last
    /// first, and leaves the cursor `end` UTF-16 units into `new`.
    private func transform(_ old: String, into new: String, endingAt end: Int) async -> Bool {
        var offsets = [0]
        for character in old { offsets.append(offsets[offsets.count - 1] + character.utf16.count) }
        var position = offsets[offsets.count - 1]
        for hunk in TyprRewriteDiff.hunks(from: old, to: new).reversed() {
            guard await walk(by: offsets[hunk.end] - position) else { return false }
            for _ in hunk.start..<hunk.end { target.deleteBackward() }
            target.insertText(hunk.insert)
            position = offsets[hunk.start] + hunk.insert.utf16.count
        }
        return await walk(by: end - position)
    }

    /// Moves the cursor in steps no longer than the text the host shows that way.
    private func walk(by offset: Int) async -> Bool {
        var remaining = offset
        var context = TyprRewrite.Context(target)
        while remaining != 0 {
            let shown = remaining < 0 ? context.before.utf16.count : (context.after ?? "").utf16.count
            let step = remaining < 0 ? -min(-remaining, max(1, shown)) : min(remaining, max(1, shown))
            guard let next = await reader.move(step, from: context) else { return false }
            remaining -= step
            context = next
        }
        return true
    }
}
