import CoreGraphics
import Foundation
import UmlautLayout
@testable import UmlautLanguage

/// Replays the simulated touches of `Tools/bench/make_taps.py` through the hit test and an engine
/// and counts the words that come out right. Nobody looks at the screen or deletes anything. A
/// text session without a document; `typebench` runs the real one.
struct TypingReplay {

    struct Touch { var point: CGPoint; var key: Character }
    struct Line { var words: [String]; var touches: [Touch] }

    struct Score {
        var words = 0, wrong = 0, wrongWithCase = 0
        /// Words that arrived in one piece, and those of them that stood in the strip at the end.
        var whole = 0, inStrip = 0
        var times: [Double] = []

        var right: Double { 1 - Double(wrong) / Double(max(words, 1)) }
        var rightWithCase: Double { 1 - Double(wrongWithCase) / Double(max(words, 1)) }
        var strip: Double { Double(inStrip) / Double(max(whole, 1)) }

        static func += (a: inout Score, b: Score) {
            a.words += b.words; a.wrong += b.wrong; a.wrongWithCase += b.wrongWithCase
            a.whole += b.whole; a.inStrip += b.inStrip; a.times += b.times
        }
    }

    /// Everybody types on the German layout, English too: that is what mixing languages means.
    static let geometry = KeyboardGeometry(layout: GermanLayouts.letters(options: LayoutOptions(showsEmojiKey: true, showsCommaKey: true, emojiOnCommaKey: true)),
                                           size: CGSize(width: 390, height: 216))
    static let keyMap = KeyMap(geometry: geometry)!

    // MARK: Lines

    private static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("projects/umlaut-corpora/bench")

    private static func words(_ s: String) -> [String] {
        s.replacingOccurrences(of: "ß", with: "ss").split { " ,.".contains($0) }.map(String.init)
    }

    /// `<sentence>\t<x>,<y>,<key> …`; empty when the file isn't there.
    static func lines(_ name: String, limit: Int = .max) -> [Line] {
        guard let text = try? String(contentsOf: directory.appendingPathComponent(name + ".tsv"), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").prefix(limit).map { line in
            let fields = line.split(separator: "\t")
            return Line(words: words(String(fields[0])), touches: fields[1].split(separator: " ").map {
                let parts = $0.split(separator: ",", maxSplits: 2)
                return Touch(point: CGPoint(x: Double(parts[0])!, y: Double(parts[1])!), key: parts[2].first!)
            })
        }
    }

    /// Sentences typed without a single miss, capitals and ß included: whatever changes is damage.
    static func cleanLines(_ name: String, limit: Int = .max) -> [Line] {
        guard let text = try? String(contentsOf: directory.appendingPathComponent(name + ".txt"), encoding: .utf8) else { return [] }
        let space = geometry.keyFrames.first { $0.key.action == .space }!.center
        return text.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .!?")) }
            .filter { $0.count > 8 && $0.allSatisfy { KeyAlphabet.letters.contains(Character($0.lowercased())) || "ß ,".contains($0) } }
            .prefix(limit).map { sentence in
                var touches: [Touch] = []
                for (i, c) in sentence.enumerated() {
                    if c.isUppercase, i > 0 { touches.append(Touch(point: .zero, key: "^")) }
                    switch c {
                    case " ": touches.append(Touch(point: space, key: "_"))
                    case ",", "ß": touches.append(Touch(point: .zero, key: c))
                    default:
                        let center = keyMap.centers[Int(KeyAlphabet.code(for: c)!)]
                        touches.append(Touch(point: CGPoint(x: center.x, y: center.y + 2), key: Character(c.lowercased())))
                    }
                }
                return Line(words: words(sentence), touches: touches)
            }
    }

    // MARK: Typing

    static func type(_ line: Line, into engine: TypingEngine, measuring: Bool = false) -> Score {
        var score = Score(words: line.words.count)
        var context = TypingContext(), before = TypingContext(), shift = true
        var literal = "", isWhole = true, out: [String] = []
        // Where no space was missed the touches fall into as many groups as there are words.
        let groups = line.touches.split { "_,.".contains($0.key) }.count
        var group = 0
        engine.beginWord(context)
        func end(whole: Bool = true) {
            if !literal.isEmpty {
                let reading = engine.reading, correction = reading.correction, result = correction?.text ?? literal
                if isWhole, whole, groups == line.words.count {
                    score.whole += 1
                    let others = reading.candidates.map(\.text).filter { $0.lowercased() != result.lowercased() }
                    let strip = correction == nil ? [literal] + others.prefix(2) : [literal, result] + others.prefix(1)
                    if strip.contains(where: { $0.lowercased().replacingOccurrences(of: "ß", with: "ss") == line.words[group].lowercased() }) { score.inStrip += 1 }
                }
                if correction?.kind == .joined { out.removeLast(); context = before }
                for part in result.split(separator: " ").map(String.init) {
                    engine.commit(part, after: context)
                    before = context
                    context = TypingContext(context.words + [part])
                }
                out.append(result)
            }
            engine.beginWord(context)
            literal = ""; isWhole = whole
        }
        for (i, touch) in line.touches.enumerated() {
            defer { if "_,.".contains(touch.key), i > 0, !"_,.".contains(line.touches[i - 1].key) { group += 1 } }
            switch touch.key {
            case "^": shift = true; continue
            case "ß":
                literal.append("ß")
                engine.append(Tap("ß"))
                continue
            case ",", ".":
                end()
                context = touch.key == "," ? TypingContext(context.words + [","]) : TypingContext()
                shift = touch.key == "."
                engine.beginWord(context)
                continue
            default: break
            }
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let key = geometry.keyFrame(at: touch.point, prior: engine.letterPrior, offsets: .neutral)!.key
            if key.action == .space {
                if !literal.isEmpty { engine.endWord(withSpaceAt: touch.point) }
                end(whole: touch.key == "_")
            } else if key.isLetter, let c = key.character {
                if touch.key == "_" { isWhole = false }
                let c = shift ? Character(c.uppercased()) : c
                shift = false
                literal.append(c)
                engine.append(Tap(c, at: touch.point))
                if measuring { _ = engine.reading }
            } else if key.action == .backspace, !literal.isEmpty {
                literal.removeLast()
                engine.removeLast()
            }
            if measuring {
                _ = engine.letterPrior
                score.times.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6)
            }
        }
        end()
        let got = words(out.joined(separator: " "))
        score.wrong = distance(line.words.map { $0.lowercased() }, got.map { $0.lowercased() })
        score.wrongWithCase = distance(line.words, got)
        return score
    }

    /// Edit distance over words.
    private static func distance(_ a: [String], _ b: [String]) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (x == y ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }

    /// Types all lines on a few threads, each with a typist of its own that takes a dozen lines in
    /// a row: the balance of the languages carries over from one to the next.
    static func score(_ lines: [Line], _ packs: [LanguagePack], _ parameters: Typist.Parameters = .init(), threads: Int = 4, measuring: Bool = false) -> Score {
        let lock = NSLock()
        nonisolated(unsafe) var total = Score()
        nonisolated(unsafe) var next = 0
        DispatchQueue.concurrentPerform(iterations: threads) { _ in
            let typist = Typist(packs: packs, personal: PersonalDictionary(fileURL: nil), parameters: parameters)
            typist.keyMap = keyMap
            typist.learnsWords = false
            var mine = Score()
            while true {
                let start = lock.withLock { next += 12; return next - 12 }
                guard start < lines.count else { break }
                for line in lines[start..<min(start + 12, lines.count)] { mine += type(line, into: typist, measuring: measuring) }
            }
            lock.withLock { total += mine }
        }
        return total
    }
}
