import CoreGraphics
import UIKit

/// Typr's side of Settings › Labs › Numbers on row 1 (`KeyboardFlicks.onPhone`).
nonisolated enum TyprRowOneNumbers {
    /// The digit each of row 1's letters carries: 1 to 0 over the first ten, none where the row has
    /// fewer. The split keyboard draws an odd row's middle letter on both halves; both carry its digit.
    static func digits(over letters: [String]) -> [String: String] {
        var columns: [String] = []
        for letter in letters where !columns.contains(letter) { columns.append(letter) }
        let digits = "1234567890".map(String.init)
        guard columns.count >= digits.count else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(columns, digits))
    }
}

@MainActor
extension KeyboardLayout {
    private func typrCarriesRowOneNumber(_ key: KeyboardKey) -> Bool {
        metrics.pad == nil && flicksHere && key.flick != nil
    }

    /// Whether Swipe typing leaves `touch` to its flick. A row 1 digit's pull is straight and ends
    /// before row 3's keys: three quarters of a key sideways, or down to row 3, it is a swipe.
    func typrKeepsPull(_ touch: FullKeyboardEngine.ActiveTouch, at point: CGPoint) -> Bool {
        guard typrCarriesRowOneNumber(touch.key) else { return touch.flick != nil }
        let dx = abs(point.x - touch.startPoint.x)
        let dy = point.y - touch.startPoint.y
        return dx < 0.75 * swipePitch && dy < 1.6 * (metrics.keyHeight + metrics.rowGap) && (touch.flick != nil || dy > dx)
    }

    /// How far `touch` has pulled its digit where the finger is now: a quick pull may lift well past
    /// its last move, or without one.
    func typrPull(_ touch: FullKeyboardEngine.ActiveTouch) -> CGFloat? {
        guard typrCarriesRowOneNumber(touch.key) else { return touch.flick }
        let dy = touch.point.y - touch.startPoint.y
        guard touch.flick != nil || dy > abs(touch.point.x - touch.startPoint.x) else { return nil }
        return KeyboardFlicks.progress(pull: dy)
    }
}

extension TyprKeycaps {
    struct CornerDigit {
        let frame: CGRect
        let font: UIFont
    }

    /// A row 1 digit on a mechanical keycap: in the face's upper right corner, clear of the letter,
    /// and pulled (`progress` 0 to 1), on its way to the middle. Nil on the flat design.
    static func cornerDigit(_ digit: String, on face: CGRect, progress: CGFloat) -> CornerDigit? {
        guard isMechanical else { return nil }
        let rest = min(8, face.height * 0.25, face.width * 0.4)
        let font = UIFont.systemFont(ofSize: rest + (20 - rest) * progress, weight: progress < 1 ? .medium : .regular)
        let width = (digit as NSString).size(withAttributes: [.font: font]).width
        let corner = CGPoint(x: face.maxX - 2.5 - width / 2, y: face.minY + 1.5 + font.capHeight / 2)
        let centre = CGPoint(
            x: corner.x + (face.midX - corner.x) * progress,
            y: corner.y + (face.midY - corner.y) * progress
        )
        let frame = CGRect(x: centre.x - face.width / 2, y: centre.y - face.height / 2, width: face.width, height: face.height)
        return CornerDigit(frame: frame, font: font)
    }
}
