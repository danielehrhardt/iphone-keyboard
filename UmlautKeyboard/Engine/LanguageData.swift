import Foundation
import UmlautLanguage
import UmlautLayout
import os.log

/// The language packs, opened once per process, and what else the keyboard knows about words.
@MainActor
enum LanguageData {
    private static let log = Logger(subsystem: "de.codext.umlaut.keyboard", category: "language")
    /// Mapped, not loaded: the pages in use belong to the system's file cache, not to our memory.
    private static var packs: [KeyboardLanguage: LanguagePack] = [:]

    static func pack(_ language: KeyboardLanguage) -> LanguagePack? {
        if let open = packs[language] { return open }
        guard let url = AppBundle.url(language.rawValue, "umlp") else {
            log.error("no pack for \(language.rawValue, privacy: .public)")
            return nil
        }
        do {
            let pack = try LanguagePack(contentsOf: url)
            packs[language] = pack
            return pack
        } catch {
            log.error("\(language.rawValue, privacy: .public) pack: \(error)")
            return nil
        }
    }

    /// An engine for all of `languages` at once, the main one first; nil without a single pack.
    static func engine(_ languages: [KeyboardLanguage], personal: PersonalDictionary) -> Typist? {
        let packs = languages.compactMap(pack)
        return packs.isEmpty ? nil : Typist(packs: packs, personal: personal)
    }

    // MARK: Emoji

    /// By the word in lowercase; empty until the list has been read.
    private static var emojiWords: [String: [String]] = [:]
    private static var emojiLoad: Task<Void, Never>?

    /// Emoji that go with a word.
    static func emoji(for word: String) -> [String] { emojiWords[word.lowercased()] ?? [] }

    /// Reads the list off the main thread, once.
    @discardableResult
    static func prepareEmoji() -> Task<Void, Never> {
        if let emojiLoad { return emojiLoad }
        let load = Task { emojiWords = await Task.detached(priority: .userInitiated) { readEmojiWords() }.value }
        emojiLoad = load
        return load
    }

    private nonisolated static func readEmojiWords() -> [String: [String]] {
        guard let url = AppBundle.url("emoji-words", "tsv"), let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var words: [String: [String]] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            guard fields.count == 2 else { continue }
            words[fields[0].lowercased()] = fields[1].split(separator: " ").map(String.init)
        }
        return words
    }
}
