import XCTest
@testable import UmlautServices

final class TypingTestTests: XCTestCase {

    // MARK: Comparison with the target

    private func errors(_ typed: String, _ target: String, isFinished: Bool = true) -> Int {
        TextComparison.errors(typed: typed, target: target, isFinished: isFinished).count
    }

    private func states(_ typed: String, _ target: String, isFinished: Bool = false) -> [TextComparison.WordState] {
        TextComparison.words(typed: typed, target: target, isFinished: isFinished).map(\.state)
    }

    func testCountsWrongMissingAndExtraCharacters() {
        XCTAssertEqual(errors("Bis später!", "Bis später!"), 0)
        XCTAssertEqual(errors("Bis spater!", "Bis später!"), 1)
        XCTAssertEqual(errors("Bis spter!", "Bis später!"), 1)
        XCTAssertEqual(errors("Biss später!", "Bis später!"), 1)
        XCTAssertEqual(errors("bis später!", "Bis später!"), 1, "case counts")
        XCTAssertEqual(errors("", "Bis später!"), 11)
    }

    func testWhileTypingOnlyTheCoveredPartCounts() {
        let soFar = TextComparison.errors(typed: "Ich ha", target: "Ich habe einen Termin", isFinished: false)
        XCTAssertEqual(soFar.count, 0)
        XCTAssertEqual(soFar.covered, 6)
        XCTAssertEqual(errors("Ich hsbe ei", "Ich habe einen Termin", isFinished: false), 1)
    }

    func testTypographicQuotesAreNoMistake() {
        XCTAssertEqual(errors("I’m late – sorry", "I'm late - sorry"), 0)
    }

    func testMarksWordsWhileTyping() {
        let target = "Ich habe einen Termin"
        XCTAssertEqual(states("", target), [.current, .pending, .pending, .pending])
        XCTAssertEqual(states("Ich ha", target), [.correct, .current, .pending, .pending])
        XCTAssertEqual(states("Ich habe ", target), [.correct, .correct, .current, .pending])
        XCTAssertEqual(states("Ich hsbe ei", target), [.correct, .wrong, .current, .pending])
    }

    func testAMissingWordDoesNotSpoilTheRest() {
        XCTAssertEqual(states("Ich einen Termin heute", "Ich habe einen Termin heute", isFinished: true),
                       [.correct, .wrong, .correct, .correct, .correct])
        XCTAssertEqual(states("Ich einen Termin ", "Ich habe einen Termin heute"),
                       [.correct, .wrong, .correct, .correct, .current])
    }

    func testListsMistakes() {
        func mistakes(_ typed: String, _ target: String) -> [String] {
            TextComparison.mistakes(typed: typed, target: target, isFinished: true).map { "\($0.typed)|\($0.expected)" }
        }
        XCTAssertEqual(mistakes("Ich habe einen Termin", "Ich habe einen Termin"), [])
        XCTAssertEqual(mistakes("Ich habe einen Tremin heute", "Ich habe einen Termin heute"), ["Tremin|Termin"])
        XCTAssertEqual(mistakes("Ichbin gleich da", "Ich bin gleich da"), ["Ichbin|Ich bin"])
        XCTAssertEqual(mistakes("Am Weih nachts Markt", "Am Weihnachtsmarkt"), ["Weih nachts Markt|Weihnachtsmarkt"])
        XCTAssertEqual(mistakes("Ich gleich da", "Ich bin gleich da"), ["|bin"])
        XCTAssertEqual(mistakes("Ich bin da", "Ich bin gleich da oder"), ["|gleich", "|oder"])
        XCTAssertEqual(mistakes("Ich bin da da", "Ich bin da"), ["da|"])
    }

    // MARK: Session

    /// Types `text` one character every `interval` seconds, starting at 100.
    private func type(_ text: String, into session: inout TypingSession, interval: Double) -> Double {
        var time = 100.0, typed = ""
        for c in text {
            typed.append(c)
            session.update(typed: typed, at: time)
            time += interval
        }
        return time - interval
    }

    func testSpeedByTheUsualDefinition() {
        // 51 characters, the first one starts the clock: 50 in 12 seconds are 10 words, 50 a minute.
        let target = String(repeating: "abcd ", count: 10) + "."
        var session = TypingSession(target: target, goal: .sentence)
        let end = type(target, into: &session, interval: 12.0 / 50)
        XCTAssertFalse(session.isComplete(at: end + 0.6), "another key may follow")
        XCTAssertTrue(session.isComplete(at: end + 0.7))
        let score = session.score(at: end + 3, isFinished: true)
        XCTAssertEqual(score.seconds, 12, accuracy: 0.001, "the clock stops with the last character")
        XCTAssertEqual(score.grossWPM, 50, accuracy: 0.01)
        XCTAssertEqual(score.netWPM, 50, accuracy: 0.01)
        XCTAssertEqual(score.accuracy, 1)
    }

    func testMistakesLeftInTheTextLowerTheNetSpeed() {
        let target = String(repeating: "abcd ", count: 10) + "."
        var session = TypingSession(target: target, goal: .sentence)
        let end = type(target.replacingOccurrences(of: "abcd abcd ", with: "abxd abcd "), into: &session, interval: 12.0 / 50)
        let score = session.score(at: end, isFinished: true)
        XCTAssertEqual(score.errors, 5)
        XCTAssertEqual(score.wrongWords, 5)
        XCTAssertEqual(score.grossWPM, 50, accuracy: 0.01)
        XCTAssertEqual(score.netWPM, 25, accuracy: 0.01)
        XCTAssertEqual(score.accuracy, 1 - 5.0 / 51, accuracy: 0.001)
    }

    func testAWrongWordCostsOneWordHoweverLongItIs() {
        var session = TypingSession(target: "Bring bitte Brot und Käse mit!", goal: .sentence)
        let end = type("Bring bitte Schuhe und Käse mit!", into: &session, interval: 12.0 / 31)
        let score = session.score(at: end, isFinished: true)
        XCTAssertGreaterThan(score.errors, 3)
        XCTAssertEqual(score.wrongWords, 1)
        XCTAssertEqual(score.grossWPM - score.netWPM, 5, accuracy: 0.01, "one word in a fifth of a minute")
    }

    func testAFirstWordOutOfNowhereIsNoHeadStart() {
        var session = TypingSession(target: "Kommst du heute?", goal: .sentence)
        session.update(typed: "Kommst ", at: 10)
        session.update(typed: "Kommst du ", at: 11)
        XCTAssertEqual(session.score(at: 11).characters, 3)
    }

    func testTellsTheTypistsCorrectionsFromTheKeyboards() {
        var session = TypingSession(target: "Hallo du da", goal: .sentence)
        for (i, text) in ["H", "Ha", "Hak", "Hakk", "Hakko", "Hallo ", "Hallo s", "Hallo sz", "Hallo s", "Hallo ", "Hallo d", "Hallo", "Hallo "].enumerated() {
            session.update(typed: text, at: Double(i))
        }
        XCTAssertEqual(session.replacements, 1)
        XCTAssertEqual(session.corrections, 2, "one per trip back, not one per key")
    }

    func testHalfAMinuteEndsByTheClock() {
        var session = TypingSession(target: String(repeating: "abcd ", count: 100), goal: .halfMinute)
        _ = type("abcd abcd", into: &session, interval: 0.2)
        XCTAssertFalse(session.isComplete(at: 129.9))
        XCTAssertTrue(session.isComplete(at: 130))
        let score = session.score(at: 131, isFinished: true)
        XCTAssertEqual(score.seconds, 30)
        XCTAssertEqual(score.errors, 0, "what was not reached is no mistake")
        XCTAssertEqual(score.grossWPM, 8.0 / 5 * 2, accuracy: 0.001)
    }

    func testWhoeverIsDoneBeforeTheClockIsMeasuredToTheLastCharacter() {
        let target = "Das ist alles. Mehr nicht."
        var session = TypingSession(target: target, goal: .halfMinute)
        let end = type(target, into: &session, interval: 0.2)
        XCTAssertTrue(session.isComplete(at: end + 0.7))
        XCTAssertEqual(session.score(at: end + 0.7, isFinished: true).seconds, end - 100, accuracy: 0.001)
    }

    func testASentenceEndsWithItsLastMark() {
        var session = TypingSession(target: "Kommst du heute?", goal: .sentence)
        session.update(typed: "Kommst?", at: 0)
        XCTAssertFalse(session.isComplete(at: 0))
        session.update(typed: "Komst du heite? ", at: 1)
        XCTAssertTrue(session.isComplete(at: 1.7))
        XCTAssertEqual(session.score(at: 1.7, isFinished: true).errors, 2)
    }

    /// The period is next to the space bar, and two spaces make one as well.
    func testAPeriodInPassingDoesNotEndTheSentence() {
        var session = TypingSession(target: "Das Paket liegt bei den Nachbarn im dritten Stock.", goal: .sentence)
        let end = type("Das Paket liegt bei den Nachbarn im dritten. ", into: &session, interval: 0.2)
        XCTAssertFalse(session.isComplete(at: end + 0.4))
        session.update(typed: "Das Paket liegt bei den Nachbarn im dritten. S", at: end + 0.4)
        XCTAssertFalse(session.isComplete(at: end + 5))
    }

    func testASpaceAfterTheEndCostsNothing() {
        var session = TypingSession(target: "Kommst du heute?", goal: .sentence)
        let end = type("Kommst du heute?", into: &session, interval: 0.2)
        session.update(typed: "Kommst du heute? ", at: end + 0.3)
        XCTAssertFalse(session.isComplete(at: end + 0.8), "another key may follow the space as well")
        XCTAssertTrue(session.isComplete(at: end + 1.1))
        XCTAssertEqual(session.score(at: end + 1.1, isFinished: true).seconds, end - 100, accuracy: 0.001)
    }

    func testKnowsWhetherTheLastWordWasReached() {
        func reached(_ typed: String, _ goal: TypingSession.Goal = .sentence) -> Bool {
            var session = TypingSession(target: "Kannst du bitte noch Brot und Käse mitbringen?", goal: goal)
            _ = type(typed, into: &session, interval: 0.2)
            return session.hasReachedLastWord
        }
        XCTAssertFalse(reached("Kannst du bitte noch Brot"))
        XCTAssertFalse(reached("Kannst du bitte noch Brot und Käse"))
        XCTAssertFalse(reached("Kannst du bitte noch Brot und Käse "))
        XCTAssertTrue(reached("Kannst du bitte noch Brot und Käse mitbringen"), "only the mark is missing")
        XCTAssertTrue(reached("Kannst du bitte brett und käse mitbringen "), "a missing word does not matter")
        XCTAssertTrue(reached("Kannst du bitte noch Brot und Käse mitbringen? "))
        XCTAssertFalse(reached(""))
    }

    // MARK: Comparison

    private func run(_ keyboard: TypingRun.Keyboard, _ wpm: Double, day: Int = 0) -> TypingRun {
        TypingRun(date: Date(timeIntervalSince1970: Double(day) * 86_400), keyboard: keyboard, goal: .sentence,
                  score: TypingScore(characters: Int(wpm * 5), errors: 0, wrongWords: 0, length: Int(wpm * 5), seconds: 60, corrections: 0, replacements: 0))
    }

    func testNeedsAFewRunsOnBothSides() {
        XCTAssertEqual(KeyboardComparison(runs: []).verdict, .needsRuns(umlaut: 3, other: 3))
        XCTAssertEqual(KeyboardComparison(runs: [run(.umlaut, 50), run(.umlaut, 52), run(.umlaut, 54), run(.other, 40)]).verdict,
                       .needsRuns(umlaut: 0, other: 2))
    }

    func testSaysWhichIsFasterEvenIfItIsTheOther() {
        let umlaut = [40.0, 50, 200].map { run(.umlaut, $0) }
        XCTAssertEqual(KeyboardComparison(runs: umlaut + [39, 40, 41].map { run(.other, $0) }).verdict, .faster(.umlaut, percent: 25))
        XCTAssertEqual(KeyboardComparison(runs: umlaut + [59, 60, 61].map { run(.other, $0) }).verdict, .faster(.other, percent: 20))
        XCTAssertEqual(KeyboardComparison(runs: umlaut + [49, 51, 52].map { run(.other, $0) }).verdict, .even)
    }

    func testOldRunsStopCounting() {
        let runs = (0..<5).map { run(.umlaut, 20, day: $0) } + (10..<20).map { run(.umlaut, 60, day: $0) }
        XCTAssertEqual(KeyboardComparison(runs: runs).umlaut, KeyboardComparison.Side(median: 60, count: 10))
    }
}
