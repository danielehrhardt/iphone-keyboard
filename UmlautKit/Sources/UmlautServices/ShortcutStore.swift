import Foundation
import os
import UmlautLayout

/// A text shortcut: typing `trigger` as a word puts `expansion` into the text.
public struct Shortcut: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var trigger: String
    public var expansion: String

    public init(id: UUID = UUID(), trigger: String, expansion: String) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
    }
}

/// The user's text shortcuts, a JSON file in the app group: the app edits them, the keyboard looks
/// up every finished word. Safe to use from any thread; a lookup is one dictionary access.
public final class ShortcutStore: Sendable {

    private struct State {
        var shortcuts: [Shortcut] = []
        /// Position in `shortcuts` by lowercased trigger.
        var index: [String: Int] = [:]
        var modificationDate: Date?

        mutating func set(_ shortcuts: [Shortcut]) {
            self.shortcuts = shortcuts
            index = Dictionary(shortcuts.enumerated().map { ($1.trigger.lowercased(), $0) }, uniquingKeysWith: { _, last in last })
        }
    }

    /// The store shared between the app and the keyboard extension; each process has one.
    public static let standard = ShortcutStore(
        fileURL: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
            .appendingPathComponent("shortcuts.json"))

    private let fileURL: URL?
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// nil keeps the shortcuts in memory only.
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        reloadIfChanged()
    }

    // MARK: Queries

    /// Every shortcut, sorted by trigger.
    public var all: [Shortcut] {
        state.withLock { $0.shortcuts }
            .sorted { $0.trigger.localizedStandardCompare($1.trigger) == .orderedAscending }
    }

    /// What to put in place of `typed`, or nil when it is no shortcut. The case of the trigger does
    /// not matter. A capital typed at the start (often the keyboard's own, at the beginning of a
    /// sentence) carries over to the expansion; with `capsLock` all of it is in capitals.
    public func expansion(for typed: String, capsLock: Bool = false) -> String? {
        guard !typed.isEmpty else { return nil }
        let found = state.withLock { state in state.index[typed.lowercased()].map { state.shortcuts[$0] } }
        guard let shortcut = found else { return nil }
        if capsLock { return shortcut.expansion.uppercased() }
        guard let first = typed.first, first.isUppercase, shortcut.trigger.first?.isUppercase != true else { return shortcut.expansion }
        return Self.capitalised(shortcut.expansion)
    }

    /// The shortcut that already uses `trigger`, for the editor.
    public func shortcut(for trigger: String) -> Shortcut? {
        let key = Self.normalised(trigger).lowercased()
        return state.withLock { state in state.index[key].map { state.shortcuts[$0] } }
    }

    // MARK: Changes

    /// Adds a shortcut or replaces the one with the same id. Another one with the same trigger
    /// goes: the last word on a trigger wins. Returns false when either half is empty or the
    /// trigger contains a space, which could never be typed as one word.
    @discardableResult
    public func save(_ shortcut: Shortcut) -> Bool {
        let shortcut = Shortcut(id: shortcut.id, trigger: Self.normalised(shortcut.trigger),
                                expansion: shortcut.expansion.trimmingCharacters(in: .whitespacesAndNewlines))
        guard Self.isValid(trigger: shortcut.trigger), !shortcut.expansion.isEmpty else { return false }
        update { all in
            all.removeAll { $0.id != shortcut.id && $0.trigger.lowercased() == shortcut.trigger.lowercased() }
            if let i = all.firstIndex(where: { $0.id == shortcut.id }) { all[i] = shortcut } else { all.append(shortcut) }
        }
        return true
    }

    public func remove(id: Shortcut.ID) {
        update { $0.removeAll { $0.id == id } }
    }

    public func removeAll() {
        update { $0 = [] }
    }

    public static func isValid(trigger: String) -> Bool {
        let trigger = normalised(trigger)
        return !trigger.isEmpty && !trigger.contains(where: \.isWhitespace)
    }

    // MARK: Case

    private static func normalised(_ trigger: String) -> String {
        trigger.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Capital first letter, except where one would break the first word: `max@post.de`,
    /// `umlaut.app/hilfe`, `iPhone`.
    static func capitalised(_ text: String) -> String {
        guard let first = text.first, first.isLowercase, let word = text.split(whereSeparator: \.isWhitespace).first else { return text }
        let isAddress = word.dropLast().contains { ".@/:_".contains($0) || $0.isNumber }
        guard !isAddress, !word.dropFirst().contains(where: \.isUppercase) else { return text }
        return first.uppercased() + text.dropFirst()
    }

    // MARK: Persistence

    /// Picks up what the other process (app or keyboard) saved since the last read.
    public func reloadIfChanged() {
        guard let fileURL else { return }
        let current = Self.modificationDate(of: fileURL)
        state.withLock { state in
            guard let current, current != state.modificationDate else { return }
            guard let data = try? Data(contentsOf: fileURL),
                  let shortcuts = try? JSONDecoder().decode([Shortcut].self, from: data) else { return }
            state.set(shortcuts)
            state.modificationDate = current
        }
    }

    private func update(_ change: @Sendable (inout [Shortcut]) -> Void) {
        reloadIfChanged()
        state.withLock { state in
            var shortcuts = state.shortcuts
            change(&shortcuts)
            state.set(shortcuts)
            guard let fileURL, let data = try? JSONEncoder().encode(shortcuts) else { return }
            try? data.write(to: fileURL, options: .atomic)
            state.modificationDate = Self.modificationDate(of: fileURL)
        }
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
