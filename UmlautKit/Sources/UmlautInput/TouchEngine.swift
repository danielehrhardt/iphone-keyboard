import CoreGraphics
import Foundation
import UmlautLayout

/// Turns raw touches into `KeyEvent`s, in the order the fingers landed, and tells the view what to
/// show meanwhile. No touch is ever lost or reordered:
///
/// - A second finger settles the first one's key at once (two-thumb rollover).
/// - Whatever lands while a glide is in flight waits behind it.
/// - A touch the system takes back a moment after it landed is typed anyway.
/// - A thumb skidding over the space bar types a space unless the cursor really moved.
///
/// Every finger is in exactly one `Phase`; `land`, `moved`, `finish` and `deadlinePassed` are the
/// transitions between them.
@MainActor
public final class TouchEngine {
    public weak var delegate: (any TouchEngineDelegate)?
    public var features = TouchFeatures()
    public var shift: ShiftState = .off
    /// Likely next letters own a larger area (see `KeyboardGeometry.keyFrame(at:prior:)`).
    public var letterPrior: LetterPrior?
    /// Learned centre shifts of the letter keys (see `TapMap`); nil = the printed centres.
    public var tapOffsets: TapMap.Offsets?
    /// Room above the keys the bubbles may use (the suggestion strip).
    public var headroom: CGFloat = 0
    public private(set) var geometry: KeyboardGeometry?

    private let clock: any TouchClock

    public init(clock: any TouchClock) { self.clock = clock }

    // MARK: Tuning

    public enum Timing {
        /// How long a finger rests on a key before its hold action or bubble.
        public static let longPress: TimeInterval = 0.42
        /// A finger on shift for longer than this when another one lands is holding it (capitals
        /// until it lets go); a shorter one was a quick tap rolling over into the next letter.
        public static let shiftHold: TimeInterval = 0.15
        public static let shiftDoubleTap: TimeInterval = 0.35
        public static let glidePreview: TimeInterval = 0.06
        public static let firstRepeat: TimeInterval = 0.54
        public static let nextRepeat: TimeInterval = 0.09
        /// Held backspace deletes whole words after this many characters, at half the pace.
        static let charactersBeforeWords = 18
        /// A cancelled touch younger than this can only have been a tap.
        static let quickTap: TimeInterval = 0.25
        /// A timer this late means the main thread was stalled and the lift is most likely queued
        /// right behind it: the finger gets a fresh window instead of a hold it never made.
        static let stall: TimeInterval = 0.3
    }

    /// The bottom-row period key: its hold bubble ends in a gear that opens the app's settings.
    static let settingsKeyID = "."

    /// Travel before a tap follows the finger to a neighbouring key.
    private func slideThreshold(_ g: KeyboardGeometry) -> CGFloat { max(10, g.unitWidth * 0.3) }
    /// Travel before a touch on a letter becomes a glide: most of a key, so a sloppy tap stays one.
    private func glideThreshold(_ g: KeyboardGeometry) -> CGFloat { max(20, g.unitWidth * 0.75) }
    /// Sideways travel before the space bar drives the cursor; thumbs at speed skid less than this.
    private func cursorThreshold(_ g: KeyboardGeometry) -> CGFloat { max(22, g.unitWidth * 0.7) }
    private func cursorStep(_ g: KeyboardGeometry) -> CGFloat { max(12, g.unitWidth * 0.5) }
    /// Travel per word on a drag from backspace. The number pads' keys are far too wide to count in.
    private func wordStep(_ g: KeyboardGeometry) -> CGFloat { 0.9 * min(g.unitWidth + g.horizontalGap, g.size.width / 9) }

    // MARK: State

    private final class Finger {
        enum Phase {
            /// On a key, nothing decided: a tap unless it moves or stays.
            case pressing
            case gliding(announced: Bool, lastPreview: TimeInterval)
            case choosing(TouchBubble)
            /// Drives the cursor. `held`: armed by resting on the bar, so a lift without a step
            /// types nothing; otherwise that was a skid and types the space.
            case cursor(anchorX: CGFloat, steps: Int, held: Bool)
            case deleting(repeats: Int)
            case deleteDrag(words: Int)
            case shift
            /// Shift stays down while another finger types.
            case shiftHeld
            /// Slid up off "123" onto the symbols it opened; types one and returns to the letters.
            case layerSlide
            case globe
            /// Did what it was there for; the lift means nothing.
            case spent
        }

        let id: Int
        let order: Int
        let start: KeyFrame
        let startPoint: CGPoint
        let landed: TimeInterval
        var phase: Phase
        var current: KeyFrame
        var points: [CGPoint]
        var times: [TimeInterval]
        /// Farthest the finger got from where it landed.
        var reach: CGFloat = 0
        var deadline: TimeInterval?
        var holdDelay: TimeInterval = 0
        /// Where the finger rested when its bubble opened, and the option it was given.
        var choosingFrom: (x: CGFloat, option: Int) = (0, 0)
        /// Number of points it had by then.
        var pointsBeforeBubble = 0
        /// Being settled right now: a layer switch caused by its neighbour must not throw it away.
        var isSpared = false

        init(_ touch: TouchInput, order: Int, on frame: KeyFrame, phase: Phase) {
            id = touch.id; self.order = order
            start = frame; current = frame; startPoint = touch.point; landed = touch.time
            self.phase = phase
            points = [touch.point]; times = [touch.time]
        }

        var lastPoint: CGPoint { points[points.count - 1] }
        var stayed: Bool { current.key.id == start.key.id }
        var isGliding: Bool { if case .gliding = phase { return true } else { return false } }

        /// Whether its key is decided the moment another finger types.
        var settlesForOthers: Bool {
            switch phase {
            case .pressing, .shift, .choosing, .deleteDrag: return true
            case .cursor(_, let steps, let held): return steps == 0 && !held
            default: return false
            }
        }

        func record(_ touch: TouchInput) {
            if touch.samples.isEmpty {
                points.append(touch.point); times.append(touch.time)
            } else {
                for s in touch.samples { points.append(s.point); times.append(s.time) }
            }
            reach = max(reach, distance(touch.point, startPoint))
        }
    }

    private var fingers: [Finger] = []
    private var landings = 0
    /// Events of fingers that landed after a glide still in flight.
    private var waiting: [(order: Int, event: KeyEvent)] = []
    private var lastShiftTap: TimeInterval?
    private var holdDigits: [String: String] = [:]
    private var bubbleOwner: Int?
    private var trailOwner: Int?
    private var layoutGeneration = 0
    public private(set) var isTrackpad = false

    // MARK: Input

    /// The keys on screen. Another layer or size ends every touch in flight, except a "123" slide,
    /// which goes on over the symbols it opened.
    public func setGeometry(_ new: KeyboardGeometry) {
        guard new != geometry else { return }
        let old = geometry
        geometry = new
        layoutGeneration += 1
        holdDigits = new.layout.holdDigits
        guard let old else { return }
        if old.size != new.size {
            cancelTouches()
        } else if old.layout.layer != new.layout.layer {
            cancelTouches { if case .layerSlide = $0.phase { return true } else { return false } }
        }
    }

    public func began(_ touches: [TouchInput]) {
        guard !touches.isEmpty, geometry != nil else { return }
        let incoming = touches.sorted { $0.time < $1.time }
        settleOthers(at: incoming[0].time)
        // The key just settled may have switched the layer: the new touches belong to the keys on
        // screen now. Fingers landing together all aimed at the same screen, though, whatever the
        // first of them switches.
        guard let shown = geometry else { return }
        let generation = layoutGeneration
        for (i, touch) in incoming.enumerated() {
            if i > 0 { settleOthers(at: touch.time) }
            guard let frame = hit(touch.point, on: layoutGeneration == generation ? geometry ?? shown : shown) else { continue }
            land(touch, on: frame)
        }
        updateWake()
    }

    public func moved(_ touches: [TouchInput]) {
        for touch in touches {
            guard let geometry, let finger = fingers.first(where: { $0.id == touch.id }) else { continue }
            finger.record(touch)
            move(finger, touch, geometry)
        }
        updateWake()
    }

    public func ended(_ touches: [TouchInput]) {
        settle(touches.compactMap { touch in fingers.first { $0.id == touch.id }.map { ($0, touch) } })
        updateWake()
    }

    public func cancelled(_ touches: [TouchInput]) {
        var rescued: [(Finger, TouchInput?)] = []
        for touch in touches {
            guard let finger = fingers.first(where: { $0.id == touch.id }) else { continue }
            // The system took the touch back (an edge gesture it was still weighing, an alert …)
            // from what can only have been a tap: type it rather than lose it.
            if isQuickTap(finger, touch) { rescued.append((finger, nil)) } else { abandon(finger) }
        }
        settle(rescued)
        flushWaiting()
        updateWake()
    }

    /// Ends everything in flight, typing nothing but what already waits behind a glide.
    public func cancelTouches() {
        cancelTouches { _ in false }
        updateWake()
    }

    /// A suggestion is about to be picked: types the letters still held down first.
    public func settleLetters() {
        guard let geometry else { return }
        settle(fingers.filter { $0.settlesForOthers && $0.current.key.isLetter && !isSettingOutToGlide($0, geometry) }.map { ($0, nil) })
        updateWake()
    }

    /// Call at the time asked for with `TouchClock.wake(at:)`.
    public func timerFired() {
        let now = clock.now
        for finger in fingers {
            guard let deadline = finger.deadline, deadline <= now + 0.001 else { continue }
            if now - deadline > Timing.stall { rest(finger, for: finger.holdDelay) } else { deadlinePassed(finger) }
        }
        updateWake()
    }

    /// A tap that did not come from a finger (VoiceOver).
    public func activate(_ key: Key) {
        guard let frame = geometry?.keyFrame(for: key) else { return }
        let touch = TouchInput(id: Int.min, point: frame.center, time: clock.now)
        settleOthers(at: touch.time)
        land(touch, on: frame)
        ended([touch])
    }

    /// What holding the key or tapping it twice does, for those who can only activate it.
    public func holdEvents(for key: Key) -> [KeyEvent] {
        if key.action == .shift { return shift == .locked ? [] : [.shiftDoubleTap] }
        if key.longPressAction != nil { return [.hold(key)] }
        let plain = key.character.map { cased(String($0), key) }
        return holdOptions(for: key).compactMap { option in
            switch option {
            case .text(let text): return text == plain ? nil : .alternate(text, key)
            case .settings: return .openSettings
            }
        }
    }

    /// Does one of `holdEvents(for:)`.
    public func perform(_ event: KeyEvent) {
        settleOthers(at: clock.now)
        emit(event)
        updateWake()
    }

    /// The system owns the globe key (tap = next keyboard, hold = the list): its raw events go to
    /// `handleInputModeList(from:with:)`.
    public func isOnGlobe(_ id: Int) -> Bool {
        fingers.contains { if $0.id == id, case .globe = $0.phase { return true } else { return false } }
    }

    // MARK: Landing

    private func hit(_ point: CGPoint, on geometry: KeyboardGeometry) -> KeyFrame? {
        geometry.keyFrame(at: point, prior: letterPrior, offsets: tapOffsets)
    }

    private func land(_ touch: TouchInput, on frame: KeyFrame) {
        // A touch whose end never arrived.
        if let stale = fingers.first(where: { $0.id == touch.id }) { abandon(stale) }
        landings += 1
        let finger = Finger(touch, order: landings, on: frame, phase: .pressing)
        fingers.append(finger)
        show(.press(frame.key.id))
        switch frame.key.action {
        case .globe:
            finger.phase = .globe
        case .backspace:
            finger.phase = .deleting(repeats: 0)
            show(.haptic(.delete))
            rest(finger, for: Timing.firstRepeat)
            emit(.tap(frame.key, at: touch.point), from: finger)
        case .shift:
            finger.phase = .shift
            show(.haptic(.function))
        case .character, .space:
            show(.haptic(.key))
            showPreview(finger)
            rest(finger, for: Timing.longPress)
        case .newline, .switchLayer, .emoji, .dismiss:
            show(.haptic(.function))
            rest(finger, for: Timing.longPress)
        }
    }

    /// Another finger is about to type: decide what the ones already down meant.
    private func settleOthers(at time: TimeInterval) {
        guard !fingers.isEmpty, let geometry else { return }
        for finger in fingers {
            switch finger.phase {
            case .deleting:
                // A repeat after the other thumb's letter would eat it.
                finger.deadline = nil
                finger.phase = .spent
            case .shift where finger.stayed && time - finger.landed >= Timing.shiftHold:
                finger.phase = .shiftHeld
                emit(.shiftHeld(true), from: finger)
            case .pressing where isSettingOutToGlide(finger, geometry):
                beginGlide(finger)
            default:
                break
            }
        }
        settle(fingers.filter(\.settlesForOthers).map { ($0, nil) })
    }

    /// Already travelling: a glide in the making, decided at its own lift.
    private func isSettingOutToGlide(_ finger: Finger, _ geometry: KeyboardGeometry) -> Bool {
        guard case .pressing = finger.phase, finger.start.key.isLetter, features.glides else { return false }
        return distance(finger.lastPoint, finger.startPoint) > slideThreshold(geometry)
    }

    /// Someone who rested on the first letter of a glide, thinking, finds the bubble open. Picking
    /// from it goes along the row, to and fro and a little up or down, but not straight to the row
    /// below, nor over the bubble, nor far past its ends.
    private func setsOffToGlide(_ finger: Finger, from bubble: TouchBubble, _ g: KeyboardGeometry) -> Bool {
        guard features.glides, finger.start.key.isLetter else { return false }
        let p = finger.lastPoint, way = finger.points[(finger.pointsBeforeBubble - 1)...], row = g.rowHeight + g.verticalGap
        func isSteep(from q: CGPoint) -> Bool { abs(p.y - q.y) > abs(p.x - q.x) * 0.6 }
        if p.x < bubble.frame.minX - g.unitWidth * 4 || p.x > bubble.frame.maxX + g.unitWidth * 4 { return true }
        if p.y < bubble.frame.minY - row / 2 { return isSteep(from: way.first!) }
        return p.y > way.first!.y + row / 2 && way.contains { p.y - $0.y > max(row * 0.9, 44) && isSteep(from: $0) }
    }

    /// Finishes several fingers in the order they landed: where they lifted, or where they are.
    private func settle(_ batch: [(finger: Finger, lift: TouchInput?)]) {
        let ordered = batch.sorted { $0.finger.order < $1.finger.order }
        ordered.forEach { $0.finger.isSpared = true }
        for (finger, lift) in ordered {
            finger.isSpared = false
            finish(finger, lift: lift)
        }
    }

    // MARK: Moving

    private func move(_ finger: Finger, _ touch: TouchInput, _ geometry: KeyboardGeometry) {
        let p = touch.point
        let dx = p.x - finger.startPoint.x, dy = p.y - finger.startPoint.y
        let travel = hypot(dx, dy)

        switch finger.phase {
        case .pressing:
            let key = finger.start.key
            if key.action == .switchLayer(.symbols), geometry.layout.layer == .letters, dy < -geometry.rowHeight * 0.5, oldestGlide == nil {
                beginLayerSlide(finger)
            } else if key.action == .space {
                if abs(dx) > cursorThreshold(geometry), abs(dx) > abs(dy) {
                    finger.deadline = nil
                    finger.phase = .cursor(anchorX: p.x, steps: 0, held: false)
                }
            } else if key.isLetter, features.glides, travel > glideThreshold(geometry) {
                beginGlide(finger)
            } else if travel > slideThreshold(geometry), let frame = hit(p, on: geometry), slide(finger, to: frame) {
                // Resolved like the landing, so a wobble on a key the prior awarded does not hand
                // the tap to its neighbour. Resting on the new key opens its bubble like a press.
                rest(finger, for: Timing.longPress)
                showPreview(finger)
            }

        case .gliding(_, let lastPreview):
            let new = touch.samples.isEmpty ? [p] : touch.samples.map(\.point)
            if trailOwner == finger.id { show(.trail(new)) }
            if touch.time - lastPreview >= Timing.glidePreview, oldestGlide === finger {
                finger.phase = .gliding(announced: true, lastPreview: touch.time)
                emit(.glideMoved(finger.points, finger.times), from: finger)
            }

        case .choosing(let bubble) where setsOffToGlide(finger, from: bubble, geometry):
            beginGlide(finger)

        case .choosing(var bubble):
            let index = bubble.index(at: p.x, from: finger.choosingFrom, in: bubbleArea(geometry))
            guard index != bubble.selected else { break }
            bubble.selected = index
            finger.phase = .choosing(bubble)
            showBubble(bubble, for: finger)
            show(.haptic(.tick))

        case .cursor(let anchorX, let steps, let held):
            let step = cursorStep(geometry)
            let count = Int((p.x - anchorX) / step)
            guard count != 0 else { break }
            setTrackpad(true)
            finger.phase = .cursor(anchorX: anchorX + CGFloat(count) * step, steps: steps + abs(count), held: held)
            emit(.moveCursor(count), from: finger)
            show(.haptic(.tick))

        case .deleting(let repeats):
            // Once the hold repeats it keeps deleting; only a fresh press can turn into a drag.
            guard repeats == 0, oldestGlide == nil else { break }
            let words = Int(-dx / wordStep(geometry))
            if words > 0 {
                finger.deadline = nil
                setDeleteDrag(finger, words: words)
            } else if -dx > slideThreshold(geometry) {
                finger.deadline = nil
            } else if finger.deadline == nil {
                rest(finger, for: Timing.firstRepeat)
            }

        case .deleteDrag(let words):
            // Letting go of a word takes a little more way back than picking it did, or a finger
            // resting on the boundary would flicker.
            let position = -dx / wordStep(geometry)
            let more = Int(max(0, position)), fewer = Int(max(0, position + 0.2))
            if more > words { setDeleteDrag(finger, words: more) } else if fewer < words { setDeleteDrag(finger, words: fewer) }

        case .shift:
            // The drift allowance of a tap, or an edge tap on shift would "slide" to y.
            if travel > slideThreshold(geometry), let frame = geometry.keyFrame(at: p), slide(finger, to: frame) {
                showPreview(finger, capital: true)
            }

        case .layerSlide:
            if let frame = geometry.keyFrame(at: p), slide(finger, to: frame) {
                showPreview(finger)
                if frame.key.isTyping { show(.haptic(.tick)) }
            }

        case .shiftHeld, .globe, .spent:
            break
        }
    }

    /// Moves the press to another key; false when the finger is still on the same one.
    private func slide(_ finger: Finger, to frame: KeyFrame) -> Bool {
        guard frame.key.id != finger.current.key.id else { return false }
        show(.release(finger.current.key.id))
        finger.current = frame
        show(.press(frame.key.id))
        return true
    }

    private func beginGlide(_ finger: Finger) {
        finger.phase = .gliding(announced: false, lastPreview: finger.times[finger.times.count - 1])
        finger.deadline = nil
        hideBubble(of: finger)
        show(.release(finger.current.key.id))
        if features.trail, trailOwner == nil {
            trailOwner = finger.id
            show(.trail(finger.points))
        }
    }

    private func beginLayerSlide(_ finger: Finger) {
        finger.phase = .layerSlide
        finger.deadline = nil
        show(.release(finger.current.key.id))
        show(.haptic(.tick))
        emit(.tap(finger.start.key, at: nil), from: finger)
    }

    private func setDeleteDrag(_ finger: Finger, words: Int) {
        finger.phase = .deleteDrag(words: words)
        emit(.deleteDrag(words: words), from: finger)
        show(.haptic(.tick))
    }

    // MARK: Lifting

    /// `lift` nil: settled where it is, because another finger types or the system took it back.
    private func finish(_ finger: Finger, lift: TouchInput?) {
        guard remove(finger) else { return }
        let point = lift?.point ?? finger.lastPoint, time = lift?.time ?? finger.times[finger.times.count - 1]
        let key = finger.current.key
        // Any other key ends the double-tap window: shift, H, shift must not lock the capitals.
        if key.action != .shift { lastShiftTap = nil }

        switch finger.phase {
        case .pressing:
            if key.action == .shift {
                shiftTapped(key, at: time, by: finger)
            } else {
                emit(.tap(key, at: finger.stayed ? finger.startPoint : nil), from: finger)
            }

        case .gliding(let announced, _):
            endTrail(of: finger)
            if let geometry, isTooShortToGlide(finger, endingAt: point, geometry) {
                // A sloppy tap that started moving: the key under the finger, as if it had stayed.
                if announced { emit(.glideCancelled, from: finger) }
                if let frame = hit(point, on: geometry) { emit(.tap(frame.key, at: nil), from: finger) }
            } else {
                if let lift, lift.point != finger.lastPoint { finger.record(lift) }
                emit(.glide(finger.points, finger.times), from: finger)
                show(.haptic(.glide))
            }
            flushWaiting()

        case .choosing(let bubble):
            switch bubble.selectedOption {
            case .text(let text): emit(.alternate(text, finger.current.key), from: finger)
            case .settings: emit(.openSettings, from: finger)
            case nil: break
            }
            show(.haptic(.key))

        case .cursor(let anchorX, var steps, let held):
            // Movement can arrive with the lift itself.
            let last = geometry.map { Int((point.x - anchorX) / cursorStep($0)) } ?? 0
            if last != 0 { emit(.moveCursor(last), from: finger) }
            steps += abs(last)
            setTrackpad(false)
            if steps == 0, !held { emit(.tap(finger.start.key, at: nil), from: finger) }

        case .deleteDrag(let words):
            emit(.deleteDragEnded(words: words), from: finger)

        case .shift:
            if key.action == .shift {
                shiftTapped(key, at: time, by: finger)
            } else {
                emit(key.isLetter ? .shiftSlide(key) : .tap(key, at: nil), from: finger)
            }

        case .shiftHeld:
            lastShiftTap = nil
            emit(.shiftHeld(false), from: finger)

        case .layerSlide:
            // Let go on a symbol: type it and go back to the letters. Anywhere else the symbols
            // stay open, as if "123" had been tapped.
            guard let geometry, let frame = geometry.keyFrame(at: point), frame.hitFrame.contains(point),
                  frame.key.isTyping, geometry.layout.layer != .letters else { break }
            // The other thumb's keys first: the switch back ends every touch.
            settle(fingers.filter(\.settlesForOthers).map { ($0, nil) })
            emit(.tap(frame.key, at: nil), from: finger)
            if let letters = self.geometry?.layout.allKeys.first(where: { $0.action == .switchLayer(.letters) }) {
                emit(.tap(letters, at: nil), from: finger)
            }

        case .deleting, .globe, .spent:
            break
        }
    }

    /// Less than a key from start to end is a sloppy tap – unless the finger went somewhere in
    /// between: "neben" ends where it began.
    private func isTooShortToGlide(_ finger: Finger, endingAt point: CGPoint, _ geometry: KeyboardGeometry) -> Bool {
        distance(point, finger.startPoint) < glideThreshold(geometry)
            && finger.reach < (geometry.unitWidth + geometry.horizontalGap) * 1.5
    }

    private func shiftTapped(_ key: Key, at time: TimeInterval, by finger: Finger) {
        if let last = lastShiftTap, time - last < Timing.shiftDoubleTap {
            lastShiftTap = nil
            emit(.shiftDoubleTap, from: finger)
        } else {
            lastShiftTap = time
            emit(.tap(key, at: finger.stayed ? finger.startPoint : nil), from: finger)
        }
    }

    // MARK: Cancelling

    /// A touch that landed on a typing key (or shift) a moment ago and has barely moved. Not one
    /// from below the keys, in the home-indicator strip: that is where the go-home swipe starts,
    /// and the system cancels it before the finger has moved.
    private func isQuickTap(_ finger: Finger, _ touch: TouchInput) -> Bool {
        switch finger.phase {
        case .pressing, .shift: break
        default: return false
        }
        switch finger.current.key.action {
        case .character, .space, .shift: break
        default: return false
        }
        guard touch.time - finger.landed < Timing.quickTap else { return false }
        if let bottom = geometry?.keyFrames.map(\.frame.maxY).max(), finger.startPoint.y > bottom { return false }
        return max(finger.reach, distance(touch.point, finger.startPoint)) < 6
    }

    private func cancelTouches(sparing isSpared: (Finger) -> Bool) {
        for finger in fingers where !finger.isSpared && !isSpared(finger) { abandon(finger) }
        flushWaiting()
    }

    /// Ends a finger without typing what it was about to, leaving nothing half done.
    private func abandon(_ finger: Finger) {
        guard remove(finger) else { return }
        switch finger.phase {
        case .gliding(let announced, _):
            endTrail(of: finger)
            if announced { emit(.glideCancelled, from: finger) }
        case .cursor:
            setTrackpad(false)
        case .deleteDrag(let words):
            if words > 0 { emit(.deleteDrag(words: 0), from: finger) }
            emit(.deleteDragEnded(words: 0), from: finger)
        case .shiftHeld:
            lastShiftTap = nil
            emit(.shiftHeld(false), from: finger)
        case .pressing, .choosing, .deleting, .shift, .layerSlide, .globe, .spent:
            break
        }
    }

    /// Takes a finger off the keys; false when it was already gone.
    private func remove(_ finger: Finger) -> Bool {
        guard let i = fingers.firstIndex(where: { $0 === finger }) else { return false }
        fingers.remove(at: i)
        finger.deadline = nil
        hideBubble(of: finger)
        show(.release(finger.current.key.id))
        return true
    }

    // MARK: Holding

    private func rest(_ finger: Finger, for delay: TimeInterval) {
        finger.holdDelay = delay
        finger.deadline = clock.now + delay
    }

    private func deadlinePassed(_ finger: Finger) {
        finger.deadline = nil
        switch finger.phase {
        case .pressing: hold(finger)
        case .deleting(let repeats): repeatDelete(finger, repeats + 1)
        default: break
        }
    }

    private func hold(_ finger: Finger) {
        guard let geometry else { return }
        // A hold is slow and eyes-on: the key under the finger wins, not the one the next-letter
        // prior enlarged.
        if let seen = geometry.keyFrame(at: finger.lastPoint), slide(finger, to: seen) { showPreview(finger) }
        let key = finger.current.key
        if key.longPressAction != nil {
            finger.phase = .spent
            hideBubble(of: finger)
            show(.haptic(.tick))
            emit(.hold(key), from: finger)
        } else if key.action == .space {
            finger.phase = .cursor(anchorX: finger.lastPoint.x, steps: 0, held: true)
            setTrackpad(true)
            show(.haptic(.tick))
        } else {
            let options = holdOptions(for: key)
            guard options.count > 1 else { return }
            let bubble = TouchBubble.alternates(options, over: finger.current.frame, in: bubbleArea(geometry))
            finger.phase = .choosing(bubble)
            finger.choosingFrom = (finger.lastPoint.x, bubble.selected ?? 0)
            finger.pointsBeforeBubble = finger.points.count
            showBubble(bubble, for: finger)
            show(.haptic(.tick))
        }
    }

    private func holdOptions(for key: Key) -> [TouchBubble.Option] {
        guard let character = key.character else { return [] }
        var texts: [String] = []
        if features.holdDigits, let digit = holdDigits[key.id] { texts.append(digit) }
        if key.isLetter || !key.alternates.isEmpty { texts.append(cased(String(character), key)) }
        texts += key.alternates.map { cased($0, key) }
        var seen = Set<String>()
        var options = texts.filter { seen.insert($0).inserted }.map(TouchBubble.Option.text)
        if key.id == Self.settingsKeyID { options.append(.settings) }
        return options
    }

    private func repeatDelete(_ finger: Finger, _ count: Int) {
        rest(finger, for: Timing.nextRepeat)
        guard oldestGlide == nil else { return }
        finger.phase = .deleting(repeats: count)
        let wordwise = count > Timing.charactersBeforeWords
        if wordwise, count % 2 == 1 { return }
        emit(.deleteRepeat(wordwise: wordwise), from: finger)
        show(.haptic(.delete))
    }

    private func updateWake() {
        clock.wake(at: fingers.lazy.compactMap(\.deadline).min())
    }

    // MARK: Output

    private var oldestGlide: Finger? { fingers.first(where: \.isGliding) }

    private func emit(_ event: KeyEvent) { delegate?.touchEngine(self, didProduce: event) }

    /// Text keeps the order the fingers landed in: behind a glide in flight, everything waits.
    private func emit(_ event: KeyEvent, from finger: Finger) {
        if let glide = oldestGlide, glide.order < finger.order {
            waiting.append((finger.order, event))
        } else {
            emit(event)
        }
    }

    private func flushWaiting() {
        guard !waiting.isEmpty else { return }
        let next = oldestGlide?.order ?? .max
        let due = waiting.filter { $0.order < next }
        waiting.removeAll { $0.order < next }
        for (_, event) in due { emit(event) }
    }

    private func show(_ effect: TouchEffect) { delegate?.touchEngine(self, show: effect) }

    private func bubbleArea(_ geometry: KeyboardGeometry) -> CGRect {
        CGRect(x: 0, y: -headroom, width: geometry.size.width, height: geometry.size.height + headroom)
    }

    private func showPreview(_ finger: Finger, capital: Bool = false) {
        if let bubble = preview(of: finger.current, capital: capital) { showBubble(bubble, for: finger) } else { hideBubble(of: finger) }
    }

    /// The bubble a press on `frame` shows; nil for keys without one.
    public func preview(of frame: KeyFrame, capital: Bool = false) -> TouchBubble? {
        let key = frame.key
        // The number pads' keys are larger than any preview of them.
        guard features.preview, key.isTyping, let character = key.character, let geometry, geometry.layout.columns > 6 else { return nil }
        let text = capital && key.isLetter ? capitalized(String(character)) : cased(String(character), key)
        return .preview(text, over: frame.frame, in: bubbleArea(geometry))
    }

    private func showBubble(_ bubble: TouchBubble, for finger: Finger) {
        bubbleOwner = finger.id
        show(.bubble(bubble))
    }

    private func hideBubble(of finger: Finger) {
        guard bubbleOwner == finger.id else { return }
        bubbleOwner = nil
        show(.bubble(nil))
    }

    private func endTrail(of finger: Finger) {
        guard trailOwner == finger.id else { return }
        trailOwner = nil
        show(.trailEnded)
    }

    private func setTrackpad(_ on: Bool) {
        guard on != isTrackpad else { return }
        isTrackpad = on
        show(.trackpad(on))
    }

    private func cased(_ text: String, _ key: Key) -> String {
        shift.isActive && key.isLetter ? capitalized(text) : text
    }
}

extension Key {
    /// Types a character, as opposed to doing something.
    var isTyping: Bool { !isFunction && character != nil }
}

/// `uppercased()` turns ß into SS; the key offers the capital letter.
func capitalized(_ text: String) -> String { text == "ß" ? "ẞ" : text.uppercased() }

private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
