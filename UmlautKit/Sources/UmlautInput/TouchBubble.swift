import CoreGraphics
import UmlautLayout

/// The bubble floating over a key: one magnified character while it is pressed, or a row of
/// alternates while it is held. Pure geometry, shared by the engine (which option is the finger
/// on?) and the view (what to draw).
public struct TouchBubble: Equatable, Sendable {
    public enum Option: Equatable, Sendable {
        case text(String)
        /// The gear at the end of the period key's row.
        case settings
    }

    public private(set) var options: [Option]
    public private(set) var frame: CGRect
    public private(set) var cellWidth: CGFloat
    /// nil for the preview of a single character.
    public internal(set) var selected: Int?

    /// Room between the bubble's edge and its option cells.
    public static let padding: CGFloat = 8
    static let gapToKey: CGFloat = 3
    /// The bubble keeps this distance from the edges of the area it may use.
    static let margin: CGFloat = 2

    /// A little taller than the key, but never above `area`: the keyboard cannot draw outside its
    /// own view, so a top-row bubble gets shorter instead of clipped.
    private static func height(over key: CGRect, in area: CGRect) -> CGFloat {
        let wanted = min(key.height * 1.5, 72)
        let room = key.minY - gapToKey - (area.minY + margin)
        return max(min(wanted, room), min(wanted, 30))
    }

    private static func place(x: CGFloat, width: CGFloat, over key: CGRect, in area: CGRect) -> CGRect {
        let h = height(over: key, in: area)
        let clamped = max(min(x, area.maxX - width - margin), area.minX + margin)
        return CGRect(x: clamped, y: key.minY - gapToKey - h, width: width, height: h)
    }

    static func preview(_ text: String, over key: CGRect, in area: CGRect) -> TouchBubble {
        let w = max(min(key.width * 1.75, key.width + 28), 48)
        return TouchBubble(options: [.text(text)], frame: place(x: key.midX - w / 2, width: w, over: key, in: area),
                           cellWidth: w, selected: nil)
    }

    /// The first option sits over the key itself; the others follow away from the nearer edge.
    static func alternates(_ options: [Option], over key: CGRect, in area: CGRect) -> TouchBubble {
        let count = CGFloat(options.count)
        let room = area.width - (padding + margin) * 2
        let cell = min(max(min(key.width, 60) * 1.1, 38), room / count)
        let w = cell * count + padding * 2
        let growsLeft = key.midX > area.midX
        let x = growsLeft ? key.midX + cell / 2 + padding - w : key.midX - cell / 2 - padding
        return TouchBubble(options: growsLeft ? options.reversed() : options,
                           frame: place(x: x, width: w, over: key, in: area),
                           cellWidth: cell, selected: growsLeft ? options.count - 1 : 0)
    }

    public func cell(at index: Int) -> CGRect {
        guard selected != nil else { return frame }
        let inset = min(Self.padding, frame.height * 0.15)
        return CGRect(x: frame.minX + Self.padding + CGFloat(index) * cellWidth, y: frame.minY + inset,
                      width: cellWidth, height: frame.height - inset * 2)
    }

    /// The option for a finger at `x` that rested at `rest.x` when the bubble opened with
    /// `rest.option`. Only the way from there counts: the row is not over the finger where the edge
    /// pushed it in, or where the key was hit off-centre.
    func index(at x: CGFloat, from rest: (x: CGFloat, option: Int), in area: CGRect) -> Int {
        let goesLeft = x < rest.x
        let home = cell(at: rest.option).midX, end = cell(at: goesLeft ? 0 : options.count - 1).midX
        // The last option comes before the finger runs out of screen.
        let room = max(abs((goesLeft ? area.minX : area.maxX) - rest.x) - cellWidth / 2, 1)
        let place = home + (x - rest.x) * max(1, abs(end - home) / room)
        return max(0, min(options.count - 1, Int(((place - frame.minX - Self.padding) / cellWidth).rounded(.down))))
    }

    var selectedOption: Option? { selected.map { options[$0] } }
}
