import Foundation

/// A typed text held against the text it should have been.
public enum TextComparison {

    public enum WordState: Hashable, Sendable {
        case correct, wrong
        /// Being typed, or next in line.
        case current
        case pending
    }

    public struct Word: Hashable, Sendable {
        /// The word as it should be.
        public let text: String
        public let state: WordState
    }

    /// A stretch of words that went wrong. `typed` is empty when they are missing.
    public struct Mistake: Hashable, Sendable {
        public let typed: String
        public let expected: String

        /// Words that are wrong, missing or too many.
        public var words: Int { max(typed.split(separator: " ").count, expected.split(separator: " ").count) }
    }

    // MARK: Characters

    /// The fewest single character edits (insert, delete, replace) between the two texts. With
    /// `isFinished` the whole target counts, else only the `covered` part that `typed` got to.
    public static func errors(typed: String, target: String, isFinished: Bool) -> (count: Int, covered: Int) {
        let t = characters(typed), p = characters(target)
        let row = distances(t, p)
        guard !isFinished else { return (row[p.count], p.count) }
        // The prefix that fits best; among equals the one closest in length.
        let end = row.indices.min { (row[$0], abs($0 - t.count)) < (row[$1], abs($1 - t.count)) } ?? 0
        return (row[end], end)
    }

    /// Edit distances from `t` to every prefix of `p`.
    private static func distances(_ t: [Character], _ p: [Character]) -> [Int] {
        var row = Array(0...p.count)
        for i in t.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in p.indices {
                let replaced = diagonal + (t[i] == p[j] ? 0 : 1)
                diagonal = row[j + 1]
                row[j + 1] = min(replaced, diagonal + 1, row[j] + 1)
            }
        }
        return row
    }

    // MARK: Words

    /// Every word of the target with what became of it.
    public static func words(typed: String, target: String, isFinished: Bool) -> [Word] {
        let alignment = align(typed: typed, target: target, isFinished: isFinished)
        return alignment.target.enumerated().map { i, word in
            let state: WordState = i > alignment.end || (i == alignment.end && isFinished) ? .pending
                : i == alignment.end ? .current
                : alignment.match[i].map { alignment.typed[$0] == word } == true ? .correct : .wrong
            return Word(text: String(word), state: state)
        }
    }

    public static func mistakes(typed: String, target: String, isFinished: Bool) -> [Mistake] {
        let a = align(typed: typed, target: target, isFinished: isFinished)
        var mistakes: [Mistake] = []
        var i = 0, nextTyped = 0
        while i <= a.end {
            // From one right word to the next: whatever lies between belongs to the same mistake,
            // so "ichbin" stands against "ich bin".
            var j = i
            while j < a.end, a.match[j].map({ a.typed[$0] == a.target[j] }) != true { j += 1 }
            let stop = j < a.end ? a.match[j]! : a.typed.count
            if j > i || stop > nextTyped {
                mistakes.append(Mistake(typed: a.typed[min(nextTyped, stop)..<stop].map { String($0) }.joined(separator: " "),
                                        expected: a.target[i..<j].map { String($0) }.joined(separator: " ")))
            }
            nextTyped = stop + 1
            i = j + 1
        }
        return mistakes
    }

    private struct WordAlignment {
        var typed: [[Character]]
        var target: [[Character]]
        /// Target words before this one have been typed.
        var end: Int
        /// The typed word standing for each target word, nil where it is missing.
        var match: [Int?]
    }

    private static func align(typed: String, target: String, isFinished: Bool) -> WordAlignment {
        let p = characters(target).split(separator: " ").map(Array.init)
        let all = characters(typed)
        var t = all.split(separator: " ").map(Array.init)
        // The word being typed is neither right nor wrong yet.
        if !isFinished, all.last != " ", !t.isEmpty { t.removeLast() }

        let width = p.count + 1
        var d = [Int](repeating: 0, count: (t.count + 1) * width)
        for j in p.indices { d[j + 1] = d[j] + p[j].count + 1 }
        func replacing(_ i: Int, _ j: Int) -> Int { t[i] == p[j] ? 0 : distances(t[i], p[j])[p[j].count] }
        for i in t.indices {
            d[(i + 1) * width] = d[i * width] + t[i].count + 1
            for j in p.indices {
                d[(i + 1) * width + j + 1] = min(d[i * width + j] + replacing(i, j),
                                                 d[i * width + j + 1] + t[i].count + 1,
                                                 d[(i + 1) * width + j] + p[j].count + 1)
            }
        }
        let last = t.count * width
        let end = isFinished ? p.count
            : (0...p.count).min { (d[last + $0], abs($0 - t.count)) < (d[last + $1], abs($1 - t.count)) } ?? 0

        var match = [Int?](repeating: nil, count: p.count)
        var i = t.count, j = end
        while i > 0, j > 0 {
            if d[i * width + j] == d[(i - 1) * width + j - 1] + replacing(i - 1, j - 1) {
                i -= 1; j -= 1
                match[j] = i
            } else if d[i * width + j] == d[(i - 1) * width + j] + t[i - 1].count + 1 {
                i -= 1
            } else {
                j -= 1
            }
        }
        return WordAlignment(typed: t, target: p, end: end, match: match)
    }

    /// Typographic variants of quotes, dashes and spaces are not typing mistakes.
    private static func characters(_ text: String) -> [Character] {
        text.map { c in
            switch c {
            case "’", "‘", "‚", "`", "´": return "'"
            case "“", "”", "„": return "\""
            case "–", "—": return "-"
            case "\u{00A0}", "\u{202F}", "\n": return " "
            default: return c
            }
        }
    }
}

/// The numbers of one typing test, by the usual definitions: five characters are a word, net speed
/// is gross speed minus the wrong words left in the text per minute. By word, not by character: a
/// keyboard that corrects makes its mistakes a whole word at a time.
public struct TypingScore: Codable, Hashable, Sendable {
    /// Characters typed while the clock ran.
    public var characters: Int
    /// Characters still wrong, missing or too many at the end.
    public var errors: Int
    /// Words still wrong, missing or too many at the end.
    public var wrongWords: Int
    /// Characters the text should have had.
    public var length: Int
    public var seconds: Double
    /// Times the typist went back to delete something.
    public var corrections: Int
    /// Words the keyboard changed by itself.
    public var replacements: Int

    public init(characters: Int, errors: Int, wrongWords: Int, length: Int, seconds: Double, corrections: Int, replacements: Int) {
        self.characters = characters
        self.errors = errors
        self.wrongWords = wrongWords
        self.length = length
        self.seconds = seconds
        self.corrections = corrections
        self.replacements = replacements
    }

    public var grossWPM: Double { seconds > 0 ? Double(characters) / 5 / (seconds / 60) : 0 }
    public var netWPM: Double { seconds > 0 ? max(0, grossWPM - Double(wrongWords) / (seconds / 60)) : 0 }
    /// Share of the text that is right, 0…1.
    public var accuracy: Double { length > 0 ? max(0, 1 - Double(errors) / Double(length)) : 0 }
}

/// Follows a text being typed. Knows nothing about keyboards or views: it is told what the text
/// is at which time.
public struct TypingSession: Sendable {

    public enum Goal: String, Codable, CaseIterable, Sendable {
        case sentence, halfMinute
        public var seconds: Double? { self == .halfMinute ? 30 : nil }
    }

    public let target: String
    public let goal: Goal
    public private(set) var typed = ""
    /// The clock starts with the first character.
    public private(set) var startedAt: Double?
    private var lastChangeAt: Double?
    /// The same without spaces at the end: many people type one after the last mark too.
    private var lastCharacterAt: Double?
    public private(set) var corrections = 0
    public private(set) var replacements = 0
    /// Characters that appeared with the first touch, before any time had passed: one for a tap, a
    /// whole word for a glide or a suggestion. They do not count towards the speed.
    private var headStart = 0
    private var isDeleting = false

    public init(target: String, goal: Goal) {
        self.target = target
        self.goal = goal
    }

    /// Call once per key press, after everything it changed: a keyboard that corrects a word
    /// deletes and inserts in one go.
    public mutating func update(typed new: String, at time: Double) {
        guard new != typed else { return }
        if startedAt == nil {
            startedAt = time
            headStart = new.count
        } else {
            let kept = zip(typed, new).prefix { $0 == $1 }.count
            if new.count < typed.count {
                if !isDeleting { corrections += 1 }
                isDeleting = true
            } else {
                if kept < typed.count { replacements += 1 }
                isDeleting = false
            }
        }
        if Self.trimmed(new) != Self.trimmed(typed) { lastCharacterAt = time }
        typed = new
        lastChangeAt = time
    }

    public func elapsed(at time: Double) -> Double {
        guard let startedAt else { return 0 }
        return min(max(0, time - startedAt), goal.seconds ?? .infinity)
    }

    /// So long nothing may follow the last character: a mark typed by accident is not the end.
    public static let closingPause = 0.7

    /// Whether the time is up, or the text is all there and nothing follows it. A sentence is also
    /// over with its last punctuation mark, even if there are mistakes in it.
    public func isComplete(at time: Double) -> Bool {
        guard startedAt != nil, let lastChangeAt else { return false }
        if let seconds = goal.seconds, elapsed(at: time) >= seconds { return true }
        guard time >= lastChangeAt + Self.closingPause else { return false }
        let text = Self.trimmed(typed)
        if text == target { return true }
        guard goal == .sentence, let mark = target.last, mark.isPunctuation, text.last == mark else { return false }
        return Double(text.count) >= Double(target.count) * 0.85
    }

    /// Whether the last word of the text has been typed, right or wrong.
    public var hasReachedLastWord: Bool {
        let last = TextComparison.words(typed: typed + " ", target: target, isFinished: false).last?.state
        return last == .correct || last == .wrong
    }

    /// Only a sentence has an end that can be missed; after half a minute the rest does not count.
    private func countsWholeTarget(_ isFinished: Bool) -> Bool { isFinished && goal == .sentence }

    private func text(_ isFinished: Bool) -> String {
        isFinished ? Self.trimmed(typed) : typed
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var words: [TextComparison.Word] {
        TextComparison.words(typed: typed, target: target, isFinished: false)
    }

    /// What is wrong in the text so far, or in the finished one. A word cut off by the clock is no mistake.
    public func mistakes(isFinished: Bool) -> [TextComparison.Mistake] {
        let whole = countsWholeTarget(isFinished)
        return TextComparison.mistakes(typed: text(whole), target: target, isFinished: whole)
    }

    /// The score so far, or the final one: then a text that is all there stops the clock with its
    /// last character.
    public func score(at time: Double, isFinished: Bool = false) -> TypingScore {
        let text = text(isFinished)
        let errors = TextComparison.errors(typed: text, target: target, isFinished: countsWholeTarget(isFinished))
        let end = isFinished && (goal == .sentence || hasReachedLastWord) ? (lastCharacterAt ?? time) : time
        return TypingScore(characters: max(0, text.count - headStart), errors: errors.count,
                           wrongWords: mistakes(isFinished: isFinished).reduce(0) { $0 + $1.words },
                           length: max(errors.covered, text.count),
                           seconds: elapsed(at: end), corrections: corrections, replacements: replacements)
    }
}

/// One finished typing test.
public struct TypingRun: Codable, Hashable, Identifiable, Sendable {
    public enum Keyboard: String, Codable, CaseIterable, Sendable {
        case umlaut, other
    }

    public var id: UUID
    public var date: Date
    public var keyboard: Keyboard
    public var goal: TypingSession.Goal
    public var score: TypingScore

    public init(id: UUID = UUID(), date: Date = Date(), keyboard: Keyboard, goal: TypingSession.Goal, score: TypingScore) {
        self.id = id
        self.date = date
        self.keyboard = keyboard
        self.goal = goal
        self.score = score
    }

    /// Too little to say anything about speed: given up after a word or two.
    public var isMeaningful: Bool { score.characters >= 15 && score.seconds >= 2 }
}

/// Umlaut against another keyboard, from the runs of one person.
public struct KeyboardComparison: Hashable, Sendable {

    public struct Side: Hashable, Sendable {
        /// Net speed in the middle of the recent runs: one lucky or lost run does not move it much.
        public let median: Double
        public let count: Int
    }

    public enum Verdict: Hashable, Sendable {
        /// This many runs are missing per keyboard before a comparison is worth anything.
        case needsRuns(umlaut: Int, other: Int)
        case faster(TypingRun.Keyboard, percent: Int)
        case even
    }

    /// Only the last runs count, people get used to a keyboard.
    public static let recentRuns = 10
    public static let requiredRuns = 3

    public let umlaut: Side?
    public let other: Side?

    /// `runs` in any order.
    public init(runs: [TypingRun]) {
        func side(_ keyboard: TypingRun.Keyboard) -> Side? {
            let speeds = runs.filter { $0.keyboard == keyboard }.sorted { $0.date > $1.date }
                .prefix(Self.recentRuns).map(\.score.netWPM).sorted()
            guard !speeds.isEmpty else { return nil }
            let mid = speeds.count / 2
            return Side(median: speeds.count.isMultiple(of: 2) ? (speeds[mid - 1] + speeds[mid]) / 2 : speeds[mid], count: speeds.count)
        }
        umlaut = side(.umlaut)
        other = side(.other)
    }

    public func side(_ keyboard: TypingRun.Keyboard) -> Side? { keyboard == .umlaut ? umlaut : other }

    public var verdict: Verdict {
        let missingUmlaut = max(0, Self.requiredRuns - (umlaut?.count ?? 0)), missingOther = max(0, Self.requiredRuns - (other?.count ?? 0))
        guard missingUmlaut == 0, missingOther == 0, let u = umlaut?.median, let o = other?.median, u > 0, o > 0 else {
            return .needsRuns(umlaut: missingUmlaut, other: missingOther)
        }
        let percent = Int(((max(u, o) / min(u, o) - 1) * 100).rounded())
        // Runs of one person scatter by more than this.
        return percent < 3 ? .even : .faster(u > o ? .umlaut : .other, percent: percent)
    }
}
