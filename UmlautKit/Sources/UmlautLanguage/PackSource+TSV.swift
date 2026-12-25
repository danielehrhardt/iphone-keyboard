import Foundation
import UmlautLayout

extension PackSource {

    /// Reads what `Tools/langpack` writes: `vocab.tsv` (word, ln P, ln backoff, flags – the line
    /// is the id), `bigrams.tsv` (id, id, ln P, ln backoff), `trigrams.tsv` (id, id, id, ln P) and
    /// optionally `modifiers.tsv` (form, ln P).
    public init(directory: URL, language: KeyboardLanguage) throws {
        func lines(_ name: String, required: Bool = true, _ body: ([Substring]) throws -> Void) throws {
            let url = directory.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else {
                if required { throw PackError.notFound(url.path) }
                return
            }
            var number = 0
            for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
                number += 1
                do { try body(line.split(separator: "\t", omittingEmptySubsequences: false)) }
                catch { throw PackError.malformed("\(name):\(number)") }
            }
        }
        func number<T: LosslessStringConvertible>(_ f: [Substring], _ i: Int) throws -> T {
            guard i < f.count, let value = T(String(f[i])) else { throw PackError.malformed("field \(i)") }
            return value
        }
        var words: [Word] = [], bigrams: [Bigram] = [], trigrams: [Trigram] = [], modifiers: [Modifier] = []
        try lines("vocab.tsv") {
            words.append(Word(String($0[0]), logProb: try number($0, 1), backoff: try number($0, 2), flags: $0.count > 3 ? WordFlags(tsv: $0[3]) : []))
        }
        try lines("bigrams.tsv") { bigrams.append(Bigram(try number($0, 0), try number($0, 1), logProb: try number($0, 2), backoff: try number($0, 3))) }
        try lines("trigrams.tsv") { trigrams.append(Trigram(try number($0, 0), try number($0, 1), try number($0, 2), logProb: try number($0, 3))) }
        try lines("modifiers.tsv", required: false) { modifiers.append(Modifier(String($0[0]), logProb: try number($0, 1))) }
        self.init(language: language, words: words, bigrams: bigrams, trigrams: trigrams, modifiers: modifiers)
    }
}
