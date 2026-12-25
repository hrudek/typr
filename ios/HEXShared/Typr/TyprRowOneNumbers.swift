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

    /// Whether a stroke longer than a tap is one straight pull down, by its whole path. Lifted, it may
    /// lean about 18 degrees and bend as a thumb's arc does: a swipe to a neighbouring key of the row
    /// below leans more on all but narrow keys. Still moving, a curved pull may yet straighten, so
    /// only a clear turn, a steep lean or reaching row 3 makes it a swipe.
    static func isPull(_ path: [CGPoint], rowPitch: CGFloat, lifted: Bool) -> Bool {
        guard let start = path.first, let lowest = path.max(by: { $0.y < $1.y }) else { return false }
        let dx = lowest.x - start.x
        let dy = lowest.y - start.y
        guard dy > 0, dy < 1.6 * rowPitch, abs(dx) < (lifted ? 0.33 : 0.6) * dy else { return false }
        let length = hypot(dx, dy)
        let bend = max(6, 0.15 * length)
        return path.allSatisfy { abs(dx * ($0.y - start.y) - dy * ($0.x - start.x)) < bend * length }
    }
}

extension KeyboardKeyPlaneView {
    /// A finger is lifting: a stroke on a digit's key taken for a pull so far, but with a swipe's
    /// path, becomes the swipe now. On keys wider than the rows are apart, reaching row 2 is far enough.
    func typrLift(id: Int, sample: TypingLogTouchSample) {
        guard let touch = engine.touches[id], engine.layout.typrCarriesRowOneNumber(touch.key) else { return }
        _ = swipe?.moved(id: id, to: sample.point, time: sample.timestamp, lifted: true)
    }
}

@MainActor
extension KeyboardLayout {
    var typrRowPitch: CGFloat { metrics.keyHeight + metrics.rowGap }

    func typrCarriesRowOneNumber(_ key: KeyboardKey) -> Bool {
        metrics.pad == nil && flicksHere && key.flick != nil
    }

    /// Whether Swipe typing leaves `touch` to its flick, by its whole path so far: one straight stroke
    /// down, and back up along it, is a pull; any other shape is a swipe, however late it shows.
    func typrKeepsPull(_ touch: FullKeyboardEngine.ActiveTouch, along path: [CGPoint], lifted: Bool) -> Bool {
        guard typrCarriesRowOneNumber(touch.key) else { return touch.flick != nil }
        return TyprRowOneNumbers.isPull(path, rowPitch: typrRowPitch, lifted: lifted)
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
