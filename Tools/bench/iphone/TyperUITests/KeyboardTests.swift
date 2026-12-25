import XCTest

/// Types on the keyboard named in KEYBOARD (as the globe lists it: "Umlaut", "Gboard", "SwiftKey",
/// "Deutsch"), which has to be switched on already. Prints `ROW`, `LAG` and `OPEN` lines for
/// report.py.
@MainActor
final class KeyboardTests: XCTestCase {
    private let app = XCUIApplication()
    private let keyboard = ProcessInfo.processInfo.environment["KEYBOARD"] ?? "Deutsch"
    private var frames: [String: CGRect] = [:]
    private var field: XCUIElement { app.textViews["field"] }
    private var isLogEmpty: Bool { app.staticTexts["log"].label.isEmpty }

    override func setUp() async throws {
        continueAfterFailure = false
        app.launch()
        field.tap()
        try choose()
        try findKeys()
    }

    // MARK: Accuracy

    /// The touches of sets/<set>.taps: a sentence, a tab, `key,dx,dy` with distances in key pitches.
    func testTaps() throws {
        let pitch = CGSize(width: frames["w"]!.midX - frames["q"]!.midX, height: frames["a"]!.midY - frames["q"]!.midY)
        try play("taps") { touches in
            let points = touches.split(separator: " ").map { touch -> CGPoint in
                let f = touch.split(separator: ","), key = frames[String(f[0])]!
                return CGPoint(x: key.midX + Double(f[1])! * pitch.width, y: key.midY + Double(f[2])! * pitch.height)
            }
            Fingers.tap(points + [center("_")], interval: 0.09, hold: 0.045)
        }
    }

    /// The paths of sets/<set>.glides (glides.py for the keys of sets/umlaut.keys): `x,y,ms`, a word
    /// between the bars. They move with the keys, like in glides.py.
    func testGlides() throws {
        var source: [String: CGPoint] = [:]
        let grid = (try? String(contentsOf: sets.appendingPathComponent("umlaut.keys"), encoding: .utf8)) ?? ""
        for line in grid.split(separator: "\n") {
            let f = line.split(separator: "\t")
            source[String(f[0])] = CGPoint(x: Double(f[1])!, y: Double(f[2])!)
        }
        let rows = ["qwertzuiopü", "asdfghjklöä", "yxcvbnm"].map { $0.map(String.init) }
        func line(_ v: CGFloat, _ a: [CGFloat], _ b: [CGFloat]) -> CGFloat {
            let i = (0..<(a.count - 1)).first { v < a[$0 + 1] } ?? a.count - 2
            return b[i] + (v - a[i]) * (b[i + 1] - b[i]) / (a[i + 1] - a[i])
        }
        // Apple's keyboard still thinks about a word in the simulator when the next one begins, and
        // loses the start of it: give every keyboard the same time.
        let pause = UInt32((Double(ProcessInfo.processInfo.environment["PAUSE"] ?? "") ?? 1) * 1_000_000)
        try play("glides") { words in
            for word in words.split(separator: "|") {
                let samples = word.split(separator: " ").map { $0.split(separator: ",").map { Double($0)! } }
                let from = rows.map { source[$0[0]]!.y }, to = rows.map { center($0[0]).y }
                let path = samples.map { s -> CGPoint in
                    let xs = rows.map { row in line(s[0], row.map { source[$0]!.x }, row.map { center($0).x }) }
                    return CGPoint(x: line(min(max(s[1], from[0]), from[2]), from, xs), y: line(s[1], from, to))
                }
                Fingers.play([.init(path: path, start: 0, duration: samples.last![2] / 1000 + 0.008, times: samples.map { $0[2] / 1000 })])
                usleep(pause)
            }
        }
    }

    private var sets: URL { Bundle(for: Self.self).resourceURL!.appendingPathComponent("sets") }

    private func play(_ kind: String, _ type: (Substring) -> Void) throws {
        let limit = Int(ProcessInfo.processInfo.environment["LIMIT"] ?? "") ?? .max
        let files = ((try? FileManager.default.contentsOfDirectory(at: sets, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == kind }
        if files.isEmpty { throw XCTSkip("no \(kind)") }
        for file in files.sorted(by: { $0.path < $1.path }) {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n").prefix(limit) {
                let parts = line.split(separator: "\t")
                type(parts[1])
                usleep(400_000)
                let typed = (field.value as? String ?? "").split(separator: "\n").joined(separator: " ")
                print("ROW\t\(keyboard)\t\(file.deletingPathExtension().lastPathComponent)\t\(parts[0])\t\(typed)")
                try startOver()
            }
        }
    }

    // MARK: Speed

    /// From the finger leaving the key to the letter in the text.
    func testResponse() throws {
        for word in ["das", "wetter", "wird", "heute", "schön", "und", "wir", "gehen", "spazieren", "über", "die", "felder"] {
            for key in word.map(String.init) + ["_"] {
                Fingers.play([center(key), pad(0.5)].map { Fingers.Touch(path: [$0], start: 0, duration: 0.05) })
            }
            usleep(200_000)
            print("LAG\t\(keyboard)\t\(app.staticTexts["log"].label)")
            try startOver()
        }
    }

    /// From the tap into the field to the first letter, with a finger that starts tapping at once.
    func testOpening() throws {
        for _ in 0..<12 {
            clear()
            sleep(2)
            let middle = CGPoint(x: field.frame.midX, y: field.frame.minY + 60)
            Fingers.tap([middle] + Array(repeating: center("h"), count: 30), interval: 0.08, hold: 0.03)
            print("OPEN\t\(keyboard)\t\(app.staticTexts["log"].label)")
        }
    }

    // MARK: The keyboard

    private func center(_ key: String) -> CGPoint { CGPoint(x: frames[key]!.midX, y: frames[key]!.midY) }
    private func pad(_ x: CGFloat) -> CGPoint {
        let f = app.otherElements["pad"].frame
        return CGPoint(x: f.minX + f.width * x, y: f.midY)
    }

    private func clear() { Fingers.play([0.3, 0.5, 0.7].map { Fingers.Touch(path: [pad($0)], start: 0, duration: 0.05) }) }

    private func startOver() throws {
        for _ in 0..<3 {
            clear()
            field.tap()
            // A stray tap may have opened the symbols or another keyboard.
            if isOn { return }
            app.terminate()
            app.launch()
            field.tap()
            try choose()
        }
    }

    private func key(_ label: String) -> XCUIElement {
        let names: [String: String] = [
            "_": "{'Leerzeichen', 'Leertaste', 'space', 'Space', 'Space bar'}", "^": "{'shift', 'Shift', 'Umschalt', 'Umschalttaste'}",
        ]
        let list = names[label] ?? "{'\(label)', '\(label.uppercased())'}"
        return app.descendants(matching: .any).matching(NSPredicate(format: "label IN \(list) AND identifier != 'field'")).firstMatch
    }

    private var isOn: Bool { isListed ? key("ü").waitForExistence(timeout: 3) : true }
    private var isListed = true
    private var globe: XCUIElement { app.buttons.matching(NSPredicate(format: "label IN {'Nächste Tastatur', 'Next keyboard'}")).firstMatch }

    private func choose() throws {
        guard globe.waitForExistence(timeout: 8) else { return XCTFail("no globe") }
        globe.press(forDuration: 1.2)
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ AND NOT label CONTAINS[c] 'Einstellungen'", keyboard)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3), "\(keyboard) is not in the list of keyboards: \(app.debugDescription)")
        item.tap()
        sleep(2)
    }

    /// Where the keys are: from the keyboard's accessibility, or KEYS="q,x,y w,x,y …" (centres in
    /// points) for one that hides them.
    private func findKeys() throws {
        let given = ProcessInfo.processInfo.environment["KEYS"] ?? ""
        for item in given.split(separator: " ") {
            let f = item.split(separator: ",")
            frames[String(f[0])] = CGRect(x: Double(f[1])! - 10, y: Double(f[2])! - 10, width: 20, height: 20)
        }
        isListed = given.isEmpty
        for label in "qwertzuiopüasdfghjklöäyxcvbnm_^".map(String.init) where frames[label] == nil {
            let found = key(label)
            XCTAssertTrue(found.waitForExistence(timeout: 10), "no key \(label): \(app.debugDescription)")
            frames[label] = found.frame
        }
        print("KEYS\t\(keyboard)\t" + frames.map { "\($0),\(Int($1.midX)),\(Int($1.midY))" }.sorted().joined(separator: " "))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = keyboard
        shot.lifetime = .keepAlways
        add(shot)
    }
}
