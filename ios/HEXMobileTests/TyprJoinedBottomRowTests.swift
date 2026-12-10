import CoreGraphics
import UIKit
import XCTest
@testable import HEX

@MainActor
final class TyprJoinedBottomRowTests: XCTestCase {
    override func setUp() async throws {
        TyprJoinedBottomRow.enabledOverride = true
    }

    override func tearDown() async throws {
        TyprJoinedBottomRow.enabledOverride = nil
    }

    private let fields: [KeyboardFieldKind] = [.text, .url, .email, .webSearch]
    private let layers: [KeyboardLayer] = [.letters, .numbers, .symbols]

    /// Every iPhone keyboard with a space bar: each field and page, every iPhone width and size,
    /// with and without the globe and emoji keys, turned, every language, the Labs keys, and
    /// the Duo's cover, split and joined keyboards.
    private func layouts() -> [(name: String, layout: KeyboardLayout)] {
        var all: [(String, KeyboardLayout)] = []
        for field in fields {
            for layer in layers {
                for (globe, emoji) in [(false, false), (true, false), (false, true), (true, true)] {
                    for width: CGFloat in [320, 375, 393, 402, 430, 440] {
                        for size in [KeyboardPhoneSize.homeButton, .regular, .large] {
                            all.append(("\(field) \(layer) \(width) \(size) globe \(globe) emoji \(emoji)", KeyboardLayout(
                                width: width, layer: layer, field: field, showsGlobe: globe, showsEmoji: emoji,
                                hexPlacement: .rightOfSpace, phoneSize: size
                            )))
                        }
                    }
                    for width: CGFloat in [568, 667, 852, 932] {
                        all.append(("\(field) \(layer) landscape \(width) globe \(globe) emoji \(emoji)", KeyboardLayout(
                            width: width, orientation: .landscape, layer: layer, field: field,
                            showsGlobe: globe, showsEmoji: emoji, hexPlacement: .rightOfSpace
                        )))
                    }
                }
                all.append(("\(field) \(layer) cover", KeyboardLayout(
                    width: 466, layer: layer, field: field, showsGlobe: true, posture: .cover, hexPlacement: .rightOfSpace
                )))
                all.append(("\(field) \(layer) cover turned", KeyboardLayout(
                    width: 528, orientation: .landscape, layer: layer, field: field, showsGlobe: true, posture: .cover,
                    windowInset: 75, hexPlacement: .rightOfSpace
                )))
                for joins in [false, true] {
                    all.append(("\(field) \(layer) unfolded joins \(joins)", KeyboardLayout(
                        width: 801, layer: layer, field: field, showsGlobe: true, showsEmoji: true, posture: .unfoldedWide,
                        windowInset: 75, hexPlacement: .rightOfSpace, joinsUnfoldedKeyboard: joins
                    )))
                }
                all.append(("\(field) \(layer) unfolded turned", KeyboardLayout(
                    width: 669, layer: layer, field: field, showsGlobe: true, showsEmoji: true, posture: .unfoldedTall,
                    hexPlacement: .rightOfSpace
                )))
            }
            for language in KeyboardLanguage.allCases {
                for letters in [nil, KeyboardLetterLayout.dvorak] {
                    all.append(("\(field) \(language) \(String(describing: letters))", KeyboardLayout(
                        width: 393, field: field, showsEmoji: true, language: language, letters: letters,
                        hexPlacement: .rightOfSpace, dvorakPunctuation: true
                    )))
                }
            }
            for width: CGFloat in [320, 375, 402] {
                all.append(("\(field) comma and period \(width)", KeyboardLayout(
                    width: width, field: field, showsGlobe: true, showsEmoji: true, hexPlacement: .rightOfSpace, commaPeriodKeys: true
                )))
            }
        }
        return all
    }

    /// The width `TyprJoinedBottomRow` measures the minimums in: a letter on a 10-key row, or the split's keycap.
    private func keyWidth(_ layout: KeyboardLayout) -> CGFloat {
        if layout.isSplit { return SplitGeometry.keyWidth }
        return KeyboardLayout.letterWidth(innerWidth: layout.width - 2 * layout.horizontalInset, metrics: layout.metrics)
    }

    /// The bottom row's keys on the joined unit's side (the right half when split), left to right.
    private func bottomRow(_ layout: KeyboardLayout, from minX: CGFloat = -.infinity) -> [KeyboardKey] {
        layout.keys.filter { $0.row == 3 && $0.frame.minX >= minX }.sorted { $0.frame.minX < $1.frame.minX }
    }

    // MARK: - Every keyboard with a space bar

    func testEveryBottomRowWithASpaceBarJoinsWithTheFieldKeysOutside() throws {
        let all = layouts()
        var joined = 0
        for (name, layout) in all {
            guard layout.keys.contains(where: { $0.kind == .space && $0.row == 3 }) else {
                XCTFail("\(name): no space bar")
                continue
            }
            let unit = try XCTUnwrap(TyprJoinedSpaceKey(layout: layout, enabled: true), "\(name): no joined unit")
            joined += 1
            let row = bottomRow(layout, from: unit.space.minX)
            XCTAssertEqual(row.first?.kind, .space, name)
            XCTAssertEqual(row.dropFirst().first?.kind, .hex, "\(name): the Typr key right beside space")
            for key in row where key.character != nil {
                XCTAssertGreaterThan(key.frame.minX, unit.typr.maxX, "\(name): \(key.label) outside the unit")
            }
        }
        XCTAssertEqual(joined, all.count)
    }

    func testBottomRowWidthsAddUpAndKeepTheMinimum() {
        for (name, layout) in layouts() {
            guard let unit = TyprJoinedSpaceKey(layout: layout, enabled: true) else { continue }
            let right = layout.width - layout.horizontalInset - layout.metrics.side
            let row = bottomRow(layout, from: unit.space.minX)
            for (a, b) in zip(row, row.dropFirst()) {
                XCTAssertGreaterThan(b.frame.minX - a.frame.maxX, 2, "\(name): \(a.label) and \(b.label) apart")
            }
            XCTAssertEqual(row.last?.frame.maxX ?? 0, right, accuracy: 0.01, "\(name): the row ends at the margin")
            let w = keyWidth(layout)
            let extras = row.filter { $0.character != nil }
            let floor = TyprJoinedBottomRow.minimumExtraKeys * w
            for key in extras {
                XCTAssertGreaterThanOrEqual(key.frame.width, floor - 0.01, "\(name): \(key.label) no narrower than its floor")
            }
            let minimum = TyprJoinedBottomRow.minimumUnitWidth(keyWidth: w, gap: unit.typr.minX - unit.space.maxX, typrWidth: unit.typr.width)
            XCTAssertTrue(
                unit.frame.width >= minimum - 0.01 || extras.allSatisfy { $0.frame.width <= floor + 0.01 },
                "\(name): the unit is \(unit.frame.width) pt, its minimum \(minimum) pt"
            )
        }
    }

    func testTheSEURLRowWithGlobeAndEmojiFitsTheWidth() throws {
        let layout = KeyboardLayout(
            width: 375, field: .url, showsGlobe: true, showsEmoji: true, hexPlacement: .rightOfSpace, phoneSize: .homeButton
        )
        let unit = try XCTUnwrap(TyprJoinedSpaceKey(layout: layout, enabled: true))
        let row = bottomRow(layout)
        XCTAssertEqual(row.map(\.label), ["123", "globe", "emoji", "space", "hex", ".", "/", "return"])
        XCTAssertEqual(try XCTUnwrap(row.last).frame.maxX, 375 - layout.metrics.side, accuracy: 0.01)
        let w = keyWidth(layout)
        XCTAssertLessThan(unit.space.width, TyprJoinedBottomRow.minimumSpaceKeys * w, "too short a row for the minimum")
        XCTAssertGreaterThan(unit.space.width, w, "space still wider than a letter")
        for key in row where key.character != nil {
            XCTAssertEqual(key.frame.width, TyprJoinedBottomRow.minimumExtraKeys * w, accuracy: 0.01, "\(key.label) gave way first")
        }
    }

    func testFieldKeysFollowTheTyprKey() {
        let expected: [(KeyboardFieldKind, [String])] = [
            (.text, ["123", "emoji", "space", "hex", "return"]),
            (.url, ["123", "emoji", "space", "hex", ".", "/", "return"]),
            (.email, ["123", "emoji", "space", "hex", "@", ".", "return"]),
            (.webSearch, ["123", "emoji", "space", "hex", ".", "return"]),
        ]
        for (field, labels) in expected {
            for width: CGFloat in [320, 393, 440] {
                let layout = KeyboardLayout(width: width, field: field, showsEmoji: true, hexPlacement: .rightOfSpace)
                XCTAssertEqual(bottomRow(layout).map(\.label), labels, "\(field) \(width)")
            }
        }
    }

    func testOffKeepsUpstreamsRow() {
        TyprJoinedBottomRow.enabledOverride = false
        let url = KeyboardLayout(width: 393, field: .url, showsEmoji: true, hexPlacement: .rightOfSpace)
        XCTAssertEqual(bottomRow(url).map(\.label), ["123", "emoji", "space", ".", "/", "hex", "return"])
        XCTAssertNil(TyprJoinedSpaceKey(layout: url, enabled: true))
    }

    func testNumberPadsHaveNoSpaceBarAndKeepTheTyprKeyInTheStrip() {
        for field in [KeyboardFieldKind.numberPad, .decimalPad] {
            for width: CGFloat in [320, 393, 440] {
                let layout = KeyboardLayout(width: width, field: field, hexPlacement: .rightOfSpace)
                XCTAssertFalse(layout.keys.contains { $0.kind == .space }, "\(field)")
                XCTAssertEqual(layout.key(.hex)?.row, -1, "\(field)")
            }
        }
    }

    func testArrangedMovesOnlyWhatSplitsTheUnit() {
        let gap: CGFloat = 6
        let row: [(kind: KeyKind, frame: CGRect)] = [
            (.space, CGRect(x: 0, y: 0, width: 100, height: 42)),
            (.hex, CGRect(x: 106, y: 0, width: 40, height: 42)),
            (.returnKey, CGRect(x: 152, y: 0, width: 60, height: 42)),
        ]
        XCTAssertNil(TyprJoinedBottomRow.arranged(row, right: 212, keyWidth: 30, gap: gap, enabled: true))
        let split: [(kind: KeyKind, frame: CGRect)] = [
            (.space, CGRect(x: 0, y: 0, width: 100, height: 42)),
            (.character("."), CGRect(x: 106, y: 0, width: 30, height: 42)),
            (.hex, CGRect(x: 142, y: 0, width: 40, height: 42)),
            (.returnKey, CGRect(x: 188, y: 0, width: 60, height: 42)),
        ]
        XCTAssertNil(TyprJoinedBottomRow.arranged(split, right: 248, keyWidth: 30, gap: gap, enabled: false))
        let moved = TyprJoinedBottomRow.arranged(split, right: 248, keyWidth: 30, gap: gap, enabled: true)
        XCTAssertEqual(moved, [
            CGRect(x: 0, y: 0, width: 100, height: 42),
            CGRect(x: 152, y: 0, width: 30, height: 42),
            CGRect(x: 106, y: 0, width: 40, height: 42),
            CGRect(x: 188, y: 0, width: 60, height: 42),
        ])
    }

    // MARK: - The real key in URL and email fields

    private func keyboard(_ type: UIKeyboardType) throws -> (FullKeyboardView, FixtureTextTarget, KeyboardViewModel) {
        let t0 = 40_000.0
        let model = KeyboardViewModel()
        model.applyBridgeState(
            hasFullAccess: true,
            snapshot: KeyboardSnapshot(state: .failed, heartbeat: t0, expiresAt: t0 + 900, message: "", messageAt: t0),
            isModelInstalled: true, style: .polished, now: t0 + 1, animated: false
        )
        XCTAssertEqual(model.route, .warm)
        let target = FixtureTextTarget(text: "example")
        target.keyboardType = type
        let full = FullKeyboardView(model: model, target: target)
        full.frame = CGRect(x: 0, y: 0, width: 402, height: 262)
        full.prepareForField()
        full.layoutIfNeeded()
        return (full, target, model)
    }

    func testAllSixJoinedKeyGesturesWorkInURLAndEmailFields() throws {
        let settings = TyprSettings.shared
        let wasJoined = settings.joinedSpaceKey
        settings.joinedSpaceKey = true
        TyprJoinedBottomRow.enabledOverride = nil
        defer {
            settings.joinedSpaceKey = wasJoined
            TyprKeyboardModeToggle.shared.reset()
        }
        for (type, field) in [(UIKeyboardType.URL, KeyboardFieldKind.url), (.emailAddress, .email)] {
            let (full, target, model) = try keyboard(type)
            XCTAssertEqual(full.engine.layout.field, field)
            XCTAssertNotNil(TyprJoinedSpaceKey(layout: full.engine.layout, enabled: true), "\(field)")
            let key = full.hexKey
            XCTAssertTrue(key.typrJoinsSpace, "\(field)")
            let point = CGPoint(x: key.bounds.midX, y: key.bounds.midY)
            func at(_ dx: CGFloat, _ dy: CGFloat) -> TyprTouch { TyprTouch(CGPoint(x: point.x + dx, y: point.y + dy)) }
            var starts = 0, stops = 0
            model.onDictateTap = { starts += 1 }
            model.onStopTap = { stops += 1 }

            _ = key.beginTracking(at(0, 0), with: nil)
            key.endTracking(at(0, 0), with: nil)
            XCTAssertEqual(target.text, "example ", "\(field): tap")
            XCTAssertEqual(starts, 0, "\(field): a tap never opens the microphone")

            // A slide left moves the cursor, as a held space bar does.
            _ = key.beginTracking(at(0, 0), with: nil)
            _ = key.continueTracking(at(-15, 0), with: nil)
            XCTAssertTrue(full.engine.isTrackpadActive, "\(field): slide left is the trackpad")
            _ = key.continueTracking(at(-60, 0), with: nil)
            key.endTracking(at(-60, 0), with: nil)
            XCTAssertFalse(full.engine.isTrackpadActive)
            XCTAssertLessThan(target.cursorIndex, "example ".count, "\(field): slide left moves the cursor back")
            XCTAssertNil(full.typrRewrite.notice, "\(field): slide left never rewrites")
            XCTAssertEqual(target.text, "example ", "\(field): nothing typed")
            XCTAssertEqual(starts, 0, "\(field): slide left never opens the microphone")

            func menuIsOpen() -> Bool { full.subviews.contains { $0 is HexStyleMenuView } }
            XCTAssertFalse(menuIsOpen())
            _ = key.beginTracking(at(0, 0), with: nil)
            _ = key.continueTracking(at(15, 0), with: nil)
            _ = key.continueTracking(at(30, 0), with: nil)
            XCTAssertTrue(menuIsOpen(), "\(field): swipe right opens the style menu")
            key.endTracking(at(30, 0), with: nil)
            full.dismissStyleMenu()
            XCTAssertEqual(target.text, "example ", "\(field): nothing typed")
            XCTAssertEqual(starts, 0, "\(field): swipe right never opens the microphone")

            let held = expectation(description: "hold \(field)")
            let onHold = key.onHold
            key.onHold = { onHold?(); held.fulfill() }
            _ = key.beginTracking(at(0, 0), with: nil)
            wait(for: [held], timeout: 5)
            key.onHold = onHold
            XCTAssertEqual(starts, 1, "\(field): hold starts dictating")
            key.endTracking(at(0, 0), with: nil)
            XCTAssertEqual(stops, 1, "\(field): the lift finishes it")

            _ = key.beginTracking(at(0, 0), with: nil)
            _ = key.continueTracking(at(0, -TyprKeySwipe.minUpDistance), with: nil)
            key.endTracking(at(0, -TyprKeySwipe.minUpDistance), with: nil)
            XCTAssertEqual(starts, 2, "\(field): swipe up dictates")
            XCTAssertEqual(stops, 1, "\(field): locked, the lift finishes nothing")

            TyprKeyboardModeToggle.shared.reset()
            _ = key.beginTracking(at(0, 0), with: nil)
            _ = key.continueTracking(at(0, 30), with: nil)
            key.endTracking(at(0, 30), with: nil)
            XCTAssertTrue(TyprKeyboardModeToggle.shared.forcesMinimal, "\(field): swipe down")
        }
    }
}
