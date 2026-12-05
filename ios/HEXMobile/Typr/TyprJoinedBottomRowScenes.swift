#if DEBUG
import UIKit

/// Typr: `--snap-state full-keyboard-joined-url|joined-email|joined-web|joined-text` draws the
/// full keyboard in that field with Settings › Typr › Joined space and Typr key on, for
/// screenshots of `TyprJoinedBottomRow`.
enum TyprJoinedBottomRowScenes {
    static let keyboardTypes: [String: UIKeyboardType] = [
        "joined-url": .URL, "joined-email": .emailAddress, "joined-web": .webSearch, "joined-text": .default,
    ]

    @MainActor static func prepare(_ state: String, target: FixtureTextTarget) {
        guard let type = keyboardTypes[state] else { return }
        TyprSettings.shared.joinedSpaceKey = true
        target.keyboardType = type
    }
}
#endif
