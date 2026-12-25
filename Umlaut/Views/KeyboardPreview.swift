import SwiftUI
import UmlautInput
import UmlautLayout
import UmlautServices

/// A picture of the keyboard, drawn with the real one's geometry and colours.
struct KeyboardPreview: View {

    struct Look: Equatable {
        var accent: KeyboardSettings.Accent = .blue
        var keySize: KeyboardSettings.KeySize = .regular
        /// `nil` follows the surroundings.
        var scheme: ColorScheme?
        var layoutLanguage: KeyboardLanguage = .german
        var umlautKeys = true
        var commaKey = true
        var emojiOnCommaKey = true
        var digits = true
        var suggestions = true
        var clipboard = true
        /// A finger gliding over "und".
        var trail = false
        /// The enlarged letter above a key being pressed.
        var bubble = false
        /// The return key as it looks in a field that sends something.
        var sends = false
    }

    var look: Look
    var showsStrip = true
    /// A key that is being pressed right now, by the character it types.
    var pressed: Character?

    @Environment(\.colorScheme) private var surroundingScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// The size of an iPhone keyboard in points; everything scales with it.
    private static let width: CGFloat = 390
    private static let keysHeight: CGFloat = 216
    private static let stripHeight: CGFloat = 44
    private static let cornerRadius: CGFloat = 26
    private static let bubbleKey: Character = "e"

    private var theme: KeyboardTheme {
        let rgb = look.accent.rgb
        return KeyboardTheme(isDark: (look.scheme ?? surroundingScheme) == .dark,
                             accent: UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1),
                             strongContrast: contrast == .increased, opaque: true)
    }

    private var stripHeight: CGFloat { showsStrip ? Self.stripHeight : 0 }
    private var keysHeight: CGFloat { Self.keysHeight * look.keySize.heightMultiplier }

    private var layout: KeyboardLayout {
        KeyboardLayouts.letters(options: LayoutOptions(needsGlobeKey: false, showsCommaKey: look.commaKey, emojiOnCommaKey: look.emojiOnCommaKey,
                                                       language: look.layoutLanguage, germanUmlautKeys: look.umlautKeys))
    }

    var body: some View {
        GeometryReader { proxy in
            let scale = max(proxy.size.width / Self.width, 0.01)
            let strip = stripHeight * scale
            // Without the strip the top row meets the round corners and needs more room.
            let geometry = KeyboardGeometry(layout: layout, size: CGSize(width: proxy.size.width, height: max(1, proxy.size.height - strip)),
                                            metrics: .init(horizontalGap: 6 * scale, verticalGap: 11 * scale, sideInset: 9 * scale,
                                                           topInset: (showsStrip ? 6 : 10) * scale, bottomInset: 10 * scale))
            ZStack(alignment: .topLeading) {
                if showsStrip { suggestions(scale: scale).frame(height: strip) }
                ZStack(alignment: .topLeading) {
                    ForEach(geometry.keyFrames, id: \.key.id) { frame in
                        cap(frame.key, scale: scale)
                            .frame(width: frame.frame.width, height: frame.frame.height)
                            .position(x: frame.frame.midX, y: frame.frame.midY)
                    }
                    if look.trail {
                        Path(trail(in: geometry, scale: scale)).fill(Color(uiColor: theme.accent).opacity(0.75))
                    }
                    if look.bubble, let frame = geometry.keyFrames.first(where: { $0.key.character == Self.bubbleKey }) {
                        bubble(for: frame, scale: scale)
                    }
                }
                .offset(y: strip)
            }
        }
        .aspectRatio(Self.width / (keysHeight + stripHeight), contentMode: .fit)
        .background(Color(uiColor: theme.backdropFallback))
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Vorschau der Tastatur")
        .accessibilityValue(look.layoutLanguage.layoutTitle)
    }

    // MARK: Parts

    private func suggestions(scale: CGFloat) -> some View {
        HStack(spacing: 0) {
            Image(systemName: "list.clipboard").opacity(look.clipboard ? 1 : 0).frame(width: 44 * scale)
            ForEach(Array(["um", "und", "uns"].enumerated()), id: \.offset) { index, word in
                Color(uiColor: theme.divider).frame(width: 1, height: 20 * scale).opacity(index > 0 && look.suggestions ? 1 : 0)
                Text(word)
                    .fontWeight(look.trail && word == "und" ? .semibold : .regular)
                    .opacity(look.suggestions ? 1 : 0)
                    .frame(maxWidth: .infinity)
            }
            Image(systemName: "keyboard.chevron.compact.down").frame(width: 44 * scale)
        }
        .font(.system(size: 17 * scale))
        .foregroundStyle(Color(uiColor: theme.secondaryText))
        .frame(maxHeight: .infinity)
        .padding(.horizontal, 4 * scale)
    }

    private func cap(_ key: Key, scale: CGFloat) -> some View {
        let sends = look.sends && key.action == .newline
        let isPressed = pressed.map { $0 == " " ? key.action == .space : key.character == $0 } ?? false
        return RoundedRectangle(cornerRadius: KeyboardTheme.cornerRadius * scale, style: .continuous)
            .fill(Color(uiColor: sends ? theme.accent : isPressed ? theme.capPressed : theme.cap))
            .overlay {
                label(for: key, scale: scale).foregroundStyle(Color(uiColor: sends ? theme.onAccent : theme.text))
            }
            .overlay(alignment: .topTrailing) {
                Group {
                    if look.digits, let digit = layout.holdDigits[key.id] {
                        Text(digit)
                    } else if key.longPressAction == .emoji {
                        Image(systemName: "face.smiling")
                    }
                }
                .font(.system(size: 9 * scale))
                .foregroundStyle(Color(uiColor: theme.hintText))
                .padding(.trailing, 4 * scale)
                .padding(.top, 3 * scale)
            }
    }

    @ViewBuilder
    private func label(for key: Key, scale: CGFloat) -> some View {
        if key.action == .newline, look.sends {
            Text("Senden").font(.system(size: 16 * scale, weight: .medium))
        } else if let symbol = key.symbolName {
            Image(systemName: symbol).font(.system(size: 19 * scale))
        } else if key.action == .space {
            Text(key.label).font(.system(size: 16 * scale)).foregroundStyle(Color(uiColor: theme.secondaryText))
        } else {
            Text(key.label)
                .font(.system(size: (key.isLetter ? 25 : key.isFunction ? 18 : 22) * scale))
                .offset(y: key.isLetter ? -scale : 0)
        }
    }

    private func bubble(for frame: KeyFrame, scale: CGFloat) -> some View {
        let height = 46 * scale
        return RoundedRectangle(cornerRadius: height * 0.27, style: .continuous)
            .fill(Color(uiColor: theme.bubble))
            .shadow(color: .black.opacity(Double(theme.bubbleShadowOpacity)), radius: 9 * scale, y: 3 * scale)
            .overlay {
                Text(frame.key.label).font(.system(size: 31 * scale)).foregroundStyle(Color(uiColor: theme.text))
            }
            .frame(width: 50 * scale, height: height)
            .position(x: frame.frame.midX, y: frame.frame.minY - height / 2 - 2 * scale)
    }

    // MARK: Trail

    private func trail(in geometry: KeyboardGeometry, scale: CGFloat) -> CGPath {
        let corners = "und".compactMap { letter in geometry.keyFrames.first { $0.key.character == letter }?.center }
        let points = Self.curve(through: corners)
        return TrailLayer.outline(points, widths: points.indices.map { i in
            let age = CGFloat(i) / CGFloat(max(points.count - 1, 1))
            return (2 + 6 * age) * scale
        })
    }

    /// A cardinal spline: it passes through every key, with only a slight swing around the corners.
    private static func curve(through corners: [CGPoint], steps: Int = 24, swing: CGFloat = 0.22) -> [CGPoint] {
        guard corners.count > 2 else { return corners }
        let p = [corners[0]] + corners + [corners[corners.count - 1]]
        var points = [corners[0]]
        for i in 1..<(p.count - 2) {
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps), t2 = t * t, t3 = t2 * t
                func mix(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                    (2 * t3 - 3 * t2 + 1) * b + (t3 - 2 * t2 + t) * swing * (c - a) + (3 * t2 - 2 * t3) * c + (t3 - t2) * swing * (d - b)
                }
                points.append(CGPoint(x: mix(p[i - 1].x, p[i].x, p[i + 1].x, p[i + 2].x), y: mix(p[i - 1].y, p[i].y, p[i + 1].y, p[i + 2].y)))
            }
        }
        return points
    }
}

extension KeyboardPreview.Look {
    /// How the keyboard looks with the current settings.
    @MainActor
    init(_ settings: SettingsStore) {
        self.init(accent: settings.accent, keySize: settings.keySize, scheme: settings.theme.colorScheme,
                  layoutLanguage: settings.layoutLanguage, umlautKeys: settings.germanUmlautKeys,
                  commaKey: settings.commaKey, emojiOnCommaKey: settings.emojiOnCommaKey, digits: settings.longPressNumbers,
                  suggestions: settings.predictions, clipboard: settings.clipboardHistory)
    }
}
