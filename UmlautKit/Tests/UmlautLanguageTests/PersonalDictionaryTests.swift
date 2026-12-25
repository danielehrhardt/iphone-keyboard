import XCTest
import UmlautLayout
@testable import UmlautLanguage

final class PersonalDictionaryTests: XCTestCase {

    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("user-lexicon.json") }
    private var englishFile: URL { directory.appendingPathComponent("user-lexicon-en.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("personal-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    /// What Umlaut 1 wrote (`UserLexicon.Store`, dates as seconds since 1970).
    private let german = """
    {"words":{"Codext":{"word":"Codext","count":12,"lastUsed":1766000000.5},"einmal":{"word":"einmal","count":1,"lastUsed":1766000000}},
     "bigrams":{"bei":{"Codext":7}},"blocked":["doof"]}
    """
    private let english = """
    {"words":{"Codext":{"word":"Codext","count":3,"lastUsed":1767000000},"standup":{"word":"standup","count":4,"lastUsed":1766000000}},
     "bigrams":{"the":{"standup":2}},"blocked":["einmal","meh"]}
    """

    func testReadsBothFilesOfUmlaut1WithoutLosingAWord() throws {
        try german.write(to: file, atomically: true, encoding: .utf8)
        try english.write(to: englishFile, atomically: true, encoding: .utf8)
        func check(_ d: PersonalDictionary) {
            XCTAssertEqual(Set(d.allWords.map(\.word)), ["Codext", "einmal", "standup"])
            XCTAssertEqual(d.allWords.first?.word, "Codext")
            XCTAssertEqual(d.allWords.first?.count, 15)
            XCTAssertTrue(d.isLearned("standup"))
            XCTAssertFalse(d.isLearned("einmal"))
            XCTAssertTrue(d.isBlocked("doof"))
            XCTAssertTrue(d.isBlocked("meh"))
            XCTAssertFalse(d.isBlocked("einmal"), "known in one language, removed in the other: kept")
            XCTAssertEqual(d.followers(of: ["bei"]).count, 1)
            XCTAssertEqual(d.followers(of: ["the"]).count, 1)
        }
        let first = PersonalDictionary(fileURL: file, importing: [englishFile])
        check(first)
        first.learn("Neuland")
        first.saveNow()
        // The second start finds the English words in the file and doesn't count them again.
        let second = PersonalDictionary(fileURL: file, importing: [englishFile])
        XCTAssertEqual(second.allWords.count, 4)
        second.remove("Neuland")
        check(second)
        second.removeAll()
        second.saveNow()
        XCTAssertTrue(PersonalDictionary(fileURL: file, importing: [englishFile]).allWords.isEmpty)
    }

    func testEnglishFileAlone() throws {
        try english.write(to: englishFile, atomically: true, encoding: .utf8)
        XCTAssertTrue(PersonalDictionary(fileURL: file, importing: [englishFile]).isLearned("standup"))
    }

    func testLearning() {
        let d = PersonalDictionary(fileURL: file)
        d.learn("Codext", after: ["bei"])
        XCTAssertFalse(d.isLearned("Codext"))
        d.learn("Codext", after: ["ich", "bei"])
        XCTAssertTrue(d.isLearned("Codext"))
        d.learn("Codext", after: ["ich", "bei"])
        for secret in ["hunter2ABCdef", "aBcDeFgHiJ", "x", "mail@example"] {
            d.learn(secret); d.learn(secret)
            XCTAssertFalse(d.isLearned(secret))
        }
        d.saveNow()
        let again = PersonalDictionary(fileURL: file)
        XCTAssertTrue(again.isLearned("Codext"))
        XCTAssertGreaterThan(again.followers(of: ["ich", "bei"]).first!.probability, again.followers(of: ["du", "bei"]).first!.probability)
        again.remove("Codext")
        XCTAssertTrue(again.isBlocked("Codext"))
        again.learn("Codext"); again.learn("Codext")
        XCTAssertFalse(again.isLearned("Codext"), "a removed word is not learned again")
        XCTAssertTrue(again.followers(of: ["bei"]).isEmpty)
        again.add("Codext")
        XCTAssertTrue(again.isLearned("Codext"))
    }

    func testRejectedCorrections() {
        let d = PersonalDictionary(fileURL: file)
        d.rejectCorrection(of: "Hakko")
        XCTAssertTrue(d.isRejected("hakko"))
        XCTAssertTrue(d.isLearned("Hakko"))
        d.saveNow()
        XCTAssertTrue(PersonalDictionary(fileURL: file).isRejected("hakko"))
        d.remove("Hakko")
        XCTAssertFalse(d.isRejected("Hakko"))
        d.add("nich")
        XCTAssertTrue(d.isRejected("Nich"), "a word added by hand is right")
        d.add("Codext")
        XCTAssertTrue(d.isRejected("Codext"))
        XCTAssertFalse(d.isRejected("codext"), "becomes Codext")
        d.remove("Codext")
        XCTAssertFalse(d.isRejected("Codext"))
    }

    /// All that can be read in the files: without random names and hashes, and without counts and
    /// dates, which look like a code once in a while.
    private func texts() throws -> String {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
            .map { try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
            .replacing(/"(?:key|seen|deleted|journal)":"[^"]*"|:[0-9][0-9.e+-]*/, with: "")
    }

    private func type(_ text: String, _ d: PersonalDictionary) {
        var previous: [String] = []
        for word in text.split(separator: " ").map(String.init) { d.learn(word, after: previous); previous = Array((previous + [word]).suffix(2)) }
    }

    /// What may not be learned is no context either.
    func testSecretsAreNoContext() throws {
        let d = PersonalDictionary(fileURL: file)
        for _ in 0..<3 { type("das passwort ist sommer2024 und der code ist 4711 danke an max@firma.de schreiben cvc 123 bitte xK7zQpLmN gut a und b", d); d.saveNow() }
        for folding in [false, true] {
            d.saveNow(folding: folding)
            let text = try texts()
            for secret in ["sommer2024", "4711", "max@", "123", "xK7zQpLmN"] { XCTAssertFalse(text.contains(secret), secret) }
        }
        XCTAssertFalse(d.followers(of: ["passwort"]).isEmpty, "and the rest is learned as ever")
        XCTAssertFalse(d.followers(of: ["a"]).isEmpty, "a letter is a word: I am, à Paris")
    }

    /// What followed a word can be read from the second time on.
    func testASentenceTypedOnceCannotBeRead() throws {
        func table(_ name: String, _ d: PersonalDictionary) throws -> [String: [String: Double]] {
            d.saveNow(folding: true)
            return try JSONDecoder().decode(Tables.self, from: Data(contentsOf: file))[name]
        }
        struct Tables: Decodable {
            var bigrams, trigrams: [String: [String: Double]]
            subscript(name: String) -> [String: [String: Double]] { name == "bigrams" ? bigrams : trigrams }
        }
        let d = PersonalDictionary(fileURL: file)
        d.add("Alt")
        d.saveNow()
        type("morgen kommt der gerichtsvollzieher wegen der schulden", d)
        d.saveNow()
        XCTAssertTrue(try texts().contains("gerichtsvollzieher"))
        XCTAssertFalse(try texts().contains(#""der":{"gerichtsvollzieher""#), "nor in the journal")
        for name in ["bigrams", "trigrams"] { XCTAssertEqual(try table(name, d), [:]) }
        // A later start, and another process, still know that it was seen.
        let later = PersonalDictionary(fileURL: file)
        type("kommt der gerichtsvollzieher", later)
        for d in [later, PersonalDictionary(fileURL: file)] {
            XCTAssertEqual(try table("bigrams", d), ["kommt": ["der": 2], "der": ["gerichtsvollzieher": 2]])
            XCTAssertEqual(try table("trigrams", d), ["kommt der": ["gerichtsvollzieher": 2]])
        }
        type("kommt der gerichtsvollzieher", later)
        XCTAssertEqual(try table("trigrams", later), ["kommt der": ["gerichtsvollzieher": 3]])
    }

    /// Written before there were rules for this.
    func testOldFilesAreCleaned() throws {
        try """
        {"words":{"danke":{"word":"danke","count":2,"lastUsed":1766534400,"weight":2}},"journal":"X","agedAt":1766534400,"blocked":["doof","Peinlich"],
         "bigrams":{"4711":{"danke":5},"ist":{"danke":3,"schulden":1},"peinlich":{"danke":4},"doof":{"danke":4}},
         "trigrams":{"code 4711":{"danke":5},"ist sommer2024":{"und":2},"das ist":{"danke":2},"wegen der":{"schulden":1}}}
        """.write(to: file, atomically: true, encoding: .utf8)
        try english.write(to: englishFile, atomically: true, encoding: .utf8)
        try """
        {"forgetsAll":false,"removed":["Verflossene"],"added":[],"store":{"words":{"so":{"word":"so","count":1,"lastUsed":1766534400,"weight":1}},"journal":"X",
         "bigrams":{"0815":{"so":2},"so":{"danke":1}},"trigrams":{},"blocked":["Verflossene"],"rejected":[],"imported":[]}}
        """.write(to: directory.appendingPathComponent("user-lexicon.journal"), atomically: true, encoding: .utf8)
        let d = PersonalDictionary(fileURL: file, importing: [englishFile])
        // Right away, not with the next change.
        XCTAssertFalse(FileManager.default.fileExists(atPath: englishFile.path))
        let text = try texts()
        for gone in ["4711", "sommer2024", "schulden", "doof", "Peinlich", "meh", "wegen", "0815", "Verflossene", #""so":{"danke""#] { XCTAssertFalse(text.contains(gone), gone) }
        for d in [d, PersonalDictionary(fileURL: file)] {
            XCTAssertEqual(d.followers(of: ["das", "ist"]).count, 1)
            for word in ["doof", "Peinlich", "meh", "Verflossene"] { XCTAssertTrue(d.isBlocked(word), word) }
            XCTAssertFalse(d.isBlocked("danke"))
            XCTAssertTrue(d.allWords.contains { $0.word == "so" })
        }
        d.learn("schulden", after: ["wegen", "der"]); d.learn("schulden")
        XCTAssertFalse(d.followers(of: ["wegen", "der"]).isEmpty, "seen once in the old file")
    }

    /// Without full access, or on a full phone.
    func testAnOldFileThatCannotBeReplacedStillCounts() throws {
        try german.write(to: file, atomically: true, encoding: .utf8)
        func allow(_ mode: Int) throws { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: directory.path) }
        try allow(0o500)
        defer { try? allow(0o700) }
        let d = PersonalDictionary(fileURL: file)
        XCTAssertTrue(d.isLearned("Codext"))
        XCTAssertTrue(d.isBlocked("doof"))
        d.learn("Neuland")
        d.saveNow()
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), german)
        try allow(0o700)
        d.saveNow()
        XCTAssertFalse(try texts().contains("doof"))
        XCTAssertEqual(PersonalDictionary(fileURL: file).allWords.count, 3)
    }

    func testADeletedWordCannotBeRead() throws {
        let d = PersonalDictionary(fileURL: file), other = PersonalDictionary(fileURL: file)
        for word in ["Peinlich", "Alt"] { d.add(word); for _ in 0..<2 { d.learn(word, after: ["wie"]); d.learn("war", after: ["das", word]) } }
        d.saveNow(folding: true)
        other.reloadIfChanged()
        d.remove("Peinlich")
        d.saveNow()
        XCTAssertFalse(try String(contentsOf: directory.appendingPathComponent("user-lexicon.journal"), encoding: .utf8).contains("einlich"))
        other.reloadIfChanged()
        d.saveNow(folding: true)
        XCTAssertFalse(try texts().contains("einlich"))
        for d in [d, other, PersonalDictionary(fileURL: file)] {
            for _ in 0..<3 { d.learn("Peinlich", after: ["wie"]); d.learn("ist", after: ["Peinlich"]) }
            XCTAssertTrue(d.isBlocked("Peinlich"))
            XCTAssertFalse(d.allWords.contains { $0.word == "Peinlich" })
            XCTAssertEqual(d.followers(of: ["wie"]).count, 1)
            XCTAssertTrue(d.followers(of: ["Peinlich"]).isEmpty, "nor as a context")
            XCTAssertTrue(d.isLearned("Alt"))
        }
        d.saveNow(folding: true)
        XCTAssertFalse(try texts().contains("einlich"))
        d.add("Peinlich")
        XCTAssertFalse(d.isBlocked("Peinlich"))
        XCTAssertTrue(d.isLearned("Peinlich"))
    }

    func testARejectionWithoutLearning() {
        let d = PersonalDictionary(fileURL: file)
        d.rejectCorrection(of: "Hakko", learning: false)
        d.saveNow()
        for d in [d, PersonalDictionary(fileURL: file)] {
            XCTAssertTrue(d.isRejected("hakko"))
            XCTAssertTrue(d.allWords.isEmpty)
        }
    }

    /// Umlaut 1 noted a correction the user took back only by learning the word.
    func testWordsOfUmlaut1ThatNoDictionaryHasAreNotCorrected() throws {
        try german.replacingOccurrences(of: #""words":{"#, with: #""words":{"Tag":{"word":"Tag","count":9,"lastUsed":1766000000},"#)
            .write(to: file, atomically: true, encoding: .utf8)
        try english.write(to: englishFile, atomically: true, encoding: .utf8)
        let pack = try TestSupport.pack(sentences: ["guten tag"])
        XCTAssertFalse(pack.casings(of: "Tag").isEmpty)
        let d = PersonalDictionary(fileURL: file, importing: [englishFile], packs: { [pack] })
        func check(_ d: PersonalDictionary) {
            XCTAssertTrue(d.isRejected("Codext"))
            XCTAssertTrue(d.isRejected("standup"))
            XCTAssertFalse(d.isRejected("Tag"), "a word like any other")
            XCTAssertFalse(d.isRejected("einmal"), "seen once, maybe a typo")
            XCTAssertFalse(d.isRejected("Neuland"), "learned since: a typo is typed twice at times")
        }
        for _ in 0..<3 { d.learn("Neuland") }
        check(d)
        d.saveNow()
        check(PersonalDictionary(fileURL: file, importing: [englishFile], packs: { XCTFail("asked again"); return [] }))
    }

    /// Positions are only good for the list they were made for, and the epoch tells.
    func testAnotherOrderIsAnotherEpoch() throws {
        let d = PersonalDictionary(fileURL: file), other = PersonalDictionary(fileURL: file)
        for word in ["Codext", "Neuland"] { d.add(word); d.learn(word, after: ["bei"]); d.learn(word, after: ["bei"]) }
        d.saveNow()
        let old = d.learnedWords()
        XCTAssertEqual(d.learnedWord("Neuland")?.index, 1)
        XCTAssertEqual(d.learnedWords(from: 1, epoch: old.epoch).words.map(\.text), ["Neuland"])
        other.reloadIfChanged()
        other.remove("Codext")
        other.saveNow()
        d.reloadIfChanged()
        let new = d.learnedWords(from: 1, epoch: old.epoch)
        XCTAssertNotEqual(new.epoch, old.epoch)
        XCTAssertEqual(new.words.map(\.text), ["Neuland"])
        XCTAssertEqual(d.followers(of: ["bei"]).map(\.index), [0])
    }

    /// The keyboard and the app write the same file; neither undoes what the other did.
    func testTwoProcesses() {
        let keyboard = PersonalDictionary(fileURL: file), app = PersonalDictionary(fileURL: file)
        keyboard.add("Alt")
        keyboard.saveNow()
        app.reloadIfChanged()
        XCTAssertTrue(app.isLearned("Alt"))
        app.remove("Alt")
        keyboard.learn("Neu"); keyboard.learn("Neu")
        app.saveNow()
        keyboard.saveNow()
        app.reloadIfChanged()
        for d in [keyboard, app, PersonalDictionary(fileURL: file)] {
            XCTAssertTrue(d.isLearned("Neu"))
            XCTAssertFalse(d.isLearned("Alt"))
        }
    }

    /// Both save at the same moment, over and over.
    func testNothingIsLostWhenBothSaveAtOnce() throws {
        try german.write(to: file, atomically: true, encoding: .utf8)
        let sides = ["App", "Tastatur"].map { ($0, PersonalDictionary(fileURL: file)) }
        DispatchQueue.concurrentPerform(iterations: 2) { side in
            let (name, d) = sides[side]
            for i in 0..<500 {
                d.add(name + Self.letters(i))
                if i % 2 == 1 { d.remove(name + Self.letters(i - 1)) }
                d.saveNow()
            }
        }
        let words = Set(PersonalDictionary(fileURL: file).allWords.map(\.word))
        for (name, _) in sides {
            XCTAssertEqual((0..<500).filter { $0 % 2 == 1 && !words.contains(name + Self.letters($0)) }.count, 0, "lost, \(name)")
            XCTAssertEqual((0..<500).filter { $0 % 2 == 0 && words.contains(name + Self.letters($0)) }.count, 0, "came back, \(name)")
        }
        XCTAssertTrue(words.contains("Codext"))
    }

    private static func letters(_ i: Int) -> String { String(String(i).map { Array("abcdefghij")[Int(String($0))!] }) }

    /// The journal is a sum: neither the order nor the time of day can be read from the files.
    func testTheFilesDoNotTellWhatWasTypedOneAfterTheOther() throws {
        let words = ["wir", "treffen", "uns", "morgen", "bei", "Anna", "und", "Codext"]
        func files(_ order: [String], _ name: String) throws -> [String] {
            let folder = directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent("user-lexicon.json"))
            let d = PersonalDictionary(fileURL: folder.appendingPathComponent("user-lexicon.json"))
            for word in order { d.learn(word, after: ["ganz"]); d.saveNow() }
            return try ["json", "journal"].map { try String(contentsOf: folder.appendingPathComponent("user-lexicon." + $0), encoding: .utf8) }
        }
        // Both with the same key.
        let first = PersonalDictionary(fileURL: file)
        first.add("Alt")
        first.saveNow()
        let one = try files(words, "one"), other = try files(words.reversed(), "other")
        func anonymous(_ text: String) -> String { text.replacing(/[0-9A-F]{8}-[0-9A-F-]{27}/, with: "") }
        XCTAssertEqual(one.map(anonymous), other.map(anonymous))
        XCTAssertTrue(one[1].contains("treffen"))
        for text in one {
            let times = text.matches(of: /"(?:lastUsed|agedAt)":([0-9.e+]+)/).compactMap { Double($0.output.1) }
            XCTAssertFalse(times.isEmpty)
            for time in times { XCTAssertEqual(time.truncatingRemainder(dividingBy: 86_400), 0) }
            // Nor any other number that could be one.
            XCTAssertEqual(text.matches(of: /:([0-9]{9,}[0-9.]*)/).filter { (Double($0.output.1) ?? 0).truncatingRemainder(dividingBy: 86_400) != 0 }.count, 0)
        }
    }

    func testFoldingLeavesNoJournal() throws {
        let journal = directory.appendingPathComponent("user-lexicon.journal")
        let d = PersonalDictionary(fileURL: file), other = PersonalDictionary(fileURL: file)
        d.add("Alt")
        d.saveNow()
        for _ in 0..<2 { d.learn("Codext", after: ["bei"]) }
        d.saveNow()
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path))
        d.learn("Codext", after: ["bei"])
        let epoch = d.learnedWords().epoch
        d.saveNow(folding: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        XCTAssertEqual(d.learnedWords().epoch, epoch, "nothing new for the engine")
        // Nothing left to do: the file stays.
        let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        d.saveNow(folding: true)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, date)
        d.learn("Codext")
        d.saveNow()
        // The other process folds what it has not read yet.
        other.saveNow(folding: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        d.reloadIfChanged()
        for d in [d, other, PersonalDictionary(fileURL: file)] {
            XCTAssertEqual(d.allWords.first { $0.word == "Codext" }?.count, 4)
            XCTAssertEqual(d.followers(of: ["bei"]).count, 1)
        }
    }

    /// Learned, removed and added again within one journal.
    func testTheSumOfChangesIsWhatTheyMadeOneAfterTheOther() {
        let d = PersonalDictionary(fileURL: file)
        d.add("Alt"); d.saveNow()
        func save(_ changes: () -> Void) { changes(); d.saveNow() }
        save { d.learn("Codext", after: ["bei"]); d.learn("Codext"); d.learn("Neuland") }
        save { d.remove("Codext"); d.learn("Codext") }
        save { d.remove("Alt"); d.add("Alt"); d.learn("Alt") }
        save { d.rejectCorrection(of: "Hakko"); d.remove("Hakko") }
        save { d.remove("nich") }
        save { d.rejectCorrection(of: "nich") }
        for d in [d, PersonalDictionary(fileURL: file)] {
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: d.allWords.map { ($0.word, $0.count) }), ["Alt": 3, "Neuland": 1, "nich": 2])
            XCTAssertEqual(["Codext", "Alt", "Hakko", "nich"].map(d.isBlocked), [true, false, true, false])
            XCTAssertEqual(["Codext", "Alt", "Hakko", "nich"].map(d.isRejected), [false, true, false, true])
            XCTAssertTrue(d.followers(of: ["bei"]).isEmpty)
        }
    }

    /// A word costs a little journal, not the whole file, which is written again once in a while.
    func testSavingAWordDoesNotWriteEverything() throws {
        let words = (0..<3000).map { #""\#(Self.letters($0))":{"word":"\#(Self.letters($0))","count":3,"lastUsed":1766000000}"# }.joined(separator: ",")
        try (#"{"words":{"# + words + "}}").write(to: file, atomically: true, encoding: .utf8)
        let d = PersonalDictionary(fileURL: file)
        func size(_ name: String) throws -> Int { try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(name).path)[.size] as! Int }
        func written() throws -> Date { try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as! Date }
        d.learn("Neuland")
        d.saveNow()
        var date = try written(), rewrites = 0
        for i in 0..<1800 {
            d.learn("wort" + Self.letters(i), after: ["ein", "langes"])
            d.saveNow()
            let now = try written()
            if now != date { (date, rewrites) = (now, rewrites + 1) }
        }
        XCTAssertLessThan(rewrites, 10)
        XCTAssertGreaterThan(rewrites, 0)
        XCTAssertLessThan(try size("user-lexicon.journal"), 100_000)
        let again = PersonalDictionary(fileURL: file)
        XCTAssertEqual(again.allWords.count, 4801)
    }

    /// iOS may end either process at any moment.
    func testAKillInTheMiddleOfASave() throws {
        let journal = directory.appendingPathComponent("user-lexicon.journal")
        let d = PersonalDictionary(fileURL: file)
        d.add("Alt")
        d.saveNow()
        for _ in 0..<3 { d.learn("Codext") }
        d.saveNow()
        // In the middle of writing the journal.
        try Data(#"{"added":[],"store":{"words":{"Unfer"#.utf8).write(to: directory.appendingPathComponent("user-lexicon.tmp"))
        let next = PersonalDictionary(fileURL: file)
        next.learn("Neuland")
        next.saveNow()
        let old = try Data(contentsOf: journal)
        let count = { PersonalDictionary(fileURL: self.file).allWords.reduce(into: [:]) { $0[$1.word] = $1.count } }
        XCTAssertEqual(count(), ["Alt": 2, "Codext": 3, "Neuland": 1])
        // Between the whole file and the journal it makes superfluous.
        next.learn("Codext")
        next.saveNow(folding: true)
        let before = count()
        try old.write(to: journal)
        XCTAssertEqual(count()["Neuland"], 1)
        XCTAssertEqual(count()["Alt"], 2)
        next.learn("Schluss")
        next.saveNow()
        XCTAssertEqual(count(), before.merging(["Schluss": 1]) { $1 })
    }

    func testDeletingAllWordsLeavesNothingInTheFolder() throws {
        try german.write(to: file, atomically: true, encoding: .utf8)
        try english.write(to: englishFile, atomically: true, encoding: .utf8)
        try german.write(to: file.appendingPathExtension("damaged"), atomically: true, encoding: .utf8)
        try english.write(to: englishFile.appendingPathExtension("damaged"), atomically: true, encoding: .utf8)
        // From a process that was killed while it wrote.
        try german.write(to: directory.appendingPathComponent("user-lexicon.tmp"), atomically: true, encoding: .utf8)
        let d = PersonalDictionary(fileURL: file, importing: [englishFile])
        d.learn("Neuland"); d.saveNow()
        d.learn("Neuland"); d.saveNow()
        d.removeAll()
        d.saveNow()
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            XCTAssertFalse(name.contains("-en") || name.hasSuffix("damaged"), name)
            let text = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            for word in ["Codext", "standup", "Neuland", "doof"] { XCTAssertFalse(text.contains(word), "\(word) in \(name)") }
        }
        XCTAssertTrue(PersonalDictionary(fileURL: file, importing: [englishFile]).allWords.isEmpty)
    }

    /// The keyboard comes up and is typed on before the file is read.
    func testTypingGoesOnWhileTheFileIsRead() throws {
        // Large enough to take a while; older than "einmal", for not all of them are kept.
        let words = (0..<40_000).map { #""wort\#($0)":{"word":"wort\#($0)","count":1,"lastUsed":1700000000}"# }.joined(separator: ",")
        try german.replacingOccurrences(of: #"{"words":{"#, with: #"{"words":{"# + words + ",").write(to: file, atomically: true, encoding: .utf8)
        let d = PersonalDictionary(fileURL: file, inBackground: true)
        d.reloadIfChanged(inBackground: true)
        for word in ["einmal", "Neuland", "Neuland"] { d.learn(word) }
        XCTAssertTrue(d.isLearned("Neuland"))
        XCTAssertFalse(d.isLearned("Codext"), "did not wait for the file")
        wait(for: [expectation(for: NSPredicate { _, _ in d.isLearned("Codext") }, evaluatedWith: nil)], timeout: 30)
        d.saveNow()
        for d in [d, PersonalDictionary(fileURL: file)] {
            XCTAssertTrue(d.isLearned("Neuland"))
            XCTAssertTrue(d.isLearned("einmal"), "once in the file and once while it was read")
        }
    }

    func testSavesByItself() {
        let d = PersonalDictionary(fileURL: file)
        d.add("Codext")
        let saved = expectation(description: "saved")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { saved.fulfill() }
        wait(for: [saved], timeout: 5)
        XCTAssertTrue(PersonalDictionary(fileURL: file).isLearned("Codext"))
    }

    func testDamagedFileIsSetAside() throws {
        try "{ nonsense".write(to: file, atomically: true, encoding: .utf8)
        let d = PersonalDictionary(fileURL: file)
        d.add("Codext")
        d.saveNow()
        XCTAssertTrue(PersonalDictionary(fileURL: file).isLearned("Codext"))
        XCTAssertEqual(try String(contentsOf: file.appendingPathExtension("damaged"), encoding: .utf8), "{ nonsense")
    }

    func testStaysBounded() {
        let d = PersonalDictionary(fileURL: nil)
        let letters = Array("abcdefghij")
        func word(_ i: Int) -> String { "w" + String(i).map { letters[Int(String($0))!] } }
        for _ in 0..<3 { d.learn("Liebling") }
        for i in 0..<(PersonalDictionary.Tuning.maxWords + 100) { d.learn(word(i)) }
        XCTAssertLessThanOrEqual(d.allWords.count, PersonalDictionary.Tuning.maxWords)
        XCTAssertTrue(d.isLearned("Liebling"), "the most used words survive")
        // What follows them, too.
        for _ in 0..<3 { d.learn("Liebling", after: ["mein"]) }
        for i in 0..<60_000 { d.learn("Liebling" + Self.letters(i / 2 % 4000), after: ["so", "mein" + Self.letters(i / 8000)]) }
        for count in d.followerCounts {
            XCTAssertLessThanOrEqual(count, PersonalDictionary.Tuning.maxFollowers)
            XCTAssertGreaterThan(count, PersonalDictionary.Tuning.maxFollowers / 2)
        }
        for i in 0..<40_000 { d.learn("Liebling" + Self.letters(i % 4000), after: ["und", "dein" + Self.letters(i / 4000)]) }
        XCTAssertLessThanOrEqual(d.seenCount, PersonalDictionary.Tuning.maxSeen)
        XCTAssertGreaterThan(d.seenCount, PersonalDictionary.Tuning.maxSeen / 2)
        XCTAssertTrue(d.followers(of: ["mein"]).contains { $0.index == d.learnedWord("Liebling")?.index })
    }

    func testUseFromManyThreads() {
        let d = PersonalDictionary(fileURL: file)
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            d.learn(["eins", "zwei", "drei"][i % 3], after: ["und"])
            _ = d.learnedWords()
            if i % 50 == 0 { d.saveNow(); d.reloadIfChanged() }
        }
        XCTAssertEqual(d.allWords.reduce(0) { $0 + $1.count }, 200)
    }

    // MARK: The trie behind it

    func testWordTrie() {
        let trie = WordTrie()
        var rng = TestSupport.SplitMix(seed: 7)
        var words: Set<String> = ["Straße", "Codext", "codext"]
        while words.count < 500 { words.insert(String((0..<(2 + Int(rng.next() % 6))).map { _ in KeyAlphabet.letters[Int(rng.next() % 8)] })) }
        let all = Array(words)
        for w in all { trie.insert(w, codes: KeyAlphabet.codes(w), logProb: -8) }
        func found(_ spelling: String) -> Set<String> {
            var node = TrieView.root
            for c in KeyAlphabet.codes(spelling) {
                guard let next = trie.view.child(of: node, code: c) else { return [] }
                node = next
            }
            var out: Set<String> = []
            trie.view.forEachTerminal(of: node) { out.insert(trie.words[Int($0 & PackFormat.terminalIndex)]) }
            return out
        }
        for w in all { XCTAssertTrue(found(w).contains(w), w) }
        XCTAssertEqual(found("codext"), ["Codext", "codext"])
        XCTAssertEqual(found("strasse"), ["Straße"])
        XCTAssertEqual(trie.view.logMass(below: TrieView.root), -8 + log(500), accuracy: 0.1)
        trie.update(0, logProb: -2)
        XCTAssertEqual(trie.view.bestLogProb(below: TrieView.root), -2, accuracy: 0.06)
    }
}
