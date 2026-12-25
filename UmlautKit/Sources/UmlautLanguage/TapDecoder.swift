import CoreGraphics
import Foundation
import UmlautLayout

/// The beam over (trie node, language, finished parts) for the word being typed. Every tap adds a
/// snapshot to flat buffers, so taking one back is a pop. Nothing here allocates while typing.
final class TapDecoder {

    static let maxLetters = 48
    static let maxSources = 4
    static let codeCount = KeyAlphabet.count
    private static let maxHypotheses = 512
    private static let maxNext = 6000
    private static let maxMatches = 48_000
    private static let maxParts = 8000
    /// Successors looked at per n-gram order; they are stored most frequent first.
    private static let successorLimit = 3000

    /// Something that knows words: a pack, or the user's own words.
    struct Source {
        var trie: TrieView
        /// nil for the user's own words. Unmanaged: reference counting would take longer than the
        /// lookups; `packs` keeps them alive.
        var pack: Unmanaged<LanguagePack>?
        var isGerman: Bool
        var hasModifiers: Bool
        /// Log of how much this language is expected.
        var weight: Float
        /// log P(word | context) of the words seen in this context, by id; `noEvidence` for all others.
        var evidence: UnsafeMutablePointer<Float>
        /// Below this id `evidence` is complete: words missing there back off.
        var evidenceEnd: Int32 = 0
        var backoff: Float = 0
    }
    static let noEvidence: Float = 1

    struct Edits: OptionSet {
        let rawValue: UInt8
        /// Another letter than the one typed.
        static let letter = Edits(rawValue: 1)
        /// An umlaut or ß written differently.
        static let spelling = Edits(rawValue: 2)
        /// A letter too many or too few, or two swapped.
        static let shape = Edits(rawValue: 4)
        static let split = Edits(rawValue: 8)
        /// The word has ß where ss was typed.
        static let sharpS = Edits(rawValue: 16)
    }

    struct Hypothesis {
        var node: UInt32
        /// The last finished part, −1 for none.
        var part: Int32
        var partKey: UInt32
        /// Touches and errors.
        var cost: Float
        /// Language weight and finished parts.
        var base: Float
        var rank: Float
        var source: UInt8
        var last: UInt8
        var edits: Edits
    }

    /// A finished part of a compound or the first of two words, linked to the part before it.
    struct Part {
        var previous: Int32
        /// Raw terminal entry: a word or a modifier.
        var entry: UInt32
        var hasContext: Bool
    }

    /// A word the model has seen after the context and that fits the letters so far, one key per
    /// letter. Finds what the context expects however unlikely the word is on its own.
    struct Match {
        /// Source in the top four bits.
        var word: UInt32
        var probability: Float
        /// Probability times how well the touches fit.
        var weight: Float
    }

    var parameters: Typist.Parameters { didSet { prepareTables() } }
    let packs: [LanguagePack]
    let personal: Int
    var personalWords = WordTrie()
    /// P(word | context) from the user's own pairs and triples, by id; zero where unknown.
    private var personalBoost: [Float] = []
    private var personalFollowers: [Int32] = []

    let sources: UnsafeMutablePointer<Source>
    var sourceCount: Int { packs.count + 1 }
    let contexts: UnsafeMutablePointer<ModelContext>

    /// Letters typed so far.
    private(set) var count = 0
    private let hypotheses: UnsafeMutablePointer<Hypothesis>
    private let hypothesisStart: UnsafeMutablePointer<Int>
    private let parts: UnsafeMutablePointer<Part>
    private let partEnd: UnsafeMutablePointer<Int>
    private let partContexts: UnsafeMutablePointer<ModelContext>
    private let matches: UnsafeMutablePointer<Match>
    private let matchStart: UnsafeMutablePointer<Int>

    // Per letter typed.
    private let keyCosts: UnsafeMutablePointer<Float>
    private let typed: UnsafeMutablePointer<UInt8>
    private let points: UnsafeMutablePointer<CGPoint>
    /// Whether the letter came from a touch, or is meant as it is.
    private let isTouch: UnsafeMutablePointer<Bool>
    /// Letters the touch may have meant, and those it lies close to.
    private let possible: UnsafeMutablePointer<UInt32>
    private let near: UnsafeMutablePointer<UInt32>
    private let spellings: UnsafeMutablePointer<UInt32>
    /// Cost of the letters as typed up to here, and where they lead in every trie (`noNode`).
    private let literalCosts: UnsafeMutablePointer<Float>
    private let literalNodes: UnsafeMutablePointer<UInt32>
    static let noNode = UInt32.max

    // The snapshot being built.
    private let next: UnsafeMutablePointer<Hypothesis>
    private var nextCount = 0
    private var top: Float = 0
    private var floor: Float = 0
    private let slots: UnsafeMutablePointer<(stamp: UInt32, index: UInt32)>
    private static let slotCount = 1 << 14
    private var stamp: UInt32 = 0
    /// Look-ahead by quantized log-probability; the last entry stands for "only compound parts below".
    private let lookahead: UnsafeMutablePointer<Float>

    // Key centres in pitches.
    private var centers: [SIMD2<Float>]?
    private var pitch = SIMD2<Float>(1, 1)
    private var foldedCodes: UInt32 = 0
    private var spaceBar: (y: Float, minX: Float, maxX: Float) = (0, 0, 0)
    /// Shift lies left of the bottom letters, on wide layouts right of them too.
    private var shiftKeys: (y: Float, left: Float, right: Float) = (0, 0, 0)

    init(packs: [LanguagePack], parameters: Typist.Parameters) {
        precondition((1..<Self.maxSources).contains(packs.count))
        self.packs = packs
        self.parameters = parameters
        personal = packs.count
        let n = Self.maxLetters + 1
        sources = .allocate(capacity: Self.maxSources)
        hypotheses = .allocate(capacity: n * Self.maxHypotheses)
        hypothesisStart = .allocate(capacity: n + 1)
        parts = .allocate(capacity: Self.maxParts)
        partEnd = .allocate(capacity: n)
        partContexts = .allocate(capacity: Self.maxParts)
        matches = .allocate(capacity: Self.maxMatches)
        matchStart = .allocate(capacity: n + 1)
        keyCosts = .allocate(capacity: n * Self.codeCount)
        typed = .allocate(capacity: n)
        typed.initialize(repeating: 0, count: n)
        points = .allocate(capacity: n)
        isTouch = .allocate(capacity: n)
        possible = .allocate(capacity: n)
        near = .allocate(capacity: n)
        spellings = .allocate(capacity: n)
        literalCosts = .allocate(capacity: n)
        literalNodes = .allocate(capacity: n * Self.maxSources)
        next = .allocate(capacity: Self.maxNext)
        slots = .allocate(capacity: Self.slotCount)
        slots.initialize(repeating: (0, 0), count: Self.slotCount)
        lookahead = .allocate(capacity: 256)
        contexts = .allocate(capacity: Self.maxSources)
        for (i, pack) in packs.enumerated() {
            let evidence = UnsafeMutablePointer<Float>.allocate(capacity: pack.wordCount)
            evidence.initialize(repeating: Self.noEvidence, count: pack.wordCount)
            sources[i] = Source(trie: pack.trie, pack: .passUnretained(pack), isGerman: pack.language == .german, hasModifiers: pack.modifierCount > 0,
                                weight: 0, evidence: evidence)
        }
        sources[personal] = Source(trie: personalWords.view, pack: nil, isGerman: packs.contains { $0.language == .german }, hasModifiers: false, weight: 0,
                                   evidence: .allocate(capacity: 1))
        matchStart[0] = 0
        matchStart[1] = 0
        prepareTables()
        begin(contexts: packs.map { $0.context() })
    }

    deinit {
        for s in 0..<sourceCount { sources[s].evidence.deallocate() }
        sources.deallocate(); contexts.deallocate(); hypotheses.deallocate(); hypothesisStart.deallocate(); parts.deallocate(); partEnd.deallocate(); partContexts.deallocate()
        matches.deallocate(); matchStart.deallocate(); keyCosts.deallocate(); typed.deallocate(); points.deallocate()
        isTouch.deallocate(); possible.deallocate(); near.deallocate(); spellings.deallocate(); literalCosts.deallocate()
        literalNodes.deallocate(); next.deallocate(); slots.deallocate(); lookahead.deallocate()
    }

    private func prepareTables() {
        for q in 0..<256 { lookahead[q] = parameters.languageModelWeight * PackFormat.dequantize(UInt8(q)) }
        lookahead[254] = parameters.languageModelWeight * -16
    }

    // MARK: Geometry

    func setKeys(_ map: KeyMap?, offsets: TapMap.Offsets?) {
        guard let map else { centers = nil; return }
        pitch = SIMD2(Float(map.pitchX), Float(map.pitchY))
        let shifts = offsets ?? .neutral
        centers = map.centers.enumerated().map { i, c in
            SIMD2(Float(c.x), Float(c.y)) / pitch + SIMD2(Float(shifts.dx[i]), Float(shifts.dy[i]))
        }
        foldedCodes = map.foldedCodes.reduce(0) { $0 | 1 << UInt32($1) }
        // The space bar lies one row below the bottom letters, from about c to beyond m.
        let c = map.centers[2], m = map.centers[12]
        spaceBar = (Float(c.y) / pitch.y + 1 + Float(TapMap.Tuning.defaultDy), Float(c.x) / pitch.x - 0.5, Float(m.x) / pitch.x + 0.5)
        let bottom = map.centers.filter { abs($0.y - c.y) < map.pitchY / 2 }.map { Float($0.x) / pitch.x }
        shiftKeys = (spaceBar.y - 1, bottom.min()! - 1, bottom.max()! + 1)
    }

    /// Fills the per-letter tables for the tap at `t`; returns what the space bar costs there.
    private func measure(_ code: UInt8, _ point: CGPoint?, at t: Int) -> Float {
        let costs = keyCosts + t * Self.codeCount
        typed[t] = code
        spellings[t] = 0
        guard let point, let centers else {
            costs.update(repeating: .infinity, count: Self.codeCount)
            costs[Int(code)] = 0
            isTouch[t] = false
            possible[t] = 1 << UInt32(code)
            near[t] = possible[t]
            points[t] = .zero
            return .infinity
        }
        let p = parameters
        isTouch[t] = true
        points[t] = point
        let at = SIMD2(Float(point.x), Float(point.y)) / pitch
        let precision = 0.5 / SIMD2(p.sigmaX * p.sigmaX, p.sigmaY * p.sigmaY)
        for i in 0..<Self.codeCount {
            let d = at - centers[i]
            costs[i] = min((d * d * precision).sum(), (d * d).sum() < 1.5 ? p.neighbourKey : p.wrongLetter)
        }
        for (base, umlaut) in [(0, 26), (14, 27), (20, 28)] {
            let folded = foldedCodes & (1 << UInt32(umlaut)) != 0
            let viaBase = costs[base] + (folded ? p.foldedUmlaut : p.umlautForBase)
            costs[umlaut] = folded ? viaBase : min(costs[umlaut], viaBase)
            if Int(code) == base { spellings[t] = 1 << UInt32(umlaut) }
        }
        var all: UInt32 = 0, close: UInt32 = 0
        for i in 0..<Self.codeCount {
            all |= 1 << UInt32(i)
            if costs[i] < 6.5 { close |= 1 << UInt32(i) }
        }
        possible[t] = all
        near[t] = close | 1 << UInt32(code)
        let dx = max(spaceBar.minX - at.x, 0, at.x - spaceBar.maxX), dy = max(0, spaceBar.y - at.y)
        return dx * dx * precision.x + dy * dy * precision.y
    }

    // MARK: Words

    /// log P(word | context) in the source's own terms.
    @inline(__always) func logProb(_ source: Int, _ id: Int32, after part: Int32 = -1) -> Float {
        guard let pack = sources[source].pack else {
            let own = personalWords.logProb(id)
            let boost = personalBoost[Int(id)]
            return part < 0 && boost > 0 ? log(exp(own) + boost) : own
        }
        return pack._withUnsafeGuaranteedRef { pack in
            guard part >= 0, parts[Int(part)].entry & PackFormat.modifierTerminal == 0 else {
                let seen = sources[source].evidence[Int(id)]
                if seen <= 0 { return seen }
                return id < sources[source].evidenceEnd ? sources[source].backoff + pack.logProb(id) : pack.logProb(id, in: contexts[source])
            }
            if !parts[Int(part)].hasContext {
                let previous = Int32(bitPattern: parts[Int(part)].entry & PackFormat.terminalIndex)
                partContexts[Int(part)] = pack.context(previous: previous, beforePrevious: contexts[source].previous)
                parts[Int(part)].hasContext = true
            }
            return pack.logProb(id, in: partContexts[Int(part)])
        }
    }

    /// What the second of two words gets when the model has never seen it after the first one.
    @inline(__always) func unseen(_ source: Int, _ id: Int32, after part: Int32) -> Float {
        guard let pack = sources[source].pack else { return .infinity }
        return pack._withUnsafeGuaranteedRef { partContexts[Int(part)].backoff + $0.logProb(id) + 0.01 }
    }

    @inline(__always) func flags(_ source: Int, _ id: Int32) -> WordFlags {
        sources[source].pack?._withUnsafeGuaranteedRef { $0.flags(id) } ?? []
    }

    func word(_ source: Int, _ id: Int32) -> String {
        source == personal ? personalWords.words[Int(id)] : packs[source].word(id)
    }

    // MARK: Beginning a word

    /// A second reading of the context (Sie/sie at the start of a sentence), and its probability.
    struct Alternative { var context: ModelContext; var share: Float }

    func begin(contexts new: [ModelContext], alternatives: [Alternative?] = [], followers: [(id: Int32, probability: Float)] = []) {
        for i in matchStart[0]..<matchStart[1] where Int(matches[i].word >> 28) != personal {
            sources[Int(matches[i].word >> 28)].evidence[Int(matches[i].word & 0x0FFF_FFFF)] = Self.noEvidence
        }
        for (i, context) in new.enumerated() { contexts[i] = context }
        personalWordsGrew()
        for id in personalFollowers where Int(id) < personalBoost.count { personalBoost[Int(id)] = 0 }
        personalFollowers.removeAll(keepingCapacity: true)
        for f in followers { personalBoost[Int(f.id)] = f.probability; personalFollowers.append(f.id) }

        count = 0
        hypothesisStart[0] = 0
        for s in 0..<sourceCount {
            hypotheses[s] = Hypothesis(node: TrieView.root, part: -1, partKey: 0, cost: 0, base: sources[s].weight, rank: 0,
                                       source: UInt8(s), last: .max, edits: [])
            literalNodes[s] = TrieView.root
        }
        hypothesisStart[1] = sourceCount
        partEnd[0] = 0
        literalCosts[0] = 0
        matchStart[0] = 0
        matchStart[1] = collectSuccessors(alternatives, followers)
    }

    /// Growing may have moved the trie. Its nodes keep their numbers, so a word being typed goes on.
    func personalWordsGrew() {
        sources[personal].trie = personalWords.view
        if personalBoost.count < personalWords.words.count {
            personalBoost += repeatElement(0, count: personalWords.words.count - personalBoost.count)
        }
    }

    private func collectSuccessors(_ alternatives: [Alternative?], _ followers: [(id: Int32, probability: Float)]) -> Int {
        var n = 0
        for (s, pack) in packs.enumerated() {
            let start = n, evidence = sources[s].evidence
            let alternative = s < alternatives.count ? alternatives[s] : nil
            let share = alternative.map { log(1 - $0.share) } ?? 0
            sources[s].evidenceEnd = .max
            sources[s].backoff = contexts[s].backoff + share
            collect(pack, contexts[s], share, source: s, into: &n)
            if let alternative {
                sources[s].backoff = log(exp(sources[s].backoff) + alternative.share * exp(alternative.context.backoff))
                collect(pack, alternative.context, log(alternative.share), source: s, into: &n)
            }
            let weight = exp(sources[s].weight)
            for i in start..<n {
                let p = exp(evidence[Int(matches[i].word & 0x0FFF_FFFF)]) * weight
                matches[i].probability = p
                matches[i].weight = p
            }
        }
        for f in followers {
            matches[n] = Match(word: UInt32(personal) << 28 | UInt32(f.id), probability: f.probability, weight: f.probability)
            n += 1
        }
        return n
    }

    /// Notes what the model has seen after `context` as evidence, new words as matches too.
    private func collect(_ pack: LanguagePack, _ context: ModelContext, _ share: Float, source s: Int, into n: inout Int) {
        let evidence = sources[s].evidence, tag = UInt32(s) << 28
        // Trigram evidence comes first; the same words in the bigrams are weaker news. Both are
        // sorted by id.
        let trigrams = pack.successorCount(in: context, limit: Self.successorLimit)
        withUnsafeTemporaryAllocation(of: Int32.self, capacity: max(trigrams, 1)) { seen in
            var i = 0, known = 0, last: Int32 = 0
            pack.forEachSuccessor(in: context, scanLimit: Self.successorLimit) { id, logProb in
                defer { i += 1; last = id }
                if i < trigrams {
                    seen[i] = id
                } else {
                    while known < trigrams, seen[known] < id { known += 1 }
                    if known < trigrams, seen[known] == id { return }
                }
                guard id >= ReservedWord.firstWord else { return }
                let old = evidence[Int(id)], new = logProb + share
                if old == Self.noEvidence {
                    evidence[Int(id)] = new
                    matches[n] = Match(word: tag | UInt32(id), probability: 0, weight: 0)
                    n += 1
                } else {
                    evidence[Int(id)] = min(0, log(exp(old) + exp(new)))
                }
            }
            // Where a scan stopped early, rarer words have to be looked up.
            if trigrams == Self.successorLimit { sources[s].evidenceEnd = min(sources[s].evidenceEnd, seen[trigrams - 1]) }
            if i - trigrams == Self.successorLimit { sources[s].evidenceEnd = min(sources[s].evidenceEnd, last) }
        }
    }

    // MARK: Letters

    /// What a touch on the space bar costs, as the space and as the letter of the row above that
    /// it is closest to.
    func spaceCosts(at point: CGPoint) -> (space: Float, letter: Float)? {
        guard count < Self.maxLetters else { return nil }
        // The tables of the next letter are free until it is typed.
        let space = measure(typed[max(count - 1, 0)], point, at: count)
        guard isTouch[count] else { return nil }
        var letter = Float.infinity, nearest = 0
        for i in 0..<Self.codeCount where keyCosts[count * Self.codeCount + i] < letter { letter = keyCosts[count * Self.codeCount + i]; nearest = i }
        typed[count] = UInt8(nearest)
        return (space, letter)
    }

    /// The same for a touch on shift or the space bar.
    func costs(of miss: Miss) -> (key: Float, letter: Float)? {
        guard let costs = spaceCosts(at: miss.point) else { return nil }
        guard miss.key == .shift else { return (costs.space, costs.letter) }
        let x = Float(miss.point.x) / pitch.x, y = Float(miss.point.y) / pitch.y
        let dx = max(0, min(x - shiftKeys.left, shiftKeys.right - x)) / parameters.sigmaX, dy = max(0, shiftKeys.y - y) / parameters.sigmaY
        return ((dx * dx + dy * dy) / 2, costs.letter)
    }

    /// Goes on with the letter a touch on another key may have been meant for.
    func appendAsLetter(at point: CGPoint) {
        guard let costs = spaceCosts(at: point), costs.letter < .infinity else { return }
        append(typed[count], at: point)
    }

    func removeLast() { if count > 0 { count -= 1 } }

    /// Adds a letter. The caller keeps `count` below `maxLetters`. `startsWord`: it was typed as a
    /// capital after a small letter.
    func append(_ code: UInt8, at point: CGPoint?, startsWord: Bool = false) {
        let t = count
        let spaceCost = measure(code, point, at: t)
        let costs = keyCosts + t * Self.codeCount
        literalCosts[t + 1] = literalCosts[t] + costs[Int(code)]
        for s in 0..<sourceCount {
            let node = literalNodes[t * Self.maxSources + s]
            literalNodes[(t + 1) * Self.maxSources + s] = node == Self.noNode ? Self.noNode : sources[s].trie.child(of: node, code: code) ?? Self.noNode
        }
        nextCount = 0
        top = -.infinity
        floor = -.infinity
        stamp &+= 1
        partEnd[t + 1] = partEnd[t]

        let previous = hypothesisStart[t]..<hypothesisStart[t + 1]
        let extra = isTouch[t] ? extraCost(at: t) : .infinity
        let gapCost = startsWord ? min(parameters.capitalSpace, parameters.missedSpace) : parameters.missedSpace
        let glueCost = startsWord ? parameters.innerCapital : 0
        for i in previous {
            let h = hypotheses[i]
            if sources[Int(h.source)].trie.terminal[Int(h.node)] != 0, t > 0 { join(h, at: t, costs, gapCost: gapCost, spaceCost: spaceCost + glueCost, glueCost: glueCost) }
            var glued = h
            glued.cost += glueCost
            extend(glued, at: t, costs, skips: isTouch[t])
            if extra < .infinity { emit(glued, node: h.node, cost: glued.cost + extra, edits: h.edits.union(.shape), last: h.last) }
        }
        if t > 0 {
            if isTouch[t], isTouch[t - 1] { swap(at: t, costs, glueCost) }
            if code == 4 { digraph(at: t, glueCost) }
        }
        keepBest(at: t + 1)
        filterMatches(at: t, costs)
        count = t + 1
    }

    private func extraCost(at t: Int) -> Float {
        guard t > 0, isTouch[t - 1] else { return parameters.extraLetter }
        let d = SIMD2(Float(points[t].x - points[t - 1].x), Float(points[t].y - points[t - 1].y)) / pitch
        return (d * d).sum() < 0.6 * 0.6 ? parameters.doubledLetter : parameters.extraLetter
    }

    @inline(__always) private func edit(_ code: UInt8, at t: Int) -> Edits {
        code == typed[t] ? [] : spellings[t] & (1 << UInt32(code)) != 0 ? .spelling : .letter
    }

    @inline(__always)
    private func extend(_ h: Hypothesis, at t: Int, _ costs: UnsafeMutablePointer<Float>, skips: Bool) {
        let trie = sources[Int(h.source)].trie
        let repeated = t > 0 && isTouch[t] && typed[t] == typed[t - 1] && h.last != typed[t] ? h.last : .max
        trie.forEachChild(of: h.node, in: possible[t]) { c, node in
            let cost = c == repeated ? min(costs[Int(c)], parameters.repeatedMiss) : costs[Int(c)]
            emit(h, node: node, cost: h.cost + cost, edits: h.edits.union(edit(c, at: t)), last: c)
        }
        guard skips, h.base - h.cost - parameters.skippedDouble + lookahead[Int(trie.best[Int(h.node)])] > floor else { return }
        let edits = h.edits.union(.shape), wanted = near[t]
        trie.forEachChild(of: h.node) { skipped, between in
            trie.forEachChild(of: between, in: wanted) { c, node in
                let cost = skipped == c || skipped == h.last ? parameters.skippedDouble : parameters.skippedLetter
                emit(h, node: node, cost: h.cost + cost + costs[Int(c)], edits: edits, last: c)
            }
        }
    }

    /// Ends a part of a compound, or the first of two words, and goes on at the root.
    private func join(_ h: Hypothesis, at t: Int, _ costs: UnsafeMutablePointer<Float>, gapCost: Float, spaceCost: Float, glueCost: Float) {
        guard !h.edits.contains(.split) else { return }
        let s = Int(h.source), source = sources[s]
        let score = h.base - h.cost
        var modifier: UInt32?
        var best = -Float.infinity, bestEntry: UInt32 = 0
        let joinsWords = h.part < 0 && isTouch[t]
            && score - min(gapCost, spaceCost) + lookahead[Int(source.trie.best[Int(h.node)])] + 5 > floor
        source.trie.forEachTerminal(of: h.node) { entry in
            if entry & PackFormat.modifierTerminal != 0 {
                modifier = entry
            } else if joinsWords {
                let id = Int32(bitPattern: entry & PackFormat.terminalIndex)
                guard !flags(s, id).contains(.unsuggested) else { return }
                let logProb = logProb(s, id)
                if logProb > best { best = logProb; bestEntry = entry }
            }
        }
        if let modifier, source.isGerman {
            let index = Int(modifier & PackFormat.terminalIndex)
            let base = h.base + parameters.languageModelWeight * packs[s].modifierProb[index] - parameters.compoundJoint
            if var joined = finish(h, modifier, base: base, edits: h.edits, at: t) {
                joined.cost += glueCost
                extend(joined, at: t, costs, skips: false)
            }
        }
        guard best > -.infinity else { return }
        let base = h.base + parameters.languageModelWeight * best
        guard var joined = finish(h, bestEntry, base: base, edits: h.edits.union(.split), at: t) else { return }
        if spaceCost < 10 { emit(joined, node: TrieView.root, cost: h.cost + spaceCost, edits: joined.edits, last: .max) }
        joined.cost += gapCost
        extend(joined, at: t, costs, skips: false)
    }

    private func finish(_ h: Hypothesis, _ entry: UInt32, base: Float, edits: Edits, at t: Int) -> Hypothesis? {
        guard base - h.cost - 3 > floor, partEnd[t + 1] < Self.maxParts else { return nil }
        let entry = entry & ~(PackFormat.lastTerminal | PackFormat.aliasTerminal)
        let index = partEnd[t + 1]
        parts[index] = Part(previous: h.part, entry: entry, hasContext: false)
        partEnd[t + 1] = index + 1
        var joined = h
        joined.node = TrieView.root
        joined.part = Int32(index)
        joined.partKey = (h.partKey &* 31 &+ entry &+ 1) &* 0x9E37_79B1
        joined.base = base
        joined.last = .max
        joined.edits = edits
        return joined
    }

    /// The two last letters came in the wrong order.
    private func swap(at t: Int, _ costs: UnsafeMutablePointer<Float>, _ glueCost: Float) {
        let earlier = keyCosts + (t - 1) * Self.codeCount
        for i in hypothesisStart[t - 1]..<hypothesisStart[t] {
            let h = hypotheses[i], trie = sources[Int(h.source)].trie
            trie.forEachChild(of: h.node, in: near[t]) { first, between in
                trie.forEachChild(of: between, in: near[t - 1]) { second, node in
                    guard first != second else { return }
                    emit(h, node: node, cost: h.cost + glueCost + parameters.swappedLetters + costs[Int(first)] + earlier[Int(second)],
                         edits: h.edits.union(.shape), last: second)
                }
            }
        }
    }

    /// ae, oe, ue typed for ä, ö, ü.
    private func digraph(at t: Int, _ glueCost: Float) {
        let umlaut: UInt8
        switch typed[t - 1] {
        case 0: umlaut = 26
        case 14: umlaut = 27
        case 20: umlaut = 28
        default: return
        }
        let cost = glueCost + parameters.digraph + literalCosts[t + 1] - literalCosts[t - 1]
        for i in hypothesisStart[t - 1]..<hypothesisStart[t] where sources[Int(hypotheses[i].source)].isGerman {
            let h = hypotheses[i]
            guard let node = sources[Int(h.source)].trie.child(of: h.node, code: umlaut) else { continue }
            emit(h, node: node, cost: h.cost + cost, edits: h.edits.union(.spelling), last: umlaut)
        }
    }

    // MARK: The snapshot being built

    /// Adds a hypothesis unless it is hopeless or a better one is at the same place already.
    @inline(__always)
    private func emit(_ h: Hypothesis, node: UInt32, cost: Float, edits: Edits, last: UInt8) {
        let ahead = lookahead[Int(sources[Int(h.source)].trie.best[Int(node)])]
        let rank = h.base - cost + ahead
        guard rank > floor else { return }
        if rank > top { top = rank; floor = rank - parameters.beamDepth }
        let key = (node | UInt32(h.source) << 28) &* 0x9E37_79B1 ^ h.partKey
        var slot = Int(key >> 18)
        while slots[slot].stamp == stamp {
            let i = Int(slots[slot].index)
            if next[i].node == node, next[i].source == h.source, next[i].partKey == h.partKey {
                guard rank > next[i].rank else { return }
                next[i].cost = cost; next[i].base = h.base; next[i].rank = rank
                next[i].part = h.part; next[i].edits = edits; next[i].last = last
                return
            }
            slot = (slot + 1) & (Self.slotCount - 1)
        }
        guard nextCount < Self.maxNext else { return }
        slots[slot] = (stamp, UInt32(nextCount))
        next[nextCount] = Hypothesis(node: node, part: h.part, partKey: h.partKey, cost: cost, base: h.base, rank: rank,
                                     source: h.source, last: last, edits: edits)
        nextCount += 1
    }

    /// Copies the best of `next` into the snapshot after `t` letters, the very best one first.
    private func keepBest(at t: Int) {
        let width = min(parameters.beamWidth, Self.maxHypotheses - 1)
        var limit = floor
        if nextCount > width {
            let binCount = 128
            withUnsafeTemporaryAllocation(of: Int32.self, capacity: binCount) { bins in
                bins.initialize(repeating: 0)
                let scale = Float(binCount) / parameters.beamDepth
                for i in 0..<nextCount {
                    let bin = Int((top - next[i].rank) * scale)
                    if bin < binCount { bins[bin] += 1 }
                }
                var kept = 0, bin = 0
                while bin < binCount, kept + Int(bins[bin]) <= width { kept += Int(bins[bin]); bin += 1 }
                limit = max(limit, top - Float(max(bin, 1)) / scale)
            }
        }
        let start = hypothesisStart[t]
        let room = Self.maxHypotheses - 1
        var n = 0
        for i in 0..<nextCount where next[i].rank > limit && n < room {
            hypotheses[start + n] = next[i]
            if next[i].rank > hypotheses[start].rank { swapAt(start, start + n) }
            n += 1
        }
        hypothesisStart[t + 1] = start + n
    }

    @inline(__always) private func swapAt(_ a: Int, _ b: Int) {
        let h = hypotheses[a]
        hypotheses[a] = hypotheses[b]
        hypotheses[b] = h
    }

    @inline(__always) func code(of word: UInt32, at t: Int) -> UInt8? {
        let id = Int32(bitPattern: word & 0x0FFF_FFFF)
        guard let pack = sources[Int(word >> 28)].pack else { return personalWords.letterCode(id, at: t) }
        return pack._withUnsafeGuaranteedRef {
            let codes = $0.letterCodes(id)
            return t < codes.count ? codes[t] : nil
        }
    }

    private func filterMatches(at t: Int, _ costs: UnsafeMutablePointer<Float>) {
        var n = matchStart[t + 1]
        withUnsafeTemporaryAllocation(of: Float.self, capacity: Self.codeCount) { fit in
            for c in 0..<Self.codeCount { fit[c] = exp(-costs[c]) }
            for i in matchStart[t]..<matchStart[t + 1] where n < Self.maxMatches {
                var m = matches[i]
                guard let c = code(of: m.word, at: t) else { continue }
                m.weight *= fit[Int(c)]
                guard m.weight > m.probability * 1e-5 else { continue }
                matches[n] = m
                n += 1
            }
        }
        matchStart[t + 2] = n
    }

    // MARK: What the readers need

    var hypothesisRange: Range<Int> { hypothesisStart[count]..<hypothesisStart[count + 1] }
    @inline(__always) func hypothesis(_ i: Int) -> Hypothesis { hypotheses[i] }
    @inline(__always) func part(_ i: Int32) -> Part { parts[Int(i)] }
    var matchRange: Range<Int> { matchStart[count]..<matchStart[count + 1] }
    @inline(__always) func match(_ i: Int) -> Match { matches[i] }
    var literalCost: Float { literalCosts[count] }
    func literalNode(_ source: Int) -> UInt32? {
        let node = literalNodes[count * Self.maxSources + source]
        return node == Self.noNode ? nil : node
    }
    var literalCodes: UnsafeBufferPointer<UInt8> { UnsafeBufferPointer(start: typed, count: count) }
    var lastIsTouch: Bool { count > 0 && isTouch[count - 1] }
}
