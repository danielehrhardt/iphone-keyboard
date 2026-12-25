import UIKit
import UmlautInput

/// Draws a `TouchBubble`: a floating plate right above the key, like the system's since iOS 26.
/// Everything is one layer (plus a pool for the rows of alternates), so showing the next key's
/// preview moves a layer and swaps an image.
@MainActor
final class BubbleLayer {
    let root = CALayer.still()
    private let selection = CALayer.still()
    private var cells: [CALayer] = []
    private var shown: TouchBubble?
    private let glyphs: GlyphCache
    private var theme: KeyboardTheme

    init(glyphs: GlyphCache, theme: KeyboardTheme) {
        self.glyphs = glyphs
        self.theme = theme
        root.contentsGravity = .center
        root.cornerCurve = .continuous
        root.shadowColor = UIColor.black.cgColor
        root.shadowRadius = 9
        root.shadowOffset = CGSize(width: 0, height: 3)
        root.opacity = 0
        root.zPosition = 2
        selection.cornerCurve = .continuous
        apply(theme: theme)
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        root.backgroundColor = theme.bubble.cgColor
        root.shadowOpacity = theme.bubbleShadowOpacity
        root.borderWidth = theme.capOutline == nil ? 0 : 1
        root.borderColor = theme.capOutline?.cgColor
        selection.backgroundColor = theme.bubbleSelection.cgColor
        if shown != nil { hide() }
    }

    func show(_ bubble: TouchBubble) {
        defer { shown = bubble }
        root.removeAnimation(forKey: "opacity")
        root.opacity = 1
        if root.bounds.size != bubble.frame.size {
            root.bounds = CGRect(origin: .zero, size: bubble.frame.size)
            root.cornerRadius = min(bubble.frame.height * 0.27, 18)
            root.shadowPath = CGPath(roundedRect: root.bounds, cornerWidth: root.cornerRadius, cornerHeight: root.cornerRadius, transform: nil)
        }
        root.position = CGPoint(x: bubble.frame.midX, y: bubble.frame.midY)
        root.contentsScale = glyphs.scale
        if bubble.selected == nil {
            if shown?.selected != nil { showRow(nil) }
            root.contents = bubble.options.first.flatMap { image($0, selected: false, size: previewSize(bubble), cap: bubble.frame.size) }
        } else {
            root.contents = nil
            showRow(bubble)
        }
    }

    func hide() {
        guard let old = shown else { return }
        shown = nil
        root.opacity = 0
        root.fade("opacity", from: 1, to: 0, old.selected == nil ? 0.09 : 0.14)
    }

    /// The glyph is ready before the key is first pressed.
    func prepare(_ bubble: TouchBubble) {
        for option in bubble.options { _ = image(option, selected: false, size: previewSize(bubble), cap: bubble.frame.size) }
    }

    private func previewSize(_ bubble: TouchBubble) -> CGFloat { min(36, bubble.frame.height * 0.66).rounded() }

    private func image(_ option: TouchBubble.Option, selected: Bool, size: CGFloat, cap: CGSize) -> CGImage? {
        let color = selected ? theme.bubbleSelectedText : theme.text
        switch option {
        case .text(let text): return glyphs.image(Glyph(content: .text(text), size: size, color: color, maxWidth: cap.width - 4, cap: cap))
        case .settings: return glyphs.image(Glyph(content: .symbol("gearshape"), size: size * 0.8, color: color, cap: cap))
        }
    }

    private func showRow(_ bubble: TouchBubble?) {
        guard let bubble, let selected = bubble.selected else {
            selection.removeFromSuperlayer()
            cells.forEach { $0.isHidden = true }
            return
        }
        if selection.superlayer == nil { root.insertSublayer(selection, at: 0) }
        while cells.count < bubble.options.count {
            let cell = CALayer.still()
            cell.contentsGravity = .center
            root.addSublayer(cell)
            cells.append(cell)
        }
        let origin = bubble.frame.origin
        for (i, cell) in cells.enumerated() {
            cell.isHidden = i >= bubble.options.count
            guard i < bubble.options.count else { continue }
            cell.frame = aligned(bubble.cell(at: i).offsetBy(dx: -origin.x, dy: -origin.y))
            cell.contentsScale = glyphs.scale
            cell.contents = image(bubble.options[i], selected: i == selected, size: min(24, cell.bounds.height * 0.56).rounded(), cap: cell.bounds.size)
        }
        selection.frame = cells[selected].frame
        selection.cornerRadius = min(selection.bounds.height * 0.24, 10)
    }

    private func aligned(_ r: CGRect) -> CGRect { r.aligned(to: glyphs.scale) }
}

extension CGRect {
    /// On whole pixels, so that glyph images centred in it stay sharp.
    func aligned(to scale: CGFloat) -> CGRect {
        let x0 = (minX * scale).rounded() / scale, x1 = (maxX * scale).rounded() / scale
        let y0 = (minY * scale).rounded() / scale, y1 = (maxY * scale).rounded() / scale
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}
