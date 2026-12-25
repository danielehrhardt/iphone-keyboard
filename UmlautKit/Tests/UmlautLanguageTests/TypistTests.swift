import CoreGraphics
import XCTest
import UmlautLayout
@testable import UmlautLanguage

extension Typist {
    /// Types a word with every finger dead centre; characters without a key come without a point.
    func type(_ word: String, after context: [String] = [], at offset: CGPoint = .zero) {
        beginWord(TypingContext(context))
        for c in word { tap(c, at: offset) }
    }

    func tap(_ c: Character, at offset: CGPoint = .zero) {
        let map = keyMap!
        let lower = Character(c.lowercased())
        guard let code = KeyAlphabet.code(for: lower), KeyAlphabet.character(for: code) == lower, !map.foldedCodes.contains(code) else { return append(Tap(c)) }
        let center = map.centers[Int(code)]
        append(Tap(c, at: CGPoint(x: center.x + offset.x * map.pitchX, y: center.y + (offset.y + 0.06) * map.pitchY)))
    }

    func result(_ word: String, after context: [String] = []) -> String {
        type(word, after: context)
        return reading.correction?.text ?? word
    }
}

/// Exact behaviour on a dictionary of a few dozen words.
final class TypistTests: XCTestCase {

    /// Stands for the rest of the language, so that the words have ordinary probabilities.
    private static let filler = "yxqyxqyxq"
    static let sentences = [
        "ich bin zu Hause", "ich bin müde", "ich habe Zeit", "ich habe heute keine Zeit", "ich komme morgen", "ich weiß es nicht",
        "wir sind auf der Straße", "das ist schön", "das ist für dich", "das ist nicht gut", "hallo wie geht es dir", "guten Morgen",
        "das Haus ist groß", "das Essen ist gut", "wir essen heute", "ich gehe auf den Markt", "der Stand auf dem Markt", "er ist sehr alt",
        "das ist wahrscheinlich so", "danke für alles", "sie sind da", "haben Sie Zeit", "vielleicht komme ich", "die Zeit ist um", "wir können das",
        "ich und du", "und dann kam sie", "der Bus kommt", "das kann sein", "am Morgen ist es kalt", "komm nach Hause", "nicht so schnell",
    ]
    static let flags: [String: WordFlags] = [
        "Hause": .noun, "Zeit": [.noun, .compoundHead], "Straße": [.noun, .compoundHead], "Haus": [.noun, .compoundHead], "Morgen": .noun,
        "Markt": [.noun, .compoundHead], "Stand": [.noun, .compoundHead], "Essen": [.noun, .compoundHead], "Bus": .noun,
        "Mist": [.noun, .unsuggested], "usw": .abbreviation, filler: .unsuggested,
    ]
    static let german = try! TestSupport.pack(sentences: Array(repeating: sentences, count: 20).flatMap { $0 },
                                              extra: ["Mist": 3, "usw": 5, "Kante": 1, "Mir": 2, filler: 10_000], flags: flags,
                                              modifiers: ["weihnachts", "markt", "haus", "arbeits", "straßen"])
    static let english = try! TestSupport.pack(.english, sentences: Array(repeating: [
        "I have the time", "because of the weather", "the weather is nice", "we don't know", "this is the house", "I think so", "you and I", "the meeting is today",
        "that is what I want", "it is not so good",
    ], count: 20).flatMap { $0 }, extra: [filler: 10_000], flags: [filler: .unsuggested])

    private func typist(_ packs: [LanguagePack] = [german], personal: PersonalDictionary = PersonalDictionary(fileURL: nil)) -> Typist {
        let t = Typist(packs: packs, personal: personal)
        t.keyMap = .reference(language: packs[0].language)
        return t
    }

    // MARK: Corrections

    func testFixesSlipsToNeighbouringKeys() {
        let t = typist()
        XCTAssertEqual(t.result("hakko", after: ["und"]), "hallo")
        XCTAssertEqual(t.result("morgem", after: ["komme"]), "morgen")
        XCTAssertEqual(t.result("nixht", after: ["ist"]), "nicht")
    }

    func testFixesSkippedDoubledAndSwappedLetters() {
        let t = typist()
        XCTAssertEqual(t.result("vieleicht", after: ["und"]), "vielleicht")
        XCTAssertEqual(t.result("nciht", after: ["und"]), "nicht")
        XCTAssertEqual(t.result("ihc", after: ["und"]), "ich")
        XCTAssertEqual(t.result("dnake", after: ["und"]), "danke")
        XCTAssertEqual(t.result("komnme", after: ["und"]), "komme")
        XCTAssertEqual(t.result("nich", after: ["ist"]), "nicht")
    }

    func testUmlautSpellings() {
        let t = typist()
        XCTAssertEqual(t.result("schoen", after: ["und"]), "schön")
        XCTAssertEqual(t.result("fuer", after: ["und"]), "für")
        XCTAssertEqual(t.result("strasse"), "Straße")
        XCTAssertEqual(t.result("konnen", after: ["wir"]), "können")
        XCTAssertEqual(t.result("weiss", after: ["ich"]), "weiß")
    }

    func testCapitalisesNounsButNotVerbs() {
        let t = typist()
        XCTAssertEqual(t.result("haus"), "Haus")
        XCTAssertEqual(t.result("essen", after: ["wir"]), "essen")
        XCTAssertEqual(t.result("markt", after: ["den"]), "Markt")
    }

    func testTypedCapitalsStay() {
        let t = typist()
        XCTAssertEqual(t.result("Wir"), "Wir")
        XCTAssertEqual(t.result("Das"), "Das")
        XCTAssertEqual(t.result("Hakko"), "Hallo")
        XCTAssertEqual(t.result("Dnake", after: ["und"]), "Danke")
        XCTAssertEqual(t.result("Nicht", after: ["ist"]), "Nicht")
    }

    /// Somebody who switched automatic capitals off gets words fixed, not capitalised.
    func testLowercaseSentenceStartIsLeftAlone() {
        XCTAssertEqual(typist().result("ich"), "ich")
    }

    func testMissedSpace() {
        let t = typist()
        t.type("ichbin")
        XCTAssertEqual(t.reading.correction?.text, "Ich bin")
        XCTAssertEqual(t.reading.correction?.kind, .split)
        XCTAssertEqual(t.result("habekeine", after: ["ich"]), "habe keine")
    }

    /// The finger was meant for the space bar and hit the bottom edge of the n above it.
    func testSpaceBarHitAsALetter() {
        let t = typist()
        t.beginWord(TypingContext(["und"]))
        for c in "ich" { t.tap(c) }
        t.tap("n", at: CGPoint(x: 0, y: 0.45))
        for c in "bin" { t.tap(c) }
        XCTAssertEqual(t.reading.correction?.text, "ich bin")
    }

    /// The other way round: a letter that landed on the upper edge of the space bar.
    func testLetterThatHitTheSpaceBar() {
        let t = typist()
        func type(spaceAt depth: CGFloat) {
            t.type("ko", after: ["ich"])
            let m = t.keyMap!.centers[Int(KeyAlphabet.code(for: "m")!)]
            t.endWord(withSpaceAt: CGPoint(x: m.x, y: m.y + depth * t.keyMap!.pitchY))
            XCTAssertNil(t.reading.correction)
            t.commit("ko", after: TypingContext(["ich"]))
            t.beginWord(TypingContext(["ich", "ko"]))
            for c in "me" { t.tap(c) }
        }
        type(spaceAt: 0.55)
        XCTAssertEqual(t.reading.correction?.text, "komme")
        XCTAssertEqual(t.reading.correction?.kind, .joined)
        t.removeLast()
        t.tap("e")
        XCTAssertEqual(t.reading.correction?.text, "komme")
        t.rejectCorrection(of: "ko me")
        type(spaceAt: 0.55)
        XCTAssertNotEqual(t.reading.correction?.kind, .joined)
        type(spaceAt: 1)
        XCTAssertNotEqual(t.reading.correction?.kind, .joined, "a clear hit on the bar is a space")
    }

    /// A letter that landed on the edge of shift: it is missing, and the next one is a capital.
    func testLetterThatHitShift() {
        let t = typist()
        let s = t.keyMap!.centers[Int(KeyAlphabet.code(for: "s")!)]
        func type(_ word: String, shiftAt depth: CGFloat, after context: [String]) -> String {
            t.beginWord(TypingContext(context))
            for c in word {
                if c.isUppercase { t.mayHaveMissed(Miss(.shift, at: CGPoint(x: s.x, y: s.y + depth * t.keyMap!.pitchY), after: TypingContext(context))) }
                t.tap(c)
            }
            return t.reading.correction?.text ?? word
        }
        XCTAssertEqual(type("Ehr", shiftAt: 0.55, after: ["er", "ist"]), "sehr")
        XCTAssertNotEqual(type("Ehr", shiftAt: 1, after: ["er", "ist"]), "sehr", "well inside its key it is shift")
        XCTAssertEqual(type("diEnd", shiftAt: 0.55, after: ["hier"]), "diEnd")
        XCTAssertEqual(type("eSen", shiftAt: 0.55, after: ["wir"]), "essen")
        XCTAssertEqual(type("Zeit", shiftAt: 0.55, after: ["die"]), "Zeit")

        XCTAssertEqual(type("Ehr", shiftAt: 0.55, after: ["er", "ist"]), "sehr")
        t.removeLast()
        t.tap("r")
        XCTAssertEqual(t.reading.correction?.text, "sehr")
        for _ in 0..<3 { t.removeLast() }
        for c in "Ehr" { t.tap(c) }
        XCTAssertNotEqual(t.reading.correction?.text, "sehr", "what is typed anew doesn't follow the slip")
        t.rejectCorrection(of: "Ehr")
        XCTAssertEqual(type("Ehr", shiftAt: 0.55, after: ["er", "ist"]), "Ehr")
    }

    /// The words before count as used once the next one starts, while that is read a second way
    /// too: learning them may move the trie both readings stand in.
    func testLearningWhileAWordIsReadTwice() {
        let t = typist()
        func edge(below letter: Character) -> CGPoint {
            let center = t.keyMap!.centers[Int(KeyAlphabet.code(for: letter)!)]
            return CGPoint(x: center.x, y: center.y + 0.55 * t.keyMap!.pitchY)
        }
        func learn(_ stem: String) {
            let letters = Array("abcdefghijklmnopqrstuvwxyz")
            for a in letters { for b in letters { for _ in 0..<2 { t.commit(stem + String([a, b, a]), after: TypingContext(["ist"])) } } }
        }
        for word in ["kommode", "sehen"] { for _ in 0..<2 { t.commit(word, after: TypingContext(["ist"])) } }
        t.type("ko", after: ["ich"])
        t.endWord(withSpaceAt: edge(below: "m"))
        t.beginWord(TypingContext(["ich", "ko"]))
        learn("kom")
        for c in "me" { t.tap(c) }
        XCTAssertEqual(t.reading.correction?.text, "komme")

        t.beginWord(TypingContext(["er", "ist"]))
        t.mayHaveMissed(Miss(.shift, at: edge(below: "s"), after: TypingContext(["er", "ist"])))
        for c in "Eh" { t.tap(c) }
        learn("sehw")
        t.tap("r")
        XCTAssertEqual(t.reading.correction?.text, "sehr")
        XCTAssertEqual(t.result("sehwaba", after: ["ist"]), "sehwaba")
    }

    /// The second space of a full stop that was the first letter of a word.
    func testLetterThatPutAFullStop() {
        let t = typist()
        let n = t.keyMap!.centers[Int(KeyAlphabet.code(for: "n")!)]
        func type(_ word: String, spaceAt depth: CGFloat) -> Candidate? {
            t.beginWord(TypingContext())
            t.mayHaveMissed(Miss(.space, at: CGPoint(x: n.x, y: n.y + depth * t.keyMap!.pitchY), after: TypingContext(["das", "ist"])))
            for c in word { t.tap(c) }
            return t.reading.correction
        }
        XCTAssertEqual(type("Icht", spaceAt: 0.55)?.text, "nicht")
        XCTAssertEqual(t.reading.correction?.kind, .continued)
        XCTAssertNotEqual(type("Icht", spaceAt: 1)?.kind, .continued)
        XCTAssertNil(type("Vielleicht", spaceAt: 0.55))
        t.keyMap = nil
        t.beginWord(TypingContext())
        t.mayHaveMissed(Miss(.space, at: .zero, after: TypingContext(["das"])))
        t.append(Tap("I"))
        XCTAssertNotEqual(t.reading.correction?.kind, .continued)
    }

    /// Shift in the middle of a word: the space before it was missed.
    func testCapitalStartsASecondWord() {
        let t = typist()
        XCTAssertEqual(t.result("keineZeit", after: ["habe"]), "keine Zeit")
        XCTAssertEqual(t.result("keinrZeit", after: ["habe"]), "keine Zeit")
        XCTAssertEqual(t.result("iPhone", after: ["das"]), "iPhone")
    }

    func testCompounds() {
        let t = typist()
        t.type("Weihnachtsmarktstand", after: ["der"])
        XCTAssertTrue(t.reading.isKnown)
        XCTAssertNil(t.reading.correction)
        XCTAssertEqual(t.result("weihnachtsmarktstand", after: ["der"]), "Weihnachtsmarktstand")
        t.type("Weihnachtsmarktstamd", after: ["der"])
        XCTAssertEqual(t.reading.correction?.text, "Weihnachtsmarktstand")
        XCTAssertEqual(t.reading.correction?.kind, .compound)
        // "komme" ends no compound.
        t.type("Hauskomme", after: ["der"])
        XCTAssertFalse(t.reading.isKnown)
    }

    // MARK: Hands off

    func testKnownWordsStay() {
        let t = typist()
        for w in ["und", "Zeit", "ich", "dir", "kann"] { XCTAssertEqual(t.result(w, after: ["und"]), w) }
    }

    func testNeverCorrected() {
        let t = typist()
        for w in ["x", "HAKKO", "hakkO", "iPhone", "GmbH", "h4kko", "Má", "Zoë", "usw"] { XCTAssertEqual(t.result(w, after: ["und"]), w) }
        t.type("h4kko")
        XCTAssertEqual(t.reading, WordReading(literal: "h4kko"))
    }

    func testRejectedCorrectionIsNeverMadeAgain() {
        let t = typist()
        t.type("hakko", after: ["und"])
        XCTAssertEqual(t.reading.correction?.text, "hallo")
        t.rejectCorrection(of: "hakko")
        XCTAssertNil(t.reading.correction)
        XCTAssertEqual(t.result("hakko", after: ["ist"]), "hakko")
        XCTAssertEqual(t.result("Hakko"), "Hakko")
        XCTAssertEqual(t.result("haus"), "Haus")
        t.rejectCorrection(of: "haus")
        XCTAssertEqual(t.result("haus", after: ["ist"]), "haus")
    }

    func testUnsuggestedWordsAreKnownButNeverOffered() {
        let t = typist()
        t.type("Mist", after: ["das"])
        XCTAssertTrue(t.reading.isKnown)
        for w in ["Miat", "Mis", "Mi"] {
            t.type(w, after: ["das"])
            XCTAssertFalse(t.reading.candidates.contains { $0.text == "Mist" }, w)
        }
    }

    /// Characters without a touch point are meant as they are; only their umlaut spelling may change.
    func testCharactersWithoutATouchAreMeant() {
        let t = typist()
        t.resumeWord("hakko", TypingContext(["und"]))
        XCTAssertNil(t.reading.correction)
        XCTAssertFalse(t.reading.candidates.contains { $0.text == "hallo" })
        t.resumeWord("fuer", TypingContext(["ist"]))
        XCTAssertEqual(t.reading.correction?.text, "für")
        t.resumeWord("hal", TypingContext(["und"]))
        XCTAssertEqual(t.reading.candidates.first?.text, "hallo")
    }

    // MARK: Candidates

    func testFuzzyCompletion() {
        let t = typist()
        t.type("wahrscj", after: ["ist"])
        XCTAssertEqual(t.reading.candidates.first?.text, "wahrscheinlich")
        XCTAssertEqual(t.reading.candidates.first?.kind, .completion)
        XCTAssertNil(t.reading.correction)
    }

    func testCandidatesAreCasedAndUnique() {
        let t = typist()
        t.type("hau", after: ["das"])
        XCTAssertEqual(t.reading.candidates.first?.text, "Haus")
        t.type("un")
        XCTAssertEqual(t.reading.candidates.first?.text, "Und")
        t.type("HAL", after: ["und"])
        XCTAssertTrue(t.reading.candidates.contains { $0.text == "HALLO" })
        for w in ["ha", "s", "Mo", "ess", "weis"] {
            t.type(w, after: ["das"])
            let texts = t.reading.candidates.map { $0.text.lowercased() }
            XCTAssertEqual(texts.count, Set(texts).count)
            XCTAssertFalse(t.reading.candidates.contains { $0.text == w })
        }
    }

    /// After a finished word the first candidate goes on instead of swapping a letter.
    func testCompleteWordOffersALongerOneFirst() {
        let t = typist()
        t.type("komm", after: ["ich"])
        XCTAssertTrue(t.reading.isKnown)
        XCTAssertEqual(t.reading.candidates.first?.text, "komme")
    }

    func testBackspaceIsAPop() {
        let t = typist()
        t.type("hal", after: ["und"])
        let short = t.reading, prior = t.letterPrior
        for c in "ko-x4" { t.tap(c) }
        for _ in 0..<5 { t.removeLast() }
        XCTAssertEqual(t.reading, short)
        XCTAssertEqual(t.letterPrior, prior)
        for _ in 0..<5 { t.removeLast() }
        XCTAssertEqual(t.reading, WordReading())
    }

    /// On the 123 layer there are no letters, and after a turn they lie elsewhere: the touches
    /// so far still count for the keys they were made on.
    func testTouchesOutliveTheirKeys() {
        let t = typist(), upright = t.keyMap
        let sideways = KeyMap.reference(language: .german, width: 844, height: 162)
        t.type("hakko", after: ["und"])
        t.keyMap = nil
        XCTAssertEqual(t.reading.correction?.text, "hallo")
        t.keyMap = upright
        XCTAssertEqual(t.reading.correction?.text, "hallo")
        t.keyMap = sideways
        XCTAssertEqual(t.reading.correction?.text, "hallo")
        XCTAssertEqual(t.result("morgem", after: ["komme"]), "morgen")
        t.type("hak", after: ["und"])
        t.keyMap = upright
        for c in "ko" { t.tap(c) }
        XCTAssertEqual(t.reading.correction?.text, "hallo")
    }

    func testVeryLongWordsAreLeftAlone() {
        let t = typist()
        let word = String(repeating: "hallo", count: 20)
        t.type(word)
        XCTAssertEqual(t.reading, WordReading(literal: word))
        for _ in 0..<95 { t.removeLast() }
        XCTAssertTrue(t.reading.isKnown)
    }

    // MARK: Languages

    func testLanguagesMix() {
        let t = typist([Self.german, Self.english])
        for (word, context) in [("weather", ["of", "the"]), ("because", ["nicht"]), ("nicht", ["ist"]), ("I", ["think"]), ("don't", ["we"])] {
            XCTAssertEqual(t.result(word, after: context), word)
        }
        XCTAssertEqual(t.result("wearher", after: ["the"]), "weather")
        XCTAssertEqual(t.result("nixht", after: ["ist"]), "nicht")
    }

    func testEnglishSpelling() {
        let t = typist([Self.english])
        XCTAssertEqual(t.result("dont", after: ["we"]), "don't")
        XCTAssertEqual(t.result("teh", after: ["have"]), "the")
        XCTAssertEqual(t.result("i", after: ["and"]), "I")
    }

    func testLanguageBalanceFollowsTheText() {
        let t = typist([Self.german, Self.english])
        func share() -> Float { t.beginWord(TypingContext()); return exp(t.decoder.sources[1].weight) }
        XCTAssertEqual(share(), 0.18, accuracy: 0.01, "the first language leads before anything is typed")
        for w in ["ich", "bin", "müde"] { t.commit(w, after: TypingContext()) }
        XCTAssertLessThan(share(), 0.1)
        t.commit("because", after: TypingContext(["müde"]))
        t.commit("weather", after: TypingContext(["müde", "because"]))
        XCTAssertGreaterThan(share(), 0.5, "two words turn it around")
        let before = share()
        t.commit("Kübra", after: TypingContext())
        XCTAssertEqual(share(), before, accuracy: 0.001, "a name nobody knows says nothing")
    }

    // MARK: Predictions and the letter prior

    func testPredictions() {
        let t = typist()
        XCTAssertEqual(t.predictions(after: TypingContext(["ich", "habe"]), limit: 2).map(\.text).sorted(), ["Zeit", "heute"])
        XCTAssertTrue(t.predictions(after: TypingContext(), limit: 3).allSatisfy { $0.text.first!.isUppercase })
        XCTAssertEqual(t.predictions(after: TypingContext([TypingContext.other]), limit: 3).count, 3)
        let many = t.predictions(after: TypingContext(["ist"]), limit: 12).map { $0.text.lowercased() }
        XCTAssertEqual(many.count, Set(many).count)
        XCTAssertFalse(many.contains(","))
        // Asking for another context does not disturb the word being typed.
        t.type("hakko")
        _ = t.predictions(after: TypingContext(["ich"]), limit: 3)
        XCTAssertEqual(t.reading.correction?.text, "Hallo")
    }

    func testLetterPrior() throws {
        let t = typist()
        t.type("hall")
        var prior = try XCTUnwrap(t.letterPrior)
        XCTAssertEqual(prior.mostLikely, "o")
        XCTAssertEqual(prior.probabilities.reduce(0, +), 1, accuracy: 0.001)
        XCTAssertEqual(prior.endProbability, LetterPrior.endProbabilityRange.lowerBound)
        t.tap("o")
        prior = try XCTUnwrap(t.letterPrior)
        XCTAssertGreaterThan(prior.endProbability, 0.5)
        t.beginWord(TypingContext(["ich"]))
        prior = try XCTUnwrap(t.letterPrior)
        XCTAssertEqual(prior.endProbability, 0)
        XCTAssertGreaterThan(prior.probability(of: "h"), prior.probability(of: "d"))
        t.type("xqzv")
        XCTAssertNil(t.letterPrior)
        t.type("h4")
        XCTAssertNil(t.letterPrior)
    }

    // MARK: Personal words

    func testLearnsAfterTwoUses() {
        let t = typist()
        t.commit("Codext", after: TypingContext(["ist"]))
        t.type("Codexr", after: ["ist"])
        XCTAssertFalse(t.reading.candidates.contains { $0.text == "Codext" })
        t.commit("Codext", after: TypingContext(["ist"]))
        t.type("Codexr", after: ["ist"])
        XCTAssertEqual(t.reading.candidates.first { $0.text == "Codext" }?.kind, .learned)
        t.type("cod", after: ["und"])
        XCTAssertTrue(t.reading.candidates.contains { $0.text == "Codext" && $0.kind == .completion })
        XCTAssertEqual(t.predictions(after: TypingContext(["ist"]), limit: 8).filter { $0.text == "Codext" }.count, 1)
    }

    func testSentenceStartCapitalIsNotLearned() {
        let personal = PersonalDictionary(fileURL: nil)
        let t = typist(personal: personal)
        for _ in 0..<2 { t.commit("Ich", after: TypingContext()); t.commit("HALLO", after: TypingContext(["ich"])) }
        XCTAssertTrue(personal.isLearned("ich"))
        XCTAssertFalse(personal.isLearned("Ich"))
        XCTAssertTrue(personal.isLearned("hallo"))
    }

    /// No dictionary knows it, so its capital at the start of a sentence says nothing.
    func testUnknownWordsAreNotLearnedWithTheCapitalOfASentenceStart() {
        let t = typist()
        for _ in 0..<2 { t.commit("Digga", after: TypingContext()) }
        XCTAssertEqual(t.result("digga", after: ["und"]), "digga")
        XCTAssertTrue(t.reading.isKnown)
        t.type("Digg")
        XCTAssertTrue(t.reading.candidates.contains { $0.text == "Digga" })

        for _ in 0..<2 { t.commit("Kübra", after: TypingContext()) }
        for _ in 0..<2 { t.commit("Kübra", after: TypingContext(["und"])) }
        XCTAssertEqual(t.result("kübra", after: ["und"]), "Kübra", "in the middle of a sentence it does")
        for _ in 0..<2 { t.commit("OMG", after: TypingContext()) }
        XCTAssertTrue(t.personal.isLearned("OMG"))
        t.setSupplementaryWords(["Ayşe Yıldız"])
        for _ in 0..<2 { t.commit("Ayşe", after: TypingContext()) }
        XCTAssertFalse(t.personal.isLearned("ayşe"))
    }

    /// Their letters alone would stand for quite different words.
    func testAddedWordsWithDigitsLeaveLettersAlone() {
        let t = typist()
        for word in ["MP3", "a@b.de", "H2O", "Bäh-Bäh"] { t.personal.add(word) }
        for typed in ["mp", "ho", "abd"] {
            t.type(typed, after: ["und"])
            XCTAssertFalse(t.reading.candidates.contains { ["MP3", "H2O", "a@b.de"].contains($0.text) }, typed)
        }
        XCTAssertEqual(t.result("bäh-bäh", after: ["und"]), "Bäh-Bäh")
        for _ in 0..<2 { t.commit("zwackelig", after: TypingContext(["ich"])) }
        XCTAssertEqual(t.predictions(after: TypingContext(["ich"]), limit: 9).contains { $0.text == "zwackelig" }, true)
    }

    /// The other process may change the dictionary at any moment, also between two questions.
    func testTheDictionaryChangesInTheMiddleOfAWord() {
        let t = typist(), personal = t.personal, stop = NSLock()
        let letters = Array("abcdefghij"), words = (0..<60).map { "wort" + String([letters[$0 / 10], letters[$0 % 10]]) }
        for word in words { personal.add(word); personal.learn(word, after: ["ich"]) }
        stop.lock()
        let done = expectation(description: "changes")
        DispatchQueue.global().async {
            while !stop.try() { for word in words { personal.remove(word) }; for word in words { personal.add(word); personal.learn(word, after: ["ich"]) } }
            done.fulfill()
        }
        for _ in 0..<4000 {
            t.beginWord(TypingContext(["ich"]))
            t.commit("bin", after: TypingContext(["ich"]))
            t.append(Tap("w"))
            _ = t.reading
        }
        stop.unlock()
        wait(for: [done])
    }

    func testLearningCanBeOff() {
        let personal = PersonalDictionary(fileURL: nil)
        let t = typist([Self.german, Self.english], personal: personal)
        t.learnsWords = false
        for _ in 0..<3 { t.commit("weather", after: TypingContext()) }
        t.rejectCorrection(of: "Hakko")
        XCTAssertTrue(personal.isRejected("hakko"))
        XCTAssertTrue(personal.allWords.isEmpty)
        t.beginWord(TypingContext())
        XCTAssertGreaterThan(t.decoder.sources[1].weight, t.decoder.sources[0].weight)
    }

    func testAGlideThroughTheSpaceBarIsSeveralWords() {
        let t = typist()
        let map = t.keyMap!, space = map.spaceBar!
        let dip = CGPoint(x: space.midX, y: space.midY)
        func centres(_ word: String) -> [CGPoint] { word.map { map.centers[Int(KeyAlphabet.code(for: $0)!)] } }
        let corners: [CGPoint] = centres("das") + [dip] + centres("ist")
        var path: [CGPoint] = [corners[0]]
        for (from, to) in zip(corners, corners.dropFirst()) {
            for step in 1...10 {
                let f = CGFloat(step) / 10
                path.append(CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f))
            }
        }
        XCTAssertEqual(t.glide(path, times: nil, context: TypingContext(), limit: 3).first?.text.lowercased(), "das ist")
    }

    func testGlidesKnowLearnedWords() {
        let t = typist()
        XCTAssertEqual(t.glide([], times: nil, context: TypingContext(), limit: 3), [])
        let gesture = GestureSimulator(keyMap: t.keyMap!, sloppiness: 0.3)
        func glide(_ word: String) -> [Candidate] { t.glide(gesture.gesture(for: word, seed: 3).map(\.point), times: nil, context: TypingContext(["und"]), limit: 3) }
        XCTAssertEqual(glide("wahrscheinlich").first?.text, "wahrscheinlich")
        XCTAssertFalse(glide("Codext").contains { $0.text == "Codext" })
        for _ in 0..<2 { t.commit("Codext", after: TypingContext(["ist"])) }
        XCTAssertEqual(glide("Codext").first?.text, "Codext")
        t.setSupplementaryWords(["Okonkwo"])
        XCTAssertTrue(glide("Okonkwo").contains { $0.text == "Okonkwo" })
        XCTAssertEqual(glide("Codext").first?.text, "Codext")
    }

    func testSupplementaryWords() {
        let personal = PersonalDictionary(fileURL: nil)
        let t = typist(personal: personal)
        t.setSupplementaryWords(["Kübra Yılmaz", "Okonkwo", "Kübra"])
        t.type("Kübta", after: ["und"])
        XCTAssertEqual(t.reading.correction?.text, "Kübra")
        t.type("oko", after: ["und"])
        XCTAssertTrue(t.reading.candidates.contains { $0.text == "Okonkwo" })
        XCTAssertTrue(personal.allWords.isEmpty)
        for _ in 0..<2 { t.commit("Codext", after: TypingContext(["ist"])) }
        t.setSupplementaryWords([])
        XCTAssertNotEqual(t.result("Kübta", after: ["und"]), "Kübra")
        t.type("code", after: ["und"])
        XCTAssertTrue(t.reading.candidates.contains { $0.text == "Codext" })
    }
}
