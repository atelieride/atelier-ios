#if DEBUG
import AtelierCore
import SwiftUI

/// Debug only (`-FakeHostProbe YES`): what the in-app fake host received, by message type ("attach 0 · input 0 · …",
/// then how many `unfollow`s), as the accessibility label of a nearly transparent point over the app. A UI test reads
/// it to know, say, that a conversation was followed without attaching its terminal. Nothing to see, nothing to tap.
struct FakeHostProbe: View {
    let log: FakeHostLog

    var body: some View {
        Rectangle()
            .fill(Aurora.bg0.opacity(0.02))
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("\(log.summary) · unfollow \(log.counts["unfollow"] ?? 0)")
            .accessibilityIdentifier("fake-host-probe")
    }
}
#endif
