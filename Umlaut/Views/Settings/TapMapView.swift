import SwiftUI
import UmlautLayout
import UmlautServices

/// Where this person's fingers really land on each key, and what the keyboard made of it.
struct TapMapView: View {

    @Environment(SettingsStore.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = LaunchOptions.usesSampleData ? TapMapStore.sample : TapMapStore()
    @State private var selectedID: String?
    @State private var isConfirmingReset = false

    private var selected: TapMapStore.LayerInfo? {
        store.layers.first { $0.id == selectedID } ?? store.primary
    }

    var body: some View {
        @Bindable var settings = settings
        List {
            Section {
                Toggle("Tippverhalten lernen", isOn: $settings.adaptiveTapMap)
                    .accessibilityIdentifier("tap-map-switch")
            } footer: {
                Text(settings.adaptiveTapMap ? "Kaum jemand trifft die Tasten genau in der Mitte. Umlaut merkt sich, wo du sie triffst, und richtet sich beim Tippen danach."
                     : "Umlaut lernt nichts dazu und behandelt alle Tasten gleich. Was es schon weiß, bleibt gespeichert, bis du es zurücksetzt.")
            }
            Section {
                TapMapCanvas(layer: selected?.layer, arrangement: selected?.arrangement, accent: settings.accent)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                    .animation(.smooth(duration: 0.35), value: selected)
                if store.layers.count > 1 {
                    Picker("Tastatur", selection: Binding(get: { selected?.id }, set: { selectedID = $0 })) {
                        ForEach(store.layers) { Text(store.title(for: $0)).tag(Optional($0.id)) }
                    }
                }
            } footer: {
                if selected != nil {
                    Text("Die Punkte zeigen, wo du die Tasten triffst. Abweichungen sind dreifach vergrößert.")
                } else if settings.adaptiveTapMap {
                    Text("Schreib eine Weile mit Umlaut. Dann siehst du hier, wo deine Finger wirklich landen.")
                }
            }

            if let info = selected {
                Section {
                    LabeledContent("Ausgewertete Berührungen", value: info.layer.sampleCount.formatted())
                    LabeledContent("Angepasste Tasten", value: "\(info.layer.learnedKeyCount) von \(KeyAlphabet.count)")
                } footer: {
                    Text("Gespeichert ist nur der Abstand zur Mitte, nicht was du geschrieben hast.")
                }
                Section {
                    Button("Zurücksetzen", role: .destructive) { isConfirmingReset = true }
                }
            }
        }
        .navigationTitle("Trefferbild")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Trefferbild zurücksetzen?", isPresented: $isConfirmingReset, titleVisibility: .visible) {
            Button("Zurücksetzen", role: .destructive) { withAnimation { store.reset() } }
        } message: {
            Text("Die Tastatur lernt deine Finger dann neu kennen.")
        }
        .onAppear { store.reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { store.reload() } }
    }
}

/// The letter keys, each with a dot where it is really hit and a line that ties the dot to its key.
struct TapMapCanvas: View {
    var layer: TapMap.Layer?
    /// The layer's letters in reading order (see `TapMap.arrangement(of:)`), which tells the layout
    /// it was learned on. nil or an unknown one shows the German layout.
    var arrangement: String?
    var accent: KeyboardSettings.Accent = .blue

    @Environment(\.colorScheme) private var scheme

    /// Shifts are a few points at most; multiplied to be visible. The text below the picture says by how much.
    static let exaggeration: CGFloat = 3

    private static let referenceWidth: CGFloat = 390
    private static let referenceHeight: CGFloat = 172

    /// The letter rows of every layout by their arrangement.
    private static let layouts: [String: KeyboardLayout] = {
        let all = [LayoutOptions(), LayoutOptions(germanUmlautKeys: false), LayoutOptions(language: .english)].map { KeyboardLayouts.letters(options: $0) }
        let pairs = all.compactMap { layout -> (String, KeyboardLayout)? in
            guard let keyMap = KeyMap(geometry: KeyboardGeometry(layout: layout, size: CGSize(width: 390, height: 216))) else { return nil }
            return (TapMap.arrangement(of: keyMap), KeyboardLayout(layer: .letters, rows: Array(layout.rows.prefix(3)), columns: layout.columns))
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }()

    private var layout: KeyboardLayout {
        arrangement.flatMap { Self.layouts[$0] } ?? KeyboardLayout(layer: .letters, rows: Array(GermanLayouts.letters().rows.prefix(3)), columns: 11)
    }

    var body: some View {
        GeometryReader { proxy in
            let scale = max(proxy.size.width / Self.referenceWidth, 0.01)
            let metrics = KeyboardGeometry.Metrics(horizontalGap: 6 * scale, verticalGap: 11 * scale,
                                                   sideInset: 12 * scale, topInset: 14 * scale, bottomInset: 14 * scale)
            let geometry = KeyboardGeometry(layout: layout, size: proxy.size, metrics: metrics)
            let pitchX = geometry.unitWidth + geometry.horizontalGap, pitchY = geometry.rowHeight + geometry.verticalGap
            let offsets = layer?.offsets
            let radius = max(3, 8 * scale)
            let letters = geometry.keyFrames.filter(\.key.isLetter)
            let shifts = letters.map { drift(code: code($0), offsets: offsets, pitchX: pitchX, pitchY: pitchY) }
            ZStack {
                ForEach(Array(letters.enumerated()), id: \.element.key.id) { index, letter in
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                        .frame(width: letter.frame.width, height: letter.frame.height)
                        .position(x: letter.frame.midX, y: letter.frame.midY)
                        .accessibilityElement()
                        .accessibilityLabel(accessibilityLabel(for: letter.key.label, shift: shifts[index], pitchX: pitchX, pitchY: pitchY))
                }
                ForEach(letters, id: \.key.id) { letter in
                    Text(letter.key.label)
                        .font(.system(size: geometry.rowHeight * 0.36))
                        .foregroundStyle(.secondary)
                        // Leaves the middle to the line.
                        .position(x: letter.frame.midX, y: letter.frame.minY + letter.frame.height * 0.24)
                }
                .accessibilityHidden(true)
                ForEach(Array(letters.enumerated()), id: \.element.key.id) { index, letter in
                    let centre = CGPoint(x: letter.frame.midX, y: letter.frame.midY)
                    let hit = CGPoint(x: centre.x + shifts[index].x, y: centre.y + shifts[index].y)
                    ZStack {
                        Path { path in
                            path.move(to: centre)
                            path.addLine(to: hit)
                        }
                        .stroke(accent.color, lineWidth: 1)
                        Circle().fill(accent.color).frame(width: 8, height: 8).position(hit)
                    }
                    .opacity(confidence(code: code(letter)))
                }
            }
        }
        .aspectRatio(Self.referenceWidth / Self.referenceHeight, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trefferbild der Buchstabentasten")
    }

    private func code(_ frame: KeyFrame) -> UInt8? { frame.key.label.first.flatMap(KeyAlphabet.code(for:)) }

    /// Learned shift relative to the neutral map, in points, exaggerated for the picture.
    private func drift(code: UInt8?, offsets: TapMap.Offsets?, pitchX: CGFloat, pitchY: CGFloat) -> CGPoint {
        guard let code, let offsets else { return .zero }
        let learned = offsets.shift(code: code, pitchX: pitchX, pitchY: pitchY)
        let neutral = TapMap.Offsets.neutral.shift(code: code, pitchX: pitchX, pitchY: pitchY)
        return CGPoint(x: (learned.x - neutral.x) * Self.exaggeration, y: (learned.y - neutral.y) * Self.exaggeration)
    }

    /// 0 for a key without taps, 1 once the learned offset outweighs the built-in default.
    private func confidence(code: UInt8?) -> CGFloat {
        guard let code, let layer, Int(code) < layer.stats.count else { return 0 }
        return CGFloat(min(1, layer.stats[Int(code)].count / TapMap.Tuning.pseudoCount))
    }

    private func accessibilityLabel(for label: String, shift: CGPoint, pitchX: CGFloat, pitchY: CGFloat) -> String {
        let dx = shift.x / Self.exaggeration / pitchX * 100, dy = shift.y / Self.exaggeration / pitchY * 100
        guard abs(dx) >= 1 || abs(dy) >= 1 else { return "\(label): mittig" }
        var parts: [String] = []
        if abs(dx) >= 1 { parts.append("\(Int(abs(dx).rounded())) Prozent nach \(dx > 0 ? "rechts" : "links")") }
        if abs(dy) >= 1 { parts.append("\(Int(abs(dy).rounded())) Prozent nach \(dy > 0 ? "unten" : "oben")") }
        return "\(label): " + parts.joined(separator: ", ")
    }
}

extension TapMapStore {
    static var sample: TapMapStore {
        let map = TapMap(fileURL: nil)
        let keyMap = KeyMap.reference(width: 402)
        var generator = SystemRandomNumberGenerator()
        for (i, letter) in KeyAlphabet.letters.enumerated() {
            let code = UInt8(i), right = "poiuztüklöänm".contains(letter)
            let taps = 6 + Int.random(in: 0...50, using: &generator)
            map.learn((0..<taps).map { _ in
                TapMap.Sample(code: code, dx: Float(right ? -0.13 : 0.1) + Float.random(in: -0.08...0.08, using: &generator),
                              dy: 0.14 + Float.random(in: -0.1...0.1, using: &generator))
            }, keyMap: keyMap)
        }
        return TapMapStore(map: map)
    }
}

#Preview {
    NavigationStack { TapMapView() }.previewEnvironment()
}
