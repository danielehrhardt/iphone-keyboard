import SwiftUI
import UmlautServices

/// Everything below the number once a test is over that counts.
struct TypingResultDetails: View {
    var model: TypingTestModel

    @Environment(TypingHistory.self) private var history

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let run = model.run {
                if model.asksForKeyboard {
                    KeyboardQuestion { model.answer($0) }.card().transition(.opacity)
                }
                VStack(alignment: .leading, spacing: 18) {
                    ScoreFigures(score: run.score)
                    if !model.mistakes.isEmpty {
                        Divider()
                        MistakeList(mistakes: model.mistakes)
                    }
                }
                .card()

                VStack(alignment: .leading, spacing: 14) {
                    Text("Deine Tastaturen").font(.headline).accessibilityAddTraits(.isHeader)
                    KeyboardComparisonView(runs: history.runs)
                }
                .card()

                Text("Fünf Zeichen zählen als ein Wort, falsche Wörter werden abgezogen. Die Ergebnisse bleiben auf deinem Gerät.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct KeyboardQuestion: View {
    var onAnswer: (TypingRun.Keyboard) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welche Tastatur war das?").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Ohne vollen Zugriff sieht die App das nicht. Erst mit deiner Antwort zählt der Test.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { answers }
                VStack(spacing: 10) { answers }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
    }

    @ViewBuilder
    private var answers: some View {
        Button { onAnswer(.umlaut) } label: { Text("Umlaut").frame(maxWidth: .infinity) }
            .accessibilityIdentifier("answer-umlaut")
        Button { onAnswer(.other) } label: { Text("Eine andere").frame(maxWidth: .infinity) }
            .accessibilityIdentifier("answer-other")
    }
}

/// Accuracy, gross speed where it differs, and corrections in a row; below each other with very large type.
private struct ScoreFigures: View {
    let score: TypingScore

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize >= .xxxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            figure(score.accuracy.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down)), "Genauigkeit")
            if score.grossWPM.rounded() != score.netWPM.rounded() {
                figure("\(Int(score.grossWPM.rounded()))", "ohne Abzug")
            }
            figure("\(score.corrections)", score.corrections == 1 ? "Korrektur" : "Korrekturen")
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct MistakeList: View {
    let mistakes: [TextComparison.Mistake]
    private static let limit = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(mistakes.prefix(Self.limit).enumerated()), id: \.offset) { _, mistake in
                text(for: mistake).fixedSize(horizontal: false, vertical: true)
            }
            if mistakes.count > Self.limit {
                Text("und \(mistakes.count - Self.limit) weitere").foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
    }

    private func text(for mistake: TextComparison.Mistake) -> Text {
        if mistake.typed.isEmpty { return Text("\(Text(mistake.expected).fontWeight(.semibold)) \(Text("fehlt").foregroundStyle(.secondary))") }
        if mistake.expected.isEmpty { return Text("\(wrong(mistake.typed)) \(Text("ist zu viel").foregroundStyle(.secondary))") }
        return Text("\(wrong(mistake.typed)) \(Text("statt").foregroundStyle(.secondary)) \(Text(mistake.expected).fontWeight(.semibold))")
    }

    private func wrong(_ typed: String) -> Text {
        Text(typed).fontWeight(.semibold).foregroundStyle(Color(.systemRed))
    }
}

/// Every test, newest first.
struct TypingRunsView: View {
    @Environment(TypingHistory.self) private var history
    @State private var isConfirmingDeletion = false

    var body: some View {
        List {
            ForEach(history.runs) { run in
                HStack(spacing: 14) {
                    Text("\(Int(run.score.netWPM.rounded()))")
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .frame(minWidth: 40, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.keyboard == .umlaut ? "Umlaut" : "Andere Tastatur")
                        Text("\(run.date.formatted(date: .abbreviated, time: .shortened)), \(run.score.accuracy.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down))) genau")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("\(Int(run.score.netWPM.rounded())) Wörter pro Minute, \(run.keyboard == .umlaut ? "Umlaut" : "andere Tastatur")")
                .accessibilityValue(run.date.formatted(date: .abbreviated, time: .shortened))
                .swipeActions {
                    Button("Löschen", systemImage: "trash", role: .destructive) { history.remove(run) }
                }
            }
        }
        .navigationTitle("Alle Tests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !history.runs.isEmpty {
                Button("Alle löschen", systemImage: "trash") { isConfirmingDeletion = true }.tint(.primary)
            }
        }
        .confirmationDialog("Alle Tests löschen?", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
            Button("Alle löschen", role: .destructive) { history.removeAll() }
        }
        .overlay {
            if history.runs.isEmpty {
                ContentUnavailableView("Keine Tests", systemImage: "gauge.with.needle", description: Text("Hier stehen deine Tipptests."))
            }
        }
    }
}
