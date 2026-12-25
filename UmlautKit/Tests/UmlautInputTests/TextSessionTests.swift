import UmlautLanguage
import UmlautLayout
import XCTest
@testable import UmlautInput

final class TextSessionTests: XCTestCase {
    private var document: FakeDocument!
    private var engine: ScriptedEngine!
    private var session: TextSession!

    override func setUp() {
        document = FakeDocument()
        engine = ScriptedEngine()
        session = TextSession(document: document)
        session.geometry = geometry(.letters)
        session.engine = engine
        // The keys follow the layer, like the coordinator does it.
        session.onChange = { [weak self] in
            guard let self, let session = self.session, session.geometry?.layout.layer != $0.layer else { return }
            session.geometry = self.geometry($0.layer)
        }
        session.begin()
    }

    private func geometry(_ layer: KeyboardLayer) -> KeyboardGeometry {
        KeyboardGeometry(layout: KeyboardLayouts.layout(for: layer), size: CGSize(width: 390, height: 216))
    }

    private func key(_ id: String) -> Key { session.geometry!.layout.allKeys.first { $0.id == id || $0.label == id }! }

    /// Types with whatever shift state the session is in, tapping key centres.
    private func type(_ text: String) {
        for c in text {
            let k = c == " " ? key("space") : key(String(c).lowercased())
            session.handle(.tap(k, at: session.geometry!.keyFrame(for: k)!.center))
            XCTAssertEqual(session.state.layer, session.geometry!.layout.layer)
        }
    }
    /// Types `text` on whichever layer has each character.
    private func enter(_ text: String) {
        for c in text {
            let id = c == " " ? "space" : String(c).lowercased()
            func has(_ id: String) -> Bool { session.geometry!.layout.allKeys.contains { $0.id == id || $0.label == id } }
            for layer in ["123", "#+=", "ABC"] where !has(id) && has(layer) { press(layer) }
            press(id)
        }
    }
    private func press(_ id: String) { session.handle(.tap(key(id), at: nil)) }
    private func glide(_ words: String...) {
        engine.glides.append(words)
        session.handle(.glide([CGPoint(x: 20, y: 30), CGPoint(x: 200, y: 30)], [0, 0.2]))
    }
    /// The user selects the last `part` of the text.
    private func select(_ part: String) {
        document.select(part)
        session.hostTextChanged()
    }
    private var strip: [String] { session.state.strip.map(\.text) }
    private var kinds: [StripItem.Kind] { session.state.strip.map(\.kind) }

    // MARK: Typing and shift

    func testSentencesStartWithACapital() {
        XCTAssertEqual(session.state.shift, .on)
        type("hallo du. na")
        XCTAssertEqual(document.text, "Hallo du. Na")
    }

    func testTheEngineFollowsEveryKeyWithItsTouchPoint() {
        type("hal")
        XCTAssertEqual(engine.word, "Hal")
        XCTAssertEqual(engine.tapPoints.compactMap { $0 }.count, 3)
        press("backspace")
        XCTAssertEqual(engine.word, "Ha")
        type("llo ")
        XCTAssertEqual(engine.word, "")
        XCTAssertEqual(engine.context.words, ["Hallo"])
        type("welt")
        XCTAssertEqual(engine.resumed, 0, "incremental all the way")
    }

    func testCapsLockAndHeldShift() {
        session.handle(.shiftDoubleTap)
        type("usa ")
        XCTAssertEqual(session.state.shift, .locked)
        press("shift")
        XCTAssertEqual(session.state.shift, .off)
        session.handle(.shiftHeld(true))
        type("eu")
        session.handle(.shiftHeld(false))
        type("ro")
        XCTAssertEqual(document.text, "USA EUro")
    }

    func testShiftSlideTypesOneCapital() {
        type("a")
        session.handle(.shiftSlide(key("b")))
        type("c")
        XCTAssertEqual(document.text, "ABc")
    }

    func testShiftLockEndsWithTheField() {
        session.handle(.shiftDoubleTap)
        session.traits = FieldTraits(capitalization: .none)
        XCTAssertEqual(session.state.shift, .off)
    }

    func testTheKeyboardComesUpClean() {
        session.handle(.shiftDoubleTap)
        session.begin()
        XCTAssertEqual(session.state.shift, .on, "the capital of a sentence, not a lock")
        type("betreff ")
        session.begin()
        type(" ")
        XCTAssertEqual(document.text, "Betreff  ")
        press("123")
        press("8")
        session.begin()
        XCTAssertEqual(session.state.layer, .letters)
        press("123")
        press("space")
        XCTAssertEqual(session.state.layer, .symbols, "the symbol was typed in the other field")
        session.traits = FieldTraits(content: .number)
        session.begin()
        XCTAssertEqual(session.state.layer, .numberPad)
    }

    func testWordsAndAllCapitalFields() {
        session.traits = FieldTraits(capitalization: .words)
        type("anna lena")
        XCTAssertEqual(document.text, "Anna Lena")
        session.traits = FieldTraits(capitalization: .all)
        type("x")
        XCTAssertEqual(session.state.shift, .locked)
    }

    // MARK: Corrections

    func testSpaceCorrectsAndBackspaceTakesItBackForGood() {
        engine.corrections["Hakko"] = "Hallo"
        type("hakko")
        XCTAssertEqual(strip, ["Hakko", "Hallo"])
        XCTAssertEqual(kinds, [.literal, .primary])
        type(" ")
        XCTAssertEqual(document.text, "Hallo ")
        XCTAssertEqual(session.state.strip.first, StripItem("Hakko", .literal))
        press("backspace")
        XCTAssertEqual(document.text, "Hakko")
        XCTAssertEqual(engine.rejected, ["Hakko"])
        type(" ")
        XCTAssertEqual(document.text, "Hakko ")
        XCTAssertEqual(engine.committed, ["Hakko"], "Hallo was never used")
    }

    func testThePunctuationThatCorrectedIsTakenBackToo() {
        engine.corrections["Hakko"] = "Hallo"
        type("hakko.")
        XCTAssertEqual(document.text, "Hallo.")
        press("backspace")
        XCTAssertEqual(document.text, "Hakko")
    }

    func testTheTypedWordCanBePickedBackAfterACorrection() {
        engine.corrections["Hakko"] = "Hallo"
        type("hakko ")
        session.pick(StripItem("Hakko", .literal))
        XCTAssertEqual(document.text, "Hakko ")
        type("da ")
        XCTAssertEqual(document.text, "Hakko da ")
        XCTAssertEqual(engine.committed, ["da"])
    }

    /// The m landed on the space bar: the second half brings the whole word back.
    func testASpaceThatWasALetterJoinsBothWords() {
        engine.joins["blu iger"] = "blumiger"
        type("und blu iger")
        XCTAssertEqual(engine.spaces.count, 2)
        XCTAssertEqual(session.state.strip.first { $0.kind == .primary }?.text, "blumiger")
        type(" ")
        XCTAssertEqual(document.text, "Und blumiger ")
        press("backspace")
        XCTAssertEqual(document.text, "Und blu iger")
        XCTAssertEqual(engine.rejected, ["blu iger"])
        type(" ")
        XCTAssertEqual(document.text, "Und blu iger ")
        XCTAssertEqual(engine.committed, ["Und", "blu", "iger"])
        engine.joins["blu mig"] = "blumig"
        type("blu mig ist")
        XCTAssertEqual(engine.committed.last, "blumig")
        XCTAssertEqual(engine.contexts.last, ["blu", "iger"])
    }

    func testPickingAJoinedWordReplacesBothHalves() {
        engine.joins["blu iger"] = "blumiger"
        type("und blu iger")
        session.pick(StripItem("blumiger", .primary))
        XCTAssertEqual(document.text, "Und blumiger ")
        type("und blu iger")
        session.pick(StripItem("iger", .literal))
        XCTAssertEqual(document.text, "Und blumiger und blu iger ")
        XCTAssertEqual(engine.rejected, ["blu iger"])
    }

    /// The s landed on shift: the engine hears where, and its reading takes the capital back too.
    func testAShiftThatWasALetter() {
        engine.corrections["Ehr"] = "sehr"
        let edge = CGPoint(x: 40, y: 116)
        type("und ")
        session.handle(.tap(key("shift"), at: edge))
        type("ehr")
        XCTAssertEqual(document.text, "Und Ehr")
        XCTAssertEqual(engine.misses, [Miss(.shift, at: edge, after: TypingContext(["Und"]))])
        type(" ")
        XCTAssertEqual(document.text, "Und sehr ")
        press("backspace")
        XCTAssertEqual(document.text, "Und Ehr")
        type(" kl")
        session.handle(.tap(key("shift"), at: edge))
        type("r")
        XCTAssertEqual(document.text, "Und Ehr klR")
        XCTAssertEqual(engine.misses.last, Miss(.shift, at: edge, after: TypingContext(["Und", "Ehr"])))
    }

    func testAShiftThatWasMeant() {
        var time = 0.0
        session.now = { time }
        let shift = key("shift"), edge = CGPoint(x: 40, y: 116)
        type("und ")
        session.handle(.tap(shift, at: nil))
        type("a ")
        session.handle(.shiftHeld(true))
        type("a")
        session.handle(.shiftHeld(false))
        type(" ")
        session.handle(.shiftDoubleTap)
        type("a ")
        session.handle(.tap(shift, at: edge))
        session.handle(.tap(shift, at: nil))
        type("a ")
        session.handle(.tap(shift, at: edge))
        press("backspace")
        type("a ")
        session.handle(.tap(shift, at: edge))
        time += 1.5
        type("a ")
        XCTAssertEqual(engine.misses, [])
        session.handle(.tap(shift, at: edge))
        time += 0.3
        type("a")
        XCTAssertEqual(engine.misses.count, 1)
        type("b")
        XCTAssertEqual(engine.misses.count, 1, "only the letter right after it")
    }

    /// The n landed on the space bar, which made a full stop of the space before it.
    func testAFullStopThatWasALetter() {
        engine.continuations["Iemand"] = "niemand"
        let low = CGPoint(x: 260, y: 166)
        func stop() { session.handle(.tap(key("space"), at: low)) }
        type("aber ")
        stop()
        type("iemand")
        XCTAssertEqual(document.text, "Aber. Iemand")
        XCTAssertEqual(engine.misses, [Miss(.space, at: low, after: TypingContext(["Aber"]))])
        XCTAssertEqual(session.state.strip.first { $0.kind == .primary }?.text, "niemand")
        type(" ")
        XCTAssertEqual(document.text, "Aber niemand ")
        press("backspace")
        XCTAssertEqual(document.text, "Aber. Iemand")
        XCTAssertEqual(engine.rejected, ["Iemand"])
        type(" ")
        XCTAssertEqual(document.text, "Aber. Iemand ")

        engine.continuations["Icht"] = "nicht"
        type("aber ")
        stop()
        type("icht so")
        XCTAssertEqual(document.text, "Aber. Iemand aber nicht so")
        XCTAssertEqual(engine.committed.last, "nicht")
        XCTAssertEqual(engine.contexts.last, ["Iemand", "aber"])
    }

    func testPickingAWordThatTakesTheFullStopBack() {
        engine.continuations["Iemand"] = "niemand"
        func start() {
            type("aber ")
            session.handle(.tap(key("space"), at: CGPoint(x: 260, y: 166)))
            type("iemand")
        }
        start()
        session.pick(StripItem("niemand", .primary))
        XCTAssertEqual(document.text, "Aber niemand ")
        XCTAssertEqual(engine.contexts.last, ["Aber"])
        start()
        session.pick(StripItem("Iemand", .literal))
        XCTAssertEqual(document.text, "Aber niemand aber. Iemand ")
        XCTAssertEqual(engine.rejected, ["Iemand"])
    }

    /// Taps the period, `offset` key widths from its middle.
    private func period(_ offset: CGFloat = -0.3) {
        let frame = session.geometry!.keyFrame(for: key("."))!
        session.handle(.tap(frame.key, at: CGPoint(x: frame.center.x + offset * frame.frame.width, y: frame.center.y)))
    }

    /// "Ab in die.Ukraine jetzt": the thumb went past the space bar.
    func testAPeriodThatWasASpace() {
        engine.corrections["ukraine"] = "Ukraine"
        type("ab in die")
        period()
        type("ukraine")
        XCTAssertEqual(document.text, "Ab in die.ukraine")
        XCTAssertEqual(engine.context.words, ["in", "die"])
        type(" ")
        XCTAssertEqual(document.text, "Ab in die Ukraine ")
        type("jetzt ")
        XCTAssertEqual(document.text, "Ab in die Ukraine jetzt ")
        XCTAssertFalse(engine.committed.contains("ukraine"))

        type("oder")
        period()
        type("morgen ")
        XCTAssertEqual(document.text, "Ab in die Ukraine jetzt oder morgen ")
        press("backspace")
        XCTAssertEqual(document.text, "Ab in die Ukraine jetzt oder.morgen")
        type(" ")
        XCTAssertEqual(document.text, "Ab in die Ukraine jetzt oder.morgen ", "taken back for good")
        press("backspace")
        type(" ")
        XCTAssertEqual(document.text, "Ab in die Ukraine jetzt oder.morgen ", "also the second time")
        XCTAssertEqual(engine.rejected, [], "nothing was wrong with the word")
    }

    func testPickingAWordAfterAPeriodThatWasASpace() {
        engine.corrections["ukraine"] = "Ukraine"
        type("die")
        period()
        type("ukraine")
        session.pick(StripItem("Ukraine", .primary))
        XCTAssertEqual(document.text, "Die Ukraine ")
        type("die")
        period()
        type("u")
        session.pick(StripItem("Ukraine", .alternate))
        XCTAssertEqual(document.text, "Die Ukraine die Ukraine ")
        type("oder")
        period()
        type("morgen")
        session.pick(StripItem("morgen", .literal))
        XCTAssertEqual(document.text, "Die Ukraine die Ukraine oder.morgen ")
    }

    func testAPeriodThatIsMeantStays() {
        type("hallo")
        period()
        type(" du ")
        XCTAssertEqual(document.text, "Hallo. Du ")
        type("ja")
        period(0.2)
        type("gut ")
        XCTAssertEqual(document.text, "Hallo. Du ja.gut ", "hit in the middle")
        type("die")
        period(0.2)
        type("frau ")
        XCTAssertEqual(document.text, "Hallo. Du ja.gut die frau ", "no sentence ends with an article")
        engine.corrections["de"] = "der"
        type("web")
        period()
        type("de ")
        XCTAssertEqual(document.text, "Hallo. Du ja.gut die frau web.de ")
        type("bzw")
        period()
        type("morgen ")
        XCTAssertTrue(document.text.hasSuffix("bzw.morgen "))
        type("mail")
        period()
        type("google")
        period()
        type("com ")
        XCTAssertTrue(document.text.hasSuffix(" mail.google.com "))
        type("ok")
        period()
        press("shift")
        type("bis ")
        XCTAssertTrue(document.text.hasSuffix(" ok.Bis "), "a capital by hand")
    }

    func testAnAbbreviationHasOneFullStop() {
        engine.corrections = ["usw": "usw.", "uws": "usw.", "tel": "Teil"]
        engine.abbreviations = ["usw", "tel"]
        type("a usw. tel. uws.")
        XCTAssertEqual(document.text, "A usw. tel. usw.")
        press("backspace")
        XCTAssertEqual(document.text, "A usw. tel. uws")
        type(" usw tel ")
        XCTAssertEqual(document.text, "A usw. tel. uws usw. Teil ")
        engine.completions["u"] = ["usw."]
        type("u")
        session.pick(StripItem("usw.", .alternate))
        type(". u")
        session.pick(StripItem("usw.", .alternate))
        type(",")
        XCTAssertEqual(document.text, "A usw. tel. uws usw. Teil usw. usw., ")
    }

    func testAGlideKeepsTheCapitalInsideAWord() {
        glide("iPhone")
        XCTAssertEqual(document.text, "iPhone ")
        glide("eBay")
        XCTAssertEqual(document.text, "iPhone eBay ")
    }

    func testAMissedSpaceTeachesBothWords() {
        engine.corrections["Ichbin"] = "Ich bin"
        type("ichbin d")
        XCTAssertEqual(document.text, "Ich bin d")
        XCTAssertEqual(engine.committed, ["Ich", "bin"])
        XCTAssertEqual(engine.contexts, [[], ["Ich"]])
    }

    func testNoCorrectionWhereTheFieldOrTheUserDeclines() {
        engine.corrections["Hakko"] = "Hallo"
        session.traits = FieldTraits(wantsNoCorrection: true)
        type("hakko ")
        session.traits = FieldTraits()
        session.options.correctsWords = false
        document.set("")
        session.hostTextChanged()
        type("hakko ")
        XCTAssertEqual(document.text, "Hakko ")
        XCTAssertEqual(engine.committed, ["Hakko"], "a field without correction teaches nothing")
    }

    func testAFieldWithoutCorrectionTeachesAndAsksNothing() {
        let taps = TapMap(fileURL: nil)
        var asked: [String] = []
        session = TextSession(document: document, tapMap: taps)
        session.geometry = geometry(.letters)
        session.engine = engine
        session.onSentenceCompleted = { asked.append($0) }
        session.onWordBoundary = { asked.append($0) }
        session.traits = FieldTraits(wantsNoCorrection: true)
        session.begin()
        type("sys ist da. ")
        glide("root", "rot")
        session.pick(session.state.strip[0])
        type("so. ")
        XCTAssertEqual(engine.committed, [])
        XCTAssertEqual(taps.totalSamples, 0)
        XCTAssertEqual(asked, [])
        session.traits = FieldTraits()
        type("sys ist da. ")
        XCTAssertEqual(engine.committed, ["Sys", "ist", "da"])
        XCTAssertGreaterThan(taps.totalSamples, 0)
        XCTAssertFalse(asked.isEmpty)
    }

    func testWithoutLearningNothingIsKept() throws {
        let taps = TapMap(fileURL: nil), keyMap = try XCTUnwrap(KeyMap(geometry: geometry(.letters)))
        taps.learn((0..<200).map { _ in TapMap.Sample(code: KeyAlphabet.code(for: "a")!, dx: 0.2, dy: 0.1) }, keyMap: keyMap)
        let learned = taps.totalSamples
        session = TextSession(document: document, tapMap: taps)
        session.geometry = geometry(.letters)
        session.engine = engine
        engine.corrections["Hakko"] = "Hallo"
        session.options.learns = false
        session.begin()
        XCTAssertFalse(engine.learnsWords)
        type("hakko ")
        press("backspace")
        XCTAssertEqual(document.text, "Hakko")
        XCTAssertEqual(strip, ["Hallo", "Hakko"])
        XCTAssertEqual(kinds, [.alternate, .primary], "nothing is about to change any more")
        type(" ist da. ")
        XCTAssertEqual(document.text, "Hakko ist da. ", "taken back all the same")
        XCTAssertEqual(engine.rejected, [])
        XCTAssertEqual(taps.totalSamples, learned)
        XCTAssertNotNil(session.state.tapOffsets, "what was learned before still helps")
    }

    func testWithoutTheTapMapEveryKeyIsHitWhereItIs() throws {
        let taps = TapMap(fileURL: nil), keyMap = try XCTUnwrap(KeyMap(geometry: geometry(.letters)))
        taps.learn((0..<200).map { _ in TapMap.Sample(code: KeyAlphabet.code(for: "a")!, dx: 0.2, dy: 0.1) }, keyMap: keyMap)
        let learned = taps.totalSamples
        session = TextSession(document: document, tapMap: taps)
        session.geometry = geometry(.letters)
        session.engine = engine
        session.options.usesTapMap = false
        session.begin()
        type("sys ist da. ")
        XCTAssertNil(session.state.tapOffsets)
        XCTAssertEqual(taps.totalSamples, learned)
    }

    func testAFieldWithoutCorrectionOnlyOffersShortcuts() {
        let shortcuts = ["mfg": "Mit freundlichen Grüßen", "a2b": "Anna zu Ben"]
        session.expansion = { shortcuts[$0.lowercased()] }
        session.traits = FieldTraits(wantsNoCorrection: true)
        type("mfg")
        XCTAssertEqual(session.state.strip.first, StripItem("Mit freundlichen Grüßen", .alternate))
        type(" ")
        XCTAssertEqual(document.text, "Mfg ")
        enter("a2b")
        session.pick(session.state.strip[0])
        XCTAssertEqual(document.text, "Mfg Anna zu Ben ")
        type("mfg")
        session.pick(session.state.strip[0])
        XCTAssertEqual(document.text, "Mfg Anna zu Ben Mit freundlichen Grüßen ")
        XCTAssertEqual(engine.committed, [])
    }

    func testPasswordsAndAddressesStayPrivate() {
        for content in [FieldTraits(isSecure: true), FieldTraits(content: .email, capitalization: .none)] {
            session.traits = content
            document.set("")
            session.hostTextChanged()
            type("geheim ")
            XCTAssertEqual(strip, [])
        }
        XCTAssertEqual(engine.committed, [])
        XCTAssertEqual(engine.word, "")
    }

    func testAShortcutExpands() {
        session.expansion = { $0.lowercased() == "mfg" ? "Mit freundlichen Grüßen" : nil }
        type("mfg ")
        XCTAssertEqual(document.text, "Mit freundlichen Grüßen ")
        press("backspace")
        XCTAssertEqual(document.text, "Mfg")
        type(" ")
        XCTAssertEqual(document.text, "Mfg ", "it was taken back for good")
        type("mfg ")
        XCTAssertEqual(document.text, "Mfg Mit freundlichen Grüßen ", "the next one is another word")
        press("backspace")
        press("backspace")
        type("g.")
        XCTAssertEqual(document.text, "Mfg mfg.")
    }

    func testAShortcutIsEverythingSinceTheLastSpace() {
        let shortcuts = ["@@": "max@post.de", "tel2": "0170 1234", "(c)": "©", "mfg": "Mit freundlichen Grüßen"]
        session.expansion = { shortcuts[$0.lowercased()] }
        enter("@@ tel2 (c) ")
        XCTAssertEqual(document.text, "max@post.de 0170 1234 © ")
        press("backspace")
        XCTAssertEqual(document.text, "max@post.de 0170 1234 (c)")
        enter(" x@@ 1mfg und/mfg ")
        XCTAssertEqual(document.text, "max@post.de 0170 1234 (c) x@@ 1mfg und/mfg ")
        document.set("")
        session.hostTextChanged()
        enter("(mfg ")
        XCTAssertEqual(document.text, "(Mit freundlichen Grüßen ")
        document.set("")
        session.hostTextChanged()
        enter("\"mfg (tel2 ")
        XCTAssertEqual(document.text, "„Mit freundlichen Grüßen (tel2 ")
        document.set("")
        session.hostTextChanged()
        enter("tel2")
        press("ABC")
        glide("und")
        XCTAssertEqual(document.text, "0170 1234 und ")
        document.set("tel2x", cursor: 4)
        session.hostTextChanged()
        type(" ")
        XCTAssertEqual(document.text, "tel2 x")
    }

    // MARK: Spaces and punctuation

    func testDoubleSpaceEndsTheSentence() {
        type("gut  ")
        XCTAssertEqual(document.text, "Gut. ")
        XCTAssertEqual(session.state.shift, .on)
    }

    func testDoubleSpaceNeedsTwoInARow() {
        type("gut ")
        session.handle(.moveCursor(-1))
        session.handle(.moveCursor(1))
        type(" ")
        XCTAssertEqual(document.text, "Gut  ")
    }

    func testQuotesAreTypographic() {
        press("123")
        press("\"")
        XCTAssertEqual(document.text, "„")
        press("ABC")
        type("ja")
        press("123")
        press("\"")
        XCTAssertEqual(document.text, "„Ja“")
    }

    func testClosingCharactersFinishTheWordLikeAFullStop() {
        engine.corrections = ["Nciht": "Nicht", "Udn": "Und", "Dre": "Der", "Ahllo": "Hallo", "Dsa": "Das"]
        for (typed, text) in [("(nciht)", "(Nicht)"), ("[udn]", "[Und]"), ("dre!", "Der!"), ("\"ahllo\"", "„Hallo“")] {
            document.set("")
            session.hostTextChanged()
            enter(typed)
            XCTAssertEqual(document.text, text)
            press("backspace")
            XCTAssertEqual(document.text.lowercased(), String(typed.dropLast()).replacingOccurrences(of: "\"", with: "„"), "taken back like any other")
            session.begin()
        }
        document.set("»")
        session.hostTextChanged()
        enter("dsa")
        session.handle(.alternate("«", key("a")))
        XCTAssertEqual(document.text, "»Das«")
    }

    func testAStraightQuoteTeachesTheWordToo() {
        session.options.correctsWords = false
        enter("\"hallo\"")
        XCTAssertEqual(document.text, "\"Hallo\"")
        XCTAssertEqual(engine.committed, ["Hallo"])
    }

    func testClosingBracketsHugAGlidedWord() {
        enter("(")
        press("ABC")
        glide("ja")
        enter(")")
        XCTAssertEqual(document.text, "(Ja) ")
        press("ABC")
        glide("und")
        enter("(")
        XCTAssertEqual(document.text, "(Ja) und (")
    }

    func testSmileysStayInOnePiece() {
        for (typed, text) in [(":)", "Hallo:) "), (";-)", "Hallo;-)"), (":(", "Hallo:("), (":/", "Hallo:/"), (".)", "Hallo.) "),
                              (":\"", "Hallo: „"), (", (", "Hallo, ("), (":3", "Hallo: 3"), ("/", "Hallo /")] {
            document.set("")
            session.hostTextChanged()
            glide("hallo")
            enter(typed)
            XCTAssertEqual(document.text, text)
            if session.state.layer != .letters { press("ABC") }
            session.typingPaused()
        }
    }

    func testSymbolsReturnToLettersAfterASpaceOrApostrophe() {
        type("um ")
        press("123")
        press("8")
        XCTAssertEqual(session.state.layer, .symbols)
        press("space")
        XCTAssertEqual(session.state.layer, .letters)
        type("geht")
        press("123")
        press("'")
        XCTAssertEqual(session.state.layer, .letters)
        type("s")
        XCTAssertEqual(document.text, "Um 8 geht's")
    }

    func testNumberFieldsKeepTheirSymbols() {
        session.traits = FieldTraits(content: .numbersAndPunctuation)
        press("1")
        press("space")
        XCTAssertEqual(session.state.layer, .symbols)
    }

    /// "?" is on another layer. Without the offsets the engine would read the word again and lose what it knew of its touches.
    func testTheWordKeepsItsTouchesOnTheSymbolsLayer() {
        session = TextSession(document: document, tapMap: TapMap(fileURL: nil))
        session.onChange = { [unowned self] in session.geometry = geometry($0.layer) }
        session.geometry = geometry(.letters)
        session.engine = engine
        type("lebens")
        let offsets = engine.tapOffsets
        XCTAssertNotNil(offsets)
        press("123")
        XCTAssertEqual(session.state.layer, .symbols)
        XCTAssertNil(session.state.tapOffsets)
        XCTAssertEqual(engine.tapOffsets, offsets)
    }

    // MARK: Glides

    func testGlidesSpaceThemselvesAndPunctuationHugsTheWord() {
        glide("hallo", "halle")
        XCTAssertEqual(document.text, "Hallo ")
        XCTAssertEqual(strip, ["Halle", "Hallo"])
        glide("Welt")
        type(".")
        XCTAssertEqual(document.text, "Hallo Welt. ")
        XCTAssertEqual(session.state.shift, .on)
    }

    func testTheNextGlideMayShowThatTheLastOneWasAnotherWord() {
        glide("das", "dass")
        glide("Haus")
        glide("würfe", "wurde")
        engine.secondThoughts = [1]
        glide("gebaut")
        XCTAssertEqual(document.text, "Das Haus wurde gebaut ")
        XCTAssertEqual(engine.choices, [[""], ["Das", "Dass"], ["Haus"], ["würfe", "wurde"]])
        press("backspace")
        XCTAssertEqual(document.text, "Das Haus wurde ")
        type("x")
        XCTAssertEqual(engine.committed, ["Das", "Haus", "wurde"], "only what stayed was used")
    }

    func testTheSameWordElsewhereIsNotTheLastGlide() {
        document.set("dass die Kinder und ")
        session.hostTextChanged()
        glide("die", "dir")
        document.set("dass die Kinder und die ", cursor: 9)
        session.hostTextChanged()
        engine.secondThoughts = [1]
        glide("das")
        XCTAssertEqual(document.text, "dass die das Kinder und die ")
    }

    func testAGlideTakenBackIsNoSecondThought() {
        glide("dem", "den")
        press("backspace")
        glide("den", "dem", "denn")
        engine.secondThoughts = [1]
        glide("Hund")
        XCTAssertEqual(engine.choices.last, ["Den", "Denn"])
        XCTAssertEqual(document.text, "Denn Hund ")
    }

    func testAGlideTheUserHasSeenToStaysAsItIs() {
        func next() { engine.secondThoughts = [1]; glide("dort"); engine.secondThoughts.removeAll() }
        glide("die", "sie")
        session.pick(StripItem("Sie", .alternate))
        next()
        XCTAssertEqual(document.text, "Sie dort ", "picked")
        document.set("")
        session.hostTextChanged()
        glide("die", "sie")
        type(",")
        next()
        XCTAssertEqual(document.text, "die, dort ", "a comma behind it")
        document.set("")
        session.hostTextChanged()
        session.options.correctsWords = false
        glide("die", "sie")
        next()
        XCTAssertEqual(document.text, "die dort ", "nothing is corrected")
    }

    func testAGlideAfterATypedWordFinishesIt() {
        engine.corrections["Hakko"] = "Hallo"
        type("hakko")
        glide("Welt")
        XCTAssertEqual(document.text, "Hallo Welt ")
        type("i")
        XCTAssertEqual(engine.committed, ["Hallo", "Welt"])
        XCTAssertEqual(engine.contexts, [[], ["Hallo"]])
    }

    func testAGlideAfterAFullStopStartsASentence() {
        type("ja.")
        glide("gut")
        XCTAssertEqual(document.text, "Ja. gut ")
        type("x")
        XCTAssertEqual(engine.contexts, [[], []])
    }

    func testBackspaceRemovesTheWholeGlidedWord() {
        glide("hallo")
        press("backspace")
        XCTAssertEqual(document.text, "")
        glide("hallo")
        type(" ")
        XCTAssertEqual(document.text, "Hallo ", "the space was there already")
        press("backspace")
        XCTAssertEqual(document.text, "Hallo")
    }

    func testAnAlternateReplacesTheGlidedWord() {
        glide("hallo", "halle", "hello")
        session.pick(StripItem("Halle", .alternate))
        XCTAssertEqual(document.text, "Halle ")
        XCTAssertEqual(strip, ["Hallo", "Halle", "Hello"])
        XCTAssertEqual(engine.committed, [])
        type("i")
        XCTAssertEqual(engine.committed, ["Halle"])
    }

    func testGlidesInsideAWordOrWithoutAResultTypeTheLastKey() {
        document.set("Haus", cursor: 2)
        session.hostTextChanged()
        glide("nein")
        XCTAssertEqual(document.text.count, 5)
        document.set("")
        session.hostTextChanged()
        engine.glides = []
        session.handle(.glide([CGPoint(x: 20, y: 30), CGPoint(x: 55, y: 30)], [0, 0.1]))
        XCTAssertEqual(document.text, "W")
    }

    func testAGlideInsideAWordPressesNoReturnOrBackspace() {
        document.set("Haustür", cursor: 4)
        session.hostTextChanged()
        for id in ["return", "backspace", "shift", "123"] {
            let end = session.geometry!.keyFrame(for: key(id))!.center
            session.handle(.glide([CGPoint(x: 200, y: 30), end], [0, 0.2]))
            XCTAssertEqual(document.text, "Haustür", id)
            XCTAssertEqual(session.state.layer, .letters, id)
        }
        session.handle(.glide([CGPoint(x: 200, y: 30), session.geometry!.keyFrame(for: key("a"))!.center], [0, 0.2]))
        XCTAssertEqual(document.text, "Hausatür")
    }

    func testNoSpaceAfterAnOpeningBracket() {
        press("123")
        press("(")
        press("ABC")
        glide("ja")
        XCTAssertEqual(document.text, "(Ja ")
    }

    func testAGlideAfterAClosingQuoteGetsASpace() {
        for (text, result) in [("„Hallo“", "„Hallo“ sagte "), ("»Hallo«", "»Hallo« sagte "), ("\"Hallo\"", "\"Hallo\" sagte "),
                               ("«Hallo»", "«Hallo» sagte "), ("Er: „Ja!“", "Er: „Ja!“ sagte "),
                               ("Er: „", "Er: „sagte "), ("Er: »", "Er: »sagte "), ("Er: “", "Er: “sagte "), ("Er (\"", "Er (\"sagte "),
                               ("Er: »‚", "Er: »‚sagte "), ("Er(", "Er(sagte ")] {
            document.set(text)
            session.hostTextChanged()
            glide("sagte")
            XCTAssertEqual(document.text.lowercased(), result.lowercased())
        }
    }

    // MARK: Learning from guesses

    func testAGlideTakenBackWasNeverUsed() {
        glide("root", "rot")
        press("backspace")
        glide("rot")
        XCTAssertEqual(engine.committed, [])
        glide("und")
        XCTAssertEqual(engine.committed, ["Rot"])
        session.handle(.deleteRepeat(wordwise: true))
        type("ist")
        XCTAssertEqual(engine.committed, ["Rot"])
        document.set("Und und ")
        session.hostTextChanged()
        glide("und")
        press("backspace")
        type("x")
        XCTAssertEqual(engine.committed, ["Rot"], "the same word further up is not the one")
    }

    func testAGuessCountsWhenTheUserGoesOn() {
        glide("ja")
        type(".")
        XCTAssertEqual(engine.committed, ["Ja"], "a sentence ended")
        glide("gut")
        type(", ")
        XCTAssertEqual(engine.committed, ["Ja"])
        enter("3")
        XCTAssertEqual(engine.committed, ["Ja", "Gut"])
        press("space")
        glide("und")
        session.pick(session.state.strip[0])
        glide("nein")
        press("return")
        XCTAssertEqual(engine.committed, ["Ja", "Gut", "und", "nein"])
        glide("doch")
        press("space")
        press("space")
        XCTAssertEqual(engine.committed.last, "Doch")
        glide("toll")
        session.insertFromPanel("🎉")
        XCTAssertEqual(engine.committed.last, "Toll")
    }

    /// The full stop that corrected the word can still take the correction back.
    func testACorrectionByAFullStopWaitsToo() {
        engine.corrections = ["Hakko": "Hallo", "Udn": "Und"]
        type("hakko.")
        XCTAssertEqual(engine.committed, [])
        press("backspace")
        type(". udn. ")
        XCTAssertEqual(engine.committed, ["Hakko", "Und"])
    }

    func testASentMessageEndsWithItsLastWord() {
        glide("danke")
        session.hostTextChanged()
        document.set("")
        session.hostTextChanged()
        XCTAssertEqual(engine.committed, ["Danke"])
        glide("root")
        document.set("Root ", cursor: 1)
        session.hostTextChanged()
        XCTAssertEqual(engine.committed, ["Danke"], "the user went back to it")
        glide("root")
        session.begin()
        type("x")
        XCTAssertEqual(engine.committed, ["Danke"])
    }

    // MARK: Strip

    func testCompletionsArePicked() {
        engine.completions["Wah"] = ["Wahrscheinlich", "Wahl"]
        type("wah")
        XCTAssertEqual(strip, ["Wahrscheinlich", "Wah", "Wahl"])
        session.pick(session.state.strip[0])
        XCTAssertEqual(document.text, "Wahrscheinlich ")
        XCTAssertEqual(engine.committed, ["Wahrscheinlich"])
        type(",")
        XCTAssertEqual(document.text, "Wahrscheinlich, ")
    }

    func testPredictionsContinueTheSentence() {
        type("das ")
        XCTAssertEqual(kinds, [.prediction, .prediction, .prediction])
        session.pick(session.state.strip[1])
        XCTAssertEqual(document.text, "Das ist ")
    }

    func testEmojiReplaceTheWordOrJoinIt() {
        session.emoji = { $0.lowercased() == "pizza" ? ["🍕"] : [] }
        type("pizza")
        XCTAssertEqual(session.state.strip.last, StripItem("🍕", .emoji))
        type(" ")
        session.pick(StripItem("🍕", .emoji))
        XCTAssertEqual(document.text, "Pizza 🍕 ")
        document.set("")
        session.hostTextChanged()
        type("pizza")
        session.pick(StripItem("🍕", .emoji))
        XCTAssertEqual(document.text, "🍕 ")
    }

    /// One thumb still rests on the letter when the other one picks.
    @MainActor
    func testAHeldLetterBelongsToThePickedWord() {
        let rig = TouchRig(session.geometry!.layout)
        rig.onEvent = { [session] in session!.handle($0) }
        func pick(_ item: StripItem) {
            if session.heldLettersBelong(to: item) { rig.engine.settleLetters() }
            session.pick(item)
        }
        engine.completions["Hal"] = ["Hallo"]
        rig.tap("h", "a", "l")
        let l = rig.press("l")
        pick(StripItem("Hallo", .alternate))
        rig.lift(l)
        XCTAssertEqual(document.text, "Hallo ")

        let d = rig.press("d")
        pick(StripItem("das", .prediction))
        rig.lift(d)
        XCTAssertEqual(document.text, "Hallo das ")

        glide("wir", "wie")
        let i = rig.press("i")
        pick(StripItem("wie", .alternate))
        rig.lift(i)
        XCTAssertEqual(document.text, "Hallo das wie i", "it starts the word after")

        let space = rig.press("space")
        pick(StripItem("ich", .alternate))
        rig.lift(space)
        rig.tap("w")
        XCTAssertEqual(document.text, "Hallo das wie ich w")
    }

    // MARK: Deleting

    func testHeldBackspaceDeletesWords() {
        type("eins zwei drei")
        session.handle(.deleteRepeat(wordwise: true))
        XCTAssertEqual(document.text, "Eins zwei ")
        session.handle(.deleteRepeat(wordwise: true))
        XCTAssertEqual(document.text, "Eins ")
    }

    func testDraggingFromBackspaceDeletesAndRestoresWholeWords() {
        type("eins zwei drei")
        press("backspace")
        XCTAssertEqual(document.text, "Eins zwei dre")
        session.handle(.deleteDrag(words: 1))
        XCTAssertEqual(document.text, "Eins zwei ")
        session.handle(.deleteDrag(words: 3))
        XCTAssertEqual(document.text, "")
        session.handle(.deleteDrag(words: 1))
        XCTAssertEqual(document.text, "Eins zwei ")
        session.handle(.deleteDragEnded(words: 0))
        XCTAssertEqual(document.text, "Eins zwei drei")
        session.handle(.deleteDrag(words: 1))
        session.handle(.deleteDragEnded(words: 1))
        type("x")
        XCTAssertEqual(document.text, "Eins zwei x")
    }

    // MARK: The host

    func testASlowHostIsNotMistakenForAnEdit() {
        document.lag = 3
        engine.corrections["Hakko"] = "Hallo"
        for c in "hakko du " {
            type(String(c))
            session.hostTextChanged()
        }
        XCTAssertEqual(document.text, "Hallo du ")
        XCTAssertEqual(engine.resumed, 0)
        press("backspace")
        XCTAssertEqual(document.text, "Hallo du")
    }

    func testForeignEditsAreNoticed() {
        type("hal")
        document.set("Ganz anders")
        session.hostTextChanged()
        XCTAssertEqual(engine.word, "anders")
        XCTAssertEqual(engine.context.words, ["Ganz"])
        document.set("")
        session.hostTextChanged()
        XCTAssertEqual(session.state.shift, .on)
    }

    func testTheCursorInsideAWordOffersNothing() {
        document.set("Haus", cursor: 2)
        session.hostTextChanged()
        XCTAssertEqual(strip, [])
        XCTAssertNil(session.state.letterPrior)
    }

    func testContextKnowsCommasAbbreviationsAndSentences() {
        func words(_ s: String) -> [String] { session.context(before: s[...]).words }
        XCTAssertEqual(words("Ich glaube, "), ["glaube", ","])
        XCTAssertEqual(words("Bis dann. "), [])
        XCTAssertEqual(words("Das ist z.B. "), ["z", "B"])
        XCTAssertEqual(words("Um 8 "), ["Um", "8"])
        XCTAssertEqual(words("Zeile\n"), [])
        XCTAssertEqual(words("(so "), ["so"])
        XCTAssertEqual(words("super 😀 "), ["super", TypingContext.other])
    }

    // MARK: Selections

    func testBackspaceOverASelectionRemovesOnlyTheSelection() {
        engine.corrections["schoen"] = "schön"
        document.set("Ich finde das schoen hier")
        select("hier")
        press("backspace")
        session.hostTextChanged()
        type(" ")
        XCTAssertEqual(document.text, "Ich finde das schoen  ")
        type("x")
        press("backspace")
        press("backspace")
        press("backspace")
        XCTAssertEqual(document.text, "Ich finde das schoen")
        XCTAssertEqual(engine.word, "schoen")
    }

    func testAShortcutBeforeADeletedSelectionStays() {
        session.expansion = { $0 == "mfg" ? "Mit freundlichen Grüßen" : nil }
        document.set("Viele mfg Daniel")
        select("Daniel")
        press("backspace")
        type(" ")
        XCTAssertEqual(document.text, "Viele mfg  ")
    }

    func testTheTextAfterADeletedSelectionStartsASentence() {
        document.set("Das ist gut. Morgen")
        select("Morgen")
        press("backspace")
        XCTAssertEqual(session.state.shift, .on)
        type("ja")
        XCTAssertEqual(document.text, "Das ist gut. Ja")
    }

    func testTypingOverASelectionReplacesIt() {
        document.set("Das ist gut hier")
        select("gut")
        type("toll")
        XCTAssertEqual(document.text, "Das ist toll hier")
        XCTAssertEqual(engine.word, "toll")
        XCTAssertEqual(engine.context.words, ["Das", "ist"])
        session.typingPaused()
        document.set("Das ist gut hier")
        select("gut")
        glide("toll")
        XCTAssertEqual(document.text, "Das ist toll  hier")
    }

    func testNothingReachesAcrossASelection() {
        engine.corrections = ["Teh": "The"]
        engine.joins["ab cd"] = "abcd"
        document.set("Tehab")
        select("ab")
        XCTAssertEqual(engine.word, "", "no word goes on over a selection")
        type(" ")
        XCTAssertEqual(document.text, "Teh ")

        document.set("ab cdx")
        select("x")
        type(".")
        XCTAssertEqual(document.text, "ab cd.")

        document.set("")
        session.hostTextChanged()
        type("teh ")
        XCTAssertEqual(document.text, "The ")
        document.set("The end")
        select("end")
        press("backspace")
        XCTAssertEqual(document.text, "The ", "a selection is deleted, a correction is not taken back")

        document.set("")
        session.hostTextChanged()
        glide("hallo")
        document.set("Hallo du")
        select("du")
        type(".")
        XCTAssertEqual(document.text, "Hallo .")

        document.set("Das ist gud. Ja")
        select("Ja")
        session.assistantSentence = ("Das ist gud.", "Das ist gut.")
        XCTAssertFalse(session.state.strip.contains { $0.kind == .assistant })
        XCTAssertFalse(session.replaceEnding("Das ist gud. ", with: "x"))
        XCTAssertEqual(document.text, "Das ist gud. Ja")
    }

    func testDraggingFromBackspaceCountsTheSelectionAsAWord() {
        document.set("Eins zwei drei")
        select("drei")
        press("backspace")
        session.handle(.deleteDrag(words: 1))
        XCTAssertEqual(document.text, "Eins zwei ")
        session.handle(.deleteDrag(words: 2))
        XCTAssertEqual(document.text, "Eins ")
        session.handle(.deleteDrag(words: 1))
        XCTAssertEqual(document.text, "Eins zwei ")
        session.handle(.deleteDragEnded(words: 0))
        XCTAssertEqual(document.text, "Eins zwei drei")
    }

    func testHeldBackspaceStartsWithTheSelection() {
        document.set("Eins zwei drei")
        select("drei")
        session.handle(.deleteRepeat(wordwise: true))
        XCTAssertEqual(document.text, "Eins zwei ")
        session.handle(.deleteRepeat(wordwise: true))
        XCTAssertEqual(document.text, "Eins ")
    }

    func testMovingTheCursorLeavesASelectionAtItsStart() {
        document.set("Eins zwei drei")
        select("zwei")
        session.handle(.moveCursor(1))
        type("x")
        session.hostTextChanged()
        XCTAssertEqual(document.text, "Eins zxwei drei")
        XCTAssertEqual(session.textBeforeCursor, "Eins zx")
    }

    /// UIKit counts UTF-16 units: an emoji is two of them or more.
    func testCursorStepsAreWholeCharacters() {
        document.set("ab😀👨‍👩‍👧cd", cursor: 3)
        XCTAssertEqual(document.utf16Offset(-1), -2)
        XCTAssertEqual(document.utf16Offset(-9), -4)
        XCTAssertEqual(document.utf16Offset(1), 8)
        XCTAssertEqual(document.utf16Offset(2), 9)
        XCTAssertEqual(document.utf16Offset(0), 0)
        document.select("😀")
        XCTAssertEqual(document.utf16Offset(1), 2, "from the start of the selection")
        XCTAssertEqual(document.utf16Offset(-1), -1)
    }

    func testASlowHostReportsADeletedSelection() {
        document.set("Das ist gut hier")
        select("gut")
        document.lag = 2
        press("backspace")
        session.hostTextChanged()
        type("to")
        session.hostTextChanged()
        document.lag = 0
        session.hostTextChanged()
        XCTAssertEqual(document.text, "Das ist to hier")
        XCTAssertEqual(session.textBeforeCursor, "Das ist to")
    }

    /// Whatever is typed, glided, picked, selected or dragged: the session knows the text the host has.
    func testTheSessionNeverLosesTheText() {
        var random = SplitMix(seed: 7)
        engine.corrections = ["teh": "the", "ab": "aber", "Ba": "Bau"]
        engine.completions = ["a": ["aber"], "b": ["bau"]]
        session.expansion = { ["mfg": "Mit Gruß", "@@": "max@post.de", "b2": "Bach"][$0] }
        for step in 0..<6000 {
            switch Int.random(in: 0..<24, using: &random) {
            case 0..<9: enter(String("tehabmfg".randomElement(using: &random)!))
            case 9, 10: enter(" ")
            case 11: enter(String(".,:!()\"@2-".randomElement(using: &random)!))
            case 12, 13: press("backspace")
            case 14:
                engine.glides.append(["wort", "wert"])
                session.handle(.glide([CGPoint(x: 20, y: 30), CGPoint(x: 200, y: 30)], [0, 0.2]))
                engine.glides.removeAll()
            case 15, 16: if let item = session.state.strip.randomElement(using: &random) { session.pick(item) }
            case 17: session.handle(.moveCursor(Int.random(in: -3...3, using: &random)))
            case 18: session.handle(.deleteRepeat(wordwise: Bool.random(using: &random)))
            case 19:
                press("backspace")
                for _ in 0..<3 { session.handle(.deleteDrag(words: Int.random(in: 0...3, using: &random))) }
                session.handle(.deleteDragEnded(words: Int.random(in: 0...2, using: &random)))
            case 20, 21:
                session.typingPaused()
                guard !document.text.isEmpty else { break }
                let text = Array(document.text), start = Int.random(in: 0..<text.count, using: &random)
                select(String(text[start...min(text.count - 1, start + Int.random(in: 0..<6, using: &random))]))
            case 22: session.hostTextChanged()
            default: session.typingPaused()
            }
            XCTAssertEqual([session.before, session.after], [document.textBefore, document.textAfter], "step \(step)")
            XCTAssertEqual(session.word, engine.word, "step \(step)")
            if session.before != document.textBefore { return }
        }
    }

    // MARK: Edits the host refuses

    func testAPauseShowsWhatTheHostRefused() {
        engine.corrections["Hallohal"] = "Hallo hallo"
        document.maximumLength = 5
        var time = 0.0, asked: [TimeInterval] = []
        session.now = { time }
        session.onEdit = { asked.append($0) }
        type("hallohal")
        XCTAssertEqual(document.text, "Hallo")
        XCTAssertEqual(asked.count, 8)
        for _ in 0..<2 {
            time += asked.last!
            session.typingPaused()
            XCTAssertEqual(engine.word, "Hallohal", "the host may only be busy")
        }
        time += asked.last!
        session.typingPaused()
        XCTAssertEqual(engine.word, "Hallo")
        XCTAssertEqual(time, 1.2, accuracy: 0.001)
        XCTAssertEqual(asked.count, 10, "nothing is left to confirm")
        type(" ")
        time += 1.2
        session.typingPaused()
        XCTAssertEqual(document.text, "Hallo")
        press("backspace")
        XCTAssertEqual(document.text, "Hall")
    }

    func testAPauseChangesNothingWhenTheHostTookEverything() {
        engine.corrections["Hakko"] = "Hallo"
        type("hakko ")
        session.typingPaused()
        XCTAssertEqual(session.state.strip.first, StripItem("Hakko", .literal))
        press("backspace")
        XCTAssertEqual(document.text, "Hakko")
        session.typingPaused()
        type("l")
        XCTAssertEqual(engine.word, "Hakkol")
    }

    // MARK: Justin

    func testJustinModeKnowsOneWord() {
        session.options.justinMode = true
        XCTAssertEqual(strip, ["Justin"])
        type("hallo ")
        glide("welt", "wert")
        session.traits = FieldTraits(content: .email, capitalization: .none)
        type("x ")
        XCTAssertEqual(document.text, "Justin Justin Justin ")
        XCTAssertEqual(engine.committed, [])
    }

    // MARK: Assistant

    func testAssistantEditsReplaceOnlyWhatIsStillThere() {
        type("das ist gut ")
        XCTAssertFalse(session.replaceEnding("etwas anderes", with: "x"))
        XCTAssertTrue(session.replaceEnding("Das ist gut ", with: "Das ist sehr gut."))
        XCTAssertEqual(session.insertAssistantText("Danke dir"), " Danke dir ")
        XCTAssertEqual(document.text, "Das ist sehr gut. Danke dir ")
        select("sehr gut")
        XCTAssertTrue(session.replaceSelection("sehr gut", with: "prima"))
        XCTAssertEqual(document.text, "Das ist prima. Danke dir ")
    }

    func testAResultForASelectionGoesNowhereElse() {
        document.set("Das ist sehr gut. Danke")
        select("sehr gut")
        document.set("Das ist sehr gut. Danke")
        XCTAssertFalse(session.replaceSelection("sehr gut", with: "prima"), "the host has not even reported the tap yet")
        select("Danke")
        XCTAssertFalse(session.replaceSelection("sehr gut", with: "prima"))
        XCTAssertEqual(document.text, "Das ist sehr gut. Danke")
    }

    func testACorrectedSentenceTakesTheStrip() {
        type("das ist gud. ")
        session.assistantSentence = ("Das ist gud.", "Das ist gut.")
        XCTAssertEqual(session.state.strip, [StripItem("Das ist gut.", .assistant)])
        session.pick(session.state.strip[0])
        XCTAssertEqual(document.text, "Das ist gut. ")
    }

    /// The assistant answers from its cache in the same call; showing the answer is not typing.
    func testAnAnswerIsNotAReasonToAskAgain() {
        var asked: [String] = [], typed = 0
        session.onWordBoundary = { [unowned self] text in
            asked.append(text)
            if asked.count < 50 { session.assistantContinuations = (text, ["so weiter"]) }
        }
        session.onTyping = { typed += 1 }
        type("das ist ")
        XCTAssertEqual(asked, ["Das ", "Das ist "])
        XCTAssertEqual(typed, 6)
        XCTAssertEqual(session.state.strip.first, StripItem("so weiter", .assistant))
        session.options.suggestsEmoji = false
        session.refresh()
        XCTAssertEqual(asked.count, 2)
        session.pick(session.state.strip[0])
        XCTAssertEqual(asked.last, "Das ist so weiter ")
    }

    func testAnIgnoredCorrectionDoesNotHoldUpContinuations() {
        type("das ist gud. ")
        session.assistantSentence = ("Das ist gud.", "Das ist gut.")
        type("ich ")
        session.assistantContinuations = (session.textBeforeCursor, ["komme"])
        XCTAssertEqual(session.state.strip.first, StripItem("komme", .assistant))
    }

    func testATextViewThatReportsWhileWeEditHasTheEdit() {
        var time = 0.0
        session.now = { time }
        document.onEdit = { [unowned self] in session.hostTextChanged() }
        engine.corrections = ["shcnell": "schnell"]
        for c in "das geht shcnell " { type(String(c)); time += 0.2 }
        XCTAssertEqual(document.text, "Das geht schnell ", "it was not waiting for anything")
        document.set("")
        XCTAssertEqual(session.textBeforeCursor, "", "the app cleared it, that is not an older text of ours")
        type("a")
        XCTAssertEqual(document.text, "A")
    }

    func testATextViewMayReportWhileWeEdit() {
        document.onEdit = { [unowned self] in session.hostTextChanged() }
        engine.corrections = ["Shcnell": "Schnell"]
        type("shcnell ")
        XCTAssertEqual(document.text, "Schnell ")
        session.handle(.tap(key("backspace"), at: nil))
        XCTAssertEqual(document.text, "Shcnell")
    }

    // MARK: Speed

    func testTheSessionItselfCostsNextToNothing() {
        type(String(repeating: "das ist ein ganz normaler satz mit worten. ", count: 12))
        let start = DispatchTime.now().uptimeNanoseconds
        let text = "und noch einer der gemessen wird "
        type(text)
        let perKey = Double(DispatchTime.now().uptimeNanoseconds - start) / Double(text.count) / 1e6
        print(String(format: "BENCH session overhead %.3f ms per key", perKey))
        XCTAssertLessThan(perKey, 1)
    }
}

/// Random numbers that are the same on every run.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
