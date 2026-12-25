import XCTest
import UmlautLayout
@testable import UmlautInput

/// v1's touch rules, learned over months of real use, and the new ones.
@MainActor
final class TouchEngineTests: XCTestCase {

    // MARK: Taps

    func testSequentialTaps() {
        let rig = TouchRig()
        for id in ["h", "a", "l", "l", "o"] {
            let f = rig.press(id)
            XCTAssertEqual(rig.pressed, [id], "the cap reacts to the landing")
            rig.wait(0.03)
            rig.lift(f)
            XCTAssertEqual(rig.pressed, [])
            rig.wait(0.02)
        }
        XCTAssertEqual(rig.log, ["h", "a", "l", "l", "o"])
        XCTAssertNil(rig.bubble)
    }

    func testATapReportsWhereItLandedAndASlideDoesNot() {
        let rig = TouchRig()
        let point = CGPoint(x: rig.center("h").x + 4, y: rig.center("h").y - 5)
        rig.lift(rig.land(at: point))
        XCTAssertEqual(rig.events, [.tap(rig.frame("h").key, at: point)])

        rig.reset()
        let f = rig.press("e")
        rig.move(f, by: 21)
        rig.lift(f)
        XCTAssertEqual(rig.events, [.tap(rig.frame("r").key, at: nil)])
    }

    func testRolloverTypesTheFirstKeyWhenTheSecondLands() {
        let rig = TouchRig()
        let a = rig.press("d")
        rig.wait(0.02)
        let b = rig.press("a")
        XCTAssertEqual(rig.log, ["d"])
        rig.lift(a)
        rig.wait(0.02)
        rig.lift(b)
        XCTAssertEqual(rig.log, ["d", "a"])
    }

    /// Both land in one frame and the later one lifts first: still in the order they landed.
    func testFingersLandingTogetherKeepTheirOrder() {
        let rig = TouchRig()
        let f = rig.pressTogether(["t", "h"])
        rig.lift(f[1])
        rig.lift(f[0])
        XCTAssertEqual(rig.log, ["t", "h"])
    }

    /// Thirty taps with no time in between, what a stalled main thread sees when it catches up.
    func testBurstOfTapsIsNeverDropped() {
        let rig = TouchRig()
        let word = Array(repeating: ["d", "a", "s", "i", "s", "t", "e", "i", "n", "t"], count: 3).flatMap { $0 }
        for id in word { rig.tap(id) }
        XCTAssertEqual(rig.log, word)
    }

    func testSloppyTapStaysATap() {
        let rig = TouchRig()
        let t = rig.press("e")
        rig.move(t, by: 9, 3)
        rig.lift(t)
        XCTAssertEqual(rig.log, ["e"])

        let u = rig.press("e")
        rig.move(u, by: 22)
        XCTAssertEqual(rig.pressed, ["r"], "the press follows the finger")
        rig.lift(u)
        XCTAssertEqual(rig.log, ["e", "r"])
    }

    /// No dead area from the strip's bottom margin down to the screen edge.
    func testEveryPointTypesExactlyOneKey() {
        let rig = TouchRig(GermanLayouts.letters(options: LayoutOptions(needsGlobeKey: false)))
        rig.onEvent = nil
        for y in stride(from: -6, through: rig.size.height + 34, by: 4) {
            for x in stride(from: 0, through: rig.size.width, by: 5) {
                rig.reset()
                rig.lift(rig.land(at: CGPoint(x: x, y: y)))
                XCTAssertEqual(rig.events.count, 1, "at \(x),\(y): \(rig.log)")
            }
        }
    }

    func testVoiceOverActivationTypesTheKey() {
        let rig = TouchRig()
        rig.engine.activate(rig.frame("k").key)
        rig.engine.activate(rig.frame("123").key)
        XCTAssertEqual(rig.log, ["k", "123"])
        XCTAssertEqual(rig.layer, .symbols)
    }

    /// Whatever holding or double-tapping a key does, VoiceOver offers as an action.
    func testWhatAHoldOffersIsThereWithoutHolding() {
        let rig = TouchRig()
        func offers(_ id: String) -> [KeyEvent] { rig.engine.holdEvents(for: rig.frame(id).key) }
        let o = rig.frame("o").key
        XCTAssertEqual(offers("o").prefix(2), [.alternate("9", o), .alternate("ò", o)])
        XCTAssertFalse(offers("o").contains(.alternate("o", o)), "that is what activating the key types")
        XCTAssertEqual(offers("comma"), [.hold(rig.frame("comma").key)])
        XCTAssertEqual(offers(".").last, .openSettings)
        XCTAssertEqual(offers("shift"), [.shiftDoubleTap])
        XCTAssertEqual(offers("return"), [])
        rig.engine.shift = .locked
        XCTAssertEqual(offers("shift"), [])
        XCTAssertEqual(offers("o").dropFirst().first, .alternate("Ò", o))

        let held = rig.press("k")
        rig.engine.perform(.alternate("Ò", o))
        rig.lift(held)
        XCTAssertEqual(rig.log, ["k", "alt:Ò"])
    }

    // MARK: Glides

    func testRealTravelIsAGlide() {
        let rig = TouchRig()
        let f = rig.press("e")
        for _ in 0..<6 { rig.move(f, by: 14, after: 0.01) }
        XCTAssertEqual(rig.pressed, [])
        XCTAssertNil(rig.bubble)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["glide"])
        guard case .glide(let points, let times) = rig.events.last else { return XCTFail() }
        XCTAssertEqual(points.count, times.count)
        XCTAssertEqual(points.first, rig.center("e"))
        XCTAssertEqual(points.last, f.point)
    }

    func testEveryDigitizerSampleIsKept() {
        let rig = TouchRig()
        let a = rig.center("a")
        rig.engine.began([TouchInput(id: 1, point: a, time: 100)])
        let samples = (1...4).map { TouchInput.Sample(CGPoint(x: a.x + CGFloat($0) * 10, y: a.y), 100 + Double($0) * 0.004) }
        rig.engine.moved([TouchInput(id: 1, point: samples.last!.point, time: samples.last!.time, samples: samples)])
        rig.engine.ended([TouchInput(id: 1, point: samples.last!.point, time: samples.last!.time)])
        guard case .glide(let points, _) = rig.events.last else { return XCTFail("\(rig.log)") }
        XCTAssertEqual(points, [a] + samples.map(\.point))
    }

    func testTapsBehindAGlideWaitForIt() {
        let rig = TouchRig()
        let glide = rig.press("a")
        for _ in 0..<6 { rig.move(glide, by: 14) }
        rig.tap("l", "backspace", "shift")
        XCTAssertEqual(rig.log, [], "held back until the glide commits")
        rig.lift(glide)
        XCTAssertEqual(rig.log, ["glide", "l", "backspace", "shift"])
    }

    /// Two thumbs gliding at once: the word that began first comes first.
    func testOverlappingGlidesKeepTheirOrder() {
        let rig = TouchRig()
        let left = rig.press("a"), right = { () -> TouchRig.Finger in
            rig.glide(left, over: ["d"])
            return rig.press("l")
        }()
        rig.glide(right, over: ["j"])
        rig.lift(right)
        XCTAssertEqual(rig.log, [])
        rig.tap("space")
        rig.lift(left)
        XCTAssertEqual(rig.log, ["glide", "glide", "space"])
        guard case .glide(let first, _)? = rig.events.first(where: { if case .glide = $0 { return true } else { return false } }) else { return XCTFail() }
        XCTAssertEqual(first.first, rig.center("a"))
    }

    func testSecondFingerDoesNotCutAStartedGlideShort() {
        let rig = TouchRig()
        let glide = rig.press("a")
        rig.move(glide, by: 14)                 // past the slide threshold, before the glide one
        let tap = rig.press("l")
        XCTAssertEqual(rig.log, [], "the moving finger was not settled as a tap")
        for _ in 0..<5 { rig.move(glide, by: 14) }
        rig.lift(tap)
        rig.lift(glide)
        XCTAssertEqual(rig.log, ["glide", "l"])
    }

    func testSecondFingerLeavesAShortSlideAsATap() {
        let rig = TouchRig()
        let slide = rig.press("a")
        rig.move(slide, by: 14)
        rig.tap("l")
        rig.move(slide, by: 8)
        rig.lift(slide)
        XCTAssertEqual(rig.log, ["s", "l"])
    }

    func testTapsBehindACancelledGlideAreNotLost() {
        let rig = TouchRig()
        let glide = rig.press("a")
        for _ in 0..<6 { rig.move(glide, by: 14) }
        rig.tap("l")
        rig.engine.cancelTouches()
        XCTAssertEqual(rig.log, ["l"])
    }

    /// "neben" ends on the key it began on; a tap that jerks out and back does not make a word.
    func testAWordEndingWhereItBeganIsAGlide() {
        let rig = TouchRig()
        let f = rig.press("n")
        rig.glide(f, over: ["e", "b", "e", "n"])
        rig.lift(f)
        XCTAssertEqual(rig.log, ["glide"])

        rig.reset()
        let jerk = rig.press("g")
        rig.move(jerk, by: 25)
        rig.move(jerk, by: -24)
        rig.lift(jerk)
        XCTAssertEqual(rig.log, ["g"])
    }

    /// Words glided in one go: the finger dips into the space bar and comes back.
    func testAGlideThroughTheSpaceBarGoesOn() {
        let rig = TouchRig()
        let f = rig.press("i")
        rig.glide(f, over: ["c", "h", "space", "b", "i", "n"])
        XCTAssertFalse(rig.engine.isTrackpad)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["glide"])
        guard case .glide(let points, _) = rig.events.last else { return XCTFail() }
        let bar = rig.frame("space").frame
        XCTAssertTrue(points.contains { bar.contains($0) })
        XCTAssertEqual(points.last, rig.center("n"))
    }

    func testGlideReportsItsPathAFewTimesASecond() {
        let rig = TouchRig()
        let f = rig.press("a")
        rig.glide(f, over: ["s", "d", "f", "g", "h", "j", "k", "l"])
        let previews = rig.events.count
        XCTAssertGreaterThan(previews, 1)
        XCTAssertLessThan(previews, 5)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["glide"])
        XCTAssertEqual(rig.effects.last { $0 == .trailEnded }, .trailEnded)
    }

    func testCancelledGlideTypesNothingAndEndsItsPreview() {
        let rig = TouchRig()
        let f = rig.press("a")
        rig.glide(f, over: ["l"])
        rig.cancel(f)
        XCTAssertEqual(rig.log, ["glide-cancelled"])
    }

    func testGlidesCanBeOff() {
        let rig = TouchRig()
        rig.engine.features.glides = false
        let f = rig.press("a")
        rig.glide(f, over: ["d"])
        rig.lift(f)
        XCTAssertEqual(rig.log, ["d"])
    }

    // MARK: Holding

    func testStallDoesNotTurnATapIntoAHold() {
        let rig = TouchRig()
        let f = rig.press("e")
        rig.stall(TouchEngine.Timing.longPress + 0.5)
        rig.engine.timerFired()
        rig.lift(f)
        XCTAssertEqual(rig.log, ["e"])
    }

    func testARealHoldAfterAStallStillOpensTheBubble() {
        let rig = TouchRig()
        let f = rig.press("e")
        rig.stall(TouchEngine.Timing.longPress + 0.5)
        rig.engine.timerFired()
        rig.wait(TouchEngine.Timing.longPress + 0.1)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["alt:3"])
    }

    /// Resting on the first letter while thinking about the word.
    func testAGlideMayStartWithARest() {
        for (first, path) in [("a", ["u", "c", "h"]), ("i", ["n"]), ("p", ["a", "s", "s"])] {
            let rig = TouchRig()
            let f = rig.press(first)
            rig.wait(0.6)
            XCTAssertNotNil(rig.bubble)
            rig.glide(f, over: path)
            rig.lift(f)
            XCTAssertEqual(rig.log.last?.hasPrefix("glide"), true, "\(path): \(rig.log)")
            XCTAssertNil(rig.bubble)
            guard case .glide(let points, _)? = rig.events.last else { return XCTFail("no glide") }
            XCTAssertEqual(points.first, rig.center(first), "it starts where the finger landed")
        }
    }

    func testLookingThroughABubbleIsNoGlide() {
        let rig = TouchRig()
        let f = rig.press("a")
        rig.wait(0.5)
        let cell = rig.bubble!.cellWidth
        for step in [1, 1, 1, 1, -1, -1, -1, 1, 1, 1, -1, -1, -1] as [CGFloat] { rig.move(f, by: step * cell); rig.wait(0.1) }
        XCTAssertEqual(rig.bubble?.selected, 1)
        rig.lift(f)
        XCTAssertEqual(rig.log.last?.hasPrefix("alt:"), true, "\(rig.log)")
    }

    /// Thumbs sink or rise on their way to an option, go too far, and come back.
    func testAPickFromABubbleIsNoGlide() {
        for size in [CGSize(width: 375, height: 216), CGSize(width: 390, height: 216), CGSize(width: 844, height: 149), CGSize(width: 1024, height: 352)] {
            for id in ["e", "a", "o", "u", "s", "c", "n"] {
                for sink in [-20, -10, 0, 10, 20] as [CGFloat] {
                    for part in [0, 0.5, 1] {
                        for (tooFar, pause) in [(0, 0), (1, 0), (2, 0.1), (2, 0.3)] as [(CGFloat, TimeInterval)] {
                            let rig = TouchRig(size: size)
                            let f = rig.press(id), start = f.point
                            rig.wait(0.5)
                            guard let bubble = rig.bubble, let first = bubble.selected else { return XCTFail("no bubble over \(id)") }
                            let last = first == 0 ? bubble.options.count - 1 : 0, target = first + Int(Double(last - first) * part)
                            func go(to x: CGFloat) {
                                let from = f.point.x - start.x
                                for i in 1...20 {
                                    let x = min(max(start.x + from + (x - from) * CGFloat(i) / 20, 0), size.width)
                                    rig.move(f, to: CGPoint(x: x, y: start.y + abs(x - start.x) * tan(sink * .pi / 180)), after: 0.01)
                                }
                            }
                            let way = CGFloat(target - first) * bubble.cellWidth
                            go(to: way + tooFar * bubble.cellWidth * (last > first ? 1 : -1))
                            rig.wait(pause)
                            go(to: way)
                            rig.lift(f)
                            XCTAssertEqual(rig.log.last?.hasPrefix("alt:"), true, "\(size.width) \(id), \(sink)°, \(tooFar) too far: \(rig.log)")
                        }
                    }
                }
            }
        }
    }

    func testAlternatesFollowTheFinger() {
        let rig = TouchRig()
        let f = rig.press("w")
        rig.wait(0.5)
        XCTAssertEqual(rig.bubble?.options, [.text("2"), .text("w")])
        XCTAssertEqual(rig.bubble?.cell(at: 0).midX ?? 0, rig.center("w").x, accuracy: 0.5, "the first option sits over the key")
        let cell = rig.bubble!.cellWidth
        rig.move(f, by: cell)
        XCTAssertEqual(rig.bubble?.selected, 1)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["alt:w"])
        XCTAssertNil(rig.bubble)
    }

    /// A finger trembling off-centre on the key keeps the option the bubble opened with.
    func testTremblingDoesNotChangeTheSelection() {
        let rig = TouchRig()
        let f = rig.land(at: CGPoint(x: rig.center("e").x + 13, y: rig.center("e").y))
        rig.wait(0.5)
        rig.move(f, by: 3, 2)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["alt:3"])
    }

    /// A row too wide for its place is pushed in from the edge, so its first option is not over the key.
    func testADriftKeepsTheOptionTheRowOpenedWith() {
        for width: CGFloat in [320, 375, 390, 440] {
            for id in ["q", "e", "u", "i", "o", "ü", "a", "s", "c", "n", "."] {
                for drift: CGFloat in [-12, -7, 7, 12] {
                    let rig = TouchRig(width: width)
                    let f = rig.press(id)
                    rig.wait(0.5)
                    let first = rig.bubble?.selected
                    XCTAssertNotNil(first, id)
                    rig.move(f, by: drift)
                    XCTAssertEqual(rig.bubble?.selected, first, "\(id) at \(width) pt, \(drift) pt off")
                    rig.lift(f)
                }
            }
        }
    }

    func testEveryOptionIsWithinReachOfTheFinger() {
        for width: CGFloat in [320, 375, 390, 440] {
            for id in ["e", "u", "i", "o", "ü", "a", "s", "."] {
                var seen: Set<Int> = [], count = 0
                for step in [-4, 4] as [CGFloat] {
                    let rig = TouchRig(width: width)
                    let f = rig.press(id)
                    rig.wait(0.5)
                    count = rig.bubble!.options.count
                    // Past the end of the row it becomes a glide.
                    while let bubble = rig.bubble, (10...(width - 10)).contains(f.point.x) {
                        seen.insert(bubble.selected!)
                        rig.move(f, by: step)
                    }
                }
                XCTAssertEqual(seen.count, count, "\(id) at \(width) pt")
            }
        }
    }

    func testLongRowsFitTheKeyboard() {
        let rig = TouchRig()
        for id in ["q", "e", "u", "o", "ü", "a", "ä", "."] {
            let f = rig.press(id)
            rig.wait(0.5)
            if let bubble = rig.bubble {
                XCTAssertGreaterThanOrEqual(bubble.frame.minX, 0, id)
                XCTAssertLessThanOrEqual(bubble.frame.maxX, rig.size.width, id)
                XCTAssertGreaterThanOrEqual(bubble.frame.minY, -44, id)
            }
            rig.lift(f)
        }
    }

    func testCapitalOptionsWithShift() {
        let rig = TouchRig()
        rig.engine.shift = .on
        let f = rig.press("s")
        XCTAssertEqual(rig.bubble?.options, [.text("S")])
        rig.wait(0.5)
        XCTAssertEqual(rig.bubble?.options.prefix(3), [.text("S"), .text("ẞ"), .text("Ś")])
        rig.lift(f)
        XCTAssertEqual(rig.log, ["alt:S"])
    }

    func testHoldingTheCommaKeyOpensEmojiInsteadOfTyping() {
        let rig = TouchRig()
        let f = rig.press("comma")
        rig.wait(0.5)
        XCTAssertEqual(rig.log, ["hold:comma"])
        rig.lift(f)
        rig.tap("comma")
        XCTAssertEqual(rig.log, ["hold:comma", "comma"])
    }

    func testASeparateCommaKeyKeepsItsAlternates() {
        let rig = TouchRig(GermanLayouts.letters(options: LayoutOptions(emojiOnCommaKey: false)))
        let f = rig.press("comma")
        rig.wait(0.5)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["alt:,"])
    }

    func testThePeriodBubbleEndsInTheSettings() {
        let rig = TouchRig()
        let f = rig.press(".")
        rig.wait(0.5)
        rig.move(f, to: CGPoint(x: 4, y: rig.center(".").y))
        rig.lift(f)
        XCTAssertEqual(rig.log, ["settings"])

        let plain = rig.press(".")
        rig.wait(0.5)
        rig.lift(plain)
        XCTAssertEqual(rig.log, ["settings", "alt:."])
    }

    func testAKeyWithoutAlternatesStaysATapHoweverLongItIsHeld() {
        let rig = TouchRig()
        for id in ["f", "return"] {
            let f = rig.press(id)
            rig.wait(1.5)
            rig.lift(f)
        }
        XCTAssertEqual(rig.log, ["f", "return"])
    }

    func testPreviewCanBeOff() {
        let rig = TouchRig()
        rig.engine.features.preview = false
        let f = rig.press("o")
        XCTAssertNil(rig.bubble)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["o"])
    }

    // MARK: Space bar

    func testSpaceSkidStillTypesASpace() {
        let rig = TouchRig()
        let skid = rig.press("space")
        rig.move(skid, by: 30, 2)
        rig.lift(skid)
        XCTAssertEqual(rig.log, ["space"])
        XCTAssertFalse(rig.engine.isTrackpad)

        rig.reset()
        let drag = rig.press("space")
        for _ in 0..<5 { rig.move(drag, by: 20) }
        XCTAssertTrue(rig.engine.isTrackpad, "the caps blank once the cursor moves")
        rig.lift(drag)
        XCTAssertFalse(rig.log.contains("space"))
        XCTAssertTrue(rig.log.contains("cursor:1"))
        XCTAssertFalse(rig.engine.isTrackpad)
    }

    func testHeldSpaceWithoutMovingTypesNothing() {
        let rig = TouchRig()
        let f = rig.press("space")
        rig.wait(0.5)
        XCTAssertTrue(rig.engine.isTrackpad)
        rig.lift(f)
        XCTAssertEqual(rig.log, [])
        XCTAssertFalse(rig.engine.isTrackpad)
    }

    func testSpaceSkidThenOtherThumbKeepsOrder() {
        let rig = TouchRig()
        let skid = rig.press("space")
        rig.move(skid, by: 30)
        rig.tap("w")
        rig.lift(skid)
        XCTAssertEqual(rig.log, ["space", "w"])
    }

    // MARK: Cancelled touches

    func testCancelledQuickTapIsTyped() {
        let rig = TouchRig()
        rig.cancel(rig.press("q"))
        XCTAssertEqual(rig.log, ["q"])

        let late = rig.press("f")
        rig.wait(0.3)
        rig.cancel(late)
        XCTAssertEqual(rig.log, ["q"])
        XCTAssertEqual(rig.pressed, [])
    }

    /// The go-home swipe starts below the keys and is cancelled before the finger moves.
    func testCancelledTouchBelowTheKeysTypesNothing() {
        let rig = TouchRig()
        let bottom = rig.geometry.keyFrames.map(\.frame.maxY).max()!
        rig.cancel(rig.land(at: CGPoint(x: rig.center("space").x, y: bottom + 1.5)))
        XCTAssertEqual(rig.log, [])
    }

    // MARK: Layers

    func testSecondThumbAfterALayerSwitchHitsTheNewLayer() {
        let rig = TouchRig()
        let toSymbols = rig.press("123")
        let symbols = KeyboardGeometry(layout: GermanLayouts.symbols(), size: rig.size, metrics: .phonePortrait)
        let seven = symbols.keyFrames.first { $0.key.label == "7" }!
        let f = rig.land(at: seven.center)
        XCTAssertEqual(rig.pressed, ["7"])
        rig.lift(toSymbols)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["123", "7"])
    }

    func testLiftsInOneFrameSurviveALayerSwitch() {
        for keys in [["123", "a"], ["a", "123"]] {
            let rig = TouchRig()
            let f = rig.pressTogether(keys)
            rig.lift(f[0], f[1])
            XCTAssertEqual(rig.log, keys)
        }
    }

    func testSlideFrom123TypesTheSymbolAndReturnsToLetters() {
        let rig = TouchRig()
        let f = rig.press("123")
        rig.move(f, by: 0, -40)
        XCTAssertEqual(rig.layer, .symbols, "the symbols open under the finger")
        rig.move(f, to: rig.center("5"))
        XCTAssertEqual(rig.pressed, ["5"])
        rig.lift(f)
        XCTAssertEqual(rig.log, ["123", "5", "ABC"])
        XCTAssertEqual(rig.layer, .letters)
    }

    /// The other thumb's tap, still down when the slide lets go, is typed before the switch back.
    func testOtherThumbDuringA123SlideIsNotLost() {
        let rig = TouchRig()
        let slide = rig.press("123")
        rig.move(slide, by: 0, -60)
        let other = rig.press("7")
        rig.move(slide, to: rig.center("5"))
        rig.lift(slide)
        rig.lift(other)
        XCTAssertEqual(rig.log, ["123", "7", "5", "ABC"])
    }

    func testSlideFrom123LetGoOffTheKeysLeavesTheSymbolsOpen() {
        let rig = TouchRig()
        let f = rig.press("123")
        for _ in 0..<6 { rig.move(f, by: 0, -40) }
        rig.lift(f)
        XCTAssertEqual(rig.log, ["123"])
        XCTAssertEqual(rig.layer, .symbols)
    }

    func testSidewaysSkidOn123IsATap() {
        let rig = TouchRig()
        let f = rig.press("123")
        rig.move(f, by: 14, 4)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["123"])
    }

    func testAnotherLayerEndsTouchesInFlight() {
        let rig = TouchRig()
        let f = rig.press("a")
        rig.show(GermanLayouts.symbols())
        rig.lift(f)
        XCTAssertEqual(rig.log, [])
        XCTAssertEqual(rig.pressed, [])
    }

    /// New options for the layer on screen (a field that wants "@") do not cost a tap in flight.
    func testNewOptionsKeepTouchesInFlight() {
        let rig = TouchRig()
        let f = rig.press("a")
        rig.show(GermanLayouts.letters(options: LayoutOptions(isEmailOrURL: true)))
        rig.lift(f)
        XCTAssertEqual(rig.log, ["a"])
    }

    // MARK: Shift

    func testShiftHeldWhileTypingIsAHoldNotATap() {
        let rig = TouchRig()
        let shift = rig.press("shift")
        rig.wait(TouchEngine.Timing.shiftHold + 0.05)
        rig.tap("u", "s", "a")
        rig.lift(shift)
        XCTAssertEqual(rig.log, ["shift-down", "u", "s", "a", "shift-up"])

        rig.reset()
        let quick = rig.press("shift")
        rig.wait(0.05)
        let i = rig.press("i")
        rig.lift(quick)
        rig.lift(i)
        XCTAssertEqual(rig.log, ["shift", "i"])
    }

    func testCancelledShiftHoldIsReleased() {
        let rig = TouchRig()
        _ = rig.press("shift")
        rig.wait(0.2)
        rig.tap("u")
        rig.engine.cancelTouches()
        XCTAssertEqual(rig.log, ["shift-down", "u", "shift-up"])

        rig.reset()
        let again = rig.press("shift")
        rig.wait(0.2)
        rig.tap("s")
        rig.cancel(again)
        XCTAssertEqual(rig.log, ["shift-down", "s", "shift-up"])
    }

    func testDoubleTapLocksUnlessAnotherKeyCameBetween() {
        let rig = TouchRig()
        rig.tap("shift")
        rig.wait(0.2)
        rig.tap("shift")
        XCTAssertEqual(rig.log, ["shift", "caps"])

        rig.reset()
        rig.tap("shift", "h", "shift")
        XCTAssertEqual(rig.log, ["shift", "h", "shift"])

        rig.reset()
        rig.wait(1)
        rig.tap("shift")
        rig.wait(0.5)
        rig.tap("shift")
        XCTAssertEqual(rig.log, ["shift", "shift"])
    }

    func testSlidingFromShiftTypesACapital() {
        let rig = TouchRig()
        let f = rig.press("shift")
        rig.move(f, to: rig.center("c"))
        XCTAssertEqual(rig.pressed, ["c"])
        XCTAssertEqual(rig.bubble?.options, [.text("C")])
        rig.lift(f)
        XCTAssertEqual(rig.log, ["SHIFT-c"])
    }

    // MARK: Backspace

    func testBackspaceDeletesOnLandingAndRepeats() {
        let rig = TouchRig()
        let f = rig.press("backspace")
        XCTAssertEqual(rig.log, ["backspace"])
        rig.wait(0.5)
        XCTAssertEqual(rig.log, ["backspace"], "a slow tap deletes one character")
        rig.wait(0.2)
        XCTAssertEqual(rig.log, ["backspace", "repeat", "repeat"])
        rig.wait(3)
        XCTAssertEqual(rig.log.filter { $0 == "repeat" }.count, 18)
        XCTAssertTrue(rig.log.contains("repeat-word"))
        rig.reset()
        rig.lift(f)
        rig.wait(1)
        XCTAssertEqual(rig.log, [])
    }

    func testHeldBackspaceStopsWhenTheOtherThumbTypes() {
        let rig = TouchRig()
        let bs = rig.press("backspace")
        rig.wait(0.6)
        rig.tap("h")
        rig.wait(0.5)
        rig.lift(bs)
        XCTAssertEqual(rig.log, ["backspace", "repeat", "h"])
    }

    private var wordStep: CGFloat {
        let g = TouchRig().geometry
        return (g.unitWidth + g.horizontalGap) * 0.9
    }

    func testDraggingLeftFromBackspaceSelectsWords() {
        let rig = TouchRig()
        let f = rig.press("backspace")
        rig.move(f, by: -wordStep * 0.8, after: 0.1)
        XCTAssertEqual(rig.log, ["backspace"], "nothing selected before the first step")
        rig.wait(1)
        XCTAssertEqual(rig.log, ["backspace"], "a finger on its way left does not repeat")
        rig.move(f, by: -wordStep * 0.3)
        rig.move(f, by: -wordStep)
        rig.move(f, by: -wordStep)
        XCTAssertEqual(rig.log, ["backspace", "drag:1", "drag:2", "drag:3"])
        XCTAssertEqual(rig.ticks(), 3)
        rig.move(f, by: wordStep)
        rig.wait(1)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["backspace", "drag:1", "drag:2", "drag:3", "drag:2", "drag-end:2"])
    }

    func testDraggingBackToTheStartDeletesNothing() {
        let rig = TouchRig()
        let f = rig.press("backspace")
        rig.move(f, by: -wordStep * 1.1)
        rig.move(f, by: wordStep * 1.1)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["backspace", "drag:1", "drag:0", "drag-end:0"])
    }

    /// A finger resting on the boundary between two words does not flicker.
    func testDeleteDragHasHysteresis() {
        let rig = TouchRig()
        let f = rig.press("backspace")
        rig.move(f, by: -wordStep * 2.02)
        for _ in 0..<10 { rig.move(f, by: 3); rig.move(f, by: -3) }
        XCTAssertEqual(rig.log, ["backspace", "drag:2"])
    }

    func testAFastFlickSelectsSeveralWordsAtOnce() {
        let rig = TouchRig()
        let f = rig.press("backspace")
        rig.move(f, by: -wordStep * 3.5)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["backspace", "drag:3", "drag-end:3"])
    }

    func testCancelledDeleteDragDeletesNothing() {
        let rig = TouchRig()
        let f = rig.press("backspace")
        rig.move(f, by: -wordStep * 2.5)
        rig.cancel(f)
        XCTAssertEqual(rig.log, ["backspace", "drag:2", "drag:0", "drag-end:0"])
    }

    func testAnotherFingerEndsTheDeleteDragFirst() {
        let rig = TouchRig()
        let f = rig.press("backspace")
        rig.move(f, by: -wordStep * 1.5)
        rig.tap("a")
        rig.lift(f)
        XCTAssertEqual(rig.log, ["backspace", "drag:1", "drag-end:1", "a"])
    }

    /// Once the hold deletes on its own, a drifting thumb changes nothing.
    func testRepeatingBackspaceDoesNotTurnIntoADrag() {
        let rig = TouchRig()
        let f = rig.press("backspace")
        rig.wait(0.6)
        rig.move(f, by: -wordStep * 2)
        rig.wait(0.1)
        rig.lift(f)
        XCTAssertEqual(rig.log, ["backspace", "repeat", "repeat"])
    }

    // MARK: Globe

    func testTheGlobeKeyBelongsToTheSystem() {
        let rig = TouchRig()
        let f = rig.press("globe")
        XCTAssertTrue(rig.engine.isOnGlobe(f.id))
        rig.lift(f)
        XCTAssertFalse(rig.engine.isOnGlobe(f.id))
        XCTAssertEqual(rig.log, [])
    }
}
