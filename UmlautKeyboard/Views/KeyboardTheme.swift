import UIKit
import UmlautLayout
import UmlautServices

/// Colours of the keyboard, resolved once per theme change.
///
/// The keyboard itself is transparent: it sits on the system's keyboard material (Liquid Glass
/// since iOS 26), and the caps are measured off the system keyboard of iOS 27: one fill for all
/// keys, no outline and no shadow.
struct KeyboardTheme: Equatable {
    let isDark: Bool
    let accent: UIColor
    let onAccent: UIColor
    /// Opaque stand-in for the system material.
    let backdropFallback: UIColor
    /// The system's material behind the keys has the other look: the keyboard paints its own.
    let coversBackdrop: Bool

    let cap: UIColor
    let capPressed: UIColor
    /// The caps while the space bar drives the cursor.
    let capBlank: UIColor
    /// Outline of the caps with Increase Contrast.
    let capOutline: UIColor?
    let text: UIColor
    let secondaryText: UIColor
    let hintText: UIColor

    let bubble: UIColor
    let bubbleSelection: UIColor
    let bubbleSelectedText: UIColor
    let bubbleShadowOpacity: Float

    let divider: UIColor
    let highlight: UIColor
    let field: UIColor

    static let cornerRadius: CGFloat = 9
    static let padCornerRadius: CGFloat = 10

    /// `appearance`: what the field asked for. The material is dark on a dark phone and for a field
    /// that wants a dark keyboard (dark-themed apps on a light phone); no setting of ours changes it.
    @MainActor static func current(traits: UITraitCollection, settings: KeyboardSettings, appearance: UIKeyboardAppearance? = nil) -> KeyboardTheme {
        let backdropIsDark = traits.userInterfaceStyle == .dark || appearance == .dark
        let dark: Bool
        switch settings.theme {
        case .system: dark = backdropIsDark
        case .light: dark = false
        case .dark: dark = true
        }
        let rgb = settings.accent.rgb
        return KeyboardTheme(isDark: dark, accent: UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1), coversBackdrop: dark != backdropIsDark,
                             strongContrast: traits.accessibilityContrast == .high,
                             opaque: UIAccessibility.isReduceTransparencyEnabled)
    }

    init(isDark: Bool, accent: UIColor, coversBackdrop: Bool = false, strongContrast: Bool = false, opaque: Bool = false) {
        self.isDark = isDark
        self.coversBackdrop = coversBackdrop
        self.accent = accent
        onAccent = .white
        let ink: UIColor = isDark ? .white : .black
        text = ink
        secondaryText = ink.withAlphaComponent(strongContrast ? 0.9 : (isDark ? 0.72 : 0.66))
        hintText = ink.withAlphaComponent(strongContrast ? 0.8 : (isDark ? 0.5 : 0.42))
        divider = ink.withAlphaComponent(strongContrast ? 0.4 : 0.12)
        highlight = ink.withAlphaComponent(isDark ? 0.14 : 0.08)
        capOutline = strongContrast ? ink.withAlphaComponent(0.5) : nil
        if isDark {
            backdropFallback = UIColor(white: 0.125, alpha: 1)
            // Over the system's dark material (32) a translucent white of these strengths gives
            // the grey values Apple uses; without translucency the greys themselves.
            cap = opaque ? UIColor(white: 0.267, alpha: 1) : UIColor(white: 1, alpha: 0.162)
            capPressed = opaque ? UIColor(white: 0.43, alpha: 1) : UIColor(white: 1, alpha: 0.35)
            capBlank = opaque ? UIColor(white: 0.21, alpha: 1) : UIColor(white: 1, alpha: 0.1)
            bubble = UIColor(white: strongContrast ? 0.25 : 0.34, alpha: 1)
            field = UIColor(white: 1, alpha: 0.12)
        } else {
            backdropFallback = UIColor(red: 0.886, green: 0.89, blue: 0.91, alpha: 1)
            cap = .white
            capPressed = UIColor(white: strongContrast ? 0.8 : 0.875, alpha: 1)
            capBlank = opaque ? UIColor(white: 0.95, alpha: 1) : UIColor(white: 1, alpha: 0.56)
            bubble = .white
            field = UIColor(white: 0, alpha: 0.06)
        }
        bubbleSelection = strongContrast ? accent : (isDark ? UIColor(white: 1, alpha: 0.16) : UIColor(white: 0, alpha: 0.105))
        bubbleSelectedText = strongContrast ? onAccent : text
        bubbleShadowOpacity = isDark ? 0.35 : 0.16
    }

    /// Slightly brighter accent for the pressed state of accent-filled keys.
    var accentPressed: UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, al: CGFloat = 0
        guard accent.getHue(&h, saturation: &s, brightness: &b, alpha: &al) else { return accent }
        return UIColor(hue: h, saturation: max(0, s - 0.12), brightness: min(1, b + 0.12), alpha: al)
    }

    /// The style of the system's own views in the keyboard for the chosen theme.
    static func interfaceStyle(for settings: KeyboardSettings, appearance: UIKeyboardAppearance? = nil) -> UIUserInterfaceStyle {
        switch settings.theme {
        case .system: return appearance == .dark ? .dark : .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Heights and key metrics for the display the keyboard is on. The total height is
/// `contentHeight` plus the bottom safe area, which the owner adds.
struct KeyboardMetrics: Equatable {
    private enum Display { case phone, phoneLandscape, unfolded, unfoldedLandscape, pad }
    private let display: Display
    private let splits: Bool
    let keysHeight: CGFloat
    let stripHeight: CGFloat
    var contentHeight: CGFloat { keysHeight + stripHeight }

    init(traits: UITraitCollection, screenSize: CGSize, settings: KeyboardSettings) {
        let landscape = screenSize.width > screenSize.height
        splits = settings.splitKeyboard
        let keys: CGFloat
        if traits.userInterfaceIdiom == .pad {
            display = .pad
            keys = landscape ? 300 : 264
            stripHeight = 50
        } else if Self.isUnfolded(traits: traits, screenSize: screenSize) {
            // Upright, the keys stay below the fold; sideways, the halves get keys close to square.
            display = landscape ? .unfoldedLandscape : .unfolded
            keys = landscape ? 236 : 252
            stripHeight = 46
        } else if landscape {
            display = .phoneLandscape
            keys = 162
            stripHeight = 38
        } else {
            display = .phone
            keys = screenSize.height >= 800 ? 216 : 206
            stripHeight = 44
        }
        keysHeight = (keys * settings.keySize.heightMultiplier).rounded()
    }

    /// The iPhone Duo's inner display: an iPhone with regular size classes both ways (669 x 951 pt).
    /// The screen size backs up the traits, which an extension may get late or not at all.
    private static func isUnfolded(traits: UITraitCollection, screenSize: CGSize) -> Bool {
        guard traits.userInterfaceIdiom == .phone else { return false }
        if traits.horizontalSizeClass == .regular && traits.verticalSizeClass == .regular { return true }
        return min(screenSize.width, screenSize.height) >= 600
    }

    func geometry(width: CGFloat) -> KeyboardGeometry.Metrics {
        switch display {
        case .phone:
            var metrics = KeyboardGeometry.Metrics.phonePortrait
            // The keyboard's glass has round corners now; the caps keep clear of them.
            if #available(iOS 26.0, *) { metrics.sideInset = 6 }
            return metrics
        case .phoneLandscape: return .phoneLandscape
        case .unfolded: return .unfoldedPortrait
        case .unfoldedLandscape: return .unfoldedLandscape(width: width, split: splits && width >= 700)
        case .pad: return .pad
        }
    }
}
