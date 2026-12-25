import UmlautLayout

/// The properties of a text field that change how the keyboard behaves.
public struct FieldTraits: Equatable, Sendable {
    public enum Content: Sendable {
        case text, asciiOnly, email, url, webSearch, number, decimal, phone, numbersAndPunctuation
    }
    public enum Capitalization: Sendable { case none, words, sentences, all }

    public var content: Content = .text
    public var capitalization: Capitalization = .sentences
    public var wantsNoCorrection = false
    public var isSecure = false

    public init(content: Content = .text, capitalization: Capitalization = .sentences, wantsNoCorrection: Bool = false, isSecure: Bool = false) {
        self.content = content; self.capitalization = capitalization
        self.wantsNoCorrection = wantsNoCorrection; self.isSecure = isSecure
    }

    public var isAddress: Bool { content == .email || content == .url }

    /// Passwords, addresses and numbers: no learning, no guessing.
    private var isSensitive: Bool {
        switch content {
        case .email, .url, .number, .decimal, .phone: return true
        case .text, .asciiOnly, .webSearch, .numbersAndPunctuation: return isSecure
        }
    }
    public var allowsGlide: Bool { !isSensitive }
    /// Suggestions in the strip.
    public var allowsSuggestions: Bool { !isSensitive && content != .asciiOnly }
    /// Everything that happens without being asked for: replacing what was typed, learning from
    /// it, sending it to the assistant.
    public var allowsCorrection: Bool { allowsSuggestions && !wantsNoCorrection }

    public var initialLayer: KeyboardLayer {
        switch content {
        case .number: return .numberPad
        case .decimal: return .decimalPad
        case .phone: return .phonePad
        case .numbersAndPunctuation: return .symbols
        default: return .letters
        }
    }
}
