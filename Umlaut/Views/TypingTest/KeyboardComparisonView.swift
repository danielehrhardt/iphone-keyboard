import SwiftUI
import UmlautServices

extension KeyboardComparison {
    /// What the numbers say, whoever wins. A shared picture speaks for the one who sends it.
    func sentence(isShared: Bool = false) -> String {
        let write = isShared ? "schreibe ich" : "schreibst du"
        return switch verdict {
        case .faster(.umlaut, let percent): "Mit Umlaut \(write) \(percent)\u{A0}% schneller."
        case .faster(.other, let percent): "Mit der anderen Tastatur \(write) \(percent)\u{A0}% schneller."
        case .even: "Beide Tastaturen sind für \(isShared ? "mich" : "dich") gleich schnell."
        case .needsRuns(let umlaut, let other):
            if umlaut > 0, other > 0 {
                "Nach drei Tests mit jeder Tastatur siehst du hier, welche für dich schneller ist."
            } else if other > 0 {
                "Für den Vergleich \(Self.missing(other)) mit einer anderen Tastatur."
            } else {
                "Für den Vergleich \(Self.missing(umlaut)) mit Umlaut."
            }
        }
    }

    private static func missing(_ count: Int) -> String {
        count == 1 ? "fehlt noch ein Test" : "fehlen noch \(count == 2 ? "zwei" : "drei") Tests"
    }
}

extension TypingRun.Keyboard {
    var title: String { self == .umlaut ? "Umlaut" : "Andere" }
}

/// Every recent test as a dot on one scale, a line per keyboard, the middle one large. Shows how much
/// the runs scatter, which a bare average would hide.
struct KeyboardComparisonView: View {
    let runs: [TypingRun]
    /// Only for the shared picture, which has no tint of its own.
    var accent: Color?

    @Environment(\.dynamicTypeSize) private var typeSize

    private var comparison: KeyboardComparison { KeyboardComparison(runs: runs) }

    private var scale: ClosedRange<Double> {
        let speeds = TypingRun.Keyboard.allCases.flatMap(speeds)
        guard let low = speeds.min(), let high = speeds.max() else { return 0...60 }
        let padding = max(4, (high - low) * 0.08)
        return max(0, low - padding)...(high + padding)
    }

    private func speeds(on keyboard: TypingRun.Keyboard) -> [Double] {
        runs.filter { $0.keyboard == keyboard }.sorted { $0.date > $1.date }
            .prefix(KeyboardComparison.recentRuns).map(\.score.netWPM)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 6) {
                ForEach(TypingRun.Keyboard.allCases, id: \.self) { keyboard in
                    if let side = comparison.side(keyboard) { row(keyboard, side) }
                }
            }
            Text(comparison.sentence(isShared: accent != nil))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ keyboard: TypingRun.Keyboard, _ side: KeyboardComparison.Side) -> some View {
        HStack(spacing: 12) {
            Text(keyboard.title)
                .font(.subheadline)
                .frame(width: typeSize.isAccessibilitySize ? nil : 62, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                DotStrip(speeds: speeds(on: keyboard), median: side.median, scale: scale, isFilled: keyboard == .umlaut, accent: accent)
                    .frame(height: 30)
            } else {
                Spacer(minLength: 0)
            }
            Text("\(Int(side.median.rounded()))")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .frame(minWidth: 34, alignment: .trailing)
        }
        .accessibilityElement()
        .accessibilityLabel(keyboard == .umlaut ? "Umlaut" : "Andere Tastatur")
        .accessibilityValue("\(Int(side.median.rounded())) Wörter pro Minute, Mitte aus \(side.count) Tests")
    }
}

private struct DotStrip: View {
    let speeds: [Double]
    let median: Double
    let scale: ClosedRange<Double>
    /// Filled for Umlaut, a ring for the other one: they differ in shape, not only in colour.
    let isFilled: Bool
    let accent: Color?

    var body: some View {
        GeometryReader { proxy in
            let middle = proxy.size.height / 2
            let position = { (speed: Double) in
                8 + (speed - scale.lowerBound) / max(scale.upperBound - scale.lowerBound, 1) * (proxy.size.width - 16)
            }
            Capsule().fill(.quaternary)
                .frame(height: 1)
                .position(x: proxy.size.width / 2, y: middle)
            // Dots under the ring would show through its middle.
            ForEach(Array(speeds.filter { isFilled || abs(position($0) - position(median)) > 8 }.enumerated()), id: \.offset) { _, speed in
                Circle().fill(color.opacity(0.35))
                    .frame(width: 7, height: 7)
                    .position(x: position(speed), y: middle)
            }
            Group {
                if isFilled {
                    Circle().fill(color)
                } else {
                    Circle().strokeBorder(color, lineWidth: 3.5)
                }
            }
            .frame(width: 16, height: 16)
            .position(x: position(median), y: middle)
        }
    }

    private var color: Color { isFilled ? (accent ?? .accentColor) : .secondary }
}
