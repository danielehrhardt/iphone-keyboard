import SwiftUI
import UmlautLayout
import UmlautServices

/// `KeyboardSettings` for SwiftUI. Values are read from and written to the shared defaults
/// directly, so there is no copy that could disagree with what the keyboard sees.
@MainActor
@Observable
@dynamicMemberLookup
final class SettingsStore {

    @ObservationIgnored let shared: KeyboardSettings
    /// Goes up with every change, which is what the views observe.
    private(set) var revision = 0

    init(_ shared: KeyboardSettings = .shared) {
        self.shared = shared
    }

    subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<KeyboardSettings, Value>) -> Value {
        get {
            _ = revision
            return shared[keyPath: keyPath]
        }
        set {
            shared[keyPath: keyPath] = newValue
            revision += 1
        }
    }

    /// The keyboard may have changed something while the app was away.
    func reload() { revision += 1 }

    var languages: [KeyboardLanguage] { self.enabledLanguages }

    /// The last language stays on: the keyboard always needs one.
    func setLanguage(_ language: KeyboardLanguage, enabled: Bool) {
        shared.setLanguage(language, enabled: enabled)
        revision += 1
    }
}
