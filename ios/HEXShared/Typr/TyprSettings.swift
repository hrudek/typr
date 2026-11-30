import Foundation

struct TyprSettings {
    static let mechanicalKeyboardKey = "typr.mechanicalKeyboard"
    static let wideSplitSuggestionsKey = "typr.wideSplitSuggestions"

    nonisolated(unsafe) static let shared = TyprSettings()

    let defaults: UserDefaults?

    init(defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup)) {
        self.defaults = defaults
    }

    var mechanicalKeyboard: Bool {
        get { defaults?.object(forKey: Self.mechanicalKeyboardKey) as? Bool ?? true }
        nonmutating set { defaults?.set(newValue, forKey: Self.mechanicalKeyboardKey) }
    }

    var wideSplitSuggestions: Bool {
        get { defaults?.bool(forKey: Self.wideSplitSuggestionsKey) ?? false }
        nonmutating set { defaults?.set(newValue, forKey: Self.wideSplitSuggestionsKey) }
    }
}
