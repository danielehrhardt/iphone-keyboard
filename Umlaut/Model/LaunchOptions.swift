import UIKit

/// Switches for UI tests and screenshots, passed as launch arguments. Release builds ignore them
/// unless they are built with the condition UITESTS.
enum LaunchOptions {
    /// Skips the introduction and the news sheet.
    static let skipsIntroduction = has("--skip-introduction")
    static let showsOnboarding = has("--onboarding")
    static let showsWhatsNew = has("--whats-new")
    /// Fills the lists with examples, kept in memory only.
    static let usesSampleData = has("--sample-data")
    /// The sentence of the typing test (`-typingTestSentence "…"`), instead of a random one.
    static var typingTestSentence: String? {
        #if DEBUG || UITESTS
        UserDefaults.standard.string(forKey: "typingTestSentence")
        #else
        nil
        #endif
    }
    static let resetsLearnedWords = has("--reset-user-lexicon")
    /// The text field on the start screen uses the system's keyboards, to test the extension.
    static let usesSystemKeyboard = has("--system-keyboard")
    /// The keyboard it asks for; apps with a look of their own do that.
    static let keyboardAppearance: UIKeyboardAppearance = has("--dark-field") ? .dark : has("--light-field") ? .light : .default
    /// These two override what the iOS settings say.
    static let hasFullAccess: Bool? = has("--full-access") ? true : has("--no-full-access") ? false : nil
    static let keyboardEnabled: Bool? = has("--keyboard-enabled") ? true : has("--keyboard-disabled") ? false : nil

    private static func has(_ argument: String) -> Bool {
        #if DEBUG || UITESTS
        CommandLine.arguments.contains(argument)
        #else
        false
        #endif
    }
}
