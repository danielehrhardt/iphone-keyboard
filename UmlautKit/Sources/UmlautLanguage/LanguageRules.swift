import Foundation

/// Orthography of one language: where sentences start, and what to suggest without any context.
/// The mechanics are shared; only the data differs per language.
public struct LanguageRules: Sendable {
    /// Lowercase abbreviations (without the trailing period) after which a period does not end
    /// the sentence: "usw. morgen", "Mr. Smith". Dotted ones ("z.B.", "e.g.") and single letters
    /// need no entry: any token with a period inside is already treated as an abbreviation.
    public let abbreviations: Set<String>
    /// Suggestions at a sentence start when nothing else is known.
    public let coldStartWords: [String]
    /// Filler suggestions mid-sentence when no bigram is known.
    public let commonWords: [String]
    /// Lowercase words that a noun follows, where the language writes nouns with a capital.
    public let articles: Set<String>
    /// A word that adjectives follow and nouns don't.
    public let intensifier: String?

    public init(abbreviations: Set<String>,
                coldStartWords: [String],
                commonWords: [String],
                articles: Set<String> = [],
                intensifier: String? = nil) {
        self.abbreviations = abbreviations
        self.coldStartWords = coldStartWords
        self.commonWords = commonWords
        self.articles = articles
        self.intensifier = intensifier
    }

    // MARK: Shared mechanics

    /// Characters that end a sentence.
    public static let sentenceTerminators: Set<Character> = [".", "!", "?", "…"]

    /// What follows a full stop in addresses and file names, without a space.
    public static let domainEndings: Set<String> = ["de", "com", "net", "org", "eu", "at", "ch", "io", "ai", "me", "tv", "co", "uk", "app", "dev", "info",
                                                    "shop", "store", "online", "blog", "cloud", "pdf", "jpg", "png", "doc", "docx", "xls", "xlsx", "zip", "txt", "html", "js"]

    /// Words that hardly ever end a sentence.
    public static let neverLast: Set<String> = ["der", "die", "das", "den", "dem", "des", "am", "im", "vom", "zum", "zur", "beim", "ins", "ans", "in",
                                                "und", "oder", "für", "von", "weil", "dass", "wenn", "the", "an", "and", "or", "of"]

    /// Quotes and brackets that may open a sentence without changing what follows.
    public static let openingDelimiters: Set<Character> = ["(", "[", "{", "„", "“", "\"", "‚", "‘", "«", "»", "›"]

    /// Whether the text before the cursor means the next letter should be capitalised.
    public func isSentenceStart(_ before: String) -> Bool {
        var trimmed = Substring(before)
        // Opening quotes/brackets don't change what comes next: „Hallo“, (Hallo).
        var strippedQuote = false
        while let last = trimmed.last, last == " " || last == "\u{00A0}" || Self.openingDelimiters.contains(last) {
            if Self.openingDelimiters.contains(last) && last != "(" && last != "[" && last != "{" { strippedQuote = true }
            trimmed = trimmed.dropLast()
        }
        guard let last = trimmed.last else { return true }
        if last == "\n" { return true }
        if last == ":" && strippedQuote { return true }          // Er sagte: „Hallo“
        if Self.sentenceTerminators.contains(last) {
            // "z.B." / "3.5" / "Dr." / "A." – abbreviations, decimals and initials don't start sentences.
            let word = Self.lastToken(of: String(trimmed.dropLast()))
            let looksAbbreviated = word.count == 1 || word.contains(".") || abbreviations.contains(word.lowercased())
            if last == ".", looksAbbreviated || word.last?.isNumber == true {
                return false
            }
            // Only once whitespace follows the terminator – "Hallo." is still being typed.
            return trimmed.count < before.count
        }
        return false
    }

    /// Last whitespace-separated token.
    public static func lastToken(of text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
        var start = end
        while start > text.startIndex {
            let c = text[text.index(before: start)]
            if c.isWhitespace || c == "\n" { break }
            start = text.index(before: start)
        }
        return String(text[start..<end])
    }

    // MARK: Languages

    public static let german = LanguageRules(
        abbreviations: ["bzw", "usw", "etc", "ca", "dr", "prof", "nr", "str", "evtl", "ggf", "inkl", "exkl", "vgl", "zzgl",
                        "bspw", "bzgl", "insb", "sog", "st", "tel", "mio", "mrd", "mfg", "vlt", "vllt", "bsp"],
        coldStartWords: ["Ich", "Hallo", "Danke", "Ja", "Nein", "Wir", "Guten", "Alles"],
        commonWords: ["und", "ich", "die", "das", "nicht", "auch"],
        articles: Set(["der", "die", "den", "dem", "des", "am", "im", "vom", "zum", "zur", "beim", "ins", "ans"]
            + ["ein", "kein", "mein", "dein", "sein", "ihr", "unser", "euer"].flatMap { a in ["", "e", "en", "em", "er", "es"].map { a + $0 } }
            + ["dies", "jed", "welch"].flatMap { a in ["e", "en", "em", "er", "es"].map { a + $0 } })
    )

    public static let english = LanguageRules(
        abbreviations: ["mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "approx", "inc",
                        "ltd", "co", "dept", "est", "fig", "vol", "misc", "govt", "asap"],
        coldStartWords: ["I", "Hello", "Thanks", "Yes", "No", "We", "Good", "The"],
        commonWords: ["and", "the", "I", "to", "a", "not"],
        intensifier: "very"
    )
}
