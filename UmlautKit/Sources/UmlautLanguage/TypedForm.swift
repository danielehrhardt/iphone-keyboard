import Foundation
import UmlautLayout

/// How the typist cased and accented a word, and what that asks of the words offered for it.
struct TypedForm {
    let text: String
    let isCapitalized: Bool
    let isAllCaps: Bool
    /// iPhone, GmbH.
    let hasInnerCapital: Bool
    let hasSharpS: Bool
    /// An accent is only reached on purpose.
    let hasAccent: Bool
    let hasJoiner: Bool
    private let hasCurlyApostrophe: Bool

    init(_ text: String) {
        self.text = text
        var letters = 0, capitals = 0, inner = false, sharp = false, accent = false, joiner = false, curly = false
        for c in text {
            if c.isLetter {
                letters += 1
                if c.isUppercase { capitals += 1; if letters > 1 { inner = true } }
                if c == "ß" { sharp = true } else if !c.isASCII, KeyAlphabet.isFoldedLetter(c) { accent = true }
            } else {
                joiner = true
                if c == "’" { curly = true }
            }
        }
        isCapitalized = text.first?.isUppercase == true
        isAllCaps = letters > 1 && capitals == letters
        hasInnerCapital = inner && !isAllCaps
        hasSharpS = sharp; hasAccent = accent; hasJoiner = joiner; hasCurlyApostrophe = curly
    }

    /// The word in the casing it gets in place of the typed one: a typed capital stays, sentences
    /// start with one.
    func cased(_ word: String, isSentenceStart: Bool) -> String {
        let word = hasCurlyApostrophe ? word.replacingOccurrences(of: "'", with: "’") : word
        if isAllCaps { return word.uppercased() }
        return isCapitalized || isSentenceStart ? word.capitalizedFirst : word
    }

    /// Whether what was typed is this word, the capital aside that any word may start with.
    func isExactly(_ word: String) -> Bool {
        let word = hasCurlyApostrophe ? word.replacingOccurrences(of: "'", with: "’") : word
        return word == text || (isCapitalized && word.capitalizedFirst == text)
    }

    func matches(_ word: String) -> Bool {
        (hasCurlyApostrophe ? word.replacingOccurrences(of: "'", with: "’") : word).lowercased() == text.lowercased()
    }

    func joinersAppear(in word: String) -> Bool {
        func count(_ s: String) -> (hyphens: Int, apostrophes: Int) {
            s.reduce(into: (0, 0)) { if $1 == "-" { $0.0 += 1 } else if $1 == "'" || $1 == "’" { $0.1 += 1 } }
        }
        return count(word) == count(text)
    }
}
