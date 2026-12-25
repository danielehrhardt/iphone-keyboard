import UIKit
import UmlautServices

/// Tells whether the system is showing the Umlaut extension or some other keyboard. iOS does not
/// say; the extension leaves a time stamp when it comes up, which it can only do with "Full Access".
@MainActor
@Observable
final class ActiveKeyboard {

    private(set) var isUmlaut = false

    @ObservationIgnored private let settings: KeyboardSettings
    /// When the current keyboard came up.
    @ObservationIgnored private var since = Date.now

    init(settings: KeyboardSettings = .shared) {
        self.settings = settings
    }

    /// Call when a text field gets the focus.
    func reset() {
        since = .now
        check()
    }

    /// Follows changes of the keyboard until the task is cancelled.
    func watch() async {
        async let ticks: Void = tick()
        for await _ in NotificationCenter.default.notifications(named: UITextInputMode.currentInputModeDidChangeNotification).map({ _ in () }) {
            reset()
        }
        await ticks
    }

    private func tick() async {
        while !Task.isCancelled {
            check()
            try? await Task.sleep(for: .milliseconds(400))
        }
    }

    private func check() {
        // The extension may write a moment before the notification arrives here.
        let seen = (settings.keyboardSeenAt ?? .distantPast) > since.addingTimeInterval(-0.5)
        if seen != isUmlaut { isUmlaut = seen }
    }
}
