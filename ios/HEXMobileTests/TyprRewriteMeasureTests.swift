import UIKit
import XCTest
@testable import HEX

/// A real UIKit text control in the test host, seen through `KeyboardTextTarget` as a keyboard
/// sees its field: in-process, so it measures the reader's and editor's own cost and UIKit's
/// text engine, not the cross-process proxy a keyboard extension talks to. `window` cuts what
/// it shows either side of the cursor, as hosts do.
@MainActor
private final class TextInputTarget: KeyboardTextTarget {
    let input: UIView & UITextInput
    var window: Int?
    var autocapitalizationType: UITextAutocapitalizationType? = .sentences
    var keyboardType: UIKeyboardType? = .default
    var returnKeyType: UIReturnKeyType? = .default
    var keyboardAppearance: UIKeyboardAppearance?
    var smartQuotesType: UITextSmartQuotesType?
    var smartDashesType: UITextSmartDashesType?

    init(_ input: UIView & UITextInput, window: Int?) {
        self.input = input
        self.window = window
    }

    private func text(from start: UITextPosition, to end: UITextPosition) -> String {
        input.textRange(from: start, to: end).flatMap { input.text(in: $0) } ?? ""
    }

    var hasText: Bool { input.hasText }
    var documentContextBeforeInput: String? {
        guard let range = input.selectedTextRange else { return nil }
        let before = text(from: input.beginningOfDocument, to: range.start)
        return window.map { String(before.suffix($0)) } ?? before
    }

    var documentContextAfterInput: String? {
        guard let range = input.selectedTextRange else { return nil }
        let after = text(from: range.end, to: input.endOfDocument)
        // As a real proxy answers at the end of the text.
        guard !after.isEmpty else { return nil }
        return window.map { String(after.prefix($0)) } ?? after
    }

    var selectedText: String? {
        guard let range = input.selectedTextRange, !range.isEmpty else { return nil }
        return input.text(in: range)
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        guard let range = input.selectedTextRange,
              let position = input.position(from: range.start, offset: offset) else { return }
        input.selectedTextRange = input.textRange(from: position, to: position)
    }

    func insertText(_ text: String) { input.insertText(text) }
    func deleteBackward() { input.deleteBackward() }
}

@MainActor
final class TyprRewriteMeasureTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.makeKeyAndVisible()
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
    }

    private static func prose(_ characters: Int, newlines: Bool) -> String {
        let sentences = [
            "Also, ähm, ich wollte nur kurz sagen, dass das Meeting am Freitag um 14:30 stattfindet.",
            "The notes are at https://example.com/notes and, um, they cover the the main points.",
            "Grüße an alle 👋🏽, und bitte denkt an die Folien für Anna.",
        ]
        var text = ""
        var index = 0
        while text.count < characters {
            text += sentences[index % sentences.count]
            index += 1
            text += newlines && index % 4 == 0 ? "\n\n" : " "
        }
        return String(text.prefix(characters))
    }

    private static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    /// Reads the whole field from its middle, replaces it, undoes it, and prints the timings.
    nonisolated private static func withoutFiller(_ text: String) -> String {
        text.replacingOccurrences(of: "ähm, ", with: "").replacingOccurrences(of: "um, ", with: "")
            .replacingOccurrences(of: "the the", with: "the")
    }

    /// Every word changed: the sentences reversed, so the diff saves nothing.
    nonisolated private static func reworded(_ text: String) -> String {
        String(text.split(separator: " ").reversed().joined(separator: " ").prefix(text.count * 2 / 3))
    }

    private func measure(
        _ name: String, _ input: UIView & UITextInput, text: String, window shown: Int?,
        rewrite: (String) -> String = TyprRewriteMeasureTests.withoutFiller
    ) async throws {
        let target = TextInputTarget(input, window: shown)
        let middle = text.utf16.count / 2
        let start = try XCTUnwrap(input.position(from: input.beginningOfDocument, offset: middle))
        input.selectedTextRange = input.textRange(from: start, to: start)
        let clock = ContinuousClock()
        let t0 = clock.now
        let read = await TyprRewriteReader(target: target).read()
        let t1 = clock.now
        guard case .scope(let scope) = read else {
            print("TYPR-MEASURE \(name) chars=\(text.count) window=\(shown.map(String.init) ?? "all") read=refused")
            return XCTFail("\(name): refused \(read)")
        }
        XCTAssertEqual(scope.kind, .field, name)
        XCTAssertEqual(scope.text, text, "\(name): read whole")
        let rewritten = rewrite(text)
        let hunks = TyprRewriteDiff.hunks(from: text, to: rewritten)
        let deleted = hunks.reduce(0) { $0 + $1.end - $1.start }
        let edit = await TyprRewriteEditor(target: target).replace(scope, with: rewritten)
        let undo = try edit.get()
        let t2 = clock.now
        let replaced = input.text(in: try XCTUnwrap(input.textRange(from: input.beginningOfDocument, to: input.endOfDocument)))
        XCTAssertEqual(replaced, rewritten, "\(name): replaced")
        let undone = await TyprRewriteEditor(target: target).undo(undo)
        let t3 = clock.now
        let restored = input.text(in: try XCTUnwrap(input.textRange(from: input.beginningOfDocument, to: input.endOfDocument)))
        let cursor = input.selectedTextRange.map { input.offset(from: input.beginningOfDocument, to: $0.start) }
        XCTAssertTrue(undone, name)
        XCTAssertEqual(restored, text, "\(name): undo restores exactly")
        XCTAssertEqual(cursor, middle, "\(name): and the cursor")
        print(String(
            format: "TYPR-MEASURE %@ chars=%d window=%@ hunks=%d deleted=%d read=%.1fms replace=%.1fms undo=%.1fms whole=%@ exact=%@",
            name, text.count, shown.map(String.init) ?? "all", hunks.count, deleted, Self.ms(t1 - t0), Self.ms(t2 - t1), Self.ms(t3 - t2),
            scope.text == text ? "yes" : "no", restored == text && cursor == middle ? "yes" : "no"
        ))
    }

    /// The full matrix takes about 90 s: run it with `TYPR_MEASURE=1` in the test environment
    /// (`TEST_RUNNER_TYPR_MEASURE=1` for xcodebuild).
    private var measuresAll: Bool { ProcessInfo.processInfo.environment["TYPR_MEASURE"] == "1" }

    private func host<Input: UIView & UITextInput>(_ input: Input, _ body: (Input) async throws -> Void) async rethrows {
        window.addSubview(input)
        input.becomeFirstResponder()
        try await body(input)
        input.resignFirstResponder()
        input.removeFromSuperview()
    }

    func testTextViewReadReplaceUndo() async throws {
        let sizes = measuresAll ? [500, 2000, 6000] : [500]
        for characters in sizes {
            for shown in [nil, 200] as [Int?] {
                let text = Self.prose(characters, newlines: true)
                let view = UITextView(frame: CGRect(x: 0, y: 100, width: 390, height: 300))
                view.text = text
                try await host(view) { try await measure("UITextView", $0, text: text, window: shown) }
            }
        }
        guard measuresAll else { return }
        for characters in [500, 2000] {
            let text = Self.prose(characters, newlines: true)
            let view = UITextView(frame: CGRect(x: 0, y: 100, width: 390, height: 300))
            view.text = text
            try await host(view) { try await measure("UITextView-reworded", $0, text: text, window: 200, rewrite: Self.reworded) }
        }
    }

    func testTextFieldReadReplaceUndo() async throws {
        for characters in measuresAll ? [500, 2000] : [500] {
            for shown in [nil, 200] as [Int?] {
                let text = Self.prose(characters, newlines: false)
                let field = UITextField(frame: CGRect(x: 0, y: 100, width: 390, height: 44))
                field.text = text
                try await host(field) { try await measure("UITextField", $0, text: text, window: shown) }
            }
        }
    }
}
