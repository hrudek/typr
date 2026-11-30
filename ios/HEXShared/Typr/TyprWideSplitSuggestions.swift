import UIKit

/// Settings › Typr › Wide split suggestions: on the split keyboard the predictive bar reaches
/// from its own half into the middle between the halves, so its three words have room, and a
/// word too long for its slot shrinks further before it truncates. Off, or on a keyboard that
/// is not split, the bar is upstream's.
nonisolated enum TyprWideSplitSuggestions {
    /// How far the bar may grow: to this many times its half's width, and never past the
    /// middle between the halves, so every word stays in reach of that half's thumb.
    static let maxHalfWidths: CGFloat = 1.45
    /// Upstream's size for a word that does not fit at 17 pt.
    static let smallFontSize: CGFloat = 15
    /// The smallest a word shrinks to before it truncates.
    static let minFontSize: CGFloat = 12

    nonisolated(unsafe) static var enabledOverride: Bool?
    static var isEnabled: Bool { enabledOverride ?? TyprSettings.shared.wideSplitSuggestions }

    /// Whether the strip on screen is a widened split bar; `FullKeyboardView` sets it on layout.
    nonisolated(unsafe) static var shrinksWords = false

    static func widens(_ layout: KeyboardLayout) -> Bool { isEnabled && layout.split != nil }

    /// The bar's left edge over the right half: upstream's, or with the feature on as far left
    /// as `maxHalfWidths` and the middle allow.
    static func rightBarMinX(split: SplitGeometry, barMaxX: CGFloat, enabled: Bool = TyprWideSplitSuggestions.isEnabled) -> CGFloat {
        let upstream = split.rightEdge - SplitGeometry.stripLead
        guard enabled else { return upstream }
        let half = barMaxX - split.rightEdge
        return min(upstream, max(split.middle, barMaxX - maxHalfWidths * half))
    }

    /// The same for the bar over the left half (the Hex key on the left), mirrored.
    static func leftBarMaxX(split: SplitGeometry, barMinX: CGFloat, enabled: Bool = TyprWideSplitSuggestions.isEnabled) -> CGFloat {
        let upstream = split.leftEdge + SplitGeometry.stripLead
        guard enabled else { return upstream }
        let half = split.leftEdge - barMinX
        return max(upstream, min(split.middle, barMinX + maxHalfWidths * half))
    }

    /// The font for a word too wide for its slot at 17 pt: upstream's 15 pt, or on a widened
    /// bar the size that fits `maxWidth`, down to `minFontSize`.
    @MainActor static func smallFont(for text: String, fitting maxWidth: CGFloat) -> UIFont {
        let font = UIFont.systemFont(ofSize: smallFontSize, weight: .regular)
        guard shrinksWords else { return font }
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        return UIFont.systemFont(ofSize: fittingSize(widthAtSmall: width, maxWidth: maxWidth), weight: .regular)
    }

    /// The size, in half points, at which a word `widthAtSmall` wide at 15 pt fits `maxWidth`.
    static func fittingSize(widthAtSmall: CGFloat, maxWidth: CGFloat) -> CGFloat {
        guard widthAtSmall > maxWidth, widthAtSmall > 0 else { return smallFontSize }
        let size = (smallFontSize * maxWidth / widthAtSmall * 2).rounded(.down) / 2
        return min(smallFontSize, max(minFontSize, size))
    }
}
