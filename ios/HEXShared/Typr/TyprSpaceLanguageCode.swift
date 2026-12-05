import Foundation

/// Typr: the space bar names its language by a short uppercase code ("DE", "EN") rather than
/// its name ("Deutsch"), with the region ("EN-US", "EN-GB") only when another active language
/// shares that code. On every page and field, the joined Typr key included.
nonisolated enum TyprSpaceLanguageCode {
    /// `identifier` ("de", "en_US", "fr-CA") as the space bar shows it among `active`.
    static func label(_ identifier: String, active: [String] = []) -> String {
        let language = code(identifier)
        let twins = Set(active.filter { code($0) == language }.map { normalized($0).lowercased() })
        guard twins.count > 1, let region = region(identifier) else { return language }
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

    private static func normalized(_ identifier: String) -> String {
        identifier.replacingOccurrences(of: "_", with: "-")
    }

    private static func code(_ identifier: String) -> String {
        let fallback = String(normalized(identifier).prefix { $0 != "-" })
        let language = Locale.Language(identifier: normalized(identifier)).languageCode?.identifier ?? fallback
        return (language.isEmpty ? fallback : language).uppercased()
    }

    private static func region(_ identifier: String) -> String? {
        let language = Locale.Language(identifier: normalized(identifier))
        let region = language.region ?? Locale.Language(identifier: language.maximalIdentifier).region
        return region?.identifier.uppercased()
    }
}
