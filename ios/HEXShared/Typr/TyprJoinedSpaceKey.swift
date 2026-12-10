import UIKit

/// Typr: Settings › Typr › Joined space and Typr key. The Typr (Hex) key sits right of the
/// space bar and both draw as one keycap split by a sloping seam: an S-shaped line on the
/// standard design, a slanted soft shadow on the mechanical one. The seam is drawing only:
/// touches keep the keys' straight frames. A quick tap on the Typr key types a space through
/// the space bar's own path, a hold dictates while held (`TyprHoldToTalk`) and sliding up then
/// locks it (`TyprVoiceLock`). Before the hold, a quick swipe up dictates locked at once, a
/// swipe down switches to the minimal keyboard, a slide left moves the cursor as a held space
/// bar does (`TyprJoinedCursor`), right opens the style menu, and a diagonal does nothing
/// (`TyprKeySwipe`).
struct TyprJoinedSpaceKey: Equatable {
    let space: CGRect
    let typr: CGRect
    let radius: CGFloat

    /// The standard design's seam: 2 px at 3x.
    static let lineWidth: CGFloat = 2.0 / 3.0
    /// The engine touch a tap on the Typr key types its space with; the key plane's own count up from 0.
    static let spaceTouchID = Int.min

    static var isEnabled: Bool { TyprSettings.shared.joinedSpaceKey }

    /// Where the Typr key goes: right of space while the setting is on, else where it was chosen.
    static func placement(_ chosen: HexKeyPlacement, enabled: Bool = TyprJoinedSpaceKey.isEnabled) -> HexKeyPlacement {
        enabled ? .rightOfSpace : chosen
    }

    /// nil unless the setting is on and the Typr key is on the bottom row directly right of a
    /// space bar of its height, their touch targets meeting (no key between them). `scale`: put
    /// the keycaps on whole device pixels, as the key plane draws keys.
    init?(layout: KeyboardLayout, enabled: Bool = TyprJoinedSpaceKey.isEnabled, scale: CGFloat? = nil) {
        guard enabled, let typr = layout.key(.hex), typr.row == 3, let space = layout.keys.first(where: {
            $0.kind == .space && $0.row == 3 && $0.frame.maxX < typr.frame.minX
                && abs($0.hitFrame.maxX - typr.hitFrame.minX) < 0.01
                && abs($0.frame.minY - typr.frame.minY) < 0.01
                && abs($0.frame.height - typr.frame.height) < 0.01
        }) else { return nil }
        self.space = Self.aligned(space.frame, scale: scale)
        self.typr = Self.aligned(typr.frame, scale: scale)
        radius = layout.metrics.cornerRadius
    }

    static func aligned(_ rect: CGRect, scale: CGFloat?) -> CGRect {
        guard let scale else { return rect }
        let x0 = (rect.minX * scale).rounded() / scale
        let x1 = (rect.maxX * scale).rounded() / scale
        let y0 = (rect.minY * scale).rounded() / scale
        let y1 = (rect.maxY * scale).rounded() / scale
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    var frame: CGRect { space.union(typr) }

    /// Types a space as a tap on the space bar does (double-space period, smart spacing and
    /// rollover included): a touch down and up in the space bar's middle.
    @MainActor static func typeSpace(with engine: FullKeyboardEngine, enabled: Bool = TyprJoinedSpaceKey.isEnabled) {
        guard let joined = TyprJoinedSpaceKey(layout: engine.layout, enabled: enabled) else { return }
        let point = CGPoint(x: joined.space.midX, y: joined.space.midY)
        engine.touchBegan(id: spaceTouchID, at: point)
        engine.touchEnded(id: spaceTouchID, at: point)
    }

    // MARK: - Standard design

    /// The sloping S-shaped seam, as fractions of the key height from the Typr keycap's left
    /// edge: it leaves the top edge just inside the Typr key, rounds into a straight slant and
    /// rounds out into the bottom edge well inside the space bar.
    static func seamPoints(cap: CGRect) -> (top: CGPoint, slantTop: CGPoint, slantBottom: CGPoint, bottom: CGPoint) {
        let h = cap.height
        return (
            CGPoint(x: cap.minX + 0.05 * h, y: cap.minY),
            CGPoint(x: cap.minX - 0.165 * h, y: cap.minY + 0.15 * h),
            CGPoint(x: cap.minX - 0.32 * h, y: cap.minY + 0.83 * h),
            CGPoint(x: cap.minX - 0.545 * h, y: cap.maxY)
        )
    }

    static func seam(cap: CGRect) -> UIBezierPath {
        let p = seamPoints(cap: cap)
        let dx = p.slantBottom.x - p.slantTop.x
        let dy = p.slantBottom.y - p.slantTop.y
        // Where the straight slant, extended, meets the top and bottom edges.
        let topCorner = CGPoint(x: p.slantTop.x - dx * (p.slantTop.y - cap.minY) / dy, y: cap.minY)
        let bottomCorner = CGPoint(x: p.slantBottom.x + dx * (cap.maxY - p.slantBottom.y) / dy, y: cap.maxY)
        func toward(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat = 0.6) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        let path = UIBezierPath()
        path.move(to: p.top)
        path.addCurve(to: p.slantTop, controlPoint1: toward(p.top, topCorner, 0.72), controlPoint2: toward(p.slantTop, topCorner, 0.72))
        path.addLine(to: p.slantBottom)
        path.addCurve(to: p.bottom, controlPoint1: toward(p.slantBottom, bottomCorner), controlPoint2: toward(p.bottom, bottomCorner))
        return path
    }

    /// The Typr key's part of the joined keycap: right of the seam.
    static func typrRegion(cap: CGRect, radius: CGFloat) -> UIBezierPath {
        let path = seam(cap: cap)
        path.addLine(to: CGPoint(x: cap.maxX - radius, y: cap.maxY))
        path.addQuadCurve(to: CGPoint(x: cap.maxX, y: cap.maxY - radius), controlPoint: CGPoint(x: cap.maxX, y: cap.maxY))
        path.addLine(to: CGPoint(x: cap.maxX, y: cap.minY + radius))
        path.addQuadCurve(to: CGPoint(x: cap.maxX - radius, y: cap.minY), controlPoint: CGPoint(x: cap.maxX, y: cap.minY))
        path.close()
        return path
    }

    static func seamColor(isDark: Bool) -> UIColor {
        isDark ? UIColor(white: CGFloat(0x76) / 255, alpha: 1) : UIColor(white: 0, alpha: 0.24)
    }

    /// Draws both keys' keycap; the Typr key's control draws only its mark over it.
    func draw(in context: CGContext, palette: FullKeyboardPalette, spacePressed: Bool, typrPressed: Bool) {
        if TyprKeycaps.isMechanical {
            drawMechanical(in: context, isDark: palette.isDark, spacePressed: spacePressed, typrPressed: typrPressed)
            return
        }
        context.saveGState()
        UIBezierPath(roundedRect: frame, cornerRadius: radius).addClip()
        context.setFillColor((spacePressed ? palette.spaceHeldFill : palette.keyFill).cgColor)
        context.fill(frame)
        if spacePressed || typrPressed {
            // Keep the two fills apart without stacking translucent colours.
            context.saveGState()
            Self.typrRegion(cap: typr, radius: radius).addClip()
            context.clear(frame)
            context.setFillColor((typrPressed ? palette.keyPressedFill : palette.keyFill).cgColor)
            context.fill(frame)
            context.restoreGState()
        }
        let seam = Self.seam(cap: typr.insetBy(dx: 0, dy: Self.lineWidth / 2))
        seam.lineWidth = Self.lineWidth
        Self.seamColor(isDark: palette.isDark).setStroke()
        seam.stroke()
        context.restoreGState()
    }

    // MARK: - Mechanical design

    /// The mechanical seam's centre line: halfway between the keys at the face's middle,
    /// leaning right towards the top by `TyprMechanicalKeycap.seamSlant`.
    func mechanicalSeamX(atY y: CGFloat, face: CGRect) -> CGFloat {
        (space.maxX + typr.minX) / 2 + TyprMechanicalKeycap.seamSlant * (face.midY - y)
    }

    private func drawMechanical(in context: CGContext, isDark: Bool, spacePressed: Bool, typrPressed: Bool) {
        let keycap = TyprMechanicalKeycap(isDark: isDark)
        let face = keycap.faceRect(frame)
        let half = TyprMechanicalKeycap.seamGap / 2
        func seam(_ y: CGFloat, _ dx: CGFloat) -> CGPoint {
            CGPoint(x: mechanicalSeamX(atY: y, face: face) + dx, y: y)
        }
        drawMechanicalSeamShadow(in: context, keycap: keycap, face: face, half: half)
        let spaceBase = TyprMechanicalKeycap.roundedPolygon([
            CGPoint(x: frame.minX, y: frame.minY), seam(frame.minY, -half),
            seam(frame.maxY, -half), CGPoint(x: frame.minX, y: frame.maxY),
        ], radius: radius)
        let typrBase = TyprMechanicalKeycap.roundedPolygon([
            seam(frame.minY, half), CGPoint(x: frame.maxX, y: frame.minY),
            CGPoint(x: frame.maxX, y: frame.maxY), seam(frame.maxY, half),
        ], radius: radius)
        keycap.drawBase(in: context, path: spaceBase, rect: frame)
        keycap.drawBase(in: context, path: typrBase, rect: frame)
        let faceRadius = keycap.faceRadius(radius)
        let spaceFace = TyprMechanicalKeycap.roundedPolygon([
            CGPoint(x: face.minX, y: face.minY), seam(face.minY, -half),
            seam(face.maxY, -half), CGPoint(x: face.minX, y: face.maxY),
        ], radius: faceRadius)
        let typrFace = TyprMechanicalKeycap.roundedPolygon([
            seam(face.minY, half), CGPoint(x: face.maxX, y: face.minY),
            CGPoint(x: face.maxX, y: face.maxY), seam(face.maxY, half),
        ], radius: faceRadius)
        keycap.drawFace(in: context, path: spaceFace, rect: face, color: spacePressed ? keycap.keyPressedFill : keycap.keyFill)
        keycap.drawFace(in: context, path: typrFace, rect: face, color: typrPressed ? keycap.keyPressedFill : keycap.keyFill)
    }

    /// A soft shadow along the slanted gap between the two bases: feathered across the seam
    /// and towards its ends, with no hard edge.
    private func drawMechanicalSeamShadow(in context: CGContext, keycap: TyprMechanicalKeycap, face: CGRect, half: CGFloat) {
        let top = frame.minY + 0.5 * radius, bottom = frame.maxY - 0.5 * radius
        let reach = half + 1.5
        let fill = keycap.seamFill
        let across = [fill.withAlphaComponent(0).cgColor, fill.cgColor, fill.withAlphaComponent(0).cgColor]
        let along = [UIColor(white: 0, alpha: 0).cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor(white: 0, alpha: 0).cgColor]
        guard let columns = CGGradient(colorsSpace: nil, colors: across as CFArray, locations: [0, 0.5, 1]),
              let rows = CGGradient(colorsSpace: nil, colors: along as CFArray, locations: [0, 0.25, 0.75, 1])
        else { return }
        let local = CGRect(x: -reach, y: top - face.midY - 1.5, width: 2 * reach, height: bottom - top + 3)
        context.saveGState()
        context.concatenate(CGAffineTransform(
            a: 1, b: 0, c: -TyprMechanicalKeycap.seamSlant, d: 1,
            tx: mechanicalSeamX(atY: face.midY, face: face), ty: face.midY
        ))
        context.clip(to: local)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.drawLinearGradient(columns, start: CGPoint(x: -reach, y: 0), end: CGPoint(x: reach, y: 0), options: [])
        context.setBlendMode(.destinationIn)
        context.drawLinearGradient(rows, start: CGPoint(x: 0, y: local.minY), end: CGPoint(x: 0, y: local.maxY), options: [])
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

@MainActor
extension KeyboardKeyPlaneView {
    /// Draws the joined keycap where `key`, a space bar, joins the Typr key; false (nothing
    /// drawn) where it doesn't, and the space bar draws its own.
    func drawTyprJoinedSpace(_ key: KeyboardKey, held: Bool, in context: CGContext) -> Bool {
        let scale = max(1, traitCollection.displayScale)
        guard let joined = TyprJoinedSpaceKey(layout: engine.layout, scale: scale),
              joined.space == TyprJoinedSpaceKey.aligned(key.frame, scale: scale) else { return false }
        joined.draw(in: context, palette: palette, spacePressed: held, typrPressed: typrKeyPressed)
        return true
    }
}

/// Typr: a press on a Typr key joined to space, from touch-down to lift. A quick tap types a
/// space and never reaches the host's `onPress` (which arms in-keyboard dictation and opens the
/// microphone), so no microphone indicator or paused music: the press is held back until the
/// hold fires and dictation starts. From then on it is push to talk: lifting finishes the
/// dictation, however long the hold, and so does the system cancelling the touch. Sliding up
/// `lockDistance` while it dictates locks it hands free (`TyprVoiceLock`), as upstream's
/// tap-started one runs, until Done. A key that isn't joined is upstream's throughout.
nonisolated struct TyprHoldToTalk: Equatable, Sendable {
    /// The upward slide, after dictation starts, that locks it: about one key row (a 42 to 46 pt
    /// key plus its gap), so a held finger's drift never locks it while a thumb on the bottom row
    /// reaches it without leaving the keys. Measured from touch-down, where a still hold can have
    /// drifted at most upstream's 10 pt slop.
    static let lockDistance: CGFloat = 50

    enum Release: Equatable, Sendable {
        case typeSpace
        /// Dictation keeps running; Done finishes it.
        case latch
        /// Lifting finishes the dictation, as upstream's hold does.
        case pushToTalk
    }

    private var joinsSpace = false
    private var pendingPress: TimeInterval?
    private var origin: CGPoint = .zero
    /// The hold fired on a joined key: dictation started and the lock is in reach.
    private(set) var isDictating = false
    private(set) var isLocked = false
    /// How far up towards the lock the finger is, 0 to 1.
    private(set) var lockProgress: CGFloat = 0

    /// The press time to report to `onPress` now, or nil when it is held back for a hold.
    mutating func touchDown(pressedAt: TimeInterval, at point: CGPoint, joinsSpace: Bool) -> TimeInterval? {
        self.joinsSpace = joinsSpace
        origin = point
        isDictating = false
        isLocked = false
        lockProgress = 0
        pendingPress = joinsSpace ? pressedAt : nil
        return joinsSpace ? nil : pressedAt
    }

    /// The hold fired and starts dictation: the held-back press, once.
    mutating func holdFired() -> TimeInterval? {
        isDictating = joinsSpace
        defer { pendingPress = nil }
        return pendingPress
    }

    /// A quick swipe up claimed the press: dictation starts locked, with the held-back press.
    mutating func startLocked() -> TimeInterval? {
        guard joinsSpace else { return nil }
        isDictating = true
        isLocked = true
        lockProgress = 1
        defer { pendingPress = nil }
        return pendingPress
    }

    /// The finger moved to `point`; true when this move locked the dictation.
    mutating func moved(to point: CGPoint) -> Bool {
        guard isDictating, !isLocked else { return false }
        lockProgress = min(1, max(0, (origin.y - point.y) / Self.lockDistance))
        isLocked = lockProgress >= 1
        return isLocked
    }

    /// What lifting does, when `output` ended the press; nil: upstream's.
    func release(_ output: HexKeyGesture.Output) -> Release? {
        guard joinsSpace else { return nil }
        switch output {
        case .tap:
            return .typeSpace
        case .release:
            guard isDictating else { return nil }
            return isLocked ? .latch : .pushToTalk
        default:
            return nil
        }
    }

    /// What the system taking the touch (a call, Control Center, a system gesture) does: an
    /// unlocked push to talk finishes as lifting does, a locked dictation runs on; nil: upstream's.
    func cancel() -> Release? {
        release(.release)
    }
}
