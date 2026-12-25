import CoreGraphics
import Foundation
import UmlautLayout
@testable import UmlautInput

@MainActor
final class ManualClock: TouchClock {
    var now: TimeInterval = 100
    private(set) var deadline: TimeInterval?
    func wake(at time: TimeInterval?) { deadline = time }
}

/// Synthetic fingers on a `TouchEngine`: records what it types and shows, and switches layers the
/// way the keyboard does.
@MainActor
final class TouchRig: TouchEngineDelegate {
    final class Finger {
        let id: Int
        var point: CGPoint
        init(_ id: Int, _ point: CGPoint) { self.id = id; self.point = point }
    }

    let clock = ManualClock()
    let engine: TouchEngine
    let size: CGSize
    private(set) var events: [KeyEvent] = []
    private(set) var effects: [TouchEffect] = []
    private(set) var pressed: Set<String> = []
    private(set) var bubble: TouchBubble?
    var onEvent: ((KeyEvent) -> Void)?
    private var ids = 0

    convenience init(_ layout: KeyboardLayout = GermanLayouts.letters(), width: CGFloat) {
        self.init(layout, size: CGSize(width: width, height: 216))
    }

    init(_ layout: KeyboardLayout = GermanLayouts.letters(), size: CGSize = CGSize(width: 390, height: 216)) {
        self.size = size
        engine = TouchEngine(clock: clock)
        engine.headroom = 44
        engine.delegate = self
        show(layout)
        onEvent = { [unowned self] event in
            guard case .tap(let key, _) = event, case .switchLayer(let layer) = key.action else { return }
            self.show(GermanLayouts.layout(for: layer))
        }
    }

    func show(_ layout: KeyboardLayout) {
        engine.setGeometry(KeyboardGeometry(layout: layout, size: size, metrics: .phonePortrait))
    }

    func touchEngine(_ engine: TouchEngine, didProduce event: KeyEvent) { events.append(event); onEvent?(event) }
    func touchEngine(_ engine: TouchEngine, show effect: TouchEffect) {
        effects.append(effect)
        switch effect {
        case .press(let id): pressed.insert(id)
        case .release(let id): pressed.remove(id)
        case .bubble(let b): bubble = b
        default: break
        }
    }

    var geometry: KeyboardGeometry { engine.geometry! }
    var layer: KeyboardLayer { geometry.layout.layer }
    func frame(_ id: String) -> KeyFrame { geometry.keyFrames.first { $0.key.id == id || $0.key.label == id }! }
    func center(_ id: String) -> CGPoint { frame(id).center }

    /// Runs the clock, firing the engine's timer on the way like a run loop would.
    func wait(_ seconds: TimeInterval) {
        let end = clock.now + seconds
        while let deadline = clock.deadline, deadline <= end {
            clock.now = max(clock.now, deadline)
            engine.timerFired()
        }
        clock.now = end
    }

    /// The main thread is busy: time passes and nothing fires.
    func stall(_ seconds: TimeInterval) { clock.now += seconds }

    private func input(_ f: Finger) -> TouchInput { TouchInput(id: f.id, point: f.point, time: clock.now) }

    @discardableResult
    func land(at point: CGPoint) -> Finger {
        ids += 1
        let finger = Finger(ids, point)
        engine.began([input(finger)])
        return finger
    }
    func press(_ id: String) -> Finger { land(at: center(id)) }
    func pressTogether(_ keys: [String]) -> [Finger] {
        let fingers = keys.map { id -> Finger in ids += 1; return Finger(ids, center(id)) }
        engine.began(fingers.map(input))
        return fingers
    }
    func move(_ f: Finger, to point: CGPoint, after seconds: TimeInterval = 0) {
        wait(seconds)
        f.point = point
        engine.moved([input(f)])
    }
    func move(_ f: Finger, by dx: CGFloat, _ dy: CGFloat = 0, after seconds: TimeInterval = 0) {
        move(f, to: CGPoint(x: f.point.x + dx, y: f.point.y + dy), after: seconds)
    }
    func lift(_ fingers: Finger...) { engine.ended(fingers.map(input)) }
    func cancel(_ fingers: Finger...) { engine.cancelled(fingers.map(input)) }
    func tap(_ ids: String...) { for id in ids { lift(press(id)) } }

    /// Drags along the centres of `keys`, a point every 8 ms and about 9 pt.
    func glide(_ f: Finger, over keys: [String]) {
        for id in keys {
            let from = f.point, to = center(id)
            let steps = max(2, Int(hypot(to.x - from.x, to.y - from.y) / 9))
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps)
                move(f, to: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), after: 0.008)
            }
        }
    }

    /// The events in a compact form; glide previews are left out.
    var log: [String] {
        events.compactMap { event in
            switch event {
            case .tap(let key, _): return key.id
            case .alternate(let text, _): return "alt:\(text)"
            case .hold(let key): return "hold:\(key.id)"
            case .glide: return "glide"
            case .glideMoved: return nil
            case .glideCancelled: return "glide-cancelled"
            case .deleteRepeat(let wordwise): return wordwise ? "repeat-word" : "repeat"
            case .deleteDrag(let words): return "drag:\(words)"
            case .deleteDragEnded(let words): return "drag-end:\(words)"
            case .moveCursor(let n): return "cursor:\(n)"
            case .shiftDoubleTap: return "caps"
            case .shiftHeld(let on): return on ? "shift-down" : "shift-up"
            case .shiftSlide(let key): return "SHIFT-\(key.id)"
            case .openSettings: return "settings"
            }
        }
    }

    func ticks() -> Int { effects.filter { $0 == .haptic(.tick) }.count }
    func reset() { events = []; effects = [] }
}
