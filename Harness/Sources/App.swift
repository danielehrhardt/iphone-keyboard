import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let pose = Pose(ProcessInfo.processInfo.arguments)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = pose.isBenchmark ? BenchmarkViewController<KeyboardSubject>() : PlaygroundViewController(pose: pose)
        window.overrideUserInterfaceStyle = pose.isDark ? .dark : .light
        window.makeKeyAndVisible()
        self.window = window
    }
}
