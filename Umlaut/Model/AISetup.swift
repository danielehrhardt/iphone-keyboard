import SwiftUI
import UmlautServices

/// Keys and models for the AI features. Models live in the shared settings, keys in the keychain.
@MainActor
@Observable
final class AISetup {

    /// Providers with a key in the keychain.
    private(set) var configuredProviders: Set<AIProvider> = []
    /// Why the last key could not be stored or removed.
    private(set) var keyError: String?

    @ObservationIgnored private let keys: AIKeyStore
    @ObservationIgnored private let settings: SettingsStore

    init(settings: SettingsStore, keys: AIKeyStore = .shared) {
        self.settings = settings
        self.keys = keys
        refresh()
    }

    func refresh() {
        keys.invalidateCache()
        configuredProviders = Set(keys.configuredProviders)
    }

    func key(for provider: AIProvider) -> String? { keys.key(for: provider) }

    /// Stores (or with nil removes) a key. The first key also picks that provider's default model;
    /// removing the key behind the default model moves it to another configured provider. False when
    /// the keychain refuses, see `keyError`; everything is as before then.
    @discardableResult
    func setKey(_ key: String?, for provider: AIProvider) -> Bool {
        do {
            try keys.setKey(key, for: provider)
            keyError = nil
        } catch {
            keyError = error.localizedDescription
            return false
        }
        refresh()
        if configuredProviders.contains(provider) {
            if settings.aiDefaultModel == nil { settings.aiDefaultModel = provider.defaultModel }
        } else {
            if settings.aiDefaultModel?.provider == provider {
                settings.aiDefaultModel = AIProvider.allCases.first(where: configuredProviders.contains)?.defaultModel
            }
            for feature in AIFeature.allCases where model(for: feature)?.provider == provider { setModel(nil, for: feature) }
        }
        return true
    }

    /// The feature's own model, nil while it follows the default.
    func model(for feature: AIFeature) -> AIModel? {
        _ = settings.revision
        return settings.shared.aiModelOverride(for: feature)
    }

    func setModel(_ model: AIModel?, for feature: AIFeature) {
        settings.shared.setAIModelOverride(model, for: feature)
        settings.reload()
    }

    /// One line for the settings list.
    var status: String {
        guard settings.aiEnabled else { return "Aus" }
        guard let model = settings.aiDefaultModel, configuredProviders.contains(model.provider) else { return "Nicht eingerichtet" }
        return model.title
    }
}
