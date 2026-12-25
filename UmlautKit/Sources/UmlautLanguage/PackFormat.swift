import Foundation
import UmlautLayout

/// A language pack is one memory-mapped file: vocabulary, trie, trigram model, compound parts,
/// a character model for unknown words and the letters of every word. Nothing is parsed or copied at
/// start-up, and because the pages are clean and file-backed they don't count against the
/// keyboard extension's memory limit.
///
/// Little endian: magic, version, section count, a table of (tag, offset, length), then the
/// sections, each aligned to 16 bytes. `PackWriter` and `LanguagePack` are the only two places
/// that know the layout.
enum PackFormat {
    static let magic: UInt32 = 0x504C_4D55      // "UMLP"
    static let version: UInt32 = 1
    static let alignment = 16

    enum Section: UInt32, CaseIterable {
        case meta = 1
        case wordOffsets, wordBytes, wordFlags
        case unigramProb, unigramBackoff, bigramStart
        case bigram, bigramBackoff, trigramStart, trigram
        case nodeMask, nodeChild, nodeTerminal, nodeBest, nodeMass, terminals
        case modifierProb, modifierOffsets, modifierBytes
        case characters
        /// 22 and 23 were an index by first and last letter; files that still have it are fine.
        case codeOffsets = 24, codes
        case nodeHead, nodeModifier
    }

    /// Log-probabilities in one byte: 0.1 nat steps down to −25.4; 255 = none.
    static let step: Float = 0.1
    static let none: UInt8 = 255
    @inline(__always) static func quantize(_ logProb: Float) -> UInt8 {
        UInt8(min(254, max(0, (-logProb / step).rounded())))
    }
    @inline(__always) static func dequantize(_ q: UInt8) -> Float { -Float(q) * step }

    /// Terminal entry of a trie node: a word or modifier index with three flags on top.
    static let lastTerminal: UInt32 = 1 << 31
    static let modifierTerminal: UInt32 = 1 << 30
    /// The word is reached here by an alternative spelling (straße through s-t-r-a-s-s-e).
    static let aliasTerminal: UInt32 = 1 << 29
    static let terminalIndex: UInt32 = (1 << 24) - 1

    /// The character model covers the key alphabet plus a word boundary, three letters of history.
    static let boundary = KeyAlphabet.count
    static let characterSymbols = KeyAlphabet.count + 1
    static let characterTableSize = characterSymbols * characterSymbols * characterSymbols * characterSymbols
}

/// Ids every pack reserves for context tokens; real words start at `firstWord`, most frequent first.
public enum ReservedWord {
    public static let sentenceStart: Int32 = 0
    public static let unknown: Int32 = 1
    public static let number: Int32 = 2
    public static let comma: Int32 = 3
    public static let firstWord: Int32 = 4
}

public struct WordFlags: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    /// Capitalised mid-sentence: a German noun, a name.
    public static let noun = WordFlags(rawValue: 1)
    /// May end a compound ("…zeit").
    public static let compoundHead = WordFlags(rawValue: 2)
    /// Correct, but never offered or corrected to (slurs, rare look-alikes of common words).
    public static let unsuggested = WordFlags(rawValue: 4)
    public static let abbreviation = WordFlags(rawValue: 8)

    public init(tsv: Substring) {
        var f: WordFlags = []
        for c in tsv {
            switch c {
            case "N": f.insert(.noun)
            case "H": f.insert(.compoundHead)
            case "X": f.insert(.unsuggested)
            case "A": f.insert(.abbreviation)
            default: break
            }
        }
        self = f
    }
}

public enum PackError: Error, Equatable {
    case notFound(String)
    case malformed(String)
}
