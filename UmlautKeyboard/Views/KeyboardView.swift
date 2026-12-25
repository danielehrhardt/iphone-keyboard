import UIKit
import UmlautInput
import UmlautLayout

@MainActor
protocol KeyboardViewDelegate: AnyObject {
    /// What the fingers typed, in landing order; hand it to `TextSession.handle(_:)`.
    func keyboardView(_ view: KeyboardView, didProduce event: KeyEvent)
    func keyboardView(_ view: KeyboardView, didPick item: StripItem)
    func keyboardView(_ view: KeyboardView, didTap button: StripView.Button)
    /// Raw events of a touch on the globe key, for `handleInputModeList(from:with:)`; nil when
    /// VoiceOver or Switch Control pressed it.
    func keyboardView(_ view: KeyboardView, globeTouch event: UIEvent?, from source: UIView)
    /// The keys were laid out anew (another layer, size or option); the decoders need to know.
    func keyboardView(_ view: KeyboardView, didLayOut geometry: KeyboardGeometry)
}

/// Root view of the keyboard: the strip on top, the keys below, the emoji, clipboard and AI panels
/// over both.
///
/// Transparent, so the system's keyboard material shows through, and clear of the home indicator
/// and the notch. Everything set here shows in the same call: the touch that switched a layer finds
/// the new one.
final class KeyboardView: UIView, UIInputViewAudioFeedback {
    enum Panel { case emoji, clipboard, assistant }

    weak var delegate: (any KeyboardViewDelegate)?
    weak var emojiDelegate: (any EmojiPanelDelegate)? { didSet { emojiPanel?.delegate = emojiDelegate } }
    weak var clipboardDelegate: (any ClipboardPanelDelegate)? { didSet { clipboardPanel?.delegate = clipboardDelegate } }
    weak var aiDelegate: (any AIPanelDelegate)? { didSet { aiPanel?.delegate = aiDelegate } }

    let strip: StripView
    let surface: KeySurfaceView
    private(set) var emojiPanel: EmojiPanelView?
    private(set) var clipboardPanel: ClipboardPanelView?
    private(set) var aiPanel: AIPanelView?
    private var searchBar: EmojiSearchBar?
    private let feedback: Feedback
    private(set) var theme: KeyboardTheme

    /// `UIDevice.playInputClick()` only clicks while an input view on screen says it wants to.
    var enableInputClicksWhenVisible: Bool { true }

    init(theme: KeyboardTheme, feedback: Feedback, metrics: KeyboardMetrics, layout: KeyboardLayout) {
        self.theme = theme
        self.feedback = feedback
        self.metrics = metrics
        self.layout = layout
        strip = StripView(theme: theme)
        surface = KeySurfaceView(theme: theme)
        super.init(frame: .zero)
        coverBackdrop()
        addSubview(strip)
        addSubview(surface)
        strip.delegate = self
        surface.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Keys

    var metrics: KeyboardMetrics { didSet { if metrics != oldValue { setNeedsLayout() } } }

    var layout: KeyboardLayout { didSet { if layout != oldValue, !isSearchingEmoji { layOutKeys() } } }

    /// The keys on screen; nil before the first layout.
    var geometry: KeyboardGeometry? { surface.geometry }

    var shift: ShiftState = .off { didSet { if !isSearchingEmoji { surface.shift = shift } } }
    var letterPrior: LetterPrior? { didSet { if !isSearchingEmoji { surface.engine.letterPrior = letterPrior } } }
    var tapOffsets: TapMap.Offsets? { didSet { if !isSearchingEmoji { surface.engine.tapOffsets = tapOffsets } } }
    var features = TouchFeatures() { didSet { if !isSearchingEmoji { surface.features = features } } }

    /// `label` nil shows the return arrow.
    func setReturnKey(label: String?, accented: Bool) {
        returnKey = (label, accented)
        if !isSearchingEmoji { surface.setReturnKey(label: label, accented: accented) }
    }
    private var returnKey: (label: String?, accented: Bool) = (nil, false)

    /// Ends every touch in flight (the view goes away, a panel opens, the device rotates).
    func cancelTouches() { surface.engine.cancelTouches() }

    /// Draws what is likely to come next – other layers, capitals, previews – in small steps
    /// between touches. Call it once the keyboard is on screen, not before.
    func prepareLayers(_ layouts: [KeyboardLayout]) {
        feedback.prepare()
        var steps: [() -> Void] = layouts.map { layout in { [weak self] in
            guard let self, let geometry = self.geometry(for: layout) else { return }
            self.surface.prepare(geometry)
        } }
        steps.append { [weak self] in self?.surface.prepareGlyphs() }
        func next() {
            guard !steps.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                steps.removeFirst()()
                next()
            }
        }
        next()
    }

    private func geometry(for layout: KeyboardLayout) -> KeyboardGeometry? {
        let size = surface.bounds.size
        guard size.width > 0, size.height > 0 else { return nil }
        return KeyboardGeometry(layout: layout, size: size, metrics: metrics.geometry(width: size.width))
    }

    private func layOutKeys() {
        guard let geometry = geometry(for: isSearchingEmoji ? searchLayout : layout), geometry != surface.geometry else { return }
        surface.show(geometry)
        if !isSearchingEmoji, surface.geometry == geometry { delegate?.keyboardView(self, didLayOut: geometry) }
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        coverBackdrop()
        strip.apply(theme: theme)
        surface.apply(theme: theme)
        emojiPanel?.apply(theme: theme)
        clipboardPanel?.apply(theme: theme)
        aiPanel?.apply(theme: theme)
        searchBar?.apply(theme: theme)
    }

    /// iOS hands us a rectangle and does not clip it to the round corners of its material. Sideways
    /// on a phone we get only the middle, a panel inside the material.
    private func coverBackdrop() {
        backgroundColor = theme.coversBackdrop ? theme.backdropFallback : .clear
        guard #available(iOS 26.0, *), theme.coversBackdrop else { return }
        let isPad = traitCollection.userInterfaceIdiom == .pad, aroundTheKeys: CGFloat = isPad ? 16 : 15
        let isPanel = isPad || bounds.width < window?.windowScene?.screen.bounds.width ?? 0
        cornerConfiguration = .uniformEdges(topRadius: .fixed(isPanel ? aroundTheKeys : 25),
                                            bottomRadius: .fixed(safeAreaInsets.bottom > 0 ? 0 : aroundTheKeys))
    }

    // MARK: Panels

    /// The panel over the keys, or nil. Panels are built on first use; the emoji one is let go when
    /// it closes, colour emoji are expensive to keep.
    var panel: Panel? {
        didSet {
            guard panel != oldValue else { return }
            cancelTouches()
            endEmojiSearch()
            switch panel {
            case .emoji where emojiPanel == nil:
                let new = EmojiPanelView(theme: theme)
                new.delegate = emojiDelegate
                new.onSearch = { [weak self] in self?.beginEmojiSearch() }
                emojiPanel = new
                add(new)
            case .clipboard where clipboardPanel == nil:
                let new = ClipboardPanelView(theme: theme)
                new.delegate = clipboardDelegate
                clipboardPanel = new
                add(new)
            case .assistant where aiPanel == nil:
                let new = AIPanelView(theme: theme, tone: .neutral, target: .english)
                new.delegate = aiDelegate
                aiPanel = new
                add(new)
            default:
                break
            }
            if panel != .emoji { emojiPanel?.removeFromSuperview(); emojiPanel = nil }
            clipboardPanel?.isHidden = panel != .clipboard
            aiPanel?.isHidden = panel != .assistant
            strip.isHidden = panel != nil
            surface.isHidden = panel != nil
            if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        }
    }

    private func add(_ panel: UIView) {
        panel.frame = bounds
        addSubview(panel)
    }

    // MARK: Emoji search

    private var isSearchingEmoji: Bool { searchBar != nil }
    /// What was typed into the emoji search; nil while there is none.
    var emojiQuery: String? { searchBar?.query }

    /// The letters with a bottom row for the search: back to the emoji, space, done.
    private var searchLayout: KeyboardLayout {
        let letters = layout.layer == .letters ? layout : KeyboardLayouts.letters()
        let bottom = KeyRow([
            Key(id: "emoji", action: .emoji, label: "Emoji", width: 1.5, isFunction: true, symbolName: "face.smiling"),
            Key(id: "space", action: .space, label: "Leerzeichen"),
            Key(id: "return", action: .newline, label: "Fertig", width: 2.2, isFunction: true),
        ])
        return KeyboardLayout(layer: .letters, rows: letters.rows.dropLast() + [bottom], columns: letters.columns)
    }

    private func beginEmojiSearch() {
        guard panel == .emoji, searchBar == nil else { return }
        let bar = EmojiSearchBar(theme: theme)
        bar.onPick = { [weak self] emoji in
            guard let self, let panel = self.emojiPanel else { return }
            self.emojiDelegate?.emojiPanel(panel, didPick: emoji)
        }
        bar.onClose = { [weak self] in self?.endEmojiSearch() }
        searchBar = bar
        addSubview(bar)
        emojiPanel?.isHidden = true
        surface.isHidden = false
        surface.shift = .off
        surface.engine.letterPrior = nil
        surface.engine.tapOffsets = nil
        surface.features.glides = false
        surface.setReturnKey(label: "Fertig", accented: true)
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// Back to the panel the search was opened from; the keys go back to typing.
    private func endEmojiSearch() {
        guard let bar = searchBar else { return }
        bar.removeFromSuperview()
        searchBar = nil
        surface.isHidden = panel != nil
        surface.features = features
        surface.shift = shift
        surface.engine.letterPrior = letterPrior
        surface.engine.tapOffsets = tapOffsets
        surface.setReturnKey(label: returnKey.label, accented: returnKey.accented)
        layOutKeys()
        emojiPanel?.isHidden = false
        emojiPanel?.reload()
    }

    private func search(_ event: KeyEvent) {
        guard let bar = searchBar else { return }
        switch event {
        case .tap(let key, _), .shiftSlide(let key):
            switch key.action {
            case .character(let text): bar.type(text)
            case .space: bar.type(" ")
            case .backspace: bar.deleteBackward()
            case .emoji: endEmojiSearch()
            case .newline: if let emojiPanel { emojiDelegate?.emojiPanelDidTapLetters(emojiPanel) }
            default: break
            }
        case .alternate(let text, _): bar.type(text)
        case .deleteRepeat(let wordwise): bar.deleteBackward(word: wordwise)
        case .deleteDrag(let words): if words > 0 { bar.deleteBackward(word: true) }
        default: break
        }
    }

    // MARK: Layout

    /// How far the keys reach up into the strip: its bottom margin, below the words and icons. A
    /// thumb aiming at the top row at speed lands a little high as often as low, and that tap must
    /// type the key, not pick a word or hit nothing.
    static let reachIntoStrip: CGFloat = 6

    /// Everything from just above the keys down belongs to them, the strip below the bottom row
    /// (home indicator) and the side insets included: a thumb that lands a little low on the space
    /// bar reaches the nearest key instead of a dead zone.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha >= 0.01, self.point(inside: point, with: event) else { return nil }
        if !surface.isHidden, point.y >= surface.frame.minY - Self.reachIntoStrip { return surface }
        return super.hitTest(point, with: event)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let insets = safeAreaInsets
        let width = max(0, bounds.width - insets.left - insets.right)
        let top = metrics.stripHeight
        strip.frame = CGRect(x: insets.left, y: 0, width: width, height: top)
        searchBar?.frame = strip.frame
        surface.frame = CGRect(x: insets.left, y: top, width: width, height: max(0, bounds.height - top - insets.bottom))
        surface.engine.headroom = top
        for panel in [emojiPanel, clipboardPanel, aiPanel] as [UIView?] { panel?.frame = bounds }
        layOutKeys()
        coverBackdrop()
    }
}

extension KeyboardView: KeySurfaceDelegate, StripViewDelegate {
    func keySurface(_ surface: KeySurfaceView, didProduce event: KeyEvent) {
        if isSearchingEmoji { search(event) } else { delegate?.keyboardView(self, didProduce: event) }
    }

    func keySurface(_ surface: KeySurfaceView, globeTouch event: UIEvent?) {
        delegate?.keyboardView(self, globeTouch: event, from: surface)
    }

    func keySurface(_ surface: KeySurfaceView, play haptic: TouchEffect.Haptic) { feedback.play(haptic) }

    func strip(_ strip: StripView, didPick item: StripItem) {
        feedback.play(.key)
        delegate?.keyboardView(self, didPick: item)
    }

    func strip(_ strip: StripView, didTap button: StripView.Button) {
        feedback.play(.function)
        delegate?.keyboardView(self, didTap: button)
    }
}

extension UIScrollView {
    /// Turns off the edge blur iOS 26 draws where it assumes bars overlap a scroll view. In the
    /// extension it lands on whatever touches the keyboard's top edge, and the panels have no bars
    /// for it to blend into.
    func hideEdgeEffects() {
        if #available(iOS 26.0, *) {
            for edge in [topEdgeEffect, leftEdgeEffect, bottomEdgeEffect, rightEdgeEffect] { edge.isHidden = true }
        }
    }
}
