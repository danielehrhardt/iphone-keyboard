import UIKit
import UmlautInput
import UmlautLayout
import XCTest
@testable import Harness

/// Which touch goes where, and what the surface shows for it.
@MainActor
final class KeyboardViewTests: XCTestCase {

    // MARK: Hit areas

    /// No dead area anywhere from the strip's bottom margin down to the screen edge.
    func testEveryPointOfTheKeyAreaTypesAKey() {
        let f = Fixture()
        XCTAssertEqual(f.view.surface.frame.maxY, f.view.bounds.height - f.bottomInset, accuracy: 0.5)
        f.view.delegate = f
        for y in stride(from: f.stripHeight - KeyboardView.reachIntoStrip, to: f.view.bounds.height, by: 5) {
            for x in stride(from: CGFloat(0), to: 390, by: 5) {
                f.events = []
                XCTAssertTrue(f.tap(at: CGPoint(x: x, y: y)) === f.view.surface, "at \(x),\(y)")
                XCTAssertEqual(f.events.count, 1, "at \(x),\(y)")
            }
        }
    }

    func testStripBelowTheKeysBelongsToTheBottomRow() {
        let f = Fixture()
        let bottom = f.view.bounds.height
        f.tap(at: CGPoint(x: f.frame("space").center.x, y: bottom - 2))
        f.tap(at: CGPoint(x: 8, y: bottom - 20))
        f.tap(at: CGPoint(x: 382, y: bottom - 20))
        XCTAssertEqual(f.taps, ["space", "123", "return"])
    }

    func testTapJustAboveTheTopRowTypesTheKeyAndTheWordsKeepTheRest() {
        let f = Fixture()
        f.view.strip.show([StripItem("a", .alternate), StripItem("Hallo", .primary), StripItem("b", .alternate)])
        let x = f.frame("t").center.x
        f.tap(at: CGPoint(x: x, y: f.stripHeight - KeyboardView.reachIntoStrip + 1))
        XCTAssertEqual(f.taps, ["t"])
        f.tap(at: CGPoint(x: x, y: f.stripHeight - KeyboardView.reachIntoStrip - 1))
        XCTAssertEqual(f.taps, ["t"])
        XCTAssertEqual(f.picked, ["Hallo"])
    }

    func testPanelsCoverKeysAndStrip() {
        let f = Fixture()
        for panel in [KeyboardView.Panel.emoji, .clipboard, .assistant] {
            f.view.panel = panel
            f.view.layoutIfNeeded()
            for y in [f.stripHeight / 2, f.view.bounds.height - 60] {
                let hit = f.view.hitTest(CGPoint(x: 195, y: y), with: nil)
                XCTAssertFalse(hit === f.view.surface)
                XCTAssertFalse(hit?.isDescendant(of: f.view.strip) ?? false)
            }
        }
        XCTAssertNil(f.view.emojiPanel, "one panel at a time")
        XCTAssertTrue(f.view.clipboardPanel!.isHidden)
        f.view.panel = nil
        f.tap("a")
        XCTAssertEqual(f.taps, ["a"])
    }

    // MARK: Strip

    func testWholeCellSelectsTheWord() {
        let f = Fixture()
        f.view.strip.show([StripItem("a", .alternate), StripItem("Hallo", .primary), StripItem("b", .alternate)])
        let words = f.view.strip.wordArea, cell = words.width / 3
        for point in [CGPoint(x: words.minX + cell + 2, y: 1),
                      CGPoint(x: words.minX + cell * 2 - 2, y: f.stripHeight - KeyboardView.reachIntoStrip - 1),
                      CGPoint(x: words.minX + cell * 1.5, y: 3)] {
            f.tap(at: point)
        }
        XCTAssertEqual(f.picked, ["Hallo", "Hallo", "Hallo"])
    }

    func testFewerWordsFillTheStrip() {
        let f = Fixture()
        f.view.strip.show([StripItem("Hallo", .primary)])
        let words = f.view.strip.wordArea
        for x in [words.minX + 4, 195, words.maxX - 4] { f.tap(at: CGPoint(x: x, y: 20)) }
        XCTAssertEqual(f.picked, ["Hallo", "Hallo", "Hallo"])
        f.view.strip.show([StripItem("links", .literal), StripItem("rechts", .primary)])
        f.tap(at: CGPoint(x: words.midX - 4, y: 20))
        f.tap(at: CGPoint(x: words.midX + 4, y: 20))
        XCTAssertEqual(f.picked.suffix(2), ["links", "rechts"])
    }

    func testThePrimaryWordTakesTheMiddle() {
        let f = Fixture()
        f.view.strip.show([StripItem("Hallo", .primary), StripItem("hallp", .literal), StripItem("Halle", .alternate)])
        XCTAssertEqual(f.view.strip.items.map(\.text), ["hallp", "Hallo", "Halle"])
    }

    func testIconsAppearOnlyWhileEnabled() {
        let f = Fixture()
        XCTAssertEqual(f.view.strip.wordArea.minX, StripView.edgeInset)
        f.view.strip.showsAssistant = true
        f.view.strip.showsClipboard = true
        f.view.strip.layoutIfNeeded()
        for x: CGFloat in [20, 60, 370] { f.tap(at: CGPoint(x: x, y: 20)) }
        XCTAssertEqual(f.buttons, [.assistant, .clipboard, .dismiss])
    }

    func testGlidePreviewReplacesTheWords() {
        let f = Fixture()
        f.view.strip.show([StripItem("Hallo", .primary)])
        f.view.strip.glidePreview = "Wochenende"
        f.tap(at: CGPoint(x: 195, y: 20))
        XCTAssertEqual(f.picked, [])
        f.view.strip.glidePreview = nil
        f.tap(at: CGPoint(x: 195, y: 20))
        XCTAssertEqual(f.picked, ["Hallo"])
    }

    /// The strip may change under a finger; the word it came down on is the one picked.
    func testTheWordPressedIsTheWordPicked() {
        let f = Fixture()
        f.view.strip.show([StripItem("Hallo", .primary)])
        let cell = f.view.hitTest(CGPoint(x: 195, y: 20), with: nil) as! UIControl
        cell.sendActions(for: .touchDown)
        f.view.strip.show([StripItem("Halle", .primary)])
        cell.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.picked, ["Hallo"])
    }

    // MARK: Keys

    func testALayerSwitchShowsInTheSameCall() {
        let f = Fixture()
        f.view.layout = GermanLayouts.symbols(options: LayoutOptions(needsGlobeKey: false))
        XCTAssertEqual(f.view.geometry?.layout.layer, .symbols)
        XCTAssertEqual(f.layouts.map(\.layout.layer), [.letters, .symbols])
        f.tap("7")
        XCTAssertEqual(f.taps, ["7"])
    }

    /// A press touches the layer of its key and the bubble, nothing else.
    func testAPressChangesOneCap() {
        let f = Fixture()
        func fills() -> [CGColor?] { f.view.surface.capLayers.map(\.backgroundColor) }
        let before = fills()
        let touch = f.touch(f.view.convert(f.frame("h").center, from: f.view.surface))
        f.view.surface.touchesBegan([touch], with: nil)
        XCTAssertEqual(zip(before, fills()).filter { $0 != $1 }.count, 1)
        f.view.surface.touchesEnded([touch], with: nil)
        XCTAssertEqual(before, fills())
    }

    func testKeysArePixelAligned() {
        let f = Fixture()
        let scale = f.view.traitCollection.displayScale
        for layer in f.view.surface.capLayers {
            for value in [layer.frame.minX, layer.frame.minY, layer.frame.width, layer.frame.height] {
                XCTAssertEqual(value * scale, (value * scale).rounded(), accuracy: 0.01)
            }
        }
    }

    func testAccessibilityElements() throws {
        let f = Fixture()
        func element(_ id: String) throws -> UIAccessibilityElement {
            let all = try XCTUnwrap(f.view.surface.accessibilityElements as? [UIAccessibilityElement])
            return try XCTUnwrap(all.first { $0.accessibilityIdentifier == "key-\(id)" })
        }
        let e = try element("e")
        XCTAssertEqual(e.accessibilityLabel, "e")
        XCTAssertTrue(e.accessibilityTraits.contains(.keyboardKey))
        let onScreen = UIAccessibility.convertToScreenCoordinates(f.frame("e").frame, in: f.view.surface)
        XCTAssertEqual(e.accessibilityFrame.midX, onScreen.midX, accuracy: 1)
        XCTAssertEqual(e.accessibilityFrame.midY, onScreen.midY, accuracy: 1)
        XCTAssertTrue(e.accessibilityFrame.contains(e.accessibilityActivationPoint))
        f.view.shift = .on
        XCTAssertEqual(try element("e").accessibilityLabel, "E")
        XCTAssertEqual(try element("comma").accessibilityHint, "Halten für Emoji")
        XCTAssertEqual(try element("backspace").accessibilityLabel, "Löschen")
        f.view.setReturnKey(label: "Senden", accented: true)
        XCTAssertEqual(try element("return").accessibilityLabel, "Senden")
        XCTAssertTrue(e.accessibilityActivate())
        XCTAssertEqual(f.taps, ["e"])
        f.view.layout = GermanLayouts.symbols()
        XCTAssertNoThrow(try element("7"))
    }

    // MARK: iPhone Duo

    func testAThemeEqualsItselfOnly() {
        let f = Fixture()
        let light = UITraitCollection(userInterfaceStyle: .light), dark = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(KeyboardTheme.current(traits: light, settings: f.settings), .current(traits: light, settings: f.settings))
        XCTAssertNotEqual(KeyboardTheme.current(traits: light, settings: f.settings), .current(traits: dark, settings: f.settings))
    }

    private func duo(_ size: CGSize, split: Bool = true, style: UIUserInterfaceStyle = .light) -> Fixture {
        let traits = UITraitCollection { traits in
            traits.userInterfaceIdiom = .phone
            traits.userInterfaceStyle = style
            traits.horizontalSizeClass = .regular
            traits.verticalSizeClass = .regular
        }
        return Fixture(screen: size, traits: traits, bottomInset: 20) { $0.splitKeyboard = split }
    }

    func testSidewaysInnerDisplaySplitsAroundTheFold() throws {
        let f = duo(CGSize(width: 951, height: 669))
        let geometry = try XCTUnwrap(f.view.geometry)
        XCTAssertTrue(geometry.isSplit)
        let fold = geometry.size.width / 2
        for key in geometry.keyFrames {
            XCTAssertFalse(key.frame.minX < fold && key.frame.maxX > fold, "\(key.key.id) lies on the fold")
        }
        XCTAssertEqual(f.view.surface.capLayers.count, geometry.keyFrames.count, "both space bars have a cap")
        XCTAssertFalse(try XCTUnwrap(duo(CGSize(width: 951, height: 669), split: false).view.geometry).isSplit)
    }

    func testUprightInnerDisplayKeepsPhoneProportions() throws {
        let f = duo(CGSize(width: 669, height: 951))
        let geometry = try XCTUnwrap(f.view.geometry)
        XCTAssertFalse(geometry.isSplit)
        XCTAssertLessThan(f.metrics.contentHeight + 20, 951 / 2, "the keys stay below the fold")
        XCTAssertLessThan(geometry.unitWidth / geometry.rowHeight, 1.25)
    }

    /// The simulator does not unfold for a test, so the inner display is drawn off screen. Set
    /// TEST_RUNNER_SHOTS to a folder.
    func testDrawsTheInnerDisplay() throws {
        guard let path = ProcessInfo.processInfo.environment["SHOTS"] else { throw XCTSkip("no folder") }
        for (name, size) in [("upright", CGSize(width: 669, height: 951)), ("sideways", CGSize(width: 951, height: 669))] {
            for style in [UIUserInterfaceStyle.light, .dark] {
                for pose in ["letters", "press", "emoji"] {
                    let f = duo(size, style: style)
                    f.window.overrideUserInterfaceStyle = style
                    f.view.backgroundColor = f.view.theme.backdropFallback
                    f.view.strip.show([StripItem("hallp", .literal), StripItem("Hallo", .primary), StripItem("Halle", .alternate)])
                    if pose == "press" { f.view.surface.touchesBegan([f.touch(f.view.convert(f.frame("h").center, from: f.view.surface))], with: nil) }
                    if pose == "emoji" { f.view.panel = .emoji }
                    let wait = expectation(description: "drawn")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { wait.fulfill() }
                    waitForExpectations(timeout: 5)
                    let image = UIGraphicsImageRenderer(bounds: f.view.bounds).image { _ in
                        f.view.drawHierarchy(in: f.view.bounds, afterScreenUpdates: true)
                    }
                    let file = "duo-\(name)-\(style == .dark ? "dark" : "light")-\(pose).png"
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: path).appendingPathComponent(file))
                }
            }
        }
    }
}
