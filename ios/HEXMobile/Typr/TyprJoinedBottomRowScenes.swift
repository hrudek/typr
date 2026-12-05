#if DEBUG
import UIKit

/// Typr: `--snap-state full-keyboard-joined-url|joined-email|joined-web|joined-text` draws the
/// full keyboard in that field with Settings › Typr › Joined space and Typr key on, for
/// screenshots of `TyprJoinedBottomRow` and `TyprSpaceLanguageCode`. `joined-url-se` is the URL
/// field 375 pt wide (an SE's width) with the globe key; no URL field shows the emoji key.
enum TyprJoinedBottomRowScenes {
    static let keyboardTypes: [String: UIKeyboardType] = [
        "joined-url": .URL, "joined-url-se": .URL, "joined-email": .emailAddress,
        "joined-web": .webSearch, "joined-text": .default,
    ]

    /// The keyboard's width in the scene; nil: the screen's.
    static func width(_ state: String) -> CGFloat? {
        state == "joined-url-se" ? 375 : nil
    }

    @MainActor static func prepare(_ state: String, target: FixtureTextTarget, model: KeyboardViewModel) {
        guard let type = keyboardTypes[state] else { return }
        TyprSettings.shared.joinedSpaceKey = true
        target.keyboardType = type
        if width(state) != nil { model.needsGlobeKey = true }
    }
}
#endif
