import SwiftUI

/// A text view that brings its own keyboard: Umlaut, or whatever the system shows.
struct KeyboardTextView: UIViewRepresentable {

    enum Keyboard: Equatable { case umlaut, system }

    @Binding var text: String
    @Binding var isFocused: Bool
    var keyboard: Keyboard = .umlaut
    var textStyle: UIFont.TextStyle = .title3
    var accessibilityLabel: String
    /// Changes whenever a setting changes that the keyboard has to pick up.
    var settingsRevision: Int
    /// Only typed text gets in: no paste, no dictation. Umlaut learns nothing from it.
    var onlyTyping = false
    /// Called instead of inserting a line break.
    var onReturn: (() -> Void)?

    func makeUIView(context: Context) -> TypingTextView {
        let view = TypingTextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = .yes      // Umlaut honours fields that turn it off
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.inlinePredictionType = .no
        view.keyboardAppearance = LaunchOptions.keyboardAppearance
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: TypingTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        // SwiftUI's size, not the system's: a screen may limit it.
        let size = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(context.environment.dynamicTypeSize))
        view.font = .preferredFont(forTextStyle: textStyle, compatibleWith: size)
        view.accessibilityLabel = accessibilityLabel
        view.onlyTyping = onlyTyping
        view.onReturn = onReturn
        view.returnKeyType = onReturn == nil ? .default : .done
        if view.text != text { view.text = text }
        coordinator.apply(keyboard, settingsRevision: settingsRevision, to: view)
        coordinator.applyFocus(isFocused, to: view)
    }

    static func dismantleUIView(_ view: TypingTextView, coordinator: Coordinator) {
        view.resignFirstResponder()
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: KeyboardTextView
        private var keyboard: Keyboard?
        private var settingsRevision: Int?
        private var umlaut: (any InAppKeyboardView)?

        init(_ parent: KeyboardTextView) { self.parent = parent }

        func apply(_ keyboard: Keyboard, settingsRevision: Int, to view: UITextView) {
            if keyboard != self.keyboard {
                self.keyboard = keyboard
                umlaut = keyboard == .umlaut ? InAppKeyboard.make(for: view, learns: !parent.onlyTyping) : nil
                // The iPad would leave an empty bar for its shortcuts above the keyboard.
                if umlaut != nil {
                    view.inputAssistantItem.leadingBarButtonGroups = []
                    view.inputAssistantItem.trailingBarButtonGroups = []
                }
                view.inputView = umlaut
                if view.isFirstResponder { view.reloadInputViews() }
            } else if settingsRevision != self.settingsRevision {
                umlaut?.settingsChanged()
            }
            self.settingsRevision = settingsRevision
        }

        func applyFocus(_ focused: Bool, to view: TypingTextView) {
            guard focused != view.isFirstResponder else { return }
            // Asking during a view update would change state inside it.
            Task { @MainActor in
                guard self.parent.isFocused == focused, focused != view.isFirstResponder else { return }
                if !focused {
                    view.resignFirstResponder()
                } else if view.window == nil {
                    view.focusesWhenVisible = true
                } else {
                    view.becomeFirstResponder()
                }
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n", let onReturn = parent.onReturn {
                onReturn()
                return false
            }
            guard parent.onlyTyping else { return true }
            return textView.textInputMode?.primaryLanguage != "dictation"
        }

        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
        func textViewDidChangeSelection(_ textView: UITextView) { umlaut?.selectionChanged() }
        func textViewDidBeginEditing(_ textView: UITextView) { if !parent.isFocused { parent.isFocused = true } }
        func textViewDidEndEditing(_ textView: UITextView) { if parent.isFocused { parent.isFocused = false } }
    }
}

final class TypingTextView: UITextView {
    var onlyTyping = false
    var onReturn: (() -> Void)?

    /// Focus asked for before the view was on screen.
    var focusesWhenVisible = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, focusesWhenVisible else { return }
        focusesWhenVisible = false
        becomeFirstResponder()
    }

    /// Umlaut types straight into the view, without asking the delegate.
    override func insertText(_ text: String) {
        if text == "\n", let onReturn { return onReturn() }
        // One touch writes a few words at most; more comes from the clipboard or the assistant.
        if onlyTyping, text.split(separator: " ").count > 4 { return }
        super.insertText(text)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if onlyTyping, action == #selector(paste(_:)) { return false }
        return super.canPerformAction(action, withSender: sender)
    }
}
