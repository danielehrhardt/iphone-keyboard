import UIKit
import UmlautInput

/// The text field the extension types into.
@MainActor
final class ProxyDocument: @MainActor TextDocument {
    private unowned let controller: UIInputViewController
    private var proxy: UITextDocumentProxy { controller.textDocumentProxy }

    init(_ controller: UIInputViewController) { self.controller = controller }

    var textBefore: String { proxy.documentContextBeforeInput ?? "" }
    var textAfter: String { proxy.documentContextAfterInput ?? "" }
    var selectedText: String? { proxy.selectedText.flatMap { $0.isEmpty ? nil : $0 } }
    func insert(_ text: String) { proxy.insertText(text) }
    func deleteBackward() { proxy.deleteBackward() }
    func moveCursor(by offset: Int) { proxy.adjustTextPosition(byCharacterOffset: offset) }
}
