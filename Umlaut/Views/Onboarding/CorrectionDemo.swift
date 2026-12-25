import SwiftUI

/// Shows what the keyboard is about: someone types sloppily, the text comes out right.
struct CorrectionDemo: View {

    private struct Word {
        let typed: String
        let corrected: String
    }

    private static let words = [
        Word(typed: "ichbin", corrected: "Ich bin"),
        Word(typed: "morgne", corrected: "morgen"),
        Word(typed: "in", corrected: "in"),
        Word(typed: "koeln", corrected: "Köln"),
    ]

    @Environment(SettingsStore.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Words that are finished.
    @State private var done = 0
    /// Letters of the current word so far.
    @State private var typed = ""
    @State private var pressed: Character?
    @State private var highlighted: Int?

    var body: some View {
        VStack(spacing: 14) {
            line
                .font(.title2)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, minHeight: 34)
            if !typeSize.isAccessibilitySize {
                KeyboardPreview(look: .init(settings), showsStrip: false, pressed: pressed)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Beispiel: Getippt wird „ichbin morgne in koeln“, im Text steht „Ich bin morgen in Köln.“")
        .task { await play() }
    }

    private var line: some View {
        var text = AttributedString()
        for (index, word) in Self.words.prefix(done).enumerated() {
            var part = AttributedString(word.corrected)
            if index == highlighted { part.foregroundColor = settings.accent.tint }
            text += part + AttributedString(index == Self.words.count - 1 ? "." : " ")
        }
        var current = AttributedString(typed)
        current.foregroundColor = .secondary
        text += current
        if text.characters.isEmpty { text = AttributedString(" ") }
        return Text(text)
    }

    private func play() async {
        guard !reduceMotion else {
            done = Self.words.count
            return
        }
        try? await Task.sleep(for: .seconds(0.8))
        while !Task.isCancelled {
            done = 0
            typed = ""
            for (index, word) in Self.words.enumerated() {
                for letter in word.typed {
                    guard await press(letter) else { return }
                    typed.append(letter)
                }
                guard await press(" ") else { return }
                typed = ""
                done = index + 1
                if word.typed != word.corrected { highlighted = index }
                guard await pause(0.42) else { return }
                withAnimation(.easeOut(duration: 0.4)) { highlighted = nil }
            }
            pressed = nil
            guard await pause(2.6) else { return }
        }
    }

    private func press(_ key: Character) async -> Bool {
        pressed = key
        guard await pause(0.09) else { return false }
        withAnimation(.easeOut(duration: 0.12)) { pressed = nil }
        return await pause(0.05)
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}
