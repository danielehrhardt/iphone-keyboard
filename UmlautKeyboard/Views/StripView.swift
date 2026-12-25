import UIKit
import UmlautInput

@MainActor
protocol StripViewDelegate: AnyObject {
    func strip(_ strip: StripView, didPick item: StripItem)
    func strip(_ strip: StripView, didTap button: StripView.Button)
}

/// The strip above the keys: up to three words with hairlines between them, flanked by quiet
/// icons:
///
///     [✦] [clipboard]   word | WORD | word   [hide]
///
/// The words change several times a second while typing: a fixed set of labels is retitled in the
/// same frame as the key press, without animation, and laid out only when their number changes.
final class StripView: UIView {
    enum Button { case assistant, clipboard, dismiss }
    enum AssistantState { case idle, busy, ready }

    weak var delegate: (any StripViewDelegate)?
    private(set) var items: [StripItem] = []
    /// Where the words sit, after layout.
    private(set) var wordArea: CGRect = .zero

    private let cells = (0..<3).map { _ in Cell() }
    private let dividers = (0..<2).map { _ in CALayer.still() }
    private let previewLabel = UILabel()
    private let assistantButton = IconButton(symbol: "sparkles", identifier: "ai-button", label: "KI-Assistent")
    private let clipboardButton = IconButton(symbol: "list.clipboard", identifier: "keyboard-clipboard", label: "Zwischenablage")
    private let dismissButton = IconButton(symbol: "keyboard.chevron.compact.down", identifier: "dismiss-keyboard", label: "Tastatur ausblenden")
    private var theme: KeyboardTheme

    static let iconWidth: CGFloat = 40
    static let edgeInset: CGFloat = 2
    static let emojiWidth: CGFloat = 52

    var showsAssistant = false { didSet { if showsAssistant != oldValue { setNeedsLayout() } } }
    var showsClipboard = false { didSet { if showsClipboard != oldValue { setNeedsLayout() } } }

    /// Busy: a request is running. Ready: a result waits in the strip.
    var assistantState: AssistantState = .idle {
        didSet {
            guard assistantState != oldValue else { return }
            styleAssistant()
            assistantButton.isBreathing = assistantState == .busy
            assistantButton.accessibilityValue = assistantState == .busy ? "Arbeitet" : (assistantState == .ready ? "Vorschlag bereit" : nil)
        }
    }

    /// The word under the finger while a glide is in flight; nil shows the suggestions again.
    var glidePreview: String? {
        didSet {
            guard glidePreview != oldValue else { return }
            if let glidePreview { previewLabel.text = glidePreview }
            let isGliding = glidePreview != nil
            guard isGliding != (oldValue != nil) else { return }
            previewLabel.isHidden = !isGliding
            updateVisibility()
        }
    }

    init(theme: KeyboardTheme) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = .clear
        for (i, cell) in cells.enumerated() {
            cell.tag = i
            cell.accessibilityIdentifier = "suggestion-\(i)"
            cell.isHidden = true
            cell.addTarget(self, action: #selector(pressed(_:)), for: .touchDown)
            cell.addTarget(self, action: #selector(picked(_:)), for: .touchUpInside)
            addSubview(cell)
        }
        for divider in dividers { divider.isHidden = true; layer.addSublayer(divider) }
        previewLabel.textAlignment = .center
        previewLabel.adjustsFontSizeToFitWidth = true
        previewLabel.minimumScaleFactor = 0.6
        previewLabel.isHidden = true
        previewLabel.isAccessibilityElement = false
        addSubview(previewLabel)
        for (button, action) in [(assistantButton, Button.assistant), (clipboardButton, .clipboard), (dismissButton, .dismiss)] {
            button.addAction(UIAction { [weak self] _ in self.map { $0.delegate?.strip($0, didTap: action) } }, for: .touchUpInside)
            addSubview(button)
        }
        apply(theme: theme)
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        dividers.forEach { $0.backgroundColor = theme.divider.cgColor }
        let isPad = traitCollection.userInterfaceIdiom == .pad
        cells.forEach { $0.apply(theme: theme, size: isPad ? 19 : 17) }
        [clipboardButton, dismissButton].forEach { $0.apply(color: theme.secondaryText, highlight: theme.highlight) }
        styleAssistant()
        previewLabel.textColor = theme.text
        previewLabel.font = .systemFont(ofSize: isPad ? 21 : 19, weight: .semibold)
    }

    private func styleAssistant() {
        assistantButton.apply(color: assistantState == .idle ? theme.secondaryText : theme.accent, highlight: theme.highlight)
    }

    /// Shows `new` from left to right; of three, the primary one goes to the middle.
    func show(_ new: [StripItem]) {
        var new = Array(new.prefix(3))
        if new.count == 3, let i = new.firstIndex(where: { $0.kind == .primary }), i != 1 { new.insert(new.remove(at: i), at: 1) }
        guard new != items else { return }
        let placesChanged = new.map { $0.kind == .emoji } != items.map { $0.kind == .emoji }
        items = new
        for (cell, item) in zip(cells, new) { cell.show(item) }
        guard placesChanged else { return }
        updateVisibility()
        placeWords()
    }

    private func updateVisibility() {
        let count = glidePreview == nil ? items.count : 0
        for (i, cell) in cells.enumerated() { cell.isHidden = i >= count }
        for (i, divider) in dividers.enumerated() { divider.isHidden = i + 1 >= count }
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        // The icons take the whole height, so a tap anywhere around a glyph lands.
        var left = Self.edgeInset
        for (button, isShown) in [(assistantButton, showsAssistant), (clipboardButton, showsClipboard)] {
            button.isHidden = !isShown
            guard isShown else { continue }
            button.frame = CGRect(x: left, y: 0, width: Self.iconWidth, height: bounds.height)
            left += Self.iconWidth
        }
        let right = bounds.width - Self.edgeInset - Self.iconWidth
        dismissButton.frame = CGRect(x: right, y: 0, width: Self.iconWidth, height: bounds.height)
        wordArea = CGRect(x: left, y: 0, width: max(right - left, 0), height: bounds.height)
        previewLabel.frame = wordArea.insetBy(dx: 8, dy: 0)
        placeWords()
    }

    /// The words share the area evenly, an emoji takes only what it needs. The cells touch, so there
    /// is no dead space around a word.
    private func placeWords() {
        guard wordArea.width > 0 else { return }
        let emoji = items.count { $0.kind == .emoji }, words = items.count - emoji
        let narrow = words == 0 ? wordArea.width / CGFloat(max(emoji, 1)) : min(Self.emojiWidth, wordArea.width / CGFloat(items.count))
        let wide = (wordArea.width - narrow * CGFloat(emoji)) / CGFloat(max(words, 1))
        let height = (bounds.height * 0.46).rounded()
        var x = wordArea.minX
        for (i, item) in items.enumerated() {
            if i > 0 { dividers[i - 1].frame = CGRect(x: x.rounded(), y: ((bounds.height - height) / 2).rounded(), width: 1, height: height) }
            let width = item.kind == .emoji ? narrow : wide
            cells[i].frame = CGRect(x: x, y: 0, width: width, height: wordArea.height)
            x += width
        }
    }

    // MARK: Picking

    /// The word under the finger when it came down: the strip may change while it is pressed.
    private var pressedItem: (tag: Int, item: StripItem)?

    @objc private func pressed(_ cell: Cell) {
        pressedItem = items.indices.contains(cell.tag) ? (cell.tag, items[cell.tag]) : nil
    }

    @objc private func picked(_ cell: Cell) {
        defer { pressedItem = nil }
        if let pressedItem, pressedItem.tag == cell.tag {
            delegate?.strip(self, didPick: pressedItem.item)
        } else if items.indices.contains(cell.tag) {
            delegate?.strip(self, didPick: items[cell.tag])
        }
    }

    // MARK: Subviews

    /// One word. The control spans its whole share of the strip, the pill inside shows the press.
    final class Cell: UIControl {
        private let label = UILabel()
        private let pill = CALayer.still()
        private var item: StripItem?
        private var theme: KeyboardTheme?
        private var fontSize: CGFloat = 17
        private var regular = UIFont.systemFont(ofSize: 17)
        private var bold = UIFont.systemFont(ofSize: 17, weight: .semibold)
        private var large = UIFont.systemFont(ofSize: 24)

        init() {
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityTraits = .button
            pill.cornerCurve = .continuous
            pill.opacity = 0
            layer.addSublayer(pill)
            label.textAlignment = .center
            label.lineBreakMode = .byTruncatingMiddle
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.baselineAdjustment = .alignCenters
            label.isAccessibilityElement = false
            addSubview(label)
        }

        required init?(coder: NSCoder) { fatalError() }

        func apply(theme: KeyboardTheme, size: CGFloat) {
            self.theme = theme
            pill.backgroundColor = theme.highlight.cgColor
            if size != fontSize {
                fontSize = size
                regular = .systemFont(ofSize: size)
                bold = .systemFont(ofSize: size, weight: .semibold)
                large = .systemFont(ofSize: size + 7)
            }
            if let item { self.item = nil; show(item) }
        }

        func show(_ new: StripItem) {
            guard new != item, let theme else { return }
            if new.kind != item?.kind {
                label.font = new.kind == .primary ? bold : (new.kind == .emoji ? large : regular)
                label.textColor = new.kind == .assistant ? theme.accent : (new.kind == .primary ? theme.text : theme.secondaryText)
            }
            item = new
            switch new.kind {
            case .literal: label.text = "„\(new.text)“"
            case .assistant: label.text = "✦ \(new.text)"
            default: label.text = new.text
            }
        }

        override var accessibilityLabel: String? {
            get { item.map { ($0.kind == .assistant ? "KI-Vorschlag " : "Vorschlag ") + $0.text } }
            set {}
        }

        override var isHighlighted: Bool {
            didSet {
                guard isHighlighted != oldValue else { return }
                pill.opacity = isHighlighted ? 1 : 0
                if !isHighlighted { pill.fade("opacity", from: 1, to: 0, 0.18) }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            label.frame = bounds.insetBy(dx: 7, dy: 0)
            pill.frame = bounds.insetBy(dx: 4, dy: 6)
            pill.cornerRadius = min(pill.bounds.height / 2, 11)
        }
    }

    /// A glyph in the strip's quiet colour with a soft round highlight while pressed.
    final class IconButton: UIControl {
        private let icon = UIImageView()
        private let halo = CALayer.still()

        init(symbol: String, identifier: String, label: String) {
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityIdentifier = identifier
            accessibilityLabel = label
            accessibilityTraits = .button
            halo.opacity = 0
            layer.addSublayer(halo)
            icon.contentMode = .center
            icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular))
            addSubview(icon)
        }

        required init?(coder: NSCoder) { fatalError() }

        func apply(color: UIColor, highlight: UIColor) {
            icon.tintColor = color
            halo.backgroundColor = highlight.cgColor
        }

        var isBreathing = false {
            didSet {
                guard isBreathing != oldValue else { return }
                guard isBreathing else { icon.layer.removeAnimation(forKey: "breathe"); return }
                let breathe = CABasicAnimation(keyPath: "opacity")
                breathe.fromValue = 1
                breathe.toValue = 0.35
                breathe.duration = 0.7
                breathe.autoreverses = true
                breathe.repeatCount = .infinity
                breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                icon.layer.add(breathe, forKey: "breathe")
            }
        }

        override var isHighlighted: Bool {
            didSet {
                guard isHighlighted != oldValue else { return }
                halo.opacity = isHighlighted ? 1 : 0
                if !isHighlighted { halo.fade("opacity", from: 1, to: 0, 0.2) }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            icon.frame = bounds
            let side = min(bounds.width - 4, bounds.height - 8, 34)
            halo.frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
            halo.cornerRadius = side / 2
        }
    }
}
