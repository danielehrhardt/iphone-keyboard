import XCTest
import UmlautLayout
@testable import UmlautLanguage

final class GlideDecoderTests: XCTestCase {

    private static let german: LanguagePack = {
        let everyday = """
        hallo danke heute morgen schön machen kommen wirklich zusammen eigentlich natürlich später essen können gut ja wir vielleicht \
        wahrscheinlich haben sein nicht auch noch dann denn wenn war waren wieder immer gehen sehen zu es in an du er so das dass ist mit auf \
        den von sie wie was bei nur am im um da wo ab über öfter ähnlich bin hab nach viel yacht vom xaver
        """.split(whereSeparator: \.isWhitespace).map(String.init)
        let nouns = """
        Freunde Arbeit Familie Problem Woche Leben Kinder Straße Zeit Wochenende Schule Geburtstag Haus Wasser Essen Übung Post Nacht Mann Bahn
        """.split(whereSeparator: \.isWhitespace).map(String.init)
        var counts: [String: Int] = [:]
        for w in everyday { counts[w] = 30 }
        for w in nouns { counts[w] = 10 }
        return try! TestSupport.pack(.german, sentences: ["ich bin da", "ich bin müde", "wir können sie sehen", "können Sie kommen", "können Sie helfen",
                                                          "das Essen ist gut", "wir essen heute", "ich habe viel zu viel zu tun"],
                                     extra: counts, flags: Dictionary(uniqueKeysWithValues: nouns.map { ($0, WordFlags.noun) }))
    }()

    private static let english: LanguagePack = {
        var counts: [String: Int] = [:]
        for w in "the and you that this with have hello thanks morning good time house water word world war hand would there I a".split(separator: " ") { counts[String(w)] = 30 }
        return try! TestSupport.pack(.english, sentences: ["this is a test", "I am here", "it was a good morning"], extra: counts)
    }()

    private let keys = KeyMap.reference(language: .german)
    private let bar = GlideTestSupport.spaceBar(.german)
    private let midSentence = TypingContext(["und"])
    private let decoder = GlideDecoder(packs: [german])

    private func top(_ word: String, jitter: CGFloat = 0, seed: UInt64 = 1, overshoot: CGFloat = 0, after: [String] = ["und"], limit: Int = 4) -> [String] {
        let path = GlideTestSupport.syntheticPath(for: word, keyMap: keys, jitter: jitter, seed: seed, overshootEnd: overshoot)
        return decoder.glide(path, times: nil, keyMap: keys, context: TypingContext(after), limit: limit).map(\.text)
    }

    // MARK: One word

    func testCleanPathsGiveTheWord() {
        for w in ["hallo", "danke", "morgen", "schön", "können", "Straße", "wir", "Zeit", "vielleicht", "Wochenende", "gut", "ja"] {
            XCTAssertEqual(top(w).first, w, "\(top(w))")
        }
    }

    func testJitteredPathsStayRobust() {
        let words = ["hallo", "danke", "heute", "morgen", "schön", "machen", "kommen", "Freunde", "Arbeit", "wirklich",
                     "zusammen", "eigentlich", "natürlich", "Familie", "Problem", "später", "Woche", "Leben", "Kinder", "wieder"]
        var hits = 0
        for w in words { for seed in 1...5 where top(w, jitter: keys.keyWidth * 0.35, seed: UInt64(seed)).first == w { hits += 1 } }
        XCTAssertGreaterThan(Double(hits) / Double(words.count * 5), 0.9)
    }

    func testOvershootIsForgiven() {
        XCTAssertEqual(top("hallo", overshoot: keys.keyWidth * 0.6).first, "hallo")
        for w in ["hallo", "danke", "morgen", "Zeit", "gut", "machen"] {
            XCTAssertTrue(top(w, overshoot: keys.keyWidth).prefix(3).contains(w), "\(w): \(top(w, overshoot: keys.keyWidth))")
        }
    }

    func testTwoLetterWords() {
        for w in ["zu", "es", "in", "an", "ja", "du", "er", "so"] { XCTAssertEqual(top(w).first, w, "\(top(w))") }
    }

    func testDoubleLettersAreOneStop() {
        let candidates = top("denn")
        XCTAssertEqual(Set(candidates.prefix(2)), ["denn", "den"], "\(candidates)")
    }

    func testTapsAreNotGlides() {
        let a = keys.centers[0]
        XCTAssertTrue(decoder.glide([a, CGPoint(x: a.x + 2, y: a.y + 1), CGPoint(x: a.x + 3, y: a.y + 2)], times: nil, keyMap: keys, context: midSentence, limit: 3).isEmpty)
        XCTAssertTrue(decoder.glide([], times: nil, keyMap: keys, context: midSentence, limit: 3).isEmpty)
        XCTAssertTrue(decoder.glide([a], times: [0], keyMap: keys, context: midSentence, limit: 3).isEmpty)
    }

    func testTimesHelpButMayBeWrong() {
        let simulator = GestureSimulator(keyMap: keys)
        for (i, w) in ["hallo", "wahrscheinlich", "zusammen", "Geburtstag"].enumerated() {
            let g = simulator.gesture(for: w, seed: UInt64(i + 1)), path = g.map(\.point)
            XCTAssertEqual(decoder.glide(path, times: g.map(\.time), keyMap: keys, context: midSentence, limit: 3).first?.text, w)
            // Times that don't belong to the path are ignored, and a clock that stands still does no harm.
            XCTAssertEqual(decoder.glide(path, times: [0, 0.1], keyMap: keys, context: midSentence, limit: 3),
                           decoder.glide(path, times: nil, keyMap: keys, context: midSentence, limit: 3))
            XCTAssertEqual(decoder.glide(path, times: path.map { _ in 0 }, keyMap: keys, context: midSentence, limit: 3).first?.text, w)
        }
    }

    // MARK: Context and casing

    func testContextPicksTheCasing() {
        XCTAssertEqual(top("sie", after: ["wir", "können"]).first, "sie")
        XCTAssertEqual(top("sie", after: ["können"]).first, "Sie")
        XCTAssertEqual(top("essen", after: ["das"]).first, "Essen")
        XCTAssertEqual(top("essen", after: ["wir"]).first, "essen")
        XCTAssertEqual(top("essen").count, Set(top("essen").map { $0.lowercased() }).count, "a spelling comes once")
    }

    func testSentencesStartWithACapital() {
        XCTAssertEqual(top("hallo", after: []).first, "Hallo")
        XCTAssertEqual(top("über", after: []).first, "Über")
        XCTAssertEqual(top("hallo", after: [","]).first, "hallo")
    }

    /// "Essen" at the start of a sentence is mostly the verb, as it is for taps.
    func testTheFirstWordOfASentenceIsReadInItsCommonCasing() {
        let pack = Self.german, typist = Typist(packs: [pack], personal: PersonalDictionary(fileURL: nil))
        for words in [["Essen"], ["Das"], ["das", "Essen"], ["Das", "Zeit"], ["Zeit"], []] {
            let context = TypingContext(words)
            typist.beginWord(context)
            XCTAssertEqual(GlideContext(pack, context, weight: 0).model.previous, typist.decoder.contexts[0].previous, "\(words)")
        }
        XCTAssertEqual(GlideContext(pack, TypingContext(["Essen"]), weight: 0).model.previous, pack.id(of: "essen"))
    }

    func testConfidencesAreShares() {
        let candidates = decoder.glide(GlideTestSupport.syntheticPath(for: "denn", keyMap: keys), times: nil, keyMap: keys, context: midSentence, limit: 5)
        XCTAssertEqual(candidates.map(\.confidence), candidates.map(\.confidence).sorted(by: >))
        XCTAssertLessThanOrEqual(candidates.reduce(0) { $0 + $1.confidence }, 1.001)
        XCTAssertGreaterThan(candidates.first?.confidence ?? 0, 0.4)
    }

    func testUnsuggestedWordsWinOnlyWithoutCompetition() throws {
        let pack = try TestSupport.pack(sentences: ["hallo wir"], extra: ["Mist": 50, "Mast": 1, "Quark": 10], flags: ["Mist": .unsuggested, "Quark": .unsuggested])
        let decoder = GlideDecoder(packs: [pack])
        func glide(_ w: String) -> [String] {
            decoder.glide(GlideTestSupport.syntheticPath(for: w, keyMap: keys, jitter: 4), times: nil, keyMap: keys, context: midSentence, limit: 3).map(\.text)
        }
        XCTAssertEqual(glide("Quark").first, "Quark", "nothing else is near this path")
        XCTAssertFalse(glide("Mast").contains("Mist"))
    }

    // MARK: Languages and the user's own words

    func testLanguagesCompete() {
        let both = GlideDecoder(packs: [Self.german, Self.english])
        for w in ["hallo", "schön", "morning", "world", "thanks", "Straße"] {
            let path = GlideTestSupport.syntheticPath(for: w, keyMap: keys)
            XCTAssertEqual(both.glide(path, times: nil, keyMap: keys, context: midSentence, limit: 3).first?.text, w)
        }
    }

    /// A language that has nothing for a path searches long; that must not cost the other one its turn.
    func testALanguageWithoutTheWordLeavesTheOtherItsTurn() {
        var parameters = GlideDecoder.Parameters()
        parameters.maxNodes = 150
        for packs in [[Self.german, Self.english], [Self.english, Self.german]] {
            let decoder = GlideDecoder(packs: packs, parameters: parameters)
            for w in ["morning", "thanks", "natürlich", "Wochenende"] {
                let path = GlideTestSupport.syntheticPath(for: w, keyMap: keys)
                XCTAssertEqual(decoder.glide(path, times: nil, keyMap: keys, context: midSentence, limit: 3).first?.text, w)
            }
        }
    }

    func testLanguageWeightsDecideTies() {
        let path = GlideTestSupport.syntheticPath(for: "war", keyMap: keys)
        func first(_ weights: [Float]) -> Float {
            GlideDecoder(packs: [Self.german, Self.english], weights: { weights }).glide(path, times: nil, keyMap: keys, context: midSentence, limit: 5)
                .first { $0.text == "was" || $0.text == "wäre" || $0.text == "waren" }?.confidence ?? 0
        }
        XCTAssertGreaterThanOrEqual(first([-0.01, -4]), first([-4, -0.01]))
        let word = GlideTestSupport.syntheticPath(for: "word", keyMap: keys)
        let english = GlideDecoder(packs: [Self.german, Self.english], weights: { [-6, -0.01] }).glide(word, times: nil, keyMap: keys, context: midSentence, limit: 1)
        XCTAssertEqual(english.first?.text, "word")
    }

    func testPersonalWordsCanBeGlided() {
        struct Words: GlideVocabulary {
            let glideWords = ["Brudi", "Schatzi", "Codext"].map { GlideWord($0, codes: KeyAlphabet.codes($0), logProb: -9) }
        }
        let personal = GlideDecoder(packs: [Self.german], personal: Words())
        let simulator = GestureSimulator(keyMap: keys)
        for (i, w) in ["Brudi", "Schatzi", "Codext"].enumerated() {
            for v in 0..<3 {
                let g = simulator.gesture(for: w, seed: UInt64(100 * i + v + 1))
                let candidates = personal.glide(g.map(\.point), times: g.map(\.time), keyMap: keys, context: midSentence, limit: 3)
                XCTAssertTrue(candidates.contains { $0.text == w && $0.kind == .learned }, "\(w): \(candidates)")
            }
        }
        for w in ["hallo", "danke", "Schule", "schön"] {
            XCTAssertEqual(personal.glide(GlideTestSupport.syntheticPath(for: w, keyMap: keys), times: nil, keyMap: keys, context: midSentence, limit: 3).first?.text, w)
        }
    }

    // MARK: German

    func testUmlautsGlidedOverTheirBaseLetters() {
        for (w, keys) in [("schön", "schon"), ("natürlich", "naturlich"), ("über", "uber"), ("öfter", "ofter"), ("können", "konnen"), ("Übung", "Ubung")] {
            XCTAssertEqual(top(keys).first, w, "\(top(keys))")
            XCTAssertEqual(top(w).first, w, "its own key still works")
        }
        XCTAssertEqual(top("hab").first, "hab", "a word without umlauts stays one")
    }

    /// Words the likeliest successors come from are looked up one by one, not in the trie.
    func testAnExpectedWordMayBeGlidedOverBaseLettersToo() {
        XCTAssertEqual(top("mude", after: ["ich", "bin"]).first, "müde")
    }

    func testCompoundsNobodyListed() throws {
        let nouns = ["Zeit", "Haus", "Tür", "Platz", "Handlung", "Rohr", "Pfanne"]
        let pack = try TestSupport.pack(.german, sentences: ["das ist gut"], extra: Dictionary(uniqueKeysWithValues: (nouns + ["heute", "platzen", "handeln", "ich"]).map { ($0, 10) }),
                                        flags: Dictionary(uniqueKeysWithValues: nouns.map { ($0, [WordFlags.noun, .compoundHead]) }), modifiers: ["arbeits", "haus", "park", "wasser", "reis", "reis", "reiß"])
        let decoder = GlideDecoder(packs: [pack])
        for w in ["Arbeitszeit", "Haustür", "Parkplatz", "Arbeitshandlung", "Parkhaustür", "Wasserrohr", "Reispfanne"] {
            let path = GlideTestSupport.syntheticPath(for: w, keyMap: keys)
            XCTAssertEqual(decoder.glide(path, times: nil, keyMap: keys, context: midSentence, limit: 4).first?.text, w)
        }
        // Found as soon as the bar is below its score, and once even if more than one walk comes by.
        let path = GlideTestSupport.syntheticPath(for: "Arbeitsplatz", keyMap: keys), scale = 1 / keys.keyWidth
        func inKeys(_ points: [CGPoint]) -> [FPoint] { points.map { FPoint(Float($0.x * scale), Float($0.y * scale)) } }
        for gap in stride(from: Float(4), through: 20, by: 1) {
            var parameters = GlideDecoder.Parameters()
            parameters.firstGap = gap
            let tables = try XCTUnwrap(GlideTables(points: inKeys(path), reached: nil, keys: inKeys(keys.centers), entersFromSpace: false, leavesToSpace: false, parameters: parameters))
            var search = GlideSearch(tables, keep: 8, minKeys: 2, parameters: parameters)
            search.run([pack], [GlideContext(pack, midSentence, weight: 0)], personal: [], compounds: true, nodes: 30_000)
            XCTAssertEqual(search.hits.map { search.text($0, in: pack) }, ["Arbeitsplatz"], "first gap \(gap)")
            XCTAssertGreaterThan(search.floor, search.hits[0].score - parameters.window - parameters.gapStep, "first gap \(gap)")
        }

        let glides = ["Arbeitsheute", "Arbeitsplatzen"].map { GlideTestSupport.syntheticPath(for: $0, keyMap: keys) }
        for path in glides {
            let found = decoder.glide(path, times: nil, keyMap: keys, context: midSentence, limit: 4).map(\.text)
            XCTAssertFalse(found.contains("Arbeitsheute") || found.contains("Arbeitsplatzen"), "only nouns that may end one: \(found)")
        }
    }

    // MARK: The word before

    /// Reads `next` after a first glide whose readings are "Sie" and "Die", in favour of "Sie".
    func testWhatFollowsDecidesAboutTheWordBefore() throws {
        guard let pack = TestSupport.bundledPack(.german) else { throw XCTSkip("no language packs") }
        let decoder = GlideDecoder(packs: [pack])
        func index(_ readings: [String], _ next: String, odds: Float = -2) -> Int {
            let path = GlideTestSupport.syntheticPath(for: next, keyMap: keys)
            let contexts = readings.enumerated().map { (context: TypingContext($0.element.split(separator: " ").map(String.init)), logProb: $0.offset == 0 ? 0 : odds) }
            return decoder.glide(path, times: nil, keyMap: keys, after: contexts, limit: 4).index
        }
        for verb in ["hat", "ist", "sind", "war", "kann", "haben", "wird"] { XCTAssertEqual(index(["Sie", "Die"], verb), 0, "she \(verb)") }
        XCTAssertEqual(index(["Haus wirft", "Haus wurde"], "in"), 1)
        XCTAssertEqual(index(["ich sie", "ich die"], "nicht"), 0)
        XCTAssertEqual(index(["wir du", "wir die"], "Kinder"), 1)
    }

    func testAPhraseDecidesOnItsFirstWord() throws {
        guard let pack = TestSupport.bundledPack(.german) else { throw XCTSkip("no language packs") }
        let decoder = GlideDecoder(packs: [pack])
        let path = GestureSimulator(keyMap: keys).gesture(for: ["in", "der", "Stadt"], spaceBar: bar, seed: 3)
        let contexts = [["Haus", "wirft"], ["Haus", "wurde"]].map { (context: TypingContext($0), logProb: Float($0[1] == "wirft" ? 0 : -1)) }
        let (index, candidates) = decoder.glide(path.map(\.point), times: path.map(\.time), keyMap: keys, after: contexts, limit: 4, spaceBar: bar)
        XCTAssertEqual(index, 1)
        XCTAssertEqual(candidates.first?.text, "in der Stadt")
    }

    // MARK: Other layouts

    func testUmlautsWithoutUmlautKeys() throws {
        let layout = GermanLayouts.letters(options: LayoutOptions(language: .german, germanUmlautKeys: false))
        let folded = try XCTUnwrap(KeyMap(geometry: KeyboardGeometry(layout: layout, size: CGSize(width: 390, height: 216))))
        XCTAssertFalse(folded.foldedCodes.isEmpty)
        for w in ["über", "öfter", "ähnlich", "Übung", "schön", "natürlich"] {
            let path = GlideTestSupport.syntheticPath(for: w, keyMap: folded)
            XCTAssertEqual(decoder.glide(path, times: nil, keyMap: folded, context: midSentence, limit: 4).first?.text, w)
        }
    }

    func testWideKeys() throws {
        for size in [CGSize(width: 844, height: 162), CGSize(width: 1024, height: 320)] {
            let wide = try XCTUnwrap(KeyMap(geometry: KeyboardGeometry(layout: KeyboardLanguage.german.layout(for: .letters), size: size)))
            let simulator = GestureSimulator(keyMap: wide)
            for (i, w) in ["hallo", "morgen", "Straße", "vielleicht"].enumerated() {
                let g = simulator.gesture(for: w, seed: UInt64(i + 1))
                XCTAssertEqual(decoder.glide(g.map(\.point), times: g.map(\.time), keyMap: wide, context: midSentence, limit: 3).first?.text, w, "\(size)")
            }
        }
    }

    // MARK: Several words

    private func phrase(_ words: String, seed: UInt64, sloppiness: CGFloat = 1, context: TypingContext, decoder: GlideDecoder? = nil) -> [Candidate] {
        var simulator = GestureSimulator(keyMap: keys)
        simulator.sloppiness = sloppiness
        let g = simulator.gesture(for: words.split(separator: " ").map(String.init), spaceBar: bar, seed: seed)
        return (decoder ?? self.decoder).glide(g.map(\.point), times: g.map(\.time), keyMap: keys, context: context, limit: 3, spaceBar: bar)
    }

    func testTheSpaceBarSeparatesWords() {
        var hits = 0
        for seed in 1...10 as ClosedRange<UInt64> {
            if phrase("ich bin müde", seed: seed, context: midSentence).first?.text == "ich bin müde" { hits += 1 }
            if phrase("das Essen ist gut", seed: seed, context: TypingContext()).first?.text == "Das Essen ist gut" { hits += 1 }
            if phrase("können Sie", seed: seed, context: midSentence).first?.text == "können Sie" { hits += 1 }
        }
        // Now and then the simulated finger turns too far above the bar.
        XCTAssertGreaterThanOrEqual(hits, 27, "of 30")
    }

    func testOneLetterWordsBetweenSpaces() {
        let english = GlideDecoder(packs: [Self.english])
        for seed in 1...5 as ClosedRange<UInt64> {
            XCTAssertEqual(phrase("this is a test", seed: seed, context: midSentence, decoder: english).first?.text, "this is a test")
            XCTAssertEqual(phrase("I am here", seed: seed, context: TypingContext(), decoder: english).first?.text, "I am here")
        }
    }

    func testGrazingTheSpaceBarIsNoSpace() throws {
        for w in ["yacht", "nach", "vom", "Bahn", "xaver"] {
            // The whole glide sags so that its lowest point is just inside the bar.
            var path = GlideTestSupport.syntheticPath(for: w, keyMap: keys)
            let lowest = try XCTUnwrap(path.map(\.y).max()), row = keys.centers[Int(KeyAlphabet.code(for: "n")!)].y
            let sag = bar.minY + bar.height * 0.12 - lowest
            path = path.map { CGPoint(x: $0.x, y: $0.y > row - keys.keyHeight / 2 ? $0.y + sag * ($0.y - row + keys.keyHeight / 2) / (keys.keyHeight / 2) : $0.y) }
            XCTAssertGreaterThan(try XCTUnwrap(path.map(\.y).max()), bar.minY)
            let text = decoder.glide(path, times: nil, keyMap: keys, context: midSentence, limit: 3, spaceBar: bar).first?.text
            XCTAssertEqual(text, w)
        }
    }

    func testAScribbleOverTheSpaceBarHasAnEnd() {
        let sentence = Array(repeating: "ich bin müde", count: 20).joined(separator: " ")
        let words = phrase(sentence, seed: 1, context: midSentence).first?.text.split(separator: " ").count ?? 0
        XCTAssertEqual(words, GlideDecoder.Parameters().maxWords)
    }

    func testWithoutASpaceBarItIsOneWord() {
        let g = GestureSimulator(keyMap: keys).gesture(for: ["ich", "bin"], spaceBar: bar, seed: 1)
        let candidates = decoder.glide(g.map(\.point), times: g.map(\.time), keyMap: keys, context: midSentence, limit: 3)
        XCTAssertFalse(candidates.contains { $0.text.contains(" ") })
    }

    // MARK: Threads

    func testPartialPathsAndConcurrentDecoding() {
        let g = GestureSimulator(keyMap: keys).gesture(for: "wahrscheinlich", seed: 7)
        let paths = stride(from: 4, through: g.count, by: 4).map { g.prefix($0).map(\.point) } + [g.map(\.point)]
        let decoder = self.decoder, keys = self.keys, context = midSentence
        let sequential = paths.map { decoder.glide($0, times: nil, keyMap: keys, context: context, limit: 3) }
        XCTAssertEqual(sequential.last?.first?.text, "wahrscheinlich")
        let concurrent = Results(count: paths.count)
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            concurrent.set(i, decoder.glide(paths[i], times: nil, keyMap: keys, context: context, limit: 3))
        }
        XCTAssertEqual(concurrent.values, sequential)
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var values: [[Candidate]]
        init(count: Int) { values = Array(repeating: [], count: count) }
        func set(_ i: Int, _ v: [Candidate]) { lock.withLock { values[i] = v } }
    }
}
