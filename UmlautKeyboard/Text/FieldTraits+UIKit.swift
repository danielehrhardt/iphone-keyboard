import UIKit
import UmlautInput

extension FieldTraits {
    /// What the text field asks for. A field for codes and passwords is treated like a secure one
    /// even when it shows its text.
    @MainActor
    init(_ field: any UITextInputTraits) {
        self.init()
        switch field.keyboardType ?? .default {
        case .emailAddress: content = .email
        case .URL: content = .url
        case .webSearch: content = .webSearch
        case .asciiCapable: content = .asciiOnly
        case .numberPad, .asciiCapableNumberPad: content = .number
        case .decimalPad: content = .decimal
        case .phonePad: content = .phone
        case .numbersAndPunctuation: content = .numbersAndPunctuation
        default: content = .text
        }
        switch field.autocapitalizationType ?? .sentences {
        case .none: capitalization = .none
        case .words: capitalization = .words
        case .allCharacters: capitalization = .all
        default: capitalization = .sentences
        }
        wantsNoCorrection = field.autocorrectionType == .no
        isSecure = field.isSecureTextEntry ?? false
        if let kind = field.textContentType ?? nil, Self.secrets.contains(kind) { isSecure = true }
    }

    private static let secrets: Set<UITextContentType> = [.password, .newPassword, .username, .oneTimeCode, .creditCardNumber]
}

/// What the return key says and whether it is the field's main action.
struct ReturnKey: Equatable {
    var label: String?
    var isAccented = false

    @MainActor
    init(_ field: any UITextInputTraits) {
        switch field.returnKeyType ?? .default {
        case .go: self.init("Los")
        case .google, .search, .yahoo: self.init("Suchen")
        case .send: self.init("Senden")
        case .done: self.init("Fertig")
        case .join: self.init("Verbinden")
        case .route: self.init("Route")
        case .next, .continue: self.init("Weiter", isAccented: false)
        case .emergencyCall: self.init("Notruf", isAccented: false)
        default: self.init(nil, isAccented: false)
        }
    }

    init(_ label: String?, isAccented: Bool = true) { self.label = label; self.isAccented = isAccented }
}
