import Testing
import UIKit
@testable import Umlaut
import UmlautServices

@MainActor
struct KeyboardThemeTests {
    /// The system's material is dark on a dark phone and for a field that asks for it, whatever we choose.
    @Test(arguments: [KeyboardSettings.Theme.system, .light, .dark], [UIUserInterfaceStyle.light, .dark])
    func paintsABackgroundOnlyWhereTheMaterialDoesNotFit(theme: KeyboardSettings.Theme, phone: UIUserInterfaceStyle) {
        let settings = KeyboardSettings(defaults: UserDefaults(suiteName: "theme-tests-\(UUID())")!)
        settings.theme = theme
        for appearance in [UIKeyboardAppearance.default, .dark] {
            let materialIsDark = phone == .dark || appearance == .dark
            let isDark = theme == .system ? materialIsDark : theme == .dark
            let result = KeyboardTheme.current(traits: UITraitCollection(userInterfaceStyle: phone), settings: settings, appearance: appearance)
            #expect(result.isDark == isDark)
            #expect(result.coversBackdrop == (isDark != materialIsDark))
        }
    }
}
