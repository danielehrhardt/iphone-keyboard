import Foundation

/// What precedes the word being scored, resolved once per word so that scoring a candidate is
/// two binary searches at most.
struct ModelContext {
    /// The last word and the one before it; `ReservedWord.sentenceStart` at the start.
    let previous: Int32
    let beforePrevious: Int32
    fileprivate let bigrams: Range<Int>
    fileprivate let trigrams: Range<Int>
    fileprivate let trigramBackoff: Float
    fileprivate let bigramBackoff: Float
    /// What a word never seen in this context loses against its own frequency.
    var backoff: Float { trigramBackoff + bigramBackoff }
}

extension LanguagePack {

    /// Context for a word following `beforePrevious previous`.
    func context(previous: Int32 = ReservedWord.sentenceStart, beforePrevious: Int32 = ReservedWord.sentenceStart) -> ModelContext {
        let bigrams = Int(bigramStart[Int(previous)])..<Int(bigramStart[Int(previous) + 1])
        var trigrams = 0..<0
        var backoff: Float = 0
        let pair = Int(bigramStart[Int(beforePrevious)])..<Int(bigramStart[Int(beforePrevious) + 1])
        if let i = Self.find(UInt32(previous), in: bigram, pair) {
            trigrams = Int(trigramStart[i])..<Int(trigramStart[i + 1])
            backoff = PackFormat.dequantize(bigramBackoff[i])
        }
        return ModelContext(previous: previous, beforePrevious: beforePrevious, bigrams: bigrams, trigrams: trigrams,
                            trigramBackoff: backoff, bigramBackoff: unigramBackoff[Int(previous)])
    }

    func context(after context: TypingContext) -> ModelContext {
        guard let last = context.words.last else { return self.context() }
        let isFirst = context.words.count == 1
        return self.context(previous: contextID(of: last, isFirst: isFirst),
                            beforePrevious: isFirst ? ReservedWord.sentenceStart : contextID(of: context.words[0], isFirst: false))
    }

    /// The model was trained on text without sentence-start capitals: "Morgen" at the start is
    /// "morgen", and so is a capitalised word that is hardly ever a noun.
    private func contextID(of word: String, isFirst: Bool) -> Int32 {
        let id = contextID(of: word)
        guard id >= ReservedWord.firstWord, word.first?.isUppercase == true, let common = casings(of: word).first else { return id }
        return isFirst || logProb(common) > logProb(id) + 3 ? common : id
    }

    /// "Sie" at the start of a sentence is she or a polite you: what follows tells, so both count.
    func otherCasing(in context: TypingContext) -> TapDecoder.Alternative? {
        guard context.words.count == 1, let word = context.words.first, word.first?.isUppercase == true else { return nil }
        let casings = casings(of: word), start = self.context()
        guard casings.count > 1 else { return nil }
        let first = exp(logProb(casings[0], in: start)), second = exp(logProb(casings[1], in: start))
        let share = second / (first + second)
        return share > 0.03 ? TapDecoder.Alternative(context: self.context(previous: casings[1]), share: share) : nil
    }

    /// log P(word | context), Katz-style backoff from trigram to bigram to unigram.
    @inline(__always) func logProb(_ id: Int32, in c: ModelContext) -> Float {
        if let i = Self.find(UInt32(id), in: trigram, c.trigrams) {
            return PackFormat.dequantize(UInt8(truncatingIfNeeded: trigram[i]))
        }
        if let i = Self.find(UInt32(id), in: bigram, c.bigrams) {
            return c.trigramBackoff + PackFormat.dequantize(UInt8(truncatingIfNeeded: bigram[i]))
        }
        return c.trigramBackoff + c.bigramBackoff + unigramProb[Int(id)]
    }

    /// Entries are `id << 8 | quantized log-probability`, sorted, so ids compare without unpacking.
    @inline(__always)
    private static func find(_ id: UInt32, in table: UnsafePointer<UInt32>, _ range: Range<Int>) -> Int? {
        var lo = range.lowerBound, hi = range.upperBound
        while lo < hi {
            let mid = (lo + hi) >> 1
            let v = table[mid] >> 8
            if v == id { return mid }
            if v < id { lo = mid + 1 } else { hi = mid }
        }
        return nil
    }

    /// How many of the words `forEachSuccessor` reports first come from trigrams.
    func successorCount(in c: ModelContext, limit: Int) -> Int { min(c.trigrams.count, limit) }

    /// The words the model has actually seen in this context with their log-probabilities,
    /// trigram evidence first, unordered; stops looking at `scanLimit` entries per order.
    func forEachSuccessor(in c: ModelContext, scanLimit: Int = 40_000, _ body: (Int32, Float) -> Void) {
        for i in c.trigrams.prefix(scanLimit) {
            body(Int32(trigram[i] >> 8), PackFormat.dequantize(UInt8(truncatingIfNeeded: trigram[i])))
        }
        for i in c.bigrams.prefix(scanLimit) {
            body(Int32(bigram[i] >> 8), c.trigramBackoff + PackFormat.dequantize(UInt8(truncatingIfNeeded: bigram[i])))
        }
    }
}
