import Foundation

/// A typing language the keyboard supports. Everything language-specific hangs off this value:
/// the letter layout, the language pack, the orthography rules, the personal dictionary file and
/// the labels the keys show. Adding a language means a case here, a layout, a `LanguageRules`
/// value and a pack (see `Tools/langpack`).
public enum KeyboardLanguage: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case german = "de"
    case english = "en"

    public var id: String { rawValue }

    /// What a fresh install types in.
    public static let `default`: KeyboardLanguage = .german

    /// The language's own name, for the settings.
    public var title: String {
        switch self {
        case .german: return "Deutsch"
        case .english: return "English"
        }
    }

    /// Label of the space bar.
    public var spaceLabel: String {
        switch self {
        case .german: return "Leerzeichen"
        case .english: return "space"
        }
    }

    public var localeIdentifier: String {
        switch self {
        case .german: return "de_DE"
        case .english: return "en_US"
        }
    }

    /// File name of the personal dictionary in the app group. German keeps the original name so
    /// words learned before there were several languages stay where they are.
    public var userLexiconFileName: String {
        self == .german ? "user-lexicon.json" : "user-lexicon-\(rawValue).json"
    }

    /// The letter layout family for this language (QWERTZ with umlaut keys, QWERTY, …).
    public func layout(for layer: KeyboardLayer, options: LayoutOptions = LayoutOptions()) -> KeyboardLayout {
        var o = options
        o.language = self
        return KeyboardLayouts.layout(for: layer, options: o)
    }
}
