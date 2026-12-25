import SwiftUI

/// A word the keyboard learned from its user.
struct LearnedWord: Hashable, Identifiable, Sendable {
    var word: String
    var count: Int
    var lastUsed: Date
    var id: String { word }
}

/// The personal dictionary as the app needs it; the language engine provides the real one.
protocol LearnedWordsSource {
    var words: [LearnedWord] { get }
    func remove(_ word: String)
    func add(_ word: String)
    func removeAll()
}

@MainActor
@Observable
final class LearnedWordsModel {

    enum Order: String, CaseIterable, Identifiable {
        case recent, frequent, alphabetical
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: "Zuletzt benutzt"
            case .frequent: "Am häufigsten"
            case .alphabetical: "Alphabetisch"
            }
        }
    }

    private(set) var words: [LearnedWord] = []
    var order: Order = .recent

    @ObservationIgnored private let source: any LearnedWordsSource

    init(source: any LearnedWordsSource) {
        self.source = source
        reload()
    }

    func reload() { words = source.words }

    func sorted(matching search: String) -> [LearnedWord] {
        let found = search.isEmpty ? words : words.filter { $0.word.localizedStandardContains(search) }
        return found.sorted { a, b in
            switch order {
            case .recent where a.lastUsed != b.lastUsed: a.lastUsed > b.lastUsed
            case .frequent where a.count != b.count: a.count > b.count
            default: a.word.localizedStandardCompare(b.word) == .orderedAscending
            }
        }
    }

    func contains(_ word: String) -> Bool { words.contains { $0.word == word } }

    func add(_ word: String) {
        source.add(word)
        reload()
    }

    func remove(_ word: String) {
        source.remove(word)
        reload()
    }

    func removeAll() {
        source.removeAll()
        reload()
    }
}

/// Keeps the words in memory, for previews and sample data.
final class InMemoryLearnedWords: LearnedWordsSource {
    private(set) var words: [LearnedWord]

    init(_ words: [LearnedWord] = []) { self.words = words }

    func remove(_ word: String) { words.removeAll { $0.word == word } }
    func removeAll() { words = [] }

    func add(_ word: String) {
        remove(word)
        words.append(LearnedWord(word: word, count: 1, lastUsed: .now))
    }

    static var sample: InMemoryLearnedWords {
        let words = [("Schrebergarten", 14, 0.1), ("moin", 41, 0.2), ("Feierabendbier", 6, 1), ("Kita", 33, 1.5), ("Altbauwohnung", 4, 3),
                     ("jein", 9, 4), ("Späti", 12, 6), ("Lastenrad", 17, 8), ("Croissant", 5, 9), ("WG", 22, 12), ("Boulderhalle", 11, 15), ("nö", 27, 20)]
        return InMemoryLearnedWords(words.map { LearnedWord(word: $0.0, count: $0.1, lastUsed: .now.addingTimeInterval(-$0.2 * 86_400)) })
    }
}
