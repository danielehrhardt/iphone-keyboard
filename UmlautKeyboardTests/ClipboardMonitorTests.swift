import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Umlaut
import UmlautServices

extension ClipboardMonitor {
    /// Returns when everything asked for so far is done.
    static func settle() async { await withCheckedContinuation { done in queue.async { done.resume() } } }
}

@MainActor
struct ClipboardMonitorTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-\(UUID())", isDirectory: true)
    private let settings = KeyboardSettings(defaults: UserDefaults(suiteName: "monitor-tests-\(UUID())")!)
    private let pasteboard = UIPasteboard.withUniqueName()

    private func monitor() -> ClipboardMonitor {
        ClipboardMonitor(history: ClipboardHistory(directory: directory), settings: settings, pasteboard: pasteboard)
    }

    private func imageFiles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("images").path)) ?? []
    }

    /// Twelve megapixels, like a photo.
    private static let photo: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024), format: format).pngData { context in
            for i in 0..<400 {
                UIColor(hue: CGFloat(i) / 400, saturation: 0.8, brightness: 0.9, alpha: 1).setFill()
                context.fill(CGRect(x: (i * 811) % 4032, y: (i * 577) % 3024, width: 600, height: 500))
            }
        }
    }()

    @Test(.timeLimit(.minutes(2)))
    func aPhotoIsStoredOnceAndWithoutHoldingUpTheKeys() async {
        pasteboard.setData(Self.photo, forPasteboardType: UTType.png.identifier)
        let monitor = monitor()
        var arrivals = 0
        await withCheckedContinuation { stored in
            for _ in 0..<5 {
                monitor.captureIfChanged {
                    arrivals += 1
                    if arrivals == 1 { stored.resume() }
                }
            }
            #expect(monitor.history.isEmpty, "the caller did not wait for the photo")
        }
        #expect(settings.clipboardChangeCount == pasteboard.changeCount)
        let item = monitor.history.items.first
        #expect(item?.imageWidth == 1280 && item?.imageHeight == 960)
        monitor.captureIfChanged { arrivals += 1 }
        await refresh(monitor)
        #expect(arrivals == 1)
        #expect(monitor.history.items.count == 1)
        #expect(imageFiles().count == 2)
        #expect(ClipboardHistory(directory: directory).items.map(\.id) == monitor.history.items.map(\.id))
        let small = item.flatMap(monitor.history.thumbnailData).flatMap(UIImage.init(data:))
        #expect(small?.size.width == 200)
    }

    private func refresh(_ monitor: ClipboardMonitor, capturing: Bool = true) async {
        monitor.refresh(capturing: capturing)
        await ClipboardMonitor.settle()
    }

    @Test func secretsAreNotKept() async {
        let monitor = monitor()
        for secret in ["xK7zQpLmN", "482913", "sk-ant-api03-0123456789abcdefghij"] {
            pasteboard.string = secret
            await refresh(monitor)
            pasteboard.url = URL(string: "otpauth://totp/Umlaut?secret=JBSWY3DPEHPK3PXP")
            await refresh(monitor)
        }
        pasteboard.setItems([[UTType.utf8PlainText.identifier: "korrektes Pferd", "org.nspasteboard.ConcealedType": Data()]])
        await refresh(monitor)
        #expect(monitor.history.isEmpty)
        pasteboard.string = "https://example.com/a1b2c3d4"
        await refresh(monitor)
        #expect(monitor.history.items.map(\.text) == ["https://example.com/a1b2c3d4"])
    }

    /// The phone is locked.
    @Test func aClipThatCannotBeStoredIsTriedAgain() async throws {
        func allow(_ mode: Int) throws { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: directory.path) }
        let monitor = monitor()
        monitor.history.addText("vorher")
        try allow(0o500)
        defer { try? allow(0o700) }
        pasteboard.string = "Hallo"
        await refresh(monitor)
        #expect(monitor.history.items.map(\.text) == ["vorher"])
        try allow(0o700)
        await refresh(monitor)
        #expect(monitor.history.items.map(\.text) == ["Hallo", "vorher"])
        #expect(settings.clipboardChangeCount == pasteboard.changeCount)
    }

    @Test func switchingTheHistoryOffDeletesIt() async {
        pasteboard.string = "Hallo"
        let monitor = monitor()
        await refresh(monitor)
        #expect(monitor.history.items.count == 1)
        settings.clipboardHistory = false
        await refresh(monitor, capturing: false)
        #expect(monitor.history.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        pasteboard.string = "Welt"
        await refresh(monitor)
        #expect(monitor.history.isEmpty)
    }

    @Test func withoutBeingAskedOnlyTheOldGoes() async {
        let monitor = monitor()
        monitor.history.addText("alt", at: Date(timeIntervalSinceNow: -100_000))
        monitor.history.addText("neu")
        pasteboard.string = "Hallo"
        await refresh(monitor, capturing: false)
        #expect(monitor.history.items.map(\.text) == ["neu"])
        // What was on the clipboard in a password field is not picked up later.
        monitor.skip()
        await refresh(monitor)
        #expect(monitor.history.items.map(\.text) == ["neu"])
    }

    @Test func whatTheKeyboardCopiesItselfIsNoNewClip() async throws {
        let monitor = monitor()
        monitor.copyToPasteboard(try #require(monitor.history.addText("Hallo")))
        await refresh(monitor)
        #expect(pasteboard.string == "Hallo")
        #expect(settings.clipboardChangeCount == pasteboard.changeCount)
        #expect(monitor.history.items.map(\.text) == ["Hallo"])
    }
}
