import Foundation
import UmlautLayout

/// User preferences shared between the host app and the keyboard extension via the app group.
public final class KeyboardSettings: @unchecked Sendable {

    public static let appGroup = AppGroup.identifier
    public static let shared = KeyboardSettings(defaults: UserDefaults(suiteName: appGroup) ?? .standard)

    public enum Theme: String, CaseIterable, Sendable, Identifiable {
        case system, light, dark
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .system: return "System"
            case .light: return "Hell"
            case .dark: return "Dunkel"
            }
        }
    }

    public enum Accent: String, CaseIterable, Sendable, Identifiable {
        case blue, indigo, teal, green, orange, pink, graphite
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .blue: return "Blau"
            case .indigo: return "Indigo"
            case .teal: return "Türkis"
            case .green: return "Grün"
            case .orange: return "Orange"
            case .pink: return "Pink"
            case .graphite: return "Graphit"
            }
        }
        /// sRGB components 0…1.
        public var rgb: (r: Double, g: Double, b: Double) {
            switch self {
            case .blue: return (0.0, 0.478, 1.0)
            case .indigo: return (0.345, 0.337, 0.839)
            case .teal: return (0.188, 0.690, 0.780)
            case .green: return (0.204, 0.780, 0.349)
            case .orange: return (1.0, 0.584, 0.0)
            case .pink: return (1.0, 0.176, 0.333)
            case .graphite: return (0.44, 0.46, 0.50)
            }
        }
    }

    public enum KeySize: String, CaseIterable, Sendable, Identifiable {
        case compact, regular, tall
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .compact: return "Kompakt"
            case .regular: return "Normal"
            case .tall: return "Groß"
            }
        }
        public var heightMultiplier: Double {
            switch self {
            case .compact: return 0.92
            case .regular: return 1.0
            case .tall: return 1.1
            }
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.swipeTyping: true, Keys.autocorrect: true, Keys.autoCapitalize: true,
            Keys.predictions: true, Keys.doubleSpacePeriod: true, Keys.keyPreview: true,
            Keys.haptics: true, Keys.sound: true, Keys.swipeTrail: true, Keys.learnWords: true,
            Keys.theme: Theme.system.rawValue, Keys.accent: Accent.blue.rawValue, Keys.keySize: KeySize.regular.rawValue,
            Keys.longPressNumbers: true, Keys.commaKey: true, Keys.emojiOnCommaKey: true, Keys.justinMode: false, Keys.onboardingDone: false,
            Keys.germanUmlautKeys: true, Keys.splitKeyboard: true, Keys.adaptiveTapMap: true,
            Keys.clipboardHistory: true, Keys.clipboardRetention: ClipboardRetention.day.rawValue,
        ])
    }

    enum Keys {
        static let enabledLanguages = "enabledLanguages"
        /// Read only: version 1 kept the language it was typing in.
        static let currentLanguage = "currentLanguage"
        static let swipeTyping = "swipeTyping"
        static let autocorrect = "autocorrect"
        static let autoCapitalize = "autoCapitalize"
        static let predictions = "predictions"
        static let doubleSpacePeriod = "doubleSpacePeriod"
        static let keyPreview = "keyPreview"
        static let haptics = "haptics"
        static let sound = "sound"
        static let swipeTrail = "swipeTrail"
        static let learnWords = "learnWords"
        static let theme = "theme"
        static let accent = "accent"
        static let keySize = "keySize"
        static let longPressNumbers = "longPressNumbers"
        static let commaKey = "commaKey"
        static let emojiOnCommaKey = "emojiOnCommaKey"
        static let justinMode = "justinMode"
        static let onboardingDone = "onboardingDone"
        static let germanUmlautKeys = "germanUmlautKeys"
        static let splitKeyboard = "splitKeyboard"
        static let adaptiveTapMap = "adaptiveTapMap"
        static let aiEnabled = "aiEnabled"
        static let aiDefaultModel = "aiDefaultModel"
        static let aiFeatureModelPrefix = "aiModel."
        static let aiAutocorrect = "aiAutocorrect"
        static let aiSuggestions = "aiSuggestions"
        static let aiRewriteTone = "aiRewriteTone"
        static let aiTranslationTarget = "aiTranslationTarget"
        static let clipboardHistory = "clipboardHistory"
        static let clipboardRetention = "clipboardRetention"
        static let clipboardChangeCount = "clipboardChangeCount"
        // Since version 2
        static let layoutLanguage = "layoutLanguage"
        static let settingsVersion = "settingsVersion"
        static let whatsNewPending = "whatsNewPending"
        static let updatedAt = "updatedAt"
        static let keyboardSeenAt = "keyboardSeenAt"

        /// Not registered with a default, so finding one means version 1 wrote it.
        static let writtenByVersion1 = [enabledLanguages, currentLanguage, clipboardChangeCount, aiEnabled, "fullAccessConfirmed"]
    }

    public var swipeTyping: Bool { get { defaults.bool(forKey: Keys.swipeTyping) } set { defaults.set(newValue, forKey: Keys.swipeTyping) } }
    public var autocorrect: Bool { get { defaults.bool(forKey: Keys.autocorrect) } set { defaults.set(newValue, forKey: Keys.autocorrect) } }
    public var autoCapitalize: Bool { get { defaults.bool(forKey: Keys.autoCapitalize) } set { defaults.set(newValue, forKey: Keys.autoCapitalize) } }
    public var predictions: Bool { get { defaults.bool(forKey: Keys.predictions) } set { defaults.set(newValue, forKey: Keys.predictions) } }
    public var doubleSpacePeriod: Bool { get { defaults.bool(forKey: Keys.doubleSpacePeriod) } set { defaults.set(newValue, forKey: Keys.doubleSpacePeriod) } }
    public var keyPreview: Bool { get { defaults.bool(forKey: Keys.keyPreview) } set { defaults.set(newValue, forKey: Keys.keyPreview) } }
    public var haptics: Bool { get { defaults.bool(forKey: Keys.haptics) } set { defaults.set(newValue, forKey: Keys.haptics) } }
    public var sound: Bool { get { defaults.bool(forKey: Keys.sound) } set { defaults.set(newValue, forKey: Keys.sound) } }
    public var swipeTrail: Bool { get { defaults.bool(forKey: Keys.swipeTrail) } set { defaults.set(newValue, forKey: Keys.swipeTrail) } }
    public var learnWords: Bool { get { defaults.bool(forKey: Keys.learnWords) } set { defaults.set(newValue, forKey: Keys.learnWords) } }
    public var longPressNumbers: Bool { get { defaults.bool(forKey: Keys.longPressNumbers) } set { defaults.set(newValue, forKey: Keys.longPressNumbers) } }
    /// Shows a comma key left of the space bar.
    public var commaKey: Bool { get { defaults.bool(forKey: Keys.commaKey) } set { defaults.set(newValue, forKey: Keys.commaKey) } }
    /// One key for both: tapping the comma key types ",", holding it opens the emoji picker.
    /// Off shows a separate emoji key instead (where the bottom row has room for one).
    public var emojiOnCommaKey: Bool { get { defaults.bool(forKey: Keys.emojiOnCommaKey) } set { defaults.set(newValue, forKey: Keys.emojiOnCommaKey) } }
    /// Every typed or swiped word is replaced by „Justin“.
    public var justinMode: Bool { get { defaults.bool(forKey: Keys.justinMode) } set { defaults.set(newValue, forKey: Keys.justinMode) } }
    public var onboardingDone: Bool { get { defaults.bool(forKey: Keys.onboardingDone) } set { defaults.set(newValue, forKey: Keys.onboardingDone) } }
    /// The German layout shows ü/ö/ä as keys of their own. Off, it has ten keys per row like the
    /// English one and the umlauts are reached by holding u/o/a (ß stays on s).
    public var germanUmlautKeys: Bool { get { defaults.bool(forKey: Keys.germanUmlautKeys) } set { defaults.set(newValue, forKey: Keys.germanUmlautKeys) } }
    /// Splits the keys into two halves on a wide foldable display (iPhone Duo held sideways),
    /// one under each thumb and none on the fold.
    public var splitKeyboard: Bool { get { defaults.bool(forKey: Keys.splitKeyboard) } set { defaults.set(newValue, forKey: Keys.splitKeyboard) } }

    /// Every key moves to where this person really hits it.
    public var adaptiveTapMap: Bool { get { defaults.bool(forKey: Keys.adaptiveTapMap) } set { defaults.set(newValue, forKey: Keys.adaptiveTapMap) } }

    // MARK: Clipboard

    /// The keyboard remembers what was copied (text and images) and offers it again from its
    /// action menu. Needs "Full Access", like everything else the extension shares with the app.
    public var clipboardHistory: Bool { get { defaults.bool(forKey: Keys.clipboardHistory) } set { defaults.set(newValue, forKey: Keys.clipboardHistory) } }
    /// How long copied items are kept.
    public var clipboardRetention: ClipboardRetention {
        get { ClipboardRetention(rawValue: defaults.string(forKey: Keys.clipboardRetention) ?? "") ?? .day }
        set { defaults.set(newValue.rawValue, forKey: Keys.clipboardRetention) }
    }
    /// `UIPasteboard.changeCount` of the last clip either process captured, so the app and the
    /// keyboard never read the same clip twice (reading shows the system's paste banner).
    public var clipboardChangeCount: Int { get { defaults.integer(forKey: Keys.clipboardChangeCount) } set { defaults.set(newValue, forKey: Keys.clipboardChangeCount) } }

    public var theme: Theme {
        get { Theme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: Keys.theme) }
    }
    public var accent: Accent {
        get { Accent(rawValue: defaults.string(forKey: Keys.accent) ?? "") ?? .blue }
        set { defaults.set(newValue.rawValue, forKey: Keys.accent) }
    }
    public var keySize: KeySize {
        get { KeySize(rawValue: defaults.string(forKey: Keys.keySize) ?? "") ?? .regular }
        set { defaults.set(newValue.rawValue, forKey: Keys.keySize) }
    }

    // MARK: AI

    /// Master switch for the assistant: the AI button in the strip and the passive features.
    public var aiEnabled: Bool { get { defaults.bool(forKey: Keys.aiEnabled) } set { defaults.set(newValue, forKey: Keys.aiEnabled) } }
    /// Every finished sentence is checked in the background; a correction appears in the strip.
    public var aiAutocorrect: Bool { get { defaults.bool(forKey: Keys.aiAutocorrect) } set { defaults.set(newValue, forKey: Keys.aiAutocorrect) } }
    /// After a pause at a word boundary the strip offers AI continuations.
    public var aiSuggestions: Bool { get { defaults.bool(forKey: Keys.aiSuggestions) } set { defaults.set(newValue, forKey: Keys.aiSuggestions) } }

    /// The model used by every feature without an override of its own.
    public var aiDefaultModel: AIModel? {
        get { defaults.string(forKey: Keys.aiDefaultModel).flatMap(AIModel.init(id:)) }
        set { defaults.set(newValue?.id, forKey: Keys.aiDefaultModel) }
    }

    /// A feature's own model, or nil while it follows the default.
    public func aiModelOverride(for feature: AIFeature) -> AIModel? {
        defaults.string(forKey: Keys.aiFeatureModelPrefix + feature.rawValue).flatMap(AIModel.init(id:))
    }

    public func setAIModelOverride(_ model: AIModel?, for feature: AIFeature) {
        defaults.set(model?.id, forKey: Keys.aiFeatureModelPrefix + feature.rawValue)
    }

    /// The model a feature runs on: its override, else the default.
    public func aiModel(for feature: AIFeature) -> AIModel? {
        aiModelOverride(for: feature) ?? aiDefaultModel
    }

    /// Last tone picked in the panel, so the next rewrite starts from it.
    public var aiRewriteTone: AIRewriteTone {
        get { AIRewriteTone(rawValue: defaults.string(forKey: Keys.aiRewriteTone) ?? "") ?? .neutral }
        set { defaults.set(newValue.rawValue, forKey: Keys.aiRewriteTone) }
    }

    /// Last translation target, or the natural one for the typing language.
    public var aiTranslationTarget: AITranslationTarget {
        get { AITranslationTarget(rawValue: defaults.string(forKey: Keys.aiTranslationTarget) ?? "") ?? .suggested(for: currentLanguage) }
        set { defaults.set(newValue.rawValue, forKey: Keys.aiTranslationTarget) }
    }

    // MARK: Languages

    /// The languages the keyboard understands, all at the same time. Never empty: an empty or
    /// unknown list falls back to the default language. Untouched, a new install understands
    /// German and English, one that comes from version 1 keeps typing German only.
    public var enabledLanguages: [KeyboardLanguage] {
        get {
            guard let stored = defaults.stringArray(forKey: Keys.enabledLanguages) else {
                return wasUsedBeforeVersion2 ? [.default] : Self.newInstallLanguages
            }
            var seen = Set<KeyboardLanguage>()
            let languages = stored.compactMap(KeyboardLanguage.init(rawValue:)).filter { seen.insert($0).inserted }
            return languages.isEmpty ? [.default] : languages
        }
        set {
            var seen = Set<KeyboardLanguage>()
            let languages = newValue.filter { seen.insert($0).inserted }
            defaults.set((languages.isEmpty ? [.default] : languages).map(\.rawValue), forKey: Keys.enabledLanguages)
        }
    }

    public static let newInstallLanguages: [KeyboardLanguage] = [.german, .english]

    /// The letters on the keys: QWERTZ or QWERTY. Independent of the languages being understood;
    /// until it is chosen, the layout version 1 was showing.
    public var layoutLanguage: KeyboardLanguage {
        get { language(forKey: Keys.layoutLanguage) ?? languageOfVersion1 }
        set { defaults.set(newValue.rawValue, forKey: Keys.layoutLanguage) }
    }

    /// The tie-breaker where one language is needed (sentence rules, quotes, AI prompts): the one
    /// on the keys if it is switched on, else the first that is.
    public var currentLanguage: KeyboardLanguage { enabled(layoutLanguage) }

    private var languageOfVersion1: KeyboardLanguage { enabled(language(forKey: Keys.currentLanguage)) }

    private func enabled(_ language: KeyboardLanguage?) -> KeyboardLanguage {
        let enabled = enabledLanguages
        return language.flatMap { enabled.contains($0) ? $0 : nil } ?? enabled[0]
    }

    private func language(forKey key: String) -> KeyboardLanguage? { defaults.string(forKey: key).flatMap(KeyboardLanguage.init(rawValue:)) }

    /// Switches a language on or off, keeping at least one enabled.
    public func setLanguage(_ language: KeyboardLanguage, enabled: Bool) {
        var languages = enabledLanguages
        if enabled {
            if !languages.contains(language) { languages.append(language) }
        } else {
            guard languages.count > 1 else { return }
            languages.removeAll { $0 == language }
        }
        enabledLanguages = languages
    }

    // MARK: Version 2

    /// Whether version 1 left preferences here and version 2 has not taken them over yet.
    public var wasUsedBeforeVersion2: Bool {
        guard defaults.integer(forKey: Keys.settingsVersion) < 2 else { return false }
        return onboardingDone || Keys.writtenByVersion1.contains { defaults.object(forKey: $0) != nil }
    }

    /// Takes over version 1's preferences once; the app calls it on every launch. What used to be
    /// an implicit default is written down, so later changes of one setting do not move another.
    public func adoptVersion2() {
        guard defaults.integer(forKey: Keys.settingsVersion) < 2 else { return }
        let languages = enabledLanguages, layout = layoutLanguage, usedBefore = wasUsedBeforeVersion2
        enabledLanguages = languages
        layoutLanguage = layout
        whatsNewPending = usedBefore
        if usedBefore { defaults.set(Date(), forKey: Keys.updatedAt) }
        defaults.set(2, forKey: Keys.settingsVersion)
    }

    /// Someone updated from version 1 and has not seen what changed.
    public var whatsNewPending: Bool { get { defaults.bool(forKey: Keys.whatsNewPending) } set { defaults.set(newValue, forKey: Keys.whatsNewPending) } }

    /// When the keyboard extension last came up. It can only write here with "Full Access", so a
    /// date proves that the access is granted, which the app cannot ask iOS about.
    public var keyboardSeenAt: Date? {
        get { defaults.object(forKey: Keys.keyboardSeenAt) as? Date }
        set { defaults.set(newValue, forKey: Keys.keyboardSeenAt) }
    }

    public enum FullAccess: Sendable { case granted, missing, unknown }

    private static let day: TimeInterval = 86_400

    /// A trace of the keyboard loses its word after a month, for the access may have been taken
    /// away. Version 1 left none: after the update the keyboard has a week to come up.
    public func fullAccess(at now: Date = Date()) -> FullAccess {
        if let seen = keyboardSeenAt, now.timeIntervalSince(seen) < 30 * Self.day { return .granted }
        if let updated = defaults.object(forKey: Keys.updatedAt) as? Date, now.timeIntervalSince(updated) < 7 * Self.day { return .unknown }
        return .missing
    }
}
