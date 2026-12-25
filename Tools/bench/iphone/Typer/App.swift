import UIKit

/// A message field and a stopwatch. A second finger lands on the pad together with the one on the
/// key, so the time of the touch and the time the text changes come from the same clock, whatever
/// keyboard is on.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        let window = UIWindow(windowScene: scene as! UIWindowScene)
        window.rootViewController = Typer()
        window.makeKeyAndVisible()
        self.window = window
    }
}

final class Typer: UIViewController, UITextViewDelegate {
    private let field = UITextView(), pad = Pad(), log = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        pad.accessibilityIdentifier = "pad"
        pad.isAccessibilityElement = true
        pad.backgroundColor = .secondarySystemBackground
        pad.isMultipleTouchEnabled = true
        pad.note = { [weak self] in self?.note($0, $1) }
        field.accessibilityIdentifier = "field"
        field.font = .preferredFont(forTextStyle: .body)
        field.delegate = self
        log.accessibilityIdentifier = "log"
        log.font = .systemFont(ofSize: 6)
        for v in [pad, log, field] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pad.topAnchor.constraint(equalTo: safe.topAnchor), pad.heightAnchor.constraint(equalToConstant: 60),
            log.topAnchor.constraint(equalTo: pad.bottomAnchor), log.heightAnchor.constraint(equalToConstant: 10),
            field.topAnchor.constraint(equalTo: log.bottomAnchor), field.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ] + [pad, log, field].flatMap { [$0.leadingAnchor.constraint(equalTo: safe.leadingAnchor), $0.trailingAnchor.constraint(equalTo: safe.trailingAnchor)] })
    }

    func textViewDidChange(_ textView: UITextView) { note("t", ProcessInfo.processInfo.systemUptime) }
    func textViewDidBeginEditing(_ textView: UITextView) { note("f", ProcessInfo.processInfo.systemUptime) }

    /// `d` down, `u` up, `f` the field has the cursor, `t` the text changed; milliseconds. Three
    /// fingers on the pad start over, with an empty field.
    private func note(_ kind: String, _ time: TimeInterval) {
        if kind == "clear" {
            field.resignFirstResponder()
            field.text = ""
            log.text = ""
        } else {
            log.text = (log.text ?? "") + "\(kind)\(String(format: "%.1f", time * 1000)) "
        }
    }
}

final class Pad: UIView {
    var note: (String, TimeInterval) -> Void = { _, _ in }
    private var clears = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        clears = event?.touches(for: self)?.count == 3
        if clears { note("clear", 0) } else { touches.forEach { note("d", $0.timestamp) } }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !clears { touches.forEach { note("u", $0.timestamp) } }
    }
}
