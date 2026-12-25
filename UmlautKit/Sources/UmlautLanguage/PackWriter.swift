import Foundation
import UmlautLayout

/// Everything a language pack is made of, as the corpus tools deliver it.
public struct PackSource: Sendable {
    public struct Word: Sendable {
        public var text: String
        public var logProb: Float
        public var backoff: Float
        public var flags: WordFlags
        public init(_ text: String, logProb: Float, backoff: Float = 0, flags: WordFlags = []) {
            self.text = text; self.logProb = logProb; self.backoff = backoff; self.flags = flags
        }
    }
    public struct Bigram: Sendable {
        public var first: Int32, second: Int32, logProb: Float, backoff: Float
        public init(_ first: Int32, _ second: Int32, logProb: Float, backoff: Float = 0) {
            self.first = first; self.second = second; self.logProb = logProb; self.backoff = backoff
        }
    }
    public struct Trigram: Sendable {
        public var first: Int32, second: Int32, third: Int32, logProb: Float
        public init(_ first: Int32, _ second: Int32, _ third: Int32, logProb: Float) {
            self.first = first; self.second = second; self.third = third; self.logProb = logProb
        }
    }
    /// First part of a compound with its linking letters, lowercase: "arbeits", "haus".
    public struct Modifier: Sendable {
        public var text: String, logProb: Float
        public init(_ text: String, logProb: Float) { self.text = text; self.logProb = logProb }
    }

    public var language: KeyboardLanguage
    /// The four reserved tokens, then real words, most frequent first; the index is the id.
    public var words: [Word]
    /// Sorted by (first, second).
    public var bigrams: [Bigram]
    /// Sorted by (first, second, third); every (first, second) must be in `bigrams`.
    public var trigrams: [Trigram]
    public var modifiers: [Modifier]

    public init(language: KeyboardLanguage, words: [Word], bigrams: [Bigram], trigrams: [Trigram], modifiers: [Modifier] = []) {
        self.language = language; self.words = words; self.bigrams = bigrams; self.trigrams = trigrams; self.modifiers = modifiers
    }
}

/// The write side of `PackFormat`.
public enum PackWriter {

    public static func data(for source: PackSource) throws -> Data {
        let words = source.words, v = words.count
        guard v > Int(ReservedWord.firstWord), v < 1 << 24 else { throw PackError.malformed("word count \(v)") }
        var sections: [(PackFormat.Section, Data)] = []
        func add<T>(_ s: PackFormat.Section, _ values: [T]) { sections.append((s, values.withUnsafeBytes { Data($0) })) }

        // Words
        var offsets: [UInt32] = [0], bytes: [UInt8] = []
        for w in words { bytes += Array(w.text.utf8); offsets.append(UInt32(bytes.count)) }
        add(.wordOffsets, offsets); add(.wordBytes, bytes)
        add(.wordFlags, words.map(\.flags.rawValue))
        add(.unigramProb, words.map(\.logProb)); add(.unigramBackoff, words.map { min(0, $0.backoff) })

        // N-grams
        var bigramStart = [UInt32](repeating: 0, count: v + 1)
        for (i, b) in source.bigrams.enumerated() {
            if i > 0 {
                let p = source.bigrams[i - 1]
                guard (p.first, p.second) < (b.first, b.second) else { throw PackError.malformed("bigrams not sorted at \(i)") }
            }
            bigramStart[Int(b.first) + 1] += 1
        }
        for i in 0..<v { bigramStart[i + 1] += bigramStart[i] }
        add(.bigramStart, bigramStart)
        add(.bigram, source.bigrams.map { UInt32($0.second) << 8 | UInt32(PackFormat.quantize($0.logProb)) })
        add(.bigramBackoff, source.bigrams.map { PackFormat.quantize($0.backoff) })
        var trigramStart: [UInt32] = []; trigramStart.reserveCapacity(source.bigrams.count + 1)
        var t = 0
        for b in source.bigrams {
            trigramStart.append(UInt32(t))
            var last: Int32 = -1
            while t < source.trigrams.count, source.trigrams[t].first == b.first, source.trigrams[t].second == b.second {
                guard source.trigrams[t].third > last else { throw PackError.malformed("trigrams not sorted at \(t)") }
                last = source.trigrams[t].third
                t += 1
            }
        }
        trigramStart.append(UInt32(t))
        guard t == source.trigrams.count else { throw PackError.malformed("trigram \(t) has no bigram") }
        add(.trigramStart, trigramStart)
        add(.trigram, source.trigrams.map { UInt32($0.third) << 8 | UInt32(PackFormat.quantize($0.logProb)) })

        // Trie, compound parts, letters
        let trie = Trie(source: source)
        add(.nodeMask, trie.mask); add(.nodeChild, trie.child); add(.nodeTerminal, trie.terminal)
        add(.nodeBest, trie.best); add(.nodeMass, trie.mass); add(.nodeHead, trie.heads); add(.nodeModifier, trie.modifiers); add(.terminals, trie.terminals)
        var mOffsets: [UInt32] = [0], mBytes: [UInt8] = []
        for m in source.modifiers { mBytes += Array(m.text.utf8); mOffsets.append(UInt32(mBytes.count)) }
        add(.modifierProb, source.modifiers.map(\.logProb)); add(.modifierOffsets, mOffsets); add(.modifierBytes, mBytes)
        add(.characters, characterModel(source.words))

        var codeOffsets: [UInt32] = [0], codes: [UInt8] = []
        for (id, w) in words.enumerated() {
            if id >= ReservedWord.firstWord { codes += KeyAlphabet.codes(w.text) }
            codeOffsets.append(UInt32(codes.count))
        }
        add(.codeOffsets, codeOffsets); add(.codes, codes)

        add(.meta, [UInt32(KeyboardLanguage.allCases.firstIndex(of: source.language)!), UInt32(v), UInt32(source.bigrams.count),
                    UInt32(source.trigrams.count), UInt32(trie.mask.count), UInt32(source.modifiers.count),
                    UInt32(trie.terminals.count)])
        return assemble(sections)
    }

    private static func assemble(_ sections: [(PackFormat.Section, Data)]) -> Data {
        func aligned(_ n: Int) -> Int { (n + PackFormat.alignment - 1) / PackFormat.alignment * PackFormat.alignment }
        var out = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) } }
        put(PackFormat.magic); put(PackFormat.version); put(UInt32(sections.count)); put(UInt32(0))
        var at = aligned(16 + sections.count * 24)
        for (tag, data) in sections {
            put(tag.rawValue); put(UInt32(0)); put(UInt64(at)); put(UInt64(data.count))
            at = aligned(at + data.count)
        }
        for (_, data) in sections {
            out.append(Data(count: aligned(out.count) - out.count))
            out.append(data)
        }
        return out
    }

    // MARK: Trie

    /// Breadth-first, so the children of a node are neighbours and one index plus the child mask
    /// finds any of them.
    private struct Trie {
        var mask: [UInt32] = [], child: [UInt32] = [], terminal: [UInt32] = []
        var best: [UInt8] = [], mass: [UInt8] = [], heads: [UInt8] = [], modifiers: [UInt8] = [], terminals: [UInt32] = []

        init(source: PackSource) {
            struct Entry { let codes: [UInt8]; let value: UInt32; let logProb: Float; var isHead = false; var modifier = -Float.infinity }
            var entries: [Entry] = []
            for (id, w) in source.words.enumerated() where id >= ReservedWord.firstWord {
                let codes = KeyAlphabet.codes(w.text)
                guard !codes.isEmpty else { continue }
                entries.append(Entry(codes: codes, value: UInt32(id), logProb: w.logProb, isHead: w.flags.contains(.compoundHead)))
                if w.text.contains("ß") {
                    entries.append(Entry(codes: KeyAlphabet.codes(w.text.replacingOccurrences(of: "ß", with: "ss")),
                                         value: UInt32(id) | PackFormat.aliasTerminal, logProb: w.logProb))
                }
            }
            for (i, m) in source.modifiers.enumerated() {
                let codes = KeyAlphabet.codes(m.text)
                if !codes.isEmpty { entries.append(Entry(codes: codes, value: UInt32(i) | PackFormat.modifierTerminal, logProb: -.infinity, modifier: m.logProb)) }
            }
            entries.sort { a, b in
                a.codes == b.codes ? a.value & PackFormat.terminalIndex < b.value & PackFormat.terminalIndex : a.codes.lexicographicallyPrecedes(b.codes)
            }

            var queue: [(range: Range<Int>, depth: Int)] = [(0..<entries.count, 0)]
            var head = 0
            while head < queue.count {
                let (range, depth) = queue[head]
                head += 1
                var i = range.lowerBound
                let firstTerminal = terminals.count
                while i < range.upperBound, entries[i].codes.count == depth { terminals.append(entries[i].value); i += 1 }
                if terminals.count > firstTerminal {
                    terminals[terminals.count - 1] |= PackFormat.lastTerminal
                    terminal.append(UInt32(firstTerminal) + 1)
                } else {
                    terminal.append(0)
                }
                var top = -Float.infinity, topHead = top, topModifier = top, sum = 0.0
                for e in entries[range] { topModifier = max(topModifier, e.modifier) }
                for e in entries[range] where e.logProb > -.infinity {
                    top = max(top, e.logProb)
                    if e.isHead { topHead = max(topHead, e.logProb) }
                    if e.value & PackFormat.aliasTerminal == 0 { sum += exp(Double(e.logProb)) }
                }
                best.append(top == -.infinity ? 254 : PackFormat.quantize(top))
                modifiers.append(topModifier == -.infinity ? PackFormat.none : PackFormat.quantize(topModifier))
                heads.append(topHead == -.infinity ? PackFormat.none : PackFormat.quantize(topHead))
                mass.append(sum > 0 ? PackFormat.quantize(Float(log(sum))) : 254)
                var bits: UInt32 = 0
                child.append(UInt32(queue.count))
                while i < range.upperBound {
                    let c = entries[i].codes[depth]
                    var j = i + 1
                    while j < range.upperBound, entries[j].codes[depth] == c { j += 1 }
                    bits |= 1 << UInt32(c)
                    queue.append((i..<j, depth + 1))
                    i = j
                }
                mask.append(bits)
            }
        }
    }

    // MARK: Character model

    /// Four-letter windows over the vocabulary, Witten–Bell smoothed. Each word counts by the
    /// logarithm of its frequency: the model should know how words are built, not which are common.
    private static func characterModel(_ words: [PackSource.Word]) -> [UInt8] {
        let n = PackFormat.characterSymbols, b = PackFormat.boundary
        var counts = (1...4).map { [Float](repeating: 0, count: Int(pow(Double(n), Double($0)))) }
        let floor = words.map(\.logProb).min() ?? -20
        for w in words.dropFirst(Int(ReservedWord.firstWord)) {
            let weight = 1 + max(0, w.logProb - floor) / 2
            var h = [b, b, b]
            for c in KeyAlphabet.codes(w.text).map(Int.init) + [b] {
                counts[0][c] += weight
                counts[1][h[2] * n + c] += weight
                counts[2][(h[1] * n + h[2]) * n + c] += weight
                counts[3][((h[0] * n + h[1]) * n + h[2]) * n + c] += weight
                h = [h[1], h[2], c]
            }
        }
        var lower = [Float](repeating: 1 / Float(n), count: n)
        for order in 0..<4 {
            let contexts = counts[order].count / n
            var current = [Float](repeating: 0, count: counts[order].count)
            for h in 0..<contexts {
                let row = h * n
                var total: Float = 0, kinds: Float = 0
                for c in 0..<n where counts[order][row + c] > 0 { total += counts[order][row + c]; kinds += 1 }
                let shorter = order == 0 ? 0 : (h % (lower.count / n)) * n
                for c in 0..<n {
                    current[row + c] = (counts[order][row + c] + (kinds + 1) * lower[shorter + c]) / (total + kinds + 1)
                }
            }
            lower = current
        }
        return lower.map { PackFormat.quantize(log($0)) }
    }
}
