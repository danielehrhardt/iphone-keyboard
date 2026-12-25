import SwiftUI
import UmlautServices

/// Keys per provider, the default model, one model per feature and the two that run while typing.
struct AISettingsView: View {

    @Environment(SettingsStore.self) private var settings
    @Environment(AISetup.self) private var ai

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("KI in der Tastatur", isOn: $settings.aiEnabled)
                    .accessibilityIdentifier("ai-enabled")
            } footer: {
                Text("Korrigieren, umformulieren, weiterschreiben, übersetzen. Du brauchst dafür einen Schlüssel von einem der Anbieter und rechnest direkt mit ihm ab. An ihn geht, was du bearbeiten lässt: deine Auswahl oder bis zu 2.000 Zeichen vor dem Cursor. Von selbst schickt Umlaut nichts, außer du schaltest das später ein.")
            }

            if settings.aiEnabled {
                Section {
                    ForEach(AIProvider.allCases) { provider in
                        NavigationLink { AIProviderKeyView(provider: provider) } label: { providerRow(provider) }
                            .accessibilityIdentifier("ai-provider-\(provider.rawValue)")
                    }
                } header: {
                    Text("Anbieter")
                } footer: {
                    if let error = ai.keyError { Text(error).foregroundStyle(.red) }
                }

                if !ai.configuredProviders.isEmpty {
                    Section {
                        NavigationLink {
                            AIModelPickerView(title: "Modell", selection: $settings.aiDefaultModel, allowsDefault: false)
                        } label: {
                            LabeledContent("Modell", value: settings.aiDefaultModel?.title ?? "Wählen")
                        }
                        .accessibilityIdentifier("ai-default-model")
                        NavigationLink("Modelle je Funktion") { AIFeatureModelsView() }
                    }

                    Section {
                        Toggle(isOn: $settings.aiAutocorrect) {
                            label("Fertige Sätze prüfen", "Schickt jeden Satz, sobald er fertig ist.")
                        }
                        .accessibilityIdentifier("ai-autocorrect")
                        Toggle(isOn: $settings.aiSuggestions) {
                            label("Weiterschreiben vorschlagen", "Schickt nach kurzen Pausen bis zu 2.000 Zeichen vor dem Cursor, auch wenn jemand anders sie geschrieben hat.")
                        }
                        .accessibilityIdentifier("ai-suggestions")
                    } header: {
                        Text("Beim Tippen")
                    } footer: {
                        Text("Beides geht ohne Nachfrage an den Anbieter und kostet dort Geld. In Feldern für Passwörter, Adressen und Nummern passiert es nicht, wenn die App sie so gekennzeichnet hat. Vorschläge erscheinen über den Tasten; eingesetzt wird nur, was du antippst.")
                    }
                }
            }
        }
        .animation(.smooth, value: settings.aiEnabled)
        .navigationTitle("KI")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { ai.refresh() }
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func providerRow(_ provider: AIProvider) -> some View {
        LabeledContent {
            if ai.configuredProviders.contains(provider) {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint).accessibilityLabel("Schlüssel hinterlegt")
            } else {
                Text("Kein Schlüssel")
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.title)
                Text(provider.family).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// A model of its own for each feature.
private struct AIFeatureModelsView: View {
    @Environment(AISetup.self) private var ai

    var body: some View {
        List {
            Section {
                ForEach(AIFeature.allCases) { feature in
                    NavigationLink {
                        AIModelPickerView(title: feature.title,
                                          selection: Binding(get: { ai.model(for: feature) }, set: { ai.setModel($0, for: feature) }),
                                          allowsDefault: true)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feature.title)
                            Text(ai.model(for: feature)?.title ?? "Wie eingestellt").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Zum Korrigieren und Weiterschreiben passt ein schnelles Modell, zum Umformulieren und Antworten ein starkes.")
            }
        }
        .navigationTitle("Modelle je Funktion")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Key entry

/// One provider's key: enter or paste it, test it, remove it.
struct AIProviderKeyView: View {
    let provider: AIProvider

    @Environment(AISetup.self) private var ai
    @Environment(\.openURL) private var openURL
    @State private var key = ""
    @State private var isRevealed = false
    @State private var test: TestState = .idle
    @FocusState private var isFocused: Bool

    private enum TestState: Equatable {
        case idle, running, ok(String), failed(String)
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Group {
                        if isRevealed {
                            TextField(provider.keyHint, text: $key)
                        } else {
                            SecureField(provider.keyHint, text: $key)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .focused($isFocused)
                    .accessibilityIdentifier("ai-key-field")
                    .onChange(of: key) { test = .idle }
                    Button(isRevealed ? "Schlüssel verbergen" : "Schlüssel anzeigen", systemImage: isRevealed ? "eye.slash" : "eye") { isRevealed.toggle() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
                Button("Aus der Zwischenablage einfügen") {
                    if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty {
                        key = pasted
                    }
                }
            } header: {
                Text("API-Schlüssel")
            } footer: {
                if let error = ai.keyError {
                    Text(error).foregroundStyle(.red)
                } else if !key.isEmpty, !provider.looksLikeKey(key) {
                    Text("Das sieht nicht nach einem Schlüssel von \(provider.title) aus, er beginnt sonst mit \(provider.keyHint) Speichern geht trotzdem.")
                } else {
                    Text("Liegt im Schlüsselbund deines Geräts und wird gesichert, wenn du diese Seite verlässt.")
                }
            }

            Section {
                Button(action: runTest) {
                    HStack {
                        Text("Verbindung testen")
                        Spacer()
                        switch test {
                        case .idle: EmptyView()
                        case .running: ProgressView()
                        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                        }
                    }
                }
                .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || test == .running)
                .accessibilityIdentifier("ai-key-test")
            } footer: {
                switch test {
                case .idle: Text("Schickt eine kurze Anfrage an \(provider.defaultModel.title).")
                case .running: Text("Wartet auf \(provider.defaultModel.title) …")
                case .ok(let message): Text(message)
                case .failed(let message): Text(message).foregroundStyle(.red)
                }
            }

            Section {
                Button("Schlüssel bei \(provider.title) erstellen") { openURL(provider.keyConsoleURL) }
                if ai.configuredProviders.contains(provider) {
                    Button("Schlüssel entfernen", role: .destructive) {
                        key = ""
                        ai.setKey(nil, for: provider)
                    }
                }
            }
        }
        .navigationTitle(provider.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { key = ai.key(for: provider) ?? "" }
        .onDisappear { save() }
        .toolbar {
            ToolbarItem(placement: .keyboard) {
                Button("Fertig") {
                    isFocused = false
                    save()
                }
            }
        }
    }

    private func save() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != (ai.key(for: provider) ?? "") else { return }
        ai.setKey(trimmed.isEmpty ? nil : trimmed, for: provider)
    }

    private func runTest() {
        let candidate = key.trimmingCharacters(in: .whitespacesAndNewlines)
        test = .running
        Task {
            do {
                try await AIClient.shared.verify(model: provider.defaultModel, apiKey: candidate)
                test = .ok("\(provider.defaultModel.title) hat geantwortet.")
                save()
            } catch {
                test = .failed((error as? AIError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }
}

// MARK: - Model picker

/// The models of every provider with a key, and a custom ID for each. `allowsDefault` adds the row
/// that takes a feature's own model away again.
struct AIModelPickerView: View {
    let title: String
    @Binding var selection: AIModel?
    var allowsDefault: Bool

    @Environment(SettingsStore.self) private var settings
    @Environment(AISetup.self) private var ai
    @Environment(\.dismiss) private var dismiss
    @State private var customProvider: AIProvider?
    @State private var customID = ""

    var body: some View {
        List {
            if allowsDefault {
                Section {
                    row(title: "Wie eingestellt", subtitle: settings.aiDefaultModel?.title ?? "Nicht gewählt", isSelected: selection == nil) {
                        selection = nil
                        dismiss()
                    }
                }
            }
            ForEach(AIProvider.allCases.filter(ai.configuredProviders.contains)) { provider in
                Section(provider.title) {
                    ForEach(provider.models) { model in
                        row(title: model.title, subtitle: model.tier.title, isSelected: selection == model) {
                            selection = model
                            dismiss()
                        }
                    }
                    if let custom = selection, custom.provider == provider, custom.isCustom {
                        row(title: custom.title, subtitle: "Eigene Modell-ID", isSelected: true) {}
                    }
                    Button("Andere Modell-ID …") {
                        customProvider = provider
                        customID = ""
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Andere Modell-ID", isPresented: Binding(get: { customProvider != nil }, set: { if !$0 { customProvider = nil } })) {
            TextField(customProvider?.defaultModel.modelID ?? "", text: $customID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Verwenden") {
                let id = customID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let provider = customProvider, !id.isEmpty else { return }
                selection = provider.model(withID: id)
                dismiss()
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Genau so, wie der Anbieter sie nennt.")
        }
    }

    private func row(title: String, subtitle: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if isSelected { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview {
    NavigationStack { AISettingsView() }.previewEnvironment()
}
