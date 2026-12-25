import Testing
@testable import Umlaut
import UmlautServices

@MainActor
struct TypingTestModelTests {
    private let history = TypingHistory(fileURL: nil)
    private let model: TypingTestModel

    init() {
        model = TypingTestModel(history: history)
        model.choose(TypingSession.Goal.sentence)
    }

    private var target: String { model.words.map(\.text).joined(separator: " ") }

    private func type(_ text: String) async throws {
        var typed = ""
        for character in text {
            typed.append(character)
            model.textChanged(to: typed)
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    @Test func aSentenceEndsShortlyAfterItsLastMark() async throws {
        try await type(target)
        #expect(model.phase == .running, "another key may follow")
        try await Task.sleep(for: .seconds(1.5))
        #expect(model.phase == .finished)
        #expect(history.runs.count == 1)
        #expect(history.runs.first.map { $0.score.seconds < Double(target.count) * 0.2 } == true, "the pause at the end does not count")
    }

    @Test func returnBeforeTheLastWordKeepsNothing() async throws {
        try await type(target.split(separator: " ").dropLast().joined(separator: " "))
        model.finishByHand()
        #expect(model.phase == .finished)
        #expect(model.wasCutShort)
        #expect(model.speed == nil)
        #expect(history.runs.isEmpty)
    }

    @Test func returnAfterTheLastWordCounts() async throws {
        try await type(String(target.dropLast()))
        model.finishByHand()
        #expect(!model.wasCutShort)
        #expect(history.runs.count == 1)
    }

    @Test func leavingTheAppStartsOver() async throws {
        model.interrupt()
        #expect(!model.wasInterrupted, "nothing was running")
        try await type("Das ist")
        #expect(model.phase == .running)
        model.interrupt()
        #expect(model.phase == .ready)
        #expect(model.text.isEmpty)
        #expect(model.wasInterrupted)
        #expect(history.runs.isEmpty)
    }
}
