import SwiftUI
import UmlautServices

/// The way in: what the keyboard does, switching it on, and typing with it right away.
struct OnboardingView: View {

    enum Step: Hashable { case welcome, enable, type }

    /// Opened from the start screen to switch the keyboard on, without the welcome.
    var startsAt: Step = .welcome
    var onDone: () -> Void

    @Environment(KeyboardSetup.self) private var setup
    @State private var step: Step?

    private var current: Step { step ?? startsAt }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            switch current {
            case .welcome:
                WelcomePage { go(to: setup.isEnabled ? .type : .enable) }
            case .enable:
                EnablePage(onDone: { go(to: .type) }, onSkip: onDone)
            case .type:
                FirstWordsPage(onDone: onDone)
            }
        }
        .transition(.opacity)
        .interactiveDismissDisabled(startsAt == .welcome)
    }

    private func go(to next: Step) {
        withAnimation(.smooth(duration: 0.35)) { step = next }
    }
}

// MARK: - What it does

private struct WelcomePage: View {
    var onNext: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var isFlat: Bool { verticalSizeClass == .compact && !typeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            VStack(alignment: isFlat ? .leading : .center, spacing: isFlat ? 22 : 32) {
                title
                if !isFlat { CorrectionDemo() }
                features
            }
            .padding(.horizontal, 28)
            .padding(.top, isFlat ? 24 : 44)
            .padding(.bottom, 24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .centersShortContent(sizeClass == .regular)
        .scrollBounceBehavior(.basedOnSize)
        .bottomActions(columnWidth: isFlat ? 310 : 250) {
            Button(action: onNext) { WideLabel("Weiter") }
                .primaryButton()
                .accessibilityIdentifier("onboarding-next")
        } above: {
            if isFlat { CorrectionDemo() }
        }
    }

    private var title: some View {
        VStack(alignment: isFlat ? .leading : .center, spacing: 8) {
            Text("Willkommen bei Umlaut")
                .font(isFlat ? .title.bold() : .largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Die Tastatur für alle, die Deutsch schreiben.")
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(isFlat ? .leading : .center)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: isFlat ? 14 : 22) {
            FeatureRow(symbol: "text.badge.checkmark", title: "Tipp einfach drauflos",
                       detail: "Umlaut korrigiert Tippfehler und vergessene Leerzeichen.")
            FeatureRow(symbol: "character.bubble", title: "Deutsch und Englisch",
                       detail: "Beides im selben Satz, ohne umzuschalten.")
            FeatureRow(symbol: "lock", title: "Bleibt auf deinem Gerät",
                       detail: "Kein Konto, kein Server, keine Auswertung.")
        }
    }
}

// MARK: - Switching it on

private struct EnablePage: View {
    var onDone: () -> Void
    var onSkip: () -> Void

    @Environment(KeyboardSetup.self) private var setup
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var openedSettings = false
    @State private var cameBack = false

    private var isFlat: Bool { verticalSizeClass == .compact }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: isFlat ? 20 : 32) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tastatur einschalten")
                        .font(isFlat ? .title.bold() : .largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Das geht nur in den iOS-Einstellungen.")
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)

                SetupSteps(isDone: setup.isEnabled)

                if cameBack, !setup.isEnabled {
                    Label("Umlaut ist noch nicht eingeschaltet.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }

                FullAccessNote()
            }
            .padding(.horizontal, 24)
            .padding(.top, isFlat ? 24 : 44)
            .padding(.bottom, 24)
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .centersShortContent(sizeClass == .regular)
        .scrollBounceBehavior(.basedOnSize)
        .bottomActions {
            Button {
                openedSettings = true
                setup.openSystemSettings()
            } label: { WideLabel("iOS-Einstellungen öffnen") }
                .primaryButton()
                .accessibilityIdentifier("open-settings")
            Button(action: onSkip) { WideLabel("Später") }
                .secondaryButton()
                .accessibilityIdentifier("onboarding-skip")
        }
        .task { await setup.watch() }
        .task(id: setup.isEnabled) {
            // A moment to see the check marks before moving on.
            guard setup.isEnabled else { return }
            try? await Task.sleep(for: .seconds(0.9))
            if !Task.isCancelled { onDone() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, openedSettings else { return }
            setup.refresh()
            withAnimation { cameBack = true }
        }
        .sensoryFeedback(.success, trigger: setup.isEnabled) { _, enabled in enabled }
        .animation(.smooth, value: setup.isEnabled)
    }
}

// MARK: - First words

/// The keyboard is on, but another one often comes up first; switching once is the last hurdle.
/// Without full access the app can't see which one is showing, so it doesn't claim to know.
private struct FirstWordsPage: View {
    var onDone: () -> Void

    @Environment(SettingsStore.self) private var settings
    @State private var text = ""
    @State private var isFocused = true
    @State private var active = ActiveKeyboard()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 24)
                .padding(.top, verticalSizeClass == .compact ? 12 : 32)
                .padding(.bottom, 12)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .bottomActions {
            Button(action: onDone) { WideLabel("Fertig") }
                .primaryButton()
                .accessibilityIdentifier("onboarding-done")
        }
        // The text field has to stay in sight above the keyboard.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .animation(.smooth, value: active.isUmlaut)
        .onChange(of: isFocused, initial: true) { _, focused in if focused { active.reset() } }
        .task { await active.watch() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(active.isUmlaut ? "Das ist Umlaut" : "Schreib mit Umlaut")
                    .font(typeSize.isAccessibilitySize || verticalSizeClass == .compact ? .title2.bold() : .largeTitle.bold())
                    .contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Group {
                    if active.isUmlaut {
                        Text("Schreib etwas, ruhig schnell und ungenau.")
                    } else {
                        Text("Erscheint eine andere Tastatur, halte unten \(Image(systemName: "globe")) gedrückt und wähle Umlaut.")
                    }
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            KeyboardTextView(text: $text, isFocused: $isFocused, keyboard: .system,
                             accessibilityLabel: "Textfeld zum Ausprobieren", settingsRevision: settings.revision)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Dein erster Text").font(.title3).foregroundStyle(.tertiary).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .frame(height: verticalSizeClass == .compact || typeSize.isAccessibilitySize ? 48 : 120)
                .card()
        }
    }
}

#Preview {
    OnboardingView(onDone: {})
        .previewEnvironment()
}
