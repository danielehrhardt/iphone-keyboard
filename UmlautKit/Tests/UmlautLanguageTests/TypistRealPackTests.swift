import CoreGraphics
import XCTest
import UmlautLayout
@testable import UmlautLanguage

/// What typing feels like with the packs that ship. Skipped where they haven't been built.
final class TypistRealPackTests: XCTestCase {

    private func typist(_ languages: KeyboardLanguage..., personal: PersonalDictionary = PersonalDictionary(fileURL: nil)) throws -> Typist {
        let packs = languages.compactMap(TestSupport.bundledPack)
        guard packs.count == languages.count else { throw XCTSkip("no language packs") }
        let t = Typist(packs: packs, personal: personal)
        t.keyMap = .reference(language: languages[0])
        return t
    }

    /// Types a sentence, words with a dead-centre finger, and returns the text it ends up as.
    private func sentence(_ text: String, _ t: Typist) -> String {
        var context = TypingContext(), out: [String] = []
        for word in text.split(separator: " ").map(String.init) {
            let result = t.result(word, after: context.words)
            for part in result.split(separator: " ").map(String.init) { t.commit(part, after: context); context = TypingContext(context.words + [part]) }
            out.append(result)
        }
        return out.joined(separator: " ")
    }

    func testTypos() throws {
        let t = try typist(.german)
        for (typed, context, wanted) in [
            ("vieleicht", ["ist"], "vielleicht"), ("nciht", ["ist"], "nicht"), ("ihc", ["bin"], "ich"), ("Hakko", [], "Hallo"), ("dnake", ["und"], "danke"),
            ("ichbin", ["und"], "ich bin"), ("fuer", ["ist"], "für"), ("schoen", ["ist"], "schön"), ("strasse", ["der"], "Straße"), ("weiss", ["ich"], "weiß"),
            ("haus", ["das"], "Haus"), ("morgem", ["bis"], "morgen"), ("wahrscheinlihc", ["ist"], "wahrscheinlich"), ("selbt", ["sich"], "selbst"), ("Ngebot", ["bei", "den"], "Angebot"),
            ("dieBetten", ["für"], "die Betten"), ("deineSchuhr", ["sind"], "deine Schuhe"), ("mitKübra", ["bin"], "mit Kübra"),
        ] {
            XCTAssertEqual(t.result(typed, after: context), wanted)
        }
    }

    func testTheFirstLanguageLeads() throws {
        XCTAssertEqual(try typist(.german, .english).predictions(after: TypingContext(), limit: 3).map(\.text), ["Ich", "Das", "Und"])
        XCTAssertEqual(try typist(.english, .german).predictions(after: TypingContext(), limit: 3).map(\.text).first, "I")
    }

    func testAnUnfinishedWordIsFinishedWhereOnlyOneFits() throws {
        let t = try typist(.german, .english)
        for (typed, context, wanted) in [
            ("tomorr", ["see", "you"], "tomorrow"), ("wahrsch", ["ich", "bin"], "wahrscheinlich"), ("vielleic", ["das", "ist"], "vielleicht"),
            ("interess", ["das", "ist"], "interessant"), ("definit", ["I", "will"], "definitely"),
            ("mor", ["bis"], "mor"), ("Seba", ["mit"], "Seba"), ("schreib", ["ich"], "schreib"), ("arbeit", ["er"], "arbeit"), ("Kübr", ["mit"], "Kübra"), ("Nexyu", ["bei"], "Nexyu"), ("supabas", ["mit"], "supabas"),
        ] {
            XCTAssertEqual(t.result(typed, after: context), wanted)
        }
        t.rejectCorrection(of: "tomorr")
        XCTAssertEqual(t.result("tomorr", after: ["see", "you"]), "tomorr")
    }

    func testDrawnOutWordsStay() throws {
        let t = try typist(.german, .english)
        for (typed, context, wanted) in [("sooo", ["war"], "sooo"), ("jooo", ["hey"], "jooo"), ("heyyyy", [], "heyyyy"), ("solll", ["ich"], "soll"), ("dasss", ["sagt"], "dass")] {
            XCTAssertEqual(t.result(typed, after: context), wanted)
        }
    }

    func testBorrowedNounsGetTheirCapital() throws {
        let t = try typist(.german, .english)
        XCTAssertEqual(sentence("ich bin im office", t), "ich bin im Office")
        XCTAssertEqual(sentence("das meeting ist online", t), "das Meeting ist online")
        XCTAssertEqual(sentence("das war eine fancy idee", t), "das war eine fancy Idee")
        for text in ["das ist nice", "das ist voll creepy", "die party war crazy"] { XCTAssertEqual(sentence(text, t).lowercased(), text); XCTAssertEqual(sentence(text, t).split(separator: " ").last, text.split(separator: " ").last) }
        XCTAssertEqual(sentence("ich bin on my way", try typist(.german, .english)), "ich bin on my way")
        XCTAssertEqual(sentence("see you in the office", try typist(.german, .english)), "see you in the office")
    }

    func testBesideAFinishedWordOnlyPlausibleOnesAreOffered() throws {
        let t = try typist(.german, .english)
        func offered(_ word: String, after context: [String]) -> [String] { _ = t.result(word, after: context); return t.reading.candidates.map(\.text) }
        XCTAssertEqual(offered("ist", after: ["das"]), [])
        XCTAssertEqual(offered("sind", after: ["wir"]), [])
        XCTAssertEqual(offered("Haus", after: ["im"]), ["Hause", "Haushalt"])
        XCTAssertTrue(offered("geht", after: ["wie"]).contains("geht's"))
        XCTAssertTrue(offered("don", after: ["i"]).contains("don't"))
    }

    /// CH, DI and IT are abbreviations, "ch", "di" and "it" are not.
    func testAbbreviationsStayOnlyAsTheyAreWritten() throws {
        let t = try typist(.german, .english)
        for (typed, context, wanted) in [
            ("Ch", [], "Ich"), ("di", ["alle", "an"], "die"), ("mi", ["so", "offen"], "mit"),
            ("LKW", ["der"], "LKW"), ("bzw", ["heute"], "bzw"), ("IT", ["die"], "IT"), ("Lkw", ["der"], "Lkw"),
        ] {
            XCTAssertEqual(t.result(typed, after: context), wanted)
        }
    }

    /// The first letter landed on the edge of shift, or low on the space bar right after a space.
    func testFirstLetterThatHitAnotherKey() throws {
        let t = try typist(.german, .english)
        func below(_ letter: Character, by depth: CGFloat = 0.56) -> CGPoint {
            let center = t.keyMap!.centers[Int(KeyAlphabet.code(for: letter)!)]
            return CGPoint(x: center.x, y: center.y + depth * t.keyMap!.pitchY)
        }
        func type(_ typed: String, for letter: Character, on key: Miss.Key, depth: CGFloat = 0.56, _ context: [String]) -> String {
            t.beginWord(key == .space ? TypingContext() : TypingContext(context))
            t.mayHaveMissed(Miss(key, at: below(letter, by: depth), after: TypingContext(context)))
            for c in typed { t.tap(c) }
            return t.reading.correction?.text ?? typed
        }
        for (typed, letter, context, wanted) in [
            ("Ehr", Character("s"), ["das", "ist"], "sehr"), ("Nderem", "a", ["unter"], "anderem"), ("Lso", "a", ["es", "ist"], "also"),
            ("Einem", "s", ["mit"], "seinem"), ("Ind", "s", ["wir"], "sind"), ("Tadt", "s", ["in", "der"], "Stadt"),
        ] {
            XCTAssertEqual(type(typed, for: letter, on: .shift, context), wanted)
        }
        for (typed, letter, context, wanted) in [
            ("Iemand", Character("n"), ["aber"], "niemand"), ("Erdient", "v", ["hat", "nicht"], "verdient"), ("Erschlechtert", "v", ["wird"], "verschlechtert"),
        ] {
            XCTAssertEqual(type(typed, for: letter, on: .space, context), wanted)
        }
        for (typed, context) in [
            ("Zeit", ["die"]), ("Kübra", ["mit"]), ("Schnuffi", ["mein"]), ("Anna", ["und"]), ("Uwe", ["mit"]), ("Eis", ["ein"]), ("Arbeit", ["die"]), ("Olli", ["und"]), ("Uhr", ["neun"]),
        ] {
            XCTAssertEqual(type(typed, for: "s", on: .shift, context), typed)
        }
        XCTAssertEqual(type("Till", for: "s", on: .shift, depth: 0.7, ["mit"]), "Till")

        // The s on shift, and then the b on the space bar.
        XCTAssertEqual(type("Ie", for: "s", on: .shift, ["um"]), "sie")
        t.endWord(withSpaceAt: below("b"))
        t.beginWord(TypingContext(["um", "sie"]))
        for c in "en" { t.tap(c) }
        XCTAssertEqual(t.reading.correction?.text, "sieben")
        XCTAssertEqual(t.reading.correction?.kind, .joined)

        _ = type("Eh", for: "s", on: .shift, ["das", "ist"])
        XCTAssertTrue(t.reading.candidates.prefix(2).contains { $0.text == "sehr" }, "the strip knows before the word is complete")
        for (typed, context) in [("Vielleicht", ["ist", "gut"]), ("Ich", ["ist", "gut"]), ("Aber", ["ist", "gut"]), ("Und", ["bin", "da"]), ("Er", ["sagt", "sie"]), ("Es", ["ist", "gut"])] {
            XCTAssertEqual(type(typed, for: "n", on: .space, context), typed)
        }
    }

    /// The full stop belongs to them; without one the dictionary's spelling still helps.
    func testAbbreviationsBeforeAFullStop() throws {
        let t = try typist(.german, .english)
        for word in ["usw", "Tel", "Mrd", "ca", "Dr", "etc", "insb"] {
            t.type(word, after: ["das", "ist"])
            XCTAssertTrue(t.reading.isAbbreviation, word)
        }
        for word in ["Haus", "Teil", "Mord", "us", "am", "ist"] {
            t.type(word, after: ["das", "ist"])
            XCTAssertFalse(t.reading.isAbbreviation, word)
        }
        XCTAssertEqual(t.result("usw", after: ["heute"]), "usw.")
    }

    /// The pack has Digga and digga: after two sentences that start with it the balance is the same.
    func testSentenceStartsDoNotTipTheCasing() throws {
        for word in ["digga", "moinsen", "jo"] {
            let t = try typist(.german, .english)
            XCTAssertEqual(t.result(word, after: ["ja"]), word)
            for _ in 0..<3 { t.commit(word.capitalizedFirst, after: TypingContext()) }
            XCTAssertEqual(t.result(word, after: ["ja"]), word)
        }
    }

    func testCapitalsInsideWords() throws {
        let t = try typist(.german, .english)
        for (typed, context, wanted) in [
            ("Iphone", [], "iPhone"), ("iphone", [], "iPhone"), ("Iphone", ["mein"], "iPhone"), ("ebay", [], "eBay"), ("Ipad", [], "iPad"),
            ("OneNote", [], "OneNote"), ("undKübra", ["du"], "und Kübra"), ("LocalStorage", ["der"], "Local Storage"),
        ] {
            XCTAssertEqual(t.result(typed, after: context), wanted)
        }
        XCTAssertEqual(t.glide(GlideTestSupport.syntheticPath(for: "iphone", keyMap: t.keyMap!), times: nil, context: TypingContext(), limit: 1).first?.text, "iPhone")
    }

    func testNamesSlangAndCompoundsStay() throws {
        let t = try typist(.german, .english)
        for (word, context) in [
            ("Schnuffi", ["mein"]), ("Kübra", ["mit"]), ("brudi", ["ja"]), ("Alter", []), ("hab", ["ich"]), ("ne", ["das", "ist"]), ("Weihnachtsmarktstand", ["am"]),
            ("iPhone", ["mein"]), ("WhatsApp", ["bei"]), ("lol", []), ("xq", ["und"]), ("essen", ["wir"]), ("Essen", ["das"]), ("Zeit", ["keine"]), ("ok", ["ja"]), ("digga", ["ja"]),
        ] {
            XCTAssertEqual(t.result(word, after: context), word)
        }
    }

    func testMixedSentencesTypeWithoutDamage() throws {
        let t = try typist(.german, .english)
        let mixed = "Ich habe das Meeting gecancelt because of the weather and I think we should talk tomorrow aber morgen bin ich wieder da"
        XCTAssertEqual(sentence(mixed, t), mixed)
    }

    func testStrip() throws {
        let t = try typist(.german)
        t.type("wahrscj", after: ["ist"])
        XCTAssertEqual(t.reading.candidates.first?.text, "wahrscheinlich")
        t.type("komm", after: ["ich"])
        XCTAssertEqual(t.reading.candidates.first?.text.hasPrefix("komm"), true)
        XCTAssertGreaterThan(t.reading.candidates.first?.text.count ?? 0, 4)
        XCTAssertTrue(t.predictions(after: TypingContext(["ich"]), limit: 3).contains { ["habe", "bin"].contains($0.text) })
        XCTAssertTrue(t.predictions(after: TypingContext(["guten"]), limit: 3).contains { $0.text == "Morgen" || $0.text == "Tag" })
    }

    func testLetterPrior() throws {
        let t = try typist(.german)
        t.type("Hall")
        XCTAssertEqual(t.letterPrior?.mostLikely, "o")
        t.type("Hallo")
        XCTAssertGreaterThan(t.letterPrior?.endProbability ?? 0, 0.5)
        t.type("kön", after: ["wir"])
        XCTAssertEqual(t.letterPrior?.mostLikely, "n")
        XCTAssertEqual(t.letterPrior?.endProbability ?? 1, LetterPrior.endProbabilityRange.lowerBound, accuracy: 0.05)
        t.type("xqzv")
        XCTAssertNil(t.letterPrior)
        let english = try typist(.english)
        english.type("kno", after: ["I"])
        XCTAssertEqual(english.letterPrior?.mostLikely, "w")
    }

    func testEnglish() throws {
        let t = try typist(.english, .german)
        for (typed, context, wanted) in [("teh", ["in"], "the"), ("dont", ["I"], "don't"), ("i", ["and"], "I"), ("becuase", ["is"], "because"), ("hello", ["say"], "hello")] {
            XCTAssertEqual(t.result(typed, after: context), wanted)
        }
    }
}
