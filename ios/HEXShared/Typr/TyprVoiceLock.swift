import UIKit

/// Typr: the joined Typr key's voice lock. Once a hold dictates (`TyprHoldToTalk`), a lock
/// stands above the key; sliding up `TyprHoldToTalk.lockDistance` fills it, and reaching the
/// top locks the dictation hands free with a success haptic, so lifting no longer finishes it.
/// A quick swipe up from rest (`TyprKeySwipe`) starts the dictation already locked.
@MainActor
extension HexKeyControl {
    /// The hold fired: show the lock, when the hold dictates on a joined key. The lock goes in
    /// the key's superview, as the key's mark fades out while the dictation records.
    func typrVoiceLockBegan() {
        guard typrHold.isDictating, typrSwipeEnabled(), let host = superview else { return }
        let hint = typrLockHint ?? TyprVoiceLockHint()
        typrLockHint = hint
        if hint.superview !== host { host.addSubview(hint) } else { host.bringSubviewToFront(hint) }
        let cap = convert(keycapFrame == .zero ? bounds : keycapFrame, to: host)
        hint.show(above: cap, palette: palette)
    }

    func typrVoiceLockStartedLocked() {
        if let at = typrHold.startLocked() { onPress?(at) }
        onHold?()
        typrVoiceLockBegan()
        typrLockHint?.update(progress: 1, locked: true)
        onTyprLock?()
    }

    func typrVoiceLockMoved(to point: CGPoint) {
        let locked = typrHold.moved(to: point)
        guard typrHold.isDictating else { return }
        typrLockHint?.update(progress: typrHold.lockProgress, locked: typrHold.isLocked)
        if locked { onTyprLock?() }
    }

    func typrVoiceLockEnded() {
        typrLockHint?.hide(confirming: typrHold.isLocked)
    }
}

@MainActor
extension FullKeyboardView {
    /// The voice lock caught: a firmer cue than a key tick, as the press now changes meaning.
    func typrVoiceLockFeedback() {
        guard allowsHaptics() else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// A capsule over the Typr key in the keyboard's popup colours: an open lock at the top and a
/// chevron pointing up to it, filling from the bottom as the finger slides up; locked, it turns
/// the action colour with a closed lock.
@MainActor
final class TyprVoiceLockHint: UIView {
    static let size = CGSize(width: 36, height: 76)
    /// Between the capsule and the keycap below it.
    static let gap: CGFloat = 8

    private var palette = FullKeyboardPalette(isDark: false)
    private var progress: CGFloat = 0
    private var locked = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        alpha = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(above cap: CGRect, palette: FullKeyboardPalette) {
        self.palette = palette
        layer.removeAllAnimations()
        transform = .identity
        frame = CGRect(
            x: cap.midX - Self.size.width / 2, y: cap.minY - Self.gap - Self.size.height,
            width: Self.size.width, height: Self.size.height
        )
        progress = 0
        locked = false
        setNeedsDisplay()
        UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState]) { self.alpha = 1 }
    }

    func update(progress: CGFloat, locked: Bool) {
        guard progress != self.progress || locked != self.locked else { return }
        let caught = locked && !self.locked
        self.progress = progress
        self.locked = locked
        setNeedsDisplay()
        guard caught, !UIAccessibility.isReduceMotionEnabled else { return }
        transform = CGAffineTransform(scaleX: 1.15, y: 1.15)
        UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0, options: [.beginFromCurrentState]) {
            self.transform = .identity
        }
    }

    /// Fades out; a lock that caught stays a moment so the lift shows it held.
    func hide(confirming: Bool) {
        guard alpha > 0 else { return }
        UIView.animate(withDuration: 0.2, delay: confirming ? 0.45 : 0, options: [.beginFromCurrentState]) { self.alpha = 0 }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let pill = bounds.insetBy(dx: 2, dy: 2)
        let radius = pill.width / 2
        let shape = UIBezierPath(roundedRect: pill, cornerRadius: radius)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: palette.popupShadow.cgColor)
        (locked ? palette.actionFill : palette.popupFill).setFill()
        shape.fill()
        context.restoreGState()
        if !locked, progress > 0 {
            context.saveGState()
            shape.addClip()
            let height = pill.width + (pill.height - pill.width) * progress
            palette.actionFill.withAlphaComponent(0.25).setFill()
            UIBezierPath(
                roundedRect: CGRect(x: pill.minX, y: pill.maxY - height, width: pill.width, height: height),
                cornerRadius: radius
            ).fill()
            context.restoreGState()
        }
        palette.popupBorder.setStroke()
        shape.lineWidth = 0.5
        shape.stroke()
        let ink = locked ? UIColor.white : palette.textBase
        symbol(locked ? "lock.fill" : "lock.open.fill", size: 15, color: ink, centerY: pill.minY + radius)
        if !locked {
            symbol("chevron.up", size: 13, color: ink.withAlphaComponent(0.6 * (1 - progress)), centerY: pill.maxY - radius - 4)
        }
    }

    private func symbol(_ name: String, size: CGFloat, color: UIColor, centerY: CGFloat) {
        let config = UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        guard let image = UIImage(systemName: name, withConfiguration: config)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        image.draw(at: CGPoint(x: bounds.midX - image.size.width / 2, y: centerY - image.size.height / 2))
    }
}
