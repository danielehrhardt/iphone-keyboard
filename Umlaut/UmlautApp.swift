import SwiftUI
import UmlautLayout
import UmlautServices

@main
struct UmlautApp: App {

    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .appEnvironment(model)
                .onChange(of: scenePhase) { _, phase in
                    // The keyboard may have been enabled, or have changed something, while we were away.
                    if phase == .active { model.reload() }
                }
        }
    }
}

/// Everything the views share.
@MainActor
@Observable
final class AppModel {
    let settings: SettingsStore
    let setup: KeyboardSetup
    let ai: AISetup
    let words: LearnedWordsModel
    let shortcuts: ShortcutList
    let typing: TypingHistory
    @ObservationIgnored private let clipboard: ClipboardMonitor

    init(shared: KeyboardSettings = .shared, learnedWords: any LearnedWordsSource = PersonalWords()) {
        shared.adoptVersion2()
        settings = SettingsStore(shared)
        setup = KeyboardSetup(settings: shared)
        ai = AISetup(settings: settings)
        let isSample = LaunchOptions.usesSampleData
        words = LearnedWordsModel(source: isSample ? InMemoryLearnedWords.sample : learnedWords)
        shortcuts = isSample ? .sample : ShortcutList()
        typing = isSample ? .sample : .standard
        clipboard = ClipboardMonitor(history: .shared(appGroup: KeyboardSettings.appGroup), settings: shared)
        if LaunchOptions.resetsLearnedWords { words.removeAll() }
    }

    func reload() {
        settings.reload()
        setup.refresh()
        words.reload()
        shortcuts.reload()
        ai.refresh()
        // Expired clips go, and everything once the history is off.
        clipboard.refresh(capturing: false)
    }

    enum Introduction: String, Identifiable {
        case onboarding, whatsNew
        var id: String { rawValue }
    }

    /// What to show before anything else, if at all.
    var introduction: Introduction? {
        if LaunchOptions.showsOnboarding { return .onboarding }
        if LaunchOptions.showsWhatsNew { return .whatsNew }
        if LaunchOptions.skipsIntroduction { return nil }
        // Whoever has the keyboard running knows what it is.
        if settings.onboardingDone || setup.isEnabled { return settings.whatsNewPending ? .whatsNew : nil }
        return .onboarding
    }

    func finishIntroduction() {
        settings.onboardingDone = true
        settings.whatsNewPending = false
    }
}

extension View {
    func appEnvironment(_ model: AppModel) -> some View {
        environment(model.settings)
            .environment(model.setup)
            .environment(model.ai)
            .environment(model.words)
            .environment(model.shortcuts)
            .environment(model.typing)
            .tint(model.settings.accent.tint)
    }

    @MainActor
    func previewEnvironment() -> some View {
        let model = AppModel(shared: KeyboardSettings(defaults: UserDefaults(suiteName: "previews") ?? .standard),
                             learnedWords: InMemoryLearnedWords.sample)
        return environment(model).appEnvironment(model)
    }
}

struct RootView: View {

    enum Tab: Hashable { case start, settings }

    @Environment(AppModel.self) private var model
    @State private var tab: Tab = .start
    @State private var page: SettingsPage?
    @State private var introduction: AppModel.Introduction?
    @State private var hasDecided = false

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { StartView(isSelected: tab == .start) }
                .tabItem { Label("Start", systemImage: "square.and.pencil") }
                .tag(Tab.start)
            SettingsView(page: $page)
                .tabItem { Label("Einstellungen", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .fullScreenCover(isPresented: isShowing(.onboarding)) {
            OnboardingView { finish() }.appEnvironment(model)
        }
        .sheet(isPresented: isShowing(.whatsNew), onDismiss: model.finishIntroduction) {
            WhatsNewView { introduction = nil }.appEnvironment(model)
        }
        .onAppear {
            guard !hasDecided else { return }
            hasDecided = true
            introduction = model.introduction
            if introduction == nil, model.setup.isEnabled { model.settings.onboardingDone = true }
        }
        // The keyboard's "hold . → gear" opens the app on its settings.
        .onOpenURL { url in
            if AppURL.isSettings(url) { tab = .settings }
        }
    }

    private func isShowing(_ wanted: AppModel.Introduction) -> Binding<Bool> {
        Binding(get: { introduction == wanted }, set: { if !$0, introduction == wanted { introduction = nil } })
    }

    private func finish() {
        model.finishIntroduction()
        introduction = nil
    }
}

#Preview {
    RootView().previewEnvironment()
}
