import UIKit
import ImageIO
import UniformTypeIdentifiers
import UmlautServices

/// Feeds the system pasteboard into the `ClipboardHistory`.
///
/// Reading a clip shows the system's "pasted from …" banner, may ask for permission and may wait
/// for the app or the device it was copied on. So it happens once per change count and on a queue
/// of its own, where even asking for the count is: that is a call to another process. The count of
/// the last captured clip lives in the shared settings, so the app and the keyboard extension never
/// read the same clip twice.
/// What looks like a password or a code is not stored; see `ClipboardFilter`.
@MainActor
final class ClipboardMonitor {
    let history: ClipboardHistory
    private let settings: KeyboardSettings
    private let pasteboard: UIPasteboard
    /// One for all monitors of the process: one clip at a time.
    static let queue = DispatchQueue(label: "de.codext.umlaut.clipboard", qos: .userInitiated, autoreleaseFrequency: .workItem)

    /// Longest side of the stored copy of an image; more would not fit the extension's memory
    /// budget when several are shown, and pasting it back at this size is plenty for chats.
    nonisolated static let storedImageMaxPixels = 1280
    nonisolated static let thumbnailMaxPixels = 200

    init(history: ClipboardHistory, settings: KeyboardSettings, pasteboard: UIPasteboard = .general) {
        self.history = history
        self.settings = settings
        self.pasteboard = pasteboard
    }

    /// Brings the history up to date (call when the keyboard or the app appears and before showing
    /// it): what the other process stored, without the expired items, and then, when `capturing`, a
    /// new clip. Without a history, what is left of it goes. `done` is called after each step that
    /// may have changed something.
    func refresh(capturing: Bool = true, then done: @escaping @MainActor () -> Void = {}) {
        Self.queue.async { [history, settings] in
            if settings.clipboardHistory {
                history.reloadIfChanged()
                history.prune(retention: settings.clipboardRetention)
            } else {
                history.removeAll()
            }
            Task { @MainActor in done() }
        }
        if capturing { captureIfChanged(then: done) }
    }

    /// The current clip is none of our business, now or later.
    func skip() {
        Self.queue.async { [settings, pasteboard] in settings.clipboardChangeCount = pasteboard.changeCount }
    }

    /// Captures the current clip if there is a new one; `done` is called once it is in the history.
    func captureIfChanged(then done: @escaping @MainActor () -> Void = {}) {
        guard settings.clipboardHistory else { return }
        Self.queue.async { [history, settings, pasteboard] in
            let count = pasteboard.changeCount
            guard settings.clipboardHistory, count != settings.clipboardChangeCount else { return }
            // Not while the phone is locked: it is still a new clip afterwards.
            guard history.canChange else { return }
            // Claim the clip before reading it: a read that fails, or that ends the process, must
            // not be tried again and again.
            settings.clipboardChangeCount = count
            guard Self.capture(pasteboard, into: history) != nil else { return }
            Task { @MainActor in done() }
        }
    }

    /// Reads the pasteboard and stores what it holds. Text wins over images when a clip carries
    /// both (a copied web selection comes with its rendering).
    private nonisolated static func capture(_ pasteboard: UIPasteboard, into history: ClipboardHistory) -> ClipboardItem? {
        guard !ClipboardFilter.isConcealed(pasteboard.types(forItemSet: nil)?.flatMap(\.self) ?? []) else { return nil }
        if pasteboard.hasStrings, let s = pasteboard.string, ClipboardHistory.isStorable(s) {
            return ClipboardFilter.looksLikeSecret(s) ? nil : history.addText(s)
        }
        if pasteboard.hasImages, let data = imageData(pasteboard) {
            return storeImage(data, in: history)
        }
        if pasteboard.hasURLs, let url = pasteboard.url, !ClipboardFilter.looksLikeSecret(url.absoluteString) {
            return history.addText(url.absoluteString)
        }
        return nil
    }

    /// The raw bytes of the clip's image in the first image type it offers, never a full-size `UIImage`.
    private nonisolated static func imageData(_ pasteboard: UIPasteboard) -> Data? {
        for identifier in pasteboard.types {
            guard let type = UTType(identifier), type.conforms(to: .image),
                  let data = pasteboard.data(forPasteboardType: identifier), !data.isEmpty else { continue }
            return data
        }
        return nil
    }

    private nonisolated static func storeImage(_ data: Data, in history: ClipboardHistory) -> ClipboardItem? {
        // The preview is made from the small copy, so the picture itself is only read once.
        guard let scaled = downscale(data, maxPixels: storedImageMaxPixels),
              let thumb = downscale(scaled.data, maxPixels: thumbnailMaxPixels, forceJPEG: true) else { return nil }
        return history.addImage(data: scaled.data, thumbnail: thumb.data, fileExtension: scaled.fileExtension,
                                width: scaled.width, height: scaled.height, hash: ClipboardHistory.hash(of: data))
    }

    /// Puts an item back on the pasteboard (the user pastes it with the system's Paste command;
    /// a keyboard can only *type* text, not insert images). The new change count is recorded
    /// so the item is not captured again as a fresh clip.
    func copyToPasteboard(_ item: ClipboardItem) {
        Self.queue.async { [history, settings, pasteboard] in
            switch item.kind {
            case .text:
                pasteboard.string = item.text
            case .image:
                guard let data = history.imageData(for: item) else { return }
                let isPNG = item.imageFile?.hasSuffix(".png") ?? false
                pasteboard.setData(data, forPasteboardType: (isPNG ? UTType.png : UTType.jpeg).identifier)
            }
            settings.clipboardChangeCount = pasteboard.changeCount
        }
    }

    // MARK: Images

    struct ScaledImage {
        let data: Data
        let fileExtension: String
        let width: Int
        let height: Int
    }

    /// Re-encodes `data` with its longest side at most `maxPixels`, via ImageIO's thumbnail path
    /// so a 12-megapixel photo never gets decoded in full. Images with transparency stay PNG,
    /// everything else becomes JPEG.
    nonisolated static func downscale(_ data: Data, maxPixels: Int, forceJPEG: Bool = false) -> ScaledImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return nil }
        let hasAlpha: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: hasAlpha = false
        default: hasAlpha = true
        }
        let png = hasAlpha && !forceJPEG
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else { return nil }
        let properties = png ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return ScaledImage(data: out as Data, fileExtension: png ? "png" : "jpg", width: image.width, height: image.height)
    }
}
