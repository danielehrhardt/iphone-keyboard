import SwiftUI

/// The personal dictionary, shared with the keyboard.
struct LearnedWordsView: View {

    @Environment(SettingsStore.self) private var settings
    @Environment(LearnedWordsModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    @State private var search = ""
    @State private var isAdding = false
    @State private var newWord = ""
    @State private var isConfirmingDeletion = false

    var body: some View {
        @Bindable var settings = settings
        @Bindable var model = model
        List {
            if search.isEmpty {
                Section {
                    Toggle("Neue Wörter lernen", isOn: $settings.learnWords)
                } footer: {
                    Text("Umlaut zählt mit, welche Wörter du schreibst. Ein neues Wort kennt es ab dem zweiten Mal: Es wird dann vorgeschlagen und nicht mehr korrigiert.")
                }
            }
            if !model.words.isEmpty {
                Section {
                    ForEach(model.sorted(matching: search)) { word in
                        LabeledContent {
                            Text("\(word.count)-mal").monospacedDigit()
                        } label: {
                            Text(word.word)
                        }
                        .swipeActions {
                            Button("Löschen", systemImage: "trash", role: .destructive) { withAnimation { model.remove(word.word) } }
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Wort suchen")
        .overlay {
            if model.words.isEmpty {
                ContentUnavailableView("Noch keine Wörter", systemImage: "character.book.closed",
                                       description: Text("Schreib ein paar Tage mit Umlaut, oder füge mit Plus selbst ein Wort hinzu."))
                    .allowsHitTesting(false)
            } else if !search.isEmpty, model.sorted(matching: search).isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .navigationTitle("Gelernte Wörter")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Wort hinzufügen", systemImage: "plus") { isAdding = true }
                    .tint(.primary)
                    .accessibilityIdentifier("add-word")
                Menu("Mehr", systemImage: "ellipsis") {
                    Picker("Sortieren", selection: $model.order) {
                        ForEach(LearnedWordsModel.Order.allCases) { Text($0.title).tag($0) }
                    }
                    Button("Alle löschen", systemImage: "trash", role: .destructive) { isConfirmingDeletion = true }
                }
                .tint(.primary)
                .disabled(model.words.isEmpty)
            }
        }
        .alert("Wort hinzufügen", isPresented: $isAdding) {
            TextField("Wort", text: $newWord)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Hinzufügen", action: add).disabled(trimmedWord.isEmpty || trimmedWord.contains(where: \.isWhitespace))
            Button("Abbrechen", role: .cancel) { newWord = "" }
        } message: {
            Text("Ein einzelnes Wort ohne Leerzeichen, so wie es mitten im Satz steht.")
        }
        .confirmationDialog("Alle gelernten Wörter löschen?", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
            Button("Alle löschen", role: .destructive) { withAnimation { model.removeAll() } }
        } message: {
            Text("Das lässt sich nicht rückgängig machen.")
        }
        .onAppear { model.reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.reload() } }
    }

    private var trimmedWord: String { newWord.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        let word = trimmedWord
        newWord = ""
        withAnimation { model.add(word) }
    }
}

#Preview {
    NavigationStack { LearnedWordsView() }.previewEnvironment()
}
