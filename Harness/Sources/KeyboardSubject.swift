import UIKit
import UmlautInput
import UmlautLayout
import UmlautServices

struct KeyboardSubject: BenchmarkSubject {
    private let keyboard: KeyboardView

    init(size: CGSize) {
        let settings = KeyboardSettings(defaults: UserDefaults(suiteName: "benchmark")!)
        let traits = UITraitCollection.current
        keyboard = KeyboardView(theme: .current(traits: traits, settings: settings), feedback: Feedback(settings: settings),
                                metrics: KeyboardMetrics(traits: UITraitCollection(userInterfaceIdiom: .phone), screenSize: CGSize(width: size.width, height: 874), settings: settings),
                                layout: GermanLayouts.letters(options: LayoutOptions(needsGlobeKey: false)))
    }

    var view: UIView { keyboard }
    var keys: UIView { keyboard.surface }
    func center(of key: String) -> CGPoint? { keyboard.geometry?.keyFrames.first { $0.key.id == key }?.center }
    func setShift(_ on: Bool) { keyboard.shift = on ? .on : .off }
    func setSymbols(_ on: Bool) { keyboard.layout = GermanLayouts.layout(for: on ? .symbols : .letters, options: LayoutOptions(needsGlobeKey: false)) }
    func show(words: [String]) { keyboard.strip.show(zip(words, [.literal, .primary, .alternate]).map { StripItem($0, $1) }) }
    func openEmoji() { keyboard.panel = .emoji }
}
