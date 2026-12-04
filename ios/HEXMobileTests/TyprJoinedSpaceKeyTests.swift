import CoreGraphics
import UIKit
import XCTest
@testable import HEX

@MainActor
final class TyprJoinedSpaceKeyTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "TyprJoinedSpaceKeyTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func layouts(placement: HexKeyPlacement = .rightOfSpace, commaPeriodKeys: Bool = false) -> [KeyboardLayout] {
        var layouts: [KeyboardLayout] = []
        for width: CGFloat in [320, 375, 393, 402, 430, 440] {
            for phoneSize in [KeyboardPhoneSize.homeButton, .regular, .large] {
                for (globe, emoji) in [(false, false), (true, false), (false, true), (true, true)] {
                    for field in [KeyboardFieldKind.text, .webSearch] {
                        layouts.append(KeyboardLayout(
                            width: width, field: field, showsGlobe: globe, showsEmoji: emoji,
                            hexPlacement: placement, phoneSize: phoneSize, commaPeriodKeys: commaPeriodKeys
                        ))
                    }
                }
            }
        }
        for width: CGFloat in [667, 852, 932] {
            layouts.append(KeyboardLayout(width: width, orientation: .landscape, showsGlobe: true, showsEmoji: true, hexPlacement: placement))
        }
        layouts.append(KeyboardLayout(
            width: 801, showsGlobe: true, showsEmoji: true, posture: .unfoldedWide, windowInset: 75, hexPlacement: placement
        ))
        return layouts
    }

    // MARK: - Setting

    func testSettingDefaultsOffAndPersists() {
        let settings = TyprSettings(defaults: defaults)
        XCTAssertFalse(settings.joinedSpaceKey, "off while nothing is stored")
        settings.joinedSpaceKey = true
        XCTAssertTrue(TyprSettings(defaults: defaults).joinedSpaceKey)
        XCTAssertEqual(defaults.object(forKey: TyprSettings.joinedSpaceKeyKey) as? Bool, true)
        settings.joinedSpaceKey = false
        XCTAssertFalse(TyprSettings(defaults: defaults).joinedSpaceKey)
        XCTAssertFalse(TyprSettings(defaults: nil).joinedSpaceKey, "without the App Group")
    }

    func testOnPutsTheTyprKeyRightOfSpaceAndOffKeepsTheChosenPlace() {
        for chosen in HexKeyPlacement.allCases {
            XCTAssertEqual(TyprJoinedSpaceKey.placement(chosen, enabled: true), .rightOfSpace)
            XCTAssertEqual(TyprJoinedSpaceKey.placement(chosen, enabled: false), chosen)
        }
    }

    // MARK: - Joined keycap

    func testOffNeverJoins() {
        for layout in layouts() {
            XCTAssertNil(TyprJoinedSpaceKey(layout: layout, enabled: false))
        }
    }

    func testTyprKeyElsewhereNeverJoins() {
        for placement in [HexKeyPlacement.stripLeading, .stripTrailing, .leftOfSpace] {
            // The split keyboard keeps a bottom-row Typr key beside the right half's space bar either way.
            for layout in layouts(placement: placement) where layout.split == nil || placement.isInStrip {
                XCTAssertNil(TyprJoinedSpaceKey(layout: layout, enabled: true), "\(placement)")
            }
        }
    }

    func testJoinedKeycapOnlyConnectsAdjacentKeysWithoutChangingTargets() throws {
        var joinedCount = 0
        for layout in layouts() {
            guard let joined = TyprJoinedSpaceKey(layout: layout, enabled: true) else { continue }
            joinedCount += 1
            let typr = try XCTUnwrap(layout.key(.hex))
            let space = try XCTUnwrap(layout.keys.first { $0.kind == .space && $0.frame == joined.space })
            XCTAssertEqual(joined.typr, typr.frame)
            XCTAssertEqual(joined.frame, space.frame.union(typr.frame))
            XCTAssertEqual(joined.frame.height, space.frame.height)
            XCTAssertEqual(joined.radius, layout.metrics.cornerRadius)
            // Nothing between them on the row.
            for key in layout.keys where key.row == 3 && key != space && key != typr {
                XCTAssertFalse(key.frame.midX > space.frame.maxX && key.frame.midX < typr.frame.minX, "\(key.kind)")
            }
            // The seam is drawing only: the touch boundary stays the straight edge between the targets.
            let boundary = space.hitFrame.maxX
            XCTAssertEqual(layout.hitTest(CGPoint(x: boundary - 0.01, y: space.frame.midY))?.kind, .space)
            XCTAssertEqual(layout.hitTest(CGPoint(x: boundary + 0.01, y: space.frame.midY))?.kind, .hex)
            XCTAssertEqual(layout.hitTest(CGPoint(x: typr.frame.minX + 1, y: typr.frame.maxY - 1))?.kind, .hex)
            XCTAssertEqual(layout.hitTest(CGPoint(x: typr.frame.minX - 0.4 * typr.frame.height, y: typr.frame.maxY - 1))?.kind, .space,
                           "drawn as the Typr key's, below the seam, but space's to touch")
        }
        XCTAssertGreaterThan(joinedCount, 0)
        let iPhone = KeyboardLayout(width: 393, showsEmoji: true, hexPlacement: .rightOfSpace)
        XCTAssertNotNil(TyprJoinedSpaceKey(layout: iPhone, enabled: true), "the usual portrait iPhone keyboard joins")
    }

    func testAKeyBetweenSpaceAndTyprKeepsThemApart() {
        // Settings › Labs › Comma and period keys puts a period right of the space bar.
        var checked = 0
        for layout in layouts(commaPeriodKeys: true) {
            guard let typr = layout.key(.hex), typr.row == 3,
                  let space = layout.keys.filter({ $0.kind == .space && $0.row == 3 && $0.frame.maxX < typr.frame.minX })
                      .max(by: { $0.frame.maxX < $1.frame.maxX }),
                  layout.keys.contains(where: { $0.row == 3 && $0.frame.midX > space.frame.maxX && $0.frame.midX < typr.frame.minX })
            else { continue }
            checked += 1
            XCTAssertNil(TyprJoinedSpaceKey(layout: layout, enabled: true))
        }
        XCTAssertGreaterThan(checked, 0)
    }

    // MARK: - Seam geometry

    func testSeamSlopesFromTheTyprKeyIntoTheSpaceBar() throws {
        for layout in layouts() {
            guard let joined = TyprJoinedSpaceKey(layout: layout, enabled: true) else { continue }
            let cap = joined.typr
            let h = cap.height
            let seam = TyprJoinedSpaceKey.seam(cap: cap)
            XCTAssertEqual(seam.bounds.maxX, cap.minX + 0.05 * h, accuracy: 0.001, "leaves the top just inside the Typr key")
            XCTAssertEqual(seam.bounds.minX, cap.minX - 0.545 * h, accuracy: 0.001, "lands on the bottom inside the space bar")
            XCTAssertEqual(seam.bounds.minY, cap.minY, accuracy: 0.001)
            XCTAssertEqual(seam.bounds.maxY, cap.maxY, accuracy: 0.001)
            XCTAssertGreaterThan(seam.bounds.minX, joined.space.minX + joined.radius, "the seam stays inside the space bar")

            let region = TyprJoinedSpaceKey.typrRegion(cap: cap, radius: joined.radius)
            XCTAssertEqual(region.bounds.minX, cap.minX - 0.545 * h, accuracy: 0.001)
            XCTAssertEqual(region.bounds.maxX, cap.maxX, accuracy: 0.001)
            XCTAssertFalse(region.contains(CGPoint(x: cap.minX - 0.3 * h, y: cap.minY + 2)), "space's above the seam")
            XCTAssertTrue(region.contains(CGPoint(x: cap.minX - 0.3 * h, y: cap.maxY - 2)), "the Typr key's below it")
            XCTAssertTrue(region.contains(CGPoint(x: cap.midX, y: cap.midY)), "the mark sits in the Typr key's part")
        }
    }

    func testMechanicalSeamSlantsAcrossTheTouchBoundary() throws {
        for layout in layouts() {
            guard let joined = TyprJoinedSpaceKey(layout: layout, enabled: true),
                  let space = layout.keys.first(where: { $0.kind == .space && $0.frame == joined.space }) else { continue }
            let face = TyprMechanicalKeycap(isDark: false).faceRect(joined.frame)
            let middle = joined.mechanicalSeamX(atY: face.midY, face: face)
            XCTAssertEqual(middle, (joined.space.maxX + joined.typr.minX) / 2, accuracy: 0.001)
            XCTAssertEqual(middle, space.hitFrame.maxX, accuracy: 0.001, "crosses the touch boundary at the face's middle")
            let top = joined.mechanicalSeamX(atY: face.minY, face: face)
            let bottom = joined.mechanicalSeamX(atY: face.maxY, face: face)
            XCTAssertGreaterThan(top, middle, "leans into the Typr key at the top")
            XCTAssertLessThan(bottom, middle, "and into the space bar at the bottom")
            XCTAssertEqual(top - bottom, TyprMechanicalKeycap.seamSlant * face.height, accuracy: 0.001)
            XCTAssertLessThan(top + TyprMechanicalKeycap.seamGap / 2, joined.typr.maxX - joined.radius)
            XCTAssertGreaterThan(bottom - TyprMechanicalKeycap.seamGap / 2, joined.space.minX + joined.radius)
        }
    }

    func testDrawsInBothDesignsAndThemes() throws {
        let layout = KeyboardLayout(width: 393, showsEmoji: true, hexPlacement: .rightOfSpace)
        let joined = try XCTUnwrap(TyprJoinedSpaceKey(layout: layout, enabled: true))
        defer { TyprKeycaps.designOverride = nil }
        for mechanical in [false, true] {
            TyprKeycaps.designOverride = mechanical
            for isDark in [false, true] {
                for (space, typr) in [(false, false), (true, false), (false, true)] {
                    let image = UIGraphicsImageRenderer(bounds: joined.frame).image { renderer in
                        joined.draw(in: renderer.cgContext, palette: FullKeyboardPalette(isDark: isDark), spacePressed: space, typrPressed: typr)
                    }
                    XCTAssertEqual(image.size, joined.frame.size)
                }
            }
        }
    }

    // MARK: - Gestures

    func testQuickTapTypesASpaceOnlyWhenJoined() {
        var gesture = HexKeyGesture()
        gesture.touchDown(at: CGPoint(x: 20, y: 20))
        let output = gesture.touchUp()
        XCTAssertEqual(output, .tap)
        XCTAssertTrue(TyprJoinedSpaceKey.tapTypesSpace(output, joinsSpace: true))
        XCTAssertFalse(TyprJoinedSpaceKey.tapTypesSpace(output, joinsSpace: false), "apart, a tap dictates as upstream's does")
    }

    func testHoldStillDictates() {
        var gesture = HexKeyGesture()
        gesture.touchDown(at: CGPoint(x: 20, y: 20))
        let hold = gesture.holdElapsed()
        XCTAssertEqual(hold, .hold)
        XCTAssertFalse(TyprJoinedSpaceKey.tapTypesSpace(hold, joinsSpace: true))
        let release = gesture.touchUp()
        XCTAssertEqual(release, .release, "letting go finishes push to talk")
        XCTAssertFalse(TyprJoinedSpaceKey.tapTypesSpace(release, joinsSpace: true))
    }

    func testSwipeDownSwitchesToTheMinimalKeyboard() {
        var gesture = HexKeyGesture()
        var swipe = TyprKeySwipe()
        let origin = CGPoint(x: 20, y: 20)
        gesture.touchDown(at: origin)
        swipe.begin(at: origin)
        XCTAssertEqual(swipe.decide(at: CGPoint(x: 20, y: 50), state: gesture.state), .claim)
        gesture.cancel()
        XCTAssertFalse(TyprJoinedSpaceKey.tapTypesSpace(gesture.touchUp(), joinsSpace: true), "the claimed press types nothing")
    }

    func testOtherSlidesOpenTheMenu() {
        for (dx, dy) in [(-30, 0), (30, 0), (0, -30), (30, 30), (-30, 30)] as [(CGFloat, CGFloat)] {
            var gesture = HexKeyGesture()
            var swipe = TyprKeySwipe()
            let origin = CGPoint(x: 20, y: 20)
            gesture.touchDown(at: origin)
            swipe.begin(at: origin)
            let point = CGPoint(x: origin.x + dx, y: origin.y + dy)
            XCTAssertEqual(swipe.decide(at: point, state: gesture.state), .upstream, "\(dx), \(dy)")
            XCTAssertEqual(gesture.touchMoved(to: point), .openMenu, "\(dx), \(dy)")
            let release = gesture.touchUp()
            XCTAssertEqual(release, .releaseMenu)
            XCTAssertFalse(TyprJoinedSpaceKey.tapTypesSpace(release, joinsSpace: true))
        }
    }

    // MARK: - Tap types space through the space bar's path

    private func engine(_ target: FixtureTextTarget, clock: @escaping () -> TimeInterval) -> FullKeyboardEngine {
        target.autocapitalizationType = .none
        let engine = FullKeyboardEngine(target: target, autocorrect: AutocorrectEngine(learnedWords: LearnedWordsStore(defaults: defaults)))
        engine.width = 393
        engine.hexPlacement = .rightOfSpace
        engine.clock = clock
        engine.configureForField()
        return engine
    }

    func testTapTypesWhatTheSpaceBarTypes() throws {
        var now: TimeInterval = 100
        let viaSpace = FixtureTextTarget()
        let viaTypr = FixtureTextTarget()
        let spaceEngine = engine(viaSpace) { now }
        let typrEngine = engine(viaTypr) { now }
        let space = try XCTUnwrap(spaceEngine.layout.key(.space))
        let spacePoint = CGPoint(x: space.frame.midX, y: space.frame.midY)
        func tapLetters(_ text: String) {
            for engine in [spaceEngine, typrEngine] {
                for ch in text {
                    let key = engine.layout.key(.character(String(ch)))!
                    let point = CGPoint(x: key.frame.midX, y: key.frame.midY)
                    engine.touchBegan(id: 1, at: point)
                    engine.touchEnded(id: 1, at: point)
                }
            }
            now += 0.5
        }
        func tapSpace() {
            spaceEngine.touchBegan(id: 1, at: spacePoint)
            spaceEngine.touchEnded(id: 1, at: spacePoint)
            TyprJoinedSpaceKey.typeSpace(with: typrEngine, enabled: true)
            now += 0.1
        }
        tapLetters("hi")
        tapSpace()
        XCTAssertEqual(viaTypr.text, viaSpace.text)
        XCTAssertEqual(viaTypr.text.lowercased(), "hi ")
        tapSpace()
        XCTAssertEqual(viaTypr.text, viaSpace.text, "a second quick tap does what space's does (double-space period)")
        now += 2
        tapLetters("ok")
        tapSpace()
        XCTAssertEqual(viaTypr.text, viaSpace.text)
    }

    func testTapTypesNothingWhileOff() {
        let target = FixtureTextTarget()
        let keyboard = engine(target) { 100 }
        TyprJoinedSpaceKey.typeSpace(with: keyboard, enabled: false)
        XCTAssertEqual(target.text, "")
    }

    // MARK: - No microphone on a tap

    /// Drives `HexKeyControl`'s order: touch-down, then the hold timer or the lift. Returns the
    /// press times reported to `onPress` (which arms dictation and its microphone).
    private func pressesReported(joinsSpace: Bool, holds: Bool) -> [TimeInterval] {
        var gesture = HexKeyGesture()
        var press = TyprDeferredPress()
        var reported: [TimeInterval] = []
        gesture.touchDown(at: .zero)
        if let at = press.touchDown(at: 42, joinsSpace: joinsSpace) { reported.append(at) }
        if holds, gesture.holdElapsed() == .hold, let at = press.holdFired() { reported.append(at) }
        _ = gesture.touchUp()
        if gesture.holdElapsed() == .hold, let at = press.holdFired() { reported.append(at) }
        return reported
    }

    func testQuickJoinedTapNeverReportsThePress() {
        XCTAssertEqual(pressesReported(joinsSpace: true, holds: false), [], "no arm, no microphone for a space")
    }

    func testJoinedHoldReportsThePressOnceWithItsTouchDownTime() {
        XCTAssertEqual(pressesReported(joinsSpace: true, holds: true), [42])
    }

    func testApartThePressIsReportedAtTouchDownAsUpstream() {
        XCTAssertEqual(pressesReported(joinsSpace: false, holds: false), [42])
        XCTAssertEqual(pressesReported(joinsSpace: false, holds: true), [42], "not again when the hold fires")
    }

    func testAHeldBackPressIsDroppedByTheNextTouchDown() {
        var press = TyprDeferredPress()
        XCTAssertNil(press.touchDown(at: 1, joinsSpace: true))
        XCTAssertEqual(press.touchDown(at: 2, joinsSpace: false), 2)
        XCTAssertNil(press.holdFired())
    }
}
