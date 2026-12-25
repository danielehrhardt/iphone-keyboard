import SwiftUI
import UmlautServices

struct TypingTestView: View {

    @State private var model: TypingTestModel
    @State private var isFocused = true
    @State private var active = ActiveKeyboard()

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SettingsStore.self) private var settings
    @Environment(KeyboardSetup.self) private var setup

    init(history: TypingHistory) {
        _model = State(initialValue: TypingTestModel(history: history))
    }

    private var isFlat: Bool { verticalSizeClass == .compact && !(model.phase == .finished && typeSize.isAccessibilitySize) }

    private var isNotCounted: Bool { model.phase == .finished && !model.isValid }

    /// While typing, the sentence and the line below it have to fit above the keyboard.
    private var largestType: DynamicTypeSize {
        model.phase == .finished ? .accessibility5 : isFlat ? .xLarge : .accessibility1
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                let layout = isFlat ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    VStack(spacing: 20) {
                        header
                        if isFlat, model.phase == .finished {
                            VStack(spacing: 10) { actions }.frame(maxWidth: 320).transition(.opacity)
                        }
                    }
                    .frame(width: isFlat && !isNotCounted ? 250 : nil)
                    .padding(.bottom, isFlat ? 0 : 20)
                    if model.phase != .finished {
                        TypingArea(model: model, isFocused: $isFocused)
                            .transition(.opacity)
                    } else if model.isValid {
                        TypingResultDetails(model: model)
                            .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 24)))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, isFlat ? 8 : 24)
                .frame(maxWidth: isFlat ? .infinity : Design.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .dynamicTypeSize(...largestType)
            .scrollBounceBehavior(.basedOnSize)
            .background(Color(model.phase == .finished ? .systemGroupedBackground : .systemBackground))
            .bottomActions(isShown: model.phase == .finished && !isFlat) { actions }
            .navigationTitle("Tipptest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .animation(.smooth(duration: 0.45), value: model.phase)
        .animation(.smooth, value: model.asksForKeyboard)
        .sensoryFeedback(.success, trigger: model.phase) { _, phase in phase == .finished }
        .onChange(of: model.phase) { _, phase in
            if phase == .finished {
                isFocused = false
                AccessibilityNotification.Announcement(model.speed.map { "\($0) Wörter pro Minute" } ?? Self.notCounted).post()
            }
        }
        .onChange(of: isFocused, initial: true) { _, focused in if focused { active.reset() } }
        .onChange(of: model.keyboard) { active.reset() }
        .onChange(of: active.isUmlaut) { _, umlaut in model.isUmlautActive = umlaut }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.interrupt() } }
        .onChange(of: setup.fullAccess == .granted || !setup.isEnabled, initial: true) { _, notices in model.noticesUmlaut = notices }
        .task { await active.watch() }
    }

    // MARK: Header

    private static let notCounted = "Nicht gewertet"

    /// The place of the number. Before the start it holds the choices, so nothing below ever moves.
    private var header: some View {
        ZStack {
            if model.phase == .ready {
                TypingTestChoices(model: model).transition(.opacity)
            } else if isNotCounted {
                VStack(spacing: 8) {
                    Text(Self.notCounted)
                        .font(isFlat ? .title.bold() : .largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(model.wasCutShort ? "Du hast vor dem Ende aufgehört. Der Test wird nicht gespeichert."
                         : "Das war zu kurz für eine ehrliche Zahl. Der Test wird nicht gespeichert.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("typing-not-saved")
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
                .padding(.top, isFlat ? 12 : 32)
                .transition(.opacity)
            } else {
                VStack(spacing: isFlat ? 3 : 6) {
                    SpeedNumber(speed: model.speed)
                    caption
                    if model.phase == .running {
                        ProgressLine(progress: model.progress).padding(.top, isFlat ? 5 : 10)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: model.phase == .finished ? nil : isFlat ? 100 : 184)
    }

    @ViewBuilder
    private var caption: some View {
        HStack(spacing: 6) {
            Text(model.isBest ? "Wörter pro Minute, dein bester Test" : "Wörter pro Minute")
            if model.phase == .running, let left = model.secondsLeft {
                Text("·").accessibilityHidden(true)
                Text("\(left) s").monospacedDigit().accessibilityLabel("Noch \(left) Sekunden")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private var actions: some View {
        Group {
            Button { again() } label: { WideLabel("Nochmal") }
                .primaryButton()
                .accessibilityIdentifier("typing-again")
            Button { again(on: model.keyboard == .umlaut ? .other : .umlaut) } label: {
                WideLabel(model.keyboard == .umlaut ? "Andere Tastatur testen" : "Mit Umlaut testen")
            }
            .secondaryButton()
        }
    }

    private func again(on keyboard: TypingRun.Keyboard? = nil) {
        if let keyboard { model.keyboard = keyboard }
        model.startOver()
        isFocused = true
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Schließen", systemImage: "xmark") { dismiss() }
                .tint(.primary)
                .accessibilityIdentifier("typing-close")
        }
        ToolbarItem(placement: .primaryAction) {
            Group {
                switch model.phase {
                case .ready:
                    Button("Anderer Text", systemImage: "shuffle") { withAnimation(.smooth) { model.startOver() } }
                case .running:
                    Button("Von vorn", systemImage: "arrow.counterclockwise") { model.startOver() }
                case .finished:
                    if let run = model.run, model.isValid, !model.asksForKeyboard { ShareResultButton(run: run) }
                }
            }
            .tint(.primary)
        }
    }
}

// MARK: - Parts

struct SpeedNumber: View {
    var speed: Int?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // Large enough for everyone as it is, so it doesn't grow with the type size. A digit's height below the baseline of the font is empty; the caption moves up into it.
        Text(speed.map(String.init) ?? "–")
            .font(.system(size: verticalSizeClass == .compact ? 68 : 108, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .tracking(-2)
            .foregroundStyle(speed == nil ? .tertiary : .primary)
            .contentTransition(reduceMotion ? .identity : .numericText(value: Double(speed ?? 0)))
            .animation(.smooth(duration: 0.7), value: speed)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.vertical, -14)
            .accessibilityLabel(speed.map { "\($0) Wörter pro Minute" } ?? "Noch keine Messung")
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("typing-speed")
    }
}

private struct ProgressLine: View {
    var progress: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule().fill(.tint).frame(width: max(3, proxy.size.width * progress))
                }
        }
        .frame(maxWidth: 220)
        .frame(height: 3)
        .animation(.linear(duration: 0.12), value: progress)
        .accessibilityHidden(true)
    }
}

private struct TypingTestChoices: View {
    @Bindable var model: TypingTestModel
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        VStack(spacing: verticalSizeClass == .compact ? 8 : 18) {
            Picker("Tastatur", selection: $model.keyboard) {
                Text("Umlaut").tag(TypingRun.Keyboard.umlaut)
                Text("Andere Tastatur").tag(TypingRun.Keyboard.other)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 340)
            .accessibilityIdentifier("typing-keyboard")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) { menus }
                VStack(spacing: 12) { menus }
            }
            .font(.subheadline.weight(.medium))

            hint
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private var menus: some View {
        Menu {
            Picker("Länge", selection: Binding(get: { model.goal }, set: { model.choose($0) })) {
                Text("Ein Satz").tag(TypingSession.Goal.sentence)
                Text("30 Sekunden").tag(TypingSession.Goal.halfMinute)
            }
        } label: {
            menuLabel(model.goal == .sentence ? "Ein Satz" : "30 Sekunden")
        }
        .accessibilityLabel("Länge")
        .accessibilityValue(model.goal == .sentence ? "Ein Satz" : "30 Sekunden")
        .accessibilityIdentifier("typing-goal")
        Menu {
            Picker("Text", selection: Binding(get: { model.texts }, set: { model.choose($0) })) {
                ForEach(TypingTexts.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            menuLabel(model.texts.title)
        }
        .accessibilityLabel("Text")
        .accessibilityValue(model.texts.title)
        .accessibilityIdentifier("typing-texts")
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
    }

    private var hint: Text {
        if model.wasInterrupted { return Text("Du warst kurz weg. Der letzte Versuch zählt nicht.") }
        if model.keyboard == .umlaut { return Text("Schreib den Text ab. Die Zeit läuft ab dem ersten Zeichen.") }
        if model.isUmlautActive { return Text("Gerade ist Umlaut aktiv. Wechsle mit \(Image(systemName: "globe")) zu einer anderen Tastatur.") }
        return Text("Wähle mit \(Image(systemName: "globe")) die Tastatur, die du vergleichen willst.")
    }
}

/// The sentence to type and what has been typed so far.
private struct TypingArea: View {
    var model: TypingTestModel
    @Binding var isFocused: Bool

    @Environment(SettingsStore.self) private var settings
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ScaledMetric(relativeTo: .title3) private var fieldHeight = 82
    @ScaledMetric(relativeTo: .title3) private var lineHeight = 27

    /// In landscape two lines of text and one to type on are all that fits above the keyboard.
    private var isFlat: Bool { verticalSizeClass == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: isFlat ? 7 : 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(target)
                    .font(isFlat ? .title3 : .title2)
                    .lineSpacing(isFlat ? 0 : 3)
                    .accessibilityLabel(model.currentWords.map(\.text).joined(separator: " "))
                    .accessibilityHint("Diesen Text abschreiben")
                    .accessibilityIdentifier("typing-target")
                if let next = model.nextWords, !isFlat {
                    Text(next.map(\.text).joined(separator: " "))
                        .font(.title2)
                        .foregroundStyle(.quaternary)
                        .lineLimit(1)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            KeyboardTextView(text: Binding(get: { model.text }, set: { model.textChanged(to: $0) }), isFocused: $isFocused,
                             keyboard: model.keyboard == .umlaut ? .umlaut : .system,
                             textStyle: isFlat ? .title3 : .title2, accessibilityLabel: "Dein Text",
                             settingsRevision: settings.revision, onlyTyping: true, onReturn: { model.finishByHand() })
                .frame(height: isFlat ? lineHeight : min(fieldHeight, 200))
                .accessibilityIdentifier("typing-field")
        }
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }

    private var target: AttributedString {
        var text = AttributedString()
        for word in model.currentWords {
            var part = AttributedString(word.text)
            switch word.state {
            case .correct:
                part.foregroundColor = .primary
            case .wrong:
                part.foregroundColor = Color(.systemRed)
                part.underlineStyle = Text.LineStyle(pattern: .dot, color: Color(.systemRed))
            case .current:
                part.foregroundColor = settings.accent.tint
                if differentiate { part.underlineStyle = .single }
            case .pending:
                part.foregroundColor = .secondary
            }
            text += part + AttributedString(" ")
        }
        return text
    }
}
