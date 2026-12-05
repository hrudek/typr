import CoreGraphics
import Foundation

/// Typr: a swipe down on the full keyboard's Typr key switches to the minimal keyboard
/// (`TyprKeyboardModeToggle`), and on a key joined to space a quick swipe up starts dictation
/// locked hands free (`TyprVoiceLock`). `HexKeyControl` asks `decide` at each move while the
/// press is still pending, before upstream's `HexKeyGesture` would open the style menu on it.
/// Only a move whose first direction is within `maxAngle` of straight down (or, joined, up) is
/// claimed; short of its distance it waits, so neither the menu nor the microphone opens, and a
/// lift there is still a tap. Every other move is upstream's, and once the menu is open or the
/// hold has fired nothing is claimed.
nonisolated struct TyprKeySwipe: Equatable, Sendable {
    /// How far from straight down or up (degrees, either side) a move still counts as one.
    static let maxAngle: CGFloat = 30
    /// The downward travel that makes the swipe: a little past upstream's slop.
    static let minDistance: CGFloat = HexKeyGesture.slop + 6
    /// The upward travel that starts a locked dictation: four times upstream's slop, past any
    /// slip a fast typist's finger makes on the key, and still a short flick on the bottom row.
    static let minUpDistance: CGFloat = 40

    enum Decision: Equatable, Sendable {
        /// Not ours: upstream's gesture handles the move.
        case upstream
        /// Down or up, but short of its distance: keep pressing, open no menu yet.
        case wait
        /// Switch keyboards; the press is over.
        case claim
        /// Dictate now, locked hands free; the press is over.
        case lock
    }

    private var origin: CGPoint = .zero

    mutating func begin(at point: CGPoint) {
        origin = point
    }

    func decide(at point: CGPoint, state: HexKeyGesture.State, joinsSpace: Bool = false) -> Decision {
        guard state == .pressing else { return .upstream }
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        guard hypot(dx, dy) > HexKeyGesture.slop, dy > 0 || joinsSpace else { return .upstream }
        let angle = atan2(abs(dx), abs(dy)) * 180 / .pi
        guard angle <= Self.maxAngle else { return .upstream }
        if dy > 0 { return dy >= Self.minDistance ? .claim : .wait }
        return -dy >= Self.minUpDistance ? .lock : .wait
    }
}
