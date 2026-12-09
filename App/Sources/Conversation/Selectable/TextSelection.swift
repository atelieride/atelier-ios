import UIKit

/// The selection in the conversation: the one text view whose words are selected, if any. Each selectable text view
/// says when its selection begins (it takes the focus to select, as a hold does, or its words become selected) and
/// ends (it becomes empty, or the view resigns first responder); a selection begun in another view takes over from the
/// one before.
@MainActor
final class TextSelection {
    static let shared = TextSelection()

    /// The text view holding the selection.
    private(set) weak var active: SelectableTextView?
    /// Told `true` when a selection comes up, `false` when none is left.
    var onChange: ((Bool) -> Void)?

    func began(_ view: SelectableTextView) {
        guard active !== view else { return }
        let wasUp = active != nil
        active = view
        if !wasUp { onChange?(true) }
    }

    func ended(_ view: SelectableTextView) {
        guard active === view else { return }
        active = nil
        onChange?(false)
    }

    /// Empties the selection and resigns its text view.
    func clear() {
        guard let view = active else { return }
        view.selectedRange = NSRange(location: 0, length: 0)
        _ = view.resignFirstResponder()
        ended(view)
    }
}
