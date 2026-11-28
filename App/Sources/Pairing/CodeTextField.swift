import AtelierCore
import SwiftUI
import UIKit

/// The invisible field behind the code boxes. It normalises in `shouldChangeCharactersIn`, before the edit lands:
/// rewriting a SwiftUI binding after each keystroke instead races with fast typing and drops characters.
struct CodeTextField: UIViewRepresentable {
    @Binding var symbols: String
    var focused: Bool
    var onRejected: (Character?) -> Void
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.keyboardType = .asciiCapable
        field.autocapitalizationType = .allCharacters
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.smartInsertDeleteType = .no
        field.textContentType = .oneTimeCode
        field.returnKeyType = .go
        field.keyboardAppearance = Aurora.isLight ? .light : .dark
        // The boxes draw the code; the field only takes the keys.
        field.textColor = .clear
        field.tintColor = .clear
        field.backgroundColor = .clear
        field.accessibilityIdentifier = "code-field"
        field.accessibilityLabel = "Pairing code"
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != symbols { field.text = symbols }
        if focused, !field.isFirstResponder, field.window != nil {
            DispatchQueue.main.async { field.becomeFirstResponder() }
        } else if !focused, field.isFirstResponder {
            context.coordinator.resignSoon(field)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: CodeTextField
        /// A resign waits for the next turn.
        private var resigning = false

        init(_ parent: CodeTextField) {
            self.parent = parent
        }

        /// Lets the keyboard go on the next turn, never inside SwiftUI's update: a resign asks the hosting view for the
        /// next responder, which updates SwiftUI's graph again from inside its own update and can loop there for good
        /// (the composer froze that way). Not if the field is wanted focused again by then.
        func resignSoon(_ field: UITextField) {
            guard !resigning else { return }
            resigning = true
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self else { return }
                self.resigning = false
                guard let field, field.isFirstResponder, !self.parent.focused else { return }
                field.resignFirstResponder()
            }
        }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            let current = field.text ?? ""
            guard let bounds = Range(range, in: current) else { return false }
            let proposed = current.replacingCharacters(in: bounds, with: string)
            let entry = PairingCode.entry(proposed)
            if let rejected = entry.rejected {
                parent.onRejected(rejected)
            } else if entry.symbols.count > current.count || entry.symbols.isEmpty {
                // A good character typed (or everything deleted) clears the hint.
                parent.onRejected(nil)
            }
            field.text = entry.symbols
            parent.symbols = entry.symbols
            return false
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }
}
