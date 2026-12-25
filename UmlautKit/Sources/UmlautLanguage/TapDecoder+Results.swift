import Foundation
import UmlautLayout

extension TapDecoder {

    /// A word some hypothesis arrives at, or could go on to.
    struct Result {
        var source: Int
        /// The word, or the last part of a compound or split.
        var id: Int32
        var part: Int32
        var edits: Edits
        var isCompletion: Bool
        /// Touches, errors and language model together.
        var score: Float
    }

    /// The best few of something, unordered until read.
    struct Best {
        let limit: Int
        private(set) var results: [Result] = []
        private(set) var worst = -Float.infinity

        init(limit: Int) { self.limit = limit; results.reserveCapacity(limit) }

        mutating func removeAll() { results.removeAll(keepingCapacity: true); worst = -.infinity }

        mutating func offer(_ r: Result) {
            guard r.score > worst else { return }
            if let i = results.firstIndex(where: { $0.id == r.id && $0.source == r.source && $0.part == r.part }) {
                guard r.score > results[i].score else { return }
                results[i] = r
            } else if results.count < limit {
                results.append(r)
            } else {
                results[results.indices.min { results[$0].score < results[$1].score }!] = r
            }
            if results.count == limit { worst = results.reduce(.infinity) { min($0, $1.score) } }
        }
    }

    /// Everything the touches may spell when the word ends here.
    func collectWords(into best: inout Best) {
        for i in hypothesisRange {
            let h = hypothesis(i)
            let trie = sources[Int(h.source)].trie
            if trie.terminal[Int(h.node)] != 0, h.node != TrieView.root { offerWords(at: h.node, of: h, cost: h.cost, edits: h.edits, into: &best) }
            guard lastIsTouch else { continue }
            // The last letter was skipped.
            trie.forEachChild(of: h.node) { c, node in
                guard trie.terminal[Int(node)] != 0 else { return }
                let cost = c == h.last ? parameters.skippedDouble : parameters.skippedLetter
                offerWords(at: node, of: h, cost: h.cost + cost, edits: h.edits.union(.shape), into: &best)
            }
        }
        for i in matchRange {
            let m = match(i)
            guard code(of: m.word, at: count) == nil else { continue }
            let source = Int(m.word >> 28), id = Int32(bitPattern: m.word & 0x0FFF_FFFF)
            guard !flags(source, id).contains(.unsuggested) else { continue }
            let logProb = log(m.probability), cost = logProb - log(m.weight)
            best.offer(Result(source: source, id: id, part: -1, edits: .letter, isCompletion: false,
                              score: parameters.languageModelWeight * logProb - cost))
        }
    }

    @inline(__always)
    private func offerWords(at node: UInt32, of h: Hypothesis, cost: Float, edits: Edits, completing letters: Int = 0, into best: inout Best) {
        let s = Int(h.source)
        let isCompound = h.part >= 0 && !h.edits.contains(.split)
        sources[s].trie.forEachTerminal(of: node) { entry in
            guard entry & PackFormat.modifierTerminal == 0 else { return }
            let id = Int32(bitPattern: entry & PackFormat.terminalIndex)
            // No context makes a word more than this much likelier than the text as a whole does.
            guard h.base - cost + parameters.languageModelWeight * min(0, unigram(s, id) + 9) > best.worst else { return }
            let flags = flags(s, id)
            guard !flags.contains(.unsuggested), !isCompound || flags.contains(.compoundHead) else { return }
            let logProb = logProb(s, id, after: h.part)
            var score = h.base - cost + parameters.languageModelWeight * logProb
            if h.edits.contains(.split), logProb <= unseen(s, id, after: h.part) { score -= parameters.unseenPair }
            best.offer(Result(source: s, id: id, part: h.part, edits: entry & PackFormat.aliasTerminal != 0 ? edits.union(.sharpS) : edits,
                              isCompletion: letters > 0, score: score))
        }
    }

    // MARK: Completions

    private struct Branch { var bound: Float; var node: UInt32; var hypothesis: Int32; var letters: Int32 }

    /// Longer words that begin like the letters so far: best-first through the tries from the best
    /// hypotheses, and what the context expects.
    func collectCompletions(into best: inout Best) {
        withUnsafeTemporaryAllocation(of: Branch.self, capacity: 1024) { heap in
            var size = 0
            func push(_ b: Branch) {
                guard size < heap.count else { return }
                var i = size
                size += 1
                while i > 0 {
                    let up = (i - 1) / 2
                    guard heap[up].bound < b.bound else { break }
                    heap[i] = heap[up]
                    i = up
                }
                heap[i] = b
            }
            func pop() -> Branch {
                let first = heap[0]
                size -= 1
                let b = heap[size]
                var i = 0
                while true {
                    var down = 2 * i + 1
                    guard down < size else { break }
                    if down + 1 < size, heap[down + 1].bound > heap[down].bound { down += 1 }
                    guard heap[down].bound > b.bound else { break }
                    heap[i] = heap[down]
                    i = down
                }
                heap[i] = b
                return first
            }
            let p = parameters, range = hypothesisRange
            guard !range.isEmpty else { return }
            let limit = hypothesis(range.lowerBound).rank - 7
            for i in range where hypothesis(i).rank > limit && hypothesis(i).node != TrieView.root {
                push(Branch(bound: hypothesis(i).rank - p.completion, node: hypothesis(i).node, hypothesis: Int32(i), letters: 0))
            }
            var steps = 0
            while size > 0, steps < 160 {
                steps += 1
                let b = pop()
                // The context can lift a word above its own frequency, hence the slack.
                guard b.bound > best.worst - 3 else { break }
                let h = hypothesis(Int(b.hypothesis))
                let trie = sources[Int(h.source)].trie
                if b.letters > 0, trie.terminal[Int(b.node)] != 0 {
                    offerWords(at: b.node, of: h, cost: h.cost + p.completion + p.completionPerLetter * Float(b.letters), edits: h.edits,
                               completing: Int(b.letters), into: &best)
                }
                let base = h.base - h.cost - p.completion - p.completionPerLetter * Float(b.letters + 1)
                trie.forEachChild(of: b.node) { _, node in
                    push(Branch(bound: base + p.languageModelWeight * trie.bestLogProb(below: node), node: node, hypothesis: b.hypothesis, letters: b.letters + 1))
                }
            }
        }
        collectExpected(into: &best)
    }

    private func collectExpected(into best: inout Best) {
        let p = parameters
        // The best few by probability and fit alone; the exact score follows for those.
        withUnsafeTemporaryAllocation(of: (weight: Float, index: Int).self, capacity: 8) { top in
            var n = 0
            for i in matchRange {
                let m = match(i)
                guard n < top.count || m.weight > top[n - 1].weight, code(of: m.word, at: count) != nil,
                      !flags(Int(m.word >> 28), Int32(bitPattern: m.word & 0x0FFF_FFFF)).contains(.unsuggested) else { continue }
                var at = n < top.count ? n : n - 1
                while at > 0, top[at - 1].weight < m.weight { top[at] = top[at - 1]; at -= 1 }
                top[at] = (m.weight, i)
                n = min(n + 1, top.count)
            }
            for k in 0..<n {
                let m = match(top[k].index)
                var letters = 1
                while code(of: m.word, at: count + letters) != nil { letters += 1 }
                let logProb = log(m.probability), cost = logProb - log(m.weight)
                best.offer(Result(source: Int(m.word >> 28), id: Int32(bitPattern: m.word & 0x0FFF_FFFF), part: -1, edits: cost < 0.01 ? [] : .letter, isCompletion: true,
                                  score: p.languageModelWeight * logProb - cost - p.completion - p.completionPerLetter * Float(letters)))
            }
        }
    }

    // MARK: The next letter

    /// What the letters so far make likely next, and whether the word may end here.
    func letterPrior() -> LetterPrior? {
        var weights = [Float](repeating: 0, count: KeyAlphabet.count)
        var end: Float = 0
        let range = hypothesisRange
        // Joint probability of the touches and all words that go on from a hypothesis.
        func mass(_ h: Hypothesis) -> Float { h.base - h.cost + sources[Int(h.source)].trie.logMass(below: h.node) }
        var best = -Float.infinity
        for i in range { best = max(best, mass(hypothesis(i))) }
        let expected = matchRange
        for i in expected { best = max(best, log(match(i).weight)) }
        // Only far-fetched readings are left: the prefix is unknown.
        guard best > -.infinity, count == 0 || bestCost(range) < literalCost + 9 else { return nil }
        for i in range {
            let h = hypothesis(i)
            guard mass(h) > best - 7 else { continue }
            let trie = sources[Int(h.source)].trie
            // Words the model has not seen here only get what backing off leaves them.
            let backoff = h.part < 0 ? unseenShare(Int(h.source)) : 0
            let scale = exp(h.base - h.cost - best + backoff)
            trie.forEachChild(of: h.node) { c, node in weights[Int(c)] += scale * exp(trie.logMass(below: node)) }
            guard count > 0 else { continue }
            trie.forEachTerminal(of: h.node) { entry in
                guard entry & PackFormat.modifierTerminal == 0 else { return }
                end += scale * exp(unigram(Int(h.source), Int32(bitPattern: entry & PackFormat.terminalIndex)))
            }
        }
        let scale = exp(-best)
        for i in expected {
            let m = match(i)
            if let c = code(of: m.word, at: count) { weights[Int(c)] += m.weight * scale } else { end += m.weight * scale }
        }
        let total = weights.reduce(0, +)
        guard count > 0 else { return LetterPrior(weights: weights) }
        if total <= 0, end > 0 {
            // Nothing goes on from here: every letter is equally unlikely, the space bar grows.
            return LetterPrior(weights: [Float](repeating: 1, count: KeyAlphabet.count), endProbability: 1)
        }
        return LetterPrior(weights: weights, endProbability: end / max(end + total, .leastNonzeroMagnitude))
    }

    private func bestCost(_ range: Range<Int>) -> Float {
        range.reduce(.infinity) { min($0, hypothesis($1).cost) }
    }

    private func unseenShare(_ source: Int) -> Float { sources[source].backoff }

    @inline(__always) private func unigram(_ source: Int, _ id: Int32) -> Float {
        sources[source].pack?._withUnsafeGuaranteedRef { $0.logProb(id) } ?? personalWords.logProb(id)
    }

    // MARK: Next words

    /// The most likely words after the context, best first. Only before the first letter.
    func expectedWords(limit: Int) -> [(source: Int, id: Int32, probability: Float)] {
        var top: [(source: Int, id: Int32, probability: Float)] = []
        for i in matchRange {
            let m = match(i)
            guard top.count < limit || m.probability > top[top.count - 1].probability else { continue }
            let source = Int(m.word >> 28), id = Int32(bitPattern: m.word & 0x0FFF_FFFF)
            guard !flags(source, id).contains(.unsuggested) else { continue }
            if top.count == limit { top.removeLast() }
            let at = top.firstIndex { $0.probability < m.probability } ?? top.count
            top.insert((source, id, m.probability), at: at)
        }
        return top
    }
}
