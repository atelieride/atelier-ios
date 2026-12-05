#if DEBUG
import Observation
import SwiftUI

/// Debug only (`-FakeOpenURL YES`): where the links tapped in the conversation's text open instead of the system's
/// browser, which would take a UI test out of the app. It keeps the last link opened, which `OpenedLinkProbe` shows.
@MainActor
@Observable
final class OpenedLinks {
    static let shared = OpenedLinks()

    /// Whether links open here rather than in the browser: set once, as the app starts.
    nonisolated(unsafe) static var standsIn = false

    /// The last link opened; nil before the first.
    private(set) var last: URL?

    /// What a selectable text opens its links with: it keeps the link, and says it was handled.
    static let action = OpenURLAction { url in
        // SwiftUI calls it on the main thread, from the tap.
        MainActor.assumeIsolated { shared.last = url }
        return .handled
    }
}

/// Debug only (`-FakeOpenURL YES`): the last link opened (`OpenedLinks`), as the accessibility label of a nearly
/// transparent point over the app, redrawn at each link. A UI test reads it to know a tap opened a link. Nothing to
/// see, nothing to tap.
struct OpenedLinkProbe: View {
    var body: some View {
        Rectangle()
            .fill(Aurora.bg0.opacity(0.02))
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(OpenedLinks.shared.last?.absoluteString ?? "")
            .accessibilityIdentifier("opened-link-probe")
    }
}
#endif
