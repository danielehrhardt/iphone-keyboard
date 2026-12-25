import SwiftUI

/// What to do once the iOS settings are open. The names are the ones iOS uses.
struct SetupSteps: View {
    var isDone: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            step(1, Text("Tippe auf \(name("Tastaturen"))"), isDone: isDone)
            step(2, Text("Schalte \(name("Umlaut")) ein"), isDone: isDone)
            step(3, Text("Schalte \(name("Vollen Zugriff erlauben")) ein"), isDone: false)
        }
    }

    private func name(_ item: String) -> Text { Text(item).fontWeight(.semibold) }

    private func step(_ number: Int, _ text: Text, isDone: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2)
                .foregroundStyle(.tint)
                .contentTransition(.symbolEffect(.replace))
            text.fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Schritt \(number): \(text)"))
        .accessibilityValue(isDone ? "Erledigt" : "")
    }
}

/// What "Full Access" is for, in three sentences, and the way to the rest.
struct FullAccessNote: View {
    @State private var isExplaining = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Wozu voller Zugriff?").font(.headline)
            Text("Für \(Device.isPhone ? "Haptik, " : "")Zwischenablage und gelernte Wörter. iOS warnt bei jeder Tastatur davor. Umlaut verschickt nichts, solange du die KI nicht einrichtest.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Mehr zum vollen Zugriff") { isExplaining = true }
                .accessibilityIdentifier("full-access-more")
        }
        .font(.subheadline)
        .sheet(isPresented: $isExplaining) { FullAccessExplanation() }
    }
}

private struct FullAccessExplanation: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    item("Wofür", "Damit die Tastatur \(Device.isPhone ? "beim Tippen leicht vibriert und " : "")mit dieser App teilt, was sie braucht: gelernte Wörter, Kürzel und deine Einstellungen.")
                    item("Zwischenablage", "Die Tastatur liest sie dann auch, damit du Kopiertes wiederfindest. Das kannst du in den Einstellungen abschalten.")
                    item("Die Warnung", "iOS warnt dabei, dass eine Tastatur alles mitlesen und verschicken könnte. Umlaut verschickt nichts, solange du die KI nicht einrichtest. Danach geht der Text, den du ihr gibst, an den Anbieter deiner Wahl.")
                    item("Ohne ihn", "Die Tastatur tippt und korrigiert auch so. Die Zwischenablage liest sie dann nicht.")
                }
                .padding(24)
                .readableWidth()
            }
            .navigationTitle("Voller Zugriff")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") { dismiss() }
                        .tint(.primary)
                        .accessibilityIdentifier("full-access-close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemBackground))
    }

    private func item(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 28) { SetupSteps(isDone: false); FullAccessNote() }
        .padding(24)
        .previewEnvironment()
}
