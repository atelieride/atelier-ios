import AtelierCore
import SwiftUI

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
        .accessibilityIdentifier("glance-changes-\(session.id)")
    }
}
