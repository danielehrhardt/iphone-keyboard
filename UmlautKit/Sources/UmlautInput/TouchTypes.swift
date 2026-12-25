import CoreGraphics
import Foundation
import UmlautLayout

/// One finger at one moment, as `TouchEngine` takes it: `samples` are the digitizer readings since
/// the last call (coalesced touches), the newest last; empty means `point` alone.
public struct TouchInput: Sendable {
    public struct Sample: Equatable, Sendable {
        public var point: CGPoint
        public var time: TimeInterval
        public init(_ point: CGPoint, _ time: TimeInterval) { self.point = point; self.time = time }
    }

    /// Stable from landing to lift.
    public var id: Int
    public var point: CGPoint
    public var time: TimeInterval
    public var samples: [Sample]

    public init(id: Int, point: CGPoint, time: TimeInterval, samples: [Sample] = []) {
        self.id = id; self.point = point; self.time = time; self.samples = samples
    }
}

/// The time source of the engine: `now` shares its base with `TouchInput.time`.
@MainActor
public protocol TouchClock: AnyObject {
    var now: TimeInterval { get }
    /// Call `TouchEngine.timerFired()` at `time`; replaces the request before, nil drops it.
    func wake(at time: TimeInterval?)
}

/// Settings that change what a touch means.
public struct TouchFeatures: Equatable, Sendable {
    public var glides: Bool
    public var preview: Bool
    public var trail: Bool
    /// Holding a top-row letter offers its digit first.
    public var holdDigits: Bool

    public init(glides: Bool = true, preview: Bool = true, trail: Bool = true, holdDigits: Bool = true) {
        self.glides = glides; self.preview = preview; self.trail = trail; self.holdDigits = holdDigits
    }
}

/// What the view shows for the fingers. Key ids that are not on screen (any more) are ignored.
public enum TouchEffect: Equatable, Sendable {
    public enum Haptic: Sendable { case key, function, delete, tick, glide }

    case press(String)
    case release(String)
    /// The bubble over a key, in the surface's coordinates; nil hides it.
    case bubble(TouchBubble?)
    /// New points of the glide in flight; the first call starts the trail.
    case trail([CGPoint])
    case trailEnded
    /// The space bar drives the cursor: the caps go blank.
    case trackpad(Bool)
    case haptic(Haptic)
}

@MainActor
public protocol TouchEngineDelegate: AnyObject {
    func touchEngine(_ engine: TouchEngine, didProduce event: KeyEvent)
    func touchEngine(_ engine: TouchEngine, show effect: TouchEffect)
}

extension KeyboardLayout {
    /// Digit reached by holding a top-row letter, by key id: q → 1 … p → 0 on every layout
    /// (the sixth key is z on QWERTZ and y on QWERTY).
    public var holdDigits: [String: String] {
        guard layer == .letters, let row = rows.first else { return [:] }
        let digits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
        return Dictionary(zip(row.keys.filter(\.isLetter).map(\.id), digits), uniquingKeysWith: { first, _ in first })
    }
}
