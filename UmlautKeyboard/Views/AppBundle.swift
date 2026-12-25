import Foundation

/// The app's bundle. The language data ships only there; the extension, which sits inside the app,
/// reads it from the same place.
enum AppBundle {
    static let current: Bundle = {
        let main = Bundle.main
        guard main.bundleURL.pathExtension == "appex" else { return main }
        return Bundle(url: main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) ?? main
    }()

    static func url(_ name: String, _ type: String) -> URL? {
        current.url(forResource: name, withExtension: type) ?? current.url(forResource: name, withExtension: type, subdirectory: "LanguagePacks")
    }
}
