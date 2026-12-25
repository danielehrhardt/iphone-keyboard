import XCTest

/// Walks through every screen of the app and saves pictures under /tmp/umlaut-ui (or $SHOT_DIR).
/// Appearance and type size come from the simulator (`xcrun simctl ui <device> …`).
@MainActor
final class AppScreensUITests: XCTestCase {
    let app = XCUIApplication()
    static let outDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOT_DIR"] ?? "/tmp/umlaut-ui")

    override func setUp() async throws {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
    }

    /// A test that fails in landscape would leave the device turned for all that follow.
    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ arguments: String...) {
        app.launchArguments = arguments
        app.launch()
    }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: Self.outDir.appendingPathComponent("\(name).png"))
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// The iPad shows the tabs as a bar at the top that is no `UITabBar`.
    private func openTab(_ title: String) {
        let button = app.tabBars.buttons[title].exists ? app.tabBars.buttons[title] : app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "no tab \(title)")
        button.tap()
    }

    private func scrollTo(_ target: XCUIElement) {
        for _ in 0..<8 where !target.isHittable { app.swipeUp(velocity: .slow) }
    }

    /// No line of text may lie under a button that stays in place, here or once scrolled to the end.
    private func assertNothingIsCovered(by ids: String..., file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<2 {
            for button in ids.map(element) {
                XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), "\(button.label) out of reach", file: file, line: line)
                let frame = button.frame.insetBy(dx: 2, dy: 2)
                for text in app.scrollViews.firstMatch.staticTexts.allElementsBoundByIndex where text.label != button.label {
                    XCTAssertFalse(text.frame.intersects(frame), "\(button.label) covers \(text.label)", file: file, line: line)
                }
            }
            app.swipeUp(velocity: .slow)
        }
        app.swipeDown(velocity: .slow)
        // A page that is still moving takes the first touch to stop.
        sleep(1)
    }

    private func key(_ id: String) -> CGPoint {
        let frame = element("key-\(id)").frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Types on the Umlaut keyboard. Capitals are left to the keyboard; marks that are not on the
    /// letters are looked up on the symbols.
    private func type(_ text: String, interval: TimeInterval = 0.3) {
        XCTAssertTrue(element("key-q").waitForExistence(timeout: 10), "no Umlaut keyboard")
        var centres: [String: CGPoint] = [:], points: [CGPoint] = []
        for character in text {
            if "?!".contains(character) {
                Fingers.tap(points, every: interval)
                points = []
                Fingers.tap([key("123")])
                XCTAssertTrue(element("key-sym\(character)").waitForExistence(timeout: 3))
                Fingers.tap([key("sym\(character)")])
                continue
            }
            let id = character == " " ? "space" : character == "," ? "comma" : character.lowercased()
            if centres[id] == nil { centres[id] = key(id) }
            points.append(centres[id]!)
        }
        Fingers.tap(points, every: interval)
    }

    // MARK: Introduction

    func testOnboardingLeadsToTheSettings() {
        launch("--onboarding", "--keyboard-disabled")
        XCTAssertTrue(element("onboarding-next").waitForExistence(timeout: 10))
        sleep(4)
        shot("onboarding-1-welcome")
        element("onboarding-next").tap()
        XCTAssertTrue(element("open-settings").waitForExistence(timeout: 5))
        sleep(1)
        shot("onboarding-2-enable")
        element("full-access-more").tap()
        XCTAssertTrue(element("full-access-close").waitForExistence(timeout: 5))
        sleep(1)
        shot("onboarding-2-full-access")
        element("full-access-close").tap()
        XCTAssertTrue(element("full-access-close").waitForNonExistence(timeout: 5))
        element("onboarding-skip").tap()
        XCTAssertTrue(element("start-typing-test").waitForExistence(timeout: 5), "skipping leads into the app")
    }

    func testOnboardingWithTheKeyboardOnGoesStraightToTyping() {
        launch("--onboarding", "--keyboard-enabled")
        XCTAssertTrue(element("onboarding-next").waitForExistence(timeout: 10))
        element("onboarding-next").tap()
        XCTAssertTrue(element("onboarding-done").waitForExistence(timeout: 5))
        sleep(2)
        shot("onboarding-3-first-words")
        element("onboarding-done").tap()
        XCTAssertTrue(element("start-typing-test").waitForExistence(timeout: 5))
    }

    func testNewsSheet() {
        launch("--whats-new", "--keyboard-enabled")
        XCTAssertTrue(element("whats-new-done").waitForExistence(timeout: 10))
        sleep(1)
        shot("whats-new")
        element("whats-new-done").tap()
        XCTAssertTrue(element("start-typing-test").waitForExistence(timeout: 5))
    }

    // MARK: Start

    func testStart() {
        launch("--skip-introduction", "--keyboard-disabled")
        XCTAssertTrue(element("set-up-keyboard").waitForExistence(timeout: 10))
        sleep(1)
        shot("start-1-keyboard-off")
        element("set-up-keyboard").tap()
        XCTAssertTrue(element("open-settings").waitForExistence(timeout: 5), "the same page as in the introduction")
        element("onboarding-skip").tap()
        launch("--skip-introduction", "--keyboard-enabled", "--no-full-access", "-fullAccessHintDismissed", "NO")
        XCTAssertTrue(element("dismiss-full-access").waitForExistence(timeout: 10))
        sleep(1)
        shot("start-4-no-full-access")
        app.textViews.firstMatch.tap()
        XCTAssertTrue(element("key-q").waitForExistence(timeout: 5))
        sleep(1)
        shot("start-5-no-full-access-writing")
        launch("--skip-introduction", "--keyboard-enabled", "--full-access", "--sample-data")
        XCTAssertTrue(element("start-typing-test").waitForExistence(timeout: 10))
        sleep(1)
        shot("start-2-ready")
        let field = app.textViews.firstMatch, place = field.frame
        field.tap()
        type("hallo ihr lieben, bis mor")
        sleep(1)
        shot("start-3-writing")
        XCTAssertFalse(element("start-typing-test").exists, "nothing may shine through the keyboard")
        XCTAssertEqual(field.frame, place)
        if app.windows.firstMatch.frame.width < 500 { XCTAssertFalse(app.tabBars.firstMatch.isHittable) }
        // A tap next to the card closes the keyboard.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.midX, dy: place.maxY + 120)).tap()
        XCTAssertTrue(element("start-typing-test").waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(element("start-typing-test").isHittable)
        XCTAssertEqual(field.frame, place)
        openTab("Einstellungen")
        XCTAssertTrue(element("settings-languages").waitForExistence(timeout: 5))
    }

    /// On an iPad and on the largest iPhones the cards move next to each other.
    func testTurningTheDeviceKeepsTheText() {
        launch("--skip-introduction", "--keyboard-enabled", "--full-access", "--sample-data", "--reset-user-lexicon")
        XCTAssertTrue(element("start-typing-test").waitForExistence(timeout: 10))
        app.textViews.firstMatch.tap()
        type("hallo ihr ")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            sleep(2)
            XCTAssertEqual((app.textViews.firstMatch.value as? String)?.trimmingCharacters(in: .whitespaces), "Hallo ihr")
        }
    }

    // MARK: Typing test

    private func openTypingTest(_ arguments: String..., fullAccess: Bool = true) {
        app.launchArguments = ["--skip-introduction", "--keyboard-enabled", fullAccess ? "--full-access" : "--no-full-access", "--reset-user-lexicon",
                               "-typingTestSentence", "Kannst du bitte noch Brot und Käse mitbringen?"] + arguments
        app.launch()
        XCTAssertTrue(element("start-typing-test").waitForExistence(timeout: 10))
        scrollTo(element("start-typing-test"))
        element("start-typing-test").tap()
        XCTAssertTrue(element("typing-target").waitForExistence(timeout: 5))
        XCTAssertTrue(element("key-q").waitForExistence(timeout: 5), "the keyboard should be up right away")
    }

    private var speed: Int { Int(element("typing-speed").label.prefix { $0.isNumber }) ?? 0 }

    func testTypingTest() {
        openTypingTest("--sample-data", "-typingTestGoal", "sentence")
        sleep(1)
        shot("tipptest-1-ready")
        type("kannst du bitte noch brot und ")
        shot("tipptest-2-running")
        XCTAssertGreaterThan(speed, 5, "the number runs along")
        type("käse mitbringen?")
        XCTAssertTrue(element("typing-again").waitForExistence(timeout: 5), "the last mark ends the test")
        XCTAssertGreaterThan(speed, 5)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '100'")).firstMatch.exists, "everything was right")
        let gross = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'ohne Abzug'")).firstMatch
        XCTAssertFalse(gross.exists, "nothing was taken off")
        sleep(1)
        shot("tipptest-3-result")

        element("typing-again").tap()
        XCTAssertTrue(element("typing-target").waitForExistence(timeout: 5))
        type("kannst du bitte brett und käse mitbringen?")
        XCTAssertTrue(element("typing-again").waitForExistence(timeout: 5), "mistakes don't keep the test from ending")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'statt'")).firstMatch.exists, "the mistake is listed")
        XCTAssertTrue(gross.exists)
        sleep(1)
        shot("tipptest-4-mistakes")

        element("typing-share").tap()
        sleep(8)
        shot("tipptest-5-share")
        app.swipeDown(velocity: .fast)
        sleep(1)
        if !element("typing-close").isHittable { app.buttons["Schließen"].firstMatch.tap() }
        element("typing-close").tap()
        XCTAssertTrue(element("start-typing-test").waitForExistence(timeout: 5))
    }

    func testReturnEndsTheTypingTest() {
        openTypingTest("--sample-data", "-typingTestGoal", "sentence")
        type("kannst du bitte noch brot")
        Fingers.tap([key("return")])
        XCTAssertTrue(element("typing-again").waitForExistence(timeout: 5))
        XCTAssertTrue(element("typing-not-saved").exists, "half a sentence says nothing")
        XCTAssertTrue(app.staticTexts["Nicht gewertet"].exists)
        XCTAssertFalse(element("typing-speed").exists, "no number, no dash")
        XCTAssertFalse(element("typing-share").exists)
        sleep(1)
        shot("tipptest-10-cut-short")

        element("typing-again").tap()
        XCTAssertTrue(element("typing-target").waitForExistence(timeout: 5))
        type("kannst du bitte noch brot und käse mitbringen")
        Fingers.tap([key("return")])
        XCTAssertTrue(element("typing-share").waitForExistence(timeout: 5), "only the mark is missing")
    }

    func testLeavingTheAppStartsTheTypingTestOver() {
        openTypingTest("--sample-data", "-typingTestGoal", "sentence")
        type("kannst du ")
        XCTAssertTrue(app.buttons["Von vorn"].exists)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(element("typing-goal").waitForExistence(timeout: 5), "back at the start")
        XCTAssertTrue(app.staticTexts["Du warst kurz weg. Der letzte Versuch zählt nicht."].exists)
        XCTAssertNotEqual(app.textViews.firstMatch.value as? String, "Kannst du ")
        shot("tipptest-11-interrupted")
    }

    /// Where the gear on the keyboard and the button of the assistant lead.
    func testTheWayToTheSettingsClosesTheTypingTest() {
        openTypingTest("--sample-data", "-typingTestGoal", "sentence")
        app.open(URL(string: "umlaut://settings")!)
        XCTAssertTrue(element("settings-languages").waitForExistence(timeout: 5))
        XCTAssertTrue(element("typing-target").waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("settings-languages").isHittable)
    }

    func testHalfAMinute() {
        openTypingTest("--sample-data", "-typingTestGoal", "halfMinute")
        type("kannst du bitte noch ")
        shot("tipptest-6-half-a-minute")
        XCTAssertTrue(element("typing-again").waitForExistence(timeout: 35), "the clock ends the test")
        XCTAssertGreaterThan(speed, 2)
    }

    /// The system's keyboard, for the comparison.
    private func typeOnAnotherKeyboard(shot name: String? = nil) {
        app.buttons["Andere Tastatur"].firstMatch.tap()
        // Where Umlaut is switched on, the system shows it first if it was the last one in use.
        sleep(1)
        if element("key-q").waitForExistence(timeout: 2) {
            (element("key-globe").exists ? element("key-globe") : app.globe).tap()
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        if let name { shot(name) }
        for word in "Kannst du bitte noch Brot und Käse mitbringen?".split(separator: " ") {
            app.textViews.firstMatch.typeText(word.hasSuffix("?") ? String(word) : word + " ")
            Thread.sleep(forTimeInterval: 0.6)
        }
        XCTAssertTrue(element("typing-again").waitForExistence(timeout: 5))
    }

    func testTypingTestWithAnotherKeyboard() {
        openTypingTest("--sample-data", "-typingTestGoal", "sentence")
        typeOnAnotherKeyboard(shot: "tipptest-7-other-keyboard")
        XCTAssertTrue(app.buttons["Mit Umlaut testen"].exists, "this was the other keyboard")
        XCTAssertFalse(element("answer-other").exists, "with full access the app knows")
        sleep(1)
        shot("tipptest-8-other-result")
    }

    func testTypingTestAsksWhichKeyboardItWas() {
        openTypingTest("--sample-data", "-typingTestGoal", "sentence", fullAccess: false)
        typeOnAnotherKeyboard()
        XCTAssertTrue(element("answer-other").waitForExistence(timeout: 3))
        XCTAssertFalse(element("typing-share").exists, "nothing to share before it is clear what was measured")
        sleep(1)
        shot("tipptest-9-which-keyboard")
        element("answer-other").tap()
        XCTAssertTrue(element("typing-share").waitForExistence(timeout: 3))
        XCTAssertFalse(element("answer-other").exists)
    }

    // MARK: Landscape

    func testLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        launch("--onboarding", "--keyboard-disabled")
        XCTAssertTrue(element("onboarding-next").waitForExistence(timeout: 10))
        sleep(4)
        shot("landscape-1-welcome")
        if app.windows.firstMatch.frame.height < 500 { assertNothingIsCovered(by: "onboarding-next") }
        element("onboarding-next").tap()
        XCTAssertTrue(element("open-settings").waitForExistence(timeout: 5))
        sleep(1)
        shot("landscape-2-enable")
        if app.windows.firstMatch.frame.height < 500 { assertNothingIsCovered(by: "open-settings", "onboarding-skip") }
        openTypingTest("--sample-data", "-typingTestGoal", "sentence")
        sleep(1)
        shot("landscape-3-ready")
        type("kannst du bitte noch brot und ")
        shot("landscape-4-running")
        type("käse mitbringen?")
        XCTAssertTrue(element("typing-again").waitForExistence(timeout: 5))
        sleep(1)
        shot("landscape-5-result")
        if app.windows.firstMatch.frame.height < 500 { assertNothingIsCovered(by: "typing-again") }
        element("typing-close").tap()
        sleep(1)
        shot("landscape-6-start")
        openTab("Einstellungen")
        let page = element("settings-appearance")
        scrollTo(page)
        page.tap()
        sleep(1)
        shot("landscape-7-appearance")
    }

    /// What `testLandscape` doesn't pass on its way.
    func testLandscapeOfTheOthers() {
        XCUIDevice.shared.orientation = .landscapeLeft
        launch("--onboarding", "--keyboard-enabled")
        XCTAssertTrue(element("onboarding-next").waitForExistence(timeout: 10))
        element("onboarding-next").tap()
        XCTAssertTrue(element("onboarding-done").waitForExistence(timeout: 5))
        sleep(2)
        shot("landscape-8-first-words")
        XCTAssertTrue(element("onboarding-done").isHittable)
        launch("--whats-new", "--keyboard-enabled")
        XCTAssertTrue(element("whats-new-done").waitForExistence(timeout: 10))
        sleep(1)
        shot("landscape-9-whats-new")
        if app.windows.firstMatch.frame.height < 500 { assertNothingIsCovered(by: "whats-new-done") }
        openTypingTest("--sample-data", "-typingTestGoal", "sentence")
        type("kannst du bitte noch brot")
        Fingers.tap([key("return")])
        XCTAssertTrue(element("typing-not-saved").waitForExistence(timeout: 5))
        sleep(1)
        shot("landscape-10-cut-short")
    }

    // MARK: Settings

    func testSettingsPages() {
        launch("--skip-introduction", "--keyboard-enabled", "--full-access", "--sample-data")
        openTab("Einstellungen")
        XCTAssertTrue(element("settings-languages").waitForExistence(timeout: 5))
        sleep(1)
        shot("settings-0")
        for page in ["languages", "typing", "appearance", "feedback", "shortcuts", "learnedWords", "clipboard", "ai", "tapMap", "privacy", "sources"] {
            let row = element("settings-\(page)")
            scrollTo(row)
            row.tap()
            sleep(1)
            shot("settings-\(page)")
            let back = app.navigationBars.buttons["Einstellungen"]
            if back.exists { back.tap() } else if app.navigationBars.buttons["BackButton"].exists { app.navigationBars.buttons["BackButton"].tap() }
        }
        scrollTo(app.switches["Justin-Modus"])
        shot("settings-end")
    }

    func testNotices() {
        launch("--skip-introduction")
        openTab("Einstellungen")
        let row = element("settings-sources")
        scrollTo(row)
        row.tap()
        let notices = element("notices")
        scrollTo(notices)
        notices.tap()
        XCTAssertTrue(app.staticTexts["OpenSubtitles"].waitForExistence(timeout: 5))
        sleep(1)
        shot("settings-notices")
    }

    func testAddingAShortcut() {
        launch("--skip-introduction", "--sample-data")
        openTab("Einstellungen")
        element("settings-shortcuts").tap()
        XCTAssertTrue(element("add-shortcut").waitForExistence(timeout: 5))
        element("add-shortcut").tap()
        XCTAssertTrue(element("shortcut-trigger").waitForExistence(timeout: 5))
        element("shortcut-trigger").typeText("lg")
        sleep(1)
        shot("shortcut-conflict")
        XCTAssertFalse(app.buttons["save-shortcut"].isEnabled, "the trigger is taken")
        element("shortcut-trigger").typeText("p")
        element("shortcut-expansion").tap()
        element("shortcut-expansion").typeText("Liebe Leute")
        element("save-shortcut").tap()
        XCTAssertTrue(element("shortcut-lgp").waitForExistence(timeout: 5))
    }
}
