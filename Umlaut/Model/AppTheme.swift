import SwiftUI
import UmlautServices

extension KeyboardSettings.Accent {

    /// The colour as the keyboard shows it.
    var color: Color {
        Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
    }

    /// The colour for the app's own controls and text: darker on white where the bright one (orange,
    /// green, turquoise) could not be read.
    var tint: Color {
        Color(uiColor: UIColor { traits in
            let wanted = traits.accessibilityContrast == .high ? 5.0 : 3.6
            var c = (self.rgb.r, self.rgb.g, self.rgb.b)
            if traits.userInterfaceStyle != .dark {
                while 1.05 / (Self.luminance(c) + 0.05) < wanted { c = (c.0 * 0.96, c.1 * 0.96, c.2 * 0.96) }
            }
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    /// Text on top of `tint`.
    var onTint: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark && Self.luminance(self.rgb) > 0.3 ? .black : .white
        })
    }

    private static func luminance(_ c: (Double, Double, Double)) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
    }
}

extension KeyboardSettings.Theme {
    /// `nil` means "follow the system".
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
