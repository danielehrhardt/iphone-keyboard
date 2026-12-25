import Foundation

/// Finds the best words for one `GlideTables`: walks the tries of all packs, best branch first,
/// and drops a branch as soon as nothing below it can still make the list.
///
/// A word is explained by giving each of its letters a sample of the path, in order. For every
/// prefix the search keeps one row: the least cost with the last letter at sample t (the cost of
/// that letter's own key left out, because a last letter is judged differently).
///
/// Two things aren't in the trie as such: compounds nobody listed, whose parts are looked up one
/// after the other, and ä, ö and ü glided over a, o and u, as people do who grew up without the keys.
struct GlideSearch: ~Copyable {
    struct Hit {
        var score: Float
        var id: Int32
        /// Index of the pack, or −1 for a personal word (`id` is its index).
        var source: Int32
        /// Of a compound: index of the part before `id`, else −1.
        var part: Int32 = -1
    }

    /// First part of a compound.
    struct Part { var previous: Int32, modifier: Int32 }

    private struct Node {
        var node: UInt32
        var row: Int32
        var code: UInt8, key: UInt8
        /// Different keys so far.
        var keys: UInt8
        var window: Row
        /// Best score a word below can reach.
        var bound: Float
        /// What the parts before it and umlauts on other keys cost.
        var extra: Float = 0
        var part: Int32 = -1
    }

    private let g: GlideTables
    private let keep: Int
    private let window: Float
    private(set) var hits: [Hit] = []
    private(set) var parts: [Part] = []
    /// What a word has to beat.
    private(set) var threshold: Float = -.infinity
    private(set) var floor: Float = -.infinity
    /// Nodes the current walk may still visit.
    private var budget = 0

    private static let rowCount = 512, nodeCount = 1024
    private let rows: UnsafeMutablePointer<Float>
    private let nodes: UnsafeMutablePointer<Node>
    private var rowTop = 0, nodeTop = 0
    /// Where a word may go on as a compound, at most `jointCount` of them, and their rows.
    private var joints: [Node] = []
    private let jointRows: UnsafeMutablePointer<Float>
    private static let jointCount = 48
    /// Compounds are wanted from this walk, and what follows the first part at best.
    private var joins = false
    private var bestEnding = -Float.infinity
    private let unsuggested: Float
    private let firstGap: Float, gapStep: Float, lastGap: Float, lastResort: Int
    private let baseKey: Float
    private let compoundJoint: Float
    private let minKeys: Int

    init(_ g: GlideTables, keep: Int, minKeys: Int, parameters p: GlideDecoder.Parameters) {
        self.g = g; self.keep = keep; self.minKeys = minKeys
        window = p.window; unsuggested = p.unsuggestedPenalty; baseKey = p.baseKey; compoundJoint = p.compoundJoint
        firstGap = p.firstGap; gapStep = p.gapStep; lastGap = p.lastGap; lastResort = p.lastResort
        rows = UnsafeMutableRawPointer.allocate(byteCount: Self.rowCount * g.stride * 4, alignment: 32).bindMemory(to: Float.self, capacity: Self.rowCount * g.stride)
        nodes = .allocate(capacity: Self.nodeCount)
        jointRows = UnsafeMutableRawPointer.allocate(byteCount: Self.jointCount * g.stride * 4, alignment: 32).bindMemory(to: Float.self, capacity: Self.jointCount * g.stride)
        hits.reserveCapacity(keep + 1)
    }

    deinit { rows.deallocate(); nodes.deallocate(); jointRows.deallocate() }

    // MARK: Precision

    /// Log-likelihood of a word that misses the path by `cost`. How precise this finger is isn't
    /// known; averaged over all it could be, the first deviations count in full and further ones
    /// less and less: a glide nothing fits well was a sloppy one.
    @inline(__always) private func likelihood(_ cost: Float) -> Float { -g.scale * log(max(0.1, 1 + cost / g.scale)) }

    /// The highest cost with at least this log-likelihood, below that of anything impossible.
    @inline(__always) private func cost(for likelihood: Float) -> Float { min(GlideTables.unreachable / 2, g.scale * (exp(-likelihood / g.scale) - 1)) }

    // MARK: Results

    private mutating func record(_ id: Int32, _ source: Int32, _ score: Float, part: Int32 = -1) {
        guard score > threshold else { return }
        if let i = hits.firstIndex(where: { $0.id == id && $0.source == source && isSame($0.part, part) }) {
            guard score > hits[i].score else { return }
            hits.remove(at: i)
        }
        var i = hits.count
        while i > 0, hits[i - 1].score < score { i -= 1 }
        hits.insert(Hit(score: score, id: id, source: source, part: part), at: i)
        if hits.count > keep { hits.removeLast() }
        threshold = max(floor, hits[0].score - window, hits.count == keep ? hits[keep - 1].score : -.infinity)
    }

    /// Every walk numbers the parts it comes by anew.
    private func isSame(_ a: Int32, _ b: Int32) -> Bool {
        var a = a, b = b
        while a != b {
            guard a >= 0, b >= 0, parts[Int(a)].modifier == parts[Int(b)].modifier else { return false }
            a = parts[Int(a)].previous; b = parts[Int(b)].previous
        }
        return true
    }

    /// From now on only words that score better than this count.
    private mutating func lower(to bar: Float) {
        floor = bar
        threshold = max(bar, hits.first.map { $0.score - window } ?? -.infinity)
    }

    /// A word of the pack, compounds put together as nouns.
    func text(_ hit: Hit, in pack: LanguagePack) -> String {
        guard hit.part >= 0 else { return pack.word(hit.id) }
        var text = pack.word(hit.id).lowercased(), part = hit.part
        while part >= 0 {
            text = pack.modifier(Int(parts[Int(part)].modifier)) + text
            part = parts[Int(part)].previous
        }
        return text.prefix(1).uppercased() + text.dropFirst()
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

    // MARK: Search

    /// Fills `hits` from all packs and the user's own words.
    ///
    /// How well the right word fits isn't known beforehand, and a bar that is too low costs a walk
    /// through half the dictionary. So the bar starts high and comes down until something passes.
    mutating func run(_ packs: [LanguagePack], _ contexts: [GlideContext], personal: [GlideWord], compounds: Bool, nodes: Int) {
        // Not even the likeliest word on a perfect path does better.
        let top = (contexts.map(\.weight).max() ?? 0) + likelihood(g.best)
        budget = nodes
        for gap in stride(from: firstGap, to: lastGap, by: gapStep) where hits.isEmpty && budget > 0 {
            lower(to: top - gap)
            walk(packs, contexts, compounds)
        }
        if hits.isEmpty {
            // A scribble. Whatever a short look finds first is better than nothing.
            budget = lastResort
            lower(to: -.infinity)
            walk(packs, contexts, compounds)
        }
        let isDone = hits.isEmpty || hits[0].score - window >= floor
        if !isDone { lower(to: hits[0].score - window) }
        for i in packs.indices { followers(packs[i], contexts[i], source: Int32(i)) }
        self.personal(personal)
        // The runners-up were below the bar still.
        if !isDone, budget > 0 { walk(packs, contexts, compounds) }
    }

    private mutating func walk(_ packs: [LanguagePack], _ contexts: [GlideContext], _ compounds: Bool) {
        // A language that has nothing for the path searches long; that must cost neither the others
        // their turn nor the next look everything.
        let share = budget / (packs.count + 1)
        var left = budget
        for i in packs.indices {
            budget = share
            walk(packs[i], contexts[i], source: Int32(i), compounds: compounds)
            left -= share - budget
        }
        budget = left
    }

    // MARK: Trie

    /// Every word of the pack that is no likelier in this context than on its own, and those
    /// likelier ones that come along the way, the most promising first.
    private mutating func walk(_ pack: LanguagePack, _ context: GlideContext, source: Int32, compounds wanted: Bool) {
        rowTop = 0; nodeTop = 0
        joints.removeAll(keepingCapacity: true)
        joins = wanted && pack.modifierCount > 0
        bestEnding = joins ? pack.bestHead(below: LanguagePack.root) - compoundJoint : -.infinity
        let base = context.weight + context.backoff
        pack.forEachChild(of: LanguagePack.root) { code, node in
            let bound = base + max(pack.bestLogProb(below: node), pack.bestModifier(below: node) + bestEnding)
            begin(code, node, key: g.startMask & (1 << UInt32(code)) != 0 ? g.rowOfCode[Int(code)] : -1, bound: bound, extra: 0)
            let other = g.rowOfBase[Int(code)]
            if other >= 0, g.startMask & g.bitOfRow(other) != 0 { begin(code, node, key: other, bound: bound, extra: -baseKey) }
        }
        visit(from: 0, pack, context, source: source, base: base)
        if joins { compounds(pack, context, source: source, base: base) }
    }

    private mutating func begin(_ code: UInt8, _ node: UInt32, key: Int8, bound: Float, extra: Float) {
        guard key >= 0 else { return }
        let r = start(Int(key), into: rows + rowTop * g.stride, slack: cost(for: threshold - bound - extra))
        guard !r.isEmpty else { return }
        push(Node(node: node, row: Int32(rowTop), code: code, key: UInt8(key), keys: 1, window: r, bound: bound + extra + likelihood(r.least), extra: extra), above: 0)
        rowTop += 1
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

            var modifier: Int32 = -1
            if pack.hasTerminals(n.node) {
                var fit = -Float.infinity
                if n.keys >= minKeys, g.endMask & g.bitOfRow(Int8(n.key)) != 0 {
                    let cost = finish(rows + Int(n.row) * g.stride, n.window, key: Int(n.key))
                    if cost < GlideTables.unreachable / 2 { fit = likelihood(cost) + n.extra }
                }
                let isWorthIt = context.weight + fit > threshold
                if isWorthIt || joins {
                    pack.forEachTerminal(of: n.node) {
                        switch $0 {
                        case .word(let id, alias: false) where isWorthIt:
                            let flags = pack.flags(id)
                            if n.part < 0 {
                                record(id, source, context.logProb(id, pack) + fit - (flags.contains(.unsuggested) ? unsuggested : 0))
                            } else if flags.contains(.compoundHead), !flags.contains(.unsuggested) {
                                record(id, source, base + pack.logProb(id) + fit, part: n.part)
                            }
                        // ß lies on the s key: "Reis" and "reiß" end here together.
                        case .modifier(let index) where modifier < 0 || pack.modifierProb[index] > pack.modifierProb[Int(modifier)]:
                            modifier = Int32(index)
                        default: break
                        }
                    }
                }
            }
            if joins, modifier >= 0 { join(n, modifier, pack, base: base) }

            let children = nodeTop
            expand(n, from: rows + Int(n.row) * g.stride, into: n.node, pack, base: base, above: children)
            if nodeTop > children { visit(from: children, pack, context, source: source, base: base) }
            nodeTop = children
            rowTop = rowFloor
        }
    }

    /// Three parts are the most a compound has.
    @inline(__always) private func mayGoOn(_ n: Node) -> Bool { n.part < 0 || parts[Int(n.part)].previous < 0 }

    /// Notes that `n` may be the first part of a compound, or the second one.
    private mutating func join(_ n: Node, _ modifier: Int32, _ pack: LanguagePack, base: Float) {
        guard mayGoOn(n) else { return }
        var joint = n
        joint.extra += pack.modifierProb[Int(modifier)] - compoundJoint
        joint.bound = base + n.extra + pack.modifierProb[Int(modifier)] + bestEnding + likelihood(n.window.least)
        guard joint.bound > threshold else { return }
        var slot = joints.count
        if slot == Self.jointCount {
            slot = joints.indices.min { joints[$0].bound < joints[$1].bound }!
            guard joints[slot].bound < joint.bound else { return }
        } else {
            joints.append(joint)
        }
        parts.append(Part(previous: n.part, modifier: modifier))
        joint.part = Int32(parts.count - 1); joint.row = Int32(slot)
        joints[slot] = joint
        (jointRows + slot * g.stride).update(from: rows + Int(n.row) * g.stride, count: g.stride)
    }

    /// Compounds of the parts the walk came by, once it is known what they have to beat.
    private mutating func compounds(_ pack: LanguagePack, _ context: GlideContext, source: Int32, base: Float) {
        while budget > 0, let i = joints.indices.max(by: { joints[$0].bound < joints[$1].bound }), joints[i].bound > threshold {
            var joint = joints[i]
            joints[i].bound = -.infinity
            // A longer first part may take its place while its heads are tried.
            rows.update(from: jointRows + Int(joint.row) * g.stride, count: g.stride)
            joint.row = 0
            rowTop = 1; nodeTop = 0
            expand(joint, from: rows, into: LanguagePack.root, pack, base: base, above: 0)
            visit(from: 0, pack, context, source: source, base: base)
        }
    }

    /// Everything that may follow `n`: the children of `parent`, which is its own node, or the root
    /// once it was the first part of a compound.
    @inline(__always)
    private mutating func expand(_ n: Node, from row: UnsafePointer<Float>, into parent: UInt32, _ pack: LanguagePack, base: Float, above children: Int) {
        guard nodeTop + 32 < Self.nodeCount, rowTop + 32 < Self.rowCount else { return }
        // What the word costs up to its next letter at the least.
        let soFar = leave(row, n.window, a: Int(n.key))
        let reachable = g.maskFrom[min(g.n - 1, n.window.from * 4)], worthwhile = reachable | g.umlautsOnBase
        let start = base + n.extra, mayJoin = joins && mayGoOn(n)
        var mask = pack.nodeMask[Int(parent)], child = pack.nodeChild[Int(parent)]
        while mask != 0 {
            let code = UInt8(truncatingIfNeeded: mask.trailingZeroBitCount), bit = mask & (0 &- mask), node = child
            mask &= mask &- 1
            child &+= 1
            guard worthwhile & bit != 0 else { continue }
            var best = n.part < 0 ? pack.bestLogProb(below: node) : pack.bestHead(below: node)
            if mayJoin { best = max(best, pack.bestModifier(below: node) + bestEnding) }
            let bound = start + best
            guard bound > -.infinity else { continue }
            if reachable & bit != 0 {
                follow(n, row, soFar, code, node, key: g.rowOfCode[Int(code)], bound: bound, extra: n.extra, above: children)
            }
            if g.umlautsOnBase & bit != 0, case let other = g.rowOfBase[Int(code)], reachable & g.bitOfRow(other) != 0 {
                follow(n, row, soFar, code, node, key: other, bound: bound - baseKey, extra: n.extra - baseKey, above: children)
            }
        }
    }

    @inline(__always)
    private mutating func follow(_ n: Node, _ row: UnsafePointer<Float>, _ soFar: Float, _ code: UInt8, _ node: UInt32, key: Int8,
                                 bound: Float, extra: Float, above children: Int) {
        let slack = cost(for: threshold - bound), b = Int(key)
        guard n.window.least < slack else { return }
        var next = Node(node: node, row: n.row, code: code, key: UInt8(key), keys: n.keys, window: n.window, bound: bound, extra: extra, part: n.part)
        // A double letter: the finger stays where it is.
        if key != Int8(n.key) {
            guard soFar + g.restFrom[b * g.stride / 4 + n.window.from] < slack else { return }
            next.window = advance(row, n.window, a: Int(n.key), b: b, into: rows + rowTop * g.stride, slack: slack)
            guard !next.window.isEmpty else { return }
            next.row = Int32(rowTop); next.keys += 1
            rowTop += 1
        }
        next.bound += likelihood(next.window.least)
        push(next, above: children)
    }

    // MARK: Single words

    /// Log-likelihood of one word, umlauts on their own keys or all on those of their base letters;
    /// nil when it isn't above `least`.
    private func fit(_ codes: UnsafeBufferPointer<UInt8>, least: Float) -> Float? {
        var best: Float?
        if let own = cost(codes, slack: cost(for: least), onBaseKeys: false) { best = likelihood(own) }
        guard g.umlautsOnBase != 0 else { return best }
        var umlauts = 0
        for c in codes where g.umlautsOnBase & (1 << UInt32(c)) != 0 { umlauts += 1 }
        guard umlauts > 0 else { return best }
        let extra = baseKey * Float(umlauts)
        if let other = cost(codes, slack: cost(for: least + extra), onBaseKeys: true) { best = max(best ?? -.infinity, likelihood(other) - extra) }
        return best
    }

    /// Cost of one word, nil once it can't stay under `slack`.
    private func cost(_ codes: UnsafeBufferPointer<UInt8>, slack: Float, onBaseKeys: Bool) -> Float? {
        guard let first = codes.first, let last = codes.last else { return nil }
        let head = g.row(of: first, onBaseKeys), tail = g.row(of: last, onBaseKeys)
        guard head >= 0, tail >= 0, g.startMask & g.bitOfRow(head) != 0, g.endMask & g.bitOfRow(tail) != 0 else { return nil }
        for c in codes where g.row(of: c, onBaseKeys) < 0 { return nil }
        var key = Int(head), keys = 1
        var current = rows + (Self.rowCount - 1) * g.stride, spare = rows + (Self.rowCount - 2) * g.stride
        var r = start(key, into: current, slack: slack)
        for c in codes {
            let b = Int(g.row(of: c, onBaseKeys))
            guard b != key else { continue }
            guard !r.isEmpty else { return nil }
            r = advance(current, r, a: key, b: b, into: spare, slack: slack)
            swap(&current, &spare)
            key = b; keys += 1
        }
        guard !r.isEmpty, keys >= minKeys else { return nil }
        let v = finish(current, r, key: key)
        return v <= slack ? v : nil
    }

    /// Words the context makes likelier than they are on their own: the walk may have cut them off.
    private mutating func followers(_ pack: LanguagePack, _ context: GlideContext, source: Int32) {
        let best = context.weight + likelihood(g.best)
        for model in [context.model, context.other?.context].compactMap({ $0 }) {
            pack.forEachSuccessor(in: model) { id, logProb in
                guard best + logProb > threshold, id >= ReservedWord.firstWord,
                      let fit = fit(pack.letterCodes(id), least: threshold - context.weight - logProb) else { return }
                var score = context.logProb(id, pack) + fit
                if pack.flags(id).contains(.unsuggested) { score -= unsuggested }
                record(id, source, score)
            }
        }
    }

    private mutating func personal(_ words: [GlideWord]) {
        let best = likelihood(g.best)
        for (i, w) in words.enumerated() where w.logProb + best > threshold {
            w.codes.withUnsafeBufferPointer {
                if let fit = fit($0, least: threshold - w.logProb) { record(Int32(i), -1, w.logProb + fit) }
            }
        }
    }
}

/// The words before the one being glided, looked up once per pack.
struct GlideContext {
    let model: ModelContext
    let other: TapDecoder.Alternative?
    /// What a word that was never seen here loses against its own frequency.
    let backoff: Float
    /// Log-probability of the language itself.
    let weight: Float

    init(_ pack: LanguagePack, _ context: TypingContext, weight: Float) {
        model = pack.context(after: context)
        other = pack.otherCasing(in: context)
        backoff = Self.mix(model.backoff, other?.context.backoff ?? 0, other?.share ?? 0)
        self.weight = weight
    }

    @inline(__always) func logProb(_ id: Int32, _ pack: LanguagePack) -> Float {
        guard let other else { return weight + pack.logProb(id, in: model) }
        return weight + Self.mix(pack.logProb(id, in: model), pack.logProb(id, in: other.context), other.share)
    }

    private static func mix(_ a: Float, _ b: Float, _ share: Float) -> Float { share == 0 ? a : log((1 - share) * exp(a) + share * exp(b)) }
}
