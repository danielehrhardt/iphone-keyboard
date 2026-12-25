import UIKit
import UmlautServices

// MARK: - Emoji

extension KeyboardCoordinator: EmojiPanelDelegate {
    func emojiPanel(_ panel: EmojiPanelView, didPick emoji: String) {
        session.insertFromPanel(emoji)
        feedback.play(.key)
    }

    func emojiPanelDidTapBackspace(_ panel: EmojiPanelView) {
        session.deleteFromPanel()
        feedback.play(.delete)
    }

    func emojiPanelDidTapLetters(_ panel: EmojiPanelView) { closePanel() }
}

// MARK: - Clipboard

extension KeyboardCoordinator: ClipboardPanelDelegate {
    func closePanel() {
        view.panel = nil
        session.refresh()
    }

    func openClipboard() {
        view.panel = .clipboard
        showClipboard()
        view.clipboardPanel?.scrollToTop()
        refreshClipboard()
    }

    func showClipboard() {
        guard view.panel == .clipboard, let panel = view.clipboardPanel else { return }
        panel.thumbnailProvider = { [weak self] in self?.thumbnail(for: $0) }
        panel.notice = hasFullAccess ? nil
            : "Damit die Tastatur die Zwischenablage lesen kann, erlaube „Vollen Zugriff“ in den iOS-Einstellungen unter Tastaturen › Umlaut."
        panel.set(items: clipboard.history.items)
    }

    private func thumbnail(for item: ClipboardItem) -> UIImage? {
        let key = item.id as NSUUID
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let data = clipboard.history.thumbnailData(for: item), let image = UIImage(data: data) else { return nil }
        thumbnails.setObject(image, forKey: key)
        return image
    }

    /// Text is typed; an image goes back on the pasteboard, a keyboard cannot insert it itself.
    func clipboardPanel(_ panel: ClipboardPanelView, didPick item: ClipboardItem) {
        feedback.play(.key)
        switch item.kind {
        case .text:
            guard let text = item.text else { return }
            session.insertFromPanel(text)
            closePanel()
        case .image:
            clipboard.copyToPasteboard(item)
            panel.showHint("Bild in die Zwischenablage gelegt. Halte das Textfeld und wähle „Einsetzen“.")
        }
    }

    func clipboardPanel(_ panel: ClipboardPanelView, didDelete item: ClipboardItem) {
        feedback.play(.delete)
        clipboard.history.remove(id: item.id)
        thumbnails.removeObject(forKey: item.id as NSUUID)
        showClipboard()
    }

    func clipboardPanelDidTapClear(_ panel: ClipboardPanelView) {
        feedback.play(.delete)
        clipboard.history.removeAll()
        thumbnails.removeAllObjects()
        showClipboard()
    }

    func clipboardPanelDidTapLetters(_ panel: ClipboardPanelView) { closePanel() }
}
