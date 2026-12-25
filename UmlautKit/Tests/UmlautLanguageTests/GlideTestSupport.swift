import CoreGraphics
import Foundation
import UmlautLayout
@testable import UmlautLanguage

/// Word lists, word sets and paths for the glide tests and benchmarks.
enum GlideTestSupport {

    /// v1's word list as a pack, scored exactly as v1 scores it: the same prior, the same mix of
    /// bigram and unigram, no trigrams. Comparing decoders on it compares nothing but the decoders.
    struct V1Dictionary {
        let words: [String]
        let logProb: [Float]
        let pack: LanguagePack

        /// nil when v1's checkout isn't there.
        static func load(_ language: KeyboardLanguage) -> V1Dictionary? {
            let resources = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("projects/umlaut-v1/KeyboardCore/Sources/KeyboardCore/Resources")
            func lines(_ name: String) -> [[Substring]]? {
                guard let text = try? String(contentsOf: resources.appendingPathComponent("\(language.rawValue)_\(name).txt"), encoding: .utf8) else { return nil }
                return text.split(separator: "\n").map { $0.split(separator: "\t") }
            }
            guard let list = lines("words"), let pairs = lines("bigrams") else { return nil }
            let entries = list.filter { $0.count >= 2 }.map { (word: String($0[0]), count: max(1, Double($0[1]) ?? 1)) }
            // File order breaks ties, as in v1.
            let order = entries.indices.sorted { (entries[$1].count, $0) < (entries[$0].count, $1) }
            let total = entries.reduce(0) { $0 + $1.count }
            let words = order.map { entries[$0].word }
            let logProb = order.map { Float(log(entries[$0].count / total)) }

            var ids: [String: Int32] = [:]
            for (i, w) in words.enumerated() where ids[w] == nil { ids[w] = Int32(i) + ReservedWord.firstWord }
            var successors: [Int32: [(next: Int32, count: Float)]] = [:]
            for p in pairs where p.count == 3 {
                if let a = ids[String(p[0])], let b = ids[String(p[1])], let n = Float(String(p[2])) { successors[a, default: []].append((b, n)) }
            }
            var bigrams: [PackSource.Bigram] = []
            for (a, next) in successors.sorted(by: { $0.key < $1.key }) {
                let sum = next.reduce(0) { $0 + $1.count } * 1.5
                var last: Int32 = -1
                for (b, n) in next.sorted(by: { $0.next < $1.next }) where b != last {
                    last = b
                    let unigram = logProb[Int(b - ReservedWord.firstWord)]
                    bigrams.append(.init(a, b, logProb: log(0.65 * n / sum + 0.35 * exp(unigram))))
                }
            }
            let source = PackSource(language: language,
                                    words: ["<s>", "<unk>", "<num>", ","].map { .init($0, logProb: -20) } + zip(words, logProb).map { .init($0, logProb: $1) },
                                    bigrams: bigrams, trigrams: [])
            guard let data = try? PackWriter.data(for: source), let pack = try? LanguagePack(data: data) else { return nil }
            return V1Dictionary(words: words, logProb: logProb, pack: pack)
        }
    }

    // MARK: Word sets (the ones v1's RealisticSwipeBenchmark uses)

    static let germanHandWords = """
    hallo danke bitte heute morgen gestern schön machen kommen gehen sehen sagen wissen denken glauben
    Freunde Arbeit Familie Kinder Eltern Mutter Vater Schule Stadt Straße Wasser Wetter Sonne Regen Winter
    wirklich eigentlich natürlich vielleicht wahrscheinlich zusammen später wieder immer niemals gerne
    Problem Frage Antwort Nachricht Termin Wochenende Urlaub Geburtstag Abend Mittag Woche Monat Jahr Zeit
    können müssen sollen wollen dürfen haben werden bleiben spielen lachen essen trinken schlafen fahren
    Auto Zug Flugzeug Fahrrad Wohnung Küche Garten Fenster Zimmer Tisch Stuhl Lampe Handy Computer Tastatur
    Deutschland Berlin München Hamburg Österreich Schweiz Europa Liebe Glück Angst Freude Hoffnung Ruhe
    schnell langsam groß klein warm kalt neu alt jung schwer leicht richtig falsch wichtig möglich einfach
    zu es in an ja du er wir ich und die der das ist mit auf den von sie wie was bei nur gut so am im um da wo ab
    Geburtstag wahrscheinlich Entschuldigung Verabredung Hausaufgaben Nachrichten
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    static let englishHandWords = """
    the and you it is in on at to of we me my he be do go so no up if or as an by
    hello thanks world would could should about their there where which little really please morning tomorrow
    yesterday together different important keyboard computer birthday weekend family friend phone message meeting
    coffee dinner lunch time work home good great love know think going want need like just what when have been
    with this that from they will your something because people everything anything beautiful probably actually
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// The keys a glide visits: "hallo" → h a l o.
    private static func swipeCodes(_ word: String) -> [UInt8] {
        KeyAlphabet.codes(word).reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    /// Two or more keys (one key is a tap), letters and apostrophes.
    static func isGlideable(_ w: String) -> Bool {
        w.count >= 2 && w.allSatisfy { $0.isLetter || $0 == "'" } && swipeCodes(w).count >= 2
    }

    /// `count` distinct words (by lowercase spelling), drawn without replacement with probability
    /// proportional to their frequency (Efraimidis–Spirakis keys).
    static func sampleWords(_ d: V1Dictionary, count: Int, seed: UInt64, excluding: Set<String> = []) -> [String] {
        var rng = TestSupport.SplitMix(seed: seed)
        var keyed: [(key: Double, word: String)] = []
        for (i, w) in d.words.enumerated() where isGlideable(w) {
            let u = max(Double(rng.next() % 1_000_000_007) / 1_000_000_007, 1e-12)
            keyed.append((log(-log(u)) - Double(d.logProb[i]), w))
        }
        keyed.sort { $0.key < $1.key }
        var seen = excluding, out: [String] = []
        for k in keyed where out.count < count { if seen.insert(k.word.lowercased()).inserted { out.append(k.word) } }
        return out
    }

    /// `count` words drawn with replacement in proportion to frequency: running text.
    static func sampleTokens(_ d: V1Dictionary, count: Int, seed: UInt64) -> [String] {
        var words: [String] = [], cumulative: [Double] = [], total = 0.0
        for (i, w) in d.words.enumerated() where isGlideable(w) {
            total += exp(Double(d.logProb[i]))
            words.append(w); cumulative.append(total)
        }
        var rng = TestSupport.SplitMix(seed: seed)
        return (0..<count).map { _ in
            let u = Double(rng.next() % 1_000_000_007) / 1_000_000_007 * total
            var lo = 0, hi = cumulative.count - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                if cumulative[mid] < u { lo = mid + 1 } else { hi = mid }
            }
            return words[lo]
        }
    }

    // MARK: Running text

    struct Token {
        let word: String
        let context: TypingContext
        /// The words up to the next punctuation mark, this one first.
        let run: [String]
    }

    /// `~/projects/umlaut-corpora/bench/<lang>_sentences.txt`, held out from the packs' corpus; empty when it isn't there.
    static func sentences(_ language: KeyboardLanguage) -> [String] {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("projects/umlaut-corpora/bench/\(language.rawValue)_sentences.txt")
        return ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// Every word of a sentence with what stands before it, as the text session would pass it on.
    static func tokens(_ sentence: String) -> [Token] {
        let marks = CharacterSet(charactersIn: ".,;:!?…\"„“”«»‚‘()[]–—-")
        var words: [(text: String, closes: Bool)] = []
        var out: [(Int, TypingContext)] = [], context: [String] = []
        for part in sentence.replacingOccurrences(of: "’", with: "'").split(separator: " ") {
            let word = part.trimmingCharacters(in: marks)
            let tail = part.reversed().prefix { String($0).rangeOfCharacter(from: marks) != nil }
            if !word.isEmpty {
                out.append((words.count, TypingContext(context)))
                words.append((word, !tail.isEmpty))
                context.append(word)
            }
            if tail.contains(where: { ".!?…:".contains($0) }) { context = [] } else if tail.contains(",") { context.append(",") }
        }
        return out.map { i, context in
            let end = words[i...].firstIndex { $0.closes } ?? words.count - 1
            return Token(word: words[i].text, context: context, run: words[i...end].map(\.text))
        }
    }

    // MARK: Paths

    /// The space bar that belongs to `KeyMap.reference`.
    static func spaceBar(_ language: KeyboardLanguage) -> CGRect {
        KeyboardGeometry(layout: language.layout(for: .letters), size: CGSize(width: 390, height: 216)).keyFrames.first { $0.key.action == .space }!.frame
    }

    /// Straight lines through the key centres with jitter: what a careful finger would draw.
    static func syntheticPath(for word: String, keyMap: KeyMap, jitter: CGFloat = 0, seed: UInt64 = 1, overshootEnd: CGFloat = 0) -> [CGPoint] {
        var rng = TestSupport.SplitMix(seed: seed)
        var centers = swipeCodes(word).map { keyMap.centers[Int($0)] }
        guard centers.count >= 2 else { return centers }
        if overshootEnd > 0 {
            let a = centers[centers.count - 2], b = centers[centers.count - 1], d = hypot(b.x - a.x, b.y - a.y)
            if d > 0 { centers[centers.count - 1] = CGPoint(x: b.x + (b.x - a.x) / d * overshootEnd, y: b.y + (b.y - a.y) / d * overshootEnd) }
        }
        var out: [CGPoint] = []
        for (a, b) in zip(centers, centers.dropFirst()) {
            let steps = max(4, Int(hypot(b.x - a.x, b.y - a.y) / 6))
            for s in 0..<steps {
                let t = CGFloat(s) / CGFloat(steps)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t + rng.jitter(jitter), y: a.y + (b.y - a.y) * t + rng.jitter(jitter)))
            }
        }
        out.append(centers[centers.count - 1])
        return out
    }
}
