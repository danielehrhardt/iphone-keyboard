import XCTest
import UmlautLayout
@testable import UmlautLanguage

final class LanguagePackTests: XCTestCase {

    private func sample() throws -> LanguagePack {
        try TestSupport.pack(sentences: ["ich bin zu Hause", "ich bin müde", "wir sind auf der Straße", "sie sind da", "Sie haben Post"],
                             flags: ["Hause": .noun, "Straße": [.noun, .compoundHead], "Post": [.noun, .compoundHead]],
                             modifiers: ["arbeits", "haupt"])
    }

    func testWordsSurviveTheRoundTrip() throws {
        let pack = try sample()
        for w in ["ich", "bin", "Hause", "müde", "Straße", "sie", "Sie"] {
            let id = try XCTUnwrap(pack.id(of: w), w)
            XCTAssertEqual(pack.word(id), w)
        }
        XCTAssertNil(pack.id(of: "hause"))
        XCTAssertNil(pack.id(of: "Haus"))
        XCTAssertEqual(Set(pack.casings(of: "SIE").map(pack.word)), ["sie", "Sie"])
        XCTAssertTrue(pack.flags(pack.id(of: "Straße")!).contains(.compoundHead))
    }

    func testSharpSIsReachedBothWays() throws {
        let pack = try sample()
        for spelling in ["strase", "strasse"] {
            let node = try XCTUnwrap(pack.node(for: KeyAlphabet.codes(spelling)), spelling)
            var found: [String] = []
            pack.forEachTerminal(of: node) { if case .word(let id, _) = $0 { found.append(pack.word(id)) } }
            XCTAssertEqual(found, ["Straße"])
        }
    }

    func testModifiersAreTerminals() throws {
        let pack = try sample()
        let node = try XCTUnwrap(pack.node(for: KeyAlphabet.codes("arbeits")))
        var found: [String] = []
        pack.forEachTerminal(of: node) { if case .modifier(let i) = $0 { found.append(pack.modifier(i)) } }
        XCTAssertEqual(found, ["arbeits"])
    }

    func testChildrenMatchTheMask() throws {
        let pack = try sample()
        var visited = 0
        func walk(_ node: UInt32) {
            visited += 1
            pack.forEachChild(of: node) { code, child in
                XCTAssertEqual(pack.child(of: node, code: code), child)
                XCTAssertGreaterThanOrEqual(pack.logMass(below: node) + 0.11, pack.logMass(below: child))
                XCTAssertGreaterThanOrEqual(pack.bestLogProb(below: node), pack.bestLogProb(below: child))
                walk(child)
            }
        }
        walk(LanguagePack.root)
        XCTAssertEqual(visited, pack.nodeCount)
    }

    func testContextPicksTrigramThenBigramThenUnigram() throws {
        let pack = try sample()
        let ich = pack.id(of: "ich")!, bin = pack.id(of: "bin")!, zu = pack.id(of: "zu")!, post = pack.id(of: "Post")!
        let c = pack.context(previous: bin, beforePrevious: ich)
        XCTAssertEqual(pack.logProb(zu, in: c), log(0.6 * 0.5), accuracy: 0.06)
        XCTAssertEqual(pack.logProb(post, in: c), log(0.4) + log(0.4) + pack.logProb(post), accuracy: 0.11)
        let fresh = pack.context()
        XCTAssertGreaterThan(pack.logProb(ich, in: fresh), pack.logProb(bin, in: fresh))
        var successors = Set<String>()
        pack.forEachSuccessor(in: c) { id, _ in successors.insert(pack.word(id)) }
        XCTAssertEqual(successors, ["zu", "müde"])
    }

    func testCharacterModelPrefersWordLikeStrings() throws {
        let pack = try sample()
        XCTAssertGreaterThan(pack.characterLogProb(KeyAlphabet.codes("sind")), pack.characterLogProb(KeyAlphabet.codes("xqzd")))
    }

    func testLettersOfAWord() throws {
        let pack = try sample()
        XCTAssertEqual(Array(pack.letterCodes(pack.id(of: "müde")!)), KeyAlphabet.codes("müde"))
    }

    func testRejectsForeignFiles() {
        XCTAssertThrowsError(try LanguagePack(data: Data("not a pack, but long enough to hold a header".utf8)))
    }
}
