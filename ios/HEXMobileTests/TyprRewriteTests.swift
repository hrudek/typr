import UIKit
import XCTest
@testable import HEX

/// A host field as a keyboard sees it: the cursor in UTF-16 units, `window` characters shown
/// either side of it (nil: all), and hosts that drop moves, show one late, or hide what follows
/// the cursor.
@MainActor
final class TyprRewriteField: KeyboardTextTarget {
    var text: String
    var cursor: Int
    var selection = 0
    var window: Int?
    var dropsMoves = false
    /// Drops only the move with this number (`moves` counts them).
    var dropsMove: Int?
    var hidesAfter = false
    /// nil, not "", for nothing after the cursor, as real proxies answer at the end of the text.
    var nilAtEnd = false
    var moves = 0
    /// The move with this number shows only `lag` after it was made, as a busy host's.
    var slowMove: Int?
    var lag: Duration = .zero
    private var pending: (offset: Int, at: ContinuousClock.Instant)?
    /// Runs after each move the host takes, with its number.
    var afterMove: ((Int) -> Void)?
    /// Runs after each `insertText`, as a host's own edit or a stray key would.
    var afterInsert: (() -> Void)?
    var autocapitalizationType: UITextAutocapitalizationType? = .sentences
    var keyboardType: UIKeyboardType? = .default
    var returnKeyType: UIReturnKeyType? = .default
    var keyboardAppearance: UIKeyboardAppearance?
    var smartQuotesType: UITextSmartQuotesType?
    var smartDashesType: UITextSmartDashesType?
    var isSecureTextEntry: Bool?
    var textContentType: UITextContentType?

    init(_ text: String, cursor: Int? = nil, window: Int? = nil) {
        self.text = text
        self.cursor = cursor ?? text.utf16.count
        self.window = window
    }

    private var ns: NSString { text as NSString }
    var hasText: Bool { !text.isEmpty }
    var documentContextBeforeInput: String? {
        land()
        let before = ns.substring(to: cursor)
        return window.map { String(before.suffix($0)) } ?? before
    }

    var documentContextAfterInput: String? {
        land()
        guard !hidesAfter else { return nil }
        let after = ns.substring(from: cursor + selection)
        if nilAtEnd, after.isEmpty { return nil }
        return window.map { String(after.prefix($0)) } ?? after
    }

    var selectedText: String? { land(); return selection > 0 ? ns.substring(with: NSRange(location: cursor, length: selection)) : nil }

    func select(_ part: String) {
        let range = ns.range(of: part)
        cursor = range.location
        selection = range.length
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        moves += 1
        guard !dropsMoves, moves != dropsMove else { return }
        if moves == slowMove {
            pending = (offset, ContinuousClock.now + lag)
            return
        }
        shift(offset)
        afterMove?(moves)
    }

    private func shift(_ offset: Int) {
        selection = 0
        cursor = max(0, min(text.utf16.count, cursor + offset))
    }

    /// Shows the slow move once its lag is up.
    private func land() {
        guard let move = pending, ContinuousClock.now >= move.at else { return }
        pending = nil
        shift(move.offset)
    }

    func insertText(_ inserted: String) {
        text = ns.replacingCharacters(in: NSRange(location: cursor, length: selection), with: inserted)
        cursor += inserted.utf16.count
        selection = 0
        afterInsert?()
    }

    func deleteBackward() {
        if selection > 0 {
            text = ns.replacingCharacters(in: NSRange(location: cursor, length: selection), with: "")
            selection = 0
            return
        }
        guard let last = ns.substring(to: cursor).last else { return }
        let length = String(last).utf16.count
        text = ns.replacingCharacters(in: NSRange(location: cursor - length, length: length), with: "")
        cursor -= length
    }
}

extension TyprRewriteEditor.Outcome {
    struct NotDone: Error {}

    func get() throws -> TyprRewriteUndo {
        guard case .done(let undo) = self else { throw NotDone() }
        return undo
    }
}

@MainActor
final class TyprRewriteTests: XCTestCase {
    private let long = (1...40).map { "Sentence \($0) says, um, basically the same thing again." }.joined(separator: " ")

    private func read(_ field: TyprRewriteField) async -> TyprRewrite.Read {
        await TyprRewriteReader(target: field).read()
    }

    // MARK: Scope

    func testSelectionIsAllThatIsRead() async throws {
        let field = TyprRewriteField("Keep this. Um, so, rewrite this part. Keep that.")
        field.select("Um, so, rewrite this part.")
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        XCTAssertEqual(scope.kind, .selection)
        XCTAssertEqual(scope.text, "Um, so, rewrite this part.")
        XCTAssertEqual(field.moves, 0, "a selection is read without moving")
        let replaced = await TyprRewriteEditor(target: field).replace(scope, with: "Rewrite this part.")
        let undo = try replaced.get()
        XCTAssertEqual(field.text, "Keep this. Rewrite this part. Keep that.")
        XCTAssertEqual(undo.original, "Um, so, rewrite this part.")
    }

    func testWithoutSelectionTheWholeFieldIsReadThroughShortWindows() async throws {
        let middle = long.utf16.count / 2
        for window in [nil, 300, 40, 12] as [Int?] {
            let field = TyprRewriteField(long, cursor: middle, window: window)
            guard case .scope(let scope) = await read(field) else { return XCTFail("refused at window \(String(describing: window))") }
            XCTAssertEqual(scope.kind, .field)
            XCTAssertEqual(scope.text, long, "window \(String(describing: window))")
            XCTAssertEqual(field.cursor, middle, "the cursor is back where it was")
            XCTAssertEqual(scope.cursorFromEnd, long.utf16.count - middle)
        }
    }

    func testAProxyThatSaysNilAtTheEndStillReadsAndReplacesTheWholeField() async throws {
        let text = "So, um, the plan is fine.\nSee you, um, tomorrow."
        let rewritten = "The plan is fine.\nSee you tomorrow."
        for cursor in [text.utf16.count, 12] {
            for window in [nil, 10] as [Int?] {
                let field = TyprRewriteField(text, cursor: cursor, window: window)
                field.nilAtEnd = true
                guard case .scope(let scope) = await read(field) else { return XCTFail("refused at \(cursor)") }
                XCTAssertEqual(scope.kind, .field, "cursor \(cursor), window \(String(describing: window))")
                XCTAssertEqual(scope.text, text)
                XCTAssertEqual(field.cursor, cursor)
                let replaced = await TyprRewriteEditor(target: field).replace(scope, with: rewritten)
                let undo = try replaced.get()
                XCTAssertEqual(field.text, rewritten)
                let undone = await TyprRewriteEditor(target: field).undo(undo)
                XCTAssertTrue(undone)
                XCTAssertEqual(field.text, text)
                XCTAssertEqual(field.cursor, cursor)
            }
        }
    }

    func testEmojiAndUmlautsReadAndReplaceInUTF16() async throws {
        let text = "Grüße 👋🏽 an alle.\nZweiter Absatz mit Ä, Ö und 🇩🇪 Flagge."
        let field = TyprRewriteField(text, cursor: 10, window: 6)
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        XCTAssertEqual(scope.text, text)
        let replaced = await TyprRewriteEditor(target: field).replace(scope, with: "Hallo 👋🏽 zusammen.")
        let undo = try replaced.get()
        XCTAssertEqual(field.text, "Hallo 👋🏽 zusammen.")
        let undone = await TyprRewriteEditor(target: field).undo(undo)
        XCTAssertTrue(undone)
        XCTAssertEqual(field.text, text)
        XCTAssertEqual(field.cursor, 10)
    }

    func testAFieldThatCantBeReadFallsBackToTheParagraph() async throws {
        let text = "First paragraph stays.\nSo, um, this one gets rewritten.\nLast one stays."
        let cursor = (text as NSString).range(of: "gets").location
        let field = TyprRewriteField(text, cursor: cursor)
        field.dropsMoves = true
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        XCTAssertEqual(scope.kind, .paragraph(reason: TyprRewrite.Message.paragraphUnreadable))
        XCTAssertEqual(scope.text, "So, um, this one gets rewritten.")
        field.dropsMoves = false
        let replaced = await TyprRewriteEditor(target: field).replace(scope, with: "This one is rewritten.")
        let undo = try replaced.get()
        XCTAssertEqual(field.text, "First paragraph stays.\nThis one is rewritten.\nLast one stays.")
        let undone = await TyprRewriteEditor(target: field).undo(undo)
        XCTAssertTrue(undone)
        XCTAssertEqual(field.text, text)
        XCTAssertEqual(field.cursor, cursor)
    }

    func testTooLongFallsBackToTheParagraph() async throws {
        let paragraph = "Just this paragraph, please."
        let filler = (0..<1500).map { "w\($0)" }.joined(separator: " ")
        XCTAssertGreaterThan(filler.count, TyprRewrite.maxCharacters)
        let text = filler + "\n" + paragraph + "\n" + "tail"
        let field = TyprRewriteField(text, cursor: (text as NSString).range(of: "this").location, window: 500)
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        XCTAssertEqual(scope.kind, .paragraph(reason: TyprRewrite.Message.paragraphTooLong))
        XCTAssertEqual(scope.text, paragraph)
    }

    func testNoParagraphBoundaryInSightRefusesRatherThanRewritingPart() async {
        let field = TyprRewriteField(long, cursor: long.utf16.count / 2, window: 50)
        field.dropsMoves = true
        let result = await read(field)
        XCTAssertEqual(result, .refused(TyprRewrite.Message.unreadable))
        XCTAssertEqual(field.text, long)
        XCTAssertEqual(field.cursor, long.utf16.count / 2)
    }

    func testAHostThatHidesTheTextAfterTheCursorIsNotRewrittenWhole() async {
        let field = TyprRewriteField("One line\nand the cursor here", cursor: 12)
        field.hidesAfter = true
        let result = await read(field)
        XCTAssertEqual(result, .refused(TyprRewrite.Message.unreadable))
    }

    func testSecureAndNonProseFieldsAreRefused() {
        XCTAssertEqual(TyprRewrite.refusal(isSecure: true, keyboardType: .default, textContentType: nil), TyprRewrite.Message.secureField)
        for type in [UIKeyboardType.URL, .webSearch, .emailAddress, .numberPad, .phonePad, .decimalPad] {
            XCTAssertEqual(TyprRewrite.refusal(isSecure: false, keyboardType: type, textContentType: nil), TyprRewrite.Message.notProse, "\(type.rawValue)")
        }
        for type in [UITextContentType.oneTimeCode, .password, .URL, .emailAddress] {
            XCTAssertEqual(TyprRewrite.refusal(isSecure: nil, keyboardType: .default, textContentType: type), TyprRewrite.Message.notProse)
        }
        XCTAssertNil(TyprRewrite.refusal(isSecure: false, keyboardType: .default, textContentType: nil))
        XCTAssertNil(TyprRewrite.refusal(isSecure: nil, keyboardType: .twitter, textContentType: nil))
    }

    // MARK: Replace and undo

    func testUndoRestoresTheFieldAndTheCursorExactly() async throws {
        let text = "Hi team,\n\nso, um, the the release is on Friday 12 June, see https://example.com/notes.\n\nThanks!"
        let cursor = (text as NSString).range(of: "release").location
        let field = TyprRewriteField(text, cursor: cursor, window: 20)
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        let replaced = await TyprRewriteEditor(target: field).replace(scope, with: "Hi team,\n\nThe release is on Friday 12 June: https://example.com/notes.\n\nThanks!")
        let undo = try replaced.get()
        XCTAssertNotEqual(field.text, text)
        let undone = await TyprRewriteEditor(target: field).undo(undo)
        XCTAssertTrue(undone)
        XCTAssertEqual(field.text, text)
        XCTAssertEqual(field.cursor, cursor)
    }

    func testReplacingChecksTheTextDidNotChangeMeanwhile() async throws {
        let field = TyprRewriteField("Some text here.")
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        field.insertText(" More.")
        let replaced = await TyprRewriteEditor(target: field).replace(scope, with: "Other text.")
        XCTAssertEqual(replaced, .changed)
        XCTAssertEqual(field.text, "Some text here. More.")
    }

    func testASlowHostIsReadAndReplacedWhole() async throws {
        let middle = long.utf16.count / 2
        let field = TyprRewriteField(long, cursor: middle, window: 40)
        field.slowMove = 1
        field.lag = .milliseconds(400)
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        XCTAssertEqual(scope.kind, .field, "a move that shows after 400 ms is waited for")
        XCTAssertEqual(scope.text, long)
        XCTAssertEqual(field.cursor, middle)
        let rewritten = long.replacingOccurrences(of: "um, basically ", with: "")
        let replaced = await TyprRewriteEditor(target: field).replace(scope, with: rewritten)
        _ = try replaced.get()
        XCTAssertEqual(field.text, rewritten)
    }

    func testAHostShowingOtherWindowsAtReplaceStillReplaces() async throws {
        let rewritten = long.replacingOccurrences(of: "um, basically ", with: "")
        for later in [40, nil] as [Int?] {
            let field = TyprRewriteField(long, cursor: long.utf16.count / 2, window: 12)
            guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
            field.window = later
            let replaced = await TyprRewriteEditor(target: field).replace(scope, with: rewritten)
            _ = try replaced.get()
            XCTAssertEqual(field.text, rewritten, "window \(String(describing: later))")
        }
    }

    func testACursorStepTheHostNeverShowsIsNotATextChange() async throws {
        let text = "Some text here."
        let field = TyprRewriteField(text)
        field.dropsMove = 2
        let result = await read(field)
        XCTAssertEqual(result, .refused(TyprRewrite.Message.cursorLost), "the step back to the cursor never showed")
        XCTAssertEqual(field.text, text)

        let replacing = TyprRewriteField(twoChanges, cursor: 30, window: 25)
        guard case .scope(let scope) = await read(replacing) else { return XCTFail("refused") }
        replacing.dropsMove = replacing.moves + 1
        let outcome = await TyprRewriteEditor(target: replacing).replace(scope, with: twoChangesRewritten)
        XCTAssertEqual(outcome, .cursorLost, "the step to the first change never showed")
        XCTAssertEqual(replacing.text, twoChanges)
    }

    func testAReturnStepTheHostNeverShowsFailsEvenWhereTheTextRepeats() async {
        let text = String(repeating: "abcd", count: 4)
        let field = TyprRewriteField(text, cursor: 8, window: 2)
        field.dropsMove = 7
        let result = await read(field)
        XCTAssertEqual(result, .refused(TyprRewrite.Message.cursorLost), "\"abcd\" two characters back looks like the start")
        XCTAssertEqual(field.text, text)
    }

    func testTextAddedAtAFieldsEdgeIsATextChange() async throws {
        let text = "Some text here."
        for edit in ["start", "end"] {
            let field = TyprRewriteField(text, cursor: 5)
            guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
            if edit == "start" {
                field.text = "More. " + text
                field.cursor += 6
            } else {
                field.text += " More."
            }
            let outcome = await TyprRewriteEditor(target: field).replace(scope, with: "Other text.")
            XCTAssertEqual(outcome, .changed, "text added at the \(edit), the cursor where it was")
            XCTAssertEqual(field.text.count, text.count + 6)
        }
    }

    func testTextAddedWhileTheReaderReturnsIsATextChange() async {
        let text = "Some text here."
        let field = TyprRewriteField(text)
        field.afterMove = { move in
            if move == 2 { field.text += " More." }
        }
        let result = await read(field)
        XCTAssertEqual(result, .refused(TyprRewrite.Message.changed), "the cursor is back at the end, with text after it")
        XCTAssertEqual(field.cursor, text.utf16.count)
    }

    func testTextChangedAroundAnUnchangedSelectionIsATextChange() async throws {
        let field = TyprRewriteField("Keep this. Rewrite this part. Keep that.")
        field.select("Rewrite this part.")
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        field.text = "Keep THIS. Rewrite this part. Keep that."
        let outcome = await TyprRewriteEditor(target: field).replace(scope, with: "Rewritten.")
        XCTAssertEqual(outcome, .changed)
        XCTAssertEqual(field.text, "Keep THIS. Rewrite this part. Keep that.")
    }

    func testTextAddedAtAFieldsEdgeAroundASelectionIsATextChange() async throws {
        let first = TyprRewriteField("Rewrite this part. Keep that.")
        first.select("Rewrite this part.")
        guard case .scope(let atStart) = await read(first) else { return XCTFail("refused") }
        first.text = "X Rewrite this part. Keep that."
        first.cursor += 2
        let prepended = await TyprRewriteEditor(target: first).replace(atStart, with: "Rewritten.")
        XCTAssertEqual(prepended, .changed)
        XCTAssertEqual(first.text, "X Rewrite this part. Keep that.")

        let second = TyprRewriteField("Keep this. Rewrite this part.")
        second.select("Rewrite this part.")
        guard case .scope(let atEnd) = await read(second) else { return XCTFail("refused") }
        second.text = "Keep this. Rewrite this part. More."
        let appended = await TyprRewriteEditor(target: second).replace(atEnd, with: "Rewritten.")
        XCTAssertEqual(appended, .changed)
        XCTAssertEqual(second.text, "Keep this. Rewrite this part. More.")
    }

    func testTextTypedAtTheFieldsStartStopsAParagraphRewrite() async throws {
        let field = TyprRewriteField("Um, rewrite this.\nStays too.", cursor: 0)
        field.dropsMoves = true
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        XCTAssertEqual(scope.text, "Um, rewrite this.")
        field.dropsMoves = false
        field.insertText("X ")
        let outcome = await TyprRewriteEditor(target: field).replace(scope, with: "Rewrite this.")
        XCTAssertEqual(outcome, .changed)
        XCTAssertEqual(field.text, "X Um, rewrite this.\nStays too.")
    }

    func testTextTypedAtTheParagraphsStartStopsAParagraphRewrite() async throws {
        let text = "Stays.\nUm, rewrite this.\nStays too."
        let field = TyprRewriteField(text, cursor: 7)
        field.dropsMoves = true
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        XCTAssertEqual(scope.text, "Um, rewrite this.")
        field.dropsMoves = false
        field.insertText("X ")
        let outcome = await TyprRewriteEditor(target: field).replace(scope, with: "Rewrite this.")
        XCTAssertEqual(outcome, .changed)
        XCTAssertEqual(field.text, "Stays.\nX Um, rewrite this.\nStays too.")
    }

    func testAMovedCursorOrSelectionIsNotATextChange() async throws {
        let field = TyprRewriteField(long, cursor: 100, window: 30)
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        field.cursor = 200
        let moved = await TyprRewriteEditor(target: field).replace(scope, with: "Other.")
        XCTAssertEqual(moved, .cursorMoved)
        XCTAssertEqual(field.text, long)

        let selected = TyprRewriteField("Keep this. Rewrite this part. Keep that.")
        selected.select("Rewrite this part.")
        guard case .scope(let selection) = await read(selected) else { return XCTFail("refused") }
        selected.select("Keep that.")
        let elsewhere = await TyprRewriteEditor(target: selected).replace(selection, with: "Rewritten.")
        XCTAssertEqual(elsewhere, .cursorMoved)
        XCTAssertEqual(selected.text, "Keep this. Rewrite this part. Keep that.")
    }

    func testUndoAfterAnotherEditDoesNothing() async throws {
        let field = TyprRewriteField("Some text here.")
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        let replaced = await TyprRewriteEditor(target: field).replace(scope, with: "Text.")
        let undo = try replaced.get()
        field.insertText(" Typed")
        let undone = await TyprRewriteEditor(target: field).undo(undo)
        XCTAssertFalse(undone)
        XCTAssertEqual(field.text, "Text. Typed")
    }

    // MARK: Checked steps

    private let twoChanges = "Um, first part stays as it is, all of it here. Then the middle. And, um, the last part."
    private let twoChangesRewritten = "First part stays as it is, all of it here. Then the middle. And the last part."

    func testAMoveTheHostDropsMidReplacePutsTheOriginalBack() async throws {
        XCTAssertEqual(TyprRewriteDiff.hunks(from: twoChanges, to: twoChangesRewritten).count, 2)
        let field = TyprRewriteField(twoChanges, cursor: 30, window: 25)
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        let movesBefore = field.moves
        field.dropsMove = movesBefore + 3
        let outcome = await TyprRewriteEditor(target: field).replace(scope, with: twoChangesRewritten)
        XCTAssertEqual(outcome, .restored)
        XCTAssertEqual(field.text, twoChanges, "the half-rewritten text went back")
        XCTAssertEqual(field.cursor, 30)
    }

    func testAKeyTypedMidReplaceStopsItBeforeAnythingElseIsDeleted() async throws {
        let field = TyprRewriteField(twoChanges, cursor: 30, window: 25)
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        var typed = false
        field.afterInsert = {
            guard !typed else { return }
            typed = true
            field.afterInsert = nil
            field.insertText("x")
        }
        let outcome = await TyprRewriteEditor(target: field).replace(scope, with: twoChangesRewritten)
        XCTAssertEqual(outcome, .partial, "the stray key stops it, and the original can't be put back around it")
        XCTAssertTrue(field.text.hasPrefix("Um, first part"), "nothing after the key was touched")
        XCTAssertEqual(field.text.replacingOccurrences(of: "x", with: ""),
                       "Um, first part stays as it is, all of it here. Then the middle. And the last part.",
                       "only the hunk that went in before the key, and the key")
    }

    // MARK: Diff

    private func applying(_ hunks: [TyprRewriteDiff.Hunk], to old: String) -> String {
        var characters = Array(old)
        for hunk in hunks.reversed() { characters.replaceSubrange(hunk.start..<hunk.end, with: Array(hunk.insert)) }
        return String(characters)
    }

    func testDiffTurnsTheOldTextIntoTheNewOneBothWays() {
        let pairs = [
            ("So, um, the the plan is fine.", "The plan is fine."),
            ("Grüße 👋🏽 an alle.\nZweiter Absatz.", "Hallo 👋🏽 zusammen.\n\nZweiter Absatz, kürzer."),
            ("", "New."),
            ("Old.", ""),
            ("Same text.", "Same text."),
            (long, long.replacingOccurrences(of: "um, basically ", with: "")),
        ]
        for (old, new) in pairs {
            XCTAssertEqual(applying(TyprRewriteDiff.hunks(from: old, to: new), to: old), new)
            XCTAssertEqual(applying(TyprRewriteDiff.hunks(from: new, to: old), to: new), old)
        }
        XCTAssertEqual(TyprRewriteDiff.hunks(from: "Same text.", to: "Same text."), [])
    }

    func testOnlyTheChangedSpansAreDeleted() async throws {
        let rewritten = long.replacingOccurrences(of: "um, basically ", with: "")
        let field = TyprRewriteField(long, cursor: 100, window: 40)
        guard case .scope(let scope) = await read(field) else { return XCTFail("refused") }
        let deleted = TyprRewriteDiff.hunks(from: long, to: rewritten).reduce(0) { $0 + $1.end - $1.start }
        XCTAssertLessThan(deleted, long.count / 3, "the filler, not the field")
        let replaced = await TyprRewriteEditor(target: field).replace(scope, with: rewritten)
        let undo = try replaced.get()
        XCTAssertEqual(field.text, rewritten)
        XCTAssertEqual(field.cursor, rewritten.utf16.count, "the cursor after the rewrite")
        let undone = await TyprRewriteEditor(target: field).undo(undo)
        XCTAssertTrue(undone)
        XCTAssertEqual(field.text, long)
        XCTAssertEqual(field.cursor, 100)
    }

    // MARK: Guards

    func testGuardsRejectChangedNumbersLinksAndLearnedWords() {
        let original = "Um, so we meet at 14:30 on 3 May, the slides are at https://example.com/a and mail anna@example.com about Rakazo."
        XCTAssertNil(TyprRewriteGuard.rejection(
            original: original,
            rewritten: "We meet on 3 May at 14:30. The slides are at https://example.com/a and you can mail anna@example.com about Rakazo.",
            known: ["Rakazo"]
        ), "restructured, same facts")
        XCTAssertEqual(TyprRewriteGuard.rejection(original: original, rewritten: original.replacingOccurrences(of: "14:30", with: "14:00")), .number)
        XCTAssertEqual(TyprRewriteGuard.rejection(original: original, rewritten: original.replacingOccurrences(of: "/a ", with: "/b ")), .link)
        XCTAssertEqual(TyprRewriteGuard.rejection(original: original, rewritten: original.replacingOccurrences(of: "anna@", with: "ana@")), .link)
        XCTAssertEqual(TyprRewriteGuard.rejection(original: original, rewritten: original.replacingOccurrences(of: "Rakazo", with: "Rakudo"), known: ["Rakazo"]), .learnedWord("Rakazo"))
        XCTAssertEqual(TyprRewriteGuard.rejection(original: original, rewritten: "Here's the rewritten text: " + original), .preamble)
        XCTAssertEqual(TyprRewriteGuard.rejection(original: original, rewritten: "Meet."), .shorter)
        XCTAssertEqual(TyprRewriteGuard.rejection(original: "Short.", rewritten: "Short, plus a whole new paragraph the writer never wrote at all."), .longer)
        XCTAssertEqual(TyprRewriteGuard.rejection(original: original, rewritten: "  "), .empty)
        let lines = [TyprRewriteGuard.Rejection.empty, .longer, .shorter, .number, .link, .learnedWord("Rakazo"), .preamble].map(\.message)
        XCTAssertEqual(Set(lines).count, lines.count, "each guard says what it caught")
    }

    func testNumbersMayBeReformattedButNotChanged() {
        func rejection(_ before: String, _ after: String) -> TyprRewriteGuard.Rejection? {
            TyprRewriteGuard.rejection(original: "Also, um, take \(before) today.", rewritten: "Take \(after) today.")
        }
        for (before, after) in [
            ("2.5 mg", "25 mg"), ("2,5 mg", "25 mg"), ("25 mg", "2,5 mg"), ("0.125 mg", "0125 mg"),
            ("1,000.50", "100050"), ("1.000,50", "1.000.50"), ("1,000", "100"), ("12.50", "1.250"),
            ("version 1.2.3", "version 12.3"), ("24.12.2026", "2412.2026"), ("9.30", "930"), ("1,2,3", "123"),
        ] {
            XCTAssertEqual(rejection(before, after), .number, "\(before) to \(after)")
        }
        for (before, after) in [
            ("1.000", "1,000"), ("1,000", "1000"), ("1000", "1.000"), ("1'000", "1\u{202F}000"), ("1,000,000", "1.000.000"),
            ("2.5 mg", "2,5 mg"), ("0,125", "0.125"), ("1.000,50", "1,000.50"), ("1.000,50", "1000,50"), ("1234.567", "1,234.567"),
            ("24.12.2026", "24.12.2026"), ("14:30", "14:30"), ("9.30", "9.30"), ("version 1.2.3", "version 1.2.3"),
            ("1,2,3", "1,2,3"), ("1, 2, 3", "1, 2 and 3"), ("4 May 2026, 3 pills", "3 pills on 4 May 2026"),
        ] {
            XCTAssertNil(rejection(before, after), "\(before) to \(after)")
        }
    }

    // MARK: Provider

    private static func replying(_ text: String) -> TyprCloudCleaner.Send {
        { request in
            let body: [String: Any] = ["content": [["type": "text", "text": text]], "stop_reason": "end_turn"]
            let data = try JSONSerialization.data(withJSONObject: body)
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func rewrite(_ text: String, with rewriter: TyprRewriter) async -> TyprRewriter.Outcome {
        await rewriter.rewrite(text, provider: .anthropic, model: "claude-haiku-5-5", apiKey: "sk")
    }

    func testRequestUsesTheRewritePromptAndTheLongTimeout() throws {
        let request = TyprCloudCleaner.cleanupRequest(
            "Hello", provider: .anthropic, model: "claude-haiku-5-5", apiKey: "sk", knownWords: ["Rakazo"],
            system: TyprRewriter.instructions, tag: "text", maxOutputTokens: TyprRewriter.maxOutputTokens, timeout: TyprRewriter.timeout
        )
        XCTAssertEqual(request.timeoutInterval, 25)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["max_tokens"] as? Int, 8192)
        let system = try XCTUnwrap(body["system"] as? String)
        XCTAssertTrue(system.hasPrefix(TyprRewriter.instructions))
        XCTAssertTrue(system.contains("Rakazo"), "learned words go along, as with the cleanup")
        let content = (body["messages"] as? [[String: Any]])?.first?["content"] as? String
        XCTAssertEqual(content, "<text>\nHello\n</text>")
        XCTAssertEqual(TyprRewriter.timeout, .seconds(25))
    }

    func testRewriterKeepsSurroundingWhitespaceAndUnwrapsTags() async {
        let outcome = await rewrite("  So, um, hello.\n", with: TyprRewriter(send: Self.replying("<text>Hello.</text>")))
        XCTAssertEqual(outcome, .rewritten("  Hello.\n"))
    }

    func testRewriterRejectsAChangedNumber() async {
        let outcome = await rewrite("Meet at 10, um, at 10.", with: TyprRewriter(send: Self.replying("Meet at 11.")))
        XCTAssertEqual(outcome, .failed(TyprRewriteGuard.Rejection.number.message))
    }

    func testRewriterTimesOutAndFailsOffline() async {
        var slow = TyprRewriter(send: { request in
            try await Task.sleep(for: .seconds(5))
            return try await Self.replying("late")(request)
        })
        slow.timeout = .milliseconds(50)
        let timedOut = await rewrite("Some text.", with: slow)
        XCTAssertEqual(timedOut, .failed(TyprRewrite.Message.timedOut))
        let offline = await rewrite("Some text.", with: TyprRewriter(send: { _ in throw URLError(.notConnectedToInternet) }))
        XCTAssertEqual(offline, .failed(TyprRewrite.Message.providerError(URLError(.notConnectedToInternet).localizedDescription)))
        let serverError = await rewrite("Some text.", with: TyprRewriter(send: { request in
            (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }))
        guard case .failed(let reason) = serverError else { return XCTFail("rewrote") }
        XCTAssertTrue(reason.contains("HTTP 500"), reason)
        let badKey = await rewrite("Some text.", with: TyprRewriter(send: { request in
            let body = Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
        }))
        XCTAssertEqual(badKey, .failed(TyprRewrite.Message.providerError("HTTP 401: invalid x-api-key")), "the provider's own reason")
    }

    func testCredentialsNeedAKeyButNotTheCleanupSwitch() throws {
        let suite = "TyprRewriteTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = TyprCloudCleanupSettings(defaults: defaults)
        settings.provider = .openAI
        XCTAssertFalse(settings.isEnabled)
        XCTAssertNil(TyprRewriter.credentials(settings: settings, apiKey: { _ in nil }))
        let credentials = try XCTUnwrap(TyprRewriter.credentials(settings: settings, apiKey: { $0 == .openAI ? "sk-o" : nil }))
        XCTAssertEqual(credentials.provider, .openAI)
        XCTAssertEqual(credentials.key, "sk-o")
    }
}

/// A touch at a fixed point, for driving `HexKeyControl`'s tracking.
final class TyprTouch: UITouch {
    let point: CGPoint

    init(_ point: CGPoint) {
        self.point = point
        super.init()
    }

    override func location(in view: UIView?) -> CGPoint { point }
}

@MainActor
final class TyprRewriteControllerTests: XCTestCase {
    func testRewriteReplacesThenUndoRestores() async throws {
        let text = "So, um, the the plan is fine."
        let field = TyprRewriteField(text, cursor: 4)
        let controller = TyprRewriteController()
        await controller.start(target: field, rewrite: { _ in .rewritten("The plan is fine.") })?.value
        XCTAssertEqual(field.text, "The plan is fine.")
        XCTAssertNil(controller.notice, "a whole-field rewrite leaves the strip to Undo rewrite")
        XCTAssertNotNil(controller.undo)
        XCTAssertEqual(controller.phase, .idle)
        let undone = await controller.undoRewrite(target: field)?.value
        XCTAssertEqual(undone, true)
        XCTAssertEqual(field.text, text)
        XCTAssertEqual(field.cursor, 4)
        XCTAssertNil(controller.undo)
    }

    func testProgressSaysWhatIsRewrittenWithCancel() async throws {
        let field = TyprRewriteField("Keep. Rewrite me. Keep.")
        field.select("Rewrite me.")
        let controller = TyprRewriteController()
        var seen: [KeyboardStripNotice] = []
        controller.onChange = { if let notice = controller.notice { seen.append(notice) } }
        await controller.start(target: field, rewrite: { _ in .rewritten("Rewritten.") })?.value
        XCTAssertEqual(field.text, "Keep. Rewritten. Keep.")
        XCTAssertTrue(seen.contains { $0.detail == TyprRewrite.Message.selection && $0.button == TyprRewrite.Message.cancel },
                      "while it waits: what it rewrites, and Cancel")
        XCTAssertEqual(seen.last?.detail, TyprRewrite.Message.puttingIn)
        XCTAssertEqual(seen.last?.button, "", "no Cancel once it edits")
    }

    func testParagraphFallbackSaysSoWithUndo() async throws {
        let text = "Stays.\nUm, rewrite this.\nStays too."
        let field = TyprRewriteField(text, cursor: 10)
        field.dropsMoves = true
        let controller = TyprRewriteController()
        var details: [String] = []
        controller.onChange = { if let notice = controller.notice { details.append(notice.detail) } }
        let task = controller.start(target: field, rewrite: { text in
            XCTAssertEqual(text, "Um, rewrite this.")
            field.dropsMoves = false
            return .rewritten("Rewrite this.")
        })
        await task?.value
        XCTAssertTrue(details.contains(TyprRewrite.Message.paragraphUnreadable), "the hint shows while it runs")
        XCTAssertEqual(field.text, "Stays.\nRewrite this.\nStays too.")
        XCTAssertEqual(controller.notice?.title, TyprRewrite.Message.rewroteParagraph)
        XCTAssertEqual(controller.noticeAction, .undo)
        XCTAssertTrue(controller.noticeTapped(target: field))
        try await waitUntil { field.text == text }
    }

    func testFailureOrTimeoutLeavesTheTextUntouched() async {
        for reason in [TyprRewrite.Message.timedOut, TyprRewrite.Message.providerError("HTTP 429"), TyprRewriteGuard.Rejection.link.message] {
            let field = TyprRewriteField("Some text, um, here.", cursor: 5, window: 6)
            let controller = TyprRewriteController()
            await controller.start(target: field, rewrite: { _ in .failed(reason) })?.value
            XCTAssertEqual(field.text, "Some text, um, here.")
            XCTAssertEqual(field.cursor, 5)
            XCTAssertEqual(controller.notice?.title, TyprRewrite.Message.failed)
            XCTAssertEqual(controller.notice?.detail, reason)
            XCTAssertNil(controller.undo)
        }
    }

    func testEachFailureSaysWhatHappened() async {
        let text = "Some text, um, here."
        let typed = TyprRewriteField(text, cursor: 5)
        let controller = TyprRewriteController()
        await controller.start(target: typed, rewrite: { _ in
            typed.insertText("more ")
            return .rewritten("Some text here.")
        })?.value
        XCTAssertEqual(typed.text, "Some more text, um, here.")
        XCTAssertEqual(controller.notice?.detail, TyprRewrite.Message.changed, "typed while it waited")

        let moved = TyprRewriteField(text, cursor: 5)
        let movedController = TyprRewriteController()
        await movedController.start(target: moved, rewrite: { _ in
            moved.cursor = 12
            return .rewritten("Some text here.")
        })?.value
        XCTAssertEqual(moved.text, text)
        XCTAssertEqual(movedController.notice?.detail, TyprRewrite.Message.cursorMoved, "moved the cursor while it waited")

        let lost = TyprRewriteField(text)
        lost.dropsMove = 2
        let lostController = TyprRewriteController()
        var sent = false
        await lostController.start(target: lost, rewrite: { _ in sent = true; return .rewritten("Some text here.") })?.value
        XCTAssertFalse(sent)
        XCTAssertEqual(lost.text, text)
        XCTAssertEqual(lostController.notice?.detail, TyprRewrite.Message.cursorLost, "the host lost the cursor, the text didn't change")
    }

    func testCancelLeavesTheTextUntouched() async throws {
        let field = TyprRewriteField("Some text, um, here.")
        let controller = TyprRewriteController()
        var release: CheckedContinuation<Void, Never>?
        let task = controller.start(target: field, rewrite: { _ in
            await withCheckedContinuation { release = $0 }
            return .rewritten("Some text here.")
        })
        try await waitUntil { release != nil }
        XCTAssertEqual(controller.noticeAction, .cancel)
        XCTAssertTrue(controller.noticeTapped(target: field), "Cancel is the notice's chip")
        XCTAssertNil(controller.notice)
        release?.resume()
        await task?.value
        XCTAssertEqual(field.text, "Some text, um, here.")
        XCTAssertNil(controller.undo)
        XCTAssertEqual(controller.phase, .idle)
    }

    func testRefusedFieldsAndAMissingKeySendNothing() async {
        let secure = TyprRewriteField("hunter2")
        secure.isSecureTextEntry = true
        let controller = TyprRewriteController()
        var sent = false
        XCTAssertNil(controller.start(target: secure, rewrite: { _ in sent = true; return .rewritten("x") }))
        XCTAssertEqual(controller.notice?.detail, TyprRewrite.Message.secureField)
        let url = TyprRewriteField("https://example.com")
        url.keyboardType = .URL
        XCTAssertNil(controller.start(target: url, rewrite: { _ in sent = true; return .rewritten("x") }))
        XCTAssertNil(controller.start(target: TyprRewriteField("Text."), rewrite: nil))
        XCTAssertEqual(controller.notice?.detail, TyprRewrite.Message.noKey)
        XCTAssertFalse(sent)
    }

    func testARefusedRewriteGivesNoSuccessHaptic() {
        let field = TyprRewriteField("hunter2")
        field.isSecureTextEntry = true
        let view = FullKeyboardView(model: KeyboardViewModel(), target: field)
        var haptics = 0
        view.allowsHaptics = { haptics += 1; return false }
        view.typrStartRewrite()
        XCTAssertEqual(view.typrRewrite.notice?.detail, TyprRewrite.Message.secureField)
        XCTAssertEqual(haptics, 0)
    }

    func testTypingForgetsUndo() async {
        let field = TyprRewriteField("Um, text.")
        let controller = TyprRewriteController()
        await controller.start(target: field, rewrite: { _ in .rewritten("Text.") })?.value
        XCTAssertNotNil(controller.undo)
        controller.forgetUndo()
        XCTAssertNil(controller.undoRewrite(target: field))
    }

    func testReplacingHoldsKeysAndOffersNoCancel() async {
        let field = TyprRewriteField("So, um, the plan is fine.")
        let controller = TyprRewriteController()
        var duringReplace: [(holds: Bool, action: TyprRewriteController.NoticeAction?)] = []
        field.afterInsert = { duringReplace.append((controller.holdsKeys, controller.noticeAction)) }
        await controller.start(target: field, rewrite: { _ in
            XCTAssertFalse(controller.holdsKeys, "keys type while it waits for the provider")
            return .rewritten("The plan is fine.")
        })?.value
        XCTAssertFalse(duringReplace.isEmpty)
        XCTAssertTrue(duringReplace.allSatisfy { $0.holds && $0.action == nil }, "no Cancel that can't cancel")
        XCTAssertFalse(controller.noticeTapped(target: field))
        XCTAssertFalse(controller.holdsKeys)
    }

    func testAPartialReplaceOffersTheOriginalWithoutTouchingTheClipboard() async {
        let text = "Um, first part stays as it is, all of it here. Then the middle. And, um, the last part."
        let field = TyprRewriteField(text, cursor: 30, window: 25)
        field.afterInsert = { field.afterInsert = nil; field.insertText("x") }
        let controller = TyprRewriteController()
        var copied: String?
        controller.copy = { copied = $0 }
        await controller.start(target: field, rewrite: { _ in
            .rewritten("First part stays as it is, all of it here. Then the middle. And the last part.")
        })?.value
        XCTAssertNil(copied, "the clipboard is the person's until they ask")
        XCTAssertEqual(controller.notice?.detail, TyprRewrite.Message.partial)
        XCTAssertEqual(controller.notice?.button, TyprRewrite.Message.copyOriginal)
        XCTAssertEqual(controller.original, text)
        XCTAssertNil(controller.undo)
        XCTAssertTrue(controller.noticeTapped(target: field))
        XCTAssertEqual(copied, text, "Copy original")
        XCTAssertNil(controller.original)
    }

    func testNoRewriteStartsWhileAnUndoRuns() async throws {
        let field = TyprRewriteField("So, um, text.")
        let controller = TyprRewriteController()
        await controller.start(target: field, rewrite: { _ in .rewritten("Text.") })?.value
        var startedDuringUndo: Task<Void, Never>?
        var heldDuringUndo = false
        field.afterInsert = {
            heldDuringUndo = controller.holdsKeys
            startedDuringUndo = controller.start(target: field, rewrite: { _ in .rewritten("Other.") })
        }
        let undone = await controller.undoRewrite(target: field)?.value
        XCTAssertEqual(undone, true)
        XCTAssertTrue(heldDuringUndo)
        XCTAssertNil(startedDuringUndo)
        XCTAssertEqual(field.text, "So, um, text.")
        XCTAssertEqual(controller.phase, .idle)
    }

    func testAFailedUndoOffersTheOriginal() async {
        let field = TyprRewriteField("So, um, text.")
        let controller = TyprRewriteController()
        var copied: String?
        controller.copy = { copied = $0 }
        await controller.start(target: field, rewrite: { _ in .rewritten("Text.") })?.value
        field.insertText(" More")
        let undone = await controller.undoRewrite(target: field)?.value
        XCTAssertEqual(undone, false)
        XCTAssertEqual(field.text, "Text. More")
        XCTAssertEqual(controller.notice?.detail, TyprRewrite.Message.undoFailed)
        XCTAssertNil(copied)
        XCTAssertTrue(controller.noticeTapped(target: field, dismiss: true), "✕ puts it away")
        XCTAssertNil(controller.original)
        XCTAssertNil(copied)
    }

    func testTheStripSaysUndoRewrite() async throws {
        let field = TyprRewriteField("So, um, text.")
        let view = FullKeyboardView(model: KeyboardViewModel(), target: field)
        XCTAssertNotNil(view.hexKey.onTyprCursor, "the key's slide left moves the cursor")
        XCTAssertNotNil(view.hexKey.onTyprSwipeDown, "and swipe down still switches keyboards")
        await view.typrRewrite.start(target: field, rewrite: { _ in .rewritten("Text.") })?.value
        XCTAssertEqual(field.text, "Text.")
        XCTAssertEqual(view.stripView.typrUndoTitle, TyprRewrite.Message.undoRewrite)
        XCTAssertTrue(view.typrUndoRewrite())
        try await waitUntil { field.text == "So, um, text." }
        XCTAssertEqual(view.stripView.typrUndoTitle, String(localized: "Undo dictation"))
        XCTAssertFalse(view.typrUndoRewrite(), "then Undo is the dictation's again")
    }

    func testTheKeyboardHoldsKeysAndSwipesWhileTheTextGoesIn() async {
        let field = TyprRewriteField("So, um, text.")
        let view = FullKeyboardView(model: KeyboardViewModel(), target: field)
        var held: [Bool] = []
        field.afterInsert = { held.append(!view.plane.isUserInteractionEnabled && !view.hexKey.isUserInteractionEnabled) }
        await view.typrRewrite.start(target: field, rewrite: { _ in .rewritten("Text.") })?.value
        XCTAssertEqual(held, [true])
        XCTAssertTrue(view.plane.isUserInteractionEnabled)
        XCTAssertTrue(view.hexKey.isUserInteractionEnabled)
    }

    func testALeftPressThroughTheKeyMovesTheCursorAndARightOneOpensTheMenu() {
        for (dx, left) in [(CGFloat(-30), true), (CGFloat(30), false)] {
            let key = HexKeyControl(frame: CGRect(x: 0, y: 0, width: 60, height: 44))
            key.typrJoinsSpace = true
            key.typrSwipeEnabled = { true }
            var cursor: [TyprJoinedCursor.Phase] = [], menus = 0, spaces = 0
            key.onTyprCursor = { phase, _ in cursor.append(phase) }
            key.onMenuOpen = { _ in menus += 1 }
            key.onTyprSpaceTap = { spaces += 1 }
            let end = TyprTouch(CGPoint(x: 30 + dx, y: 22))
            _ = key.beginTracking(TyprTouch(CGPoint(x: 30, y: 22)), with: nil)
            _ = key.continueTracking(TyprTouch(CGPoint(x: 30 + dx / 2, y: 22)), with: nil)
            _ = key.continueTracking(end, with: nil)
            key.endTracking(end, with: nil)
            XCTAssertEqual(cursor, left ? [.began, .ended] : [], "\(dx)")
            XCTAssertEqual(menus, left ? 0 : 1, "\(dx)")
            XCTAssertEqual(spaces, 0, "\(dx): no space typed")
        }
    }

    func testALeftSlideOnTheJoinedKeyNeverRewrites() {
        let settings = TyprSettings.shared
        let wasJoined = settings.joinedSpaceKey
        settings.joinedSpaceKey = true
        defer { settings.joinedSpaceKey = wasJoined }
        let field = TyprRewriteField("So, um, text.")
        TyprJoinedBottomRow.enabledOverride = nil
        let view = FullKeyboardView(model: KeyboardViewModel(), target: field)
        view.frame = CGRect(x: 0, y: 0, width: 402, height: 262)
        view.prepareForField()
        view.layoutIfNeeded()
        XCTAssertNotNil(TyprJoinedSpaceKey(layout: view.engine.layout, enabled: true))
        let key = view.hexKey
        XCTAssertTrue(key.typrJoinsSpace)
        let point = CGPoint(x: key.bounds.midX, y: key.bounds.midY)
        _ = key.beginTracking(TyprTouch(point), with: nil)
        _ = key.continueTracking(TyprTouch(CGPoint(x: point.x - 20, y: point.y)), with: nil)
        _ = key.continueTracking(TyprTouch(CGPoint(x: point.x - 60, y: point.y)), with: nil)
        key.endTracking(TyprTouch(CGPoint(x: point.x - 60, y: point.y)), with: nil)
        XCTAssertEqual(view.typrRewrite.phase, .idle)
        XCTAssertNil(view.typrRewrite.notice, "no rewrite, no notice")
        XCTAssertEqual(field.text, "So, um, text.")
        XCTAssertLessThan(field.cursor, "So, um, text.".utf16.count, "the cursor moved back")
    }

    func testTheMenuRowRewritesAndClosesTheMenu() throws {
        try XCTSkipIf(TyprRewriter.credentials() != nil, "a key is stored on this simulator")
        let model = KeyboardViewModel()
        let field = TyprRewriteField("Text.")
        let view = FullKeyboardView(model: model, target: field)
        model.hasFullAccess = false
        XCTAssertNil(view.typrMenuRewrite(), "no row without Full Access")
        model.hasFullAccess = true
        view.frame = CGRect(x: 0, y: 0, width: 402, height: 262)
        view.layoutIfNeeded()
        view.debugShowStyleMenu()
        let menu = try XCTUnwrap(view.subviews.compactMap { $0 as? HexStyleMenuView }.first)
        let rewrite = try XCTUnwrap(menu.onTyprRewrite, "the menu offers Rewrite with AI")
        rewrite()
        XCTAssertFalse(view.subviews.contains { $0 is HexStyleMenuView }, "picking it closes the menu")
        XCTAssertEqual(view.typrRewrite.notice?.detail, TyprRewrite.Message.noKey, "and starts the rewrite, which asks for a key")
        XCTAssertEqual(field.text, "Text.")
    }

    func testTheMenuRowIsPickedByHoldAndSlide() throws {
        let menu = HexStyleMenuView(frame: CGRect(x: 0, y: 0, width: 402, height: 262))
        menu.anchor = CGRect(x: 300, y: 200, width: 60, height: 44)
        var picked = 0
        menu.onTyprRewrite = { picked += 1 }
        menu.layoutIfNeeded()
        func find(in view: UIView) -> UIView? {
            if view is UIControl, view.accessibilityLabel == TyprRewrite.Message.menuRow { return view }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        let row = try XCTUnwrap(find(in: menu))
        menu.finishDrag(at: row.convert(CGPoint(x: row.bounds.midX, y: row.bounds.midY), to: menu))
        XCTAssertEqual(picked, 1)
    }

    private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 2) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
