import UmlautLayout

extension KeyboardLanguage {
    /// Sentence boundaries, digraph spellings and cold-start suggestions.
    public var rules: LanguageRules {
        switch self {
        case .german: return .german
        case .english: return .english
        }
    }
}
