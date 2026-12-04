import AtelierCore
import SwiftUI

/// The row above the composer for what the session has beside its conversation: its background work (the chips) on
/// the left and the files it changed (the pill) on the right, side by side. One row, which appears and leaves as a
/// whole while either has something to show; the pill's numbers change in place, so the composer never moves when a
/// count does. At the largest text sizes, with no room side by side, the pill goes under the chips.
struct BottomChips: View {
    /// The session whose background work shows; nil without any.
    let background: Session?
    /// What its changed files add up to; nil hides the pill.
    let changes: ChangeCounts?
    let openBackground: () -> Void
    let openChanges: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                chips
                Spacer(minLength: 0)
                pill
            }
            VStack(alignment: .leading, spacing: 2) {
                chips
                pill
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, changes == nil ? 4 : 0)
        .padding(.bottom, changes == nil ? 6 : 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var chips: some View {
        if let background {
            BackgroundChips(session: background, id: "conversation-background", open: openBackground)
        }
    }

    @ViewBuilder
    private var pill: some View {
        if let changes {
            ChangesPill(counts: changes, open: openChanges)
        }
    }
}
