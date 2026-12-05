import UIKit

/// Typr: while a dictation started on the joined Typr key is locked hands free
/// (`TyprVoiceLock`), the Typr key is an accept button: it shows a checkmark, says "Accept
/// dictation", and a tap on it does what the recording panel's ✓ does. "The Typr key" is the
/// Typr half of the joined keycap, the `HexKeyControl` right of the seam; the space half stays
/// space. It accepts while ✓ would (the microphone is live); once a tap accepted, the key
/// swallows every touch until the dictation ends, so no tap starts a new one. When the
/// dictation ends (accepted, cancelled or failed) the key is its usual self again.
nonisolated struct TyprLockedAccept: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// Upstream's key.
        case off
        /// A checkmark: a tap accepts.
        case accepting
        /// A tap accepted; touches do nothing until the dictation ends.
        case accepted
    }

    private(set) var state = State.off
    /// The press under way is an accepting tap (it began while accepting).
    private(set) var isPressing = false
    /// Only ever set while a dictation runs: the lock belongs to that dictation.
    private var armed = false

    /// The joined key's dictation locked, `phase` being the keyboard's phase at that moment. A
    /// lock starts its dictation first (`onHold`, then `onTyprLock`), and a start that took has
    /// already moved the phase to starting; one that bailed out left it idle or failed, so its
    /// lock arms nothing and no later dictation inherits it.
    mutating func lock(phase: DotScopePhase) {
        if phase == .starting || phase == .recording { armed = true }
    }

    /// The keyboard's dictation phase changed.
    mutating func sync(phase: DotScopePhase) {
        guard phase == .starting || phase == .recording || phase == .processing else {
            armed = false
            state = .off
            return
        }
        guard armed, state != .accepted else { return }
        state = phase == .recording ? .accepting : .off
    }

    /// A finger landed on the key: nil, upstream's press; true, this press is the accepting
    /// tap; false, ignore the touch.
    mutating func touchDown() -> Bool? {
        switch state {
        case .off: return nil
        case .accepted: return false
        case .accepting:
            isPressing = true
            return true
        }
    }

    /// The accepting press lifted: true when it accepts (on the key, still accepting).
    mutating func touchUp(inside: Bool) -> Bool {
        defer { isPressing = false }
        guard isPressing, inside, state == .accepting else { return false }
        state = .accepted
        return true
    }

    mutating func cancel() {
        isPressing = false
    }

    /// VoiceOver activated the key: nil, upstream's; true, it accepts; false, ignore it.
    mutating func activate() -> Bool? {
        switch state {
        case .off: return nil
        case .accepted: return false
        case .accepting:
            state = .accepted
            return true
        }
    }
}

@MainActor
extension HexKeyControl {
    static let typrAcceptLabel = String(localized: "Accept dictation")

    /// `beginTracking`: nil, upstream's press; otherwise whether to track the touch.
    func typrAcceptBegan() -> Bool? {
        guard let tracks = typrAccept.touchDown() else { return nil }
        if tracks {
            isHighlighted = true
            onTyprKeyDown?()
        }
        return tracks
    }

    /// `continueTracking` and `endTracking`: true when the press is an accepting tap's.
    var typrAcceptPressing: Bool { typrAccept.isPressing }

    func typrAcceptEnded(_ touch: UITouch?) {
        isHighlighted = false
        let slop = HexKeyGesture.slop
        let inside = touch.map { bounds.insetBy(dx: -slop, dy: -slop).contains($0.location(in: self)) } ?? false
        if typrAccept.touchUp(inside: inside) { onTyprAccept?() }
    }

    func typrAcceptCancelled() {
        isHighlighted = false
        typrAccept.cancel()
    }

    /// `accessibilityActivate`: true when the activation was ours.
    func typrAcceptActivated() -> Bool {
        guard let accepts = typrAccept.activate() else { return false }
        if accepts { onTyprAccept?() }
        return true
    }

    /// `updateAccessibility`: the accept button's label while accepting.
    func typrAcceptAccessibility() {
        guard typrAccept.state == .accepting else { return }
        accessibilityLabel = Self.typrAcceptLabel
        accessibilityHint = nil
    }

    /// `draw`: the checkmark in the mark's place while accepting; true when drawn.
    func typrDrawAcceptMark(in rect: CGRect, color: UIColor) -> Bool {
        guard typrAccept.state == .accepting else { return false }
        let config = UIImage.SymbolConfiguration(pointSize: rect.height * 0.9, weight: .semibold)
        if let image = UIImage(systemName: "checkmark", withConfiguration: config)?.withTintColor(color, renderingMode: .alwaysOriginal) {
            image.draw(at: CGPoint(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2))
        }
        return true
    }
}

@MainActor
extension FullKeyboardView {
    func typrInstallLockedAccept() {
        let lock = hexKey.onTyprLock
        hexKey.onTyprLock = { [weak self] in
            lock?()
            self?.typrSyncLockedAccept(locked: true)
        }
        hexKey.onTyprAccept = { [weak self] in
            self?.recordingPanel?.onDone?()
            self?.typrHideKeyWhileRecording()
        }
    }

    /// Follows the dictation phase. While accepting, the Typr key stays on screen with its
    /// checkmark (recording otherwise fades it out); leaving that while still recording hides it
    /// again, and the end of the recording brings it back as usual (`setRecording`).
    func typrSyncLockedAccept(locked: Bool = false) {
        let was = hexKey.typrAccept.state
        let phase = model.dotScopePhase
        if locked, hexKey.typrJoinsSpace, model.route.dictatesInPlace { hexKey.typrAccept.lock(phase: phase) }
        hexKey.typrAccept.sync(phase: phase)
        let now = hexKey.typrAccept.state
        guard now != was, showsRecording else { return }
        if now == .accepting {
            hexKey.layer.removeAllAnimations()
            hexKey.isHidden = false
            hexKey.alpha = 1
            hexKey.transform = .identity
        } else if was == .accepting {
            typrHideKeyWhileRecording()
        }
    }

    /// Back to how recording leaves the key: faded out, and hidden unless a finger is on it.
    private func typrHideKeyWhileRecording() {
        guard showsRecording else { return }
        hexKey.alpha = 0
        hexKey.isHidden = !hexKey.isTracking
    }

    /// The snapshot stage's `recording-locked` scene: a joined key's locked dictation.
    func typrLockedAcceptScene(_ state: String) {
        #if DEBUG
        guard state == "recording-locked" else { return }
        TyprSettings.shared.joinedSpaceKey = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.typrSyncLockedAccept(locked: true)
        }
        #endif
    }
}
