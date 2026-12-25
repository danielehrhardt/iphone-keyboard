import SwiftUI

struct PrivacyView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Was du schreibst, bleibt bei dir").font(.title3.bold())
                    Text("Umlaut hat kein Konto, keinen Server und keine Auswertung. Wörterbuch, Korrekturen und Tipptest laufen auf deinem Gerät.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            Section {
                item("Gelernte Wörter", "Welche Wörter du schreibst, wie oft und an welchem Tag zuletzt. Ab dem zweiten Mal auch, welche zwei oder drei Wörter aufeinander folgen. Keine Sätze.")
                item("Zurückgenommene Korrekturen und gelöschte Wörter", "Damit Umlaut dasselbe Wort nicht noch einmal korrigiert oder lernt.")
                item("Trefferbild", "Wo du auf einer Taste triffst, nicht was du tippst.")
                item("Zwischenablage", "Was du kopierst, bis die gewählte Zeit um ist. Abgelaufenes verschwindet, sobald du die Tastatur wieder öffnest. Schaltest du den Verlauf aus, ist er sofort gelöscht. Passwörter und Codes lässt Umlaut weg, soweit es sie erkennt.")
                item("Tipptests", "Tempo und Fehler, nicht dein Text.")
                item("Kürzel und Einstellungen", "Was du angelegt und gewählt hast, und deine letzten Emojis.")
            } header: {
                Text("Auf deinem Gerät gespeichert")
            } footer: {
                Text("Sicherst du dein Gerät, ist der Verlauf der Zwischenablage nicht dabei, alles andere schon, auch die gelernten Wörter.")
            }
            Section("Von iOS") {
                item("Namen und Textersetzungen", "iOS gibt der Tastatur eine Liste mit Namen aus deinen Kontakten und deinen Textersetzungen. Umlaut speichert diese Liste nicht.")
            }
            Section("Voller Zugriff") {
                item("Wofür", "Für \(Device.isPhone ? "die Haptik, " : "")den Verlauf der Zwischenablage und die KI, und damit App und Tastatur gelernte Wörter, Kürzel und Einstellungen teilen.")
                item("Ohne ihn", "Die Tastatur tippt und korrigiert auch so. Die Zwischenablage liest sie dann nicht.")
            }
            Section("Die eine Ausnahme") {
                item("KI", "Sie ist aus, bis du sie mit deinem eigenen Schlüssel einrichtest. Dann geht der Text, den du ihr gibst, direkt an den Anbieter, den du gewählt hast.")
                item("KI beim Tippen", "Zwei weitere Schalter schicken Text von selbst: der eine jeden fertigen Satz, der andere nach kurzen Pausen bis zu 2.000 Zeichen vor dem Cursor, auch wenn jemand anders sie geschrieben hat. Beide sind aus, bis du sie einschaltest.")
            }
        }
        .navigationTitle("Datenschutz")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func item(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct SourcesView: View {

    private struct Source: Identifiable {
        let name: String
        let detail: String
        let source: (title: String, url: String)
        let license: (title: String, url: String)
        var id: String { name }
    }

    private static let sources = [
        Source(name: "OpenSubtitles", detail: "Untertitel aus Filmen und Serien, zusammengestellt von OPUS.",
               source: ("opensubtitles.org", "http://www.opensubtitles.org/"),
               license: ("Lison und Tiedemann, 2016", "https://aclanthology.org/L16-1147/")),
        Source(name: "C4", detail: "Texte aus dem Web, aufbereitet vom Allen Institute for AI.",
               source: ("huggingface.co", "https://huggingface.co/datasets/allenai/c4"),
               license: ("ODC Attribution License", "https://opendatacommons.org/licenses/by/1-0/")),
        Source(name: "Tatoeba", detail: "Sätze von Freiwilligen. Wer welchen geschrieben hat, steht dort.",
               source: ("tatoeba.org", "https://tatoeba.org"),
               license: ("CC BY 2.0 FR", "https://creativecommons.org/licenses/by/2.0/fr/")),
        Source(name: "GeoNames", detail: "Namen von Städten und Orten.",
               source: ("geonames.org", "https://www.geonames.org"),
               license: ("CC BY 4.0", "https://creativecommons.org/licenses/by/4.0/")),
        Source(name: "Unicode", detail: "Liste der Emojis und ihre Namen aus dem CLDR.",
               source: ("unicode.org", "https://cldr.unicode.org"),
               license: ("Unicode License v3", "https://www.unicode.org/license.txt")),
    ]

    var body: some View {
        List {
            Section {
                ForEach(Self.sources) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.name)
                        Text(source.detail).font(.subheadline).foregroundStyle(.secondary)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 18) { links(source) }
                            VStack(alignment: .leading, spacing: 8) { links(source) }
                        }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Sprachdaten")
            } footer: {
                Text("Aus diesen Texten ist gezählt, welche Wörter es gibt und welche aufeinander folgen. Umlaut enthält die Zählungen, nicht die Texte.")
            }
            Section {
                NavigationLink("Hinweise im Wortlaut") { NoticesView() }
                    .accessibilityIdentifier("notices")
            }
        }
        .navigationTitle("Quellen und Lizenzen")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func links(_ source: Source) -> some View {
        ForEach([source.source, source.license], id: \.url) { link in
            if let url = URL(string: link.url) { Link(link.title, destination: url).lineLimit(1) }
        }
    }
}

/// The file NOTICES of the repository, which ships with the app.
struct NoticesView: View {

    private struct Block: Identifiable {
        let id: Int
        let text: String
        let isTitle: Bool
    }

    /// Paragraphs stand between empty lines, titles are underlined. Lines broken by hand are joined:
    /// they would break a second time on a narrow screen.
    private static let blocks: [Block] = {
        let text = Bundle.main.url(forResource: "NOTICES", withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return text.components(separatedBy: "\n\n").enumerated().compactMap { index, paragraph in
            let lines = paragraph.split(separator: "\n")
            guard let first = lines.first else { return nil }
            let isTitle = lines.count == 2 && lines[1].allSatisfy { $0 == "-" }
            return Block(id: index, text: isTitle ? String(first) : lines.joined(separator: " "), isTitle: isTitle)
        }
    }()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Self.blocks.dropFirst()) { block in
                    if block.isTitle {
                        Text(block.text).font(.headline).padding(.top, 16).accessibilityAddTraits(.isHeader)
                    } else {
                        Text(block.text).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .textSelection(.enabled)
            .padding(20)
            .readableWidth()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Hinweise im Wortlaut")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Datenschutz") { NavigationStack { PrivacyView() } }
#Preview("Quellen") { NavigationStack { SourcesView() } }
#Preview("Hinweise") { NavigationStack { NoticesView() } }
