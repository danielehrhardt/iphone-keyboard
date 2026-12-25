import Testing
import UIKit
@testable import Umlaut
import UmlautInput
import UmlautLanguage
import UmlautLayout
import UmlautServices

private final class Note: TextDocument {
    var textBefore = ""
    var textAfter: String { "" }
    var selectedText: String? { nil }
    func insert(_ text: String) { textBefore += text }
    func deleteBackward() { textBefore = String(textBefore.dropLast()) }
    func moveCursor(by offset: Int) {}
}

@MainActor
struct KeyboardCoordinatorTests {
    private let settings = KeyboardSettings(defaults: UserDefaults(suiteName: "coordinator-tests-\(UUID())")!)

    private func keyboard(personal: PersonalDictionary = PersonalDictionary(fileURL: nil), learns: Bool = true) -> KeyboardCoordinator {
        settings.enabledLanguages = [.german]
        settings.clipboardHistory = false
        settings.sound = false
        let traits = UITraitCollection(userInterfaceIdiom: .phone), screen = CGSize(width: 390, height: 844)
        let keyboard = KeyboardCoordinator(document: Note(), traits: traits, screenSize: screen, settings: settings,
                                           personal: personal, tapMap: nil, shortcuts: ShortcutStore(fileURL: nil), learns: learns)
        keyboard.view.frame = CGRect(x: 0, y: 0, width: screen.width, height: keyboard.updateEnvironment(traits: traits, screenSize: screen))
        keyboard.view.layoutIfNeeded()
        return keyboard
    }

    private func element(_ id: String, _ keyboard: KeyboardCoordinator) throws -> UIAccessibilityElement {
        let all = keyboard.view.surface.accessibilityElements as? [UIAccessibilityElement]
        return try #require(all?.first { $0.accessibilityIdentifier == "key-\(id)" })
    }

    private func perform(_ action: String, on element: NSObject) throws {
        let action = try #require(element.accessibilityCustomActions?.first { $0.name == action })
        #expect(action.actionHandler?(action) == true)
    }

    // MARK: VoiceOver and Switch Control

    @Test func activatingTheGlobeAsksForTheNextKeyboard() throws {
        let keyboard = keyboard()
        var presses: [UIEvent?] = []
        keyboard.onGlobe = { _, event in presses.append(event) }
        keyboard.needsGlobeKey = true
        #expect(try element("globe", keyboard).accessibilityActivate())
        #expect(presses == [nil])
    }

    @Test func whatNeedsAHoldIsAnAction() throws {
        let keyboard = keyboard()
        keyboard.appear()
        try perform("Feststelltaste", on: element("shift", keyboard))
        #expect(keyboard.session.state.shift == .locked)
        #expect(try element("shift", keyboard).accessibilityCustomActions?.isEmpty == true)
        try perform("É", on: element("e", keyboard))
        try perform("3", on: element("e", keyboard))
        #expect(keyboard.session.textBeforeCursor == "É3")
        try perform("Emoji", on: element("comma", keyboard))
        #expect(keyboard.view.panel == .emoji)
    }

    @Test func clipboardItemsCanBeRemoved() throws {
        let cell = ClipboardPanelView.ItemCell(frame: CGRect(x: 0, y: 0, width: 300, height: 56))
        cell.configure(item: ClipboardItem(kind: .text, text: "Hallo", createdAt: .now, contentHash: "t"), thumbnail: nil,
                       theme: KeyboardTheme(isDark: false, accent: .systemBlue))
        var deletions = 0
        cell.onDelete = { deletions += 1 }
        try perform("Eintrag entfernen", on: cell.contentView)
        #expect(deletions == 1)
    }

    @Test func theEmojiSearchCanBeLeft() throws {
        let bar = EmojiSearchBar(theme: KeyboardTheme(isDark: false, accent: .systemBlue), store: EmojiStore(url: nil))
        var closed = false
        bar.onClose = { closed = true }
        let field = try #require(bar.subviews.first { $0 is EmojiSearchField })
        bar.type("herz")
        try perform("Suchtext löschen", on: field)
        #expect(bar.query == "" && !closed)
        try perform("Suche beenden", on: field)
        #expect(closed)
        #expect(EmojiSearchField().accessibilityCustomActions == nil)
    }

    // MARK: What is none of the keyboard's business

    /// With a pasteboard of its own.
    private func keyboardWithClipboard() -> (KeyboardCoordinator, UIPasteboard) {
        let keyboard = keyboard(), pasteboard = UIPasteboard.withUniqueName()
        settings.clipboardHistory = true
        settings.aiEnabled = true
        keyboard.clipboard = ClipboardMonitor(history: ClipboardHistory(directory: nil), settings: settings, pasteboard: pasteboard)
        keyboard.appear()
        return (keyboard, pasteboard)
    }

    /// iOS would ask whether the app may paste.
    @Test func theAppReadsTheClipboardOnlyForItsPanel() async {
        let (keyboard, pasteboard) = keyboardWithClipboard()
        keyboard.clipboard.history.addText("abgelaufen", at: Date(timeIntervalSinceNow: -100_000))
        pasteboard.string = "Hallo"
        keyboard.didAppear()
        keyboard.hostChanged(field: UITextField())
        await ClipboardMonitor.settle()
        #expect(keyboard.clipboard.history.isEmpty)
        keyboard.openClipboard()
        await ClipboardMonitor.settle()
        #expect(keyboard.clipboard.history.items.map(\.text) == ["Hallo"])
        // The extension looks by itself.
        keyboard.closePanel()
        keyboard.watchesPasteboard = true
        pasteboard.string = "Welt"
        keyboard.didAppear()
        await ClipboardMonitor.settle()
        #expect(keyboard.clipboard.history.items.map(\.text) == ["Welt", "Hallo"])
    }

    @Test(arguments: [UITextContentType.oneTimeCode, .password])
    func nothingIsKeptOrSentFromAPasswordField(kind: UITextContentType) async {
        let (keyboard, pasteboard) = keyboardWithClipboard()
        keyboard.watchesPasteboard = true
        #expect(keyboard.view.strip.showsAssistant)
        keyboard.openAssistant()
        #expect(keyboard.view.panel == .assistant)
        let field = UITextField()
        field.textContentType = kind
        pasteboard.string = "Pferdestall"
        keyboard.hostChanged(field: field)
        #expect(keyboard.view.panel == nil)
        #expect(!keyboard.view.strip.showsAssistant)
        keyboard.session.insertFromPanel("geheim")
        keyboard.openAssistant()
        #expect(keyboard.view.aiPanel?.phase == .failed(.secureField))
        #expect(keyboard.assistantSource == nil)
        keyboard.openClipboard()
        keyboard.didAppear()
        // Nor later, in another field.
        keyboard.hostChanged(field: UITextField())
        keyboard.didAppear()
        await ClipboardMonitor.settle()
        #expect(keyboard.clipboard.history.isEmpty)
        #expect(keyboard.view.strip.showsAssistant)
    }

    // MARK: Words

    /// Not in the typing test.
    @Test(arguments: [true, false])
    func wordsAreOnlyLearnedWhereTheyShouldBe(learns: Bool) throws {
        let personal = PersonalDictionary(fileURL: nil), keyboard = keyboard(personal: personal, learns: learns)
        keyboard.appear()
        for id in ["h", "a", "l", "l", "o", "space", "g", "u", "t", "space"] { #expect(try element(id, keyboard).accessibilityActivate()) }
        #expect(keyboard.session.textBeforeCursor == "Hallo gut ")
        #expect(personal.allWords.isEmpty == !learns)
    }

    @Test func contactNamesSurviveANewEngine() throws {
        let keyboard = keyboard()
        keyboard.use(names: ["Zwirbelmann"], replacements: ["mfg": "Mit freundlichen Grüßen"])
        func knowsTheName() throws -> Bool {
            let engine = try #require(keyboard.session.engine as? Typist)
            engine.resumeWord("Zwirbelmann", TypingContext(["und"]))
            return engine.reading.isKnown
        }
        #expect(try knowsTheName())
        settings.enabledLanguages = [.german, .english]
        keyboard.applySettings()
        #expect(try knowsTheName())
        #expect(keyboard.session.expansion?("mfg") == "Mit freundlichen Grüßen")
    }

    /// The app added words while the keyboard was away.
    @Test(.timeLimit(.minutes(1)))
    func theKeyboardComesUpBeforeThePersonalWords() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let personal = PersonalDictionary(fileURL: file)
        let keyboard = keyboard(personal: personal)
        // Large enough to take a while.
        let words = ["Codext": 5].merging((0..<40_000).map { ("wort\($0)", 2) }) { $1 }
            .map { #""\#($0)":{"word":"\#($0)","count":\#($1),"lastUsed":1766000000}"# }
        try Data((#"{"words":{"# + words.joined(separator: ",") + "}}").utf8).write(to: file)
        keyboard.appear()
        #expect(!personal.isLearned("Codext"), "the keyboard waited for the file")
        for id in ["h", "a", "l", "l", "o", "space", "g", "u", "t", "space"] { #expect(try element(id, keyboard).accessibilityActivate()) }
        #expect(keyboard.session.textBeforeCursor == "Hallo gut ")
        while !personal.isLearned("Codext") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(personal.allWords.contains { $0.word == "gut" })
    }

    /// iOS may end the extension right after it is gone, before the words are saved in their own
    /// time; and nothing but the dictionary itself stays behind.
    @Test func wordsAreSavedWhenTheKeyboardGoes() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let personal = PersonalDictionary(fileURL: file), keyboard = keyboard(personal: personal)
        try await typedWordsAreFolded(file, personal) {
            keyboard.appear()
            personal.add("Codext")
            keyboard.disappear()
        }
    }

    /// The extension was ended before it came to that.
    @Test func theAppTidiesUpWhenItOpens() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let extensions = PersonalDictionary(fileURL: file), app = PersonalWords(dictionary: PersonalDictionary(fileURL: file))
        try await typedWordsAreFolded(file, extensions) {
            extensions.add("Codext")
            extensions.saveNow()
            #expect(app.words.contains { $0.word == "Codext" })
        }
    }

    private func typedWordsAreFolded(_ file: URL, _ personal: PersonalDictionary, _ session: () throws -> Void) async throws {
        let journal = file.deletingPathExtension().appendingPathExtension("journal")
        personal.add("Alt")
        personal.saveNow()
        personal.learn("Neuland")
        personal.saveNow()
        #expect(FileManager.default.fileExists(atPath: journal.path))
        try session()
        for _ in 0..<35 where FileManager.default.fileExists(atPath: journal.path) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!FileManager.default.fileExists(atPath: journal.path))
        #expect(PersonalDictionary(fileURL: file).isLearned("Codext"))
    }

    @Test func emojiForWordsAreReadInTheBackground() async {
        await LanguageData.prepareEmoji().value
        #expect(!LanguageData.emoji(for: "Pizza").isEmpty)
    }
}
