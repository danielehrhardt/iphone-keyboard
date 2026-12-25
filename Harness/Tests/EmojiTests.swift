import UIKit
import UmlautLayout
import XCTest
@testable import Harness

@MainActor
final class EmojiTests: XCTestCase {
    private let table = EmojiTable(data: Data("""
    emoji\tgroup\tname_de\tname_en\tkeywords_de\tkeywords_en\ttone
    😀\tSmileys & Emotion\tgrinsendes Gesicht\tgrinning face\tfroh lachen\thappy smile\t0
    😴\tSmileys & Emotion\tschlafendes Gesicht\tsleeping face\tmüde, schläfrig\ttired zzz\t0
    ❤️\tSmileys & Emotion\trotes Herz\tred heart\tLiebe\tlove\t0
    👍\tPeople & Body\tDaumen hoch\tthumbs up\tgut okay\tyes\t1
    🌹\tAnimals & Nature\tRose\trose\tBlume Liebe\tflower\t0
    ♥️\tSymbols\tHerz\theart suit\tKartenspiel\tcards\t0
    \u{10FFFD}\tSymbols\tzu neu\ttoo new\t\t\t0
    kaputt
    """.utf8))

    func testParsesGroupsNamesAndTones() {
        XCTAssertEqual(table.count, 6, "header, broken line and unknown emoji are left out")
        XCTAssertEqual(table.groups.map(\.title), ["Smileys", "Personen", "Tiere und Natur", "Symbole"])
        XCTAssertEqual(table.name(1), "schlafendes Gesicht")
        XCTAssertEqual((0..<6).filter(table.takesTone).map(table.emoji), ["👍"])
    }

    func testLeavesOutSequencesTheSystemCannotDraw() {
        let table = EmojiTable(data: Data("""
        🧑‍🚀\tPeople & Body\tAstronaut(in)\tastronaut\t\t\t1
        🚀\u{200D}🐻\tPeople & Body\tgibt es nicht\tdoes not exist\t\t\t0
        """.utf8))
        XCTAssertEqual((0..<table.count).map(table.emoji), ["🧑‍🚀"])
    }

    /// The file the app ships, where the harness has a copy of it.
    func testTheWholeFile() throws {
        guard let url = Bundle.main.url(forResource: "emoji", withExtension: "tsv") else { throw XCTSkip("no emoji.tsv") }
        let data = try Data(contentsOf: url)
        let start = CACurrentMediaTime()
        let table = EmojiTable(data: data)
        XCTAssertLessThan(CACurrentMediaTime() - start, 1)
        XCTAssertEqual(table.count, data.split(separator: 0x0A).count)
        XCTAssertEqual(table.groups.count, 9)
        XCTAssertEqual(table.search("herz").first.map(table.emoji), "❤️")
        XCTAssertEqual(table.search("daumen").first.map(table.emoji), "👍")
        XCTAssertTrue(table.search("raumfahrt").map(table.emoji).contains("🧑‍🚀"))
        measure { _ = table.search("ge") }
    }

    private func search(_ query: String) -> [String] { table.search(query).map(table.emoji) }

    func testSearch() {
        XCTAssertEqual(search("herz"), ["❤️", "♥️"], "the smiley group before the card suit")
        XCTAssertEqual(search("mude"), ["😴"], "without diacritics")
        XCTAssertEqual(search("MÜDE"), ["😴"])
        XCTAssertEqual(search("lie"), ["❤️", "🌹"], "beginnings of keywords")
        XCTAssertEqual(search("ose"), [], "only from the start of a word")
        XCTAssertEqual(search("gesicht froh"), ["😀"])
        XCTAssertEqual(search("thumb"), ["👍"], "English too")
        XCTAssertEqual(search("  "), [])
    }

    func testSkinTones() {
        XCTAssertEqual(EmojiStore.apply(tone: 3, to: "👍"), "👍🏽")
        XCTAssertEqual(EmojiStore.apply(tone: 1, to: "☝️"), "☝🏻")
        XCTAssertEqual(EmojiStore.apply(tone: 5, to: "🧑‍🚀"), "🧑🏿‍🚀")
        XCTAssertEqual(EmojiStore.apply(tone: 0, to: "👍"), "👍")
        XCTAssertEqual(EmojiStore.apply(tone: 2, to: "❤️"), "❤️")
    }

    func testRecentsAreUniqueAndLimited() {
        let store = EmojiStore(url: nil, defaults: UserDefaults(suiteName: "emoji-\(UUID())")!)
        for i in 0..<60 { store.remember(String(UnicodeScalar(0x1F600 + i)!)) }
        store.remember("😀")
        store.remember("😀")
        XCTAssertEqual(store.recents.count, EmojiStore.recentsLimit)
        XCTAssertEqual(store.recents.first, "😀")
        XCTAssertEqual(store.recents.filter { $0 == "😀" }.count, 1)
    }

    /// While searching, the keys type into the search and nothing reaches the document.
    func testSearchTypesIntoTheFieldOnly() throws {
        let f = Fixture()
        f.view.panel = .emoji
        f.view.layoutIfNeeded()
        f.view.emojiPanel?.onSearch?()
        XCTAssertEqual(f.view.geometry?.layout.allKeys.map(\.id).suffix(3), ["emoji", "space", "return"])
        let layouts = f.layouts.count
        for key in ["h", "e", "r", "x", "backspace", "z"] { f.tap(key) }
        XCTAssertEqual(f.events.count, 0)
        XCTAssertEqual(f.view.emojiQuery, "herz")
        XCTAssertEqual(f.layouts.count, layouts, "the decoders do not hear of the search's keys")

        f.view.shift = .on              // what a picked emoji may do to the sentence
        XCTAssertEqual(f.view.surface.shift, .off)
        f.tap("emoji")
        XCTAssertNil(f.view.emojiQuery)
        XCTAssertFalse(f.view.emojiPanel!.isHidden)

        f.view.emojiPanel?.onSearch?()
        f.tap("return")
        XCTAssertNil(f.view.panel)
        XCTAssertEqual(f.view.surface.shift, .on)
        f.tap("comma")
        XCTAssertEqual(f.taps, ["comma"], "the keys type again")
    }
}
