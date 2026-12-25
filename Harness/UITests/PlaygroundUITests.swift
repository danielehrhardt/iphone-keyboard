import XCTest

/// Real touches on the playground's keyboard.
@MainActor
final class PlaygroundUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    private func launch(_ arguments: String...) {
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(key("e").waitForExistence(timeout: 60))
    }

    private func key(_ id: String) -> XCUIElement { app.descendants(matching: .any)["key-\(id)"].firstMatch }
    private var text: String { app.textViews["text"].value as? String ?? "" }

    func testTypes() {
        launch("--text", "")
        for id in ["h", "a", "l", "l", "o", "space"] { key(id).tap() }
        XCTAssertEqual(text.trimmingCharacters(in: .whitespaces).lowercased().prefix(4), "hall")
        key("123").tap()
        key("7").tap()
        XCTAssertTrue(text.contains("7"), text)
    }

    func testHoldPicksAnAlternate() {
        launch("--text", "x ")
        key("e").press(forDuration: 0.8)
        XCTAssertEqual(text.count, 3, text)
    }

    func testBackspaceDragDeletesWords() {
        launch("--text", "eins zwei drei vier ")
        let start = key("backspace").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -72, dy: 0)), withVelocity: 150, thenHoldForDuration: 0.2)
        XCTAssertTrue(text.hasPrefix("eins"), text)
        XCTAssertFalse(text.contains("vier"), text)
    }

    func testSpaceBarMovesTheCursor() {
        launch("--text", "eins zwei drei")
        let start = key("space").coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        start.press(forDuration: 0.7, thenDragTo: start.withOffset(CGVector(dx: -90, dy: 0)), withVelocity: 150, thenHoldForDuration: 0.1)
        key("x").tap()
        XCTAssertFalse(text.hasSuffix("x"), text)
        XCTAssertTrue(text.lowercased().contains("x"), text)
    }

    /// Needs `Resources/emoji.tsv`.
    func testHoldingAnEmojiPicksItsTone() throws {
        launch("--text", "")
        key("comma").press(forDuration: 0.8)
        let people = app.buttons["Personen"].firstMatch
        guard people.waitForExistence(timeout: 5) else { throw XCTSkip("no emoji.tsv") }
        people.tap()
        let hand = app.descendants(matching: .any)["winkende Hand"].firstMatch
        XCTAssertTrue(hand.waitForExistence(timeout: 5))
        let start = hand.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 300, dy: -40)), withVelocity: 300, thenHoldForDuration: 0.2)
        XCTAssertEqual(text, "👋🏿", "slid to the last tone")
        app.buttons["emoji-letters"].firstMatch.tap()
        XCTAssertTrue(key("e").waitForExistence(timeout: 5))
    }

    func testEmojiSearch() throws {
        launch("--text", "")
        key("comma").press(forDuration: 0.8)
        let field = app.descendants(matching: .any)["emoji-search"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        for id in ["h", "e", "r", "z"] { key(id).tap() }
        XCTAssertEqual(text, "", "the search keeps its letters")
        let heart = app.descendants(matching: .any)["rotes Herz"].firstMatch
        guard heart.waitForExistence(timeout: 5) else { throw XCTSkip("no emoji.tsv") }
        heart.tap()
        XCTAssertEqual(text, "❤️")
    }

    /// Screenshots of the poses, upright and turned. Set TEST_RUNNER_SHOTS to a folder.
    func testScreenshots() throws {
        guard let path = ProcessInfo.processInfo.environment["SHOTS"] else { throw XCTSkip("no folder") }
        let folder = URL(fileURLWithPath: path)
        let device = XCUIDevice.shared
        addTeardownBlock { @MainActor in device.orientation = .portrait }
        for (name, orientation) in [("portrait", UIDeviceOrientation.portrait), ("landscape", .landscapeLeft)] {
            device.orientation = orientation
            for (look, arguments) in [("light", []), ("dark", ["--dark"])] {
                for (pose, more) in [("letters", []), ("press", ["--press", "e"]), ("symbols", ["--layer", "symbols"]), ("emoji", ["--panel", "emoji"]), ("search", ["--search", "herz"]), ("clipboard", ["--panel", "clipboard"])] {
                    app.launchArguments = arguments + more
                    app.launch()
                    Thread.sleep(forTimeInterval: 3)
                    try XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name)-\(look)-\(pose).png"))
                }
            }
        }
    }
}
