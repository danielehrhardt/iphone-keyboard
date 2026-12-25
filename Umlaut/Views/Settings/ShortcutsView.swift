import SwiftUI
import UmlautServices

struct ShortcutsView: View {
    @Environment(ShortcutList.self) private var list
    @State private var edited: Shortcut?

    var body: some View {
        List {
            if !list.shortcuts.isEmpty {
                Section {
                    ForEach(list.shortcuts) { shortcut in
                        Button { edited = shortcut } label: { ShortcutRow(shortcut: shortcut) }
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("shortcut-\(shortcut.trigger)")
                    }
                    .onDelete { offsets in
                        for shortcut in offsets.map({ list.shortcuts[$0] }) { list.remove(shortcut) }
                    }
                } footer: {
                    Text("Tipp das Kürzel und ein Leerzeichen. Textersetzungen aus den iOS-Einstellungen gelten in Umlaut auch.")
                }
            }
            if !list.openSuggestions.isEmpty {
                Section {
                    ForEach(list.openSuggestions) { shortcut in
                        Button { withAnimation { list.save(shortcut) } } label: {
                            HStack {
                                ShortcutRow(shortcut: shortcut)
                                Image(systemName: "plus.circle").foregroundStyle(.tint)
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityHint("Fügt das Kürzel hinzu")
                    }
                } header: {
                    Text(list.shortcuts.isEmpty ? "Zum Loslegen" : "Vorschläge")
                } footer: {
                    if list.shortcuts.isEmpty {
                        Text("Ein Kürzel steht für einen längeren Text. Tipp das Kürzel und ein Leerzeichen, und Umlaut setzt den Text ein.")
                    }
                }
            }
        }
        .navigationTitle("Kürzel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Neues Kürzel", systemImage: "plus") { edited = Shortcut(trigger: "", expansion: "") }
                .tint(.primary)
                .accessibilityIdentifier("add-shortcut")
        }
        .sheet(item: $edited) { ShortcutEditor(shortcut: $0) }
        .onAppear { list.reload() }
    }
}

private struct ShortcutRow: View {
    let shortcut: Shortcut

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(shortcut.trigger).fontWeight(.semibold).frame(minWidth: 52, alignment: .leading)
            Text(shortcut.expansion).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(shortcut.trigger) wird zu \(shortcut.expansion)")
    }
}

private struct ShortcutEditor: View {
    @State var shortcut: Shortcut

    @Environment(ShortcutList.self) private var list
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?

    private enum Field { case trigger, expansion }

    private var isNew: Bool { !list.shortcuts.contains { $0.id == shortcut.id } }
    private var conflict: Shortcut? { list.conflict(with: shortcut) }
    private var hasSpace: Bool { !shortcut.trigger.isEmpty && !ShortcutStore.isValid(trigger: shortcut.trigger) }
    private var canSave: Bool {
        ShortcutStore.isValid(trigger: shortcut.trigger) && conflict == nil
            && !shortcut.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("mfg", text: $shortcut.trigger)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .trigger)
                        .submitLabel(.next)
                        .onSubmit { focus = .expansion }
                        .accessibilityLabel("Kürzel")
                        .accessibilityIdentifier("shortcut-trigger")
                } header: {
                    Text("Kürzel")
                } footer: {
                    if let conflict {
                        Text("„\(conflict.trigger)“ gibt es schon: \(conflict.expansion)").foregroundStyle(.red)
                    } else if hasSpace {
                        Text("Ein Kürzel ist ein einzelnes Wort ohne Leerzeichen.").foregroundStyle(.red)
                    }
                }
                Section("Text") {
                    TextField("Mit freundlichen Grüßen", text: $shortcut.expansion, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($focus, equals: .expansion)
                        .accessibilityLabel("Text")
                        .accessibilityIdentifier("shortcut-expansion")
                }
                if !isNew {
                    Section {
                        Button("Kürzel löschen", role: .destructive) {
                            list.remove(shortcut)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Neues Kürzel" : "Kürzel bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        list.save(shortcut)
                        dismiss()
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("save-shortcut")
                }
            }
            .onAppear { if isNew { focus = .trigger } }
        }
        .presentationDetents([.medium, .large])
    }
}

#Preview {
    NavigationStack { ShortcutsView() }.previewEnvironment()
}
