import SwiftUI
import UmlautLayout
import UmlautServices

enum SettingsPage: String, Hashable, CaseIterable {
    case languages, typing, appearance, feedback
    case shortcuts, learnedWords, clipboard, ai
    case tapMap
    case privacy, sources

    @MainActor var title: String {
        switch self {
        case .languages: "Sprachen"
        case .typing: "Tippen"
        case .appearance: "Aussehen"
        case .feedback: Device.isPhone ? "Haptik und Ton" : "Ton"
        case .shortcuts: "Kürzel"
        case .learnedWords: "Gelernte Wörter"
        case .clipboard: "Zwischenablage"
        case .ai: "KI"
        case .tapMap: "Trefferbild"
        case .privacy: "Datenschutz"
        case .sources: "Quellen und Lizenzen"
        }
    }

    var symbol: String {
        switch self {
        case .languages: "character.bubble"
        case .typing: "keyboard"
        case .appearance: "paintpalette"
        case .feedback: "speaker.wave.2"
        case .shortcuts: "text.insert"
        case .learnedWords: "character.book.closed"
        case .clipboard: "doc.on.clipboard"
        case .ai: "sparkles"
        case .tapMap: "hand.tap"
        case .privacy: "hand.raised"
        case .sources: "books.vertical"
        }
    }
}

/// A list of pages; next to the page itself where there is room for both.
struct SettingsView: View {

    @Environment(SettingsStore.self) private var settings
    @Environment(ShortcutList.self) private var shortcuts
    @Environment(LearnedWordsModel.self) private var words
    @Environment(AISetup.self) private var ai
    @Environment(\.horizontalSizeClass) private var sizeClass

    @Binding var page: SettingsPage?

    var body: some View {
        @Bindable var settings = settings
        NavigationSplitView {
            List(selection: $page) {
                Section {
                    row(.languages, value: settings.languages.map(\.settingsTitle).joined(separator: ", "))
                    row(.typing)
                    row(.appearance)
                    row(.feedback)
                }
                Section {
                    row(.shortcuts, value: count(shortcuts.shortcuts.count))
                    row(.learnedWords, value: count(words.words.count))
                    row(.clipboard, value: settings.clipboardHistory ? settings.clipboardRetention.title : "Aus")
                    row(.ai, value: ai.status)
                }
                Section { row(.tapMap) }
                Section {
                    row(.privacy)
                    row(.sources)
                }
                Section {
                    Toggle("Justin-Modus", isOn: $settings.justinMode)
                } footer: {
                    Text("Jedes getippte oder gewischte Wort wird zu „Justin“ – ohne Ausnahme, in jedem Textfeld.")
                }
                Section {} footer: {
                    Text("Umlaut \(Self.version)").frame(maxWidth: .infinity)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Einstellungen")
            .navigationSplitViewColumnWidth(min: 300, ideal: 350)
        } detail: {
            NavigationStack {
                if let page { content(page) }
            }
            .id(page)
        }
        .navigationSplitViewStyle(.balanced)
        .background(Color(.systemGroupedBackground), ignoresSafeAreaEdges: .all)
        .onChange(of: sizeClass, initial: true) { _, size in
            if size == .regular, page == nil { page = .languages }
        }
        .onAppear {
            shortcuts.reload()
            words.reload()
            ai.refresh()
        }
    }

    @ViewBuilder
    private func content(_ page: SettingsPage) -> some View {
        switch page {
        case .languages: LanguageSettingsView()
        case .typing: TypingSettingsView()
        case .appearance: AppearanceSettingsView()
        case .feedback: FeedbackSettingsView()
        case .shortcuts: ShortcutsView()
        case .learnedWords: LearnedWordsView()
        case .clipboard: ClipboardHistoryView()
        case .ai: AISettingsView()
        case .tapMap: TapMapView()
        case .privacy: PrivacyView()
        case .sources: SourcesView()
        }
    }

    private func row(_ page: SettingsPage, value: String? = nil) -> some View {
        NavigationLink(value: page) {
            SettingsRow(symbol: page.symbol, title: page.title, value: value)
        }
        .accessibilityIdentifier("settings-\(page.rawValue)")
    }

    private func count(_ count: Int) -> String? { count == 0 ? nil : count.formatted() }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}

private struct SettingsRow: View {
    let symbol: String
    let title: String
    var value: String?

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        // With very large type the symbol would take the room the words need.
        if typeSize.isAccessibilitySize { row.labelStyle(.titleOnly) } else { row }
    }

    private var row: some View {
        Label {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Text(title)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if let value {
                    Text(value).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                }
            }
        } icon: {
            // On the selected row of an iPad the tint is the background.
            Image(systemName: symbol).foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
        }
        .accessibilityElement(children: .combine)
    }
}

extension KeyboardLanguage {
    /// The language's name in the app, which speaks German.
    var settingsTitle: String {
        switch self {
        case .german: "Deutsch"
        case .english: "Englisch"
        }
    }

    var layoutTitle: String { self == .german ? "QWERTZ" : "QWERTY" }
}

// MARK: - Languages

struct LanguageSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                ForEach(KeyboardLanguage.allCases) { language in
                    Toggle(language.settingsTitle, isOn: Binding(get: { settings.languages.contains(language) },
                                                                 set: { settings.setLanguage(language, enabled: $0) }))
                        .disabled(settings.languages == [language])
                        .accessibilityIdentifier("language-\(language.rawValue)")
                }
            } header: {
                Text("Umlaut versteht")
            } footer: {
                Text(settings.languages.count > 1
                     ? "Beide Sprachen gelten gleichzeitig, auch mitten im Satz. Umschalten musst du nicht."
                     : "Schalte beide ein, wenn du manchmal die Sprache wechselst. Sie gelten dann gleichzeitig.")
            }

            Section {
                KeyboardPreview(look: .init(settings), showsStrip: false)
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .animation(.smooth, value: settings.germanUmlautKeys)
            } header: {
                Text("Buchstaben")
            }

            Section {
                Picker("Anordnung", selection: $settings.layoutLanguage) {
                    ForEach(KeyboardLanguage.allCases) { Text($0.layoutTitle).tag($0) }
                }
                .accessibilityIdentifier("layout-language")
                Toggle("Tasten für Ü, Ö und Ä", isOn: $settings.germanUmlautKeys)
                    .disabled(settings.layoutLanguage != .german)
                    .accessibilityIdentifier("german-umlaut-keys")
            } footer: {
                Text(settings.layoutLanguage == .german && settings.germanUmlautKeys
                     ? "Die Anordnung ändert nur die Tasten, nicht die Sprachen."
                     : "Ohne eigene Tasten sind die übrigen breiter. Ü, Ö und Ä liegen dann unter U, O und A: gedrückt halten, oder einfach u, o und a tippen und korrigieren lassen.")
            }
        }
        .navigationTitle("Sprachen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Typing

struct TypingSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Autokorrektur", isOn: $settings.autocorrect)
                Toggle("Vorschläge", isOn: $settings.predictions)
            } footer: {
                Text("Hat Umlaut etwas falsch korrigiert, tippe direkt danach auf Löschen. Dann steht wieder da, was du getippt hast, und dieses Wort bleibt künftig in Ruhe.")
            }
            Section {
                Toggle("Wischen", isOn: $settings.swipeTyping)
            } footer: {
                Text("Zieh den Finger von Buchstabe zu Buchstabe, ohne ihn zu heben.")
            }
            Section {
                Toggle("Automatisch großschreiben", isOn: $settings.autoCapitalize)
                Toggle("Zweimal Leerzeichen setzt Punkt", isOn: $settings.doubleSpacePeriod)
            }
            Section {
                Toggle("Kommataste", isOn: $settings.commaKey)
                Toggle("Emojis auf der Kommataste", isOn: $settings.emojiOnCommaKey)
                    .disabled(!settings.commaKey)
                Toggle("Zahlen durch Halten", isOn: $settings.longPressNumbers)
            } header: {
                Text("Tasten")
            } footer: {
                Text("Halte das Komma für Emojis, die oberste Reihe für Zahlen.")
            }
        }
        .navigationTitle("Tippen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Haptics and sound

struct FeedbackSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            if Device.isPhone {
                Section {
                    Toggle("Haptik", isOn: $settings.haptics)
                } footer: {
                    Text("Ein leichtes Klopfen bei jeder Taste. Dafür braucht die Tastatur vollen Zugriff.")
                }
            }
            Section {
                Toggle("Tastentöne", isOn: $settings.sound)
            } footer: {
                Text("Nur zu hören, wenn dein Gerät nicht stummgeschaltet ist.")
            }
        }
        .navigationTitle(SettingsPage.feedback.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
