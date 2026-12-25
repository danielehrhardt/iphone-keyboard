import CoreGraphics
import Foundation
import UmlautInput
import UmlautLanguage
import UmlautLayout

/// Fingers that glide whole sentences, from the raw touch points to the text.
@MainActor
final class Glider: TouchEngineDelegate, TouchClock {
    let session: TextSession
    private(set) var now: TimeInterval = 100
    private var deadline: TimeInterval?
    private lazy var engine = TouchEngine(clock: self)

    init(_ session: TextSession, _ geometry: KeyboardGeometry) {
        self.session = session
        engine.delegate = self
        engine.headroom = 44
        engine.setGeometry(geometry)
    }

    func wake(at time: TimeInterval?) { deadline = time }
    func touchEngine(_ engine: TouchEngine, didProduce event: KeyEvent) { session.handle(event) }
    func touchEngine(_ engine: TouchEngine, show effect: TouchEffect) {}

    func pass(to time: TimeInterval) {
        while let deadline, deadline <= time {
            now = max(now, deadline)
            self.deadline = nil
            engine.timerFired()
        }
        now = max(now, time)
    }

    func glide(_ id: Int, _ path: [(CGPoint, TimeInterval)]) {
        let start = now
        for (i, (point, time)) in path.enumerated() {
            pass(to: start + time)
            engine.shift = session.state.shift
            let touch = TouchInput(id: id, point: point, time: now)
            if i == 0 { engine.began([touch]) } else { engine.moved([touch]) }
        }
        engine.ended([TouchInput(id: id, point: path.last!.0, time: now)])
        pass(to: now + 0.35)
    }
}

/// `sentence<TAB>x,y,ms x,y,ms …|x,y,ms …`, a word between the bars.
@MainActor
func playGlides(_ lines: [Substring], on geometry: KeyboardGeometry, with typist: Typist) -> String {
    var output = ""
    for line in lines {
        let fields = line.split(separator: "\t")
        let page = Page()
        let session = makeSession(page, geometry, typist)
        let glider = Glider(session, geometry)
        for (id, word) in fields[1].split(separator: "|").enumerated() {
            glider.glide(id, word.split(separator: " ").map { sample in
                let f = sample.split(separator: ",").map { Double($0)! }
                return (CGPoint(x: f[0], y: f[1]), f[2] / 1000)
            })
        }
        output += "\(fields[0])\t\(page.text.trimmingCharacters(in: .whitespaces))\n"
    }
    return output
}
