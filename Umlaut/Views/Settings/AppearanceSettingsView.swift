import SwiftUI
import UmlautServices

struct AppearanceSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    private var look: KeyboardPreview.Look {
        var look = KeyboardPreview.Look(settings)
        look.trail = settings.swipeTrail && settings.swipeTyping
        look.bubble = settings.keyPreview && Device.isPhone
        look.sends = true
        return look
    }

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                KeyboardPreview(look: look)
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .animation(.smooth(duration: 0.3), value: look)
            }

            Section {
                Picker("Farbschema", selection: $settings.theme) {
                    ForEach(KeyboardSettings.Theme.allCases) { Text($0.title).tag($0) }
                }
                AccentPicker(selection: $settings.accent)
            } footer: {
                Text("System richtet sich nach iOS und der App, in der du schreibst.")
            }

            Section {
                Picker("Tastengröße", selection: $settings.keySize) {
                    ForEach(KeyboardSettings.KeySize.allCases) { Text($0.title).tag($0) }
                }
                if Device.isPhone {
                    Toggle("Tastenvorschau", isOn: $settings.keyPreview)
                }
                Toggle("Wischspur", isOn: $settings.swipeTrail)
                    .disabled(!settings.swipeTyping)
                if Device.isFoldable {
                    Toggle("Geteilt im Querformat", isOn: $settings.splitKeyboard)
                }
            } footer: {
                if Device.isPhone { Text("Die Tastenvorschau zeigt den Buchstaben vergrößert über dem Finger.") }
            }
        }
        .navigationTitle("Aussehen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AccentPicker: View {
    @Binding var selection: KeyboardSettings.Accent

    @ScaledMetric(relativeTo: .body) private var size = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Akzentfarbe", value: selection.title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(size, 48) + 10), spacing: 4)], spacing: 10) {
                ForEach(KeyboardSettings.Accent.allCases) { accent in
                    Button { selection = accent } label: { swatch(accent) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(accent.title)
                        .accessibilityAddTraits(selection == accent ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func swatch(_ accent: KeyboardSettings.Accent) -> some View {
        Circle()
            .fill(accent.color)
            .frame(width: min(size, 48), height: min(size, 48))
            .overlay {
                if selection == accent {
                    Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.white)
                }
            }
            .frame(minWidth: 40, minHeight: 40)
            .contentShape(Rectangle())
    }
}
