import XCTest
import UmlautLayout
@testable import UmlautLanguage

/// Coordinate descent over `Typist.Parameters` on the development set.
/// Runs only when asked: `UMLAUT_TUNE=1 swift test … --filter TypingTuning`; the values it prints
/// go into `Typist+Parameters.swift` by hand. `UMLAUT_TUNE=sigmaX,knownMargin` limits it to those.
final class TypingTuning: XCTestCase {

    nonisolated(unsafe) private static let knobs: [(name: String, path: WritableKeyPath<Typist.Parameters, Float>, step: Float)] = [
        ("sigmaX", \.sigmaX, 0.02), ("sigmaY", \.sigmaY, 0.02), ("neighbourKey", \.neighbourKey, 0.7), ("completionVeto", \.completionVeto, 1), ("wrongLetter", \.wrongLetter, 1), ("umlautForBase", \.umlautForBase, 0.5), ("digraph", \.digraph, 0.5),
        ("skippedLetter", \.skippedLetter, 0.5), ("skippedDouble", \.skippedDouble, 0.5), ("extraLetter", \.extraLetter, 0.5), ("doubledLetter", \.doubledLetter, 0.5),
        ("swappedLetters", \.swappedLetters, 0.5), ("missedSpace", \.missedSpace, 0.5), ("unseenPair", \.unseenPair, 1), ("smallSecond", \.smallSecond, 0.7), ("needlessCapital", \.needlessCapital, 1), ("capitalSpace", \.capitalSpace, 0.5), ("innerCapital", \.innerCapital, 1), ("joinMargin", \.joinMargin, 0.5), ("spaceReach", \.spaceReach, 1), ("compoundJoint", \.compoundJoint, 0.75),
        ("sharpS", \.sharpS, 0.2), ("plainS", \.plainS, 0.5), ("accent", \.accent, 0.3), ("casing", \.casing, 0.2),
        ("languageModelWeight", \.languageModelWeight, 0.05), ("completion", \.completion, 0.5), ("completionPerLetter", \.completionPerLetter, 0.1),
        ("unknownWord", \.unknownWord, 0.75), ("characterModelWeight", \.characterModelWeight, 0.07), ("unknownCapitalized", \.unknownCapitalized, 0.5),
        ("unknownMargin", \.unknownMargin, 0.5), ("variantMargin", \.variantMargin, 0.5), ("knownMargin", \.knownMargin, 0.5), ("knownVariantMargin", \.knownVariantMargin, 0.5),
        ("languageStep", \.languageStep, 0.4), ("languageDecay", \.languageDecay, 0.07), ("languageBound", \.languageBound, 0.6),
    ]

    func testTune() throws {
        guard let wanted = ProcessInfo.processInfo.environment["UMLAUT_TUNE"] else { throw XCTSkip("only on request") }
        guard let de = TestSupport.bundledPack(.german), let en = TestSupport.bundledPack(.english) else { throw XCTSkip("no language packs") }
        let names = Set(wanted.split(separator: ",").map(String.init))
        func touches(_ language: String, _ style: String) -> [TypingReplay.Line] { TypingReplay.lines("\(language)_dev_\(style)", limit: 500) }
        let german = touches("de", "normal"), english = touches("en", "normal")
        /// Three German sentences, three English ones, and so on.
        let mixed = stride(from: 0, to: min(german.count, english.count) - 2, by: 3).flatMap { german[$0..<($0 + 3)] + english[$0..<($0 + 3)] }
        let sloppy: [(lines: [TypingReplay.Line], packs: [LanguagePack], weight: Double)] = [
            (touches("de", "clean"), [de], 0.6), (german, [de], 1), (touches("de", "sloppy"), [de], 0.5), (german, [de, en], 1), (touches("de", "sloppy"), [de, en], 0.3),
            (mixed, [de, en], 0.6), (touches("en", "clean"), [en, de], 0.3), (english, [en, de], 0.7), (touches("en", "sloppy"), [en, de], 0.3),
        ]
        let clean: [(lines: [TypingReplay.Line], packs: [LanguagePack], weight: Double)] = [
            (TypingReplay.cleanLines("de_dev_sentences", limit: 500), [de], 1), (TypingReplay.cleanLines("de_dev_sentences", limit: 500), [de, en], 1),
            (TypingReplay.cleanLines("en_dev_sentences", limit: 500), [en, de], 0.5),
        ]
        /// Percent of the words right, less a penalty for changes to text typed without a miss.
        func value(_ p: Typist.Parameters) -> Double {
            func mean(_ sets: [(lines: [TypingReplay.Line], packs: [LanguagePack], weight: Double)], _ measure: (TypingReplay.Score) -> Double) -> Double {
                sets.reduce(0) { $0 + $1.weight * measure(TypingReplay.score($1.lines, $1.packs, p)) } / sets.reduce(0) { $0 + $1.weight }
            }
            return 100 * (mean(sloppy) { 0.8 * $0.right + 0.2 * $0.rightWithCase } - 1.5 * mean(clean) { 1 - $0.right + 2 * max(0, 0.997 - $0.right) })
        }
        var best = Typist.Parameters(), top = value(best)
        print("TUNE start \(top)")
        for round in 1...2 {
            for knob in Self.knobs where names.contains("1") || names.contains(knob.name) {
                for direction: Float in [1, -1] {
                    var improved = false
                    while true {
                        var p = best
                        p[keyPath: knob.path] += direction * knob.step / Float(round)
                        let v = value(p)
                        guard v > top + 0.002 else { break }
                        best = p; top = v; improved = true
                        print(String(format: "TUNE %@ = %.3f → %.3f", knob.name, p[keyPath: knob.path], v))
                    }
                    if improved { break }
                }
            }
        }
        for knob in Self.knobs { print(String(format: "TUNE final %@: Float = %.3f", knob.name, best[keyPath: knob.path])) }
    }
}
