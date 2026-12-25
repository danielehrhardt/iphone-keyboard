import CoreText
import Foundation
import UmlautLayout

/// The emoji of `emoji.tsv` (emoji, group, name_de, name_en, keywords_de, keywords_en, skin tone
/// flag). The file stays mapped; only offsets into it and a folded copy of the search words are
/// kept, and strings are made when something is shown.
struct EmojiTable: Sendable {
    struct Group: Sendable {
        let title: String
        let symbol: String
        /// Rows in file order.
        let rows: [Int]
    }

    private struct Row {
        var group: Int
        var emoji: Range<UInt32>
        var name: Range<UInt32>
        var takesTone: Bool
        /// Into `words`: the folded names, then the keywords.
        var names: Range<UInt32>
        var keywords: Range<UInt32>
    }

    private let data: Data
    private var rows: [Row] = []
    /// Lowercase words without diacritics, each preceded by a space.
    private var words: [UInt8] = []
    private(set) var groups: [Group] = []
    var count: Int { rows.count }

    /// Titles and icons for the groups Unicode sorts emoji into, matched by the start of a word.
    private static let known: [(marks: [String], title: String, symbol: String)] = [
        (["smil", "emotion"], "Smileys", "face.smiling"),
        (["people", "person", "body"], "Personen", "person"),
        (["animal", "natur", "tier"], "Tiere und Natur", "leaf"),
        (["food", "drink", "essen"], "Essen und Trinken", "fork.knife"),
        (["travel", "place", "reise"], "Reisen und Orte", "car"),
        (["activit", "aktivit"], "Aktivitäten", "soccerball"),
        (["object", "objekt"], "Objekte", "lightbulb"),
        (["symbol"], "Symbole", "number"),
        (["flag"], "Flaggen", "flag"),
    ]

    init(data: Data) {
        self.data = data
        words.reserveCapacity(data.count)
        var order: [String] = []
        var members: [String: [Int]] = [:]
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var start = 0
            var fields: [Range<Int>] = []
            while start < bytes.count {
                fields.removeAll(keepingCapacity: true)
                var i = start, fieldStart = start
                while i < bytes.count, bytes[i] != 0x0A {
                    if bytes[i] == 0x09 { fields.append(fieldStart..<i); fieldStart = i + 1 }
                    i += 1
                }
                fields.append(fieldStart..<i)
                start = i + 1
                guard fields.count >= 6 else { continue }
                func text(_ r: Range<Int>) -> String { String(decoding: bytes[r], as: UTF8.self) }
                // A header line, or an emoji newer than this system.
                guard Self.isDrawable(text(fields[0]), font) else { continue }
                let flag = fields.count > 6 ? text(fields[6]).trimmingCharacters(in: .whitespaces) : ""
                let namesStart = words.count
                Self.fold(text(fields[2]) + " " + text(fields[3]), into: &words)
                let keywordsStart = words.count
                Self.fold(text(fields[4]) + " " + text(fields[5]), into: &words)
                let group = text(fields[1])
                if members[group] == nil { order.append(group) }
                let groupIndex = order.firstIndex(of: group) ?? 0
                members[group, default: []].append(rows.count)
                rows.append(Row(group: groupIndex, emoji: UInt32(fields[0].lowerBound)..<UInt32(fields[0].upperBound),
                                name: UInt32(fields[2].lowerBound)..<UInt32(fields[2].upperBound),
                                takesTone: ["1", "true", "yes", "y"].contains(flag.lowercased()),
                                names: UInt32(namesStart)..<UInt32(keywordsStart),
                                keywords: UInt32(keywordsStart)..<UInt32(words.count)))
            }
        }
        groups = order.map { name in
            let folded = name.lowercased()
            let known = Self.known.first { $0.marks.contains { folded.contains($0) } }
            return Group(title: known?.title ?? name, symbol: known?.symbol ?? "square.grid.2x2", rows: members[name] ?? [])
        }
    }

    /// A sequence this system does not know is drawn as its parts side by side.
    private static func isDrawable(_ emoji: String, _ font: CTFont) -> Bool {
        guard emoji.unicodeScalars.contains(where: { $0.properties.isEmoji }) else { return false }
        for scalar in emoji.unicodeScalars where scalar.value > 0xFF && !scalar.properties.isVariationSelector && scalar.value != 0x200D && scalar.value < 0xE0000 {
            var units = Array(String(scalar).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            guard CTFontGetGlyphsForCharacters(font, &units, &glyphs, units.count) else { return false }
        }
        guard emoji.unicodeScalars.contains("\u{200D}") else { return true }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: emoji, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        return CTLineGetTypographicBounds(line, nil, nil, nil) < CTFontGetSize(font) * 1.8
    }

    func emoji(_ row: Int) -> String { string(rows[row].emoji) }
    func name(_ row: Int) -> String { string(rows[row].name) }
    func takesTone(_ row: Int) -> Bool { rows[row].takesTone }

    private func string(_ range: Range<UInt32>) -> String {
        String(decoding: data[data.startIndex + Int(range.lowerBound)..<data.startIndex + Int(range.upperBound)], as: UTF8.self)
    }

    /// Lowercase ASCII words without diacritics, a space before each: "Müdes Gesicht" → " mudes gesicht".
    static func fold(_ text: String, into words: inout [UInt8]) {
        var inWord = false
        let plain = text.replacingOccurrences(of: "ß", with: "ss")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        for byte in plain.utf8 {
            let isWord = (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39) || byte >= 0x80
            if isWord {
                if !inWord { words.append(0x20); inWord = true }
                words.append(byte)
            } else {
                inWord = false
            }
        }
    }

    /// Rows whose names or keywords contain a word starting with every word of `query`, best first:
    /// whole words before beginnings, names before keywords, then short names and the order of the
    /// groups (the red heart before the card suit).
    func search(_ query: String, limit: Int = 60) -> [Int] {
        var folded: [UInt8] = []
        Self.fold(query, into: &folded)
        let parts = folded.split(separator: 0x20).map { [0x20] + Array($0) }
        guard !parts.isEmpty else { return [] }
        var found: [(row: Int, score: Int)] = []
        words.withUnsafeBufferPointer { words in
            for (i, row) in rows.enumerated() {
                var score = 0
                for part in parts {
                    if let whole = Self.find(part, in: words, row.names) {
                        score += whole ? 0 : 20
                    } else if let whole = Self.find(part, in: words, row.keywords) {
                        score += whole ? 40 : 60
                    } else {
                        score = .max
                        break
                    }
                }
                guard score != .max else { continue }
                found.append((i, score + min(row.name.count / 6, 9) + row.group))
            }
        }
        return found.sorted { ($0.score, $0.row) < ($1.score, $1.row) }.prefix(limit).map(\.row)
    }

    /// Whether `part` (a space and the start of a word) occurs, and as a whole word.
    private static func find(_ part: [UInt8], in words: UnsafeBufferPointer<UInt8>, _ range: Range<UInt32>) -> Bool? {
        var result: Bool?
        var i = Int(range.lowerBound)
        let end = Int(range.upperBound)
        while i + part.count <= end {
            if words[i] == 0x20, (1..<part.count).allSatisfy({ words[i + $0] == part[$0] }) {
                let after = i + part.count
                if after == end || words[after] == 0x20 { return true }
                result = false
            }
            i += 1
        }
        return result
    }
}

/// Loads the table once, off the main thread, when something first asks for it.
@MainActor
final class EmojiStore {
    static let shared = EmojiStore(url: AppBundle.url("emoji", "tsv"))

    private let url: URL?
    private let defaults: UserDefaults
    private(set) var table: EmojiTable?
    private var waiting: [(EmojiTable) -> Void] = []

    init(url: URL?, defaults: UserDefaults? = nil) {
        self.url = url
        self.defaults = defaults ?? UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }

    func load(_ completion: @escaping (EmojiTable) -> Void = { _ in }) {
        if let table { completion(table); return }
        waiting.append(completion)
        guard waiting.count == 1, let url else { return }
        Task.detached(priority: .userInitiated) {
            let table = (try? Data(contentsOf: url, options: .mappedIfSafe)).map(EmojiTable.init(data:)) ?? EmojiTable(data: Data())
            await MainActor.run {
                self.table = table
                let waiting = self.waiting
                self.waiting = []
                waiting.forEach { $0(table) }
            }
        }
    }

    // MARK: Recents and skin tones

    static let recentsLimit = 40

    var recents: [String] { defaults.stringArray(forKey: "recentEmoji") ?? [] }

    func remember(_ emoji: String) {
        var list = recents
        list.removeAll { $0 == emoji }
        list.insert(emoji, at: 0)
        defaults.set(Array(list.prefix(Self.recentsLimit)), forKey: "recentEmoji")
    }

    /// The five tones; index 0 is the plain emoji.
    static let tones: [String] = ["", "\u{1F3FB}", "\u{1F3FC}", "\u{1F3FD}", "\u{1F3FE}", "\u{1F3FF}"]

    private var chosenTones: [String: Int] {
        get { defaults.dictionary(forKey: "emojiTones") as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: "emojiTones") }
    }

    func choose(tone: Int, for emoji: String) { chosenTones[emoji] = tone }

    /// The emoji in the tone last picked for it.
    func toned(_ emoji: String) -> String { Self.apply(tone: chosenTones[emoji] ?? 0, to: emoji) }

    static func apply(tone: Int, to emoji: String) -> String {
        guard tones.indices.contains(tone), tone > 0, let modifier = tones[tone].unicodeScalars.first else { return emoji }
        var result = String.UnicodeScalarView()
        var skipSelector = false
        for scalar in emoji.unicodeScalars {
            // The modifier takes the place of the emoji presentation selector.
            if skipSelector, scalar.value == 0xFE0F { skipSelector = false; continue }
            result.append(scalar)
            skipSelector = scalar.properties.isEmojiModifierBase
            if skipSelector { result.append(modifier) }
        }
        return String(result)
    }
}
