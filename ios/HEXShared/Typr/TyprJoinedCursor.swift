import UIKit

/// Typr: a press on the Typr key joined to space that slides left before the hold
/// (`TyprKeySwipe.Decision.cursor`) moves the cursor as a held space bar does. The press
/// becomes the space bar's trackpad at once, as if space had been held there: the engine gets
/// a space bar touch at the bar's middle, offset by the finger's travel from where the slide
/// took over, so the trackpad (`FullKeyboardEngine+Trackpad`) moves the cursor both ways and
/// up and down until the finger lifts.
nonisolated struct TyprJoinedCursor: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case began
        case moved
        case ended
        case cancelled
    }

    /// Where the slide took over, in the key's coordinates; nil while the press isn't the cursor's.
    private(set) var origin: CGPoint?
    /// The finger's travel from `origin`.
    private(set) var offset: CGVector = .zero

    var isActive: Bool { origin != nil }

    mutating func begin(at point: CGPoint) {
        origin = point
        offset = .zero
    }

    /// False when the press isn't the cursor's.
    mutating func move(to point: CGPoint) -> Bool {
        guard let origin else { return false }
        offset = CGVector(dx: point.x - origin.x, dy: point.y - origin.y)
        return true
    }

    /// False when the press wasn't the cursor's.
    mutating func end() -> Bool {
        defer { origin = nil }
        return origin != nil
    }
}

@MainActor
extension HexKeyControl {
    func typrCursorBegan(at point: CGPoint) {
        typrCursor.begin(at: point)
        onTyprCursor?(.began, .zero)
    }

    /// True while the press moves the cursor: upstream's gesture then leaves the move alone.
    func typrCursorMoved(to point: CGPoint) -> Bool {
        guard typrCursor.move(to: point) else { return false }
        onTyprCursor?(.moved, typrCursor.offset)
        return true
    }

    /// True when the press was moving the cursor: lifting types no space and opens nothing.
    func typrCursorEnded(cancelled: Bool) -> Bool {
        let offset = typrCursor.offset
        guard typrCursor.end() else { return false }
        onTyprCursor?(cancelled ? .cancelled : .ended, offset)
        return true
    }
}

@MainActor
extension FullKeyboardView {
    /// Hooks the joined key's left slide to the space bar's trackpad, once at setup.
    func typrInstallJoinedCursor() {
        hexKey.onTyprCursor = { [weak self] phase, offset in self?.typrMoveCursor(phase, offset: offset) }
    }

    func typrMoveCursor(_ phase: TyprJoinedCursor.Phase, offset: CGVector) {
        let id = TyprJoinedSpaceKey.spaceTouchID
        guard let joined = TyprJoinedSpaceKey(layout: engine.layout) else { return engine.touchCancelled(id: id) }
        let point = CGPoint(x: joined.space.midX + offset.dx, y: joined.space.midY + offset.dy)
        switch phase {
        case .began:
            engine.touchBegan(id: id, at: point)
            engine.holdSpace(forTouch: id)
        case .moved:
            engine.touchMoved(id: id, to: point)
        case .ended:
            engine.touchEnded(id: id, at: point)
        case .cancelled:
            engine.touchCancelled(id: id)
        }
    }
}
