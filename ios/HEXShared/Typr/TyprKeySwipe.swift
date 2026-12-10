import CoreGraphics
import Foundation

/// Typr: swipes on the full keyboard's Typr key while the press is still pending, asked at
/// each move by `HexKeyControl` before upstream's `HexKeyGesture` would open the style menu.
/// A swipe down switches to the minimal keyboard (`TyprKeyboardModeToggle`). Once the menu is
/// open or the hold has fired nothing is claimed; short of its distance a swipe waits, so
/// neither the menu nor the microphone opens, and a lift there is still a tap.
///
/// On a key apart from space only a move within `downConeDegrees` of straight down is claimed
/// and every other move opens the menu. On a key joined to space there are four directions,
/// each from the move's angle off vertical: up, within `upConeDegrees`, starts dictation
/// locked hands free (`TyprVoiceLock`), a strict cone as it opens the microphone; down is the
/// dominant axis short of the diagonal dead zone; past it, left hands the press to the space
/// bar's trackpad to move the cursor (`TyprJoinedCursor`) once it travels `minDistance`, so a
/// tap's drift still types a space, and right opens the menu (upstream's slop, 10 pt, is its
/// distance, as before). Between up's cone and the dead zone's edge, and within
/// `diagonalDeadZoneDegrees` of 45°, the press ends doing nothing. Without Full Access
/// (`enabled` false) only left is claimed, as the trackpad needs none; every other move is
/// upstream's.
nonisolated struct TyprKeySwipe: Equatable, Sendable {
    /// Apart from space: how far from straight down (degrees, either side) a move still counts.
    static let downConeDegrees: CGFloat = 30
    /// Joined: how far from straight up a move still counts as up.
    static let upConeDegrees: CGFloat = 30
    /// Joined: the half-width of the band around 45° that is no direction. 7.5° leaves a
    /// 15° band, about the spread of a thumb's flick aimed at a diagonal, while a swipe down
    /// slanted up to 37.5° still counts as down.
    static let diagonalDeadZoneDegrees: CGFloat = 7.5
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
        /// Joined, slid left: the press moves the cursor from here until it lifts.
        case cursor
        /// No direction (a dead zone): the press is over and lifting does nothing.
        case ignore
    }

    private var origin: CGPoint = .zero

    mutating func begin(at point: CGPoint) {
        origin = point
    }

    func decide(at point: CGPoint, state: HexKeyGesture.State, joinsSpace: Bool = false, enabled: Bool = true) -> Decision {
        guard state == .pressing else { return .upstream }
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        guard hypot(dx, dy) > HexKeyGesture.slop else { return .upstream }
        let offVertical = atan2(abs(dx), abs(dy)) * 180 / .pi
        guard joinsSpace else {
            guard enabled, dy > 0, offVertical <= Self.downConeDegrees else { return .upstream }
            return dy >= Self.minDistance ? .claim : .wait
        }
        if offVertical >= 45 + Self.diagonalDeadZoneDegrees {
            guard dx < 0 else { return .upstream }
            return -dx >= Self.minDistance ? .cursor : .wait
        }
        guard enabled else { return .upstream }
        if dy > 0, offVertical <= 45 - Self.diagonalDeadZoneDegrees { return dy >= Self.minDistance ? .claim : .wait }
        if dy < 0, offVertical <= Self.upConeDegrees { return -dy >= Self.minUpDistance ? .lock : .wait }
        return .ignore
    }
}
