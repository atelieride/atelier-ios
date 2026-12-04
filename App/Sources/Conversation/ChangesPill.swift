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

/// "3 files  +52 −6" in a capsule: a tap opens the session's changes. The capsule is 30 pt tall inside a 44 pt tap
/// target; where the numbers don't fit, the words alone stay.
struct ChangesPill: View {
    let counts: ChangeCounts
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            ViewThatFits(in: .horizontal) {
                capsule(numbers: true)
                capsule(numbers: false)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChipsButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChangeWords.spoken(counts))
        .accessibilityHint("Shows the files the session changed")
        .accessibilityIdentifier("conversation-changes")
    }

    private func capsule(numbers: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Aurora.violetLight)
            Text(ChangeWords.files(counts))
                .font(AuroraFont.ui(12.5, .medium, relativeTo: .caption))
                .foregroundStyle(Aurora.text2)
            if numbers {
                LineCounts(added: counts.added, removed: counts.removed, size: 12)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 11)
        .frame(minHeight: 30)
        .background(Capsule().fill(Aurora.bg2))
        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
    }
}

/// A session's files in the To review popup, on the right of its row: "3 files" over "+52 −6". A tap of its own,
/// apart from the row's.
struct GlanceFilesButton: View {
    let session: Session
    let counts: ChangeCounts
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(ChangeWords.files(counts))
                    .font(AuroraFont.ui(12.5, .medium, relativeTo: .caption))
                    .foregroundStyle(Aurora.text2)
                LineCounts(added: counts.added, removed: counts.removed, size: 11.5)
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: Aurora.radiusSmall, style: .continuous).fill(Aurora.bg3))
            .overlay(RoundedRectangle(cornerRadius: Aurora.radiusSmall, style: .continuous)
                .strokeBorder(Aurora.lineStrong, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(ChipsButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChangeWords.spoken(counts))
        .accessibilityHint("Shows the files \(session.title) changed")
        .accessibilityIdentifier("glance-changes-\(session.id)")
    }
}
