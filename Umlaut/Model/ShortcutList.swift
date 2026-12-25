import SwiftUI
import UmlautServices

/// The text shortcuts for SwiftUI.
@MainActor
@Observable
final class ShortcutList {

    private(set) var shortcuts: [Shortcut] = []

    @ObservationIgnored private let store: ShortcutStore

    static let suggestions = [
        Shortcut(trigger: "mfg", expansion: "Mit freundlichen Grüßen"),
        Shortcut(trigger: "lg", expansion: "Liebe Grüße"),
        Shortcut(trigger: "vlt", expansion: "vielleicht"),
        Shortcut(trigger: "bg", expansion: "Bis gleich!"),
    ]

    init(store: ShortcutStore = .standard) {
        self.store = store
        reload()
    }

    func reload() {
        store.reloadIfChanged()
        shortcuts = store.all
    }

    /// Suggestions whose trigger is still free.
    var openSuggestions: [Shortcut] {
        Self.suggestions.filter { store.shortcut(for: $0.trigger) == nil }
    }

    /// Another shortcut that already uses this trigger.
    func conflict(with shortcut: Shortcut) -> Shortcut? {
        store.shortcut(for: shortcut.trigger).flatMap { $0.id == shortcut.id ? nil : $0 }
    }

    func save(_ shortcut: Shortcut) {
        store.save(shortcut)
        reload()
    }

    func remove(_ shortcut: Shortcut) {
        store.remove(id: shortcut.id)
        reload()
    }

    static var sample: ShortcutList {
        let store = ShortcutStore(fileURL: nil)
        for shortcut in suggestions.prefix(3) { store.save(shortcut) }
        store.save(Shortcut(trigger: "adr", expansion: "Lindenstraße 12, 50674 Köln"))
        return ShortcutList(store: store)
    }
}
