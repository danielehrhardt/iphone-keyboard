/// One entry of the suggestion strip.
public struct StripItem: Equatable, Sendable {
    public enum Kind: Sendable {
        /// What was typed, offered in quotes while a correction is about to replace it (or just has).
        case literal
        /// What a space will put into the text.
        case primary
        case alternate
        case prediction
        case emoji
        case assistant
    }
    public var text: String
    public var kind: Kind
    public init(_ text: String, _ kind: Kind) { self.text = text; self.kind = kind }
}
