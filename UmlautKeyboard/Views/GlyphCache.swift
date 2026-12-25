import UIKit

/// What a key shows, drawn once into an image and shared by every key, shift state and layer that
/// shows the same.
struct Glyph: Hashable {
    enum Content: Hashable {
        case text(String)
        case symbol(String)
        case none
    }
    var content: Content
    var size: CGFloat
    var weight: UIFont.Weight = .regular
    var color: UIColor
    /// Longer text shrinks to this width.
    var maxWidth: CGFloat = .infinity
    /// How far below the middle of the key a text's baseline or a symbol's middle is; nil centres
    /// the capitals.
    var offset: CGFloat?
    /// The small digit or symbol in the key's top right corner.
    var corner: Content = .none
    var cornerColor: UIColor = .clear
    /// The key's size. The image is centred on the key, so it only has to match the key pixel for
    /// pixel in parity – except with a corner glyph, which needs all of it.
    var cap: CGSize
}

@MainActor
final class GlyphCache {
    private var images: [Glyph: CGImage] = [:]
    var scale: CGFloat = 3 { didSet { if scale != oldValue { images.removeAll() } } }
    /// Some symbols have a drawing of their own for dark surroundings.
    var isDark = false { didSet { if isDark != oldValue { images.removeAll() } } }

    func removeAll() { images.removeAll() }

    func image(_ glyph: Glyph) -> CGImage? {
        // Only the parity of the cap matters without a corner glyph: keys of any size share.
        var key = glyph
        if glyph.corner == .none {
            key.cap = CGSize(width: parity(glyph.cap.width), height: parity(glyph.cap.height))
        }
        if let image = images[key] { return image }
        guard let image = draw(key) else { return nil }
        images[key] = image
        return image
    }

    private func parity(_ length: CGFloat) -> CGFloat { CGFloat(Int((length * scale).rounded()) % 2) }

    private func draw(_ glyph: Glyph) -> CGImage? {
        let main = prepare(glyph.content, glyph, isDark: isDark)
        let width: Int, height: Int
        if glyph.corner == .none {
            // Symmetric around the middle of the key, whatever sits above or below it.
            width = Int((main.size.width * scale / 2).rounded(.up)) * 2 + 4 + Int(glyph.cap.width)
            height = Int(((main.size.height / 2 + main.offset) * scale).rounded(.up)) * 2 + 4 + Int(glyph.cap.height)
        } else {
            width = Int((glyph.cap.width * scale).rounded())
            height = Int((glyph.cap.height * scale).rounded())
        }
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let size = CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        main.draw(context, CGPoint(x: size.width / 2, y: size.height / 2))
        if glyph.corner != .none {
            var small = Glyph(content: glyph.corner, size: 9.5, weight: .medium, color: glyph.cornerColor, cap: glyph.cap)
            if case .symbol = glyph.corner { small.size = 9 }
            // The filled face for dark keys would be a blob at this size.
            let corner = prepare(small.content, small, isDark: false)
            corner.draw(context, CGPoint(x: size.width - 4 - corner.size.width / 2, y: size.height - 8))
        }
        return context.makeImage()
    }

    private struct Drawing {
        var size: CGSize
        /// How far it is off the middle it is drawn around.
        var offset: CGFloat = 0
        /// Draws around a middle point, y up.
        var draw: (CGContext, CGPoint) -> Void
    }

    private func prepare(_ content: Glyph.Content, _ glyph: Glyph, isDark: Bool) -> Drawing {
        switch content {
        case .none:
            return Drawing(size: .zero) { _, _ in }
        case .text(let text):
            func line(_ size: CGFloat) -> (line: CTLine, width: CGFloat, font: UIFont) {
                let font = UIFont.systemFont(ofSize: size, weight: glyph.weight)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                    .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): glyph.color.cgColor]))
                return (line, CTLineGetTypographicBounds(line, nil, nil, nil), font)
            }
            var set = line(glyph.size)
            if set.width > glyph.maxWidth { set = line(max(glyph.size * 0.6, glyph.size * glyph.maxWidth / set.width)) }
            let (ctLine, lineWidth, font) = set
            let baseline = glyph.offset ?? font.capHeight / 2
            let height = font.ascender - font.descender
            return Drawing(size: CGSize(width: lineWidth, height: height), offset: baseline) { context, middle in
                context.textPosition = CGPoint(x: middle.x - lineWidth / 2, y: ((middle.y - baseline) * self.scale).rounded() / self.scale)
                CTLineDraw(ctLine, context)
            }
        case .symbol(let name):
            let configuration = UIImage.SymbolConfiguration(pointSize: glyph.size, weight: UIImage.SymbolWeight(glyph.weight))
            let style = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
            guard let symbol = UIImage(systemName: name, compatibleWith: style)?.applyingSymbolConfiguration(configuration)?
                .withTintColor(glyph.color, renderingMode: .alwaysOriginal) else { return Drawing(size: .zero) { _, _ in } }
            let size = symbol.size, offset = glyph.offset ?? 0
            return Drawing(size: size, offset: abs(offset)) { context, middle in
                context.saveGState()
                // UIKit draws y down.
                context.translateBy(x: middle.x - size.width / 2, y: middle.y - offset + size.height / 2)
                context.scaleBy(x: 1, y: -1)
                UIGraphicsPushContext(context)
                symbol.draw(in: CGRect(origin: .zero, size: size))
                UIGraphicsPopContext()
                context.restoreGState()
            }
        }
    }
}

extension UIImage.SymbolWeight {
    fileprivate init(_ weight: UIFont.Weight) {
        switch weight {
        case .medium: self = .medium
        case .semibold: self = .semibold
        case .light: self = .light
        default: self = .regular
        }
    }
}

/// Layers of the keyboard change without implicit animations: what fades does so explicitly.
final class Still: NSObject, CALayerDelegate, Sendable {
    static let shared = Still()
    func action(for layer: CALayer, forKey event: String) -> (any CAAction)? { NSNull() }
}

extension CALayer {
    static func still() -> CALayer {
        let layer = CALayer()
        layer.delegate = Still.shared
        return layer
    }

    func fade(_ keyPath: String, from: Any?, to: Any?, _ duration: CFTimeInterval, timing: CAMediaTimingFunctionName = .easeOut) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        add(animation, forKey: keyPath)
    }
}
