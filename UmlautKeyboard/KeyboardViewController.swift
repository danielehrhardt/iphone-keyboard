import UIKit
import UmlautInput
import UmlautLayout
import UmlautServices
import os.log

/// The extension's entry point: puts the keyboard into the system's input view, connects it to the
/// text field and keeps its height right.
final class KeyboardViewController: UIInputViewController {
    private static let log = Logger(subsystem: "de.codext.umlaut.keyboard", category: "extension")
    private let settings = KeyboardSettings.shared
    private lazy var keyboard = KeyboardCoordinator(document: ProxyDocument(self), traits: traitCollection, screenSize: screenSize, settings: settings)
    private var height: NSLayoutConstraint?

    // MARK: Life cycle

    override func viewDidLoad() {
        super.viewDidLoad()
        let start = CACurrentMediaTime()
        // The system draws its keyboard material behind us. Not quite transparent: touches on clear
        // pixels, i.e. between the keys, never reach an extension.
        view.backgroundColor = UIColor(white: 0.5, alpha: 0.01)
        keyboard.watchesPasteboard = true
        keyboard.onGlobe = { [weak self] source, event in
            if let event { self?.handleInputModeList(from: source, with: event) } else { self?.advanceToNextInputMode() }
        }
        keyboard.onDismiss = { [weak self] in self?.dismissKeyboard() }
        keyboard.onOpenSettings = { [weak self] in self?.openApp(AppURL.settings) }
        let content = keyboard.view
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        // The system only asks an input view for its height when something in it is laid out by constraints.
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.topAnchor), content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor), content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        inputView?.allowsSelfSizing = true
        // Unfolding an iPhone Duo moves the keyboard to the other display.
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self,
                                 UITraitAccessibilityContrast.self]) { (self: Self, _: UITraitCollection) in self.updateHeight() }
        loadSupplementaryWords()
        Self.log.notice("loaded in \((CACurrentMediaTime() - start) * 1000, format: .fixed(precision: 1)) ms")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keyboard.hasFullAccess = hasFullAccess
        // Tells the app that the keyboard runs; without full access this write goes nowhere.
        if hasFullAccess { settings.keyboardSeenAt = .now }
        followField()
        keyboard.appear()
        updateHeight()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Only reliable once the view is in the hierarchy.
        keyboard.needsGlobeKey = needsInputModeSwitchKey
        stopDelayingTouches()
        updateHeight()
        keyboard.didAppear()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keyboard.disappear()
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        keyboard.needsGlobeKey = needsInputModeSwitchKey
        matchInterfaceStyle()
        keyboard.hostChanged(field: textDocumentProxy)
    }

    private func followField() {
        keyboard.needsGlobeKey = needsInputModeSwitchKey
        matchInterfaceStyle()
        keyboard.follow(textDocumentProxy)
    }

    /// Everything of the system inside the keyboard follows the theme chosen in the app and the field.
    private func matchInterfaceStyle() {
        let style = KeyboardTheme.interfaceStyle(for: settings, appearance: textDocumentProxy.keyboardAppearance)
        if view.overrideUserInterfaceStyle != style { view.overrideUserInterfaceStyle = style }
    }

    private func loadSupplementaryWords() {
        // Answers on a queue of its own.
        requestSupplementaryLexicon { @Sendable [weak self] lexicon in
            Task { @MainActor in
                var names: [String] = [], replacements: [String: String] = [:]
                for entry in lexicon.entries {
                    if entry.userInput.lowercased() == entry.documentText.lowercased() { names.append(entry.documentText) }
                    else { replacements[entry.userInput.lowercased()] = entry.documentText }
                }
                self?.keyboard.use(names: names, replacements: replacements)
            }
        }
    }

    // MARK: Touches

    /// The keyboard's window carries the system's edge gestures, and they hold back touches near
    /// the edges until an edge swipe is ruled out: q, a, p, l, shift, backspace and the bottom row
    /// would react late and, with the other thumb already down, out of order. The gestures keep
    /// working; they just no longer delay the keys.
    private func stopDelayingTouches() {
        var ancestor = view.superview
        while let view = ancestor {
            for recognizer in view.gestureRecognizers ?? [] {
                recognizer.delaysTouchesBegan = false
                recognizer.delaysTouchesEnded = false
            }
            ancestor = view.superview
        }
    }

    // MARK: Height

    private var screenSize: CGSize { (viewIfLoaded?.window?.windowScene?.screen ?? UIScreen.main).bounds.size }

    override func viewWillTransition(to size: CGSize, with transition: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: transition)
        keyboard.view.cancelTouches()
        transition.animate { _ in self.updateHeight(width: size.width) } completion: { _ in
            // Unfolding ends on another screen; size it for the one it is on now.
            self.updateHeight()
        }
    }

    /// The strip below the keys (home indicator) is only known once the view is on screen.
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateHeight()
    }

    /// During a rotation `width` is the keyboard's new one and tells the orientation to come.
    private func updateHeight(width: CGFloat? = nil) {
        var screen = screenSize
        let short = min(screen.width, screen.height), long = max(screen.width, screen.height)
        if width == short { screen = CGSize(width: short, height: long) }
        if width == long { screen = CGSize(width: long, height: short) }
        let total = keyboard.updateEnvironment(traits: traitCollection, screenSize: screen) + view.safeAreaInsets.bottom
        if let height {
            if height.constant != total { height.constant = total }
        } else {
            let new = view.heightAnchor.constraint(equalToConstant: total)
            new.priority = UILayoutPriority(999)
            new.isActive = true
            height = new
        }
    }

    // MARK: Opening the app

    /// `UIApplication` is off limits in an extension, but it still sits at the end of the responder
    /// chain, and calling `open(_:options:completionHandler:)` there hands the user over to the app.
    private func openApp(_ url: URL) {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector), let method = class_getInstanceMethod(type(of: current), selector) {
                typealias Open = @convention(c) (AnyObject, Selector, URL, NSDictionary, AnyObject?) -> Void
                unsafeBitCast(method_getImplementation(method), to: Open.self)(current, selector, url, [:], nil)
                return
            }
            responder = current.next
        }
        Self.log.error("no responder opens the app")
    }
}
