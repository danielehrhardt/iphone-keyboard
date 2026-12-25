import SwiftUI
import UmlautServices

/// Whether the keyboard is switched on in the iOS settings.
@MainActor
@Observable
final class KeyboardSetup {

    private static let extensionBundleID = "de.codext.umlaut.keyboard"
    private static let installedKeyboardsKey = "AppleKeyboards"
    private static let dismissedHintKey = "fullAccessHintDismissed"

    private(set) var isEnabled = false
    /// Nobody can tell the app whether "Full Access" is granted; the keyboard leaves a trace that
    /// it can only leave with it.
    private(set) var fullAccess = KeyboardSettings.FullAccess.unknown
    private(set) var isFullAccessHintDismissed = false

    @ObservationIgnored private let settings: KeyboardSettings

    init(settings: KeyboardSettings = .shared) {
        self.settings = settings
        refresh()
    }

    func refresh() {
        let installed = UserDefaults.standard.stringArray(forKey: Self.installedKeyboardsKey) ?? []
        let enabled = LaunchOptions.keyboardEnabled ?? installed.contains { $0.contains(Self.extensionBundleID) }
        let access = LaunchOptions.hasFullAccess.map { $0 ? .granted : .missing } ?? settings.fullAccess()
        let dismissed = UserDefaults.standard.bool(forKey: Self.dismissedHintKey)
        if enabled != isEnabled { isEnabled = enabled }
        if access != fullAccess { fullAccess = access }
        if dismissed != isFullAccessHintDismissed { isFullAccessHintDismissed = dismissed }
    }

    func dismissFullAccessHint() {
        UserDefaults.standard.set(true, forKey: Self.dismissedHintKey)
        refresh()
    }

    /// Keeps looking while a view waits for the keyboard: on an iPad the settings can be open next
    /// to the app, which then never becomes active again.
    func watch() async {
        while !Task.isCancelled {
            refresh()
            try? await Task.sleep(for: .milliseconds(700))
        }
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
