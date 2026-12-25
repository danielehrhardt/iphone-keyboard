import Foundation
import CoreGraphics

/// Compact letter codes (0..<30) shared by every language: a–z plus the German umlauts.
/// ß is folded onto the s key because it has no key of its own on the base layer. Layouts
/// without umlaut keys (QWERTY) fold ä/ö/ü onto a/o/u for hit testing and swipe decoding, see
/// `baseCode(for:)` and `KeyMap`.
public enum KeyAlphabet {
    public static let letters: [Character] = Array("abcdefghijklmnopqrstuvwxyzäöü")
    public static let count = letters.count   // 29
    /// The 26 letters every layout must place; the rest may fold onto one of these.
    public static let baseCount = 26

    private static let table: [Character: UInt8] = {
        var t: [Character: UInt8] = [:]
        for (i, c) in letters.enumerated() { t[c] = UInt8(i) }
        t["ß"] = t["s"]!
        return t
    }()

    /// The key a letter without one of its own sits on: ä → a, ö → o, ü → u. nil for base letters.
    public static func baseCode(for code: UInt8) -> UInt8? {
        guard Int(code) >= baseCount, Int(code) < count else { return nil }
        let base = String(letters[Int(code)]).folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en"))
        return base.first.flatMap { table[$0] }
    }

    /// Letter code for a character, folding case, ß→s and common diacritics onto base keys.
    public static func code(for character: Character) -> UInt8? {
        guard let lower = character.lowercased().first else { return nil }
        if let c = table[lower] { return c }
        return foldedCode(lower)
    }

    /// True for letters outside the German alphabet that map onto a key only by folding ("á", "ç").
    public static func isFoldedLetter(_ c: Character) -> Bool {
        guard let lower = c.lowercased().first, table[lower] == nil else { return false }
        return foldedCode(lower) != nil
    }

    static func foldedCode(_ c: Character) -> UInt8? {
        guard let scalar = c.unicodeScalars.first else { return nil }
        // Strip diacritics: "é" -> "e"
        let base = String(scalar).folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en"))
        guard let bc = base.first, bc != c else { return nil }
        return table[Character(bc.lowercased())]
    }

    public static func character(for code: UInt8) -> Character { letters[Int(code)] }

    /// Codes of a word, one per letter; characters without a key (hyphens etc.) are skipped.
    public static func codes(_ word: String) -> [UInt8] {
        word.compactMap { code(for: $0) }
    }
}

/// Key centres in layout space for every letter code, plus the key size for distance normalisation.
public struct KeyMap: Sendable {
    public let centers: [CGPoint]          // indexed by letter code
    public let keyWidth: CGFloat
    public let keyHeight: CGFloat
    /// Centre-to-centre distance of horizontal / vertical neighbours (key plus gap). The tap map
    /// measures touch offsets in these units so one map serves every key-size setting.
    public let pitchX: CGFloat
    public let pitchY: CGFloat
    /// Letters without a key of their own on this layout (ä/ö/ü on QWERTY); they share their base
    /// key's centre.
    public let foldedCodes: Set<UInt8>
    /// Where a glide dips to start another word; nil on layouts split in two.
    public let spaceBar: CGRect?

    /// nil when the layout doesn't place every base letter (swipe is then unavailable). Letters
    /// without a key of their own (ä/ö/ü on QWERTY) take the centre of their base key.
    public init?(geometry: KeyboardGeometry) {
        var centers = [CGPoint](repeating: .zero, count: KeyAlphabet.count)
        var seen = Set<UInt8>()
        for kf in geometry.keyFrames where kf.key.isLetter {
            if let ch = kf.key.character, let code = KeyAlphabet.code(for: ch), seen.insert(code).inserted {
                centers[Int(code)] = kf.center
            }
        }
        var folded = Set<UInt8>()
        for code in 0..<UInt8(KeyAlphabet.count) where !seen.contains(code) {
            guard let base = KeyAlphabet.baseCode(for: code), seen.contains(base) else { return nil }
            centers[Int(code)] = centers[Int(base)]
            folded.insert(code)
        }
        self.centers = centers
        foldedCodes = folded
        let spaces = geometry.keyFrames.filter { $0.key.action == .space }
        spaceBar = spaces.count == 1 ? spaces[0].frame : nil
        keyWidth = geometry.unitWidth
        keyHeight = geometry.rowHeight
        pitchX = geometry.unitWidth + geometry.horizontalGap
        pitchY = geometry.rowHeight + geometry.verticalGap
    }

    public init(centers: [CGPoint], keyWidth: CGFloat, keyHeight: CGFloat, pitchX: CGFloat? = nil, pitchY: CGFloat? = nil) {
        self.centers = centers
        self.keyWidth = keyWidth
        self.keyHeight = keyHeight
        self.pitchX = pitchX ?? keyWidth * 1.2
        self.pitchY = pitchY ?? keyHeight * 1.25
        foldedCodes = []
        spaceBar = nil
    }

    /// A language's letters layout at a reference size, for tests and offline tools.
    public static func reference(language: KeyboardLanguage = .german, width: CGFloat = 390, height: CGFloat = 216) -> KeyMap {
        KeyMap(geometry: KeyboardGeometry(layout: language.layout(for: .letters), size: CGSize(width: width, height: height)))!
    }

    /// Whether two letter codes are horizontal/vertical/diagonal neighbours on the layout.
    public func areAdjacent(_ a: UInt8, _ b: UInt8) -> Bool {
        let pa = centers[Int(a)], pb = centers[Int(b)]
        // Gaps make neighbouring centres ~1.17 key widths apart; rows are ~1.25 key heights apart.
        return abs(pa.x - pb.x) <= keyWidth * 1.4 && abs(pa.y - pb.y) <= keyHeight * 1.5
    }
}
