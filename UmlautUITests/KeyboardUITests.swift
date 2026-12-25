import XCTest

/// Types on the real keyboard, inside the app and as the system extension. Pictures go to
/// /tmp/umlaut-ui (or $SHOT_DIR). Run `EnableKeyboardUITests` once per simulator first.
@MainActor
final class KeyboardUITests: XCTestCase {
    let app = XCUIApplication()
    static let shots = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOT_DIR"] ?? "/tmp/umlaut-ui")

    override func setUp() async throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: Self.shots, withIntermediateDirectories: true)
    }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: Self.shots.appendingPathComponent("\(name).png"))
    }

    private var field: XCUIElement { app.textViews.firstMatch }
    private var text: String { field.value as? String ?? "" }

    private func open(system: Bool) {
        app.launchArguments = ["--skip-introduction", "--reset-user-lexicon"] + (system ? ["--system-keyboard"] : [])
        app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        if system { app.switchToUmlaut() }
        XCTAssertTrue(app.descendants(matching: .any)["key-q"].waitForExistence(timeout: 10), "no Umlaut keyboard")
    }

    /// Key centres by id, read once: every lookup is a round trip.
    private func centres(_ ids: Set<String>) -> [String: CGPoint] {
        Dictionary(uniqueKeysWithValues: ids.map { id in
            let frame = app.descendants(matching: .any)["key-\(id)"].firstMatch.frame
            return (id, CGPoint(x: frame.midX, y: frame.midY))
        })
    }

    private func ids(_ text: String) -> [String] {
        text.map { $0 == " " ? "space" : $0 == "," ? "comma" : String($0).lowercased() }
    }

    /// `text` on the key centres, all at once; the automatic capitals are left to the keyboard.
    private func type(_ text: String, interval: TimeInterval = 0.12, hold: TimeInterval = 0.05) {
        let ids = ids(text), centres = centres(Set(ids))
        Fingers.tap(ids.compactMap { centres[$0] }, interval: interval, hold: hold)
    }

    private func typeAndCheck(_ prefix: String) {
        shot("\(prefix)-1-empty")
        type("das ist schön ")
        XCTAssertEqual(text, "Das ist schön ")
        type("und shcnell ")
        XCTAssertEqual(text, "Das ist schön und schnell ")
        shot("\(prefix)-2-typed")
        type("wie der bliz", interval: 0.05, hold: 0.03)
        shot("\(prefix)-3-correcting")
        type(". ")
        XCTAssertEqual(text, "Das ist schön und schnell wie der Blitz. ")

        let path = centres(["h", "a", "l", "o"])
        Fingers.glide(Self.line(["h", "a", "l", "o"].compactMap { path[$0] }), duration: 0.5)
        XCTAssertEqual(text, "Das ist schön und schnell wie der Blitz. Hallo ")
        shot("\(prefix)-4-glided")
    }

    /// "das ist" in one go: down into the space bar and up again.
    func testAGlideOverTheSpaceBar() {
        open(system: false)
        let at = centres(["d", "a", "s", "i", "t", "space"])
        Fingers.glide(Self.line(["d", "a", "s", "space", "i", "s", "t"].compactMap { at[$0] }), duration: 1.2)
        XCTAssertEqual(text, "Das ist ")
    }

    static func line(_ corners: [CGPoint], steps: Int = 12) -> [CGPoint] {
        guard let first = corners.first else { return [] }
        return zip(corners, corners.dropFirst()).reduce(into: [first]) { out, leg in
            for i in 1...steps {
                let f = CGFloat(i) / CGFloat(steps)
                out.append(CGPoint(x: leg.0.x + (leg.1.x - leg.0.x) * f, y: leg.0.y + (leg.1.y - leg.0.y) * f))
            }
        }
    }

    /// Twenty-five keys a second. Overlapping touches can't be tested here: the synthesizer swaps
    /// the fingers and drags them across the keys. `TouchEngineTests` has them.
    func testVeryFastTyping() {
        open(system: false)
        type("das ist wirklich richtig schnell getippt", interval: 0.04, hold: 0.02)
        type(". ")
        XCTAssertEqual(text, "Das ist wirklich richtig schnell getippt. ")
    }

    func testTypingInTheApp() {
        open(system: false)
        typeAndCheck("app")
    }

    func testTypingWithTheExtension() {
        open(system: true)
        // The system ignores a height it does not find in the constraints and squeezes the rows.
        let rows = centres(["q", "a"])
        XCTAssertGreaterThan(rows["a"]!.y - rows["q"]!.y, 50)
        typeAndCheck("extension")
    }

    /// Needs full access, which `EnableKeyboardUITests` allows. The introduction sees that people have
    /// switched to Umlaut, and the typing test that they forgot to switch away from it.
    func testTheAppNoticesTheExtension() {
        app.launchArguments = ["--onboarding", "--keyboard-enabled"]
        app.launch()
        let next = app.buttons["onboarding-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        next.tap()
        XCTAssertTrue(app.buttons["onboarding-done"].waitForExistence(timeout: 5))
        sleep(1)
        app.switchToUmlaut()
        XCTAssertTrue(app.staticTexts["Das ist Umlaut"].waitForExistence(timeout: 5))
        shot("extension-5-first-words")

        app.launchArguments = ["--skip-introduction", "--keyboard-enabled", "--full-access"]
        app.launch()
        let start = app.buttons["start-typing-test"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        app.buttons["Andere Tastatur"].firstMatch.tap()
        sleep(1)
        app.switchToUmlaut()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Gerade ist Umlaut aktiv'")).firstMatch.waitForExistence(timeout: 5))
        shot("extension-6-typing-test")
    }

    /// iOS hands an extension no touches on pixels it left fully transparent, so the gaps between
    /// the keys are where letters get lost.
    func testTheGapsBetweenTheKeysType() {
        open(system: true)
        let keys = centres(["q", "w", "e", "a", "s", "d", "f", "g", "h", "j", "k", "l", "y", "x", "c", "v", "b", "n", "m", "ä", "ü"])
        func between(_ a: String, _ b: String) -> CGPoint {
            CGPoint(x: (keys[a]!.x + keys[b]!.x) / 2, y: (keys[a]!.y + keys[b]!.y) / 2)
        }
        var points = [between("q", "w"), between("w", "e"), between("a", "s"), between("s", "d"), between("d", "f"), between("f", "g"),
                      between("g", "h"), between("h", "j"), between("j", "k"), between("k", "l"), between("y", "x"), between("x", "c"),
                      between("c", "v"), between("v", "b"), between("b", "n"), between("n", "m")]
        points += [between("q", "a"), between("e", "d"), between("d", "y"), between("k", "n")]
        points += [CGPoint(x: 1.5, y: keys["q"]!.y), CGPoint(x: 1.5, y: keys["a"]!.y), CGPoint(x: app.frame.width - 1.5, y: keys["ü"]!.y),
                   CGPoint(x: app.frame.width - 1.5, y: keys["ä"]!.y)]
        Fingers.tap(points, interval: 0.2, hold: 0.05)
        XCTAssertEqual(text.count, points.count, text)
    }
}
