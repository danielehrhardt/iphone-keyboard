import UIKit

/// What the app needs from the keyboard it shows inside its own text views. This file is the only
/// place where the app knows how that keyboard is made.
protocol InAppKeyboardView: UIView {
    /// The text view's selection moved.
    func selectionChanged()
    /// Theme, layout or another setting changed.
    func settingsChanged()
}

@MainActor
enum InAppKeyboard {
    /// The real Umlaut keyboard as an input view, working before it is enabled in the settings.
    /// With `learns` off it knows what it has learned, but nothing is added.
    static func make(for textView: UITextView, learns: Bool) -> any InAppKeyboardView { UmlautInputView(textView, learns: learns) }
}

private final class UmlautInputView: DemoKeyboardView, InAppKeyboardView {
    private let coordinator: KeyboardCoordinator
    private weak var textView: UITextView?

    init(_ textView: UITextView, learns: Bool) {
        self.textView = textView
        let screen = textView.window?.windowScene?.screen ?? .main
        coordinator = KeyboardCoordinator(document: TextViewDocument(textView), traits: textView.traitCollection, screenSize: screen.bounds.size,
                                          learns: learns)
        super.init(keyboard: coordinator.view)
        coordinator.onDismiss = { [weak textView] in textView?.resignFirstResponder() }
        // The way the extension takes; `RootView` answers it.
        coordinator.onOpenSettings = { UIApplication.shared.open(AppURL.settings) }
        onEnvironmentChange = { [weak self] traits, screen in self?.coordinator.updateEnvironment(traits: traits, screenSize: screen) }
        coordinator.follow(textView)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return coordinator.disappear() }
        coordinator.appear()
        coordinator.didAppear()
    }

    func selectionChanged() {
        guard let textView else { return }
        coordinator.hostChanged(field: textView)
    }

    func settingsChanged() {
        coordinator.applySettings()
        updateEnvironment()
    }
}
