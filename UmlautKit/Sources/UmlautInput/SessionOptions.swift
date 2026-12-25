import UmlautLayout
import UmlautServices

/// The settings typing depends on, read once per keyboard appearance instead of on every key.
public struct SessionOptions: Equatable, Sendable {
    /// Decides quotation marks and sentence rules; the words of every enabled language count.
    public var language: KeyboardLanguage = .german
    public var correctsWords = true
    public var capitalizesSentences = true
    public var suggestsWords = true
    public var glides = true
    public var doubleSpacePeriod = true
    public var learnsWords = true
    public var suggestsEmoji = true
    public var justinMode = false
    public var usesTapMap = true
    /// Off, nothing typed is remembered: no words, no taps, no corrections taken back.
    public var learns = true

    public init() {}

    public init(_ settings: KeyboardSettings) {
        language = settings.currentLanguage
        correctsWords = settings.autocorrect
        capitalizesSentences = settings.autoCapitalize
        suggestsWords = settings.predictions
        glides = settings.swipeTyping
        doubleSpacePeriod = settings.doubleSpacePeriod
        learnsWords = settings.learnWords
        justinMode = settings.justinMode
        usesTapMap = settings.adaptiveTapMap
    }
}
