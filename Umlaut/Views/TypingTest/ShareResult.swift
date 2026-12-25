import SwiftUI
import UniformTypeIdentifiers
import UmlautServices

/// The result as a picture, rendered when someone shares it.
struct ResultPicture: Transferable {
    let png: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }
            .suggestedFileName("Tipptest.png")
    }
}

struct ShareResultButton: View {
    let run: TypingRun

    @Environment(TypingHistory.self) private var history
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var picture: UIImage?

    var body: some View {
        Group {
            if let picture, let png = picture.pngData() {
                ShareLink(item: ResultPicture(png: png),
                          preview: SharePreview("\(Int(run.score.netWPM.rounded())) Wörter pro Minute", image: Image(uiImage: picture)))
            } else {
                Button("Teilen", systemImage: "square.and.arrow.up") {}.disabled(true)
            }
        }
        .accessibilityIdentifier("typing-share")
        .task(id: scheme) { picture = render() }
    }

    private func render() -> UIImage? {
        let renderer = ImageRenderer(content: ResultCard(run: run, runs: history.runs, accent: settings.accent)
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, .large))
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

/// 4:5, the format every messenger shows in full.
struct ResultCard: View {
    let run: TypingRun
    let runs: [TypingRun]
    let accent: KeyboardSettings.Accent

    static let size = CGSize(width: 360, height: 450)

    /// The comparison is only worth showing once it can say something.
    private var comparison: KeyboardComparison? {
        let comparison = KeyboardComparison(runs: runs)
        if case .needsRuns = comparison.verdict { return nil }
        return comparison
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Umlaut").fontWeight(.semibold)
                Spacer()
                Text(run.date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
            }
            .font(.system(size: 15))

            Spacer(minLength: 0)

            Text("\(Int(run.score.netWPM.rounded()))")
                .font(.system(size: 164, weight: .semibold, design: .rounded))
                .tracking(-5)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(accent.tint)
                .padding(.leading, -6)
                .padding(.vertical, -22)
            Text("Wörter pro Minute").font(.system(size: 22, weight: .semibold))
            Text(details).font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 4)

            Spacer(minLength: 0)

            if comparison != nil {
                KeyboardComparisonView(runs: runs, accent: accent.tint)
            }
        }
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
        .background(Color(.systemBackground))
    }

    private var details: String {
        let accuracy = run.score.accuracy.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down))
        return "\(accuracy) genau, \(run.keyboard == .umlaut ? "mit Umlaut" : "mit einer anderen Tastatur") getippt"
    }
}

#Preview {
    ResultCard(run: TypingHistory.sample.runs[0], runs: TypingHistory.sample.runs, accent: .blue)
}
