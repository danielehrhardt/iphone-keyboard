import UIKit
import UmlautInput
import UmlautLanguage
import UmlautLayout
import UmlautServices

/// Ties the keyboard together: the views report key events, the session turns them into text, the
/// engine knows the words. The extension and the app's own text views both run on this.
@MainActor
final class KeyboardCoordinator {

    let view: KeyboardView
    let session: TextSession
    let settings: KeyboardSettings
    let feedback: Feedback
    // Not needed for the first frame, so they do not hold it up.
    lazy var clipboard = ClipboardMonitor(history: .shared(appGroup: AppGroup.identifier), settings: settings)
    var assistant: AIAssistant {
        if let usedAssistant { return usedAssistant }
        let new = AIAssistant(settings: settings)
        usedAssistant = new
        return new
    }
    private var usedAssistant: AIAssistant?
    private let personal: PersonalDictionary
    private let shortcuts: ShortcutStore
    private let tapMap: TapMap?
    private let learns: Bool

    /// What the owner does for the keyboard; without a handler the key does nothing. The globe key
    /// comes without an event when VoiceOver or Switch Control pressed it.
    var onGlobe: ((UIView, UIEvent?) -> Void)?
    var onDismiss: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    /// Reading the pasteboard and going online need "Full Access" in the extension.
    var hasFullAccess = true
    /// The extension looks out for new clips. Within the app that would bring up the system's question
    /// whether it may paste out of the blue: there the pasteboard is only read for the clipboard panel.
    var watchesPasteboard = false
    var needsGlobeKey = false { didSet { if needsGlobeKey != oldValue { updateLayout() } } }

    private var languages: [KeyboardLanguage] = []
    private var layer: KeyboardLayer = .letters
    private var returnKey = ReturnKey(nil, isAccented: false)
    private var appearance: UIKeyboardAppearance?
    private var traits: UITraitCollection
    /// The system's own text replacements ("mfg"), by the lowercased shortcut.
    private var replacements: [String: String] = [:]
    /// Names from the contacts.
    private var names: [String] = []

    var assistantSource: AssistantSource?
    var lastAssistantEdit: (inserted: String, original: String)?
    let thumbnails = NSCache<NSUUID, UIImage>()
    private var lastPasteboardCheck: CFTimeInterval = 0
    private var pauseDeadline: CFTimeInterval = 0
    private var isAwaitingPause = false

    init(document: any TextDocument, traits: UITraitCollection, screenSize: CGSize, settings: KeyboardSettings = .shared,
         personal: PersonalDictionary = .standard, tapMap: TapMap? = .standard, shortcuts: ShortcutStore = .standard, learns: Bool = true) {
        self.settings = settings
        self.personal = personal
        self.shortcuts = shortcuts
        self.tapMap = tapMap
        self.learns = learns
        self.traits = traits
        feedback = Feedback(settings: settings)
        session = TextSession(document: document, tapMap: tapMap)
        view = KeyboardView(theme: .current(traits: traits, settings: settings), feedback: feedback,
                            metrics: KeyboardMetrics(traits: traits, screenSize: screenSize, settings: settings),
                            layout: KeyboardLayouts.letters(options: Self.layoutOptions(settings)))
        view.delegate = self
        view.emojiDelegate = self
        view.clipboardDelegate = self
        view.aiDelegate = self
        connectSession()
        applySettings()
    }

    private func connectSession() {
        session.onChange = { [weak self] _ in self?.show() }
        session.onEmoji = { [weak self] in self?.view.panel = .emoji }
        session.onDismiss = { [weak self] in self?.onDismiss?() }
        session.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        session.onGlidePreview = { [weak self] in self?.view.strip.glidePreview = $0 }
        session.expansion = { [weak self] in self?.expansion(for: $0) }
        session.emoji = { LanguageData.emoji(for: $0) }
        session.onSentenceCompleted = { [weak self] in self?.checkSentence($0) }
        session.onWordBoundary = { [weak self] in self?.continueText($0) }
        session.onTyping = { [weak self] in self?.usedAssistant?.cancelContinuations() }
        session.onEdit = { [weak self] in self?.awaitPause($0) }
    }

    /// A key press only moves the deadline; the one check under way goes on waiting until then.
    private func awaitPause(_ length: TimeInterval) {
        pauseDeadline = CACurrentMediaTime() + length
        if !isAwaitingPause { checkPause(after: length) }
    }

    private func checkPause(after delay: TimeInterval) {
        isAwaitingPause = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let rest = pauseDeadline - CACurrentMediaTime()
            if rest > 0.005 { checkPause(after: rest); return }
            isAwaitingPause = false
            session.typingPaused()
        }
    }

    // MARK: Life cycle

    /// The keyboard comes up, possibly over another field, and the app may have changed settings,
    /// words or keys since the last time.
    func appear() {
        view.cancelTouches()
        personal.reloadIfChanged(inBackground: true)
        tapMap?.reloadIfChanged()
        shortcuts.reloadIfChanged()
        applySettings()
        session.begin()
        if view.panel == .assistant { view.aiPanel?.canUndo = canUndoAssistant }
    }

    /// On screen: everything that can wait until after the first frame.
    func didAppear() {
        view.prepareLayers([.symbols, .extraSymbols].map { KeyboardLayouts.layout(for: $0, options: options) })
        LanguageData.prepareEmoji()
        if settings.aiEnabled { assistant.reload() }
        refreshClipboard()
    }

    /// iOS may suspend or end the extension from now on. What was typed becomes part of the
    /// dictionary; no record of its own stays behind.
    func disappear() {
        view.cancelTouches()
        view.panel = nil
        personal.save(folding: true)
    }

    /// The host reported a change of its text, or of the field itself.
    func hostChanged(field: any UITextInputTraits) {
        follow(field)
        session.hostTextChanged()
        checkPasteboard()
    }

    func follow(_ field: any UITextInputTraits) {
        let key = ReturnKey(field)
        if key != returnKey { returnKey = key; view.setReturnKey(label: key.label, accented: key.isAccented) }
        if field.keyboardAppearance != appearance { appearance = field.keyboardAppearance; applyTheme() }
        let new = FieldTraits(field)
        guard new != session.traits else { return }
        session.traits = new
        updateButtons()
        updateLayout()
        updateFeatures()
    }

    /// Reads all settings again.
    func applySettings() {
        openEngine()
        var sessionOptions = SessionOptions(settings)
        sessionOptions.learns = learns
        session.options = sessionOptions
        updateButtons()
        applyTheme()
        updateFeatures()
        updateLayout()
    }

    private func updateButtons() {
        // Nothing from a password field goes to anyone.
        let offersAssistant = settings.aiEnabled && !session.traits.isSecure
        view.strip.showsClipboard = settings.clipboardHistory
        view.strip.showsAssistant = offersAssistant
        if view.panel == .clipboard && !settings.clipboardHistory || view.panel == .assistant && !offersAssistant { view.panel = nil }
    }

    /// Typing works without an engine too, only without help.
    private func openEngine() {
        // The first language decides where two of them know a word equally well.
        let main = settings.layoutLanguage
        let wanted = settings.enabledLanguages.filter { $0 == main } + settings.enabledLanguages.filter { $0 != main }
        guard wanted != languages || session.engine == nil else { return }
        languages = wanted
        let engine = LanguageData.engine(wanted, personal: personal)
        if !names.isEmpty { engine?.setSupplementaryWords(names) }
        session.engine = engine
    }

    /// Names from the contacts and the text replacements of the iOS settings.
    func use(names: [String], replacements: [String: String]) {
        self.names = names
        self.replacements = replacements
        (session.engine as? Typist)?.setSupplementaryWords(names)
    }

    private func expansion(for typed: String) -> String? {
        shortcuts.expansion(for: typed, capsLock: session.state.shift == .locked) ?? replacements[typed.lowercased()]
    }

    // MARK: Appearance

    /// The height the keyboard wants, without the safe area below it.
    @discardableResult
    func updateEnvironment(traits: UITraitCollection, screenSize: CGSize) -> CGFloat {
        self.traits = traits
        view.metrics = KeyboardMetrics(traits: traits, screenSize: screenSize, settings: settings)
        applyTheme()
        updateFeatures()
        return view.metrics.contentHeight
    }

    private func applyTheme() {
        let theme = KeyboardTheme.current(traits: traits, settings: settings, appearance: appearance)
        if theme != view.theme { view.apply(theme: theme) }
    }

    private func updateFeatures() {
        view.features = TouchFeatures(glides: settings.swipeTyping && session.traits.allowsGlide && session.engine != nil,
                                      preview: settings.keyPreview && traits.userInterfaceIdiom == .phone,
                                      trail: settings.swipeTrail, holdDigits: settings.longPressNumbers)
    }

    private static func layoutOptions(_ settings: KeyboardSettings, globe: Bool = false, address: Bool = false) -> LayoutOptions {
        LayoutOptions(needsGlobeKey: globe, isEmailOrURL: address, showsCommaKey: settings.commaKey, emojiOnCommaKey: settings.emojiOnCommaKey,
                      language: settings.layoutLanguage, germanUmlautKeys: settings.germanUmlautKeys)
    }

    private var options: LayoutOptions { Self.layoutOptions(settings, globe: needsGlobeKey, address: session.traits.isAddress) }

    private func updateLayout() {
        layer = session.state.layer
        view.layout = KeyboardLayouts.layout(for: layer, options: options)
    }

    /// Brings the views in line with the session.
    private func show() {
        if session.state.layer != layer {
            // Laying out the new keys reports back to the session, which may settle once more.
            updateLayout()
        }
        let state = session.state
        view.shift = state.shift
        view.letterPrior = state.letterPrior
        view.tapOffsets = state.tapOffsets
        view.strip.show(state.strip)
        updateAssistantButton()
    }

    // MARK: Clipboard

    /// Some hosts report every key press, so the pasteboard is looked at every two seconds at most.
    private func checkPasteboard() {
        guard hasFullAccess, settings.clipboardHistory, watchesPasteboard || view.panel == .clipboard else { return }
        let now = CACurrentMediaTime()
        guard view.panel == .clipboard || now - lastPasteboardCheck >= 2 else { return }
        lastPasteboardCheck = now
        if session.traits.isSecure { clipboard.skip() } else { clipboard.captureIfChanged { [weak self] in self?.showClipboard() } }
    }

    /// Everything that happened to the clipboard while the keyboard was away. What is on it in a
    /// field for passwords or codes is most likely one.
    func refreshClipboard() {
        guard hasFullAccess else { return }
        lastPasteboardCheck = CACurrentMediaTime()
        let isSecure = session.traits.isSecure
        if isSecure { clipboard.skip() }
        clipboard.refresh(capturing: !isSecure && (watchesPasteboard || view.panel == .clipboard)) { [weak self] in self?.showClipboard() }
    }
}

// MARK: - Keys and strip

extension KeyboardCoordinator: KeyboardViewDelegate {
    func keyboardView(_ view: KeyboardView, didProduce event: KeyEvent) { session.handle(event) }
    func keyboardView(_ view: KeyboardView, didPick item: StripItem) {
        if session.heldLettersBelong(to: item) { view.surface.engine.settleLetters() }
        session.pick(item)
    }
    func keyboardView(_ view: KeyboardView, globeTouch event: UIEvent?, from source: UIView) { onGlobe?(source, event) }
    func keyboardView(_ view: KeyboardView, didLayOut geometry: KeyboardGeometry) { session.geometry = geometry }

    func keyboardView(_ view: KeyboardView, didTap button: StripView.Button) {
        switch button {
        case .assistant: openAssistant()
        case .clipboard: openClipboard()
        case .dismiss: onDismiss?()
        }
    }
}
