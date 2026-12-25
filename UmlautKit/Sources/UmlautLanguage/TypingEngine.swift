import CoreGraphics
import Foundation
import UmlautLayout

/// One tapped character of the word being typed.
public struct Tap: Equatable, Sendable {
    /// What the hit test typed.
    public var character: Character
    /// Where the finger landed, in `KeyMap` coordinates; nil when the character came from a hold
    /// bubble, a paste or text that was already there. Such a character is meant as it is.
    public var point: CGPoint?
    public init(_ character: Character, at point: CGPoint? = nil) { self.character = character; self.point = point }
}

/// A touch right before a letter that didn't type one itself, though it may have been meant to.
public struct Miss: Equatable, Sendable {
    public enum Key: Sendable {
        case shift
        /// Right after a space, which put a full stop.
        case space
    }
    public var key: Key
    public var point: CGPoint
    /// What precedes the word if the touch was a letter of it: there is no full stop then.
    public var context: TypingContext
    public init(_ key: Key, at point: CGPoint, after context: TypingContext) { self.key = key; self.point = point; self.context = context }
}

/// What precedes a word: up to two words, oldest first. A sentence end empties it, a comma is a
/// word of its own (","): the model knows what follows one.
public struct TypingContext: Hashable, Sendable {
    public var words: [String]
    public var isSentenceStart: Bool { words.isEmpty }
    /// Stands for something that is neither a word nor a sentence start (an emoji, a bracket).
    public static let other = "\u{FFFC}"
    public init(_ words: [String] = []) { self.words = Array(words.suffix(2)) }
}

public struct Candidate: Equatable, Sendable {
    public enum Kind: Sendable {
        case word, learned
        /// Goes on beyond what was typed.
        case completion
        /// A German compound put together from parts the dictionary knows.
        case compound
        /// Two words, the space between them was missed: `text` contains it.
        case split
        /// One word with the one before it: the space between them was meant for the letter above
        /// the bar ("blu iger" → "blumiger"). Takes the place of both words and the space; only
        /// ever offered as a correction.
        case joined
        /// The word began with the touch that put the full stop before it (". Iemand" → " niemand").
        /// Takes the place of both.
        case continued
    }
    /// Cased for its place: nouns keep their capital, a typed capital stays, sentences start with one.
    public var text: String
    public var kind: Kind
    /// Share of the probability among everything considered, the literal included.
    public var confidence: Float
    public init(_ text: String, kind: Kind = .word, confidence: Float = 0) { self.text = text; self.kind = kind; self.confidence = confidence }
}

/// What the engine makes of the word being typed.
public struct WordReading: Equatable, Sendable {
    public var literal: String
    /// Best first, never the literal itself.
    public var candidates: [Candidate]
    /// Replaces the literal at the next separator; nil leaves it alone.
    public var correction: Candidate?
    /// The dictionary or the user knows the literal.
    public var isKnown: Bool
    /// With a full stop after it the literal is an abbreviation ("usw"): that leaves nothing to correct.
    public var isAbbreviation: Bool
    public init(literal: String = "", candidates: [Candidate] = [], correction: Candidate? = nil, isKnown: Bool = false, isAbbreviation: Bool = false) {
        self.literal = literal; self.candidates = candidates; self.correction = correction; self.isKnown = isKnown; self.isAbbreviation = isAbbreviation
    }
}

/// The language side of the keyboard as the text session sees it. All calls are synchronous and
/// come from one thread; each has to fit into a key press.
public protocol TypingEngine: AnyObject {
    /// The keys on screen; nil on layers without letters.
    var keyMap: KeyMap? { get set }
    /// Where this user's fingers land relative to the key centres.
    var tapOffsets: TapMap.Offsets? { get set }
    /// Whether committed words go into the personal dictionary (the language weights always follow).
    var learnsWords: Bool { get set }

    /// Starts an empty word.
    func beginWord(_ context: TypingContext)
    /// Goes on with a word that is already in the text (the cursor was placed after it).
    func resumeWord(_ word: String, _ context: TypingContext)
    func append(_ tap: Tap)
    func removeLast()

    /// The space bar is about to end the word, and this is where it was hit. A touch at its upper
    /// edge may have been meant for a letter: the next word is then read together with this one too.
    func endWord(withSpaceAt point: CGPoint)

    /// The next letter follows `miss`: the word is then also read with a letter for that touch.
    func mayHaveMissed(_ miss: Miss)

    /// Computed on demand and kept until the word changes.
    var reading: WordReading { get }
    /// What the next key is likely to be, for the hit test; nil when nothing is known.
    var letterPrior: LetterPrior? { get }

    /// Likely next words when nothing is typed yet.
    func predictions(after context: TypingContext, limit: Int) -> [Candidate]
    /// Words for a glide, best first; empty when the path spells nothing. A path that dips into the
    /// space bar gives several words in one candidate, separated by spaces.
    func glide(_ path: [CGPoint], times: [TimeInterval]?, context: TypingContext, limit: Int) -> [Candidate]
    /// The same where the word before may still turn out to be another one: a context for each of its
    /// readings, best first, with their log-probabilities. `index` is the one that fits.
    func glide(_ path: [CGPoint], times: [TimeInterval]?, after contexts: [(context: TypingContext, logProb: Float)], limit: Int) -> (index: Int, candidates: [Candidate])

    /// The user left `word` in the text (typed, corrected, picked or glided).
    func commit(_ word: String, after context: TypingContext)
    /// The user took back a correction: `typed` is right and stays so.
    func rejectCorrection(of typed: String)
}

extension TypingEngine {
    public func endWord(withSpaceAt point: CGPoint) {}
    public func mayHaveMissed(_ miss: Miss) {}
    public func glide(_ path: [CGPoint], times: [TimeInterval]?, after contexts: [(context: TypingContext, logProb: Float)], limit: Int) -> (index: Int, candidates: [Candidate]) {
        (0, contexts.first.map { glide(path, times: times, context: $0.context, limit: limit) } ?? [])
    }
}
