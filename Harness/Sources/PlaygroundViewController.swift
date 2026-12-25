import UIKit
import UmlautInput
import UmlautLayout
import UmlautServices

/// The keyboard as the app hosts it, wired to a `TextSession` without a language engine: it types,
/// shifts, deletes and switches layers for real, only the words in the strip are made up.
final class PlaygroundViewController: UIViewController {
    private let pose: Pose
    private let textView = UITextView()
    private let settings = KeyboardSettings(defaults: UserDefaults(suiteName: "harness")!)
    private(set) var keyboard: KeyboardView!
    private var host: DemoKeyboardView!
    private var session: TextSession!
    private var clipboard = PlaygroundViewController.sampleClipboard

    init(pose: Pose) {
        self.pose = pose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { pose.landscape ? .landscape : .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        settings.accent = KeyboardSettings.Accent(rawValue: pose.accent ?? "") ?? .blue
        settings.sound = false
        view.backgroundColor = .systemBackground
        if pose.isColourful {
            let gradient = CAGradientLayer()
            gradient.colors = [UIColor.systemTeal, .systemIndigo, .systemPink, .systemOrange].map(\.cgColor)
            gradient.frame = CGRect(x: 0, y: 0, width: 1400, height: 1400)
            view.layer.addSublayer(gradient)
        }
        textView.font = .systemFont(ofSize: 17)
        textView.backgroundColor = .secondarySystemBackground
        textView.layer.cornerRadius = 12
        textView.text = pose.text
        textView.accessibilityIdentifier = "text"
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            textView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            textView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            textView.heightAnchor.constraint(equalToConstant: 120),
        ])

        keyboard = KeyboardView(theme: .current(traits: traitCollection, settings: settings), feedback: Feedback(settings: settings),
                                metrics: KeyboardMetrics(traits: traitCollection, screenSize: UIScreen.main.bounds.size, settings: settings),
                                layout: layout(.letters))
        keyboard.delegate = self
        keyboard.emojiDelegate = self
        keyboard.clipboardDelegate = self
        keyboard.aiDelegate = self
        keyboard.strip.showsClipboard = true
        keyboard.strip.showsAssistant = pose.assistant
        keyboard.features.preview = traitCollection.userInterfaceIdiom == .phone
        if let label = pose.returnLabel { keyboard.setReturnKey(label: label, accented: true) }
        host = DemoKeyboardView(keyboard: keyboard)
        host.onEnvironmentChange = { [unowned self] traits, screen in
            keyboard.metrics = KeyboardMetrics(traits: traits, screenSize: screen, settings: settings)
            keyboard.apply(theme: .current(traits: traits, settings: settings))
        }
        textView.inputView = host

        session = TextSession(document: TextViewDocument(textView))
        session.onChange = { [unowned self] in show($0) }
        session.onEmoji = { [unowned self] in keyboard.panel = .emoji }
        session.onDismiss = { [unowned self] in textView.resignFirstResponder() }
        session.onOpenSettings = { [unowned self] in textView.insertText("[Einstellungen]") }
        session.begin()
        NotificationCenter.default.addObserver(forName: UITextView.textDidChangeNotification, object: textView, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.session.hostTextChanged() }   // as late as a host app reports it
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if pose.landscape, let scene = view.window?.windowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
        textView.becomeFirstResponder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            keyboard.prepareLayers([layout(.symbols), layout(.extraSymbols)])
            strike()
        }
    }

    private func layout(_ layer: KeyboardLayer) -> KeyboardLayout {
        GermanLayouts.layout(for: layer, options: LayoutOptions(needsGlobeKey: pose.needsGlobe))
    }

    private func show(_ state: SessionState) {
        keyboard.shift = state.shift
        keyboard.letterPrior = state.letterPrior
        keyboard.tapOffsets = state.tapOffsets
        keyboard.strip.show(state.strip.isEmpty ? madeUpWords() : state.strip)
        if state.layer != keyboard.layout.layer { keyboard.layout = layout(state.layer) }
    }

    private func madeUpWords() -> [StripItem] {
        if let strip = pose.strip {
            return strip.enumerated().map { i, text in
                if text.hasPrefix("„") { return StripItem(text.trimmingCharacters(in: CharacterSet(charactersIn: "„“")), .literal) }
                if text.hasPrefix("✦") { return StripItem(String(text.dropFirst()), .assistant) }
                if text.unicodeScalars.first?.properties.isEmoji == true { return StripItem(text, .emoji) }
                return StripItem(text, i == 1 ? .primary : .alternate)
            }
        }
        let word = session.textBeforeCursor.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        if word.isEmpty { return ["ein", "ja", "eine"].map { StripItem($0, .prediction) } }
        return [StripItem(word, .literal), StripItem(word + "en", .primary), StripItem(word + "er", .alternate)]
    }

    // MARK: Posing

    private func strike() {
        if let layer = pose.layer.flatMap(KeyboardLayer.init(rawValue:)) { keyboard.layout = layout(layer) }
        if let shift = pose.shift { keyboard.shift = shift == "locked" ? .locked : .on }
        if pose.strip != nil { keyboard.strip.show(madeUpWords()) }
        switch pose.panel {
        case "emoji": keyboard.panel = .emoji
        case "clipboard": keyboardView(keyboard, didTap: .clipboard)
        case "ai": keyboardView(keyboard, didTap: .assistant)
        default: break
        }
        if let search = pose.search {
            keyboard.panel = .emoji
            keyboard.emojiPanel?.onSearch?()
            for c in search { tap(String(c)) }
        }
        if let press = pose.press ?? (pose.trackpad ? "space" : nil), let point = center(press) {
            keyboard.surface.engine.began([TouchInput(id: 1, point: point, time: CACurrentMediaTime())])
        }
        if let glide = pose.glide { trace(glide) }
    }

    private func center(_ id: String) -> CGPoint? { keyboard.geometry?.keyFrames.first { $0.key.id == id || $0.key.label == id }?.center }

    private func tap(_ id: String) {
        guard let point = center(id == " " ? "space" : id) else { return }
        let touch = TouchInput(id: 1, point: point, time: CACurrentMediaTime())
        keyboard.surface.engine.began([touch])
        keyboard.surface.engine.ended([touch])
    }

    /// Glides over the letters to and fro, so that a screenshot at any time shows a trail.
    private func trace(_ word: String) {
        let stops = word.compactMap { center(String($0)) }
        guard stops.count > 1 else { return }
        keyboard.strip.glidePreview = word
        var path: [CGPoint] = []
        for (a, b) in zip(stops, stops.dropFirst()) {
            let n = max(2, Int(hypot(b.x - a.x, b.y - a.y) / 7))
            for i in 0..<n {
                let t = CGFloat(i) / CGFloat(n), s = t * t * (3 - 2 * t)
                path.append(CGPoint(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s))
            }
        }
        path += path.reversed()
        let engine = keyboard.surface.engine, loop = path
        engine.began([TouchInput(id: 1, point: loop[0], time: CACurrentMediaTime())])
        var i = 0
        Timer.scheduledTimer(withTimeInterval: 1 / 100, repeats: true) { _ in
            MainActor.assumeIsolated {
                i += 1
                engine.moved([TouchInput(id: 1, point: loop[i % loop.count], time: CACurrentMediaTime())])
            }
        }
    }

    private static let sampleClipboard: [ClipboardItem] = [
        "Treffen wir uns um 18 Uhr am Hauptbahnhof?",
        "https://www.example.org/ein/langer/link/der/nicht/auf/eine/zeile/passt",
        "Grüße aus Zürich",
    ].map { ClipboardItem(kind: .text, text: $0, createdAt: Date(timeIntervalSinceNow: -300), contentHash: $0) }
}

extension PlaygroundViewController: KeyboardViewDelegate {
    func keyboardView(_ view: KeyboardView, didProduce event: KeyEvent) { session.handle(event) }
    func keyboardView(_ view: KeyboardView, didPick item: StripItem) { session.pick(item) }
    func keyboardView(_ view: KeyboardView, didTap button: StripView.Button) {
        switch button {
        case .assistant:
            keyboard.panel = .assistant
            keyboard.aiPanel?.open(source: "Das ist ein Text.", isSelection: false, tone: .neutral, target: .english)
        case .clipboard:
            keyboard.panel = .clipboard
            keyboard.clipboardPanel?.set(items: clipboard)
        case .dismiss:
            textView.resignFirstResponder()
        }
    }
    func keyboardView(_ view: KeyboardView, globeTouch event: UIEvent?, from source: UIView) {}
    func keyboardView(_ view: KeyboardView, didLayOut geometry: KeyboardGeometry) { session?.geometry = geometry }
}

extension PlaygroundViewController: EmojiPanelDelegate, ClipboardPanelDelegate, AIPanelDelegate {
    func emojiPanel(_ panel: EmojiPanelView, didPick emoji: String) { session.insertFromPanel(emoji) }
    func emojiPanelDidTapBackspace(_ panel: EmojiPanelView) { session.deleteFromPanel() }
    func emojiPanelDidTapLetters(_ panel: EmojiPanelView) { keyboard.panel = nil }

    func clipboardPanel(_ panel: ClipboardPanelView, didPick item: ClipboardItem) {
        session.insertFromPanel(item.text ?? "")
        keyboard.panel = nil
    }
    func clipboardPanel(_ panel: ClipboardPanelView, didDelete item: ClipboardItem) {
        clipboard.removeAll { $0.id == item.id }
        panel.set(items: clipboard)
    }
    func clipboardPanelDidTapClear(_ panel: ClipboardPanelView) { clipboard = []; panel.set(items: []) }
    func clipboardPanelDidTapLetters(_ panel: ClipboardPanelView) { keyboard.panel = nil }

    func aiPanel(_ panel: AIPanelView, didRequest feature: AIFeature, tone: AIRewriteTone, target: AITranslationTarget) {
        panel.set(phase: .loading)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { panel.set(phase: .results(["Das ist ein Text."])) }
    }
    func aiPanel(_ panel: AIPanelView, didPick result: String) { keyboard.panel = nil }
    func aiPanelDidTapLetters(_ panel: AIPanelView) { keyboard.panel = nil }
    func aiPanelDidTapUndo(_ panel: AIPanelView) {}
    func aiPanelDidTapSettings(_ panel: AIPanelView) {}
}
