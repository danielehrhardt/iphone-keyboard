import XCTest

/// Adds the Umlaut keyboard in the simulator's Settings app (General › Keyboard › Keyboards ›
/// Add New Keyboard…). Newer simulators ignore the `AppleKeyboards` default, so run this once
/// per simulator before `KeyboardUITests`. Does nothing when Umlaut is already in the list.
@MainActor
final class EnableKeyboardUITests: XCTestCase {
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")

    private func openKeyboards() {
        settings.launch()
        func tapCell(_ labels: [String]) -> Bool {
            for label in labels {
                let cell = settings.staticTexts[label].firstMatch
                if cell.waitForExistence(timeout: 2) { cell.tap(); return true }
            }
            return false
        }
        let general = settings.staticTexts["General"].firstMatch.exists ? ["General"] : ["Allgemein", "General"]
        if !tapCell(general) { settings.swipeUp(); XCTAssertTrue(tapCell(general), "no General row") }
        if !tapCell(["Keyboard", "Tastatur"]) { settings.swipeUp(); XCTAssertTrue(tapCell(["Keyboard", "Tastatur"]), "no Keyboard row") }
        let keyboards = settings.cells["KEYBOARDS"].firstMatch
        XCTAssertTrue(keyboards.waitForExistence(timeout: 3), "no Keyboards row")
        keyboards.tap()
        sleep(1)
    }

    func testAddUmlautKeyboard() {
        openKeyboards()
        try? settings.debugDescription.write(toFile: "/tmp/umlaut-ui/settings-list-tree.txt", atomically: true, encoding: .utf8)
        if settings.staticTexts["Umlaut"].waitForExistence(timeout: 2) { return }
        let add = settings.descendants(matching: .any)["AddNewKeyboard"].firstMatch
        if !add.waitForExistence(timeout: 3) {
            try? settings.debugDescription.write(toFile: "/tmp/umlaut-ui/settings-tree.txt", atomically: true, encoding: .utf8)
        }
        XCTAssertTrue(add.exists, "no Add row")
        add.tap()
        let umlaut = settings.descendants(matching: .any).matching(NSPredicate(format: "label == 'Umlaut'")).firstMatch
        for _ in 0..<6 where !umlaut.exists { settings.swipeUp() }
        if !umlaut.waitForExistence(timeout: 3) {
            try? settings.debugDescription.write(toFile: "/tmp/umlaut-ui/settings-add-tree.txt", atomically: true, encoding: .utf8)
        }
        XCTAssertTrue(umlaut.exists, "Umlaut not offered")
        umlaut.tap()
        XCTAssertTrue(settings.staticTexts["Umlaut"].waitForExistence(timeout: 3))
    }
    /// Runs after `testAddUmlautKeyboard`, in the order of the alphabet.
    func testAllowFullAccess() {
        openKeyboards()
        settings.staticTexts["Umlaut"].firstMatch.tap()
        let access = settings.switches.firstMatch
        XCTAssertTrue(access.waitForExistence(timeout: 3), "no switch for full access")
        if access.value as? String == "1" { return }
        access.switches.firstMatch.exists ? access.switches.firstMatch.tap() : access.tap()
        let allow = settings.alerts.buttons.matching(NSPredicate(format: "label IN {'Erlauben', 'Allow'}")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 3), "iOS asks before it allows it")
        allow.tap()
        XCTAssertEqual(access.value as? String, "1")
    }
}
