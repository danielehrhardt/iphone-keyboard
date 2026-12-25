import XCTest
import UmlautLayout
@testable import UmlautLanguage

/// Accuracy and speed of the glide decoder. Run in release:
/// `swift test -c release -Xswiftc -enable-testing --filter GlideBenchmark`
///
/// `v1 words` is v1's `RealisticSwipeBenchmark`: the same word lists, word sets and gestures, no
/// context, so the numbers compare directly with v1's (top-1 / top-3):
///
///                 TEST            TOKENS          SLOPPY          HAND            TRAIN
///     de  v1      0.963 / 0.999   0.963 / 1.000   0.880 / 0.973   0.971 / 1.000   0.951 / 0.999
///         v2      0.962 / 0.997   0.968 / 1.000   0.913 / 0.977   0.969 / 1.000   0.940 / 0.998
///     en  v1      0.969 / 1.000   0.968 / 0.998   0.883 / 0.977   0.989 / 1.000   0.957 / 1.000
///         v2      0.963 / 0.999   0.968 / 1.000   0.913 / 0.987   1.000 / 1.000   0.952 / 0.991
///
/// `text` glides held-out sentences word by word, each word with what stands before it, `spaces`
/// glides two to four words of them without lifting. Both use the bundled packs when they are
/// there, v1's lists otherwise. Only every second sentence counts here; the others are for tuning.
///
///                 text            text sloppy     spaces          spaces sloppy
///     de          0.980 / 0.999   0.953 / 0.993   0.902 / 0.967   0.763 / 0.870
///     en          0.975 / 0.997   0.948 / 0.990   0.888 / 0.958   0.742 / 0.805
///
/// Simulated fingers are tidier than real ones, so the weights were tuned 70:30 on glides of real
/// people and simulated text: the public dataset of swipe.futo.org (MIT licence, not part of this
/// repository). On sessions that weren't tuned on, v1 gets 0.835 / 0.909 of the German and 0.852 /
/// 0.927 of the English words, v2 0.937 / 0.986 and 0.939 / 0.984. That is where the small loss on
/// the clean sets above comes from: a decoder that trusts real fingers less trusts tidy ones less.
final class GlideBenchmark: XCTestCase {

    private struct Glide {
        let target: String, path: [CGPoint], times: [TimeInterval], context: TypingContext
        var spaceBar: CGRect?
    }

    private struct Score {
        var first = 0, three = 0, cased = 0, count = 0, total = 0.0, slowest = 0.0
        var rate1: Double { Double(first) / Double(max(1, count)) }
        var rate3: Double { Double(three) / Double(max(1, count)) }
        var mean: Double { total / Double(max(1, count)) }
    }

    @discardableResult
    private func measure(_ name: String, _ decoder: GlideDecoder, _ keys: KeyMap, _ glides: [Glide]) -> Score {
        var s = Score()
        for g in glides {
            // Time on the CPU: other processes on a busy Mac don't count.
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let out = decoder.glide(g.path, times: g.times, keyMap: keys, context: g.context, limit: 4, spaceBar: g.spaceBar).map(\.text)
            let ms = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
            s.total += ms; s.slowest = max(s.slowest, ms); s.count += 1
            let rank = out.firstIndex { $0.lowercased() == g.target.lowercased() }
            if rank == 0 { s.first += 1 }
            if let rank, rank < 3 { s.three += 1 }
            if out.first == g.target { s.cased += 1 }
        }
        print("BENCH glide \(name.padding(toLength: 28, withPad: " ", startingAt: 0))",
              String(format: "top1=%.3f top3=%.3f cased=%.3f n=%d mean=%.3fms max=%.2fms", s.rate1, s.rate3, Double(s.cased) / Double(max(1, s.count)), s.count, s.mean, s.slowest))
        return s
    }

    // MARK: v1's benchmark

    private func glides(_ words: [String], _ keys: KeyMap, variants: Int, seed: UInt64, sloppiness: CGFloat = 1) -> [Glide] {
        var simulator = GestureSimulator(keyMap: keys)
        simulator.sloppiness = sloppiness
        return words.enumerated().flatMap { i, w in
            (0..<variants).map { v in
                let g = simulator.gesture(for: w, seed: seed &* 1_000_003 &+ UInt64(i) &* 7919 &+ UInt64(v) &* 104_729)
                // Words no pack knows: nothing is known about the context, not even a sentence start.
                return Glide(target: w, path: g.map(\.point), times: g.map(\.time), context: TypingContext(["§", "§"]))
            }
        }
    }

    private func compareWithV1(_ language: KeyboardLanguage, test: (Double, Double), sloppy: (Double, Double)) throws {
        guard let v1 = GlideTestSupport.V1Dictionary.load(language) else { throw XCTSkip("v1's word lists aren't here") }
        let keys = KeyMap.reference(language: language), hand = language == .german ? GlideTestSupport.germanHandWords : GlideTestSupport.englishHandWords
        let testWords = GlideTestSupport.sampleWords(v1, count: 300, seed: 0x7E57)
        let trainWords = GlideTestSupport.sampleWords(v1, count: 300, seed: 0x7EA1, excluding: Set((testWords + hand).map { $0.lowercased() }))
        let sets = [("TEST", glides(testWords, keys, variants: 3, seed: 1)),
                    ("TOKENS", glides(GlideTestSupport.sampleTokens(v1, count: 400, seed: 0x70CE5), keys, variants: 1, seed: 3)),
                    ("SLOPPY", glides(testWords, keys, variants: 1, seed: 4, sloppiness: 1.6)),
                    ("HAND", glides(hand, keys, variants: 3, seed: 2)),
                    ("TRAIN", glides(trainWords, keys, variants: 3, seed: 1))]
        var packs = [("v1 words", v1.pack)]
        if let bundled = TestSupport.bundledPack(language) { packs.append(("bundled", bundled)) }
        for (name, pack) in packs {
            let decoder = GlideDecoder(packs: [pack])
            var scores: [String: Score] = [:]
            for (set, items) in sets { scores[set] = measure("\(language.rawValue) \(name) \(set)", decoder, keys, items) }
            guard name == "v1 words", let t = scores["TEST"], let s = scores["SLOPPY"] else { continue }
            XCTAssertGreaterThan(t.rate1, test.0); XCTAssertGreaterThan(t.rate3, test.1)
            XCTAssertGreaterThan(s.rate1, sloppy.0); XCTAssertGreaterThan(s.rate3, sloppy.1)
            XCTAssertLessThan(t.mean, 0.5, "mean ms per glide")
        }
    }

    // A little below the recorded numbers, so that only a real regression fails.
    func testGermanAgainstV1() throws { try compareWithV1(.german, test: (0.95, 0.99), sloppy: (0.90, 0.965)) }
    func testEnglishAgainstV1() throws { try compareWithV1(.english, test: (0.95, 0.99), sloppy: (0.89, 0.965)) }

    // MARK: Running text

    private func text(_ language: KeyboardLanguage) throws {
        let sentences = GlideTestSupport.sentences(language).enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        guard !sentences.isEmpty else { throw XCTSkip("no held-out sentences") }
        let bundled = TestSupport.bundledPack(language)
        guard let pack = bundled ?? GlideTestSupport.V1Dictionary.load(language)?.pack else { throw XCTSkip("no pack") }
        let name = language.rawValue + (bundled == nil ? " v1 words" : " bundled")
        let keys = KeyMap.reference(language: language), bar = GlideTestSupport.spaceBar(language), decoder = GlideDecoder(packs: [pack])
        let tokens = sentences.flatMap(GlideTestSupport.tokens).filter { GlideTestSupport.isGlideable($0.word) }
        let known = tokens.filter { !pack.casings(of: $0.word).isEmpty }.prefix(4000)
        print(String(format: "BENCH glide \(name) knows %.3f of the words", Double(tokens.filter { !pack.casings(of: $0.word).isEmpty }.count) / Double(tokens.count)))

        for (label, sloppiness, seed) in [("", 1, 21), (" sloppy", 1.6, 22)] as [(String, CGFloat, UInt64)] {
            var simulator = GestureSimulator(keyMap: keys)
            simulator.sloppiness = sloppiness
            let words = known.enumerated().map { i, t in
                let g = simulator.gesture(for: t.word, seed: seed &* 1_000_003 &+ UInt64(i) &* 7919)
                return Glide(target: t.word, path: g.map(\.point), times: g.map(\.time), context: t.context)
            }
            measure("\(name) text\(label)", decoder, keys, words)
            // The same glides with the space bar in play: none of them may fall apart.
            measure("\(name) text+bar\(label)", decoder, keys, words.map { var g = $0; g.spaceBar = bar; return g })
            // Both languages enabled, the tracker leaning towards this one.
            if let german = TestSupport.bundledPack(.german), let english = TestSupport.bundledPack(.english) {
                let two = GlideDecoder(packs: [german, english], weights: { language == .german ? [-0.1, -2.3] : [-2.3, -0.1] })
                let s = measure("\(name) text 2 packs\(label)", two, keys, words)
                XCTAssertGreaterThan(s.rate3, 0.97)
            }

            var phrases: [Glide] = []
            for (i, s) in sentences.enumerated() where phrases.count < 600 {
                guard let t = GlideTestSupport.tokens(s).first(where: { $0.run.count > 1 }) else { continue }
                let run = Array(t.run.prefix(2 + i % 3))
                guard run.allSatisfy({ !pack.casings(of: $0).isEmpty && $0.allSatisfy { $0.isLetter || $0 == "'" } }) else { continue }
                let g = simulator.gesture(for: run, spaceBar: bar, seed: seed &* 1_000_003 &+ UInt64(i) &* 7919)
                phrases.append(Glide(target: run.joined(separator: " "), path: g.map(\.point), times: g.map(\.time), context: t.context, spaceBar: bar))
            }
            measure("\(name) spaces\(label)", decoder, keys, phrases)
        }
    }

    func testGermanText() throws { try text(.german) }
    func testEnglishText() throws { try text(.english) }
}
