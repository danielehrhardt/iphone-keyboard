import UIKit
import UmlautInput
import UmlautLayout

@MainActor
protocol KeySurfaceDelegate: AnyObject {
    func keySurface(_ surface: KeySurfaceView, didProduce event: KeyEvent)
    /// Raw events of a touch on the globe key, for `handleInputModeList(from:with:)`; nil when
    /// VoiceOver or Switch Control pressed it.
    func keySurface(_ surface: KeySurfaceView, globeTouch event: UIEvent?)
    func keySurface(_ surface: KeySurfaceView, play haptic: TouchEffect.Haptic)
}

/// The keys: one view, one layer per key. The cap is the layer's background, the glyph its
/// contents, so a press changes one property of one layer and shift swaps images. What the touches
/// mean is decided by `TouchEngine`.
final class KeySurfaceView: UIView, TouchEngineDelegate {
    weak var delegate: (any KeySurfaceDelegate)?
    let engine: TouchEngine
    private let clock = RunLoopClock()
    private let glyphs = GlyphCache()
    private let bubble: BubbleLayer
    private let trail = TrailLayer()
    private var theme: KeyboardTheme

    /// The keys of one layout, kept while another one shows: switching to the symbols and back
    /// hides one layer and shows another.
    private final class Board {
        let layout: KeyboardLayout
        let root = CALayer.still()
        var geometry: KeyboardGeometry?
        var caps: [Cap] = []
        var byID: [String: Cap] = [:]
        /// Counts the changes of `geometry`.
        var generation = 0
        /// What the glyphs were drawn for.
        var look: Look?
        init(_ layout: KeyboardLayout) { self.layout = layout }
    }

    private final class Cap {
        let key: Key
        let layer = CALayer.still()
        var frame: CGRect = .zero
        var isPressed = false
        init(_ key: Key) { self.key = key }
    }

    private struct Look: Equatable {
        var shift: ShiftState
        var returnLabel: String?
        var returnAccented: Bool
        var hints: Bool
        var themeGeneration: Int
        var scale: CGFloat
        var generation: Int
    }

    private var board: Board?
    private var boards: [Board] = []
    private static let boardLimit = 5
    private var themeGeneration = 0
    private var elements: [KeyElement]?
    private var isTrackpad = false
    private(set) var returnLabel: String?
    private(set) var isReturnAccented = false

    init(theme: KeyboardTheme) {
        self.theme = theme
        engine = TouchEngine(clock: clock)
        bubble = BubbleLayer(glyphs: glyphs, theme: theme)
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        clock.engine = engine
        engine.delegate = self
        trail.color = theme.accent
        glyphs.isDark = theme.isDark
        layer.addSublayer(trail.root)
        layer.addSublayer(bubble.root)
        glyphs.scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
        registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _: UITraitCollection) in
            self.glyphs.scale = max(1, self.traitCollection.displayScale)
            self.refresh()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: State

    var geometry: KeyboardGeometry? { engine.geometry }

    /// The caps on screen, for tests.
    var capLayers: [CALayer] { board?.caps.map(\.layer) ?? [] }

    var shift: ShiftState = .off {
        didSet { if shift != oldValue { engine.shift = shift; refresh() } }
    }

    var features: TouchFeatures {
        get { engine.features }
        set { if newValue != engine.features { engine.features = newValue; refresh() } }
    }

    func setReturnKey(label: String?, accented: Bool) {
        guard label != returnLabel || accented != isReturnAccented else { return }
        returnLabel = label
        isReturnAccented = accented
        refresh()
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        themeGeneration += 1
        glyphs.removeAll()
        glyphs.isDark = theme.isDark
        trail.color = theme.accent
        bubble.apply(theme: theme)
        refresh()
    }

    /// Shows the keys of `geometry` in this very call, so that the touch that asked for another
    /// layer already finds it.
    func show(_ geometry: KeyboardGeometry) {
        guard geometry != engine.geometry else { return }
        engine.setGeometry(geometry)
        // Settling what was in flight may have asked for yet another layout.
        guard engine.geometry == geometry else { return }
        let next = place(geometry)
        if next !== board {
            board?.root.isHidden = true
            next.root.isHidden = false
            board = next
        }
        elements = nil
        refresh()
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .layoutChanged, argument: nil) }
    }

    /// Draws a layer that is not on screen yet, so that showing it costs nothing.
    func prepare(_ geometry: KeyboardGeometry) {
        let board = place(geometry)
        guard board !== self.board else { return }
        board.root.isHidden = true
        draw(board)
    }

    /// The previews of all letters, and the capitals.
    func prepareGlyphs() {
        guard let board, let geometry = board.geometry, geometry.layout.layer == .letters else { return }
        for shift in [ShiftState.off, .on] {
            let look = look(board, shift: shift)
            for cap in board.caps where cap.key.isLetter {
                _ = glyphs.image(glyph(for: cap, look, geometry))
                if let frame = geometry.keyFrame(for: cap.key), let content = engine.preview(of: frame, capital: shift.isActive) {
                    bubble.prepare(content)
                }
            }
        }
    }

    private func place(_ geometry: KeyboardGeometry) -> Board {
        let board: Board
        if let known = boards.first(where: { $0.layout == geometry.layout }) {
            board = known
        } else {
            board = Board(geometry.layout)
            if boards.count >= Self.boardLimit, let i = boards.firstIndex(where: { $0 !== self.board }) {
                boards.remove(at: i).root.removeFromSuperlayer()
            }
            boards.append(board)
            layer.insertSublayer(board.root, at: 0)
        }
        guard board.geometry != geometry else { return board }
        board.geometry = geometry
        board.generation += 1
        // A split space bar adds a key the layout does not have.
        if board.caps.map(\.key) != geometry.keyFrames.map(\.key) {
            board.caps.forEach { $0.layer.removeFromSuperlayer() }
            board.caps = geometry.keyFrames.map { Cap($0.key) }
            board.byID = Dictionary(board.caps.map { ($0.key.id, $0) }, uniquingKeysWith: { first, _ in first })
            for cap in board.caps {
                cap.layer.cornerCurve = .continuous
                cap.layer.contentsGravity = .center
                board.root.addSublayer(cap.layer)
            }
        }
        for (cap, frame) in zip(board.caps, geometry.keyFrames) {
            cap.frame = frame.frame.aligned(to: glyphs.scale)
            cap.layer.frame = cap.frame
        }
        return board
    }

    // MARK: Drawing

    private func look(_ board: Board, shift: ShiftState? = nil) -> Look {
        Look(shift: shift ?? self.shift, returnLabel: returnLabel, returnAccented: isReturnAccented, hints: features.holdDigits,
             themeGeneration: themeGeneration, scale: glyphs.scale, generation: board.generation)
    }

    private func refresh() {
        guard let board else { return }
        draw(board)
    }

    private func draw(_ board: Board) {
        guard let geometry = board.geometry else { return }
        let look = look(board), old = board.look
        guard look != old else { return }
        board.look = look
        // After a shift alone, only the letters and the shift key look different.
        var shiftOnly = false
        if var before = old { before.shift = look.shift; shiftOnly = before == look }
        let radius = traitCollection.userInterfaceIdiom == .pad ? KeyboardTheme.padCornerRadius : KeyboardTheme.cornerRadius
        for cap in board.caps where !shiftOnly || cap.key.isLetter || cap.key.action == .shift {
            if !isTrackpad { cap.layer.contents = glyphs.image(glyph(for: cap, look, geometry)) }
            guard !shiftOnly else { continue }
            cap.layer.contentsScale = glyphs.scale
            cap.layer.cornerRadius = radius
            cap.layer.borderWidth = theme.capOutline == nil ? 0 : 1
            cap.layer.borderColor = theme.capOutline?.cgColor
            cap.layer.backgroundColor = fill(cap)
        }
    }

    private func fill(_ cap: Cap) -> CGColor {
        if cap.key.action == .newline, isReturnAccented { return (cap.isPressed ? theme.accentPressed : theme.accent).cgColor }
        if isTrackpad { return theme.capBlank.cgColor }
        return (cap.isPressed ? theme.capPressed : theme.cap).cgColor
    }

    private func glyph(for cap: Cap, _ look: Look, _ geometry: KeyboardGeometry) -> Glyph {
        let key = cap.key
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let isCompact = geometry.rowHeight < 40
        // Sizes and baselines measured off the system keyboard: capitals and digits are smaller than
        // the lowercase letters and stand on the same line.
        let scale: CGFloat = isPad ? 1.08 : (isCompact ? 0.86 : 1)
        var glyph = Glyph(content: .none, size: 16, color: theme.text, maxWidth: cap.frame.width - 8, cap: cap.frame.size)
        let symbolSize = 19 * scale
        switch key.action {
        case .character(let text):
            let isLowercase = key.isLetter && !look.shift.isActive
            glyph.size = (isLowercase ? 25 : 22) * scale
            glyph.offset = 6.5 * scale
            glyph.content = .text(key.isLetter ? (isLowercase ? text : text.uppercased()) : key.label)
            if key.isLetter, look.hints, let digit = geometry.layout.holdDigits[key.id] {
                glyph.corner = .text(digit)
            } else if key.longPressAction == .emoji {
                glyph.corner = .symbol("face.smiling")
            }
            glyph.cornerColor = theme.hintText
        case .space:
            glyph.content = .text(key.label)
            glyph.color = theme.secondaryText
        case .newline:
            if let label = look.returnLabel {
                glyph.content = .text(label)
                if look.returnAccented { glyph.weight = .medium }
            } else {
                glyph.content = .symbol(key.symbolName ?? "return")
                glyph.size = symbolSize
            }
            if look.returnAccented { glyph.color = theme.onAccent }
        case .shift:
            glyph.content = .symbol(look.shift == .locked ? "capslock.fill" : (look.shift == .on ? "shift.fill" : "shift"))
            glyph.size = symbolSize
        case .switchLayer:
            glyph.content = .text(key.label)
            glyph.size = 18 * scale
            glyph.offset = 5.8 * scale
        case .backspace, .globe, .emoji, .dismiss:
            glyph.content = .symbol(key.symbolName ?? "questionmark")
            glyph.size = symbolSize
        }
        return glyph
    }

    // MARK: TouchEngineDelegate

    func touchEngine(_ engine: TouchEngine, didProduce event: KeyEvent) { delegate?.keySurface(self, didProduce: event) }

    func touchEngine(_ engine: TouchEngine, show effect: TouchEffect) {
        switch effect {
        case .press(let id): setPressed(id, true)
        case .release(let id): setPressed(id, false)
        case .bubble(let content): if let content { bubble.show(content) } else { bubble.hide() }
        case .trail(let points): trail.add(points)
        case .trailEnded: trail.end()
        case .trackpad(let on): setTrackpad(on)
        case .haptic(let haptic): delegate?.keySurface(self, play: haptic)
        }
    }

    private func setPressed(_ id: String, _ pressed: Bool) {
        guard let cap = board?.byID[id], cap.isPressed != pressed else { return }
        let old = fill(cap)
        cap.isPressed = pressed
        let new = fill(cap)
        cap.layer.backgroundColor = new
        if pressed {
            cap.layer.removeAnimation(forKey: "backgroundColor")
        } else {
            cap.layer.fade("backgroundColor", from: old, to: new, 0.14)
        }
    }

    private func setTrackpad(_ on: Bool) {
        guard on != isTrackpad, let board, let look = board.look, let geometry = board.geometry else { return }
        isTrackpad = on
        for cap in board.caps {
            let image = on ? nil : glyphs.image(glyph(for: cap, look, geometry))
            let fill = fill(cap)
            cap.layer.fade("contents", from: cap.layer.contents, to: image, 0.16)
            cap.layer.fade("backgroundColor", from: cap.layer.backgroundColor, to: fill, 0.16)
            cap.layer.contents = image
            cap.layer.backgroundColor = fill
        }
    }

    // MARK: Touches

    /// Every touch in here is resolved by the engine, also those `KeyboardView` hands over from
    /// just outside the keys: they belong to the nearest one.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha >= 0.01, self.point(inside: point, with: event) else { return nil }
        return self
    }

    private func input(_ touch: UITouch) -> TouchInput {
        TouchInput(id: Int(bitPattern: ObjectIdentifier(touch)), point: touch.location(in: self), time: touch.timestamp)
    }

    private func forwardGlobe(_ touches: Set<UITouch>, _ event: UIEvent?) {
        guard let event, touches.contains(where: { engine.isOnGlobe(Int(bitPattern: ObjectIdentifier($0))) }) else { return }
        delegate?.keySurface(self, globeTouch: event)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        engine.began(touches.map(input))
        forwardGlobe(touches, event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        engine.moved(touches.map { touch in
            var input = input(touch)
            // Every reading of the digitizer since the last frame: a fast glide keeps its corners.
            if let all = event?.coalescedTouches(for: touch), all.count > 1 {
                input.samples = all.map { TouchInput.Sample($0.location(in: self), $0.timestamp) }
            }
            return input
        })
        forwardGlobe(touches, event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardGlobe(touches, event)
        engine.ended(touches.map(input))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardGlobe(touches, event)
        engine.cancelled(touches.map(input))
    }

    // MARK: Accessibility

    override var accessibilityElements: [Any]? {
        get {
            if let elements { return elements }
            guard let board else { return nil }
            let new = board.caps.map { KeyElement(key: $0.key, frame: $0.frame, surface: self) }
            elements = new
            return new
        }
        set {}
    }

    fileprivate func accessibilityName(for key: Key) -> String {
        switch key.action {
        case .character(let text): return key.isLetter && shift.isActive ? text.uppercased() : text
        case .backspace: return "Löschen"
        case .shift: return "Umschalt"
        case .space: return "Leerzeichen"
        case .newline: return returnLabel ?? (key.symbolName == nil ? key.label : "Return")
        case .switchLayer(let layer): return layer == .letters ? "Buchstaben" : (layer == .symbols ? "Zahlen" : "Sonderzeichen")
        case .globe: return "Nächste Tastatur"
        case .emoji: return "Emoji"
        case .dismiss: return key.label.isEmpty ? "Tastatur ausblenden" : key.label
        }
    }
}

/// A key as VoiceOver and UI tests see it. Built when one of them asks, never for a normal typist.
private final class KeyElement: UIAccessibilityElement {
    private let key: Key
    private let frame: CGRect
    private weak var surface: KeySurfaceView?

    init(key: Key, frame: CGRect, surface: KeySurfaceView) {
        self.key = key
        self.frame = frame
        self.surface = surface
        super.init(accessibilityContainer: surface)
        accessibilityIdentifier = "key-\(key.id)"
        accessibilityTraits = .keyboardKey
        if key.longPressAction == .emoji { accessibilityHint = "Halten für Emoji" }
    }

    override var accessibilityFrame: CGRect {
        get { surface.map { UIAccessibility.convertToScreenCoordinates(frame, in: $0) } ?? .zero }
        set {}
    }

    override var accessibilityActivationPoint: CGPoint {
        get { CGPoint(x: accessibilityFrame.midX, y: accessibilityFrame.midY) }
        set {}
    }

    override var accessibilityLabel: String? {
        get { surface?.accessibilityName(for: key) }
        set {}
    }

    override var accessibilityValue: String? {
        get {
            guard key.action == .shift, let surface else { return nil }
            return surface.shift == .locked ? "Feststelltaste" : (surface.shift == .on ? "ein" : nil)
        }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        guard let surface else { return false }
        if key.action == .globe { surface.delegate?.keySurface(surface, globeTouch: nil) } else { surface.engine.activate(key) }
        return true
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            surface?.engine.holdEvents(for: key).map { event in
                UIAccessibilityCustomAction(name: name(of: event)) { [weak surface] _ in
                    surface?.engine.perform(event)
                    return true
                }
            }
        }
        set {}
    }

    private func name(of event: KeyEvent) -> String {
        switch event {
        case .alternate(let text, _): return text
        case .shiftDoubleTap: return "Feststelltaste"
        case .openSettings: return "Umlaut-Einstellungen"
        default: return "Emoji"
        }
    }
}

/// The run loop as the engine's clock: one timer that is moved along instead of created per touch.
@MainActor
private final class RunLoopClock: TouchClock {
    weak var engine: TouchEngine?
    private nonisolated(unsafe) var timer: Timer?
    private var deadline: TimeInterval?

    deinit { timer?.invalidate() }

    /// The base of `UITouch.timestamp`.
    var now: TimeInterval { CACurrentMediaTime() }

    func wake(at time: TimeInterval?) {
        guard time != deadline else { return }
        deadline = time
        guard let time else { timer?.fireDate = .distantFuture; return }
        let date = Date(timeIntervalSinceNow: max(0, time - now))
        if let timer { timer.fireDate = date; return }
        let timer = Timer(fire: date, interval: 1_000_000, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.deadline = nil
                self?.engine?.timerFired()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
