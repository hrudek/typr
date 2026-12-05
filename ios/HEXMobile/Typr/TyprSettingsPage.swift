import SwiftUI

struct TyprSettingsLink: View {
    var body: some View {
        SettingsDivider(leading: 50)
        NavigationLink {
            TyprSettingsPage()
        } label: {
            SettingsLinkLabel(title: "Typr", icon: "paintbrush")
        }
        .buttonStyle(.plain)
    }
}

struct TyprSettingsPage: View {
    private let settings = TyprSettings()
    @State private var mechanicalKeyboard = TyprSettings().mechanicalKeyboard
    @State private var wideSplitSuggestions = TyprSettings().wideSplitSuggestions
    @State private var joinedSpaceKey = TyprSettings().joinedSpaceKey

    var body: some View {
        SettingsPageScaffold(title: "Typr") {
            SettingsCard {
                SettingsToggleRow(
                    title: "Mechanical keyboard design",
                    detail: "Raised keycaps on every keyboard",
                    isOn: $mechanicalKeyboard
                )
                SettingsDivider()
                SettingsToggleRow(
                    title: "Wide split suggestions",
                    detail: "On the split keyboard, suggestions reach into the middle",
                    isOn: $wideSplitSuggestions
                )
                SettingsDivider()
                SettingsToggleRow(
                    title: "Joined space and Typr key",
                    detail: "The Typr key shares the space bar's keycap: tap for a space, hold to talk, swipe up to dictate hands free, swipe left to rewrite the text with your cloud model, swipe right for styles",
                    isOn: $joinedSpaceKey
                )
            }
            SettingsCard {
                TyprCloudCleanupLink()
            }
        }
        .onChange(of: mechanicalKeyboard) { _, on in settings.mechanicalKeyboard = on }
        .onChange(of: wideSplitSuggestions) { _, on in settings.wideSplitSuggestions = on }
        .onChange(of: joinedSpaceKey) { _, on in settings.joinedSpaceKey = on }
    }
}
