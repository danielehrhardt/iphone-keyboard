import CoreGraphics
import Foundation
import UmlautLanguage
import UmlautLayout
import XCTest
@testable import UmlautInput

/// An app the keyboard types into: takes edits in order and a little later, and reports each one.
private final class Host: TextDocument {
    struct State: Equatable {
        var before = "", selected = "", after = ""
        var text: String { before + selected + after }
    }
    enum Edit { case insert(String), delete, move(Int), change((State) -> State) }

    private(set) var state = State()
    private(set) var queue: [(due: TimeInterval, edit: Edit)] = []
    var clock = 0.0
    var latency = 0.02
    /// Times in which nothing gets done.
    var hangs: [ClosedRange<TimeInterval>] = []
    /// Longer text is refused without a word.
    var maximumLength = Int.max
    /// What the app makes of its text after every edit.
    var rewrite: (State) -> State = { $0 }
    /// Keeps to itself what its text is.
    var isSilent = false
    /// iOS shows the keyboard its own edits at once and tells it only about other people's.
    var isLikeIOS = false

    var textBefore: String { isSilent ? "" : state.before }
    var textAfter: String { isSilent ? "" : state.after }
    var selectedText: String? { isSilent || state.selected.isEmpty ? nil : state.selected }
    func insert(_ text: String) { send(.insert(text)) }
    func deleteBackward() { send(.delete) }
    func moveCursor(by offset: Int) { send(.move(offset)) }

    func send(_ edit: Edit) {
        if isLikeIOS { state = apply(edit, to: state); return }
        var due = max(queue.last?.due ?? 0, clock + latency)
        for hang in hangs where hang.contains(due) { due = hang.upperBound + 0.001 }
        queue.append((due, edit))
    }
    func takeNext() { state = apply(queue.removeFirst().edit, to: state) }
    /// The text once everything that was sent has arrived.
    var outcome: State { queue.reduce(state) { apply($1.edit, to: $0) } }

    private func apply(_ edit: Edit, to old: State) -> State {
        var new = old
        switch edit {
        case .insert(let text):
            new = State(before: old.before + text, after: old.after)
            if new.text.count > maximumLength { return old }
        case .delete:
            if old.selected.isEmpty { _ = new.before.popLast() } else { new.selected = "" }
        case .move(let offset):
            let text = Array(old.text), at = max(0, min(text.count, old.before.count + offset))
            new = State(before: String(text[..<at]), after: String(text[at...]))
        case .change(let change): new = change(old)
        }
        return rewrite(new)
    }
}

/// Somebody typing into a `Host`, on a clock of its own: seconds of typing take milliseconds.
private final class Writer {
    let host = Host()
    let engine = ScriptedEngine()
    let session: TextSession
    private let layouts: [KeyboardLayer: KeyboardGeometry]
    private var random: SplitMix
    private var clock = 0.0 { didSet { host.clock = clock } }
    private var check: TimeInterval?
    /// The first time the session had another idea of the text than the host was going to have.
    private(set) var lostAt: String?
    /// The user is selecting, the session can't know yet.
    private var isSelecting = false

    /// Typos and what they are corrected to; "x" never belongs to a word.
    static let typos = ["ihc": "ich", "nciht": "nicht", "udn": "und", "morgne": "morgen", "vieleicht": "vielleicht", "ichbin": "ich bin", "heutx": "heute"]
    private static let words = ["ich", "nicht", "und", "morgen", "wir", "gehen", "heute", "in", "die", "stadt", "a", "mfg"] + typos.keys.sorted()

    init(seed: UInt64) {
        random = SplitMix(seed: seed)
        layouts = Dictionary(uniqueKeysWithValues: [KeyboardLayer.letters, .symbols, .extraSymbols].map {
            ($0, KeyboardGeometry(layout: KeyboardLayouts.layout(for: $0), size: CGSize(width: 390, height: 216)))
        })
        for (typo, word) in Self.typos { engine.corrections[typo] = word; engine.corrections[typo.capitalized] = word.capitalized }
        session = TextSession(document: host)
        session.now = { [unowned self] in clock }
        session.geometry = layouts[.letters]
        session.engine = engine
        session.expansion = { $0.lowercased() == "mfg" ? "mit freundlichen Grüßen" : nil }
        session.onChange = { [unowned self] state in
            if session.geometry?.layout.layer != state.layer { session.geometry = layouts[state.layer] }
        }
        session.onEdit = { [unowned self] delay in check = clock + delay }
        session.begin()
    }

    /// Lets the time go by, for the host and for the session's look at it.
    func wait(_ seconds: TimeInterval) {
        let end = clock + seconds
        while let next = [host.queue.first?.due, check].compactMap({ $0 }).min(), next <= end {
            clock = max(clock, next)
            if next == check {
                check = nil
                session.typingPaused()
            } else {
                host.takeNext()
                session.hostTextChanged()
            }
            compare("waiting")
        }
        clock = end
    }

    func press(_ id: String) {
        let find = { [session] (id: String) in session.geometry!.layout.allKeys.first { $0.id == id || $0.label == id } }
        for layer in ["123", "#+=", "ABC"] where find(id) == nil { if let key = find(layer) { session.handle(.tap(key, at: nil)) } }
        let key = find(id)!
        session.handle(.tap(key, at: session.geometry!.keyFrame(for: key)!.center))
        compare(id)
    }

    func type(_ text: String, every gap: TimeInterval) {
        for c in text { press(c == " " ? "space" : String(c).lowercased()); wait(gap) }
    }

    private func compare(_ event: String) {
        if lostAt == nil, !isSelecting, !knowsTheText { lostAt = "\(event) at \(clock): \(session.document.state) instead of \(host.outcome)" }
    }
    var knowsTheText: Bool {
        let state = session.document.state, outcome = host.outcome
        return [state.before, state.selection, state.after] == [outcome.before, outcome.selected, outcome.after]
    }

    /// Writes with everything the keyboard has, resting now and then.
    func write(words count: Int, gap: TimeInterval, selects: Bool = true) {
        func chance(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &random) < share }
        func pause() { wait(gap * Double.random(in: 0.4..<1.8, using: &random)) }
        for _ in 0..<count {
            let word = Self.words.randomElement(using: &random)!
            if chance(0.25) {
                engine.glides.append([word, "wort"])
                session.handle(.glide([CGPoint(x: 20, y: 30), CGPoint(x: 200, y: 30)], [0, 0.2]))
                engine.glides.removeAll()
                compare("glide")
                pause()
                if chance(0.2) { press("backspace"); pause() }
            } else {
                for c in word { press(String(c)); pause() }
                press(chance(0.9) ? "space" : [".", ",", "?", ")"].randomElement(using: &random)!)
                pause()
            }
            if chance(0.1) { for _ in 0..<Int.random(in: 1...6, using: &random) { press("backspace"); pause() } }
            if chance(0.06), let item = session.state.strip.randomElement(using: &random) { session.pick(item); compare("pick"); pause() }
            if chance(0.04) { session.handle(.deleteRepeat(wordwise: true)); compare("held backspace"); pause() }
            if chance(0.04) {
                press("backspace")
                for words in [1, 2, 1] { wait(0.05); session.handle(.deleteDrag(words: words)); compare("drag") }
                session.handle(.deleteDragEnded(words: 1))
                pause()
            }
            if chance(0.04) { session.handle(.moveCursor(Int.random(in: -4...4, using: &random))); compare("cursor"); pause() }
            if chance(0.1) { wait(Double.random(in: 0.3..<1.6, using: &random)) }
            if selects, chance(0.05), host.queue.isEmpty, !host.state.text.isEmpty { select() }
        }
        wait(5)
    }

    /// The user selects something, sees it selected, and deletes it or types over it.
    private func select() {
        wait(1.5)
        let text = Array(host.outcome.text), start = Int.random(in: 0..<text.count, using: &random)
        let end = min(text.count, start + Int.random(in: 1...8, using: &random))
        isSelecting = true
        host.send(.change { _ in Host.State(before: String(text[..<start]), selected: String(text[start..<end]), after: String(text[end...])) })
        wait(1.5)
        isSelecting = false
        press(Bool.random(using: &random) ? "backspace" : "a")
        wait(0.2)
    }

    /// Hangs of 0.3 to 1 s, one every ten seconds or so.
    func hang() {
        var time = 1.0
        while time < 400 {
            time += Double.random(in: 2..<18, using: &random)
            let length = Double.random(in: 0.3..<1, using: &random)
            host.hangs.append(time...(time + length))
            time += length
        }
    }
}

/// Hosts that are slow, silent, full or have ideas of their own.
final class HostTests: XCTestCase {

    /// Whatever is typed, corrected, glided, picked, deleted or selected: at every key the session
    /// knows the text the host is going to have.
    func testAHangingHostLosesNoText() {
        for gap in [0.13, 0.2, 0.3] {
            let lost = (0..<100).compactMap { seed -> String? in
                let writer = Writer(seed: UInt64(seed))
                writer.hang()
                writer.write(words: 30, gap: gap)
                return writer.lostAt.map { "\(seed): \($0)" }
            }
            print("HOST hanging, \(gap) s between keys: \(lost.count) of 100 sessions lost the text")
            XCTAssertEqual(lost.count, 0, "\(gap) s between keys: \(lost.first ?? "")")
        }
    }

    func testAHostThatReportsNothingGetsItsCorrections() {
        for gap in [0.08, 0.13, 0.2, 0.28, 0.4] {
            let writer = Writer(seed: 0)
            writer.host.isLikeIOS = true
            for part in ["wir gehen ", "nciht in ", "die vieleicht morgne ", "udn heute "] { writer.type(part, every: gap); writer.wait(2) }
            XCTAssertEqual(writer.host.state.text, "Wir gehen nicht in die vielleicht morgen und heute ", "\(gap) s between keys")
        }
    }

    /// A rest inside the word, a letter too many and back again: the text looks like before the rest.
    func testADetourCostsNoCorrection() {
        for gap in [0.13, 0.16, 0.2, 0.25] {
            let writer = Writer(seed: 0)
            writer.host.isLikeIOS = true
            writer.type("wir gehen nciht", every: gap)
            writer.wait(0.4)
            for key in ["a", "backspace", "space"] { writer.press(key); writer.wait(gap) }
            XCTAssertEqual(writer.host.state.text, "Wir gehen nicht ", "\(gap) s between keys")
        }
    }

    /// A short message that is sent before the keyboard has rested once.
    func testTheNextMessageStartsAfresh() {
        let writer = Writer(seed: 0)
        writer.host.isLikeIOS = true
        writer.type("ok", every: 0.13)
        writer.host.send(.change { _ in Host.State() })
        writer.session.hostTextChanged()
        writer.wait(1.5)
        XCTAssertEqual(writer.session.before, "")
        writer.type("ihc ", every: 0.13)
        XCTAssertEqual(writer.host.state.text, "Ich ")
    }

    func testAHostThatNeverTellsKeepsItsText() {
        let lost = (0..<100).compactMap { seed -> String? in
            let writer = Writer(seed: UInt64(seed))
            writer.host.isSilent = true
            writer.write(words: 30, gap: 0.2, selects: false)
            return writer.lostAt.map { "\(seed): \($0)" }
        }
        print("HOST silent: \(lost.count) of 100 sessions lost the text")
        XCTAssertEqual(lost.count, 0, lost.first ?? "")
        let writer = Writer(seed: 1)
        writer.host.isSilent = true
        for part in ["das is", "t ihc ", "heute ", "nciht"] { writer.type(part, every: 0.2); writer.wait(3) }
        writer.type(" ", every: 0.2)
        XCTAssertEqual(writer.host.state.before, "Das ist ich heute nicht ")
    }

    /// The word that no longer fits stays as it is, and after a rest the session knows what did fit.
    func testAFullFieldLosesNoLetters() {
        for (typo, word) in Writer.typos.merging(["mfg": "mit freundlichen Grüßen"], uniquingKeysWith: { $1 }) {
            for (room, isLikeIOS) in (0..<(typo.count - 2)).flatMap({ [($0, false), ($0, true)] }) {
                let writer = Writer(seed: 0)
                writer.host.isLikeIOS = isLikeIOS
                writer.host.maximumLength = 10 + room
                writer.type("wir gehen " + typo + " in ", every: 0.13)
                XCTAssertEqual(writer.host.state.text, "Wir gehen " + typo.prefix(room), word)
                writer.wait(2)
                XCTAssertEqual(writer.session.before, writer.host.state.text, word)
                writer.press("backspace")
                writer.wait(1)
                XCTAssertEqual(writer.host.state.text, String(("Wir gehen " + typo.prefix(room)).dropLast()), word)
            }
        }
    }

    func testAHostThatRewritesIsRightAtOnce() {
        let writer = Writer(seed: 0)
        writer.host.rewrite = { state in
            guard state.before.hasSuffix("--") else { return state }
            return Host.State(before: state.before.dropLast(2) + "—", after: state.after)
        }
        writer.type("wir", every: 0.13)
        for _ in 0..<2 { writer.press("-"); writer.wait(0.13) }
        XCTAssertEqual(writer.session.before, "Wir—")
        writer.type("ihc ", every: 0.13)
        XCTAssertEqual(writer.host.state.text, "Wir—ich ")
        writer.host.send(.change { _ in Host.State(before: "Neu ") })
        writer.wait(0.1)
        XCTAssertEqual(writer.session.before, "Neu ")
    }

    /// While such a host lags behind, the session can be wrong about it. Not for long.
    func testAfterARestTheSessionKnowsAnyText() {
        let hosts: [(String, (Host) -> Void)] = [
            ("full", { $0.maximumLength = 60 }),
            ("dashes", { $0.rewrite = { Host.State(before: $0.before.replacingOccurrences(of: ". ", with: " – "), selected: $0.selected, after: $0.after) } }),
            ("capitals", { $0.rewrite = { Host.State(before: $0.before.uppercased(), selected: $0.selected, after: $0.after) } }),
        ]
        for (name, make) in hosts {
            for latency in [0.02, 0.2] {
                let wrong = (0..<40).filter { seed in
                    let writer = Writer(seed: UInt64(seed))
                    make(writer.host)
                    writer.host.latency = latency
                    writer.hang()
                    writer.write(words: 25, gap: 0.2)
                    return !writer.knowsTheText
                }
                XCTAssertEqual(wrong, [], "\(name), \(latency) s")
            }
        }
    }
}
