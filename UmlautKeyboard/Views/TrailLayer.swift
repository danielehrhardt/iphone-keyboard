import UIKit

/// The stroke behind a gliding finger: the path of the last moments, tapering off towards its
/// tail. One filled shape, rebuilt at most once per frame however many samples arrive.
@MainActor
final class TrailLayer {
    let root = CAShapeLayer()
    private var points: [(point: CGPoint, time: CFTimeInterval)] = []
    private var link: CADisplayLink?
    private var isDirty = false

    private static let life: CFTimeInterval = 0.32
    private static let width: CGFloat = 8

    init() {
        root.delegate = Still.shared
        root.zPosition = 1
    }

    var color: UIColor = .systemBlue { didSet { root.fillColor = color.withAlphaComponent(0.75).cgColor } }

    func add(_ new: [CGPoint]) {
        let now = CACurrentMediaTime()
        if link == nil {
            points.removeAll(keepingCapacity: true)
            root.path = nil
            root.removeAnimation(forKey: "opacity")
            root.opacity = 1
            let link = CADisplayLink(target: Target(self), selector: #selector(Target.tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        for p in new {
            if let last = points.last?.point, hypot(last.x - p.x, last.y - p.y) < 2 { continue }
            points.append((p, now))
        }
        isDirty = true
    }

    func end() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        root.opacity = 0
        root.fade("opacity", from: 1, to: 0, 0.18)
    }

    /// A display link keeps its target alive; this one lets the trail go.
    private final class Target {
        weak var trail: TrailLayer?
        init(_ trail: TrailLayer) { self.trail = trail }
        @MainActor @objc func tick() { trail?.redraw() }
    }

    private func redraw() {
        let now = CACurrentMediaTime()
        let old = points.prefix { now - $0.time > Self.life }.count
        // A resting finger draws its tail in; once nothing is left to shrink there is nothing to do.
        guard isDirty || points.count > 1 else { return }
        isDirty = false
        if old > 0 { points.removeFirst(min(old, points.count - 1)) }
        root.path = Self.outline(points.map(\.point), widths: points.map { p in
            let life = 1 - (now - p.time) / Self.life
            return Self.width * CGFloat(max(0, life * (2 - life)))
        })
    }

    /// A disc at every point and a wedge between each two, all wound the same way, so that the
    /// stroke stays whole where it turns sharply or crosses itself.
    static func outline(_ raw: [CGPoint], widths: [CGFloat]) -> CGPath {
        let path = CGMutablePath()
        guard raw.count > 1 else { return path }
        var p = raw
        for i in 1..<(raw.count - 1) {
            p[i] = CGPoint(x: (raw[i - 1].x + 2 * raw[i].x + raw[i + 1].x) / 4, y: (raw[i - 1].y + 2 * raw[i].y + raw[i + 1].y) / 4)
        }
        for i in p.indices {
            let r = widths[i] / 2
            guard r > 0.2 else { continue }
            path.addEllipse(in: CGRect(x: p[i].x - r, y: p[i].y - r, width: 2 * r, height: 2 * r))
            guard i > 0 else { continue }
            let a = p[i - 1], b = p[i], ra = widths[i - 1] / 2
            let length = max(hypot(b.x - a.x, b.y - a.y), 0.001)
            let nx = (b.y - a.y) / length, ny = -(b.x - a.x) / length
            path.move(to: CGPoint(x: a.x + nx * ra, y: a.y + ny * ra))
            path.addLine(to: CGPoint(x: b.x + nx * r, y: b.y + ny * r))
            path.addLine(to: CGPoint(x: b.x - nx * r, y: b.y - ny * r))
            path.addLine(to: CGPoint(x: a.x - nx * ra, y: a.y - ny * ra))
            path.closeSubpath()
        }
        return path
    }
}
