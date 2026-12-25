import SwiftUI
import UmlautServices

/// The first tab: a place to write with Umlaut, and the typing test.
struct StartView: View {
    /// Whether this is the tab on screen.
    var isSelected = true

    @Environment(KeyboardSetup.self) private var setup
    @Environment(TypingHistory.self) private var history
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var isTesting = false
    @State private var isSettingUp = false
    @State private var isWriting = false

    var body: some View {
        GeometryReader { proxy in
            // The keyboard makes the space lower, not the screen.
            let height = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            // Side by side only where both stay comfortably wide and there is no room below.
            let isWide = proxy.size.width >= 900 && proxy.size.width > height && !typeSize.isAccessibilitySize
            ScrollView {
                VStack(spacing: 20) {
                    if status != .complete {
                        StatusCard(status: status, onSetUp: { isSettingUp = true })
                            .transition(.opacity)
                    }
                    // One layout that changes, not two views: turning an iPad must not take the text away.
                    let cards = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 20)) : AnyLayout(VStackLayout(spacing: 20))
                    cards {
                        WritingCard(isFocused: $isWriting, fillsHeight: isWide)
                        TypingTestCard(fillsHeight: isWide) { isTesting = true }
                            .fades(isWriting)
                    }
                    .fixedSize(horizontal: false, vertical: isWide)
                }
                .padding(.horizontal, sizeClass == .regular ? 28 : 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .frame(maxWidth: isWide ? 1040 : Design.readableWidth + 56)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { isWriting = false }
                .animation(.smooth, value: status)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // Also below the keyboard, which is not opaque.
        .background { Color(.systemGroupedBackground).ignoresSafeArea() }
        // On an iPad the tabs are at the top, where no keyboard covers them.
        .toolbar(isWriting && (Device.isPhone || sizeClass == .compact) ? .hidden : .automatic, for: .tabBar)
        .navigationTitle("Umlaut")
        // A large title sits at the edge of the screen, far from the cards in its middle.
        .navigationBarTitleDisplayMode(sizeClass == .regular ? .inline : .automatic)
        .fullScreenCover(isPresented: $isTesting) {
            TypingTestView(history: history)
        }
        .sheet(isPresented: $isSettingUp) {
            OnboardingView(startsAt: .enable) { isSettingUp = false }
        }
        .onChange(of: isTesting) { _, testing in if testing { isWriting = false } }
        // The keyboard's way to the settings leads out of whatever is open here.
        .onChange(of: isSelected) { _, selected in
            guard !selected else { return }
            isTesting = false
            isSettingUp = false
            isWriting = false
        }
    }

    private var status: StatusCard.Status {
        if !setup.isEnabled { return .off }
        if setup.fullAccess == .missing, !setup.isFullAccessHintDismissed { return .noFullAccess }
        return .complete
    }
}

private extension View {
    /// iOS lets the app shine through the keyboard, so nothing may lie under it. What fades keeps
    /// its place: the card being written on doesn't move.
    func fades(_ isAway: Bool) -> some View {
        opacity(isAway ? 0 : 1)
            .accessibilityHidden(isAway)
            .animation(.smooth(duration: 0.3), value: isAway)
    }
}

/// Only there while something is missing.
private struct StatusCard: View {
    enum Status { case off, noFullAccess, complete }

    let status: Status
    var onSetUp: () -> Void

    @Environment(KeyboardSetup.self) private var setup
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if status == .off {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                text("Umlaut ist noch aus", "Bisher funktioniert Umlaut nur in dieser App.")
                Button("Einschalten", action: onSetUp)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .foregroundStyle(settings.accent.onTint)
                    .fixedSize()
                    .accessibilityIdentifier("set-up-keyboard")
            }
            .card()
        } else {
            VStack(alignment: .leading, spacing: 14) {
                text("Vollen Zugriff erlauben", "Dann \(Device.isPhone ? "vibriert die Tastatur beim Tippen und kennt" : "kennt die Tastatur") deine Kürzel und Einstellungen. Sie merkt sich auch, was du kopierst; das kannst du abschalten.")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) { accessActions }
                    VStack(alignment: .leading, spacing: 12) { accessActions }
                }
            }
            .card()
        }
    }

    private func text(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var accessActions: some View {
        Button("iOS-Einstellungen öffnen") { setup.openSystemSettings() }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        Button("Nicht jetzt") { setup.dismissFullAccessHint() }
            .accessibilityIdentifier("dismiss-full-access")
    }
}

/// A sheet of paper with the real keyboard.
private struct WritingCard: View {
    @Binding var isFocused: Bool
    /// As tall as the card next to it.
    var fillsHeight = false

    @Environment(SettingsStore.self) private var settings
    @State private var text = ""
    @State private var didCopy = false
    @SceneStorage("writing-tip") private var tip = 0
    @ScaledMetric(relativeTo: .title3) private var scaledHeight = 78

    private var height: CGFloat { Device.isPhone ? min(scaledHeight, 200) : 320 }

    private var tips: [String] {
        (settings.commaKey && settings.emojiOnCommaKey ? ["Halte das Komma für Emojis."] : []) + [
            "Du kannst auch wischen: von Buchstabe zu Buchstabe, ohne den Finger zu heben.",
            "Halte die Leertaste gedrückt und zieh, um den Cursor zu bewegen.",
            "Die Löschtaste direkt nach einer Korrektur holt zurück, was du getippt hast.",
            "Halte das S für ein ß.",
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            KeyboardTextView(text: $text, isFocused: $isFocused, keyboard: LaunchOptions.usesSystemKeyboard ? .system : .umlaut,
                             accessibilityLabel: "Textfeld", settingsRevision: settings.revision)
                .frame(minHeight: height, maxHeight: fillsHeight ? .infinity : height)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Schreib etwas")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            Divider().padding(.vertical, 14)
            footer
                .font(.subheadline)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        }
        .card()
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }

    @ViewBuilder
    private var footer: some View {
        if text.isEmpty {
            Button {
                withAnimation(.smooth) { tip = (tip + 1) % tips.count }
            } label: {
                Text(tips[tip % tips.count])
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Tippen zeigt den nächsten Hinweis")
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { count; Spacer(minLength: 0); actions }
                VStack(alignment: .leading, spacing: 8) { count; HStack(spacing: 20) { actions } }
                VStack(alignment: .leading, spacing: 8) { count; actions }
            }
            .lineLimit(1)
            .task(id: didCopy) {
                guard didCopy else { return }
                try? await Task.sleep(for: .seconds(1.5))
                didCopy = false
            }
        }
    }

    private var count: some View {
        Text("\(wordCount) \(wordCount == 1 ? "Wort" : "Wörter")")
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    @ViewBuilder
    private var actions: some View {
        Button(didCopy ? "Kopiert" : "Kopieren") {
            UIPasteboard.general.string = text
            didCopy = true
        }
        Button("Löschen") { text = "" }
    }

    private var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Where you stand, and the way into the typing test.
private struct TypingTestCard: View {
    /// As tall as the card next to it.
    var fillsHeight = false
    var onStart: () -> Void

    @Environment(TypingHistory.self) private var history

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("Tipptest").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if !history.runs.isEmpty {
                    NavigationLink("Alle Tests") { TypingRunsView() }.font(.subheadline)
                }
            }
            if history.runs.isEmpty {
                Text("Schreib einen Satz ab und sieh, wie viele Wörter du pro Minute schaffst. Mit Umlaut und mit jeder anderen Tastatur.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                KeyboardComparisonView(runs: history.runs)
            }
            if fillsHeight { Spacer(minLength: 0) }
            Button(action: onStart) { WideLabel(history.runs.isEmpty ? "Test starten" : "Neuer Test") }
                .primaryButton()
                .accessibilityIdentifier("start-typing-test")
        }
        .frame(maxHeight: fillsHeight ? .infinity : nil)
        .card()
    }
}

#Preview {
    NavigationStack { StartView() }.previewEnvironment()
}
