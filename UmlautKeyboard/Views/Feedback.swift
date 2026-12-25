import AudioToolbox
import UIKit
import UmlautInput
import UmlautServices

/// Key clicks and haptics. Both silently do nothing when the system denies them (haptics need
/// "Allow Full Access"; clicks need the keyboard to be visible).
@MainActor
final class Feedback {
    private let settings: KeyboardSettings
    // Starting the haptic engine takes longer than laying out the keys: not before the first tap.
    private lazy var light = UIImpactFeedbackGenerator(style: .light)
    private lazy var rigid = UIImpactFeedbackGenerator(style: .rigid)
    private lazy var selection = UISelectionFeedbackGenerator()
    private var lastHaptic: CFTimeInterval = 0

    /// Closest two taps may be felt apart. Two thumbs rolling over land 20–30 ms apart; a longer
    /// window would leave the second tap without a tick, and a key that gives no tick feels lost.
    private static let minimumHapticInterval: CFTimeInterval = 0.012

    init(settings: KeyboardSettings) { self.settings = settings }

    func play(_ haptic: TouchEffect.Haptic) {
        switch haptic {
        case .key:
            if settings.sound { UIDevice.current.playInputClick() }
            impact(light, 0.7)
        case .function:
            if settings.sound { AudioServicesPlaySystemSound(1156) }
            impact(rigid, 0.6)
        case .delete:
            if settings.sound { AudioServicesPlaySystemSound(1155) }
            impact(light, 0.55)
        case .glide:
            impact(rigid, 0.9)
        case .tick:
            guard settings.haptics else { return }
            selection.selectionChanged()
            selection.prepare()
        }
    }

    /// Wakes the haptic engine so that the first key ticks without delay.
    func prepare() {
        guard settings.haptics else { return }
        light.prepare()
    }

    private func impact(_ generator: @autoclosure () -> UIImpactFeedbackGenerator, _ intensity: CGFloat) {
        guard settings.haptics else { return }
        let now = CACurrentMediaTime()
        guard now - lastHaptic > Self.minimumHapticInterval else { return }
        lastHaptic = now
        let generator = generator()
        generator.impactOccurred(intensity: intensity)
        generator.prepare()
    }
}
