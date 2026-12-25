import XCTest

/// The pictures behind the ones in the App Store, with the real extension. Go to $SHOT_DIR or
/// /tmp/umlaut-store. The glide is repeated, so that `xcrun simctl io … screenshot` can catch its trail.
@MainActor
final class AppStoreShotsUITests: XCTestCase {
    private let app = XCUIApplication()
    private let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOT_DIR"] ?? "/tmp/umlaut-store")
    private var field: XCUIElement { app.textViews.firstMatch }

    override func setUp() async throws {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func centre(_ id: String) -> CGPoint {
        let frame = app.descendants(matching: .any)["key-\(id)"].firstMatch.frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func type(_ text: String) {
        var known: [String: CGPoint] = [:]
        let points = text.map { c -> CGPoint in
            let id = c == " " ? "space" : c == "," ? "comma" : String(c).lowercased()
            if let point = known[id] { return point }
            known[id] = centre(id)
            return known[id]!
        }
        Fingers.tap(points)
        usleep(700_000)
    }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["--skip-introduction", "--reset-user-lexicon", "--keyboard-enabled", "--full-access"] + arguments
        app.launch()
    }

    private func open() {
        launch("--system-keyboard")
        field.tap()
        app.switchToUmlaut()
        XCTAssertTrue(app.descendants(matching: .any)["key-q"].waitForExistence(timeout: 10))
    }

    func testCorrection() {
        open()
        type("wir sehen uns morgen auf dem weihnschtsmarlt")
        shot("1-correction")
    }

    func testBothLanguages() {
        open()
        type("das meeting ist um neun, see you tomorr")
        shot("2-languages")
    }

    func testGlide() {
        open()
        type("ich freue mich schon auf ")
        let keys = "morgen".map { centre(String($0)) }
        var path: [CGPoint] = []
        for (a, b) in zip(keys, keys.dropFirst()) {
            path += (0..<30).map { CGPoint(x: a.x + (b.x - a.x) * CGFloat($0) / 30, y: a.y + (b.y - a.y) * CGFloat($0) / 30) }
        }
        let backspace = centre("backspace")
        for _ in 0..<4 {
            Fingers.glide(path + [keys.last!], duration: 2.5)
            shot("3-glided")
            Fingers.tap([backspace])
        }
    }

    /// At the pace of somebody quick, a word at a time.
    func testTypingTest() {
        let sentence = "Kannst du bitte noch Brot und Käse mitbringen?"
        launch("-typingTestGoal", "sentence", "-typingTestSentence", sentence)
        app.descendants(matching: .any)["start-typing-test"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["key-q"].waitForExistence(timeout: 10))
        sleep(1)
        let keys = Dictionary(uniqueKeysWithValues: Set(sentence.lowercased().filter { $0.isLetter }).map { ($0, centre(String($0))) })
        let space = centre("space"), start = Date()
        var typed = 0
        for word in sentence.lowercased().dropLast().split(separator: " ") {
            let wait = start.addingTimeInterval(Double(typed) * 0.17).timeIntervalSinceNow
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            Fingers.tap((typed == 0 ? [] : [space]) + word.compactMap { keys[$0] })
            typed += word.count + 1
            if typed == 26 { shot("4-running") }
        }
        Fingers.tap([centre("123")])
        Fingers.tap([centre("sym?")])
        XCTAssertTrue(app.descendants(matching: .any)["typing-again"].waitForExistence(timeout: 5))
        sleep(1)
        shot("4-result")
    }

    func testTapMap() {
        launch("--sample-data")
        app.buttons["Einstellungen"].firstMatch.tap()
        let row = app.descendants(matching: .any)["settings-tapMap"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        sleep(1)
        shot("5-tap-map")
    }
}
