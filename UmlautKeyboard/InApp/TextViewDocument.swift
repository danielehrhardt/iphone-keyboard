import UIKit
import UmlautInput

/// A text view of the app the keyboard types into, without the system in between.
@MainActor
final class TextViewDocument: @MainActor TextDocument {
    private weak var view: UITextView?

    init(_ view: UITextView) { self.view = view }

    private func text(_ range: (UITextView, UITextRange) -> UITextRange?) -> String {
        guard let view, let selection = view.selectedTextRange, let range = range(view, selection) else { return "" }
        return view.text(in: range) ?? ""
    }

    var textBefore: String { text { $0.textRange(from: $0.beginningOfDocument, to: $1.start) } }
    var textAfter: String { text { $0.textRange(from: $1.end, to: $0.endOfDocument) } }
    var selectedText: String? {
        let selected = text { $1.isEmpty ? nil : $1 }
        return selected.isEmpty ? nil : selected
    }
    func insert(_ text: String) { view?.insertText(text) }
    func deleteBackward() { view?.deleteBackward() }
    func moveCursor(by offset: Int) {
        guard let view, let selection = view.selectedTextRange,
              let position = view.position(from: selection.start, offset: utf16Offset(offset)) else { return }
        view.selectedTextRange = view.textRange(from: position, to: position)
    }
}
