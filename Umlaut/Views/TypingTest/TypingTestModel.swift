import SwiftUI
import UmlautServices

/// One typing test from the first look at the sentence to the result.
@MainActor
@Observable
final class TypingTestModel {

    enum Phase { case ready, running, finished }

    private(set) var phase: Phase = .ready
    private(set) var text = ""
    private(set) var words: [TextComparison.Word] = []
    /// Net speed so far, renewed about once a second. nil until it means something.
    private(set) var speed: Int?
    private(set) var progress = 0.0
    private(set) var run: TypingRun?
    private(set) var mistakes: [TextComparison.Mistake] = []
    private(set) var isBest = false
    /// Ended by hand before the last word. Says nothing about speed, so it isn't kept.
    private(set) var wasCutShort = false
    /// The run before this text was thrown away because the app left the screen.
    private(set) var wasInterrupted = false

    private(set) var goal: TypingSession.Goal
    private(set) var texts: TypingTexts
    var keyboard: TypingRun.Keyboard = .umlaut
    /// The other choice was made, but the system is showing the Umlaut extension.
    var isUmlautActive = false
    /// Without full access the app can't see that. Then it asks, rather than count a run wrongly.
    var noticesUmlaut = true
    private(set) var asksForKeyboard = false

    @ObservationIgnored private let history: TypingHistory
    @ObservationIgnored private var deck = SentenceDeck()
    @ObservationIgnored private var session = TypingSession(target: "", goal: .sentence)
    /// The sentences of the target with the range of words each covers.
    private var sentences: [Range<Int>] = []
    @ObservationIgnored private var hasUnsettledChange = false
    @ObservationIgnored private var ticker: Task<Void, Never>?

    /// The first speeds jump about; people would look at them instead of typing.
    private static let quietStart = 2.0

    init(history: TypingHistory) {
        self.history = history
        goal = UserDefaults.standard.string(forKey: "typingTestGoal").flatMap(TypingSession.Goal.init) ?? .sentence
        texts = UserDefaults.standard.string(forKey: "typingTestTexts").flatMap(TypingTexts.init) ?? .german
        startOver()
    }

    // MARK: Choices

    func choose(_ goal: TypingSession.Goal) {
        self.goal = goal
        UserDefaults.standard.set(goal.rawValue, forKey: "typingTestGoal")
        startOver()
    }

    func choose(_ texts: TypingTexts) {
        self.texts = texts
        UserDefaults.standard.set(texts.rawValue, forKey: "typingTestTexts")
        startOver()
    }

    /// A new text, nothing typed.
    func startOver() {
        ticker?.cancel()
        let chosen = goal == .sentence ? [deck.next(from: texts)] : deck.many(from: texts)
        session = TypingSession(target: chosen.joined(separator: " "), goal: goal)
        var start = 0
        sentences = chosen.map { sentence in
            let count = sentence.split(separator: " ").count
            defer { start += count }
            return start..<(start + count)
        }
        text = ""
        words = session.words
        speed = nil
        progress = 0
        run = nil
        mistakes = []
        isBest = false
        wasCutShort = false
        wasInterrupted = false
        asksForKeyboard = false
        phase = .ready
    }

    /// The app is no longer in front: the clock would run on without anyone typing.
    func interrupt() {
        guard phase == .running else { return }
        startOver()
        wasInterrupted = true
    }

    // MARK: Text

    /// The sentence being typed.
    var currentWords: ArraySlice<TextComparison.Word> { words[sentences[currentSentence]] }

    /// The one after it, so the eye can run ahead.
    var nextWords: ArraySlice<TextComparison.Word>? {
        currentSentence + 1 < sentences.count ? words[sentences[currentSentence + 1]] : nil
    }

    private var currentSentence: Int {
        let word = words.firstIndex { $0.state == .current } ?? words.count - 1
        return sentences.firstIndex { $0.contains(word) } ?? 0
    }

    func textChanged(to new: String) {
        guard phase != .finished, new != text else { return }
        text = new
        // A keyboard that corrects a word reports several edits in a row; together they are one.
        guard !hasUnsettledChange else { return }
        hasUnsettledChange = true
        let time = Self.now
        Task {
            hasUnsettledChange = false
            settle(at: time)
        }
    }

    private func settle(at time: Double) {
        guard phase != .finished else { return }
        session.update(typed: text, at: time)
        words = session.words
        guard session.startedAt != nil else { return }
        if phase == .ready { start() }
        updateProgress(at: time)
        if session.isComplete(at: time) { finish() }
    }

    // MARK: Clock

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private func start() {
        phase = .running
        ticker = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled, phase == .running else { return }
                ticks += 1
                tick(showsSpeed: ticks.isMultiple(of: 10))
            }
        }
    }

    private func tick(showsSpeed: Bool) {
        let time = Self.now
        updateProgress(at: time)
        if showsSpeed, session.elapsed(at: time) >= Self.quietStart {
            speed = Int(session.score(at: time).netWPM.rounded())
        }
        if session.isComplete(at: time) { finish() }
    }

    private func updateProgress(at time: Double) {
        if let seconds = goal.seconds {
            progress = session.elapsed(at: time) / seconds
        } else {
            let done = words.count { $0.state == .correct || $0.state == .wrong }
            progress = Double(done) / Double(max(words.count, 1))
        }
    }

    var secondsLeft: Int? {
        goal.seconds.map { Int(($0 * (1 - progress)).rounded(.up)) }
    }

    /// Return ends the test, also when the text is not complete.
    func finishByHand() { finish(byHand: true) }

    private func finish(byHand: Bool = false) {
        guard phase == .running else { return }
        ticker?.cancel()
        session.update(typed: text, at: Self.now)
        wasCutShort = byHand && !session.hasReachedLastWord
        let score = session.score(at: Self.now, isFinished: true)
        let used: TypingRun.Keyboard = keyboard == .other && isUmlautActive ? .umlaut : keyboard
        let run = TypingRun(keyboard: used, goal: goal, score: score)
        self.run = run
        mistakes = session.mistakes(isFinished: true)
        asksForKeyboard = isValid && used == .other && !noticesUmlaut
        if !asksForKeyboard { keep(run) }
        speed = isValid ? Int(score.netWPM.rounded()) : nil
        progress = 1
        phase = .finished
    }

    /// The answer to which keyboard it was; only now the run counts.
    func answer(_ keyboard: TypingRun.Keyboard) {
        guard asksForKeyboard, var run else { return }
        run.keyboard = keyboard
        self.run = run
        asksForKeyboard = false
        keep(run)
    }

    /// Whether the finished run says something about speed.
    var isValid: Bool { run?.isMeaningful == true && !wasCutShort }

    private func keep(_ run: TypingRun) {
        guard isValid else { return }
        let previousBest = history.runs.map(\.score.netWPM).max()
        history.add(run)
        isBest = previousBest.map { run.score.netWPM > $0 } == true
    }
}
