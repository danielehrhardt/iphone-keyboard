import XCTest
import UmlautLayout
@testable import UmlautLanguage

/// Accuracy and speed on the shipping packs and the development set of simulated touches. Prints
/// lines starting with "BENCH". The test set (`*_shift.tsv`) belongs to `typebench`, at the end.
final class TypingBenchmark: XCTestCase {

    private func pack(_ language: KeyboardLanguage) throws -> LanguagePack {
        guard let pack = TestSupport.bundledPack(language) else { throw XCTSkip("no language packs") }
        return pack
    }

    private func report(_ name: String, _ lines: [TypingReplay.Line], _ packs: [LanguagePack]) throws -> TypingReplay.Score {
        guard !lines.isEmpty else { throw XCTSkip("no touches") }
        let s = TypingReplay.score(lines, packs)
        print(String(format: "BENCH %@: words right %.2f %%, with case %.2f %%, in the strip %.2f %%, %d words",
                     name, 100 * s.right, 100 * s.rightWithCase, 100 * s.strip, s.words))
        return s
    }

    func testAccuracy() throws {
        let de = try pack(.german), en = try pack(.english)
        for (style, wanted) in [("clean", 0.97), ("normal", 0.955), ("sloppy", 0.89)] {
            let lines = TypingReplay.lines("de_dev_\(style)", limit: 700)
            let one = try report("de \(style)", lines, [de]), two = try report("de \(style), both packs", lines, [de, en])
            XCTAssertGreaterThan(one.right, wanted)
            XCTAssertGreaterThan(two.right, one.right - 0.015)
            _ = try report("en \(style), both packs", TypingReplay.lines("en_dev_\(style)", limit: 700), [en, de])
        }
    }

    /// Typed without a miss: what still changes are false corrections.
    func testFalseCorrections() throws {
        let de = try pack(.german), en = try pack(.english)
        XCTAssertGreaterThan(try report("de without a miss", TypingReplay.cleanLines("de_dev_sentences", limit: 1000), [de]).right, 0.997)
        XCTAssertGreaterThan(try report("de without a miss, both packs", TypingReplay.cleanLines("de_dev_sentences", limit: 1000), [de, en]).right, 0.997)
        XCTAssertGreaterThan(try report("en without a miss, both packs", TypingReplay.cleanLines("en_dev_sentences", limit: 1000), [en, de]).right, 0.997)
    }

    func testLatency() throws {
        let packs = [try pack(.german), try pack(.english)]
        let lines = TypingReplay.lines("de_dev_normal", limit: 400)
        guard !lines.isEmpty else { throw XCTSkip("no touches") }
        let times = TypingReplay.score(lines, packs, threads: 1, measuring: true).times.sorted()
        let mean = times.reduce(0, +) / Double(times.count), p99 = times[times.count * 99 / 100]
        print(String(format: "BENCH per key, both packs (hit test, append, reading, letterPrior; CPU time): mean %.3f ms, p50 %.3f, p99 %.3f, max %.3f, %d keys",
                     mean, times[times.count / 2], p99, times.last!, times.count))
        XCTAssertLessThan(mean, 0.15)
        XCTAssertLessThan(p99, 0.5)
    }
}
