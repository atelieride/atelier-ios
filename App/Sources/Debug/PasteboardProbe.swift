#if DEBUG
import SwiftUI

/// Debug only (`-FakePasteboard YES`): what the stand-in pasteboard holds (`Pasteboard.copied`), as the accessibility
/// label of a nearly transparent point over the app, redrawn at each copy. A UI test reads it to know what Copy or
/// Copy Message put, without touching the real pasteboard. Nothing to see, nothing to tap.
struct PasteboardProbe: View {
    var body: some View {
        Rectangle()
            .fill(Aurora.bg0.opacity(0.02))
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Pasteboard.copied ?? "")
            .accessibilityIdentifier("pasteboard-probe")
    }
}
#endif
