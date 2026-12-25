import SwiftUI

struct TyprCloudCleanupLink: View {
    var body: some View {
        NavigationLink {
            TyprCloudCleanupPage()
        } label: {
            SettingsLinkLabel(title: "Cloud cleanup", icon: "cloud")
        }
        .buttonStyle(.plain)
    }
}

/// Settings › Typr › Cloud cleanup: the switch, the provider, its API key and model.
struct TyprCloudCleanupPage: View {
    private let settings = TyprCloudCleanupSettings()
    private let log = TyprCloudCleanupLog.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var entries: [TyprCloudCleanupEntry] = []
    @State private var isEnabled = TyprCloudCleanupSettings().isEnabled
    @State private var provider = TyprCloudCleanupSettings().provider
    @State private var apiKey = ""
    @State private var model = ""
    @State private var models: [TyprCloudModel] = []
    @State private var modelsFailed = false

    var body: some View {
        SettingsPageScaffold(title: "Cloud cleanup") {
            SettingsCard {
                SettingsToggleRow(
                    title: "Clean up in the cloud",
                    detail: "Every dictation, in the app and in the keyboard, is sent to the provider below to fix misheard words. Replaces the Apple Intelligence cleanup.",
                    isOn: $isEnabled
                )
                if isEnabled && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SettingsDivider()
                    Label("Add a \(provider.name) API key to use cloud cleanup", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(HexTheme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
            SettingsCard {
                SettingsAdaptiveRow(title: "Provider") {
                    Picker("Provider", selection: $provider) {
                        ForEach(TyprCloudProvider.allCases) { provider in
                            Text(provider.name).tag(provider)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(HexTheme.textMuted)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                SettingsDivider()
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRowLabel(title: "API key", detail: "Kept in this iPhone's Keychain")
                    SecureField("Paste your \(provider.name) API key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                SettingsDivider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SettingsRowLabel(title: "Model", detail: modelDetail)
                        Spacer(minLength: 8)
                        if !models.isEmpty {
                            Menu {
                                ForEach(models) { option in
                                    Button(option.name) { model = option.id }
                                }
                            } label: {
                                SettingsMenuValue(value: "Choose")
                            }
                        }
                    }
                    TextField(provider.defaultModel, text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            Text("Privacy: while this is on, the text of every dictation leaves this iPhone and goes to \(provider.name) under your API key and their terms. Audio stays on the iPhone. When the provider can't be reached in 4 seconds, or the keyboard has no Full Access, the dictation goes in as heard.")
                .font(.footnote)
                .foregroundStyle(HexTheme.textMuted)
                .padding(.horizontal, 16)
            Text("Rewrite: slide right on the Typr key and pick Rewrite with AI to rewrite the selection, or the whole text, with this provider and model: repetition and filler go, sentences get smoother, facts, numbers, names and links stay. This works with an API key even while cloud cleanup is off, and sends that text each time you pick it. It waits up to 25 seconds; Cancel or a failure leaves the text as it was, and Undo rewrite puts it back. Password, number, e-mail and web address fields are never rewritten.")
                .font(.footnote)
                .foregroundStyle(HexTheme.textMuted)
                .padding(.horizontal, 16)
            TyprCloudCleanupLogSection(entries: entries) {
                log.clear()
                entries = []
            }
        }
        .onAppear {
            load()
            entries = log.entries()
        }
        // The keyboard's cleanups arrive while Typr is in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { entries = log.entries() }
        }
        .onChange(of: isEnabled) { _, on in settings.isEnabled = on }
        .onChange(of: provider) { _, provider in
            settings.provider = provider
            load()
        }
        .onChange(of: apiKey) { _, key in _ = TyprCloudKeychain.setKey(key, for: provider) }
        .onChange(of: model) { _, model in settings.setModel(model, for: provider) }
        .task(id: "\(provider.rawValue)|\(apiKey)") { await loadModels() }
    }

    private var modelDetail: String {
        if modelsFailed { return "Couldn't load the model list; type a model ID" }
        return "Empty uses \(provider.defaultModel)"
    }

    /// Reads the provider's key and model into the fields.
    private func load() {
        apiKey = TyprCloudKeychain.key(for: provider) ?? ""
        let stored = settings.model(for: provider)
        model = stored == provider.defaultModel ? "" : stored
        models = []
        modelsFailed = false
    }

    private func loadModels() async {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            models = []
            modelsFailed = false
            return
        }
        // Waits for the typing to stop before asking the provider.
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        do {
            let list = try await TyprCloudCleaner.live.models(provider: provider, apiKey: key)
            guard !Task.isCancelled else { return }
            models = list
            modelsFailed = list.isEmpty
        } catch {
            guard !Task.isCancelled else { return }
            models = []
            modelsFailed = true
        }
    }
}
