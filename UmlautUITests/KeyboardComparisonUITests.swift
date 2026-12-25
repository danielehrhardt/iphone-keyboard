import XCTest

/// Types the same touches on Apple's keyboard and on Umlaut. Reads /tmp/keyboard-bench/<set>.taps
/// (Tools/bench/make_ui_taps.py), writes `intended<TAB>typed` to <set>.apple and <set>.umlaut next
/// to it (score with Tools/bench/score.py). Skipped without such files. Apple's needs the German
/// keyboard switched on in the simulator.
@MainActor
final class KeyboardComparisonUITests: XCTestCase {
    private let app = XCUIApplication()
    private let folder = URL(fileURLWithPath: "/tmp/keyboard-bench")
    private var field: XCUIElement { app.textViews.firstMatch }

    private struct Touch { var key: String; var dx: Double; var dy: Double }

    private func sets() throws -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let sets = files.filter { $0.hasSuffix(".taps") }.map { String($0.dropLast(5)) }.sorted()
        if sets.isEmpty { throw XCTSkip("no touches in \(folder.path)") }
        return sets
    }

    private func sentences(_ set: String) throws -> [(text: String, touches: [Touch])] {
        let data = try String(contentsOf: folder.appendingPathComponent(set + ".taps"), encoding: .utf8)
        return data.split(separator: "\n").map { line in
            let parts = line.split(separator: "\t")
            let touches = parts[1].split(separator: " ").map { item in
                let f = item.split(separator: ",")
                return Touch(key: String(f[0]), dx: Double(f[1])!, dy: Double(f[2])!)
            }
            return (String(parts[0]), touches)
        }
    }

    /// The keyboard as people use it: the extension, switched on by `EnableKeyboardUITests`.
    func testUmlaut() throws {
        let names = ["_": "space", "^": "shift", "\n": "return"]
        let q = app.descendants(matching: .any)["key-q"]
        try play(as: "umlaut", start: {
            self.app.launchArguments = ["--skip-introduction", "--reset-user-lexicon", "--system-keyboard"]
            self.app.launch()
            self.field.tap()
            self.app.switchToUmlaut()
            XCTAssertTrue(q.waitForExistence(timeout: 10))
        }, frame: { self.app.descendants(matching: .any)["key-\(names[$0] ?? $0)"].firstMatch.frame }, showsLetters: { q.exists })
    }

    func testApple() throws {
        let keyboard = app.keyboards.firstMatch
        let labels = ["_": "{'Leerzeichen', 'space', 'Space'}", "^": "{'shift', 'Shift', 'Umschalt', 'Umschalttaste'}",
                      "\n": "{'return', 'Return', 'Eingabe', 'Zeilenschalter', 'Neue Zeile'}"]
        let isGerman = { keyboard.keys["ü"].exists || keyboard.keys["Ü"].exists }
        try play(as: "apple", start: {
            self.app.launchArguments = ["--skip-introduction", "--system-keyboard"]
            self.app.launch()
            self.field.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
            for _ in 0..<4 where !isGerman() {
                self.app.globe.tap()
                sleep(1)
            }
            XCTAssertFalse(self.app.descendants(matching: .any)["key-q"].exists, "this is Umlaut")
        }, frame: { name in
            if let label = labels[name] {
                return keyboard.descendants(matching: .any).matching(NSPredicate(format: "label IN \(label)")).firstMatch.frame
            }
            return keyboard.keys[name].exists ? keyboard.keys[name].frame : keyboard.keys[name.uppercased()].frame
        }, showsLetters: isGerman)
    }

    private func play(as keyboard: String, start: () -> Void, frame: (String) -> CGRect, showsLetters: () -> Bool) throws {
        for set in try sets() {
            let sentences = try sentences(set)
            start()
            var frames: [String: CGRect] = [:]
            for name in "qwertzuiopüasdfghjklöäyxcvbnm_^\n".map(String.init) {
                frames[name] = frame(name)
                XCTAssertGreaterThan(frames[name]!.width, 5, "no key for \(name.debugDescription)")
            }
            let pitchX = frames["w"]!.midX - frames["q"]!.midX, pitchY = frames["a"]!.midY - frames["q"]!.midY
            print("GRID \(keyboard) pitch \(pitchX) x \(pitchY), q \(frames["q"]!), space \(frames["_"]!)")

            var rows: [String] = [], before = "", restarts = 0
            for sentence in sentences {
                var points = sentence.touches.map { touch -> CGPoint in
                    let key = frames[touch.key]!
                    return CGPoint(x: key.midX + touch.dx * pitchX, y: key.midY + touch.dy * pitchY)
                }
                // Finish the last word the way everyone does, then start a new paragraph.
                points += ["_", "\n"].map { CGPoint(x: frames[$0]!.midX, y: frames[$0]!.midY) }
                Fingers.tap(points, interval: 0.09, hold: 0.045)
                let all = field.value as? String ?? ""
                // Not simply what follows `before`: a stray backspace reaches into the last sentence.
                let typed = String(all.dropFirst(all.commonPrefix(with: before).count))
                before = all
                rows.append(sentence.text + "\t" + typed.split(separator: "\n").joined(separator: " "))
                try rows.joined(separator: "\n").write(to: folder.appendingPathComponent("\(set).\(keyboard)"), atomically: true, encoding: .utf8)
                // A stray tap may have opened the symbols or another keyboard. That costs this
                // sentence, not the ones after it.
                if !showsLetters() || !all.hasSuffix("\n") { restarts += 1; before = ""; start() }
            }
            print("DONE \(keyboard) \(set): \(rows.count) sentences, \(restarts) restarts")
        }
    }
}
