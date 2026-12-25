import UIKit

/// Hosts the real keyboard inside the app as a text view's `inputView`. Compiled into the app only.
///
/// A `UIInputView` in keyboard style, so the system paints the same translucent material behind it
/// that the extension gets for free.
class DemoKeyboardView: UIInputView {
    private let keyboard: KeyboardView
    private var heightConstraint: NSLayoutConstraint!

    /// The display or the theme changed: update the keyboard's metrics and theme. Called before the
    /// view takes its new height.
    var onEnvironmentChange: ((UITraitCollection, CGSize) -> Void)?

    init(keyboard: KeyboardView) {
        self.keyboard = keyboard
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: keyboard.metrics.contentHeight), inputViewStyle: .keyboard)
        // Self-sizing through a height constraint is the only way UIKit honours later height
        // changes of a custom input view (the safe-area strip is added once the view is on screen).
        allowsSelfSizing = true
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: keyboard.metrics.contentHeight)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
        backgroundColor = .clear
        keyboard.frame = bounds
        keyboard.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(keyboard)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self,
                                 UITraitAccessibilityContrast.self]) { (self: Self, _: UITraitCollection) in
            self.updateEnvironment()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Call after a settings change; display changes call it by themselves.
    func updateEnvironment() {
        guard let screen = window?.windowScene?.screen.bounds.size else { return }
        onEnvironmentChange?(traitCollection, screen)
        applyHeight()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateEnvironment()
    }

    override func layoutSubviews() {
        // Rotation between two landscape-sized displays changes no trait, only the width.
        if bounds.width != keyboard.bounds.width { updateEnvironment() }
        super.layoutSubviews()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        applyHeight()
    }

    /// Grows by the home-indicator inset where the system lets the view reach the screen edge.
    private func applyHeight() {
        let height = keyboard.metrics.contentHeight + safeAreaInsets.bottom
        guard abs(height - heightConstraint.constant) > 0.5 else { return }
        heightConstraint.constant = height
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: heightConstraint.constant) }
}
