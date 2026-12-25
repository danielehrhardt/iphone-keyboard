import XCTest
@testable import UmlautServices

final class ShortcutStoreTests: XCTestCase {

    private func store(_ pairs: [(String, String)] = [("mfg", "Mit freundlichen Grüßen"), ("vlt", "vielleicht")]) -> ShortcutStore {
        let store = ShortcutStore(fileURL: nil)
        for (trigger, expansion) in pairs { store.save(Shortcut(trigger: trigger, expansion: expansion)) }
        return store
    }

    func testLooksUpAWholeWord() {
        let store = store()
        XCTAssertEqual(store.expansion(for: "mfg"), "Mit freundlichen Grüßen")
        XCTAssertEqual(store.expansion(for: "vlt"), "vielleicht")
        XCTAssertNil(store.expansion(for: "mf"))
        XCTAssertNil(store.expansion(for: "mfgs"))
        XCTAssertNil(store.expansion(for: ""))
    }

    func testACapitalAtTheStartCarriesOver() {
        let store = store()
        XCTAssertEqual(store.expansion(for: "Vlt"), "Vielleicht")
        XCTAssertEqual(store.expansion(for: "MFG"), "Mit freundlichen Grüßen")
        XCTAssertEqual(store.expansion(for: "vlt", capsLock: true), "VIELLEICHT")
    }

    func testACapitalInTheTriggerIsNoReasonToChangeTheExpansion() {
        let store = store([("Bg", "beste Grüße")])
        XCTAssertEqual(store.expansion(for: "Bg"), "beste Grüße")
        XCTAssertEqual(store.expansion(for: "bg"), "beste Grüße")
    }

    func testAddressesAndProductNamesKeepTheirCase() {
        let store = store([("mail", "post@beispiel.de"), ("seite", "beispiel.de/hilfe"), ("ip", "iPhone"), ("zb", "z. B."), ("sg", "sehr geehrte Damen und Herren,")])
        XCTAssertEqual(store.expansion(for: "Mail"), "post@beispiel.de")
        XCTAssertEqual(store.expansion(for: "Seite"), "beispiel.de/hilfe")
        XCTAssertEqual(store.expansion(for: "Ip"), "iPhone")
        XCTAssertEqual(store.expansion(for: "Zb"), "Z. B.")
        XCTAssertEqual(store.expansion(for: "Sg"), "Sehr geehrte Damen und Herren,")
    }

    func testATriggerExistsOnlyOnce() {
        let store = store([("lg", "Liebe Grüße"), ("LG", "Lieben Gruß")])
        XCTAssertEqual(store.all.map(\.expansion), ["Lieben Gruß"])
        XCTAssertEqual(store.shortcut(for: " lg ")?.expansion, "Lieben Gruß")
    }

    func testEditingKeepsTheShortcutAndDropsOneItNowCollidesWith() throws {
        let store = store([("lg", "Liebe Grüße"), ("vg", "Viele Grüße")])
        var edited = try XCTUnwrap(store.shortcut(for: "lg"))
        edited.trigger = "vg"
        XCTAssertTrue(store.save(edited))
        XCTAssertEqual(store.all, [edited])
        XCTAssertNil(store.expansion(for: "lg"))
    }

    func testRejectsWhatCouldNeverBeTyped() {
        let store = store([])
        XCTAssertFalse(store.save(Shortcut(trigger: "  ", expansion: "x")))
        XCTAssertFalse(store.save(Shortcut(trigger: "a b", expansion: "x")))
        XCTAssertFalse(store.save(Shortcut(trigger: "a", expansion: " \n")))
        XCTAssertTrue(store.save(Shortcut(trigger: " ab ", expansion: " x ")))
        XCTAssertEqual(store.expansion(for: "ab"), "x")
        XCTAssertEqual(store.all.count, 1)
    }

    func testTheOtherProcessSeesChanges() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shortcuts-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let app = ShortcutStore(fileURL: url), keyboard = ShortcutStore(fileURL: url)
        app.save(Shortcut(trigger: "mfg", expansion: "Mit freundlichen Grüßen"))
        XCTAssertNil(keyboard.expansion(for: "mfg"))
        keyboard.reloadIfChanged()
        XCTAssertEqual(keyboard.expansion(for: "mfg"), "Mit freundlichen Grüßen")
        // Neither side overwrites what the other one added meanwhile.
        keyboard.save(Shortcut(trigger: "lg", expansion: "Liebe Grüße"))
        app.save(Shortcut(trigger: "vg", expansion: "Viele Grüße"))
        XCTAssertEqual(ShortcutStore(fileURL: url).all.map(\.trigger), ["lg", "mfg", "vg"])
        app.removeAll()
        XCTAssertTrue(ShortcutStore(fileURL: url).all.isEmpty)
    }

    func testManyThreads() {
        let store = store([])
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            store.save(Shortcut(trigger: "k\(i % 20)", expansion: "Wert \(i)"))
            _ = store.expansion(for: "k\(i % 20)")
        }
        XCTAssertEqual(store.all.count, 20)
    }
}
