import Foundation

/// How likely each letter is to be typed next, indexed by `KeyAlphabet` code, and how likely the
/// word is to end here instead. Drives the dynamic hit-target resizing (next-letter prediction
/// changes the invisible touch areas, never the drawn keys): likely keys own a larger share of
/// their surroundings, and the space bar grows towards the bottom row once the word looks done.
public struct LetterPrior: Equatable, Sendable {
    /// Probabilities per letter code given that the word continues, smoothed so no letter is
    /// impossible; sums to 1.
    public let probabilities: [Float]
    /// Probability that the next tap ends the word (the space bar) rather than adding a letter.
    /// 0 when nothing is known (start of a word): the space bar then keeps its plain hit box, in
    /// both directions.
    public let endProbability: Float

    /// Fraction of the mass spread evenly over all letters, so a dead-centre tap on an
    /// "unexpected" key still wins and a single dominant letter cannot swallow its neighbours.
    public static let smoothing: Float = 0.01
    /// The end-of-word estimate never leaves this band once it is known: a prefix that is not a
    /// word may still be an abbreviation followed by a space, and a word may still go on.
    public static let endProbabilityRange: ClosedRange<Float> = 0.05...0.95

    /// nil when `weights` carry no mass (nothing in the dictionary continues the prefix).
    /// `endProbability` nil = unknown (no word typed yet); any estimate is held in the band.
    public init?(weights: [Float], endProbability: Float? = nil) {
        precondition(weights.count == KeyAlphabet.count)
        let clamped = weights.map { $0.isFinite ? max($0, 0) : 0 }
        let total = clamped.reduce(0, +)
        guard total > 0 else { return nil }
        let floor = total * Self.smoothing
        let norm = total * (1 + Self.smoothing * Float(KeyAlphabet.count))
        probabilities = clamped.map { ($0 + floor) / norm }
        let band = Self.endProbabilityRange
        self.endProbability = endProbability.map { min(max($0, band.lowerBound), band.upperBound) } ?? 0
    }

    /// Every letter equally likely, end of word unknown: the hit test then reduces to distance alone.
    public static let flat = LetterPrior(weights: [Float](repeating: 1, count: KeyAlphabet.count))!

    public func probability(of character: Character) -> Float {
        guard let code = KeyAlphabet.code(for: character) else { return 0 }
        return probabilities[Int(code)]
    }

    /// log P(next tap is this letter) = log P(word continues) + log P(letter | continues).
    public func logProbability(code: UInt8) -> Float {
        guard Int(code) < probabilities.count else { return log(Self.smoothing) }
        return log(1 - endProbability) + log(probabilities[Int(code)])
    }

    /// log P(next tap is the space bar); -inf while the end of the word is unknown.
    public var logEndProbability: Float { endProbability > 0 ? log(endProbability) : -.infinity }

    public var mostLikely: Character {
        let i = probabilities.indices.max { probabilities[$0] < probabilities[$1] } ?? 0
        return KeyAlphabet.character(for: UInt8(i))
    }
}
