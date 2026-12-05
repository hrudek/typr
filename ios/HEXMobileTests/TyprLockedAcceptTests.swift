import UIKit
import XCTest
@testable import HEX

/// The joined Typr key as an accept button while its dictation is locked (`TyprLockedAccept`),
/// driven through the real keyboard: the key's UIKit tracking entry points, the model's phases
/// and the recording panel's ✓.
@MainActor
final class TyprLockedAcceptTests: XCTestCase {
    private var wasJoined = false

    override func setUp() async throws {
        wasJoined = TyprSettings.shared.joinedSpaceKey
    }

    override func tearDown() async throws {
        TyprSettings.shared.joinedSpaceKey = wasJoined
    }

    private let t0 = 50_000.0

    /// A warm keyboard 402 pt wide with the joined key, counting what reaches the host.
    @MainActor
    private final class Keyboard {
        let model: KeyboardViewModel
        let target: FixtureTextTarget
        let full: FullKeyboardView
        var starts = 0, stops = 0, dones = 0
        /// The next starts bail out before the phase changes, as `startWarmDictation`'s guard
        /// does when the warm session is gone.
        var startBails = false
        var key: HexKeyControl { full.hexKey }
        var center: CGPoint { CGPoint(x: key.bounds.midX, y: key.bounds.midY) }

        init(joined: Bool, t0: TimeInterval, type: UIKeyboardType = .default) {
            TyprSettings.shared.joinedSpaceKey = joined
            TyprJoinedBottomRow.enabledOverride = nil
            let model = KeyboardViewModel()
            let target = FixtureTextTarget()
            target.keyboardType = type
            self.model = model
            self.target = target
            full = FullKeyboardView(model: model, target: target)
            // As `startWarmDictation`: a start that takes sends its command, which moves the
            // phase to starting at once.
            model.onDictateTap = { [unowned self] in
                starts += 1
                guard !startBails else { return }
                model.setPendingCommand(.init(kind: .start, jobID: "job", sentAt: t0 + 1), now: t0 + 1, animated: false)
            }
            model.onStopTap = { [unowned self] in stops += 1 }
            full.frame = CGRect(x: 0, y: 0, width: 402, height: 262)
            set(.ready, t0: t0)
            full.prepareForField()
            full.layoutIfNeeded()
        }

        /// Hex's session moves to `state`; the keyboard refreshes on the next run loop turn.
        func set(_ state: KeyboardDictationState, t0: TimeInterval) {
            model.applyBridgeState(
                hasFullAccess: true,
                snapshot: KeyboardSnapshot(
                    state: state, heartbeat: t0, expiresAt: t0 + 900,
                    recordingStartedAt: state == .recording ? t0 : nil,
                    jobID: "job", message: state == .failed ? "Microphone failed" : nil, messageAt: t0
                ),
                isModelInstalled: true, style: .polished, now: t0 + 1, animated: false
            )
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            if let panel = full.recordingPanel, panel !== countedPanel {
                // ✓'s own action, counted: the Typr key must reach this very closure.
                let done = panel.onDone
                panel.onDone = { [unowned self] in dones += 1; done?() }
                countedPanel = panel
            }
        }

        private weak var countedPanel: HexKeyRecordingPanel?

        func down(_ point: CGPoint? = nil) -> Bool { key.beginTracking(TyprTouch(point ?? center), with: nil) }
        func move(_ dy: CGFloat) { _ = key.continueTracking(TyprTouch(CGPoint(x: center.x, y: center.y + dy)), with: nil) }
        func up(_ point: CGPoint? = nil) { key.endTracking(TyprTouch(point ?? center), with: nil) }
        func tap() {
            if down() { up() }
        }

        var isAccepting: Bool { key.typrAccept.state == .accepting }
        var showsNormalKey: Bool {
            key.typrAccept.state != .accepting && key.accessibilityLabel == "Dictate with Hex"
        }
    }

    /// A quick swipe up: dictation starts locked, and the lift keeps it.
    private func swipeLock(_ keyboard: Keyboard) {
        XCTAssertTrue(keyboard.down())
        keyboard.move(-TyprKeySwipe.minUpDistance)
        keyboard.up()
        XCTAssertEqual(keyboard.starts, 1)
        XCTAssertEqual(keyboard.stops, 0, "the lift finishes nothing")
    }

    /// Down and held until the hold fires and dictation starts.
    private func hold(_ keyboard: Keyboard) {
        let starts = keyboard.starts
        let fired = expectation(description: "hold")
        let onHold = keyboard.key.onHold
        keyboard.key.onHold = { onHold?(); fired.fulfill() }
        XCTAssertTrue(keyboard.down())
        wait(for: [fired], timeout: 5)
        keyboard.key.onHold = onHold
        XCTAssertEqual(keyboard.starts, starts + 1)
    }

    // MARK: - Locked: the key accepts

    func testALockedTapAcceptsThroughTheCheckmarksOwnAction() {
        let keyboard = Keyboard(joined: true, t0: t0)
        XCTAssertTrue(keyboard.key.typrJoinsSpace)
        XCTAssertTrue(keyboard.showsNormalKey)
        swipeLock(keyboard)
        keyboard.set(.recording, t0: t0)
        XCTAssertTrue(keyboard.full.showsRecording)
        XCTAssertTrue(keyboard.isAccepting)
        XCTAssertEqual(keyboard.key.accessibilityLabel, HexKeyControl.typrAcceptLabel)
        XCTAssertEqual(keyboard.key.accessibilityLabel, String(localized: "Accept dictation"))
        XCTAssertFalse(keyboard.key.isHidden, "recording fades the key out; locked, it stays as the checkmark")
        XCTAssertEqual(keyboard.key.alpha, 1)

        keyboard.tap()
        XCTAssertEqual(keyboard.dones, 1, "the recording panel's ✓ action ran")
        XCTAssertEqual(keyboard.stops, 1, "and stopped the dictation once")
        XCTAssertEqual(keyboard.starts, 1)
        XCTAssertEqual(keyboard.key.typrAccept.state, .accepted)
        XCTAssertTrue(keyboard.showsNormalKey, "the checkmark and its label are gone")
        XCTAssertTrue(keyboard.key.isHidden || keyboard.key.alpha == 0, "hidden again while it transcribes")
    }

    func testALockedTapAcceptsInURLEmailAndWebSearchFields() {
        for (type, field) in [(UIKeyboardType.URL, KeyboardFieldKind.url), (.emailAddress, .email), (.webSearch, .webSearch)] {
            let keyboard = Keyboard(joined: true, t0: t0, type: type)
            XCTAssertEqual(keyboard.full.engine.layout.field, field)
            XCTAssertTrue(keyboard.key.typrJoinsSpace, "\(field)")
            swipeLock(keyboard)
            keyboard.set(.recording, t0: t0)
            XCTAssertTrue(keyboard.isAccepting, "\(field)")
            XCTAssertEqual(keyboard.key.accessibilityLabel, HexKeyControl.typrAcceptLabel, "\(field)")
            keyboard.tap()
            XCTAssertEqual(keyboard.dones, 1, "\(field)")
            XCTAssertEqual(keyboard.stops, 1, "\(field)")
            XCTAssertEqual(keyboard.starts, 1, "\(field)")
            keyboard.set(.ready, t0: t0)
            XCTAssertTrue(keyboard.showsNormalKey, "\(field)")
        }
    }

    func testNoTapRunsAgainAfterAccepting() {
        let keyboard = Keyboard(joined: true, t0: t0)
        swipeLock(keyboard)
        keyboard.set(.recording, t0: t0)
        keyboard.tap()
        XCTAssertEqual(keyboard.dones, 1)

        XCTAssertFalse(keyboard.down(), "a second tap is not tracked")
        keyboard.tap()
        XCTAssertTrue(keyboard.key.accessibilityActivate(), "VoiceOver's activate is swallowed too")
        let point = keyboard.key.convert(keyboard.center, to: keyboard.full)
        XCTAssertFalse(keyboard.full.hitTest(point, with: nil) === keyboard.key, "a real touch misses the hidden key")
        keyboard.set(.transcribing, t0: t0)
        XCTAssertFalse(keyboard.down(), "still nothing while it transcribes")
        XCTAssertEqual(keyboard.starts, 1, "no new dictation")
        XCTAssertEqual(keyboard.stops, 1)
        XCTAssertEqual(keyboard.dones, 1)
        XCTAssertEqual(keyboard.target.text, "", "no space either")

        keyboard.set(.ready, t0: t0)
        XCTAssertEqual(keyboard.key.typrAccept.state, .off)
        XCTAssertTrue(keyboard.showsNormalKey)
        XCTAssertFalse(keyboard.key.isHidden)
        keyboard.tap()
        XCTAssertTrue(keyboard.target.text.contains(" "), "after the dictation a tap types a space again")
        XCTAssertEqual(keyboard.starts, 1)
    }

    func testThePushToTalkSlideLockAcceptsOnTheNextTapNotItsOwnLift() {
        let keyboard = Keyboard(joined: true, t0: t0)
        hold(keyboard)
        keyboard.set(.recording, t0: t0)
        XCTAssertFalse(keyboard.isAccepting, "push to talk until it locks")
        keyboard.move(-TyprHoldToTalk.lockDistance)
        XCTAssertTrue(keyboard.isAccepting, "locked: the checkmark shows under the finger")
        keyboard.up()
        XCTAssertEqual(keyboard.stops, 0, "the locking press's lift accepts nothing")
        XCTAssertEqual(keyboard.dones, 0)
        XCTAssertTrue(keyboard.isAccepting)

        keyboard.tap()
        XCTAssertEqual(keyboard.dones, 1)
        XCTAssertEqual(keyboard.stops, 1)
    }

    func testAnAcceptingPressIgnoresSwipesAndADragOff() {
        let keyboard = Keyboard(joined: true, t0: t0)
        swipeLock(keyboard)
        keyboard.set(.recording, t0: t0)
        XCTAssertTrue(keyboard.down())
        keyboard.move(-60)
        keyboard.up(CGPoint(x: keyboard.center.x, y: -200))
        XCTAssertEqual(keyboard.dones, 0, "dragged off the key: nothing")
        XCTAssertEqual(keyboard.starts, 1, "and no swipe-up dictation")
        XCTAssertTrue(keyboard.isAccepting)
        XCTAssertTrue(keyboard.down())
        keyboard.key.cancelTracking(with: nil)
        XCTAssertEqual(keyboard.dones, 0, "a cancelled press accepts nothing")
        XCTAssertTrue(keyboard.isAccepting)
        XCTAssertTrue(keyboard.key.accessibilityActivate(), "VoiceOver's activate accepts")
        XCTAssertEqual(keyboard.dones, 1)
    }

    func testTheKeyIsNormalAgainAfterCancelOrError() {
        for ending in [KeyboardDictationState.ready, .failed] {
            let keyboard = Keyboard(joined: true, t0: t0)
            swipeLock(keyboard)
            keyboard.set(.recording, t0: t0)
            XCTAssertTrue(keyboard.isAccepting)
            keyboard.set(ending, t0: t0)
            XCTAssertFalse(keyboard.full.showsRecording)
            XCTAssertEqual(keyboard.key.typrAccept.state, .off, "\(ending)")
            XCTAssertTrue(keyboard.showsNormalKey, "\(ending)")
            XCTAssertFalse(keyboard.key.isHidden, "\(ending)")
            keyboard.tap()
            XCTAssertTrue(keyboard.target.text.contains(" "), "\(ending): a tap types a space")
            XCTAssertEqual(keyboard.dones, 0)

            // The next dictation, not locked, never shows the checkmark.
            hold(keyboard)
            keyboard.set(.recording, t0: t0)
            XCTAssertFalse(keyboard.isAccepting, "\(ending): a later unlocked dictation is push to talk")
        }
    }

    func testDoneOnTheCheckmarkLeavesTheKeyNormal() {
        let keyboard = Keyboard(joined: true, t0: t0)
        swipeLock(keyboard)
        keyboard.set(.recording, t0: t0)
        keyboard.full.recordingPanel?.onDone?()
        keyboard.set(.transcribing, t0: t0)
        XCTAssertEqual(keyboard.key.typrAccept.state, .off)
        XCTAssertTrue(keyboard.showsNormalKey)
        XCTAssertTrue(keyboard.key.isHidden || keyboard.key.alpha == 0, "as recording leaves it")
    }

    // MARK: - A lock whose dictation never starts

    func testALockWhoseStartBailsOutArmsNoLaterDictation() {
        let keyboard = Keyboard(joined: true, t0: t0)
        keyboard.startBails = true
        swipeLock(keyboard)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(keyboard.model.dotScopePhase, .idle, "the start bailed out: no phase change")
        XCTAssertFalse(keyboard.full.showsRecording)
        XCTAssertEqual(keyboard.key.typrAccept.state, .off)
        XCTAssertTrue(keyboard.showsNormalKey)

        // The next dictation is push to talk, not locked.
        keyboard.startBails = false
        hold(keyboard)
        keyboard.set(.recording, t0: t0)
        XCTAssertTrue(keyboard.full.showsRecording)
        XCTAssertFalse(keyboard.isAccepting, "no checkmark")
        XCTAssertTrue(keyboard.showsNormalKey)
        keyboard.up()
        XCTAssertEqual(keyboard.stops, 1, "lifting finishes it through push to talk's stop")
        XCTAssertEqual(keyboard.dones, 0, "nothing accepted")
        keyboard.set(.ready, t0: t0)
        XCTAssertEqual(keyboard.key.typrAccept.state, .off)
    }

    func testALockedDictationEndsWithItsView() {
        let keyboard = Keyboard(joined: true, t0: t0)
        swipeLock(keyboard)
        keyboard.set(.recording, t0: t0)
        XCTAssertTrue(keyboard.isAccepting)
        // The keyboard comes back with a new view on the same session: the lock was the old one's.
        let view = FullKeyboardView(model: keyboard.model, target: keyboard.target)
        view.frame = keyboard.full.frame
        view.prepareForField()
        view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(view.hexKey.typrAccept.state, .off)
    }

    // MARK: - Unchanged

    func testUnlockedPushToTalkAndTapAreUnchanged() {
        let keyboard = Keyboard(joined: true, t0: t0)
        keyboard.tap()
        XCTAssertTrue(keyboard.target.text.contains(" "), "a tap types a space")
        XCTAssertEqual(keyboard.starts, 0)

        hold(keyboard)
        keyboard.set(.recording, t0: t0)
        XCTAssertFalse(keyboard.isAccepting)
        XCTAssertTrue(keyboard.showsNormalKey)
        keyboard.up()
        XCTAssertEqual(keyboard.stops, 1, "lifting finishes it")
        XCTAssertEqual(keyboard.dones, 0, "through push to talk's own stop")
    }

    func testNothingChangesWithTheSettingOff() {
        let keyboard = Keyboard(joined: false, t0: t0)
        XCTAssertFalse(keyboard.key.typrJoinsSpace)
        keyboard.set(.recording, t0: t0)
        keyboard.full.typrSyncLockedAccept(locked: true)
        keyboard.set(.recording, t0: t0)
        XCTAssertEqual(keyboard.key.typrAccept.state, .off)
        XCTAssertTrue(keyboard.showsNormalKey)
    }

    // MARK: - State

    func testStateFollowsThePhase() {
        var unlocked = TyprLockedAccept()
        unlocked.sync(phase: .recording)
        XCTAssertEqual(unlocked.state, .off, "not locked")
        unlocked.sync(phase: .idle)
        unlocked.lock(phase: .idle)
        unlocked.sync(phase: .idle)
        XCTAssertEqual(unlocked.state, .off)

        var bailed = TyprLockedAccept()
        for phase in [DotScopePhase.idle, .failed, .processing] {
            bailed.lock(phase: phase)
            bailed.sync(phase: phase)
            bailed.sync(phase: .starting)
            bailed.sync(phase: .recording)
            XCTAssertEqual(bailed.state, .off, "a lock while \(phase) has no dictation of its own")
            bailed.sync(phase: .idle)
        }

        var accept = TyprLockedAccept()
        accept.sync(phase: .idle)
        accept.sync(phase: .starting)
        accept.lock(phase: .starting)
        XCTAssertEqual(accept.state, .off)
        XCTAssertEqual(accept.state, .off, "✓ is a spinner while the microphone starts")
        accept.sync(phase: .recording)
        XCTAssertEqual(accept.state, .accepting)
        XCTAssertEqual(accept.touchDown(), true)
        XCTAssertTrue(accept.touchUp(inside: true))
        XCTAssertEqual(accept.state, .accepted)
        XCTAssertEqual(accept.touchDown(), false)
        accept.sync(phase: .recording)
        accept.sync(phase: .processing)
        XCTAssertEqual(accept.state, .accepted)
        accept.sync(phase: .idle)
        XCTAssertEqual(accept.state, .off)
        accept.sync(phase: .recording)
        XCTAssertEqual(accept.state, .off, "the lock was that dictation's")

        accept.sync(phase: .starting)
        accept.lock(phase: .starting)
        accept.sync(phase: .failed)
        accept.sync(phase: .recording)
        XCTAssertEqual(accept.state, .off, "a failed start drops the lock")
    }
}
