import Observation
import UIKit

/// Where Copy and Copy Message put text: the system pasteboard, as plain text only, so a copied command pastes as it
/// reads and a copied sentence takes the style of wherever it lands. In Debug with `-FakePasteboard YES` a stand-in
/// in the app takes the copies instead, and the probe `pasteboard-probe` shows what it holds: UI tests never touch the
/// real pasteboard, which a simulator can share with the Mac's.
@MainActor
enum Pasteboard {
    #if DEBUG
    /// Debug: copies go to the stand-in.
    nonisolated(unsafe) static var fake = false

    /// Debug: what the stand-in holds; nil before the first copy. A view that reads it redraws at each copy.
    static var copied: String? { standIn.text }
    private static let standIn = StandInPasteboard()
    #endif

    /// Puts `text` where copies go. Nothing to put (a selection of a prompt's photo alone, which copies as nothing)
    /// leaves there what was copied before, rather than wiping it.
    static func copy(_ text: String) {
        guard !text.isEmpty else { return }
        #if DEBUG
        if fake {
            standIn.text = text
            return
        }
        #endif
        UIPasteboard.general.string = text
    }

    /// `range` of a selectable text's styled text, as Copy puts it: the words as they read. Inline code loses the thin
    /// spaces that pad its box, a line loses the spaces that only place it (`atelierMargin`), a line break inside a
    /// paragraph is a new line, a task's box is written as Markdown writes it (`[x]`, `[ ]`) and any other image is
    /// left out; a rule stays as it is written (`---`).
    static func plainText(of text: NSAttributedString, in range: NSRange) -> String {
        let string = text.string as NSString
        var words = ""
        text.enumerateAttributes(in: range) { attributes, run, _ in
            if attributes[.atelierMargin] != nil { return }
            if attributes[.attachment] != nil {
                if let done = attributes[.atelierTaskBox] as? Bool {
                    words += String(repeating: done ? "[x]" : "[ ]", count: run.length)
                }
                return
            }
            let piece = string.substring(with: run)
            words += attributes[.atelierInlineCode] != nil
                ? piece.replacingOccurrences(of: StyledText.codePadding, with: "") : piece
        }
        return words
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{FFFC}", with: "")
    }
}

#if DEBUG
/// Debug: the stand-in pasteboard's content, observed by the views that show it.
@MainActor
@Observable
private final class StandInPasteboard {
    var text: String?
}
#endif
