import Foundation
import Security

/// A cloud model provider for Typr's cloud cleanup.
nonisolated enum TyprCloudProvider: String, CaseIterable, Identifiable, Sendable {
    case anthropic
    case openAI = "openai"
    case deepSeek = "deepseek"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openAI: "OpenAI"
        case .deepSeek: "DeepSeek"
        }
    }

    /// A small, fast model that is good enough to fix misheard words.
    var defaultModel: String {
        switch self {
        case .anthropic: "claude-haiku-5-5"
        case .openAI: "gpt-4.1-mini"
        case .deepSeek: "deepseek-flash"
        }
    }
}

/// Typr's cloud cleanup switches in the shared App Group, so in-keyboard dictation reads them
/// too. The API keys live in the Keychain (`TyprCloudKeychain`), never here.
nonisolated struct TyprCloudCleanupSettings {
    private enum Key {
        static let enabled = "typr.cloudCleanup.enabled"
        static let provider = "typr.cloudCleanup.provider"
        static func model(_ provider: TyprCloudProvider) -> String {
            "typr.cloudCleanup.model.\(provider.rawValue)"
        }
    }

    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup)) {
        self.defaults = defaults
    }

    /// Off by default: every dictation goes to the chosen provider while it is on.
    var isEnabled: Bool {
        get { defaults?.bool(forKey: Key.enabled) ?? false }
        nonmutating set { defaults?.set(newValue, forKey: Key.enabled) }
    }

    var provider: TyprCloudProvider {
        get { defaults?.string(forKey: Key.provider).flatMap(TyprCloudProvider.init(rawValue:)) ?? .anthropic }
        nonmutating set { defaults?.set(newValue.rawValue, forKey: Key.provider) }
    }

    /// The model ID for a provider; its default until one is chosen.
    func model(for provider: TyprCloudProvider) -> String {
        let stored = defaults?.string(forKey: Key.model(provider))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? provider.defaultModel : stored
    }

    func setModel(_ model: String, for provider: TyprCloudProvider) {
        defaults?.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.model(provider))
    }
}

/// The providers' API keys, one Keychain item each, shared by the app and the keyboard.
///
/// The access group is the App Group itself: on iOS an app's App Group IDs are keychain
/// access groups too, so the keys need no `keychain-access-groups` entitlement and follow
/// the App Group the overlay sets for Typr. The keyboard reads them only with Full Access.
nonisolated enum TyprCloudKeychain {
    private static let service = "typr.cloudCleanup.apiKey"

    private static func query(_ provider: TyprCloudProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecAttrAccessGroup as String: KeyboardBridge.appGroup,
        ]
    }

    static func key(for provider: TyprCloudProvider) -> String? {
        var request = query(provider)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else { return nil }
        return key
    }

    /// Stores the key, or deletes it when the key is empty.
    @discardableResult
    static func setKey(_ key: String, for provider: TyprCloudProvider) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = query(provider)
        guard !trimmed.isEmpty else {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(trimmed.utf8)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(base.merging(update) { $1 } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}
