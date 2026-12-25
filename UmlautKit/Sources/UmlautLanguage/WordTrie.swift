import Foundation
import UmlautLayout

/// The arrays of a trie as `PackFormat` lays them out. The pack's trie is one of these over
/// mapped memory, the personal words' one over memory that grows.
struct TrieView {
    let mask: UnsafePointer<UInt32>
    let child: UnsafePointer<UInt32>
    let terminal: UnsafePointer<UInt32>
    let best: UnsafePointer<UInt8>
    let mass: UnsafePointer<UInt8>
    let terminals: UnsafePointer<UInt32>

    static let root: UInt32 = 0

    @inline(__always) func child(of node: UInt32, code: UInt8) -> UInt32? {
        let bits = mask[Int(node)], bit = UInt32(1) << UInt32(code)
        guard bits & bit != 0 else { return nil }
        return child[Int(node)] &+ UInt32((bits & (bit &- 1)).nonzeroBitCount)
    }

    /// Calls `body` with the children whose codes are in `wanted`.
    @inline(__always) func forEachChild(of node: UInt32, in wanted: UInt32 = .max, _ body: (UInt8, UInt32) -> Void) {
        let all = mask[Int(node)], first = child[Int(node)]
        var bits = all & wanted
        while bits != 0 {
            let code = bits.trailingZeroBitCount
            body(UInt8(truncatingIfNeeded: code), first &+ UInt32((all & ((1 << UInt32(code)) &- 1)).nonzeroBitCount))
            bits &= bits &- 1
        }
    }

    /// Calls `body` with every raw terminal entry of a node.
    @inline(__always) func forEachTerminal(of node: UInt32, _ body: (UInt32) -> Void) {
        var i = Int(terminal[Int(node)])
        while i != 0 {
            let entry = terminals[i - 1]
            body(entry)
            i = entry & PackFormat.lastTerminal != 0 ? 0 : i + 1
        }
    }

    @inline(__always) func bestLogProb(below node: UInt32) -> Float { PackFormat.dequantize(best[Int(node)]) }
    @inline(__always) func logMass(below node: UInt32) -> Float { PackFormat.dequantize(mass[Int(node)]) }
}

extension LanguagePack {
    var trie: TrieView {
        TrieView(mask: nodeMask, child: nodeChild, terminal: nodeTerminal, best: nodeBest, mass: nodeMass, terminals: terminals)
    }
}

/// A trie that takes words one at a time, a few microseconds each. A node's children must lie
/// next to each other, so a new child moves its siblings to the end; the hole stays until the
/// trie is built afresh. Not thread-safe.
final class WordTrie {

    private(set) var words: [String] = []
    private var logProbs: [Float] = []
    private var codeStart: [Int] = [0]
    private var codes: [UInt8] = []

    private var mask: UnsafeMutablePointer<UInt32>
    private var child: UnsafeMutablePointer<UInt32>
    private var terminal: UnsafeMutablePointer<UInt32>
    private var best: UnsafeMutablePointer<UInt8>
    private var mass: UnsafeMutablePointer<UInt8>
    /// Summed probability of the words below a node; `mass` is its rounded logarithm.
    private var sum: UnsafeMutablePointer<Float>
    private var nodeCount = 1
    private var nodeCapacity = 1024
    private var terminals: UnsafeMutablePointer<UInt32>
    private var terminalCount = 0
    private var terminalCapacity = 256

    init() {
        mask = .allocate(capacity: nodeCapacity); child = .allocate(capacity: nodeCapacity); terminal = .allocate(capacity: nodeCapacity)
        best = .allocate(capacity: nodeCapacity); mass = .allocate(capacity: nodeCapacity); sum = .allocate(capacity: nodeCapacity)
        terminals = .allocate(capacity: terminalCapacity)
        clear(0)
    }

    deinit {
        mask.deallocate(); child.deallocate(); terminal.deallocate()
        best.deallocate(); mass.deallocate(); sum.deallocate(); terminals.deallocate()
    }

    var view: TrieView { TrieView(mask: mask, child: child, terminal: terminal, best: best, mass: mass, terminals: terminals) }

    @inline(__always) func logProb(_ id: Int32) -> Float { logProbs[Int(id)] }

    private func letterCodes(_ id: Int32) -> ArraySlice<UInt8> { codes[codeStart[Int(id)]..<codeStart[Int(id) + 1]] }

    @inline(__always) func letterCode(_ id: Int32, at position: Int) -> UInt8? {
        let i = codeStart[Int(id)] + position
        return i < codeStart[Int(id) + 1] ? codes[i] : nil
    }

    /// Returns the word's id, its position in `words`.
    @discardableResult
    func insert(_ word: String, codes wordCodes: [UInt8], logProb: Float) -> Int32 {
        let id = Int32(words.count)
        words.append(word)
        logProbs.append(logProb)
        codes += wordCodes
        codeStart.append(codes.count)
        guard !wordCodes.isEmpty else { return id }
        insert(wordCodes, entry: UInt32(id), logProb: logProb, counts: true)
        if word.contains("ß") {
            insert(KeyAlphabet.codes(word.replacingOccurrences(of: "ß", with: "ss")), entry: UInt32(id) | PackFormat.aliasTerminal, logProb: logProb, counts: false)
        }
        return id
    }

    func update(_ id: Int32, logProb: Float) {
        let change = exp(logProb) - exp(logProbs[Int(id)])
        logProbs[Int(id)] = logProb
        var node = TrieView.root
        raise(node, by: change, best: logProb)
        for c in letterCodes(id) {
            guard let next = view.child(of: node, code: c) else { return }
            node = next
            raise(node, by: change, best: logProb)
        }
    }

    private func insert(_ word: [UInt8], entry: UInt32, logProb: Float, counts: Bool) {
        let weight = counts ? exp(logProb) : 0
        var node = TrieView.root
        raise(node, by: weight, best: logProb)
        for c in word {
            node = view.child(of: node, code: c) ?? addChild(c, to: node)
            raise(node, by: weight, best: logProb)
        }
        addTerminal(entry, to: node)
    }

    private func raise(_ node: UInt32, by weight: Float, best logProb: Float) {
        let i = Int(node)
        sum[i] = max(sum[i] + weight, 1e-11)
        mass[i] = PackFormat.quantize(log(sum[i]))
        best[i] = min(best[i], PackFormat.quantize(logProb))
    }

    private func clear(_ i: Int) {
        mask[i] = 0; child[i] = 0; terminal[i] = 0; best[i] = 254; mass[i] = 254; sum[i] = 0
    }

    private func addChild(_ code: UInt8, to node: UInt32) -> UInt32 {
        let parent = Int(node), bits = mask[parent], count = bits.nonzeroBitCount
        reserveNodes(nodeCount + count + 1)
        let old = Int(child[parent]), new = nodeCount
        let position = (bits & ((1 << UInt32(code)) &- 1)).nonzeroBitCount
        for i in 0..<count {
            let from = old + i, to = new + i + (i < position ? 0 : 1)
            mask[to] = mask[from]; child[to] = child[from]; terminal[to] = terminal[from]
            best[to] = best[from]; mass[to] = mass[from]; sum[to] = sum[from]
        }
        clear(new + position)
        nodeCount += count + 1
        child[parent] = UInt32(new)
        mask[parent] = bits | 1 << UInt32(code)
        return UInt32(new + position)
    }

    private func addTerminal(_ entry: UInt32, to node: UInt32) {
        var list: [UInt32] = []
        view.forEachTerminal(of: node) { list.append($0 & ~PackFormat.lastTerminal) }
        list.append(entry | PackFormat.lastTerminal)
        if terminalCount + list.count > terminalCapacity {
            let capacity = 2 * (terminalCount + list.count)
            terminals = Self.grown(terminals, count: terminalCount, to: capacity)
            terminalCapacity = capacity
        }
        terminal[Int(node)] = UInt32(terminalCount) + 1
        for e in list { terminals[terminalCount] = e; terminalCount += 1 }
    }

    private func reserveNodes(_ count: Int) {
        guard count > nodeCapacity else { return }
        nodeCapacity = 2 * count
        mask = Self.grown(mask, count: nodeCount, to: nodeCapacity)
        child = Self.grown(child, count: nodeCount, to: nodeCapacity)
        terminal = Self.grown(terminal, count: nodeCount, to: nodeCapacity)
        best = Self.grown(best, count: nodeCount, to: nodeCapacity)
        mass = Self.grown(mass, count: nodeCount, to: nodeCapacity)
        sum = Self.grown(sum, count: nodeCount, to: nodeCapacity)
    }

    private static func grown<T: BitwiseCopyable>(_ old: UnsafeMutablePointer<T>, count: Int, to capacity: Int) -> UnsafeMutablePointer<T> {
        let new = UnsafeMutablePointer<T>.allocate(capacity: capacity)
        new.initialize(from: old, count: count)
        old.deallocate()
        return new
    }
}
