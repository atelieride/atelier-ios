import AtelierCore
import SwiftUI
import WidgetKit

// Session: one session, pinned: what it is doing now and how it ended. A tap opens it.

struct SessionSmall: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    var body: some View {
        if let snapshot = entry.snapshot {
            if let item = entry.pinned.flatMap(snapshot.item) ?? snapshot.defaultPinned {
                content(item, in: snapshot)
                    .widgetURL(AtelierLink.open(computer: snapshot.computer.id, session: item.id).url)
                    .widgetChrome(Self.tone(item), family: family)
            } else {
                empty(snapshot)
            }
        } else {
            PairYourMac(widget: "Session", family: family)
        }
    }

    /// The state's glow: sky while it works, green when ready for review, amber when it waits, rose on an error.
    private static func tone(_ item: WidgetSnapshot.Item) -> WidgetTone {
        switch item.section {
        case .needs: item.state == .error ? .session(Aurora.error) : .session(Aurora.waiting)
        case .working: .session(Aurora.working)
        case .review: .session(Aurora.done)
        case .idle: .plain
        }
    }

    private func content(_ item: WidgetSnapshot.Item, in snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                WidgetAvatar(item: item, size: 28)
                Spacer(minLength: 6)
                StateChip(item: item)
            }
            Text(item.title)
                .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text)
                .lineLimit(2)
                .lineSpacing(1)
                .privacySensitive()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 11)
            detail(item)
                .font(AuroraFont.mono(10.5, relativeTo: .caption2))
                .privacySensitive()
                .lineLimit(1)
                .padding(.top, 4)
            Spacer(minLength: 0)
            if snapshot.isStale(at: entry.date) {
                UpdatedNote(snapshot: snapshot, date: entry.date)
            } else {
                HStack {
                    Text(Self.modelLine(item))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 6)
                    Text(WidgetTime.short(item.enteredAt, at: entry.date))
                        .lineLimit(1)
                        .fixedSize()
                }
                .font(AuroraFont.mono(10.5, relativeTo: .caption2))
                .foregroundStyle(Aurora.text3)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// What it has done when it finished (+added −removed), what it does otherwise.
    @ViewBuilder
    private func detail(_ item: WidgetSnapshot.Item) -> some View {
        if item.state == .done || item.section == .review, item.added != nil || item.removed != nil {
            HStack(spacing: 6) {
                Text("+\(item.added ?? 0)").foregroundStyle(Aurora.done)
                Text("−\(item.removed ?? 0)").foregroundStyle(Aurora.error)
            }
            .accessibilityElement(children: .combine)
        } else if let detail = item.detail {
            Text(detail).foregroundStyle(Aurora.text3)
        }
    }

    /// "Sonnet 5 · 38%": the model and how full its context is, whichever the session reports.
    private static func modelLine(_ item: WidgetSnapshot.Item) -> String {
        [item.model, item.contextPct.map { "\(Int($0.rounded()))%" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func empty(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                WidgetLabel("Session")
                Spacer(minLength: 6)
                WidgetMark()
            }
            Spacer(minLength: 0)
            Text("No sessions yet")
                .font(AuroraFont.ui(15, .semibold, relativeTo: .headline))
                .foregroundStyle(Aurora.text)
            Text("Start one from the app")
                .font(AuroraFont.ui(11.5, relativeTo: .caption))
                .foregroundStyle(Aurora.text3)
                .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(AtelierLink.needs(computer: snapshot.computer.id).url)
        .widgetChrome(.plain, family: family)
    }
}

/// The state as a pill: a dot and a word in the state's color, on its own soft fill.
private struct StateChip: View {
    let item: WidgetSnapshot.Item

    private var look: (label: String, dot: Color, text: Color) {
        switch item.state {
        case .waiting: ("Needs you", Aurora.waiting, Aurora.waiting)
        case .error: ("Stopped", Aurora.error, Aurora.textError)
        case .running: ("Working", Aurora.working, Aurora.workingSoft)
        case .done: (item.section == .review ? "Ready" : "Done", Aurora.done, Aurora.doneSoft)
        case .idle, .unknown: ("Idle", Aurora.text4, Aurora.text3)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(look.dot).frame(width: 6, height: 6)
            Text(look.label)
                .font(AuroraFont.ui(11, .semibold, relativeTo: .caption2))
                .foregroundStyle(look.text)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(look.dot.opacity(0.14)))
        .fixedSize()
    }
}
