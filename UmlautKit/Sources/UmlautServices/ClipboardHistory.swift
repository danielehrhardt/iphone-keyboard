import Foundation
import UmlautLayout

/// How long copied items stay in the clipboard history.
public enum ClipboardRetention: String, CaseIterable, Sendable, Identifiable {
    case hour, day, week, month, forever
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hour: return "1 Stunde"
        case .day: return "1 Tag"
        case .week: return "1 Woche"
        case .month: return "30 Tage"
        case .forever: return "Unbegrenzt"
        }
    }

    /// Seconds an item is kept, or nil for no time limit.
    public var duration: TimeInterval? {
        switch self {
        case .hour: return 3_600
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        case .forever: return nil
        }
    }
}

/// One entry of the clipboard history: a piece of text or an image.
public struct ClipboardItem: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case text, image }

    public let id: UUID
    public let kind: Kind
    /// The copied text (`kind == .text`).
    public let text: String?
    /// File names inside the history's image directory (`kind == .image`): the stored copy of
    /// the image and a small preview of it.
    public let imageFile: String?
    public let thumbnailFile: String?
    /// Pixel size of the stored image.
    public let imageWidth: Int?
    public let imageHeight: Int?
    /// When the item was (last) copied; the same content copied again moves to the top.
    public var createdAt: Date
    /// Identifies the content so a repeated copy does not add a duplicate.
    public let contentHash: String

    public init(id: UUID = UUID(), kind: Kind, text: String? = nil, imageFile: String? = nil, thumbnailFile: String? = nil,
                imageWidth: Int? = nil, imageHeight: Int? = nil, createdAt: Date, contentHash: String) {
        self.id = id
        self.kind = kind
        self.text = text
        self.imageFile = imageFile
        self.thumbnailFile = thumbnailFile
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.createdAt = createdAt
        self.contentHash = contentHash
    }

    /// One-line preview for lists: the text with runs of whitespace collapsed, or a label for images.
    public var preview: String {
        switch kind {
        case .text:
            let collapsed = (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return collapsed.isEmpty ? "(leer)" : collapsed
        case .image:
            if let w = imageWidth, let h = imageHeight { return "Bild · \(w) × \(h)" }
            return "Bild"
        }
    }
}

/// Copied text and images, newest first, persisted as JSON plus image files in the shared
/// app-group container so the keyboard extension and the app see the same history. Items
/// older than the retention period are dropped on load and on every `prune`.
///
/// Thread-safe. Writes go to disk right away: the history changes rarely, and the extension may be
/// suspended or killed at any time. So every file is written whole or not at all, an image before
/// the list that mentions it, and deleted after it is off the list.
///
/// The files are not in any backup and can't be read while the phone is locked. Changes come to
/// nothing then.
public final class ClipboardHistory: @unchecked Sendable {

    private struct Store: Codable {
        var items: [ClipboardItem] = []
    }

    /// Upper bound on entries; the oldest go first.
    public var maxItems = 100
    /// Images cost disk space and memory when shown; only this many are kept.
    public var maxImageItems = 20
    /// Text longer than this is cut when captured.
    public static let maxTextLength = 20_000

    private let directory: URL?
    private var store = Store()
    /// Held for a moment to read or change `store`.
    private let lock = NSLock()
    /// Held while the list and its file change together; never taken while `lock` is held.
    private let fileLock = NSLock()
    private var loadedModificationDate: Date?

    /// `directory` holds `index.json` and an `images` folder; nil keeps the history in memory only.
    /// Without `loadsNow` it is empty until the first `reloadIfChanged`.
    public init(directory: URL?, loadsNow: Bool = true) {
        self.directory = directory
        if loadsNow { reloadIfChanged() }
    }

    /// The history shared between the app and the keyboard extension, not loaded yet.
    public static func shared(appGroup: String) -> ClipboardHistory {
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        return ClipboardHistory(directory: container?.appendingPathComponent("clipboard", isDirectory: true), loadsNow: false)
    }

    private var indexURL: URL? { directory?.appendingPathComponent("index.json") }
    private var imagesURL: URL? { directory?.appendingPathComponent("images", isDirectory: true) }

    // MARK: Queries

    /// Every item, newest first.
    public var items: [ClipboardItem] {
        lock.lock(); defer { lock.unlock() }
        return store.items
    }

    public var isEmpty: Bool {
        lock.lock(); defer { lock.unlock() }
        return store.items.isEmpty
    }

    public func item(id: UUID) -> ClipboardItem? {
        lock.lock(); defer { lock.unlock() }
        return store.items.first { $0.id == id }
    }

    /// The stored image bytes of an image item.
    public func imageData(for item: ClipboardItem) -> Data? {
        guard let imagesURL, let file = item.imageFile else { return nil }
        return try? Data(contentsOf: imagesURL.appendingPathComponent(file))
    }

    /// The preview bytes of an image item (falls back to the full image).
    public func thumbnailData(for item: ClipboardItem) -> Data? {
        guard let imagesURL, let file = item.thumbnailFile ?? item.imageFile else { return nil }
        return try? Data(contentsOf: imagesURL.appendingPathComponent(file))
    }

    /// Whether `text` would be stored as a new item (empty and whitespace-only text is ignored).
    public static func isStorable(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Changes

    /// Whether changes can be saved at the moment: not on a locked phone.
    public var canChange: Bool { change { _ in } != nil }

    /// Adds copied text at the top. The same text copied again just moves to the top with a fresh
    /// date. Returns the item, or nil when the text is blank or can't be saved now.
    @discardableResult
    public func addText(_ text: String, at date: Date = Date()) -> ClipboardItem? {
        guard Self.isStorable(text) else { return nil }
        let stored = text.count > Self.maxTextLength ? String(text.prefix(Self.maxTextLength)) : text
        let hash = Self.hash(of: Data(stored.utf8), prefix: "t")
        if let known = moveToTop(hash, date) { return known }
        let item = ClipboardItem(kind: .text, text: stored, createdAt: date, contentHash: hash)
        return insert(item) ? item : nil
    }

    private func insert(_ item: ClipboardItem) -> Bool {
        let dropped = change { store in
            store.items.insert(item, at: 0)
            return trim(&store)
        }
        dropped?.forEach(deleteFiles)
        return dropped != nil
    }

    private func moveToTop(_ hash: String, _ date: Date) -> ClipboardItem? {
        guard locked({ $0.items.contains { $0.contentHash == hash } }) else { return nil }
        return change { store in
            guard let i = store.items.firstIndex(where: { $0.contentHash == hash }) else { return nil }
            var item = store.items.remove(at: i)
            item.createdAt = date
            store.items.insert(item, at: 0)
            return item
        } ?? nil
    }

    /// Adds a copied image: `data` is the (already downscaled) image to hand back on reuse,
    /// `thumbnail` a small preview of it, both in the format named by `fileExtension`
    /// (`"jpg"`/`"png"`). `hash` identifies the source image so a repeated copy is recognised.
    /// Returns the item, or nil when the files could not be written.
    @discardableResult
    public func addImage(data: Data, thumbnail: Data, fileExtension: String, width: Int, height: Int,
                         hash sourceHash: String, at date: Date = Date()) -> ClipboardItem? {
        let hash = "i" + sourceHash
        if let known = moveToTop(hash, date) { return known }
        let id = UUID()
        let imageFile = "\(id.uuidString).\(fileExtension)"
        let thumbFile = "\(id.uuidString)-thumb.\(fileExtension)"
        if let imagesURL {
            do {
                try makeFolder()
                try data.write(to: imagesURL.appendingPathComponent(imageFile), options: Self.writing)
                try thumbnail.write(to: imagesURL.appendingPathComponent(thumbFile), options: Self.writing)
            } catch {
                return nil
            }
        }
        let item = ClipboardItem(id: id, kind: .image, imageFile: imageFile, thumbnailFile: thumbFile,
                                 imageWidth: width, imageHeight: height, createdAt: date, contentHash: hash)
        guard insert(item) else { deleteFiles(of: item); return nil }
        return item
    }

    public func remove(id: UUID) { drop { $0.id == id } }

    /// Leaves no file behind; possible on a locked phone, too.
    public func removeAll() {
        fileLock.lock(); defer { fileLock.unlock() }
        if let directory { try? FileManager.default.removeItem(at: directory) }
        lock.lock()
        store = Store()
        loadedModificationDate = nil
        lock.unlock()
    }

    /// Drops items older than the retention period. Returns how many went.
    @discardableResult
    public func prune(retention: ClipboardRetention, now: Date = Date()) -> Int {
        protectOldFiles()
        removeStrayFiles(now: now)
        guard let duration = retention.duration else { return 0 }
        let cutoff = now.addingTimeInterval(-duration)
        guard locked({ $0.items.contains { $0.createdAt < cutoff } }) else { return 0 }
        return drop { $0.createdAt < cutoff }
    }

    /// Images of a process that ended before they were on the list. A young one may be on its way there.
    private func removeStrayFiles(now: Date) {
        fileLock.lock(); defer { fileLock.unlock() }
        // Only the list as it is on disk tells which files belong to nobody.
        guard let imagesURL, let indexURL, Self.modificationDate(of: indexURL) == locked({ _ in loadedModificationDate }) else { return }
        let known = Set(locked { $0.items.flatMap { [$0.imageFile, $0.thumbnailFile] } })
        let files = try? FileManager.default.contentsOfDirectory(at: imagesURL, includingPropertiesForKeys: [.contentModificationDateKey])
        for file in files ?? [] where !known.contains(file.lastPathComponent) {
            guard let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(written) > 3_600 else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    @discardableResult
    private func drop(where isDropped: (ClipboardItem) -> Bool) -> Int {
        let dropped = change { store in
            defer { store.items.removeAll(where: isDropped) }
            return store.items.filter(isDropped)
        }
        dropped?.forEach(deleteFiles)
        return dropped?.count ?? 0
    }

    private func locked<T>(_ body: (Store) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(store)
    }

    /// Changes the list and saves it before anyone else changes it. nil: it can't be read or
    /// written now, and nothing has changed.
    private func change<T>(_ body: (inout Store) -> T) -> T? {
        fileLock.lock(); defer { fileLock.unlock() }
        guard load() else { return nil }
        var new = locked { $0 }
        let result = body(&new)
        guard save(new) else { return nil }
        lock.lock()
        store = new
        loadedModificationDate = indexURL.flatMap(Self.modificationDate)
        lock.unlock()
        return result
    }

    /// Enforces `maxItems` and `maxImageItems`, oldest first; returns what had to go.
    private func trim(_ store: inout Store) -> [ClipboardItem] {
        var images = 0
        var kept: [ClipboardItem] = []
        var dropped: [ClipboardItem] = []
        for item in store.items {
            if item.kind == .image {
                images += 1
                if images > maxImageItems { dropped.append(item); continue }
            }
            if kept.count >= maxItems { dropped.append(item); continue }
            kept.append(item)
        }
        store.items = kept
        return dropped
    }

    private func deleteFiles(of item: ClipboardItem) {
        guard let imagesURL else { return }
        for file in [item.imageFile, item.thumbnailFile].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: imagesURL.appendingPathComponent(file))
        }
    }

    // MARK: Hashing

    /// A short, stable content hash (FNV-1a 64 bit) – collisions only matter for de-duplication.
    public static func hash(of data: Data, prefix: String = "") -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in data {
            h ^= UInt64(byte)
            h = h &* 0x100000001b3
        }
        return prefix + String(h, radix: 16)
    }

    // MARK: Persistence

    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Picks up items the other process (app ↔ keyboard) added or removed meanwhile.
    public func reloadIfChanged() {
        fileLock.lock(); defer { fileLock.unlock() }
        load()
    }

    /// Caller holds `fileLock`. False when there is a list that can't be read now.
    @discardableResult
    private func load() -> Bool {
        guard let indexURL else { return true }
        let current = Self.modificationDate(of: indexURL)
        guard current != locked({ _ in loadedModificationDate }) else { return true }
        var fresh = Store()
        if current != nil {
            guard let data = try? Data(contentsOf: indexURL) else { return false }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            guard let stored = try? decoder.decode(Store.self, from: data) else { return true }
            fresh = stored
        }
        lock.lock()
        store = fresh
        loadedModificationDate = current
        lock.unlock()
        return true
    }

    /// Caller holds `fileLock`.
    private func save(_ store: Store) -> Bool {
        guard let indexURL else { return true }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        do {
            try makeFolder()
            try encoder.encode(store).write(to: indexURL, options: Self.writing)
            return true
        } catch {
            return false
        }
    }

    // MARK: Protection

    private static let writing: Data.WritingOptions = [.atomic, .completeFileProtection]

    private func makeFolder() throws {
        guard let directory, let imagesURL else { return }
        let isNew = !FileManager.default.fileExists(atPath: directory.path)
        try FileManager.default.createDirectory(at: imagesURL, withIntermediateDirectories: true)
        if isNew { try excludeFromBackup(directory) }
    }

    /// A backup would keep the clips for longer than the user wants.
    private func excludeFromBackup(_ directory: URL) throws {
        var directory = directory, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }

    /// Earlier versions kept keys, too, and had everything in the backups, which is how to tell
    /// their files.
    private func protectOldFiles() {
        guard let directory, let imagesURL, FileManager.default.fileExists(atPath: directory.path),
              // A new URL: they remember what they were asked.
              (try? URL(fileURLWithPath: directory.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) == false,
              change({ $0.items.removeAll { $0.text.map(ClipboardFilter.containsKey) ?? false } }) != nil else { return }
        do {
            for file in try FileManager.default.contentsOfDirectory(at: imagesURL, includingPropertiesForKeys: nil) {
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
            }
            try excludeFromBackup(directory)
        } catch {}
    }
}
