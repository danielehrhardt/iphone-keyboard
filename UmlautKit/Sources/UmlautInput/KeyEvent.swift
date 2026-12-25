import CoreGraphics
import Foundation
import UmlautLayout

public enum ShiftState: Equatable, Sendable {
    case off, on, locked
    public var isActive: Bool { self != .off }
}

/// What the fingers asked for: `TouchEngine` produces these in the order the fingers landed,
/// `TextSession` turns them into edits.
public enum KeyEvent: Equatable, Sendable {
    /// `at` is the landing point when the finger stayed on the key; nil for a slide or a key
    /// reached some other way, which says nothing about where this user aims.
    case tap(Key, at: CGPoint?)
    /// Picked from a hold bubble: inserted as it is.
    case alternate(String, Key)
    /// A key with a `longPressAction` was held.
    case hold(Key)
    case glide([CGPoint], [TimeInterval])
    /// A glide in flight, a few times a second, for the preview; ends with `glide` or `glideCancelled`.
    case glideMoved([CGPoint], [TimeInterval])
    case glideCancelled
    /// Backspace is held: one more character, or a whole word after a while.
    case deleteRepeat(wordwise: Bool)
    /// Backspace was dragged left over this many words so far, sent on every change of the count:
    /// words are counted from the text as it was before the finger landed, so the character
    /// touch-down deleted is part of the first one and 0 means nothing is deleted at all.
    case deleteDrag(words: Int)
    /// The finger lifted (or was taken back: 0): the count is final.
    case deleteDragEnded(words: Int)
    case moveCursor(Int)
    case shiftDoubleTap
    /// Shift held with one finger while another types.
    case shiftHeld(Bool)
    /// From shift onto a letter: that letter as a capital.
    case shiftSlide(Key)
    case openSettings
}
