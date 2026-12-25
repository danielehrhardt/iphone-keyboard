import SwiftUI
import UmlautServices

/// Observable view of the clipboard history shared with the keyboard extension.
@MainActor
@Observable
final class ClipboardStore {

    private(set) var items: [ClipboardItem] = []

    @ObservationIgnored private let settings = KeyboardSettings.shared
    @ObservationIgnored private let monitor: ClipboardMonitor
    @ObservationIgnored private var thumbnails: [UUID: UIImage] = [:]

    init() { monitor = ClipboardMonitor(history: .shared(appGroup: KeyboardSettings.appGroup), settings: settings) }

    /// Drops expired items, or all of them when the history is off, picks up what the keyboard
    /// stored meanwhile and captures a clip copied since the last check. iOS may ask whether that is
    /// all right: only for the page that shows the history.
    func reload() { monitor.refresh { [weak self] in self?.show() } }

    private func show() {
        let new = monitor.history.items
        guard new != items else { return }
        items = new
        thumbnails = thumbnails.filter { id, _ in items.contains { $0.id == id } }
    }

    func thumbnail(for item: ClipboardItem) -> UIImage? {
        if let cached = thumbnails[item.id] { return cached }
        guard let data = monitor.history.thumbnailData(for: item), let image = UIImage(data: data) else { return nil }
        thumbnails[item.id] = image
        return image
    }

    /// Puts the item back on the system pasteboard.
    func copy(_ item: ClipboardItem) {
        monitor.copyToPasteboard(item)
    }

    func remove(_ item: ClipboardItem) {
        monitor.history.remove(id: item.id)
        show()
    }

    func removeAll() {
        monitor.history.removeAll()
        show()
    }
}
