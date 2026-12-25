import UIKit

@MainActor
protocol EmojiPanelDelegate: AnyObject {
    func emojiPanel(_ panel: EmojiPanelView, didPick emoji: String)
    func emojiPanelDidTapBackspace(_ panel: EmojiPanelView)
    func emojiPanelDidTapLetters(_ panel: EmojiPanelView)
}

/// The emoji picker: a search field that scrolls away with the emoji, which come by category, and a
/// bar with the categories, "ABC" and backspace below. Holding an emoji that comes in skin tones offers them.
final class EmojiPanelView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    weak var delegate: (any EmojiPanelDelegate)?
    /// The search field was tapped.
    var onSearch: (() -> Void)?

    private let store: EmojiStore
    private var theme: KeyboardTheme
    private let collection: UICollectionView
    private let flow = UICollectionViewFlowLayout()
    private let searchField = EmojiSearchField()
    private let lettersButton = UIButton(type: .system)
    private let backspaceButton = UIButton(type: .system)
    private var categoryButtons: [UIButton] = []
    private let categoryPill = UIView()
    private let tones = TonePicker()

    private struct Section {
        let title: String
        let symbol: String
        let count: Int
        let item: (Int) -> (emoji: String, name: String?, takesTone: Bool)
    }
    private var sections: [Section] = []
    private var sectionTops: [CGFloat] = []
    private var selected = 0
    /// Scrolling to a tapped category passes others on the way; the tapped one stays marked.
    private var target: Int?
    /// On a sideways iPhone every row counts: the search waits above, the first title is left out.
    private var isLow = false
    private var startsOver = false
    private var start: CGFloat { isLow ? 0 : -collection.contentInset.top }

    init(theme: KeyboardTheme, store: EmojiStore = .shared) {
        self.theme = theme
        self.store = store
        flow.minimumInteritemSpacing = 0
        flow.minimumLineSpacing = 0
        flow.sectionInset = UIEdgeInsets(top: 0, left: 6, bottom: 6, right: 6)
        collection = UICollectionView(frame: .zero, collectionViewLayout: flow)
        super.init(frame: .zero)
        accessibilityIdentifier = "emoji-panel"
        collection.register(EmojiCell.self, forCellWithReuseIdentifier: "cell")
        collection.register(HeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "header")
        collection.dataSource = self
        collection.delegate = self
        collection.backgroundColor = .clear
        collection.showsVerticalScrollIndicator = false
        collection.hideEdgeEffects()
        addSubview(collection)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.35
        collection.addGestureRecognizer(hold)

        searchField.addAction(UIAction { [weak self] _ in self?.onSearch?() }, for: .touchUpInside)
        collection.addSubview(searchField)

        categoryPill.isUserInteractionEnabled = false
        categoryPill.layer.cornerCurve = .continuous
        addSubview(categoryPill)
        lettersButton.setTitle("ABC", for: .normal)
        lettersButton.titleLabel?.font = .systemFont(ofSize: 16)
        lettersButton.accessibilityIdentifier = "emoji-letters"
        lettersButton.accessibilityLabel = "Zurück zur Tastatur"
        lettersButton.addAction(UIAction { [weak self] _ in self.map { $0.delegate?.emojiPanelDidTapLetters($0) } }, for: .touchUpInside)
        addSubview(lettersButton)
        backspaceButton.setImage(UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18)), for: .normal)
        backspaceButton.accessibilityIdentifier = "emoji-backspace"
        backspaceButton.accessibilityLabel = "Löschen"
        backspaceButton.addTarget(self, action: #selector(backspaceDown), for: .touchDown)
        backspaceButton.addTarget(self, action: #selector(backspaceUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(backspaceButton)
        addSubview(tones)

        apply(theme: theme)
        reload()
        if store.table == nil { store.load { [weak self] _ in self?.reload() } }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Starts over at the recents. The order of the recents only changes here, never under the finger.
    func reload() {
        let recents = store.recents
        sections = []
        if !recents.isEmpty {
            sections.append(Section(title: "Zuletzt verwendet", symbol: "clock", count: recents.count) { (recents[$0], nil, false) })
        }
        if let table = store.table {
            for group in table.groups {
                sections.append(Section(title: group.title, symbol: group.symbol, count: group.rows.count) { [store] i in
                    let row = group.rows[i], emoji = table.emoji(row)
                    return (table.takesTone(row) ? store.toned(emoji) : emoji, table.name(row), table.takesTone(row))
                })
            }
        }
        collection.reloadData()
        startsOver = true
        selected = 0
        target = nil
        buildCategoryBar()
        setNeedsLayout()
    }

    private func buildCategoryBar() {
        guard categoryButtons.count != sections.count || zip(categoryButtons, sections).contains(where: { $0.accessibilityLabel != $1.title }) else { return }
        categoryButtons.forEach { $0.removeFromSuperview() }
        categoryButtons = sections.enumerated().map { i, section in
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: section.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16)), for: .normal)
            button.accessibilityLabel = section.title
            button.addAction(UIAction { [weak self] _ in self?.scroll(to: i) }, for: .touchUpInside)
            insertSubview(button, belowSubview: tones)
            return button
        }
        colorBar()
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        searchField.apply(theme: theme)
        categoryPill.backgroundColor = theme.highlight
        lettersButton.tintColor = theme.text
        backspaceButton.tintColor = theme.text
        tones.apply(theme: theme)
        colorBar()
        collection.reloadData()
    }

    private func colorBar() {
        for (i, button) in categoryButtons.enumerated() {
            button.tintColor = i == selected ? theme.text : theme.secondaryText
            button.accessibilityTraits = i == selected ? [.button, .selected] : .button
        }
    }

    // MARK: Layout

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    static let barHeight: CGFloat = 42

    override func layoutSubviews() {
        super.layoutSubviews()
        let insets = safeAreaInsets
        let area = CGRect(x: insets.left, y: 0, width: max(0, bounds.width - insets.left - insets.right), height: max(0, bounds.height - insets.bottom))
        let isLow = area.height < 220
        if isLow != self.isLow {
            self.isLow = isLow
            startsOver = true
            flow.invalidateLayout()
        }
        let barHeight = isLow ? 36 : Self.barHeight
        collection.frame = CGRect(x: area.minX, y: 0, width: area.width, height: max(0, area.height - barHeight))
        // Above the first row, so it goes when the emoji are scrolled.
        let searchHeight: CGFloat = isLow ? 32 : 36, top = searchHeight + 12
        searchField.frame = CGRect(x: 8, y: -searchHeight - 4, width: area.width - 16, height: searchHeight)
        if collection.contentInset.top != top {
            collection.contentInset.top = top
            startsOver = true
        }
        let columns = max(7, floor((area.width - 12) / (traitCollection.userInterfaceIdiom == .pad ? 60 : 46)))
        let side = floor((area.width - 12) / columns)
        let size = CGSize(width: side, height: min(side, isLow ? 40 : 48))
        if flow.itemSize != size { flow.itemSize = size }
        let y = area.height - barHeight
        let end: CGFloat = 52
        lettersButton.frame = CGRect(x: area.minX + 4, y: y, width: end, height: barHeight)
        backspaceButton.frame = CGRect(x: area.maxX - 4 - end, y: y, width: end, height: barHeight)
        let width = (area.width - 8 - end * 2) / CGFloat(max(categoryButtons.count, 1))
        for (i, button) in categoryButtons.enumerated() {
            button.frame = CGRect(x: lettersButton.frame.maxX + CGFloat(i) * width, y: y, width: width, height: barHeight)
        }
        collection.layoutIfNeeded()
        if startsOver {
            startsOver = false
            collection.setContentOffset(CGPoint(x: 0, y: start), animated: false)
        }
        sectionTops = sections.indices.map {
            (flow.layoutAttributesForItem(at: IndexPath(item: 0, section: $0))?.frame.minY ?? 0) - headerHeight($0)
        }
        placePill()
    }

    private func placePill() {
        guard categoryButtons.indices.contains(selected) else { categoryPill.isHidden = true; return }
        let frame = categoryButtons[selected].frame
        let side = min(frame.width, frame.height - 6, 32)
        categoryPill.isHidden = false
        categoryPill.frame = CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side)
        categoryPill.layer.cornerRadius = side / 2
    }

    // MARK: Categories

    private func select(_ i: Int) {
        guard i != selected else { return }
        selected = i
        colorBar()
        placePill()
    }

    private func scroll(to section: Int) {
        guard sectionTops.indices.contains(section) else { return }
        target = section
        select(section)
        let end = max(0, collection.contentSize.height - collection.bounds.height)
        collection.setContentOffset(CGPoint(x: 0, y: section == 0 ? start : min(sectionTops[section], end)), animated: true)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard target == nil, !sectionTops.isEmpty else { return }
        let y = scrollView.contentOffset.y + 1
        select(max(0, (sectionTops.firstIndex { $0 > y } ?? sectionTops.count) - 1))
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { target = nil }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { target = nil }

    // MARK: Emoji

    private func headerHeight(_ section: Int) -> CGFloat { isLow ? (section == 0 ? 0 : 20) : 24 }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize {
        CGSize(width: 0, height: headerHeight(section))
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { sections[section].count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath) as! EmojiCell
        let item = sections[indexPath.section].item(indexPath.item)
        cell.show(item.emoji, name: item.name, highlight: theme.highlight)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "header", for: indexPath) as! HeaderView
        header.label.text = sections[indexPath.section].title
        header.label.textColor = theme.secondaryText
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        pick(sections[indexPath.section].item(indexPath.item).emoji)
    }

    private func pick(_ emoji: String) {
        store.remember(emoji)
        delegate?.emojiPanel(self, didPick: emoji)
    }

    @objc private func held(_ hold: UILongPressGestureRecognizer) {
        let point = hold.location(in: self)
        switch hold.state {
        case .began:
            guard let path = collection.indexPathForItem(at: hold.location(in: collection)), let table = store.table,
                  let cell = collection.cellForItem(at: path) else { return }
            let item = sections[path.section].item(path.item)
            // Recents show the toned emoji itself; the plain one is found in its category.
            guard item.takesTone, let group = table.groups.first(where: { $0.title == sections[path.section].title }) else { return }
            tones.open(for: table.emoji(group.rows[path.item]), current: item.emoji, over: cell.convert(cell.bounds, to: self), in: bounds.inset(by: safeAreaInsets))
        case .changed:
            tones.move(to: point)
        case .ended:
            if let choice = tones.close() {
                store.choose(tone: choice.tone, for: choice.base)
                collection.reconfigureItems(at: collection.indexPathsForVisibleItems)
                pick(EmojiStore.apply(tone: choice.tone, to: choice.base))
            }
        default:
            _ = tones.close()
        }
    }

    // MARK: Backspace

    private var repeatTimer: Timer?

    @objc private func backspaceDown() {
        delegate?.emojiPanelDidTapBackspace(self)
        repeatTimer?.invalidate()
        repeatTimer = Timer(fire: Date(timeIntervalSinceNow: 0.5), interval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window != nil else { return }
                self.delegate?.emojiPanelDidTapBackspace(self)
            }
        }
        RunLoop.main.add(repeatTimer!, forMode: .common)
    }

    @objc private func backspaceUp() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { backspaceUp() }
    }

    // MARK: Subviews

    final class HeaderView: UICollectionReusableView {
        let label = UILabel()
        override init(frame: CGRect) {
            super.init(frame: frame)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.accessibilityTraits = .header
            addSubview(label)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() { super.layoutSubviews(); label.frame = bounds.insetBy(dx: 12, dy: 0) }
    }
}

final class EmojiCell: UICollectionViewCell {
    private let label = UILabel()
    private var highlight: UIColor = .clear

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        contentView.addSubview(label)
        contentView.layer.cornerRadius = 9
        contentView.layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ emoji: String, name: String?, highlight: UIColor) {
        self.highlight = highlight
        if label.text != emoji { label.text = emoji }
        accessibilityLabel = name ?? emoji
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
        let size = min(32, (min(bounds.width, bounds.height) * 0.72).rounded())
        if label.font.pointSize != size { label.font = .systemFont(ofSize: size) }
    }

    override var isHighlighted: Bool { didSet { contentView.backgroundColor = isHighlighted ? highlight : .clear } }
}

/// The row of skin tones over a held emoji; slide to one and let go.
private final class TonePicker: UIView {
    private var base = ""
    private var labels: [UILabel] = []
    private let selection = UIView()
    private var selected = 0
    private static let cell: CGFloat = 42

    init() {
        super.init(frame: .zero)
        isHidden = true
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        layer.cornerRadius = 16
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 9
        layer.shadowOffset = CGSize(width: 0, height: 3)
        selection.layer.cornerRadius = 10
        selection.layer.cornerCurve = .continuous
        addSubview(selection)
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(theme: KeyboardTheme) {
        backgroundColor = theme.bubble
        layer.shadowOpacity = theme.bubbleShadowOpacity
        selection.backgroundColor = theme.bubbleSelection
    }

    func open(for base: String, current: String, over key: CGRect, in area: CGRect) {
        self.base = base
        let options = EmojiStore.tones.indices.map { EmojiStore.apply(tone: $0, to: base) }
        while labels.count < options.count {
            let label = UILabel()
            label.font = .systemFont(ofSize: 30)
            label.textAlignment = .center
            addSubview(label)
            labels.append(label)
        }
        let size = CGSize(width: Self.cell * CGFloat(options.count) + 12, height: 54)
        let x = max(area.minX + 4, min(key.midX - size.width / 2, area.maxX - size.width - 4))
        frame = CGRect(origin: CGPoint(x: x, y: max(2, key.minY - size.height - 2)), size: size)
        for (i, label) in labels.enumerated() {
            label.text = options[i]
            label.frame = CGRect(x: 6 + CGFloat(i) * Self.cell, y: 6, width: Self.cell, height: 42)
        }
        selected = options.firstIndex(of: current) ?? 0
        selection.frame = labels[selected].frame
        isHidden = false
    }

    func move(to point: CGPoint) {
        guard !isHidden, let superview else { return }
        let x = convert(point, from: superview).x - 6
        let i = max(0, min(labels.count - 1, Int(x / Self.cell)))
        guard i != selected else { return }
        selected = i
        selection.frame = labels[i].frame
    }

    func close() -> (base: String, tone: Int)? {
        guard !isHidden else { return nil }
        isHidden = true
        return (base, selected)
    }
}

/// The search field: a button in the panel that turns into the query while searching.
final class EmojiSearchField: UIControl {
    private let icon = UIImageView(image: UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)))
    private let label = UILabel()
    private let caret = UIView()
    let clearButton = UIButton(type: .system)
    private var theme: KeyboardTheme?

    /// nil while not searching.
    var query: String? { didSet { if query != oldValue { render() } } }

    init() {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .searchField
        accessibilityIdentifier = "emoji-search"
        accessibilityLabel = "Emoji suchen"
        layer.cornerCurve = .continuous
        icon.contentMode = .center
        addSubview(icon)
        label.font = .systemFont(ofSize: 16)
        label.lineBreakMode = .byTruncatingHead
        addSubview(label)
        caret.isUserInteractionEnabled = false
        caret.layer.cornerRadius = 1
        addSubview(caret)
        clearButton.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)), for: .normal)
        clearButton.accessibilityLabel = "Suche beenden"
        clearButton.accessibilityIdentifier = "emoji-search-clear"
        addSubview(clearButton)
        render()
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = theme.field
        icon.tintColor = theme.secondaryText
        caret.backgroundColor = theme.accent
        clearButton.tintColor = theme.secondaryText
        render()
    }

    private func render() {
        let isEmpty = query?.isEmpty ?? true
        label.text = isEmpty ? (query == nil ? "Emoji suchen" : "Suchen") : query
        label.textColor = isEmpty ? theme?.secondaryText : theme?.text
        caret.isHidden = query == nil
        clearButton.isHidden = query == nil
        accessibilityValue = query
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.height / 2, 18)
        icon.frame = CGRect(x: 6, y: 0, width: 26, height: bounds.height)
        let right = clearButton.isHidden ? bounds.width - 8 : bounds.width - 30
        clearButton.frame = CGRect(x: bounds.width - 32, y: 0, width: 32, height: bounds.height)
        let room = max(0, right - 34)
        let width = min(room, ceil(label.sizeThatFits(CGSize(width: CGFloat.infinity, height: bounds.height)).width))
        label.frame = CGRect(x: 34, y: 0, width: width, height: bounds.height)
        caret.frame = CGRect(x: (query?.isEmpty ?? true) ? 32 : min(34 + width + 1, right - 2), y: (bounds.height - 20) / 2, width: 2, height: 20)
    }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    /// The button is part of this element and out of reach on its own.
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard let query else { return nil }
            return [UIAccessibilityCustomAction(name: query.isEmpty ? "Suche beenden" : "Suchtext löschen") { [weak self] _ in
                self?.clearButton.sendActions(for: .touchUpInside)
                return true
            }]
        }
        set {}
    }
}

/// What stands above the keys while they type into the emoji search: the query and, scrolling
/// sideways, what it finds.
final class EmojiSearchBar: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var onPick: ((String) -> Void)?
    var onClose: (() -> Void)?
    private let store: EmojiStore
    private let field = EmojiSearchField()
    private let results: UICollectionView
    private let flow = UICollectionViewFlowLayout()
    private let emptyLabel = UILabel()
    private var theme: KeyboardTheme
    private var found: [(emoji: String, name: String?)] = []
    private(set) var query = ""

    init(theme: KeyboardTheme, store: EmojiStore = .shared) {
        self.theme = theme
        self.store = store
        flow.scrollDirection = .horizontal
        flow.minimumLineSpacing = 0
        flow.minimumInteritemSpacing = 0
        results = UICollectionView(frame: .zero, collectionViewLayout: flow)
        super.init(frame: .zero)
        results.register(EmojiCell.self, forCellWithReuseIdentifier: "cell")
        results.dataSource = self
        results.delegate = self
        results.backgroundColor = .clear
        results.showsHorizontalScrollIndicator = false
        results.hideEdgeEffects()
        results.accessibilityIdentifier = "emoji-results"
        addSubview(results)
        emptyLabel.text = "Nichts gefunden"
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textAlignment = .center
        addSubview(emptyLabel)
        field.query = ""
        field.clearButton.addAction(UIAction { [weak self] _ in self?.clear() }, for: .touchUpInside)
        addSubview(field)
        apply(theme: theme)
        store.load { [weak self] _ in self?.search() }
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        field.apply(theme: theme)
        emptyLabel.textColor = theme.secondaryText
        results.reloadData()
    }

    func type(_ text: String) {
        if text == " ", query.isEmpty || query.hasSuffix(" ") { return }
        query += text
        search()
    }

    func deleteBackward(word: Bool = false) {
        guard !query.isEmpty else { return }
        query = word ? "" : String(query.dropLast())
        search()
    }

    /// An empty search closes with a second tap.
    private func clear() {
        guard !query.isEmpty else { onClose?(); return }
        query = ""
        search()
    }

    private func search() {
        field.query = query
        if let table = store.table, !query.allSatisfy(\.isWhitespace) {
            found = table.search(query).map { row in
                let emoji = table.emoji(row)
                return (table.takesTone(row) ? store.toned(emoji) : emoji, table.name(row))
            }
        } else {
            found = store.recents.map { ($0, nil) }
        }
        emptyLabel.isHidden = !found.isEmpty || query.isEmpty || store.table == nil
        results.reloadData()
        results.setContentOffset(.zero, animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = min(max(bounds.width * 0.38, 130), 240)
        let height = min(36, bounds.height - 8)
        field.frame = CGRect(x: 8, y: (bounds.height - height) / 2, width: width, height: height)
        results.frame = CGRect(x: field.frame.maxX + 4, y: 0, width: max(0, bounds.width - field.frame.maxX - 6), height: bounds.height)
        emptyLabel.frame = results.frame
        flow.itemSize = CGSize(width: 44, height: max(1, bounds.height))
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { found.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath) as! EmojiCell
        let item = found[indexPath.item]
        cell.show(item.emoji, name: item.name, highlight: theme.highlight)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let emoji = found[indexPath.item].emoji
        store.remember(emoji)
        onPick?(emoji)
    }
}
