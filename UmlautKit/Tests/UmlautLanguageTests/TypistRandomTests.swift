import CoreGraphics
import XCTest
import UmlautLayout
@testable import UmlautLanguage

/// Random typing, the same on every run: words, slips onto shift and the space bar, backspace,
/// glides, learning and forgetting in any order. However a word came about, it reads like one
/// typed at once, unless the balance of the languages or what the user writes changed meanwhile.
final class TypistRandomTests: XCTestCase {

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func one(in n: Int) -> Bool { Int.random(in: 0..<n, using: &self) == 0 }
    }

    /// A letter for a touch on another key, before the letter at `position`.
    private struct Slip { var miss: Miss; var position: Int }

    func testSmallPacks() {
        for seed in 1...4 { run([TypistTests.german, TypistTests.english], seed: UInt64(seed), words: 1500) }
    }

    func testRealPacks() throws {
        let packs = [KeyboardLanguage.german, .english].compactMap(TestSupport.bundledPack)
        guard packs.count == 2 else { throw XCTSkip("no language packs") }
        run(packs, seed: 5, words: 1500)
    }

    private func run(_ packs: [LanguagePack], seed: UInt64, words: Int) {
        var dice = Dice(state: seed)
        let personal = PersonalDictionary(fileURL: nil)
        let typist = Typist(packs: packs, personal: personal), map = KeyMap.reference()
        typist.keyMap = map
        let texts = TypistTests.sentences.flatMap { $0.split(separator: " ").map(String.init) }
        let odd: [Character] = ["🙂", "ñ", "ß", "'", "-", "3", "ж", "Ü"]
        var context = TypingContext()

        func near(_ letter: Character, by reach: CGFloat, below: CGFloat = 0) -> CGPoint {
            let c = map.centers[Int(KeyAlphabet.code(for: letter)!)]
            return CGPoint(x: c.x + .random(in: -reach...reach, using: &dice) * map.pitchX,
                           y: c.y + (below + .random(in: -reach...reach, using: &dice)) * map.pitchY)
        }
        func anyLetter() -> Character { KeyAlphabet.letters[Int.random(in: 0..<KeyAlphabet.count, using: &dice)] }
        func anyWord() -> String {
            if dice.one(in: 4) { return String((0..<Int.random(in: 1...12, using: &dice)).map { _ in anyLetter() }) }
            if dice.one(in: 30) { return String(repeating: "e", count: 60) }
            let word = texts.randomElement(using: &dice)!
            return dice.one(in: 5) ? word + texts.randomElement(using: &dice)! : word
        }
        for _ in 0..<words {
            var taps: [Tap] = [], slip: Slip?, isComparable = true
            typist.beginWord(context)
            if dice.one(in: 6) { typist.commit(anyWord(), after: context); isComparable = false }
            for (i, c) in anyWord().enumerated() {
                if slip == nil, dice.one(in: i == 0 ? 4 : 40) {
                    let miss = i > 0 || dice.one(in: 2)
                        ? Miss(.shift, at: near("s", by: 0.2, below: 0.6), after: context)
                        : Miss(.space, at: near("n", by: 0.2, below: 0.6), after: TypingContext(["das", "ist"]))
                    typist.mayHaveMissed(miss)
                    slip = Slip(miss: miss, position: taps.count)
                }
                let tap = dice.one(in: 40) ? Tap(odd.randomElement(using: &dice)!) : Tap(c, at: KeyAlphabet.code(for: c) == nil ? nil : near(c, by: 0.35))
                typist.append(tap)
                taps.append(tap)
                // Such a character ends the reading with the slip, deleted or not.
                if tap.point == nil, slip != nil { isComparable = false }
                if dice.one(in: 12) {
                    for _ in 0..<min(taps.count, Int.random(in: 1...3, using: &dice)) { typist.removeLast(); taps.removeLast() }
                    if let position = slip?.position, taps.count <= position { slip = nil }
                }
                if dice.one(in: 15) {
                    // Learned the second time, and nothing either language knows.
                    let new = "x" + String((0..<8).map { _ in anyLetter() })
                    for _ in 0..<2 { typist.commit(new, after: TypingContext()) }
                }
                if dice.one(in: 60) { typist.commit(anyWord(), after: context); isComparable = false }
                if dice.one(in: 200) { personal.remove(texts.randomElement(using: &dice)!); isComparable = false }
                if dice.one(in: 300) { typist.setSupplementaryWords([anyWord(), anyWord()]); isComparable = false }
                if dice.one(in: 100) {
                    _ = typist.glide((0..<20).map { _ in near(anyLetter(), by: 0.5) }, times: nil, context: context, limit: 2)
                }
                if dice.one(in: 3) { _ = typist.reading }
            }
            let result = typist.reading
            if isComparable, result.correction?.kind != .joined, !taps.isEmpty { compare(typist, taps, slip, context, seed) }
            let typed = String(taps.map(\.character))
            typist.endWord(withSpaceAt: near(["n", "b", "v", "g"].randomElement(using: &dice)!, by: 0.25, below: 0.65))
            if result.correction != nil, dice.one(in: 8) { typist.rejectCorrection(of: typed) }
            for part in (result.correction?.text ?? typed).split(separator: " ").map(String.init) {
                typist.commit(part, after: context)
                context = dice.one(in: 8) ? TypingContext() : TypingContext(context.words + [part])
            }
        }
    }

    /// Types the word once more, in one go.
    private func compare(_ typist: Typist, _ taps: [Tap], _ slip: Slip?, _ context: TypingContext, _ seed: UInt64) {
        func summary() -> [String] {
            let r = typist.reading
            return [r.literal, r.correction?.text ?? "-", "\(r.isKnown)"] + r.candidates.prefix(3).map { "\($0.text) \(Int(($0.confidence * 20).rounded()))" }
        }
        let first = summary()
        typist.beginWord(context)
        for (i, tap) in taps.enumerated() {
            if let slip, slip.position == i { typist.mayHaveMissed(slip.miss) }
            typist.append(tap)
        }
        XCTAssertEqual(first, summary(), "seed \(seed)")
    }
}
