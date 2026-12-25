import Foundation

/// Finds the best words for one `GlideTables`: walks the tries of all packs, best branch first,
/// and drops a branch as soon as nothing below it can still make the list.
///
/// A word is explained by giving each of its letters a sample of the path, in order. For every
/// prefix the search keeps one row: the least cost with the last letter at sample t (the cost of
/// that letter's own key left out, because a last letter is judged differently).
struct GlideSearch: ~Copyable {
    struct Hit {
        var score: Float
        var id: Int32
        /// Index of the pack, or −1 for a personal word (`id` is its index).
        var source: Int32
    }

    private struct Node {
        var node: UInt32
        var row: Int32
        var code: UInt8, key: UInt8
        /// Different keys so far.
        var keys: UInt8
        var window: Row
        /// Best score a word below can reach.
        var bound: Float
    }

    private let g: GlideTables
    private let keep: Int
    private let window: Float
    private(set) var hits: [Hit] = []
    /// What a word has to beat.
    private(set) var threshold: Float = -.infinity
    /// Nodes the current walk may still visit.
    private var budget = 0

    private static let rowCount = 512, nodeCount = 1024
    private let rows: UnsafeMutablePointer<Float>
    private let nodes: UnsafeMutablePointer<Node>
    private var rowTop = 0, nodeTop = 0
    private let unsuggested: Float
    private let minKeys: Int

    init(_ g: GlideTables, keep: Int, minKeys: Int, parameters p: GlideDecoder.Parameters) {
        self.g = g; self.keep = keep; self.minKeys = minKeys
        window = p.window; unsuggested = p.unsuggestedPenalty
        rows = UnsafeMutableRawPointer.allocate(byteCount: Self.rowCount * g.stride * 4, alignment: 32).bindMemory(to: Float.self, capacity: Self.rowCount * g.stride)
        nodes = .allocate(capacity: Self.nodeCount)
        hits.reserveCapacity(keep + 1)
    }

    deinit { rows.deallocate(); nodes.deallocate() }

    // MARK: Precision

    /// Log-likelihood of a word that misses the path by `cost`. How precise this finger is isn't
    /// known; averaged over all it could be, the first deviations count in full and further ones
    /// less and less: a glide nothing fits well was a sloppy one.
    @inline(__always) private func likelihood(_ cost: Float) -> Float { -g.scale * log(max(0.1, 1 + cost / g.scale)) }

    /// The highest cost with at least this log-likelihood, below that of anything impossible.
    @inline(__always) private func cost(for likelihood: Float) -> Float { min(GlideTables.unreachable / 2, g.scale * (exp(-likelihood / g.scale) - 1)) }

    // MARK: Results

    private mutating func record(_ id: Int32, _ source: Int32, _ score: Float) {
        guard score > threshold else { return }
        for i in hits.indices where hits[i].id == id && hits[i].source == source { return }
        var i = hits.count
        while i > 0, hits[i - 1].score < score { i -= 1 }
        hits.insert(Hit(score: score, id: id, source: source), at: i)
        if hits.count > keep { hits.removeLast() }
        threshold = max(hits[0].score - window, hits.count == keep ? hits[keep - 1].score : -.infinity)
    }

    // MARK: Rows

    /// The part of a row that can still lead somewhere, in blocks of four samples, and the least
    /// cost of any word that goes on from it.
    private struct Row {
        var from = 0, to = -1
        var least = Float.infinity
        var isEmpty: Bool { to < 0 }
    }

    @inline(__always)
    private func blocks(_ p: UnsafePointer<Float>) -> UnsafePointer<SIMD4<Float>> {
        UnsafeRawPointer(p).assumingMemoryBound(to: SIMD4<Float>.self)
    }

    @inline(__always)
    private func note(_ total: SIMD4<Float>, block i: Int, slack: Float, _ r: inout Row) {
        let least = min(min(total.x, total.y), min(total.z, total.w))
        guard least <= slack else { return }
        if r.to < 0 { r.from = i }
        r.to = i
        r.least = min(r.least, least)
    }

    /// Row of a word that starts with `key`.
    @inline(__always)
    private func start(_ key: Int, into out: UnsafeMutablePointer<Float>, slack: Float) -> Row {
        let first = blocks(g.first + key * g.stride), rest = blocks(g.rest + key * g.stride)
        let out = UnsafeMutableRawPointer(out).assumingMemoryBound(to: SIMD4<Float>.self)
        var r = Row()
        for i in 0..<(g.stride / 4) {
            out[i] = first[i]
            note(first[i] + rest[i], block: i, slack: slack, &r)
        }
        return r
    }

    /// Row of a word that goes on from key `a` to key `b`: the least cost up to every sample is a
    /// running minimum over the samples `a` may have had.
    @inline(__always)
    private func advance(_ row: UnsafePointer<Float>, _ window: Row, a: Int, b: Int, into out: UnsafeMutablePointer<Float>, slack: Float) -> Row {
        let own = blocks(g.key + a * g.stride), step = blocks(g.step(a, b)), rest = blocks(g.rest + b * g.stride), row = blocks(row)
        let out = UnsafeMutableRawPointer(out).assumingMemoryBound(to: SIMD4<Float>.self)
        let none = Float.infinity, restFrom = g.restFrom + b * g.stride / 4
        var carry = none
        var r = Row()
        var i = window.from
        let end = min(g.stride, g.nearTo[b] + 4) / 4, near = min(g.nearFrom[b] / 4, window.to + 1)
        while i < near {
            let v = row[i] + own[i] - step[i]
            carry = min(carry, min(min(v.x, v.y), min(v.z, v.w)))
            i += 1
        }
        while i < end {
            var run = SIMD4<Float>(repeating: carry)
            if i <= window.to {
                let v = row[i] + own[i] - step[i]
                let u = lesser(v, SIMD4(none, v.x, v.y, v.z))
                run = lesser(run, lesser(u, SIMD4(none, none, u.x, u.y)))
                carry = run.w
            } else if carry + step[i].x + restFrom[i] > slack { break }
            let v = run + step[i]
            out[i] = v
            note(v + rest[i], block: i, slack: slack, &r)
            i += 1
        }
        return r
    }

    /// Least cost of a prefix, its last key included.
    @inline(__always)
    private func leave(_ row: UnsafePointer<Float>, _ window: Row, a: Int) -> Float {
        let own = blocks(g.key + a * g.stride), row = blocks(row)
        var least = SIMD4<Float>(repeating: .infinity)
        for i in window.from...window.to { least = lesser(least, row[i] + own[i]) }
        return min(min(least.x, least.y), min(least.z, least.w))
    }

    /// Cost of a word that ends with `key`.
    @inline(__always)
    private func finish(_ row: UnsafePointer<Float>, _ window: Row, key: Int) -> Float {
        let last = blocks(g.last + key * g.stride), row = blocks(row)
        var least = SIMD4<Float>(repeating: .infinity)
        for i in window.from...window.to { least = lesser(least, row[i] + last[i]) }
        return min(min(least.x, least.y), min(least.z, least.w))
    }

    // MARK: Trie

    /// Every word of the pack that is no likelier in this context than on its own, and those
    /// likelier ones that come along the way; at most `nodes` steps, the most promising first.
    mutating func walk(_ pack: LanguagePack, _ context: GlideContext, source: Int32, nodes: Int) {
        rowTop = 0; nodeTop = 0; budget = nodes
        let base = context.weight + context.model.backoff
        let count = nodeTop
        pack.forEachChild(of: LanguagePack.root) { code, node in
            guard g.startMask & (1 << UInt32(code)) != 0 else { return }
            let key = Int(g.rowOfCode[Int(code)]), out = rows + rowTop * g.stride
            let bound = base + pack.bestLogProb(below: node)
            let r = start(key, into: out, slack: cost(for: threshold - bound))
            guard !r.isEmpty else { return }
            push(Node(node: node, row: Int32(rowTop), code: code, key: UInt8(key), keys: 1, window: r, bound: bound + likelihood(r.least)), above: count)
            rowTop += 1
        }
        visit(from: count, pack, context, source: source, base: base)
    }

    @inline(__always)
    private mutating func push(_ n: Node, above floor: Int) {
        var i = nodeTop
        while i > floor, nodes[i - 1].bound < n.bound { nodes[i] = nodes[i - 1]; i -= 1 }
        nodes[i] = n
        nodeTop += 1
    }

    private mutating func visit(from floor: Int, _ pack: LanguagePack, _ context: GlideContext, source: Int32, base: Float) {
        let end = nodeTop, rowFloor = rowTop
        for i in floor..<end {
            let n = nodes[i]
            guard n.bound > threshold, budget > 0 else { break }
            budget -= 1
            let row = rows + Int(n.row) * g.stride, a = Int(n.key)

            if n.keys >= minKeys, g.endMask & (1 << UInt32(n.code)) != 0, pack.hasTerminals(n.node) {
                let cost = finish(row, n.window, key: a), fit = likelihood(cost)
                if cost < GlideTables.unreachable / 2, context.weight + fit > threshold {
                    pack.forEachTerminal(of: n.node) {
                        if case .word(let id, alias: false) = $0 {
                            var score = context.logProb(id, pack) + fit
                            if pack.flags(id).contains(.unsuggested) { score -= unsuggested }
                            record(id, source, score)
                        }
                    }
                }
            }

            guard nodeTop + 29 < Self.nodeCount, rowTop + 29 < Self.rowCount else { continue }
            let children = nodeTop
            // What the word costs up to its next letter at the least.
            let soFar = leave(row, n.window, a: a)
            var mask = pack.nodeMask[Int(n.node)]
            let reachable = g.maskFrom[min(g.n - 1, n.window.from * 4)]
            var child = pack.nodeChild[Int(n.node)]
            while mask != 0 {
                let code = UInt8(truncatingIfNeeded: mask.trailingZeroBitCount), node = child
                mask &= mask &- 1
                child &+= 1
                guard reachable & (1 << UInt32(code)) != 0 else { continue }
                let bound = base + pack.bestLogProb(below: node)
                let slack = cost(for: threshold - bound)
                guard n.window.least < slack else { continue }
                if code == n.code {
                    // A double letter: the finger stays where it is.
                    push(Node(node: node, row: n.row, code: code, key: n.key, keys: n.keys, window: n.window, bound: bound + likelihood(n.window.least)), above: children)
                    continue
                }
                let b = Int(g.rowOfCode[Int(code)])
                guard soFar + g.restFrom[b * g.stride / 4 + n.window.from] < slack else { continue }
                let r = advance(row, n.window, a: a, b: b, into: rows + rowTop * g.stride, slack: slack)
                guard !r.isEmpty else { continue }
                push(Node(node: node, row: Int32(rowTop), code: code, key: UInt8(b), keys: n.keys + 1, window: r, bound: bound + likelihood(r.least)), above: children)
                rowTop += 1
            }
            if nodeTop > children { visit(from: children, pack, context, source: source, base: base) }
            nodeTop = children
            rowTop = rowFloor
        }
    }

    // MARK: Single words

    /// Cost of one word, nil once it can't stay under `slack`.
    private func cost(_ codes: UnsafeBufferPointer<UInt8>, slack: Float) -> Float? {
        guard let head = codes.first, let tail = codes.last,
              g.startMask & (1 << UInt32(head)) != 0, g.endMask & (1 << UInt32(tail)) != 0 else { return nil }
        for c in codes where g.codeMask & (1 << UInt32(c)) == 0 { return nil }
        var key = Int(g.rowOfCode[Int(head)]), code = head, keys = 1
        var row = rows + (Self.rowCount - 1) * g.stride, spare = rows + (Self.rowCount - 2) * g.stride
        var r = start(key, into: row, slack: slack)
        for c in codes where c != code {
            guard !r.isEmpty else { return nil }
            let b = Int(g.rowOfCode[Int(c)])
            r = advance(row, r, a: key, b: b, into: spare, slack: slack)
            swap(&row, &spare)
            key = b; code = c; keys += 1
        }
        guard !r.isEmpty, keys >= minKeys else { return nil }
        let v = finish(row, r, key: key)
        return v <= slack ? v : nil
    }

    /// Words the context makes likelier than they are on their own: the walk may have cut them off.
    mutating func followers(_ pack: LanguagePack, _ context: GlideContext, source: Int32) {
        let best = context.weight + likelihood(g.best)
        pack.forEachSuccessor(in: context.model) { id, logProb in
            guard best + logProb > threshold, id >= ReservedWord.firstWord,
                  let cost = cost(pack.letterCodes(id), slack: cost(for: threshold - context.weight - logProb)) else { return }
            var score = context.logProb(id, pack) + likelihood(cost)
            if pack.flags(id).contains(.unsuggested) { score -= unsuggested }
            record(id, source, score)
        }
    }

    mutating func personal(_ words: [GlideWord]) {
        let best = likelihood(g.best)
        for (i, w) in words.enumerated() where w.logProb + best > threshold {
            w.codes.withUnsafeBufferPointer {
                if let cost = cost($0, slack: cost(for: threshold - w.logProb)) { record(Int32(i), -1, w.logProb + likelihood(cost)) }
            }
        }
    }
}

/// The words before the one being glided, looked up once per pack.
struct GlideContext {
    let model: ModelContext
    /// Log-probability of the language itself.
    let weight: Float
    init(_ pack: LanguagePack, _ context: TypingContext, weight: Float) {
        model = pack.context(after: context)
        self.weight = weight
    }

    @inline(__always) func logProb(_ id: Int32, _ pack: LanguagePack) -> Float { weight + pack.logProb(id, in: model) }
}
