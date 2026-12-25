import CoreGraphics
import Foundation
import UmlautLayout

/// A word that isn't in any pack: the user's own.
public struct GlideWord: Sendable {
    public var text: String
    /// `KeyAlphabet.codes(text)`.
    public var codes: [UInt8]
    /// On the scale of a pack's unigrams.
    public var logProb: Float
    public init(_ text: String, codes: [UInt8], logProb: Float) { self.text = text; self.codes = codes; self.logProb = logProb }
}

public protocol GlideVocabulary: Sendable {
    /// Asked for once per glide, from any thread.
    var glideWords: [GlideWord] { get }
}

/// Turns glides into words.
///
/// A word is a sequence of keys, and a finger spelling it runs straight from one to the next. The
/// decoder looks for the best way to give every letter a place on the path, in order, such that
/// the path passes near the letters and in between runs along the line from one to the other, in
/// its direction. What that costs is a negative log-likelihood; together with the trigram model
/// it is one probability, comparable across words, languages and numbers of words.
///
/// Every pack's trie is searched as a whole (`GlideSearch`), without a list of candidates to
/// begin with: a bound on what the rest of the path costs in the best case (`GlideTables`) cuts
/// off nearly all of it.
///
/// Keeps no state between calls.
public final class GlideDecoder: Sendable {

    /// Costs are in nats, distances in key widths. Tuned by cross-entropy on glides of real people
    /// and simulated ones, see `GlideBenchmark`.
    struct Parameters: Sendable {
        /// Anything shorter is a tap.
        var minLength: Float = 0.6
        var samplesPerKey: Float = 3
        var minSamples = 12
        var maxSamples = 80
        /// A resting finger jitters; points closer than this to the one before are dropped.
        var minPointSpacing: Float = 0.02

        /// A letter may be missed by this much. Real fingers do miss that far, at a price.
        var reach: Float = 3
        var startReach: Float = 2.4
        var endReach: Float = 2.6
        /// Path allowed after the last letter.
        var maxTail: Float = 1.48

        /// Per key width of path: squared distance to the line between the letters, capped, and
        /// 1 − cos of the angle to it.
        var location: Float = 0.52
        var locationCap: Float = 1.25
        var direction: Float = 7.76
        /// Per squared key width that the path misses a letter, the first one and the last one by.
        var key: Float = 2.2
        var start: Float = 7.4
        var end: Float = 3.47
        /// Per key width of path after the last letter.
        var tail: Float = 8.55
        /// Per letter, and what it gets back where the finger slows down (per e-fold).
        var letter: Float = 0.447
        var slow: Float = 1.0

        /// See `GlideTables.scale`; a base and a share per key width of path.
        var scale: Float = 4.47
        var scalePerLength: Float = 0.676

        /// ä, ö or ü glided over a, o or u.
        var baseKey: Float = 2.6
        /// Two parts make a new compound.
        var compoundJoint: Float = 3

        /// Words that are never suggested win only without competition.
        var unsuggestedPenalty: Float = 8
        /// Candidates this much worse than the best one don't matter.
        var window: Float = 7
        /// Steps per word, which only a scribble needs; fewer in a phrase, where every word is
        /// tried after several others.
        var maxNodes = 60_000
        var maxNodesInPhrase = 6_000
        var lastResort = 500
        /// How far below a perfect glide of the likeliest word the search looks at first, how much
        /// further each time, and where it stops being choosy.
        var firstGap: Float = 20
        var gapStep: Float = 10
        var lastGap: Float = 200

        /// How deep the finger dips into the space bar, as a share of its height: less is never
        /// a space, more always is one, in between both readings compete.
        var minDip: CGFloat = -0.25
        var sureDip: CGFloat = 0.7
        /// Log-odds of a space per share of the bar's height, and the depth where they are even.
        var dipSlope: Float = 12
        var evenDip: Float = 0.3
        /// How much better another reading of the word before has to be to take its place.
        var secondThought: Float = 0.25
        /// Readings of the words so far that the next word is tried with.
        var beam = 3
        /// More than anybody glides in one go: a scribble is cut at its deepest dips.
        var maxWords = 16
    }

    private let packs: [LanguagePack]
    private let weights: @Sendable () -> [Float]
    private let personal: (any GlideVocabulary)?
    private let parameters: Parameters

    /// `weights`: log-probability of each pack's language at the moment, asked for once per glide;
    /// missing ones count as equally likely.
    public convenience init(packs: [LanguagePack], personal: (any GlideVocabulary)? = nil,
                            weights: @escaping @Sendable () -> [Float] = { [] }) {
        self.init(packs: packs, personal: personal, weights: weights, parameters: Parameters())
    }

    init(packs: [LanguagePack], personal: (any GlideVocabulary)? = nil, weights: @escaping @Sendable () -> [Float] = { [] },
         parameters: Parameters) {
        self.packs = packs; self.personal = personal; self.weights = weights; self.parameters = parameters
    }

    /// The best `limit` distinct readings of a path in the coordinates of `keyMap`, best first;
    /// empty when it is too short for a glide. `times` (seconds, one per point) make it better:
    /// fingers slow down at letters.
    ///
    /// With `spaceBar`, a path that dips into it and comes back up is several words, separated by
    /// spaces in `text`. Without, everything is one word.
    public func glide(_ path: [CGPoint], times: [TimeInterval]?, keyMap: KeyMap, context: TypingContext, limit: Int,
                      spaceBar: CGRect? = nil) -> [Candidate] {
        glide(path, times: times, keyMap: keyMap, after: [(context, 0)], limit: limit, spaceBar: spaceBar).candidates
    }

    /// The same where the word before is still open: one context for each of its readings, with their
    /// log-probabilities. `index` is the one that makes the most sense with this glide.
    public func glide(_ path: [CGPoint], times: [TimeInterval]?, keyMap: KeyMap, after contexts: [(context: TypingContext, logProb: Float)],
                      limit: Int, spaceBar: CGRect? = nil) -> (index: Int, candidates: [Candidate]) {
        guard limit > 0, path.count > 1 else { return (0, []) }
        let p = parameters
        let glide = Glide(path, times: times?.count == path.count ? times : nil, keyMap: keyMap, minSpacing: p.minPointSpacing)
        let weights = languageWeights(), words = personal?.glideWords ?? []
        var dips = spaceBar.map { glide.dips(into: $0, deeperThan: p.minDip) } ?? []
        if dips.count >= p.maxWords { dips = dips.sorted { $0.depth > $1.depth }.prefix(p.maxWords - 1).sorted { $0.index < $1.index } }
        let odds = dips.map { p.dipSlope * (Float($0.depth) - p.evenDip) }, sure = dips.filter { $0.depth >= p.sureDip }

        func sum(_ readings: [Reading]) -> Float? {
            readings.first.map { first in first.score + log(readings.reduce(0) { $0 + exp($1.score - first.score) }) }
        }
        var best: (index: Int, readings: [Reading], request: Request)?, most = -Float.infinity
        var open = contexts.enumerated().map { ($0.offset, Request(context: $0.element.context, limit: limit, weights: weights, personal: words)) }
        // The first word of several tells enough about the one before.
        if open.count > 1, let end = (sure.first ?? dips.first)?.index {
            let odds = open.map { (sum(decode(glide, cuts: [end], $0.1, words: 1)) ?? -.infinity) + contexts[$0.0].logProb - ($0.0 > 0 ? p.secondThought : 0) }
            open = [open[odds.indices.max { odds[$0] < odds[$1] }!]]
        }
        for (index, request) in open {
            var readings = decode(glide, cuts: dips.map(\.index), request, bonus: odds.reduce(0, +))
            if sure.count < dips.count {
                let bonus = zip(dips, odds).reduce(0) { $0 + ($1.0.depth >= p.sureDip ? $1.1 : 0) }
                readings += decode(glide, cuts: sure.map(\.index), request, bonus: bonus)
                readings.sort { $0.score > $1.score }
            }
            guard let total = sum(readings).map({ $0 + contexts[index].logProb - (index > 0 ? p.secondThought : 0) }) else { continue }
            if total > most { most = total; best = (index, readings, request) }
        }
        return best.map { ($0.index, candidates($0.readings, $0.request)) } ?? (0, [])
    }

    // MARK: Words of a glide

    private struct Request {
        let context: TypingContext
        let limit: Int
        let weights: [Float]
        let personal: [GlideWord]
    }

    /// One way to read the glide up to some point.
    private struct Reading {
        var words: [String] = []
        var score: Float = 0
        var learned = false
        /// Never offered, only used when it is the best there is.
        var unsuggested = false
    }

    private func languageWeights() -> [Float] {
        let given = weights(), even = -log(Float(max(1, packs.count)))
        return packs.indices.map { $0 < given.count ? given[$0] : even }
    }

    /// Cuts the path at the given points, all of them in the space bar, and reads it word by word,
    /// each with the ones before it as context.
    private func decode(_ glide: Glide, cuts: [Int], _ request: Request, bonus: Float = 0, words count: Int = .max) -> [Reading] {
        var readings = [Reading(score: bonus)]
        let ends = [0] + cuts + [glide.points.count - 1]
        for i in 1..<ends.count where i <= count {
            guard let tables = GlideTables(points: Array(glide.points[ends[i - 1]...ends[i]]), reached: glide.reached.map { Array($0[ends[i - 1]...ends[i]]) },
                                           keys: glide.keys, entersFromSpace: i > 1, leavesToSpace: i < ends.count - 1, parameters: parameters) else { return [] }
            var next: [Reading] = []
            for reading in readings.prefix(i == 1 ? 1 : parameters.beam) {
                let context = i == 1 ? request.context : TypingContext(request.context.words + reading.words)
                for word in words(tables, context, request, isAlone: cuts.isEmpty) {
                    next.append(Reading(words: reading.words + word.words, score: reading.score + word.score,
                                        learned: reading.learned || word.learned, unsuggested: reading.unsuggested || word.unsuggested))
                }
            }
            readings = next.sorted { $0.score > $1.score }
        }
        return readings
    }

    /// Best words for one word's path, best first; casings of the same spelling are one word.
    private func words(_ tables: GlideTables, _ context: TypingContext, _ request: Request, isAlone: Bool) -> [Reading] {
        var search = GlideSearch(tables, keep: request.limit + 4, minKeys: isAlone ? 2 : 1, parameters: parameters)
        let contexts = packs.indices.map { GlideContext(packs[$0], context, weight: request.weights[$0]) }
        search.run(packs, contexts, personal: request.personal, compounds: isAlone, nodes: isAlone ? parameters.maxNodes : parameters.maxNodesInPhrase)

        var out: [Reading] = [], spellings: [String] = []
        for h in search.hits {
            let learned = h.source < 0
            let text = learned ? request.personal[Int(h.id)].text : search.text(h, in: packs[Int(h.source)]), spelling = text.lowercased()
            // The pack knows better what a word it lists is worth, and whether to offer it.
            if h.part >= 0, !packs[Int(h.source)].casings(of: text).isEmpty { continue }
            if let i = spellings.firstIndex(of: spelling) {
                out[i].score += log1p(exp(h.score - out[i].score))
            } else {
                spellings.append(spelling)
                out.append(Reading(words: [text], score: h.score, learned: learned,
                                   unsuggested: !learned && packs[Int(h.source)].flags(h.id).contains(.unsuggested)))
            }
        }
        return out.sorted { $0.score > $1.score }
    }

    private func candidates(_ readings: [Reading], _ request: Request) -> [Candidate] {
        guard let best = readings.first?.score else { return [] }
        let total = readings.reduce(0) { $0 + exp($1.score - best) }
        var out: [Candidate] = []
        for (i, r) in readings.enumerated() where i == 0 || !r.unsuggested {
            var text = r.words.joined(separator: " ")
            if request.context.isSentenceStart { text = text.capitalizedFirst }
            guard !out.contains(where: { $0.text == text }) else { continue }
            out.append(Candidate(text, kind: r.learned ? .learned : .word, confidence: exp(r.score - best) / total))
            if out.count == request.limit { break }
        }
        return out
    }
}

/// A finger path in key widths, without the points of a finger at rest.
private struct Glide {
    private(set) var points: [FPoint] = []
    /// When the finger got to each point.
    private(set) var reached: [Float]?
    let keys: [FPoint]
    private let scale: CGFloat

    init(_ path: [CGPoint], times: [TimeInterval]?, keyMap: KeyMap, minSpacing: Float) {
        // Fingers are as precise on wide keys (landscape, iPad) as on narrow ones.
        let scale = 1 / min(keyMap.keyWidth, keyMap.keyHeight)
        self.scale = scale
        keys = keyMap.centers.map { FPoint(Float($0.x * scale), Float($0.y * scale)) }
        points.reserveCapacity(path.count)
        if times != nil { reached = [] }
        for (i, q) in path.enumerated() {
            let q = FPoint(Float(q.x * scale), Float(q.y * scale))
            if let last = points.last, (q - last).squaredLength < minSpacing * minSpacing { continue }
            points.append(q)
            if let times { reached?.append(Float(times[i] - times[0])) }
        }
        points = PathGeometry.smooth(points)
    }

    /// Where the finger goes down to the space bar and comes up again: the lowest point of each dip
    /// and how deep in the bar it is, as a share of the bar's height; negative above it.
    func dips(into bar: CGRect, deeperThan least: CGFloat) -> [(index: Int, depth: CGFloat)] {
        let top = Float(bar.minY * scale), height = Float(bar.height * scale), line = top + Float(least) * height
        var out: [(index: Int, depth: CGFloat)] = []
        var lowest: Int?
        for (i, q) in points.enumerated() {
            if q.y > line {
                if q.y > lowest.map({ points[$0].y }) ?? -.infinity { lowest = i }
            } else if let low = lowest {
                if low > 0 { out.append((low, CGFloat(min(1, (points[low].y - top) / height)))) }
                lowest = nil
            }
        }
        return out
    }
}
