import SwiftUI
import UIKit

struct TyprMechanicalKeycap {
    let isDark: Bool

    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    var keyFill: UIColor { isDark ? Self.rgb(0x262626) : Self.rgb(0xE9EAEE) }
    var keyPressedFill: UIColor { isDark ? Self.rgb(0x3A3A3A) : Self.rgb(0xD3D6DC) }
    var keyLabel: UIColor { isDark ? Self.rgb(0x929292) : Self.rgb(0x6A6D74) }

    static let highlightWidth: CGFloat = 0.5
    /// The joined space and Typr keycap's seam (`TyprJoinedSpaceKey`): its width and its slant
    /// (x per y, leaning right towards the top).
    static let seamGap: CGFloat = 3.5
    static let seamSlant: CGFloat = 0.21

    var seamFill: UIColor { UIColor(white: isDark ? 0.05 : 0.7, alpha: 1) }

    private var baseStops: [(CGFloat, UIColor)] {
        let stops: [(CGFloat, CGFloat)] = isDark
            ? [(0, 0.18), (0.06, 0.165), (0.15, 0.085), (0.6, 0.08), (0.92, 0.06), (1, 0.035)]
            : [(0, 0.97), (0.06, 0.93), (0.15, 0.8), (0.6, 0.78), (0.92, 0.72), (1, 0.66)]
        return stops.map { ($0.0, UIColor(white: $0.1, alpha: 1)) }
    }

    private var faceStops: [(CGFloat, UIColor)] {
        let stops: [(CGFloat, CGFloat)] = isDark
            ? [(0, 0.12), (0.25, 0.055), (0.5, 0.02), (0.62, 0), (0.82, 0), (1, 0.08)]
            : [(0, 0.75), (0.3, 0.35), (0.6, 0), (0.85, 0), (1, 0.25)]
        return stops.map { ($0.0, UIColor(white: 1, alpha: $0.1)) }
    }

    private var highlight: UIColor { UIColor(white: 1, alpha: isDark ? 0.28 : 1) }
    private var shadow: UIColor { UIColor(white: 0, alpha: isDark ? 0.6 : 0.22) }

    func faceRect(_ cap: CGRect) -> CGRect {
        let side = cap.height * 0.062
        let top = cap.height * 0.062
        let bottom = cap.height * 0.105
        return CGRect(x: cap.minX + side, y: cap.minY + top, width: cap.width - 2 * side, height: cap.height - top - bottom)
    }

    func faceRadius(_ radius: CGFloat) -> CGFloat { max(2, radius - 2) }

    private func drawGradient(in context: CGContext, rect: CGRect, stops: [(CGFloat, UIColor)]) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: stops.map { $0.1.cgColor } as CFArray,
            locations: stops.map { $0.0 }
        ) else { return }
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.midX, y: rect.minY),
            end: CGPoint(x: rect.midX, y: rect.maxY),
            options: []
        )
    }

    func drawBase(in context: CGContext, path: UIBezierPath, rect: CGRect) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4, color: shadow.cgColor)
        context.addPath(path.cgPath)
        context.setFillColor(seamFill.cgColor)
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(path.cgPath)
        context.clip()
        drawGradient(in: context, rect: rect, stops: baseStops)
        context.restoreGState()
    }

    func drawFace(in context: CGContext, path: UIBezierPath, rect: CGRect, color: UIColor) {
        context.saveGState()
        context.addPath(path.cgPath)
        context.clip()
        context.setFillColor(highlight.cgColor)
        context.fill(rect)
        let lowered = UIBezierPath(cgPath: path.cgPath)
        lowered.apply(CGAffineTransform(translationX: 0, y: Self.highlightWidth))
        context.addPath(lowered.cgPath)
        context.clip()
        context.setFillColor(color.cgColor)
        context.fill(rect)
        drawGradient(in: context, rect: rect, stops: faceStops)
        context.restoreGState()
    }

    /// A closed polygon through `points` with each corner rounded by `radius`.
    static func roundedPolygon(_ points: [CGPoint], radius: CGFloat) -> UIBezierPath {
        let path = CGMutablePath()
        let first = points[0], last = points[points.count - 1]
        path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for (index, corner) in points.enumerated() {
            path.addArc(tangent1End: corner, tangent2End: points[(index + 1) % points.count], radius: radius)
        }
        path.closeSubpath()
        return UIBezierPath(cgPath: path)
    }

    func draw(in context: CGContext, rect: CGRect, face color: UIColor, radius: CGFloat) {
        drawBase(in: context, path: UIBezierPath(roundedRect: rect, cornerRadius: radius), rect: rect)
        let face = faceRect(rect)
        drawFace(in: context, path: UIBezierPath(roundedRect: face, cornerRadius: faceRadius(radius)), rect: face, color: color)
    }
}

enum TyprKeycaps {
    private struct Scope {
        let keycap: TyprMechanicalKeycap
        let keyFill: UIColor
        let heldFills: [UIColor]
    }

    nonisolated(unsafe) private static var scope: Scope?

    nonisolated(unsafe) static var designOverride: Bool?

    static var isMechanical: Bool { designOverride ?? TyprSettings.shared.mechanicalKeyboard }

    static func begin(_ palette: FullKeyboardPalette?) {
        guard let palette, isMechanical else {
            scope = nil
            return
        }
        scope = Scope(
            keycap: TyprMechanicalKeycap(isDark: palette.isDark),
            keyFill: palette.keyFill,
            heldFills: [palette.keyPressedFill, palette.keyHeldFill, palette.systemHeldFill, palette.functionHeldFill, palette.spaceHeldFill]
        )
    }

    static func end() { scope = nil }

    static var ink: UIColor? { scope?.keycap.keyLabel }

    static func inkFrame(_ cap: CGRect) -> CGRect { scope?.keycap.faceRect(cap) ?? cap }

    static func fillKeycap(_ context: CGContext, _ rect: CGRect, fill: UIColor, radius: CGFloat) -> Bool {
        guard let scope else { return false }
        scope.keycap.draw(in: context, rect: rect, face: face(for: fill, in: scope), radius: radius)
        return true
    }

    private static func face(for fill: UIColor, in scope: Scope) -> UIColor {
        if fill.isEqual(scope.keyFill) { return scope.keycap.keyFill }
        if scope.heldFills.contains(where: { fill.isEqual($0) }) { return scope.keycap.keyPressedFill }
        return fill
    }
}

extension View {
    func typrMechanicalKeycap(isDark: Bool, pressed: Bool, face: Color? = nil) -> some View {
        modifier(TyprMechanicalKeycapBackground(isDark: isDark, pressed: pressed, face: face))
    }
}

private struct TyprMechanicalKeycapBackground: ViewModifier {
    let isDark: Bool
    let pressed: Bool
    let face: Color?

    private static let bleed: CGFloat = 6

    @ViewBuilder
    func body(content: Content) -> some View {
        if TyprKeycaps.isMechanical {
            let keycap = TyprMechanicalKeycap(isDark: isDark)
            let color = face.map { UIColor($0) } ?? (pressed ? keycap.keyPressedFill : keycap.keyFill)
            content.background {
                Canvas { context, size in
                    context.withCGContext { cg in
                        let rect = CGRect(origin: .zero, size: size).insetBy(dx: Self.bleed, dy: Self.bleed)
                        keycap.draw(in: cg, rect: rect, face: color, radius: HexTheme.controlRadius)
                    }
                }
                .padding(-Self.bleed)
                .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

extension TyprKeycaps {
    /// The minimal keyboard's key labels on the mechanical keycaps: the full keyboard's
    /// (`keyLabel`); nil on the flat design, which keeps upstream's colours.
    static func keyInk(isDark: Bool) -> UIColor? {
        isMechanical ? TyprMechanicalKeycap(isDark: isDark).keyLabel : nil
    }

    /// The minimal keyboard's space bar label: the full keyboard's (`keyTextMuted`).
    static func spaceInk(isDark: Bool) -> UIColor? {
        isMechanical ? FullKeyboardPalette(isDark: isDark).keyTextMuted : nil
    }
}
