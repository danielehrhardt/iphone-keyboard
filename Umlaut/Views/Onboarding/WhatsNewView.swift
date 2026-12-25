import SwiftUI
import UmlautLayout
import UmlautServices

/// Shown once to people who used version 1.
struct WhatsNewView: View {
    var onDone: () -> Void

    @Environment(SettingsStore.self) private var settings
    /// Version 1 typed one language at a time; whoever used only one can add the other here.
    @State private var offersSecondLanguage = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Neu in Umlaut 2")
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 4)
                FeatureRow(symbol: "textformat.abc.dottedunderline", title: "Neu gebaute Autokorrektur",
                           detail: "Sie kennt jetzt auch zusammengesetzte Wörter und vergessene Leerzeichen.")
                FeatureRow(symbol: "character.bubble", title: "Zwei Sprachen zugleich",
                           detail: "Umlaut versteht Deutsch und Englisch im selben Satz. Umschalten musst du nicht mehr.") {
                    if offersSecondLanguage {
                        Toggle("Beide verstehen", isOn: bothLanguages)
                            .font(.subheadline)
                            .padding(.top, 8)
                            .padding(.trailing, 2)
                    }
                }
                FeatureRow(symbol: "text.insert", title: "Kürzel",
                           detail: "Aus mfg wird „Mit freundlichen Grüßen“. Du legst sie in den Einstellungen an.")
                FeatureRow(symbol: "gauge.with.needle", title: "Tipptest",
                           detail: "Miss, wie schnell du schreibst, auch im Vergleich mit einer anderen Tastatur.")
            }
            .padding(.horizontal, 28)
            .padding(.top, 36)
            .padding(.bottom, 16)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .bottomActions {
            Button(action: onDone) { WideLabel("Weiter") }
                .primaryButton()
                .accessibilityIdentifier("whats-new-done")
        }
        .onAppear { offersSecondLanguage = settings.languages.count == 1 }
    }

    private var bothLanguages: Binding<Bool> {
        Binding(get: { settings.languages.count > 1 },
                set: { on in
                    let first = settings.layoutLanguage
                    for language in KeyboardLanguage.allCases where language != first { settings.setLanguage(language, enabled: on) }
                })
    }
}

#Preview {
    Text("").sheet(isPresented: .constant(true)) { WhatsNewView(onDone: {}) }
        .previewEnvironment()
}
