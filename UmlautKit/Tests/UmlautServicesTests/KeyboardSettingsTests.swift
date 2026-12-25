import XCTest
@testable import UmlautServices

final class KeyboardSettingsTests: XCTestCase {

    private func emptyDefaults() -> UserDefaults {
        UserDefaults(suiteName: "settings-tests-\(UUID())")!
    }

    func testUmlautKeysSettingDefaultsToOn() {
        let settings = KeyboardSettings(defaults: emptyDefaults())
        XCTAssertTrue(settings.germanUmlautKeys)
        settings.germanUmlautKeys = false
        XCTAssertFalse(settings.germanUmlautKeys)
    }

    func testANewInstallUnderstandsGermanAndEnglish() {
        let settings = KeyboardSettings(defaults: emptyDefaults())
        XCTAssertEqual(settings.enabledLanguages, [.german, .english])
        settings.adoptVersion2()
        settings.onboardingDone = true
        XCTAssertEqual(settings.enabledLanguages, [.german, .english])
        XCTAssertEqual(settings.layoutLanguage, .german)
        XCTAssertFalse(settings.whatsNewPending)
    }

    func testSomeoneFromVersion1KeepsGermanOnly() {
        let settings = KeyboardSettings(defaults: emptyDefaults())
        settings.onboardingDone = true
        // The keyboard may run before the app does.
        XCTAssertEqual(settings.enabledLanguages, [.german])
        settings.adoptVersion2()
        XCTAssertEqual(settings.enabledLanguages, [.german])
        XCTAssertTrue(settings.whatsNewPending)
    }

    func testVersion1PreferencesStayValid() {
        let defaults = emptyDefaults()
        defaults.set(["de", "en"], forKey: "enabledLanguages")
        defaults.set("en", forKey: "currentLanguage")
        defaults.set(false, forKey: "swipeTyping")
        let settings = KeyboardSettings(defaults: defaults)
        XCTAssertEqual(settings.layoutLanguage, .english, "the layout version 1 was showing")
        settings.adoptVersion2()
        XCTAssertEqual(settings.enabledLanguages, [.german, .english])
        XCTAssertFalse(settings.swipeTyping)
        settings.setLanguage(.english, enabled: false)
        XCTAssertEqual(settings.layoutLanguage, .english, "the layout does not follow the languages")
    }

    /// Sentence rules, quotes and the assistant go by it.
    func testTheMainLanguageFollowsTheLayout() {
        let settings = KeyboardSettings(defaults: emptyDefaults())
        settings.adoptVersion2()
        settings.setLanguage(.german, enabled: false)
        XCTAssertEqual(settings.currentLanguage, .english, "the only one that is on")
        settings.setLanguage(.german, enabled: true)
        XCTAssertEqual(settings.currentLanguage, .german, "back on, the keys are still QWERTZ")
        settings.layoutLanguage = .english
        XCTAssertEqual(settings.currentLanguage, .english)
    }

    func testChoosingALayoutOverrulesWhatVersion1TypedLast() {
        let defaults = emptyDefaults()
        defaults.set(["de", "en"], forKey: "enabledLanguages")
        defaults.set("en", forKey: "currentLanguage")
        let settings = KeyboardSettings(defaults: defaults)
        settings.adoptVersion2()
        XCTAssertEqual(settings.currentLanguage, .english)
        settings.layoutLanguage = .german
        XCTAssertEqual(settings.currentLanguage, .german)
    }

    func testAnOptOutOfTheTapMapFromVersion1Holds() {
        XCTAssertTrue(KeyboardSettings(defaults: emptyDefaults()).adaptiveTapMap)
        let defaults = emptyDefaults()
        defaults.set(false, forKey: "adaptiveTapMap")
        let settings = KeyboardSettings(defaults: defaults)
        settings.adoptVersion2()
        XCTAssertFalse(settings.adaptiveTapMap)
    }

    // MARK: Full access

    private let day: TimeInterval = 86_400

    func testFullAccessIsMissingUntilTheKeyboardLeavesATrace() {
        let settings = KeyboardSettings(defaults: emptyDefaults())
        settings.adoptVersion2()
        XCTAssertEqual(settings.fullAccess(), .missing)
        settings.keyboardSeenAt = Date()
        XCTAssertEqual(settings.fullAccess(), .granted)
    }

    func testAfterAnUpdateTheKeyboardGetsTimeToShowUp() {
        let settings = KeyboardSettings(defaults: emptyDefaults())
        settings.onboardingDone = true
        settings.adoptVersion2()
        XCTAssertEqual(settings.fullAccess(), .unknown)
        XCTAssertEqual(settings.fullAccess(at: Date() + 8 * day), .missing, "used daily, it would have by now")
    }

    func testATraceLosesItsWordWithTime() {
        let settings = KeyboardSettings(defaults: emptyDefaults())
        settings.adoptVersion2()
        settings.keyboardSeenAt = Date()
        XCTAssertEqual(settings.fullAccess(at: Date() + 29 * day), .granted)
        XCTAssertEqual(settings.fullAccess(at: Date() + 31 * day), .missing, "it may have been taken away")
    }

    func testTakesOverVersion1Once() {
        let settings = KeyboardSettings(defaults: emptyDefaults())
        settings.onboardingDone = true
        settings.adoptVersion2()
        settings.whatsNewPending = false
        settings.setLanguage(.english, enabled: true)
        settings.adoptVersion2()
        XCTAssertFalse(settings.whatsNewPending)
        XCTAssertEqual(settings.enabledLanguages, [.german, .english])
    }
}
