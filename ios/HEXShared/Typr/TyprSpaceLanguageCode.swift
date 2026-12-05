import UIKit

/// Typr: the space bar names its language by a short uppercase code ("DE", "EN") rather than
/// its name ("Deutsch"). Only when another active language shares that code does it add what
/// tells them apart: the script where theirs differ ("ZH-HANS", "ZH-HANT"), else the region
/// ("EN-US", "EN-GB"). On every page and field, the joined Typr key included. The plane draws
/// it (`KeyboardKeyPlaneView.typrSpaceCode`) in place of upstream's `spaceLabel`, shrunk to fit.
nonisolated enum TyprSpaceLanguageCode {
    /// How far a label shrinks to fit its space bar before it truncates.
    static let minimumLabelScale: CGFloat = 0.5
    /// Room kept clear on each side of the label.
    static let labelInset: CGFloat = 2

    /// `identifier` ("de", "en_US", "zh-Hant") as the space bar shows it among `active`.
    static func label(_ identifier: String, active: [String] = []) -> String {
        let language = code(identifier)
        let twins = Set(active.filter { code($0) == language }.map { $0.replacingOccurrences(of: "_", with: "-").lowercased() })
        guard twins.count > 1 else { return language }
        if Set(twins.compactMap(script)).count > 1, let script = script(identifier) {
            return "\(language)-\(script)"
        }
        guard let region = region(identifier) else { return language }
        return "\(language)-\(region)"
    }

    /// The space bar's label: the keyboard language while the space bar switches between two
    /// or more, else, with Full Access, the dictation language (and where it pastes translated).
    @MainActor static func spaceLabel(_ languages: KeyboardLanguageList, model: KeyboardViewModel) -> String? {
        if languages.switches {
            return label(languages.current.inputModeLanguage, active: languages.languages.map(\.inputModeLanguage))
        }
        guard model.hasFullAccess, let source = model.effectiveLanguage else { return nil }
        guard let target = model.pasteChoice?.target else { return label(source) }
        return "\(label(source)) → \(label(target))"
    }

    /// `font`, smaller where `text` is wider than `width`, down to `minimumLabelScale`.
    static func fittedFont(_ text: String, font: UIFont, width: CGFloat) -> UIFont {
        func widthAt(_ size: CGFloat) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font.withSize(size)]).width
        }
        let natural = widthAt(font.pointSize)
        guard natural > width, natural > 0 else { return font }
        let smallest = font.pointSize * minimumLabelScale
        var size = max(smallest, font.pointSize * width / natural)
        while size > smallest, widthAt(size) > width { size = max(smallest, size - 0.25) }
        return font.withSize(size)
    }

    private static func parsed(_ identifier: String) -> Locale.Language {
        Locale.Language(identifier: identifier.replacingOccurrences(of: "_", with: "-"))
    }

    private static func code(_ identifier: String) -> String {
        let fallback = String(identifier.prefix { $0 != "-" && $0 != "_" })
        let code = parsed(identifier).languageCode?.identifier ?? fallback
        return (code.isEmpty ? fallback : code).uppercased()
    }

    private static func script(_ identifier: String) -> String? {
        let language = parsed(identifier)
        let script = language.script ?? Locale.Language(identifier: language.maximalIdentifier).script
        return script?.identifier.uppercased()
    }

    private static func region(_ identifier: String) -> String? {
        let language = parsed(identifier)
        let region = language.region ?? Locale.Language(identifier: language.maximalIdentifier).region
        return region?.identifier.uppercased()
    }
}

@MainActor
extension KeyboardKeyPlaneView {
    /// One line, centred, shrunk to fit the space bar (`TyprSpaceLanguageCode.fittedFont`), and
    /// cut short with an ellipsis only past that.
    func drawTyprSpaceLabel(_ text: String, in frame: CGRect, font: UIFont, color: UIColor) {
        let width = max(0, frame.width - 2 * TyprSpaceLanguageCode.labelInset)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: TyprSpaceLanguageCode.fittedFont(text, font: font, width: width),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        let height = (text as NSString).size(withAttributes: attributes).height
        (text as NSString).draw(
            with: CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: attributes,
            context: nil
        )
    }
}
