import Foundation
import Security

/// The keychain would not store or remove a key.
public struct AIKeyError: LocalizedError, Equatable {
    public let status: OSStatus
    public var errorDescription: String? { "Der Schlüsselbund hat den API-Schlüssel nicht angenommen (Fehler \(status)). Es wurde nichts geändert." }
}

/// The user's provider keys, in the keychain and shared with the keyboard extension through the
/// app group (an app group is a keychain access group on iOS). The extension reads keys only
/// with "Allow Full Access", the same permission it needs for the network anyway.
public final class AIKeyStore: @unchecked Sendable {

    public static let shared = AIKeyStore(service: "de.codext.umlaut.ai", accessGroup: KeyboardSettings.appGroup)

    private let service: String
    private let accessGroup: String?
    private let inMemory: Bool
    private let lock = NSLock()
    private var cache: [AIProvider: String?] = [:]
    /// The settings are a readable file and part of the backups: only a simulator, whose keychain may
    /// refuse the access group, keeps keys there. Earlier versions did so everywhere.
    private let settings: UserDefaults?
    private let mayUseSettings: Bool
    private let keychain: Keychain

    /// What is needed of the system's keychain; tests bring their own.
    struct Keychain: Sendable {
        var copy: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = { SecItemCopyMatching($0, $1) }
        var add: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = { SecItemAdd($0, $1) }
        var update: @Sendable (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) }
        var delete: @Sendable (CFDictionary) -> OSStatus = { SecItemDelete($0) }
    }

    public convenience init(service: String, accessGroup: String?) {
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        self.init(service: service, accessGroup: accessGroup, settings: accessGroup.flatMap { UserDefaults(suiteName: $0) },
                  mayUseSettings: isSimulator, keychain: Keychain())
    }

    init(service: String, accessGroup: String?, settings: UserDefaults?, mayUseSettings: Bool, keychain: Keychain) {
        self.service = service
        self.accessGroup = accessGroup
        self.settings = settings
        self.mayUseSettings = mayUseSettings
        self.keychain = keychain
        inMemory = false
    }

    /// Keys live only in this process – for tests and previews.
    public init(inMemory: Bool) {
        service = "memory"
        accessGroup = nil
        self.inMemory = inMemory
        settings = nil
        mayUseSettings = false
        keychain = Keychain()
    }

    public func key(for provider: AIProvider) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[provider] { return cached }
        let value = inMemory ? nil : read(provider)
        cache[provider] = .some(value)
        return value
    }

    public func hasKey(for provider: AIProvider) -> Bool {
        guard let k = key(for: provider) else { return false }
        return !k.isEmpty
    }

    /// Providers with a key, in picker order.
    public var configuredProviders: [AIProvider] { AIProvider.allCases.filter(hasKey) }

    /// Stores or, with nil / an empty string, removes the key. Throws an `AIKeyError` when the
    /// keychain refuses; the key from before stays then.
    public func setKey(_ key: String?, for provider: AIProvider) throws {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : trimmed
        lock.lock(); defer { lock.unlock() }
        if !inMemory { try write(value, for: provider) }
        cache[provider] = .some(value)
    }

    /// Forgets cached values so the next read sees what the other process stored.
    public func invalidateCache() {
        lock.lock(); defer { lock.unlock() }
        cache.removeAll()
    }

    // MARK: Keychain

    private func settingsName(_ provider: AIProvider) -> String { "ai.key." + provider.rawValue }

    private func query(_ provider: AIProvider) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ]
#if os(iOS)
        if let accessGroup { q[kSecAttrAccessGroup as String] = accessGroup }
#endif
        return q
    }

    private func read(_ provider: AIProvider) -> String? {
        var q = query(provider)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = keychain.copy(q as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let s = String(data: data, encoding: .utf8) { return s }
        guard let old = settings?.string(forKey: settingsName(provider)) else { return nil }
        if mayUseSettings { return old }
        guard status == errSecItemNotFound, (try? write(old, for: provider)) != nil else { return nil }
        return old
    }

    private func write(_ value: String?, for provider: AIProvider) throws {
        let query = query(provider) as CFDictionary
        var status: OSStatus
        if let value {
            let new: [String: Any] = [kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            status = keychain.update(query, new as CFDictionary)
            if status == errSecItemNotFound { status = keychain.add(self.query(provider).merging(new) { $1 } as CFDictionary, nil) }
        } else {
            status = keychain.delete(query)
            if status == errSecItemNotFound { status = errSecSuccess }
        }
        guard status == errSecSuccess || mayUseSettings else { throw AIKeyError(status: status) }
        settings?.set(status == errSecSuccess ? nil : value, forKey: settingsName(provider))
    }
}
