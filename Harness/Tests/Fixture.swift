import UIKit
import UmlautInput
import UmlautLayout
import UmlautServices
import XCTest
@testable import Harness

final class FakeTouch: UITouch {
    var point: CGPoint = .zero
    override func location(in view: UIView?) -> CGPoint { point }
    override var timestamp: TimeInterval { CACurrentMediaTime() }
}

/// A keyboard in a window, sized the way the extension sizes it: keys, strip and the home
/// indicator's inset.
@MainActor
final class Fixture: KeyboardViewDelegate, EmojiPanelDelegate {
    let view: KeyboardView
    let window: UIWindow
    let metrics: KeyboardMetrics
    let settings: KeyboardSettings
    let bottomInset: CGFloat
    var events: [KeyEvent] = []
    var picked: [String] = []
    var buttons: [StripView.Button] = []
    var emoji: [String] = []
    var layouts: [KeyboardGeometry] = []

    private final class Controller: UIViewController {
        init(_ view: UIView, bottom: CGFloat) {
            super.init(nibName: nil, bundle: nil)
            self.view.addSubview(view)
            additionalSafeAreaInsets.bottom = bottom
        }
        required init?(coder: NSCoder) { fatalError() }
    }

    init(width: CGFloat = 390, screen: CGSize? = nil, traits: UITraitCollection = UITraitCollection(userInterfaceIdiom: .phone),
         bottomInset: CGFloat = 34, layout: KeyboardLayout = GermanLayouts.letters(options: LayoutOptions(needsGlobeKey: false)),
         configure: (KeyboardSettings) -> Void = { _ in }) {
        settings = KeyboardSettings(defaults: UserDefaults(suiteName: "harness-tests-\(UUID())")!)
        settings.sound = false
        configure(settings)
        let screen = screen ?? CGSize(width: width, height: 844)
        metrics = KeyboardMetrics(traits: traits, screenSize: screen, settings: settings)
        self.bottomInset = bottomInset
        view = KeyboardView(theme: .current(traits: traits, settings: settings), feedback: Feedback(settings: settings), metrics: metrics, layout: layout)
        window = UIWindow(windowScene: UIApplication.shared.connectedScenes.first as! UIWindowScene)
        window.frame = CGRect(x: 0, y: 0, width: screen.width, height: metrics.contentHeight + bottomInset)
        view.delegate = self
        view.emojiDelegate = self
        let controller = Controller(view, bottom: 0)
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        controller.additionalSafeAreaInsets.bottom = max(0, bottomInset - controller.view.safeAreaInsets.bottom)
        controller.additionalSafeAreaInsets.top = -controller.view.safeAreaInsets.top
        controller.additionalSafeAreaInsets.left = -controller.view.safeAreaInsets.left
        controller.additionalSafeAreaInsets.right = -controller.view.safeAreaInsets.right
        view.frame = CGRect(x: 0, y: 0, width: screen.width, height: metrics.contentHeight + bottomInset)
        window.layoutIfNeeded()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func keyboardView(_ view: KeyboardView, didProduce event: KeyEvent) { events.append(event) }
    func keyboardView(_ view: KeyboardView, didPick item: StripItem) { picked.append(item.text) }
    func keyboardView(_ view: KeyboardView, didTap button: StripView.Button) { buttons.append(button) }
    func keyboardView(_ view: KeyboardView, globeTouch event: UIEvent?, from source: UIView) {}
    func keyboardView(_ view: KeyboardView, didLayOut geometry: KeyboardGeometry) { layouts.append(geometry) }
    func emojiPanel(_ panel: EmojiPanelView, didPick emoji: String) { self.emoji.append(emoji) }
    func emojiPanelDidTapBackspace(_ panel: EmojiPanelView) { emoji.append("⌫") }
    func emojiPanelDidTapLetters(_ panel: EmojiPanelView) { view.panel = nil }

    var taps: [String] { events.compactMap { if case .tap(let key, _) = $0 { return key.id } else { return nil } } }
    var stripHeight: CGFloat { metrics.stripHeight }

    func frame(_ id: String) -> KeyFrame { view.geometry!.keyFrames.first { $0.key.id == id }! }

    func touch(_ point: CGPoint) -> FakeTouch {
        let touch = FakeTouch()
        touch.point = view.convert(point, to: view.surface)
        return touch
    }

    /// Taps where the hit test says the touch goes.
    @discardableResult
    func tap(at point: CGPoint, file: StaticString = #filePath, line: UInt = #line) -> UIView? {
        let hit = view.hitTest(point, with: nil)
        if hit === view.surface {
            let touch = touch(point)
            view.surface.touchesBegan([touch], with: nil)
            view.surface.touchesEnded([touch], with: nil)
        } else {
            (hit as? UIControl)?.sendActions(for: [.touchDown])
            (hit as? UIControl)?.sendActions(for: [.touchUpInside])
        }
        return hit
    }

    func tap(_ id: String) {
        let center = frame(id).center
        tap(at: view.convert(center, from: view.surface))
    }
}
