import SwiftUI
import UmlautServices

/// What was copied, as the keyboard offers it.
struct ClipboardHistoryView: View {

    @Environment(SettingsStore.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = ClipboardStore()
    @State private var isConfirmingDeletion = false
    @State private var copiedID: UUID?

    var body: some View {
        @Bindable var settings = settings
        List {
            Section {
                Toggle("Verlauf merken", isOn: $settings.clipboardHistory)
                    .accessibilityIdentifier("clipboard-history")
                Picker("Aufbewahren", selection: $settings.clipboardRetention) {
                    ForEach(ClipboardRetention.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!settings.clipboardHistory)
            } footer: {
                Text("Kopierte Texte und Bilder findest du in der Tastatur wieder. Passwörter und Codes lässt Umlaut weg, soweit es sie erkennt. Der Verlauf bleibt auf deinem Gerät und kommt in kein Backup. Schaltest du ihn aus, ist er sofort gelöscht.\n\nDamit iOS nicht jedes Mal fragt, erlaube in den Einstellungen unter Umlaut „Aus anderen Apps einsetzen“.")
            }
            if !store.items.isEmpty {
                Section {
                    ForEach(store.items) { item in
                        Button { copy(item) } label: {
                            ItemRow(item: item, thumbnail: store.thumbnail(for: item), isCopied: copiedID == item.id)
                        }
                        .foregroundStyle(.primary)
                        .swipeActions {
                            Button("Löschen", systemImage: "trash", role: .destructive) { withAnimation { store.remove(item) } }
                        }
                    }
                } header: {
                    Text("Verlauf")
                } footer: {
                    Text("Tippe auf einen Eintrag, um ihn noch einmal zu kopieren.")
                }
            }
        }
        .navigationTitle("Zwischenablage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.items.isEmpty {
                Button("Alle löschen", systemImage: "trash") { isConfirmingDeletion = true }.tint(.primary)
            }
        }
        .confirmationDialog("Verlauf löschen?", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
            Button("Alle löschen", role: .destructive) { withAnimation { store.removeAll() } }
        } message: {
            Text("Alle gemerkten Texte und Bilder verschwinden. Das lässt sich nicht rückgängig machen.")
        }
        .onAppear { store.reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { store.reload() } }
        .onChange(of: settings.clipboardRetention) { store.reload() }
        .onChange(of: settings.clipboardHistory) { _, isOn in if isOn { store.reload() } else { withAnimation { store.removeAll() } } }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation { copiedID = nil }
        }
    }

    private func copy(_ item: ClipboardItem) {
        store.copy(item)
        withAnimation(.snappy) { copiedID = item.id }
    }
}

private struct ItemRow: View {
    let item: ClipboardItem
    let thumbnail: UIImage?
    let isCopied: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.preview).lineLimit(2).multilineTextAlignment(.leading)
                Text(item.createdAt, format: .relative(presentation: .named))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isCopied {
                Text("Kopiert").font(.footnote.weight(.semibold)).foregroundStyle(.tint).transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel((item.kind == .image ? "Bild, " : "") + item.preview)
        .accessibilityHint("Kopiert den Eintrag")
    }
}

#Preview {
    NavigationStack { ClipboardHistoryView() }.previewEnvironment()
}
