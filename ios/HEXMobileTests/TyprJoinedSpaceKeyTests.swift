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
            XCTAssertEqual(joined.frame.height, space.frame.height, accuracy: 0.001)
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

    /// One press as `HexKeyControl` runs it: touch-down at the origin, `moveTo` before the hold,
    /// the hold timer when `holdFor` reaches `holdDuration`, `slideTo` after it, then the lift.
    /// Returns what the lift does and the press times reported to `onPress` (which arms
    /// dictation and its microphone).
    private func press(
        joinsSpace: Bool, holdFor: TimeInterval?, moveTo point: CGPoint? = nil, slideTo slide: [CGPoint] = []
    ) -> (HexKeyGesture.Output, TyprHoldToTalk.Release?, [TimeInterval]) {
        var gesture = HexKeyGesture()
        var hold = TyprHoldToTalk()
        var reported: [TimeInterval] = []
        gesture.touchDown(at: .zero)
        if let at = hold.touchDown(pressedAt: 42, at: .zero, joinsSpace: joinsSpace) { reported.append(at) }
        if let point {
            XCTAssertFalse(hold.moved(to: point), "nothing locks before the hold")
            _ = gesture.touchMoved(to: point)
        }
        if (holdFor ?? 0.05) >= HexKeyGesture.holdDuration, gesture.holdElapsed() == .hold, let at = hold.holdFired() {
            reported.append(at)
        }
        for point in slide {
            _ = hold.moved(to: point)
            XCTAssertEqual(gesture.touchMoved(to: point), .ignored, "upstream ignores moves after the hold")
        }
        let output = gesture.touchUp()
        if gesture.holdElapsed() == .hold, let at = hold.holdFired() { reported.append(at) }
        return (output, hold.release(output), reported)
    }

    func testQuickJoinedTapTypesASpaceAndNeverArmsTheMicrophone() {
        let (output, release, reported) = press(joinsSpace: true, holdFor: nil)
        XCTAssertEqual(output, .tap)
        XCTAssertEqual(release, .typeSpace)
        XCTAssertEqual(reported, [], "no onPress, so no arm and no microphone for a space")
    }

    func testJoinedHoldIsPushToTalkHoweverLong() {
        for holdFor in [HexKeyGesture.holdDuration, 0.4, 1, 1.5, 5] as [TimeInterval] {
            let (output, release, reported) = press(joinsSpace: true, holdFor: holdFor)
            XCTAssertEqual(output, .release)
            XCTAssertEqual(release, .pushToTalk, "held \(holdFor) s")
            XCTAssertEqual(reported, [42], "the held-back press, with its touch-down time, once the hold fires")
        }
    }

    func testSlidingUpWhileDictatingLocksHandsFree() {
        let lock = TyprHoldToTalk.lockDistance
        XCTAssertEqual(lock, 50)
        for path in [[CGPoint(x: 0, y: -lock)], [CGPoint(x: 4, y: -20), CGPoint(x: 8, y: -lock - 30)]] {
            let (output, release, reported) = press(joinsSpace: true, holdFor: 0.4, slideTo: path)
            XCTAssertEqual(output, .release)
            XCTAssertEqual(release, .latch, "\(path)")
            XCTAssertEqual(reported, [42])
        }
        let (_, release, _) = press(joinsSpace: true, holdFor: 0.4, slideTo: [CGPoint(x: 0, y: -lock), .zero])
        XCTAssertEqual(release, .latch, "sliding back down after the lock keeps it")
    }

    func testSlidesShortOfTheLockStayPushToTalk() {
        let lock = TyprHoldToTalk.lockDistance
        for path in [[CGPoint(x: 0, y: -(lock - 1))], [CGPoint(x: 40, y: 0)], [CGPoint(x: -40, y: -10)], [CGPoint(x: 0, y: 60)]] {
            let (_, release, _) = press(joinsSpace: true, holdFor: 0.4, slideTo: path)
            XCTAssertEqual(release, .pushToTalk, "\(path)")
        }
    }

    func testLockProgressAndOnlyTheCrossingMoveLocks() {
        var hold = TyprHoldToTalk()
        _ = hold.touchDown(pressedAt: 1, at: CGPoint(x: 10, y: 10), joinsSpace: true)
        XCTAssertFalse(hold.moved(to: CGPoint(x: 10, y: -90)), "not before the hold")
        XCTAssertEqual(hold.lockProgress, 0)
        _ = hold.holdFired()
        XCTAssertFalse(hold.moved(to: CGPoint(x: 10, y: -15)))
        XCTAssertEqual(hold.lockProgress, 0.5, accuracy: 0.001)
        XCTAssertTrue(hold.moved(to: CGPoint(x: 10, y: -40)))
        XCTAssertFalse(hold.moved(to: CGPoint(x: 10, y: -60)), "the lock reports once")
        XCTAssertTrue(hold.isLocked)
        _ = hold.touchDown(pressedAt: 2, at: .zero, joinsSpace: true)
        XCTAssertFalse(hold.isLocked, "the next press starts unlocked")
    }

    func testApartEverythingIsUpstreams() {
        for holdFor: TimeInterval? in [nil, 0.6, 3] {
            let (_, release, reported) = press(joinsSpace: false, holdFor: holdFor, slideTo: holdFor == nil ? [] : [CGPoint(x: 0, y: -80)])
            XCTAssertNil(release, "upstream's tap dictates and its hold is push to talk, slide or not")
            XCTAssertEqual(reported, [42], "reported at touch-down, as upstream, and not again")
        }
    }

    func testAHeldBackPressIsDroppedByTheNextTouchDown() {
        var hold = TyprHoldToTalk()
        XCTAssertNil(hold.touchDown(pressedAt: 1, at: .zero, joinsSpace: true))
        XCTAssertEqual(hold.touchDown(pressedAt: 2, at: .zero, joinsSpace: false), 2)
        XCTAssertNil(hold.holdFired())
    }

    func testSwipeDownSwitchesToTheMinimalKeyboard() {
        var gesture = HexKeyGesture()
        var swipe = TyprKeySwipe()
        var hold = TyprHoldToTalk()
        let origin = CGPoint(x: 20, y: 20)
        gesture.touchDown(at: origin)
        swipe.begin(at: origin)
        XCTAssertNil(hold.touchDown(pressedAt: 1, at: origin, joinsSpace: true))
        XCTAssertEqual(swipe.decide(at: CGPoint(x: 20, y: 50), state: gesture.state, joinsSpace: true), .claim)
        gesture.cancel()
        XCTAssertNil(hold.release(gesture.touchUp()), "the claimed press types nothing")
    }

    func testQuickSwipeUpDictatesLockedWithoutTheHold() {
        let up = TyprKeySwipe.minUpDistance
        XCTAssertEqual(up, 40)
        for end in [CGPoint(x: 0, y: -up), CGPoint(x: 20, y: -up), CGPoint(x: -6, y: -90)] {
            var gesture = HexKeyGesture()
            var swipe = TyprKeySwipe()
            var hold = TyprHoldToTalk()
            gesture.touchDown(at: .zero)
            swipe.begin(at: .zero)
            XCTAssertNil(hold.touchDown(pressedAt: 42, at: .zero, joinsSpace: true))
            XCTAssertEqual(swipe.decide(at: CGPoint(x: end.x / 2, y: -up / 2), state: gesture.state, joinsSpace: true), .wait,
                           "no menu on the way up")
            XCTAssertEqual(swipe.decide(at: end, state: gesture.state, joinsSpace: true), .lock, "\(end)")
            gesture.cancel()
            XCTAssertEqual(hold.startLocked(), 42, "the held-back press, at once, with no holdDuration")
            XCTAssertTrue(hold.isDictating)
            XCTAssertTrue(hold.isLocked)
            XCTAssertEqual(gesture.holdElapsed(), .ignored, "the hold timer never fires on top")
            XCTAssertNil(hold.release(gesture.touchUp()), "the lift finishes nothing: Done does")
        }
    }

    func testUpOnAKeyNotJoinedOpensTheMenu() {
        var swipe = TyprKeySwipe()
        swipe.begin(at: .zero)
        XCTAssertEqual(swipe.decide(at: CGPoint(x: 0, y: -60), state: .pressing), .upstream)
    }

    private func joinedSwipe(_ dx: CGFloat, _ dy: CGFloat) -> TyprKeySwipe.Decision {
        var swipe = TyprKeySwipe()
        swipe.begin(at: .zero)
        return swipe.decide(at: CGPoint(x: dx, y: dy), state: .pressing, joinsSpace: true)
    }

    func testRightOpensTheMenuEvenSlanted() {
        for (dx, dy) in [(30, 0), (30, 15), (30, -10)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(joinedSwipe(dx, dy), .upstream, "\(dx), \(dy)")
            let (output, release, reported) = press(joinsSpace: true, holdFor: nil, moveTo: CGPoint(x: dx, y: dy))
            XCTAssertEqual(output, .releaseMenu, "\(dx), \(dy)")
            XCTAssertNil(release)
            XCTAssertEqual(reported, [])
        }
    }

    func testLeftMovesTheCursorEvenSlantedAndNeverRewrites() {
        for (dx, dy) in [(-30, 0), (-30, 10), (-30, -15), (-TyprKeySwipe.minDistance, 0)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(joinedSwipe(dx, dy), .cursor, "\(dx), \(dy)")
            XCTAssertEqual(swipeJoinedKey(dx, dy), ["keyDown", "abandon", "cursor began", "cursor ended"], "\(dx), \(dy)")
        }
        XCTAssertEqual(joinedSwipe(-(HexKeyGesture.slop + 2), 0), .wait, "past the slop, short of 16 pt: no menu yet")
        XCTAssertEqual(swipeJoinedKey(-(HexKeyGesture.slop + 2), 0), ["keyDown", "space"], "a tap's drift still types a space")
        XCTAssertEqual(joinedSwipe(-HexKeyGesture.slop + 1, 0), .upstream, "within the slop: still a tap")
        var swipe = TyprKeySwipe()
        swipe.begin(at: .zero)
        XCTAssertEqual(swipe.decide(at: CGPoint(x: -30, y: 0), state: .pressing), .upstream, "apart from space, left opens the menu")
    }

    func testALeftSlideKeepsTheCursorUntilTheLift() {
        let key = JoinedKey()
        key.down()
        key.move(-20, 0)
        key.move(-40, 8)
        key.move(25, -20)
        XCTAssertEqual(key.events, ["keyDown", "abandon", "cursor began", "cursor moved", "cursor moved"],
                       "once it moves the cursor, no menu, lock or keyboard switch")
        XCTAssertEqual(key.control.typrCursor.offset, CGVector(dx: 45, dy: -20), "from where the slide took over")
        key.up()
        XCTAssertEqual(key.events.last, "cursor ended", "the lift types no space")
        XCTAssertFalse(key.control.typrCursor.isActive)

        let cancelled = JoinedKey()
        cancelled.down()
        cancelled.move(-30, 0)
        cancelled.cancel()
        XCTAssertEqual(cancelled.events, ["keyDown", "abandon", "cursor began", "cursor cancelled"])
    }

    func testWithoutFullAccessOnlyTheLeftSlideIsOurs() {
        var swipe = TyprKeySwipe()
        swipe.begin(at: .zero)
        func decide(_ dx: CGFloat, _ dy: CGFloat) -> TyprKeySwipe.Decision {
            swipe.decide(at: CGPoint(x: dx, y: dy), state: .pressing, joinsSpace: true, enabled: false)
        }
        XCTAssertEqual(decide(-30, 0), .cursor, "the trackpad needs no Full Access")
        XCTAssertEqual(decide(-(HexKeyGesture.slop + 2), 0), .wait)
        for (dx, dy) in [(30, 0), (0, -60), (0, 30), (30, 30)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(decide(dx, dy), .upstream, "\(dx), \(dy): the menu, which says Full Access is needed")
        }
        XCTAssertEqual(swipe.decide(at: CGPoint(x: 0, y: 30), state: .pressing, enabled: false), .upstream, "apart from space, nothing")

        let key = JoinedKey()
        key.control.typrSwipeEnabled = { false }
        key.down()
        key.move(-30, 0)
        key.up()
        XCTAssertEqual(key.events, ["keyDown", "abandon", "cursor began", "cursor ended"])
    }

    func testSlantedDownSwitchesToTheMinimalKeyboard() {
        XCTAssertEqual(joinedSwipe(20, 30), .claim, "about 34 degrees off vertical")
        XCTAssertEqual(joinedSwipe(-22, 30), .claim, "about 36 degrees")
        XCTAssertEqual(joinedSwipe(8, 12), .wait, "slanted, short of 16 pt")
    }

    // MARK: - The real key

    /// A joined `HexKeyControl` driven through UIKit's tracking entry points, recording what it
    /// tells its host. Points are offsets from the touch-down point.
    @MainActor
    private final class JoinedKey {
        let control = HexKeyControl(frame: CGRect(x: 0, y: 0, width: 80, height: 44))
        let origin = CGPoint(x: 40, y: 22)
        var events: [String] = []
        var onHold: (() -> Void)?

        init(joinsSpace: Bool = true) {
            control.typrJoinsSpace = joinsSpace
            control.typrSwipeEnabled = { true }
            control.onPress = { [unowned self] _ in events.append("press") }
            control.onPressAbandoned = { [unowned self] in events.append("abandon") }
            control.onHold = { [unowned self] in events.append("hold"); onHold?() }
            control.onHoldRelease = { [unowned self] in events.append("holdRelease") }
            control.onMenuOpen = { [unowned self] _ in events.append("menu") }
            control.onMenuRelease = { [unowned self] _ in events.append("menuRelease") }
            control.onTyprSwipeDown = { [unowned self] in events.append("swipeDown") }
            control.onTyprCursor = { [unowned self] phase, _ in events.append("cursor \(phase)") }
            control.onTyprKeyDown = { [unowned self] in events.append("keyDown") }
            control.onTyprSpaceTap = { [unowned self] in events.append("space") }
            control.onTyprLock = { [unowned self] in events.append("lock") }
        }

        func down() { _ = control.beginTracking(TyprTouch(origin), with: nil) }
        func move(_ dx: CGFloat, _ dy: CGFloat) {
            _ = control.continueTracking(TyprTouch(CGPoint(x: origin.x + dx, y: origin.y + dy)), with: nil)
        }
        func up() { control.endTracking(TyprTouch(origin), with: nil) }
        func cancel() { control.cancelTracking(with: nil) }
    }

    /// Down and held until the hold timer fires and dictation starts.
    private func holdJoinedKey(_ key: JoinedKey) {
        let fired = expectation(description: "hold")
        key.onHold = { fired.fulfill() }
        key.down()
        wait(for: [fired], timeout: 5)
        key.onHold = nil
        XCTAssertEqual(key.events, ["keyDown", "press", "hold"])
    }

    /// One press that moves to (`dx`, `dy`) before the hold and lifts: what the key told its host.
    private func swipeJoinedKey(_ dx: CGFloat, _ dy: CGFloat) -> [String] {
        let key = JoinedKey()
        key.down()
        key.move(dx, dy)
        key.up()
        return key.events
    }

    func testSmallUpwardSlipStillTypesASpace() {
        for dy in [HexKeyGesture.slop + 1, 25, TyprKeySwipe.minUpDistance - 1] as [CGFloat] {
            XCTAssertEqual(swipeJoinedKey(0, -dy), ["keyDown", "space"], "a slip of \(dy) pt: a space, no menu, no microphone")
        }
    }

    func testDiagonalsAndSlantedUpDoNothing() {
        let dead: [(CGFloat, CGFloat)] = [
            (30, 30), (-30, 30), (30, -30), (-30, -30), (28, 32), (32, 28), // about 45 degrees
            (25, -40), (20, -28), (-30, -40), // up, 32 to 37 degrees: past up's cone, no microphone
        ]
        for (dx, dy) in dead {
            XCTAssertEqual(joinedSwipe(dx, dy), .ignore, "\(dx), \(dy)")
            XCTAssertEqual(swipeJoinedKey(dx, dy), ["keyDown", "abandon"], "\(dx), \(dy): lifting does nothing")
        }
        let key = JoinedKey()
        let hold = expectation(description: "no hold")
        hold.isInverted = true
        key.onHold = { hold.fulfill() }
        key.down()
        key.move(30, 30)
        wait(for: [hold], timeout: HexKeyGesture.holdDuration + 0.3)
        XCTAssertEqual(key.events, ["keyDown", "abandon"], "the hold never fires after")
    }

    func testQuickSwipeUpOnTheKeyDictatesLockedAndTheLiftKeepsIt() {
        let key = JoinedKey()
        key.down()
        key.move(0, -TyprKeySwipe.minUpDistance / 2)
        XCTAssertEqual(key.events, ["keyDown"], "no menu and no microphone on the way up")
        key.move(0, -TyprKeySwipe.minUpDistance)
        XCTAssertEqual(key.events, ["keyDown", "press", "hold", "lock"])
        key.up()
        XCTAssertEqual(key.events, ["keyDown", "press", "hold", "lock"], "the lift finishes nothing: Done does")
    }

    func testDirectionsAtTheirEdges() {
        let nudge: CGFloat = 1e-6
        func at(_ degreesOffUp: CGFloat, _ distance: CGFloat = 60) -> (CGFloat, CGFloat) {
            let a = degreesOffUp * .pi / 180
            return (distance * sin(a), -distance * cos(a))
        }
        let up = TyprKeySwipe.upConeDegrees
        for side: CGFloat in [1, -1] {
            let inside = at(up - nudge), outside = at(up + nudge)
            XCTAssertEqual(swipeJoinedKey(side * inside.0, inside.1), ["keyDown", "press", "hold", "lock"], "up, at its \(up)° edge")
            XCTAssertEqual(swipeJoinedKey(side * outside.0, outside.1), ["keyDown", "abandon"], "just past up's edge")
        }
        let down = 180 - (45 - TyprKeySwipe.diagonalDeadZoneDegrees)
        XCTAssertEqual(down, 142.5)
        for side: CGFloat in [1, -1] {
            let inside = at(down + nudge, 30), outside = at(down - nudge, 30)
            XCTAssertEqual(swipeJoinedKey(side * inside.0, inside.1), ["keyDown", "abandon", "swipeDown"], "down, at its 37.5° edge")
            XCTAssertEqual(swipeJoinedKey(side * outside.0, outside.1), ["keyDown", "abandon"], "just past down's edge")
        }
    }

    func testTheRealKeyIsPushToTalk() {
        let key = JoinedKey()
        holdJoinedKey(key)
        key.up()
        XCTAssertEqual(key.events, ["keyDown", "press", "hold", "holdRelease"])
    }

    func testACancelledPushToTalkFinishesAsTheLiftDoes() {
        let key = JoinedKey()
        holdJoinedKey(key)
        key.move(0, -TyprHoldToTalk.lockDistance / 2)
        key.cancel()
        XCTAssertEqual(key.events, ["keyDown", "press", "hold", "holdRelease"], "a call or Control Center took the touch")
    }

    func testACancelledLockedDictationRunsOn() {
        let key = JoinedKey()
        holdJoinedKey(key)
        key.move(0, -TyprHoldToTalk.lockDistance)
        key.cancel()
        XCTAssertEqual(key.events, ["keyDown", "press", "hold", "lock"], "Done finishes it")

        let swiped = JoinedKey()
        swiped.down()
        swiped.move(0, -TyprKeySwipe.minUpDistance)
        swiped.cancel()
        XCTAssertEqual(swiped.events, ["keyDown", "press", "hold", "lock"], "started locked by a quick swipe up")
    }

    func testACancelledPressBeforeTheHoldOnlyAbandons() {
        let key = JoinedKey()
        key.down()
        key.cancel()
        XCTAssertEqual(key.events, ["keyDown", "abandon"])
    }

    func testACancelledHoldApartFromSpaceKeepsUpstreamsLatch() {
        let key = JoinedKey(joinsSpace: false)
        let fired = expectation(description: "hold")
        key.onHold = { fired.fulfill() }
        key.down()
        wait(for: [fired], timeout: 5)
        key.cancel()
        XCTAssertEqual(key.events, ["press", "hold"], "upstream: a cancelled hold keeps dictating")
    }

    /// Recording starting cancels the key plane's touches; the Typr key's own touch stays, so a
    /// fresh push to talk runs until the lift, and a cancel after that still finishes it.
    func testRecordingStartingKeepsTheNewPushToTalk() {
        let settings = TyprSettings.shared
        let wasJoined = settings.joinedSpaceKey
        settings.joinedSpaceKey = true
        defer { settings.joinedSpaceKey = wasJoined }
        for ending in ["lift", "cancel"] {
            let t0 = 40_000.0
            let model = KeyboardViewModel()
            var starts = 0, stops = 0
            model.onDictateTap = { starts += 1 }
            model.onStopTap = { stops += 1 }
            model.applyBridgeState(
                hasFullAccess: true,
                snapshot: KeyboardSnapshot(state: .failed, heartbeat: t0, expiresAt: t0 + 900, message: "", messageAt: t0),
                isModelInstalled: true, style: .polished, now: t0 + 1, animated: false
            )
            XCTAssertEqual(model.route, .warm)
            let full = FullKeyboardView(model: model, target: FixtureTextTarget())
            full.frame = CGRect(x: 0, y: 0, width: 402, height: 262)
            full.layoutIfNeeded()
            let key = full.hexKey
            XCTAssertTrue(key.typrJoinsSpace)
            let point = CGPoint(x: key.bounds.midX, y: key.bounds.midY)
            let held = expectation(description: "hold")
            let onHold = key.onHold
            key.onHold = { onHold?(); held.fulfill() }
            _ = key.beginTracking(TyprTouch(point), with: nil)
            wait(for: [held], timeout: 5)
            XCTAssertEqual(starts, 1)
            full.setRecording(true)
            XCTAssertEqual(stops, 0, "\(ending): starting to record ends nothing")
            if ending == "lift" { key.endTracking(TyprTouch(point), with: nil) } else { key.cancelTracking(with: nil) }
            XCTAssertEqual(stops, 1, "\(ending) finishes it")
        }
    }

    func testDeadZoneConstants() {
        XCTAssertEqual(TyprKeySwipe.upConeDegrees, 30)
        XCTAssertEqual(TyprKeySwipe.diagonalDeadZoneDegrees, 7.5)
        XCTAssertEqual(TyprKeySwipe.minDistance, 16)
        let edge = (45 + TyprKeySwipe.diagonalDeadZoneDegrees) * .pi / 180
        XCTAssertEqual(joinedSwipe(30 * sin(edge + 0.01), -30 * cos(edge + 0.01)), .upstream, "just past the dead zone: right")
        XCTAssertEqual(joinedSwipe(-30 * sin(edge + 0.01), -30 * cos(edge + 0.01)), .cursor, "just past the dead zone: left")
        XCTAssertEqual(joinedSwipe(30 * sin(edge - 0.01), -30 * cos(edge - 0.01)), .ignore, "just inside it")
    }

    func testLockAfterALongPushToTalk() {
        let (output, release, reported) = press(joinsSpace: true, holdFor: 30, slideTo: [CGPoint(x: 0, y: -TyprHoldToTalk.lockDistance)])
        XCTAssertEqual(output, .release)
        XCTAssertEqual(release, .latch, "30 s in, a slide up still locks")
        XCTAssertEqual(reported, [42])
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
}
