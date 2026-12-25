import Foundation
import UmlautLayout
@testable import UmlautLanguage

enum TestSupport {

    /// SplitMix64: the same seed gives the same sequence everywhere.
    struct SplitMix: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> CGFloat { CGFloat(next() % 10_000) / 10_000 }
        mutating func jitter(_ amount: CGFloat) -> CGFloat { amount == 0 ? 0 : (unit() * 2 - 1) * amount }
    }

    /// The real pack built from the corpora, when it is there (`Umlaut/LanguagePacks/<lang>.umlp`).
    static func bundledPack(_ language: KeyboardLanguage) -> LanguagePack? {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try? LanguagePack(contentsOf: root.appendingPathComponent("Umlaut/LanguagePacks/\(language.rawValue).umlp"))
    }

    /// A pack trained on a handful of sentences: maximum-likelihood n-grams with a fixed share
    /// left for backing off. `flags`: per word; `extra`: words with counts beyond the sentences;
    /// `modifiers`: as often as they are named.
    static func pack(_ language: KeyboardLanguage = .german, sentences: [String], extra: [String: Int] = [:],
                     flags: [String: WordFlags] = [:], modifiers: [String] = []) throws -> LanguagePack {
        var counts: [String: Int] = extra
        let tokens = sentences.map { $0.split(separator: " ").map(String.init) }
        for s in tokens { for w in s { counts[w, default: 0] += 1 } }
        counts[","] = nil
        let real = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        let total = Float(counts.values.reduce(0, +)) + 4
        var words = ["<s>", "<unk>", "<num>", ","].map { PackSource.Word($0, logProb: log(1 / total), backoff: log(0.4)) }
        words += real.map { PackSource.Word($0, logProb: log(Float(counts[$0]!) / total), backoff: log(0.4), flags: flags[$0] ?? []) }
        let ids = Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1.text, Int32($0)) })

        struct Pair: Hashable { let a, b: Int32 }
        struct Triple: Hashable { let a, b, c: Int32 }
        var pairs: [Pair: Int] = [:], triples: [Triple: Int] = [:], firsts: [Int32: Int] = [:]
        for s in tokens {
            let line = [ReservedWord.sentenceStart, ReservedWord.sentenceStart] + s.map { ids[$0]! }
            for i in 1..<line.count {
                firsts[line[i - 1], default: 0] += i >= 2 ? 1 : 0
                pairs[Pair(a: line[i - 1], b: line[i]), default: 0] += i >= 2 ? 1 : 0
                if i >= 2 { triples[Triple(a: line[i - 2], b: line[i - 1], c: line[i]), default: 0] += 1 }
            }
        }
        for t in triples.keys where pairs[Pair(a: t.a, b: t.b)] == nil { pairs[Pair(a: t.a, b: t.b)] = 0 }
        let bigrams = pairs.sorted { ($0.key.a, $0.key.b) < ($1.key.a, $1.key.b) }.map {
            PackSource.Bigram($0.key.a, $0.key.b, logProb: log(0.6 * max(Float($0.value), 0.01) / Float(max(1, firsts[$0.key.a] ?? 1))), backoff: log(0.4))
        }
        var pairTotals: [Pair: Int] = [:]
        for (t, n) in triples { pairTotals[Pair(a: t.a, b: t.b), default: 0] += n }
        let trigrams = triples.sorted { ($0.key.a, $0.key.b, $0.key.c) < ($1.key.a, $1.key.b, $1.key.c) }.map {
            PackSource.Trigram($0.key.a, $0.key.b, $0.key.c, logProb: log(0.6 * Float($0.value) / Float(pairTotals[Pair(a: $0.key.a, b: $0.key.b)]!)))
        }
        let source = PackSource(language: language, words: words, bigrams: bigrams, trigrams: trigrams,
                                modifiers: Set(modifiers).sorted().map { m in PackSource.Modifier(m, logProb: log(Float(modifiers.filter { $0 == m }.count) / Float(modifiers.count))) })
        return try LanguagePack(data: PackWriter.data(for: source))
    }
}
