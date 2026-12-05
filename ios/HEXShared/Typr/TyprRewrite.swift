import os
import UIKit

/// Typr: the text Rewrite with AI (the Hex key's menu) rewrites, read through the host's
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
        static var cursorMoved: String { String(localized: "The cursor moved meanwhile; left as it was") }
        static var cursorLost: String { String(localized: "Couldn't move the cursor in this app; left as it was") }
        static var cancelled: String { String(localized: "Cancelled; left as it was") }
        static var noKey: String { String(localized: "Add an API key in Typr › Cloud cleanup") }
        static var timedOut: String { String(localized: "No answer in 25 seconds; left as it was") }
        /// The provider's own reason ("HTTP 401: invalid x-api-key"), cut to fit the strip.
        static func providerError(_ detail: String) -> String {
            let short = detail.count > 90 ? String(detail.prefix(89)) + "…" : detail
            return String(localized: "Left as it was: \(short)")
        }
        static var restored: String { String(localized: "The text moved while it went in; put back as it was") }
        static var partial: String { String(localized: "The text moved while it went in; check it") }
        static var undoFailed: String { String(localized: "Can't undo here: the text has changed") }
        static var copyOriginal: String { String(localized: "Copy original") }
        static var copied: String { String(localized: "The original is on the clipboard") }
        static var puttingIn: String { String(localized: "Putting it in; keys wait a moment") }
        static var undoing: String { String(localized: "Undoing rewrite…") }
        static var unchanged: String { String(localized: "It already reads well; nothing changed") }
        static var rewriteAction: String { String(localized: "Rewrite text") }
        /// The Hex key menu's row.
        static var menuRow: String { String(localized: "Rewrite with AI") }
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
        /// UTF-16 units from the scope's end back to where the cursor was.
        var cursorFromEnd: Int
    }

    enum Read: Equatable {
        case scope(Scope)
        case refused(String)
    }

    /// What the host shows around the cursor.
    struct Context: Equatable {
        var before: String
        /// nil: the host shows nothing after the cursor. Proxies say so at the end of the
        /// text, and some hosts everywhere (`TyprRewriteReader.atEnd` tells them apart).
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

        /// Nothing after the cursor and an unknown nothing read the same, as upstream reads them.
        static func == (lhs: Context, rhs: Context) -> Bool {
            lhs.before == rhs.before && (lhs.after ?? "") == (rhs.after ?? "") && lhs.selected == rhs.selected
        }
    }

    /// How long a cursor step waits for the host to show it: a proxy can answer a move a
    /// run-loop turn later, and a busy host 300 ms or more. A move that changes nothing in that
    /// time is a field that can't be read.
    static let settleTimeout: Duration = .seconds(1)
    /// How long the check for the end of the text waits for its step forward: there a move
    /// that never shows is the usual answer, so it doesn't wait out a slow host.
    static let endProbeTimeout: Duration = .milliseconds(300)
    static let settlePoll: Duration = .milliseconds(8)

    /// What lies past an end of the text a window is checked against: unknown text, nothing
    /// (the field's edge), or a line break or the field's edge (a paragraph's).
    enum Edge {
        case open
        case field
        case paragraph
    }

    /// Whether the window the host shows before the cursor agrees with `text`, the text known
    /// to end there: the shorter ends the other, and a longer window shows what lies past
    /// `edge`. An empty window agrees only with no text.
    static func agrees(before window: String, with text: some StringProtocol, edge: Edge) -> Bool {
        guard !window.isEmpty else { return text.isEmpty }
        if text.hasSuffix(window) { return true }
        switch edge {
        case .open: return window.hasSuffix(text)
        case .field: return false
        case .paragraph: return window.hasSuffix("\n" + String(text))
        }
    }

    /// `agrees(before:with:edge:)` after the cursor: the shorter starts the other.
    static func agrees(after window: String?, with text: some StringProtocol, edge: Edge) -> Bool {
        guard let window, !window.isEmpty else { return text.isEmpty }
        if text.hasPrefix(window) { return true }
        switch edge {
        case .open: return window.hasPrefix(text)
        case .field: return false
        case .paragraph: return window.hasPrefix(String(text) + "\n")
        }
    }

    /// Whether the host's windows read as `text` around a cursor somewhere in it (a selection
    /// counts as text after the cursor), with `start` and `end` past its ends: a check that
    /// failed with these lost the cursor, not the text.
    static func showsSomewhere(_ context: Context, in text: String, start: Edge, end: Edge) -> Bool {
        let after = context.selected.map { $0 + (context.after ?? "") } ?? context.after
        guard !context.before.isEmpty || !(after ?? "").isEmpty else { return false }
        var position = text.startIndex
        while true {
            if agrees(before: context.before, with: text[..<position], edge: start),
               agrees(after: after, with: text[position...], edge: end) { return true }
            guard position < text.endIndex else { return false }
            position = text.index(after: position)
        }
    }

    private static let log = Logger(subsystem: "anomaly.hex.mobile.keyboard", category: "typr-rewrite")

    /// Records in the system log (Console, category "typr-rewrite") which check stopped a
    /// rewrite and what it concluded, with the scope's kind and lengths and the lengths of the
    /// host's windows; never any text.
    static func logFailure(_ check: String, verdict: String, kind: String, length: Int, cursorFromEnd: Int, shown: Context) {
        let after = shown.after.map { String($0.utf16.count) } ?? "nil"
        let line = "rewrite stopped: check=\(check) verdict=\(verdict) kind=\(kind) length=\(length) "
            + "cursorFromEnd=\(cursorFromEnd) shownBefore=\(shown.before.utf16.count) shownAfter=\(after) "
            + "shownSelected=\(shown.selected?.utf16.count ?? 0)"
        log.notice("\(line, privacy: .public)")
    }
}

extension TyprRewrite.Scope.Kind {
    /// The kind's name in the log.
    var logName: String {
        switch self {
        case .selection: "selection"
        case .field: "field"
        case .paragraph: "paragraph"
        }
    }
}

/// Reads a scope and moves the cursor back where it was.
@MainActor
struct TyprRewriteReader {
    let target: KeyboardTextTarget
    private typealias Context = TyprRewrite.Context

    /// One direction's walk: the text passed and each move's UTF-16 length.
    private struct Walk {
        var text = ""
        var steps: [Int] = []
        var reachedEdge = false
        var failure: String?
    }

    func read() async -> TyprRewrite.Read {
        var start = Context(target)
        if start.after == nil, start.selected == nil, await atEnd(start) { start.after = "" }
        if let selected = start.selected {
            guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .refused(TyprRewrite.Message.nothing) }
            guard selected.count <= TyprRewrite.maxCharacters else { return .refused(TyprRewrite.Message.tooLong) }
            return .scope(.init(kind: .selection, text: selected, context: start, cursorFromEnd: 0))
        }
        let back = await walk(from: start, forward: false, budget: TyprRewrite.maxCharacters)
        let endKnown = start.after?.isEmpty == true
        if let lost = await returned(
            to: start, undoing: back.steps, forward: false,
            read: (before: back.text, after: ""), edges: (start: back.reachedEdge, end: endKnown)
        ) {
            return .refused(lost)
        }
        var ahead = Walk()
        if back.failure == nil {
            ahead = await walk(from: start, forward: true, budget: TyprRewrite.maxCharacters - back.text.count)
            if let lost = await returned(
                to: start, undoing: ahead.steps, forward: true,
                read: (before: back.text, after: ahead.text), edges: (start: back.reachedEdge, end: ahead.reachedEdge)
            ) {
                return .refused(lost)
            }
        }
        if back.failure == nil, ahead.failure == nil {
            let text = back.text + ahead.text
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .refused(TyprRewrite.Message.nothing) }
            return .scope(.init(kind: .field, text: text, context: start, cursorFromEnd: ahead.text.utf16.count))
        }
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
        guard paragraph.count <= TyprRewrite.maxCharacters else { return .refused(TyprRewrite.Message.tooLong) }
        return .scope(.init(kind: .paragraph(reason: reason), text: paragraph, context: start, cursorFromEnd: tail.utf16.count))
    }

    /// Steps the cursor through the host's windows until the field's edge, the budget or a
    /// window that doesn't add up.
    private func walk(from start: Context, forward: Bool, budget: Int) async -> Walk {
        var walk = Walk()
        var context = start
        while true {
            guard let shown = forward ? context.after : context.before else {
                if await atEnd(context) { walk.reachedEdge = true } else { walk.failure = TyprRewrite.Message.paragraphUnreadable }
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
            guard walk.steps.count < TyprRewrite.maxSteps, !Task.isCancelled,
                  let next = await move(forward ? shown.utf16.count : -shown.utf16.count, from: context) else {
                walk.failure = TyprRewrite.Message.paragraphUnreadable
                return walk
            }
            walk.steps.append(shown.utf16.count)
            walk.text = forward ? walk.text + shown : shown + walk.text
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

    /// Replays `steps` the other way and, when the host showed every one, waits for it to show
    /// what it did at `start` through windows of any width; a step that never showed fails, as
    /// repeating text can match at a wrong spot. Nil when it's back; else the strip's reason:
    /// the cursor is lost while the host still shows the text read (`read`, or `start`'s
    /// windows where longer, reaching the field's `edges` where the walks did) around it, and
    /// otherwise the text changed.
    private func returned(
        to start: Context,
        undoing steps: [Int],
        forward: Bool,
        read: (before: String, after: String),
        edges: (start: Bool, end: Bool)
    ) async -> String? {
        var context = Context(target)
        var replayed = true
        for step in steps.reversed() {
            guard let next = await move(forward ? -step : step, from: context) else {
                replayed = false
                break
            }
            context = next
        }
        let deadline = ContinuousClock.now + TyprRewrite.settleTimeout
        while replayed {
            if Self.agrees(Context(target), start) { return nil }
            if ContinuousClock.now >= deadline { break }
            await Task.detached { try? await Task.sleep(for: TyprRewrite.settlePoll) }.value
        }
        let now = Context(target)
        let startAfter = start.after ?? ""
        let before = read.before.utf16.count > start.before.utf16.count ? read.before : start.before
        let after = read.after.utf16.count > startAfter.utf16.count ? read.after : startAfter
        let cursor = TyprRewrite.showsSomewhere(
            now, in: before + after, start: edges.start ? .field : .open, end: edges.end ? .field : .open
        )
        TyprRewrite.logFailure(
            forward ? "readReturnAhead" : "readReturnBack", verdict: cursor ? "cursorLost" : "changed", kind: "read",
            length: before.utf16.count + after.utf16.count, cursorFromEnd: after.utf16.count, shown: now
        )
        return cursor ? TyprRewrite.Message.cursorLost : TyprRewrite.Message.changed
    }

    /// Whether `now` shows what `start` did around the cursor, maybe through narrower or wider
    /// windows; a side that showed nothing must still show nothing.
    private static func agrees(_ now: Context, _ start: Context) -> Bool {
        let after = start.after ?? ""
        return now.selected == start.selected
            && TyprRewrite.agrees(before: now.before, with: start.before, edge: start.before.isEmpty ? .field : .open)
            && TyprRewrite.agrees(after: now.after, with: after, edge: after.isEmpty ? .field : .open)
    }

    /// Whether a host that shows nothing after the cursor has nothing there: a step forward
    /// doesn't move it (and one that does is taken back).
    private func atEnd(_ context: Context) async -> Bool {
        guard let moved = await move(1, from: context, within: TyprRewrite.endProbeTimeout) else { return true }
        _ = await move(-1, from: moved)
        return false
    }

    /// Moves the cursor and waits for the host to show the move; nil when it never does.
    func move(
        _ offset: Int,
        from context: TyprRewrite.Context,
        within timeout: Duration = TyprRewrite.settleTimeout
    ) async -> TyprRewrite.Context? {
        target.adjustTextPosition(byCharacterOffset: offset)
        let deadline = ContinuousClock.now + timeout
        while true {
            let now = Context(target)
            if now != context { return now }
            if ContinuousClock.now >= deadline { return nil }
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

/// Puts a rewrite in and takes it back out, one checked step at a time: before every delete
/// and after every edit and move, the host must show around the cursor what the editor expects
/// there, or it stops. A proxy answers moves and edits asynchronously, so each check waits for it.
@MainActor
struct TyprRewriteEditor {
    let target: KeyboardTextTarget
    /// How long an edit may take to show: a host lays out each one.
    static let editSettleTimeout: Duration = .seconds(1)

    enum Outcome: Equatable {
        case done(TyprRewriteUndo)
        /// Nothing changed: the host shows other text around the cursor than was read.
        case changed
        /// Nothing changed: the host shows the text that was read, but the cursor (or the
        /// selection) isn't where it was.
        case cursorMoved
        /// Nothing changed: the host didn't follow a cursor step to the first change.
        case cursorLost
        /// A step didn't check out partway, and the original went back in.
        case restored
        /// A step didn't check out, and the original couldn't be put back either.
        case partial
    }

    /// The scope's text as the editor expects the host to have it, and the cursor in it (UTF-16).
    private struct Model {
        var text: String
        var position: Int
    }

    /// Replaces the scope with `rewritten`, cursor after it, when the host still shows the
    /// scope's text around the cursor as it was read.
    func replace(_ scope: TyprRewrite.Scope, with rewritten: String) async -> Outcome {
        let cursor = scope.text.utf16.count - scope.cursorFromEnd
        guard await settled({ Self.stillShows($0, scope) }, within: TyprRewrite.settleTimeout) else {
            let read = scope.context.before + (scope.kind == .selection ? scope.text : "") + (scope.context.after ?? "")
            let now = TyprRewrite.Context(target)
            let edge = Self.edge(scope)
            let moved = (scope.kind != .selection && TyprRewrite.showsSomewhere(now, in: scope.text, start: edge, end: edge))
                || (scope.kind != .field && TyprRewrite.showsSomewhere(
                    now, in: read,
                    start: scope.context.before.isEmpty ? .field : .open,
                    end: (scope.context.after ?? "").isEmpty ? .field : .open))
            return failed(moved ? .cursorMoved : .changed, at: "beforeReplace", scope)
        }
        let done = TyprRewriteUndo(original: scope.text, rewritten: rewritten, cursorFromEnd: scope.cursorFromEnd)
        if scope.kind == .selection {
            target.insertText(rewritten)
            let inserted = Model(text: rewritten, position: rewritten.utf16.count)
            return await settled(inserted, within: Self.editSettleTimeout) ? .done(done) : failed(.partial, at: "insert", scope)
        }
        var model = Model(text: scope.text, position: cursor)
        if await transform(&model, into: rewritten, endingAt: rewritten.utf16.count) { return .done(done) }
        if model.text == scope.text {
            let edge = Self.edge(scope)
            let lost = TyprRewrite.showsSomewhere(TyprRewrite.Context(target), in: scope.text, start: edge, end: edge)
            return failed(lost ? .cursorLost : .changed, at: "firstStep", scope)
        }
        let restored = await transform(&model, into: scope.text, endingAt: cursor)
        return failed(restored ? .restored : .partial, at: "step", scope)
    }

    /// Logs `outcome` and returns it.
    private func failed(_ outcome: Outcome, at check: String, _ scope: TyprRewrite.Scope) -> Outcome {
        TyprRewrite.logFailure(
            check, verdict: "\(outcome)", kind: scope.kind.logName, length: scope.text.utf16.count,
            cursorFromEnd: scope.cursorFromEnd, shown: TyprRewrite.Context(target)
        )
        return outcome
    }

    /// Whether the host still shows the scope around the cursor as it was read, through
    /// windows as wide as it likes: the selection itself, or the scope's text either side of
    /// the cursor, with only what may lie past its edges beyond.
    private static func stillShows(_ context: TyprRewrite.Context, _ scope: TyprRewrite.Scope) -> Bool {
        if scope.kind == .selection {
            let before = scope.context.before
            let after = scope.context.after ?? ""
            return context.selected == scope.text
                && TyprRewrite.agrees(before: context.before, with: before, edge: before.isEmpty ? .field : .open)
                && TyprRewrite.agrees(after: context.after, with: after, edge: after.isEmpty ? .field : .open)
        }
        guard context.selected == nil else { return false }
        let text = scope.text as NSString
        let cursor = text.length - scope.cursorFromEnd
        let edge = edge(scope)
        return TyprRewrite.agrees(before: context.before, with: text.substring(to: cursor), edge: edge)
            && TyprRewrite.agrees(after: context.after, with: text.substring(from: cursor), edge: edge)
    }

    /// What lies past the scope's text: nothing for the field, a line break for a paragraph.
    private static func edge(_ scope: TyprRewrite.Scope) -> TyprRewrite.Edge {
        switch scope.kind {
        case .field: .field
        case .paragraph: .paragraph
        case .selection: .open
        }
    }

    /// Puts the original back and the cursor where it was; false when the rewritten text isn't
    /// right before the cursor any more, or a step didn't check out (then the rewrite goes back
    /// in where it can).
    func undo(_ undo: TyprRewriteUndo) async -> Bool {
        var model = Model(text: undo.rewritten, position: undo.rewritten.utf16.count)
        if await transform(&model, into: undo.original, endingAt: undo.original.utf16.count - undo.cursorFromEnd) { return true }
        if model.text != undo.rewritten { _ = await transform(&model, into: undo.rewritten, endingAt: undo.rewritten.utf16.count) }
        return false
    }

    /// Edits only `model`'s changed spans into `new`, last first, and leaves the cursor `end`
    /// UTF-16 units into `new`; false, with `model` at the last state the host confirmed (or
    /// the one it was asked for), at the first step that doesn't check out.
    private func transform(_ model: inout Model, into new: String, endingAt end: Int) async -> Bool {
        guard await settled(model, within: TyprRewrite.settleTimeout) else { return false }
        var offsets = [0]
        for character in model.text { offsets.append(offsets[offsets.count - 1] + character.utf16.count) }
        for hunk in TyprRewriteDiff.hunks(from: model.text, to: new).reversed() {
            guard await walk(&model, to: offsets[hunk.end]) else { return false }
            for _ in hunk.start..<hunk.end { target.deleteBackward() }
            target.insertText(hunk.insert)
            let range = NSRange(location: offsets[hunk.start], length: offsets[hunk.end] - offsets[hunk.start])
            model.text = (model.text as NSString).replacingCharacters(in: range, with: hunk.insert)
            model.position = offsets[hunk.start] + hunk.insert.utf16.count
            guard await settled(model, within: Self.editSettleTimeout) else { return false }
        }
        return await walk(&model, to: end)
    }

    /// Moves the cursor to `position` in steps no longer than the text the host shows that way.
    private func walk(_ model: inout Model, to position: Int) async -> Bool {
        while model.position != position {
            let context = TyprRewrite.Context(target)
            let remaining = position - model.position
            let shown = remaining < 0 ? context.before.utf16.count : (context.after ?? "").utf16.count
            let step = shown == 0 ? remaining : remaining < 0 ? max(remaining, -shown) : min(remaining, shown)
            target.adjustTextPosition(byCharacterOffset: step)
            model.position += step
            if await settled(model, within: TyprRewrite.settleTimeout) { continue }
            model.position -= step
            return false
        }
        return true
    }

    /// Waits for the host to show `model` around the cursor.
    private func settled(_ model: Model, within timeout: Duration) async -> Bool {
        await settled({ Self.shows($0, model) }, within: timeout)
    }

    /// Waits for what the host shows around the cursor to pass `check`.
    private func settled(_ check: (TyprRewrite.Context) -> Bool, within timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !check(TyprRewrite.Context(target)) {
            if ContinuousClock.now >= deadline { return false }
            await Task.detached { try? await Task.sleep(for: TyprRewrite.settlePoll) }.value
        }
        return true
    }

    /// Whether the host's windows either side of the cursor agree with `model`: the window and
    /// the model's text that way, whichever is shorter, ends (or starts) the other.
    private static func shows(_ context: TyprRewrite.Context, _ model: Model) -> Bool {
        guard context.selected == nil else { return false }
        let text = model.text as NSString
        let before = text.substring(to: model.position)
        let after = text.substring(from: model.position)
        let beforeAgrees = context.before.utf16.count >= before.utf16.count
            ? context.before.hasSuffix(before) : before.hasSuffix(context.before)
        guard let shownAfter = context.after else { return beforeAgrees }
        let afterAgrees = shownAfter.utf16.count >= after.utf16.count
            ? shownAfter.hasPrefix(after) : after.hasPrefix(shownAfter)
        return beforeAgrees && afterAgrees
    }
}
