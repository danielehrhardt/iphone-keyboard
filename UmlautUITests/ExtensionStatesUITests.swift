import XCTest

/// Pictures of the real extension in every state, for a look by eye. Go to /tmp/umlaut-states.
/// For dark ones: `xcrun simctl ui <device> appearance dark`, then `testPortrait`.
@MainActor
final class ExtensionStatesUITests: XCTestCase {
    private let app = XCUIApplication()
    private let folder = URL(fileURLWithPath: "/tmp/umlaut-states")
    private var field: XCUIElement { app.textViews.firstMatch }

    override func setUp() async throws {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    private func key(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func shot(_ name: String) {
        usleep(500_000)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func open() {
        app.launchArguments = ["--skip-introduction", "--reset-user-lexicon", "--system-keyboard"]
        app.launch()
        field.tap()
        app.switchToUmlaut()
        XCTAssertTrue(key("key-q").waitForExistence(timeout: 10))
    }

    private func states(_ prefix: String) {
        shot("\(prefix)-1-letters")
        for id in ["key-d", "key-a", "key-s", "key-space", "key-i", "key-s", "key-t"] { key(id).tap() }
        shot("\(prefix)-2-typing")
        key("key-space").tap()
        key("key-e").press(forDuration: 1.0)
        shot("\(prefix)-3-after-long-press")
        key("key-123").tap()
        shot("\(prefix)-4-symbols")
        key("key-ABC").tap()
        key("keyboard-clipboard").tap()
        shot("\(prefix)-5-clipboard")
        key("clipboard-letters").tap()
        key("key-comma").press(forDuration: 1.0)
        shot("\(prefix)-6-emoji")
    }

    func testPortrait() { open(); states("portrait") }

    func testLandscape() {
        open()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        states("landscape")
    }

    /// One step is one character for the keyboard; the host must agree, or an emoji gets cut in two.
    func testTheCursorStepsOverAnEmoji() {
        open()
        for id in ["key-a", "key-b"] { key(id).tap() }
        key("key-comma").press(forDuration: 1.0)
        let emoji = app.keys.matching(NSPredicate(format: "label CONTAINS[c] 'Gesicht'")).firstMatch
        XCTAssertTrue(emoji.waitForExistence(timeout: 3))
        emoji.tap()
        key("emoji-letters").tap()
        key("key-c").tap()
        let before = field.value as? String ?? ""
        let space = key("key-space").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        space.press(forDuration: 0.8, thenDragTo: space.withOffset(CGVector(dx: -60, dy: 0)))
        key("key-x").tap()
        shot("cursor-emoji")
        let after = field.value as? String ?? ""
        XCTAssertEqual(after.lowercased().replacingOccurrences(of: "x", with: ""), before.lowercased())
        XCTAssertFalse(after.unicodeScalars.contains("\u{FFFD}"), after)
        print("CURSOR \(before) -> \(after)")
    }
}
