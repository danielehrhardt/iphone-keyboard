import Foundation
import UmlautLayout

/// The read side of a language pack (see `PackFormat`). Immutable and lock-free: any number of
/// threads may query it.
public final class LanguagePack: @unchecked Sendable {

    public let language: KeyboardLanguage
    public let wordCount: Int
    public let nodeCount: Int
    public let bigramCount: Int
    public let trigramCount: Int
    public let modifierCount: Int

    private let storage: Data
    private let wordOffsets: UnsafePointer<UInt32>
    private let wordBytes: UnsafePointer<UInt8>
    private let wordFlags: UnsafePointer<UInt8>
    let unigramProb: UnsafePointer<Float>
    let unigramBackoff: UnsafePointer<Float>
    let bigramStart: UnsafePointer<UInt32>
    let bigram: UnsafePointer<UInt32>
    let bigramBackoff: UnsafePointer<UInt8>
    let trigramStart: UnsafePointer<UInt32>
    let trigram: UnsafePointer<UInt32>
    let nodeMask: UnsafePointer<UInt32>
    let nodeChild: UnsafePointer<UInt32>
    let nodeTerminal: UnsafePointer<UInt32>
    let nodeBest: UnsafePointer<UInt8>
    let nodeMass: UnsafePointer<UInt8>
    private let nodeHead: UnsafePointer<UInt8>
    private let nodeModifier: UnsafePointer<UInt8>?
    let terminals: UnsafePointer<UInt32>
    let modifierProb: UnsafePointer<Float>
    private let modifierOffsets: UnsafePointer<UInt32>
    private let modifierBytes: UnsafePointer<UInt8>
    let characters: UnsafePointer<UInt8>
    let codeOffsets: UnsafePointer<UInt32>
    let codes: UnsafePointer<UInt8>

    public convenience init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    /// `data` must stay contiguous and aligned to 16 bytes (a mapped file, or `PackWriter.data`).
    public init(data: Data) throws {
        // NSData never moves its bytes, so the pointers below stay good for as long as `storage`.
        let held = data as NSData
        storage = held as Data
        let base = held.bytes
        let size = held.length
        guard size > 16, base.load(as: UInt32.self) == PackFormat.magic else { throw PackError.malformed("magic") }
        guard base.load(fromByteOffset: 4, as: UInt32.self) == PackFormat.version else { throw PackError.malformed("version") }
        let count = Int(base.load(fromByteOffset: 8, as: UInt32.self))
        var table: [UInt32: (offset: Int, length: Int)] = [:]
        guard size >= 16 + count * 24 else { throw PackError.malformed("table") }
        for i in 0..<count {
            let at = 16 + i * 24
            let offset = Int(base.loadUnaligned(fromByteOffset: at + 8, as: UInt64.self))
            let length = Int(base.loadUnaligned(fromByteOffset: at + 16, as: UInt64.self))
            guard offset + length <= size, offset % PackFormat.alignment == 0 else { throw PackError.malformed("section \(i)") }
            table[base.loadUnaligned(fromByteOffset: at, as: UInt32.self)] = (offset, length)
        }
        func section<T>(_ s: PackFormat.Section, _: T.Type, count expected: Int) throws -> UnsafePointer<T> {
            guard let e = table[s.rawValue], e.length >= expected * MemoryLayout<T>.stride else { throw PackError.malformed("\(s)") }
            return (base + e.offset).assumingMemoryBound(to: T.self)
        }
        let meta = try section(.meta, UInt32.self, count: 7)
        guard Int(meta[0]) < KeyboardLanguage.allCases.count else { throw PackError.malformed("language") }
        language = KeyboardLanguage.allCases[Int(meta[0])]
        wordCount = Int(meta[1]); bigramCount = Int(meta[2]); trigramCount = Int(meta[3])
        nodeCount = Int(meta[4]); modifierCount = Int(meta[5])
        let terminalCount = Int(meta[6])

        wordOffsets = try section(.wordOffsets, UInt32.self, count: wordCount + 1)
        wordBytes = try section(.wordBytes, UInt8.self, count: 0)
        wordFlags = try section(.wordFlags, UInt8.self, count: wordCount)
        unigramProb = try section(.unigramProb, Float.self, count: wordCount)
        unigramBackoff = try section(.unigramBackoff, Float.self, count: wordCount)
        bigramStart = try section(.bigramStart, UInt32.self, count: wordCount + 1)
        bigram = try section(.bigram, UInt32.self, count: bigramCount)
        bigramBackoff = try section(.bigramBackoff, UInt8.self, count: bigramCount)
        trigramStart = try section(.trigramStart, UInt32.self, count: bigramCount + 1)
        trigram = try section(.trigram, UInt32.self, count: trigramCount)
        nodeMask = try section(.nodeMask, UInt32.self, count: nodeCount)
        nodeChild = try section(.nodeChild, UInt32.self, count: nodeCount)
        nodeTerminal = try section(.nodeTerminal, UInt32.self, count: nodeCount)
        nodeBest = try section(.nodeBest, UInt8.self, count: nodeCount)
        nodeMass = try section(.nodeMass, UInt8.self, count: nodeCount)
        // Files from before they were there can still be read; glides find fewer compounds then.
        nodeHead = (try? section(.nodeHead, UInt8.self, count: nodeCount)) ?? nodeBest
        nodeModifier = try? section(.nodeModifier, UInt8.self, count: nodeCount)
        terminals = try section(.terminals, UInt32.self, count: terminalCount)
        modifierProb = try section(.modifierProb, Float.self, count: modifierCount)
        modifierOffsets = try section(.modifierOffsets, UInt32.self, count: modifierCount + 1)
        modifierBytes = try section(.modifierBytes, UInt8.self, count: 0)
        characters = try section(.characters, UInt8.self, count: PackFormat.characterTableSize)
        codeOffsets = try section(.codeOffsets, UInt32.self, count: wordCount + 1)
        codes = try section(.codes, UInt8.self, count: Int(codeOffsets[wordCount]))
    }

    /// `<language>.umlp` in the app bundle. The packs ship once, in the app; the keyboard
    /// extension (`Umlaut.app/PlugIns/….appex`) reads them from the app that contains it.
    public static func bundled(_ language: KeyboardLanguage, in bundle: Bundle = .main) throws -> LanguagePack {
        let name = language.rawValue
        var candidates = [bundle.url(forResource: name, withExtension: "umlp")]
        if bundle.bundleURL.pathExtension == "appex" {
            let app = bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(app.appendingPathComponent("\(name).umlp"))
        }
        for case let url? in candidates where FileManager.default.fileExists(atPath: url.path) {
            return try LanguagePack(contentsOf: url)
        }
        throw PackError.notFound("\(name).umlp")
    }

    // MARK: Words

    public func word(_ id: Int32) -> String {
        let start = Int(wordOffsets[Int(id)]), end = Int(wordOffsets[Int(id) + 1])
        return String(decoding: UnsafeBufferPointer(start: wordBytes + start, count: end - start), as: UTF8.self)
    }

    @inline(__always) public func flags(_ id: Int32) -> WordFlags { WordFlags(rawValue: wordFlags[Int(id)]) }

    @inline(__always) public func logProb(_ id: Int32) -> Float { unigramProb[Int(id)] }

    public func modifier(_ index: Int) -> String {
        let start = Int(modifierOffsets[index]), end = Int(modifierOffsets[index + 1])
        return String(decoding: UnsafeBufferPointer(start: modifierBytes + start, count: end - start), as: UTF8.self)
    }

    /// Key codes of a word, one per letter.
    @inline(__always) func letterCodes(_ id: Int32) -> UnsafeBufferPointer<UInt8> {
        let start = Int(codeOffsets[Int(id)]), end = Int(codeOffsets[Int(id) + 1])
        return UnsafeBufferPointer(start: codes + start, count: end - start)
    }

    // MARK: Trie

    static let root: UInt32 = 0

    @inline(__always) func child(of node: UInt32, code: UInt8) -> UInt32? {
        let mask = nodeMask[Int(node)], bit = UInt32(1) << UInt32(code)
        guard mask & bit != 0 else { return nil }
        return nodeChild[Int(node)] &+ UInt32((mask & (bit &- 1)).nonzeroBitCount)
    }

    /// The node a sequence of key codes leads to; nil when no word starts that way.
    public func node(for codes: some Sequence<UInt8>) -> UInt32? {
        var node = Self.root
        for c in codes {
            guard let next = child(of: node, code: c) else { return nil }
            node = next
        }
        return node
    }

    /// Calls `body` with every (code, child) of a node, in code order.
    @inline(__always) func forEachChild(of node: UInt32, _ body: (UInt8, UInt32) -> Void) {
        var mask = nodeMask[Int(node)]
        var next = nodeChild[Int(node)]
        while mask != 0 {
            body(UInt8(truncatingIfNeeded: mask.trailingZeroBitCount), next)
            mask &= mask &- 1
            next &+= 1
        }
    }

    enum Terminal { case word(Int32, alias: Bool), modifier(Int) }

    @inline(__always) func hasTerminals(_ node: UInt32) -> Bool { nodeTerminal[Int(node)] != 0 }

    @inline(__always) func forEachTerminal(of node: UInt32, _ body: (Terminal) -> Void) {
        var i = Int(nodeTerminal[Int(node)])
        guard i != 0 else { return }
        i -= 1
        while true {
            let t = terminals[i]
            let index = t & PackFormat.terminalIndex
            if t & PackFormat.modifierTerminal != 0 { body(.modifier(Int(index))) }
            else { body(.word(Int32(index), alias: t & PackFormat.aliasTerminal != 0)) }
            if t & PackFormat.lastTerminal != 0 { return }
            i += 1
        }
    }

    /// Highest unigram log-probability of any word below the node (the bound for completions).
    @inline(__always) func bestLogProb(below node: UInt32) -> Float { PackFormat.dequantize(nodeBest[Int(node)]) }

    /// The same for words that may end a compound; −∞ without any.
    @inline(__always) func bestHead(below node: UInt32) -> Float {
        let q = nodeHead[Int(node)]
        return q == PackFormat.none ? -.infinity : PackFormat.dequantize(q)
    }

    /// The same for first parts of compounds.
    @inline(__always) func bestModifier(below node: UInt32) -> Float {
        guard let q = nodeModifier?[Int(node)], q != PackFormat.none else { return -.infinity }
        return PackFormat.dequantize(q)
    }

    /// Log of the summed probability of all words below the node, the node's own included.
    @inline(__always) func logMass(below node: UInt32) -> Float { PackFormat.dequantize(nodeMass[Int(node)]) }

    // MARK: Lookup by spelling

    /// Ids of every casing of a spelling ("sie" → sie, Sie), most frequent first.
    public func casings(of word: String) -> [Int32] {
        guard let node = node(for: KeyAlphabet.codes(word)) else { return [] }
        let lower = word.lowercased()
        var out: [Int32] = []
        forEachTerminal(of: node) { if case .word(let id, _) = $0, self.word(id).lowercased() == lower { out.append(id) } }
        return out.sorted()
    }

    public func id(of word: String) -> Int32? { casings(of: word).first { self.word($0) == word } }

    /// The id a word has as context: its own, another casing's, or the unknown word's.
    public func contextID(of word: String) -> Int32 {
        if word == "," { return ReservedWord.comma }
        if word.first?.isNumber == true { return ReservedWord.number }
        let all = casings(of: word)
        return all.first { self.word($0) == word } ?? all.first ?? ReservedWord.unknown
    }

    // MARK: Unknown words

    /// Log-probability of a letter sequence under the character model: how much a word the
    /// dictionary doesn't have looks like one ("Schnuffi" does, "Schbuffj" does not).
    func characterLogProb(_ word: some Collection<UInt8>) -> Float {
        let n = PackFormat.characterSymbols, b = PackFormat.boundary
        var h1 = b, h2 = b, h3 = b
        var total: Float = 0
        for c in word {
            total += PackFormat.dequantize(characters[((h3 * n + h2) * n + h1) * n + Int(c)])
            h3 = h2; h2 = h1; h1 = Int(c)
        }
        return total + PackFormat.dequantize(characters[((h3 * n + h2) * n + h1) * n + b])
    }
}
