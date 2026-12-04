import Testing
import UIKit
@testable import Atelier

/// The text view a selectable text is drawn in.
@MainActor
@Suite("Selectable text view")
struct SelectableTextTests {
    @Test("it never takes the status bar's tap to scroll to the top: the list around it does")
    func neverScrollsToTheTop() {
        #expect(SelectableTextView().scrollsToTop == false)
    }
}
