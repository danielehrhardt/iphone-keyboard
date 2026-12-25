import XCTest

/// Real multi-touch typing at any speed. `XCUICoordinate.tap()` waits for the app to come to rest
/// after every tap; this hands the whole sequence to the system at once, the way two quick thumbs
/// would deliver it. Uses the event interface behind XCUITest's own gestures.
@MainActor
enum Fingers {

    struct Touch {
        var path: [CGPoint]
        var start: TimeInterval
        var duration: TimeInterval
        /// When each point of the path is reached, from the start of the touch; evenly if nil.
        var times: [TimeInterval]?
    }

    /// Taps `points` one after the other, `interval` seconds apart, each held for `hold` seconds.
    static func tap(_ points: [CGPoint], interval: TimeInterval = 0.12, hold: TimeInterval = 0.05) {
        play(points.enumerated().map { Touch(path: [$1], start: Double($0) * interval, duration: hold) })
    }

    /// Taps at a steady pace. The system plays the touches of one record back to back, about 0.08 s
    /// each, whatever gaps they ask for; only separate records keep the time.
    /// They take 0.3 s at least, about 40 words a minute.
    static func tap(_ points: [CGPoint], every interval: TimeInterval) {
        let start = Date()
        for (i, point) in points.enumerated() {
            let wait = start.addingTimeInterval(Double(i) * interval).timeIntervalSinceNow
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            tap([point])
        }
    }

    static func glide(_ path: [CGPoint], duration: TimeInterval) { play([Touch(path: path, start: 0, duration: duration)]) }

    /// Touches are played on the upright screen, frames are read in the app's orientation.
    private static var upright: (CGPoint) -> CGPoint {
        guard XCUIDevice.shared.orientation == .landscapeLeft else { return { $0 } }
        let height = XCUIApplication().frame.height
        return { CGPoint(x: height - $0.y, y: $0.x) }
    }

    static func play(_ touches: [Touch]) {
        guard let last = touches.map({ $0.start + $0.duration }).max() else { return }
        let pathClass = NSClassFromString("XCPointerEventPath") as! NSObject.Type
        let recordClass = NSClassFromString("XCSynthesizedEventRecord") as! NSObject.Type

        typealias InitRecord = @convention(c) (NSObject, Selector, NSString, Int64) -> NSObject
        let initRecord = NSSelectorFromString("initWithName:interfaceOrientation:")
        let blankRecord = recordClass.perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
        let record = unsafeBitCast(blankRecord.method(for: initRecord), to: InitRecord.self)(blankRecord, initRecord, "typing", 1)

        let toScreen = upright
        for touch in touches.map({ Touch(path: $0.path.map(toScreen), start: $0.start, duration: $0.duration, times: $0.times) }) {
            typealias InitPath = @convention(c) (NSObject, Selector, CGPoint, Double) -> NSObject
            typealias Move = @convention(c) (NSObject, Selector, CGPoint, Double) -> Void
            typealias Lift = @convention(c) (NSObject, Selector, Double) -> Void
            let initPath = NSSelectorFromString("initForTouchAtPoint:offset:")
            let blank = pathClass.perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
            let path = unsafeBitCast(blank.method(for: initPath), to: InitPath.self)(blank, initPath, touch.path[0], touch.start)
            let move = NSSelectorFromString("moveToPoint:atOffset:"), lift = NSSelectorFromString("liftUpAtOffset:")
            for (i, point) in touch.path.enumerated().dropFirst() {
                let time = touch.start + (touch.times?[i] ?? touch.duration * Double(i) / Double(touch.path.count - 1))
                unsafeBitCast(path.method(for: move), to: Move.self)(path, move, point, time)
            }
            unsafeBitCast(path.method(for: lift), to: Lift.self)(path, lift, touch.start + touch.duration)
            record.perform(NSSelectorFromString("addPointerEventPath:"), with: path)
        }

        let done = XCTestExpectation(description: "typed")
        let device = XCUIDevice.shared
        let synthesizer = device.perform(NSSelectorFromString("eventSynthesizer")).takeUnretainedValue() as! NSObject
        typealias Synthesize = @convention(c) (NSObject, Selector, NSObject, @escaping @convention(block) (Bool, NSError?) -> Void) -> Void
        let synthesize = NSSelectorFromString("synthesizeEvent:completion:")
        unsafeBitCast(synthesizer.method(for: synthesize), to: Synthesize.self)(synthesizer, synthesize, record) { _, error in
            if let error { print("SYNTH \(error)") }
            done.fulfill()
        }
        _ = XCTWaiter.wait(for: [done], timeout: last + 20)
    }
}

extension XCUIApplication {
    var globe: XCUIElement {
        buttons.matching(NSPredicate(format: "label IN {'Nächste Tastatur', 'Next keyboard'}")).firstMatch
    }

    /// Makes the Umlaut extension the keyboard of the focused field. An iPad has no globe below the
    /// keys, so Umlaut shows its own; the copy inside the app never does.
    func switchToUmlaut() {
        if descendants(matching: .any)["key-globe"].waitForExistence(timeout: 2) { return }
        guard globe.waitForExistence(timeout: 5) else { return XCTFail("the system keyboard is not in use") }
        globe.press(forDuration: 1.2)
        let item = descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Umlaut'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3), "Umlaut is not in the keyboard list")
        item.tap()
    }
}
