import SwiftUI
import UmlautServices

/// Every typing test on this device, newest first. A JSON file in the app's own container.
@MainActor
@Observable
final class TypingHistory {

    private static let maxRuns = 200

    private(set) var runs: [TypingRun] = []

    @ObservationIgnored private let fileURL: URL?

    /// nil keeps the runs in memory only.
    init(fileURL: URL?) {
        self.fileURL = fileURL
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        runs = (try? JSONDecoder().decode([TypingRun].self, from: data)) ?? []
    }

    static var standard: TypingHistory {
        let directory = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return TypingHistory(fileURL: directory.appending(path: "typing-runs.json"))
    }

    /// Runs that say nothing, given up after a word, are not kept.
    func add(_ run: TypingRun) {
        guard run.isMeaningful else { return }
        runs.insert(run, at: 0)
        if runs.count > Self.maxRuns { runs.removeLast(runs.count - Self.maxRuns) }
        save()
    }

    func remove(_ run: TypingRun) {
        runs.removeAll { $0.id == run.id }
        save()
    }

    func removeAll() {
        runs = []
        save()
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(runs) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static var sample: TypingHistory {
        let history = TypingHistory(fileURL: nil)
        let speeds: [(TypingRun.Keyboard, Double, Int, Int)] = [
            (.umlaut, 58, 0, 1), (.umlaut, 61, 1, 2), (.other, 47, 2, 3), (.umlaut, 55, 0, 1), (.other, 49, 1, 4),
            (.umlaut, 63, 0, 0), (.other, 44, 1, 2), (.umlaut, 52, 2, 3), (.other, 51, 0, 5), (.umlaut, 57, 1, 1),
        ]
        history.runs = speeds.enumerated().map { i, run in
            let seconds = 11.0, characters = Int(((run.1 + Double(run.2) * 60 / seconds) * 5 * seconds / 60).rounded())
            return TypingRun(date: .now.addingTimeInterval(-Double(i) * 7_200), keyboard: run.0, goal: .sentence,
                             score: TypingScore(characters: characters, errors: run.2, wrongWords: run.2, length: characters + 1, seconds: seconds,
                                                corrections: run.3, replacements: 2))
        }
        return history
    }
}
