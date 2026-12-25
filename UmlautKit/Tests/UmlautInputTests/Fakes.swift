import CoreGraphics
import Foundation
import UmlautLanguage
import UmlautLayout
@testable import UmlautInput

/// A text field of a host app with a cursor or a selection. `lag`: it answers with the text from
/// this many edits ago, like an app that is busy while the user types on.
final class FakeDocument: TextDocument {
    private struct State {
        var before = "", selected = "", after = ""
        var text: String { before + selected + after }
    }
    private var states = [State()] { didSet { onEdit?() } }
    var lag = 0
    /// Longer text is refused without a word, like a field with a maximum length does it.
    var maximumLength = Int.max
    /// Runs inside every edit, like the delegate of a text view in the same process.
    var onEdit: (() -> Void)?

    private var now: State { states[states.count - 1] }
    private var seen: State { states[max(0, states.count - 1 - lag)] }
    var text: String { now.text }
    var textBefore: String { seen.before }
    var textAfter: String { seen.after }
    var selectedText: String? { seen.selected.isEmpty ? nil : seen.selected }

    func insert(_ s: String) {
        let new = State(before: now.before + s, after: now.after)
        if new.text.count <= maximumLength { states.append(new) }
    }
    func deleteBackward() {
        guard !(now.before + now.selected).isEmpty else { return }
        states.append(State(before: now.selected.isEmpty ? String(now.before.dropLast()) : now.before, after: now.after))
    }
    func moveCursor(by offset: Int) { set(text, cursor: max(0, min(text.count, now.before.count + offset))) }
    /// Somebody else changes the text.
    func set(_ new: String, cursor at: Int? = nil) {
        let cursor = at ?? new.count
        states.append(State(before: String(new.prefix(cursor)), after: String(new.dropFirst(cursor))))
    }
    /// The user selects the last occurrence of `part`.
    func select(_ part: String) {
        let text = text, range = text.range(of: part, options: .backwards)!
        states.append(State(before: String(text[..<range.lowerBound]), selected: part, after: String(text[range.upperBound...])))
    }
}

/// An engine that follows a script, and checks that the session keeps it on the right word.
final class ScriptedEngine: TypingEngine {
    var keyMap: KeyMap?
    var tapOffsets: TapMap.Offsets?
    var learnsWords = true
    var corrections: [String: String] = [:]
    /// Words that turn out to be one with the word before, and that one word.
    var joins: [String: String] = [:]
    private(set) var spaces: [CGPoint] = []
    /// Words that began with the letter that put the full stop before them.
    var continuations: [String: String] = [:]
    private(set) var misses: [Miss] = []
    var abbreviations: Set<String> = []
    var completions: [String: [String]] = [:]
    var next: [String] = ["und", "ist", "das"]
    var glides: [[String]] = []
    /// Which reading of the word before each glide decides for, where it gets a choice.
    var secondThoughts: [Int] = []
    private(set) var choices: [[String]] = []

    private(set) var word = ""
    private(set) var context = TypingContext()
    private(set) var tapPoints: [CGPoint?] = []
    private(set) var committed: [String] = []
    private(set) var contexts: [[String]] = []
    private(set) var rejected: [String] = []
    private(set) var resumed = 0

    func beginWord(_ c: TypingContext) { word = ""; context = c; tapPoints = [] }
    func resumeWord(_ w: String, _ c: TypingContext) { word = w; context = c; tapPoints = w.map { _ in nil }; resumed += 1 }
    func append(_ tap: Tap) { word.append(tap.character); tapPoints.append(tap.point) }
    func removeLast() { word.removeLast(); tapPoints.removeLast() }

    var reading: WordReading {
        let both = (context.words.last ?? "") + " " + word
        let correction = joins[both].flatMap { rejected.contains(both) ? nil : Candidate($0, kind: .joined, confidence: 0.9) }
            ?? (rejected.contains(word) ? nil : corrections[word].map { Candidate($0, confidence: 0.9) })
            ?? (rejected.contains(word) || misses.last?.key != .space ? nil : continuations[word].map { Candidate($0, kind: .continued, confidence: 0.9) })
        let more = (completions[word] ?? []).map { Candidate($0, kind: .completion) }
        return WordReading(literal: word, candidates: [correction].compactMap { $0 } + more, correction: correction, isKnown: correction == nil,
                           isAbbreviation: abbreviations.contains(word))
    }
    var letterPrior: LetterPrior? { word.isEmpty ? nil : .flat }
    func predictions(after context: TypingContext, limit: Int) -> [Candidate] { next.prefix(limit).map { Candidate($0) } }
    func glide(_ path: [CGPoint], times: [TimeInterval]?, context: TypingContext, limit: Int) -> [Candidate] {
        self.context = context
        guard !glides.isEmpty else { return [] }
        return glides.removeFirst().prefix(limit).map { Candidate($0) }
    }
    func glide(_ path: [CGPoint], times: [TimeInterval]?, after contexts: [(context: TypingContext, logProb: Float)], limit: Int) -> (index: Int, candidates: [Candidate]) {
        choices.append(contexts.map { $0.context.words.last ?? "" })
        let index = contexts.count > 1 && !secondThoughts.isEmpty ? secondThoughts.removeFirst() : 0
        return (index, glide(path, times: times, context: contexts[index].context, limit: limit))
    }
    func commit(_ word: String, after context: TypingContext) { committed.append(word); contexts.append(context.words) }
    func rejectCorrection(of typed: String) { rejected.append(typed) }
    func endWord(withSpaceAt point: CGPoint) { spaces.append(point) }
    func mayHaveMissed(_ miss: Miss) { misses.append(miss) }
}
