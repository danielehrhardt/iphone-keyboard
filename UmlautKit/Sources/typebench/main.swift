import CoreGraphics
import Foundation
import UmlautInput
import UmlautLanguage
import UmlautLayout

// Replays simulated touches (Tools/bench/make_taps.py) through the real path: hit test, text
// session, decoder. Usage: typebench <taps.tsv> <results.tsv> <pack.umlp> [more packs]
// A file that ends in "glides" holds glided sentences instead (Glides.swift).
final class Page: TextDocument {
    var text = ""
    var textBefore: String { text }
    var textAfter: String { "" }
    var selectedText: String? { nil }
    func insert(_ s: String) { text += s }
    func deleteBackward() { if !text.isEmpty { text.removeLast() } }
    func moveCursor(by offset: Int) {}
}

@MainActor
func makeSession(_ page: Page, _ geometry: KeyboardGeometry, _ typist: Typist) -> TextSession {
    let session = TextSession(document: page)
    session.options.learnsWords = false
    session.geometry = geometry
    session.engine = typist
    session.begin()
    return session
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

let arguments = CommandLine.arguments
guard arguments.count >= 4 else { print("usage: typebench <taps.tsv> <results.tsv> <pack.umlp> …"); exit(64) }
let start = now()
let packs = try arguments.dropFirst(3).map { try LanguagePack(contentsOf: URL(fileURLWithPath: $0)) }
let typist = Typist(packs: Array(packs), personal: PersonalDictionary(fileURL: nil))
let ready = now() - start

let options = LayoutOptions(showsEmojiKey: true, showsCommaKey: true, emojiOnCommaKey: true)
let geometry = KeyboardGeometry(layout: GermanLayouts.letters(options: options), size: CGSize(width: 390, height: 216))
var output = "", times: [Double] = []
let lines = try String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n")

if arguments[1].hasSuffix("glides") {
    try playGlides(lines, on: geometry, with: typist).write(toFile: arguments[2], atomically: true, encoding: .utf8)
    exit(0)
}

for line in lines {
    let fields = line.split(separator: "\t")
    let page = Page()
    let session = makeSession(page, geometry, typist)
    for touch in fields[1].split(separator: " ") {
        let parts = touch.split(separator: ",", maxSplits: 2)
        let began = now()
        // Nobody presses shift where the keyboard has put it on.
        if parts[2] != "^" || session.state.shift == .off {
            let point = CGPoint(x: Double(parts[0])!, y: Double(parts[1])!)
            let key = geometry.keyFrame(at: point, prior: session.state.letterPrior, offsets: session.state.tapOffsets ?? .neutral)!.key
            session.handle(.tap(key, at: point))
        }
        times.append(now() - began)
    }
    let space = geometry.layout.allKeys.first { $0.action == .space }!
    session.handle(.tap(space, at: nil))
    output += "\(fields[0])\t\(page.text)\n"
}
try output.write(toFile: arguments[2], atomically: true, encoding: .utf8)
times.sort()
print(String(format: "BENCH v2 ready %.2f ms, per key mean %.3f p99 %.3f max %.3f ms", ready, times.reduce(0, +) / Double(times.count), times[times.count * 99 / 100], times.last!))
