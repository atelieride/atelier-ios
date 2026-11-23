import AtelierCore
import SwiftUI
import WidgetKit

// Sessions: the computer's sessions by state, the ones that need the person on top (large), or the four most recent
// as tiles (medium). A row or a tile opens its session; "+" and "New" open the app's New session sheet.

/// What a session's row says under its title: the request for one that waits, what it does while it works, how it
/// ended when it is ready for review.
private func rowDetail(_ item: WidgetSnapshot.Item) -> String {
    switch item.section {
    case .needs:
        let request = WaitingRequest(item)
        if case .permission(let command, _) = request { return "\(request.status): \(command)" }
        return request.status
    case .working:
        return item.detail ?? "Working"
    case .review:
        if let added = item.added, let removed = item.removed { return "Done · +\(added) −\(removed)" }
        return item.detail ?? "Done"
    case .idle:
        return item.detail ?? "Idle"
    }
}

private func sectionTint(_ section: SessionSection) -> Color {
    switch section {
    case .needs: Aurora.waiting
    case .working: Aurora.working
    case .review: Aurora.done
    case .idle: Aurora.text3
    }
}

/// The link of the "+" and "New": the app's New session sheet, which asks for the project as the app's own "+" does
/// (starting one in whichever project comes first would surprise).
func sessionsNewSessionLink(_ snapshot: WidgetSnapshot) -> URL {
    askLink(snapshot)
}

// MARK: Large

struct SessionsLarge: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    /// At most this many rows in all.
    static let limit = 5

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot)
                .widgetChrome(.plain, family: family)
        } else {
            PairYourMac(widget: "Sessions", family: family)
        }
    }

    /// The rows to draw, section by section (needs first, then working, then ready for review), and how many
    /// sessions of those sections were left out.
    private func layout(_ snapshot: WidgetSnapshot) -> (sections: [(SessionSection, [WidgetSnapshot.Item])], left: Int) {
        var room = Self.limit
        var sections: [(SessionSection, [WidgetSnapshot.Item])] = []
        var total = 0
        for section in [SessionSection.needs, .working, .review] {
            let items = section == .needs ? snapshot.waiting
                : snapshot.sessions.filter { $0.section == section }.sorted { $0.enteredAt > $1.enteredAt }
            total += items.count
            let shown = Array(items.prefix(room))
            room -= shown.count
            if !shown.isEmpty { sections.append((section, shown)) }
        }
        return (sections, total - (Self.limit - room))
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let shown = layout(snapshot)
        return VStack(alignment: .leading, spacing: 12) {
            header(snapshot)
            if shown.sections.isEmpty {
                Spacer(minLength: 0)
                Text("No sessions yet")
                    .font(AuroraFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text3)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            ForEach(shown.sections, id: \.0) { section, items in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle().fill(sectionTint(section)).frame(width: 6, height: 6)
                        WidgetLabel(Self.name(section))
                        Text("\(snapshot.count(section))")
                            .font(AuroraFont.mono(10.5, .semibold, relativeTo: .caption2))
                            .foregroundStyle(Aurora.text3)
                    }
                    .accessibilityElement(children: .combine)
                    ForEach(items) { item in
                        SessionRow(item: item, computer: snapshot.computer.id, date: entry.date)
                    }
                }
            }
            if shown.left > 0 {
                Text("+\(shown.left) more")
                    .font(AuroraFont.ui(11.5, relativeTo: .caption))
                    .foregroundStyle(Aurora.text3)
                    .lineLimit(1)
            }
            if !shown.sections.isEmpty { Spacer(minLength: 0) }
            if snapshot.isStale(at: entry.date) {
                UpdatedNote(snapshot: snapshot, date: entry.date)
            }
        }
        .padding(.top, 16)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 8) {
            WidgetMark(size: 20)
            Text(snapshot.computer.name)
                .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
            HStack(spacing: 5) {
                Circle().fill(snapshot.computer.online ? Aurora.done : Aurora.text4).frame(width: 6, height: 6)
                Text(snapshot.computer.online ? "Online" : "Offline")
                    .font(AuroraFont.ui(11.5, relativeTo: .caption))
                    .foregroundStyle(snapshot.computer.online ? Aurora.done : Aurora.text3)
                    .lineLimit(1)
            }
            .fixedSize()
            Spacer(minLength: 6)
            Link(destination: sessionsNewSessionLink(snapshot)) {
                Circle()
                    .fill(Aurora.brand)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Aurora.onBrand)
                    }
                    .frame(width: 30, height: 30)
                    .shadow(color: Aurora.pink.opacity(0.45), radius: 6, y: 4)
            }
            .accessibilityLabel("New session")
        }
        .frame(height: 30)
    }

    static func name(_ section: SessionSection) -> String {
        switch section {
        case .needs: "Needs you"
        case .working: "Working"
        case .review: "Ready for review"
        case .idle: "Idle"
        }
    }
}

/// One session's row: avatar with its state ring, title, what it says, how long ago. A tap opens the session.
private struct SessionRow: View {
    let item: WidgetSnapshot.Item
    let computer: UUID
    let date: Date

    var body: some View {
        let waiting = item.section == .needs
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Link(destination: AtelierLink.open(computer: computer, session: item.id).url) {
            HStack(spacing: 10) {
                WidgetAvatar(item: item, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text)
                        .lineLimit(1)
                        .privacySensitive()
                    Text(rowDetail(item))
                        .font(AuroraFont.ui(11.5, relativeTo: .caption))
                        .foregroundStyle(waiting ? Aurora.waiting : Aurora.text3)
                        .lineLimit(1)
                        .privacySensitive()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(WidgetTime.short(item.enteredAt, at: date))
                    .font(AuroraFont.mono(10.5, relativeTo: .caption2))
                    .foregroundStyle(Aurora.text3)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .frame(height: 40)
            .background(shape.fill(waiting ? Aurora.waiting.opacity(0.07) : Color.white.opacity(0.03)))
            .overlay { if waiting { shape.strokeBorder(Aurora.waiting.opacity(0.24), lineWidth: 1) } }
            // A row's tint reaches 6 pt past the widget's margin on each side, so its avatar and text sit near the
            // margin the header keeps.
            .padding(.horizontal, -6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("widget-session-row")
    }
}

// MARK: Medium

/// The four most recent sessions as 2 × 2 tiles; fewer sessions, fewer tiles; none, an invitation to start one.
struct SessionsMedium: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    var body: some View {
        if let snapshot = entry.snapshot {
            let recent = snapshot.recent(4)
            VStack(alignment: .leading, spacing: 9) {
                header(snapshot)
                if recent.isEmpty {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        Text("No sessions yet")
                            .font(AuroraFont.ui(13, relativeTo: .footnote))
                            .foregroundStyle(Aurora.text3)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    VStack(spacing: 8) {
                        ForEach(0..<2, id: \.self) { row in
                            HStack(spacing: 8) {
                                ForEach(0..<2, id: \.self) { column in
                                    if let item = recent[safe: row * 2 + column] {
                                        SessionTile(item: item, computer: snapshot.computer.id, date: entry.date)
                                    } else {
                                        Color.clear
                                    }
                                }
                            }
                            .frame(maxHeight: .infinity)
                        }
                    }
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetChrome(.plain, family: family)
        } else {
            PairYourMac(widget: "Recent sessions", family: family)
        }
    }

    private func header(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 8) {
            WidgetMark(size: 18)
            Text("Recent sessions")
                .font(AuroraFont.ui(13, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
            Spacer(minLength: 6)
            if snapshot.isStale(at: entry.date) {
                // Old data says how old, beside the button as the Needs you widget has it.
                UpdatedNote(snapshot: snapshot, date: entry.date)
                    .padding(.trailing, 4)
            }
            Link(destination: sessionsNewSessionLink(snapshot)) {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .heavy))
                    Text("New").font(AuroraFont.ui(11.5, .semibold, relativeTo: .caption))
                }
                .foregroundStyle(Aurora.onBrand)
                .padding(.leading, 7)
                .padding(.trailing, 10)
                .frame(height: 24)
                .background(Capsule().fill(Aurora.brand))
            }
            .accessibilityLabel("New")
        }
        .frame(height: 24)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private struct SessionTile: View {
    let item: WidgetSnapshot.Item
    let computer: UUID
    let date: Date

    /// "Needs you", "Working", "Ready for review", or "Idle · 1h".
    private var status: (text: String, color: Color) {
        switch item.section {
        case .needs: ("Needs you", Aurora.waiting)
        case .working: ("Working", Aurora.working)
        case .review: ("Ready for review", Aurora.done)
        case .idle: ("Idle · \(WidgetTime.short(item.enteredAt, at: date))", Aurora.text3)
        }
    }

    var body: some View {
        let waiting = item.section == .needs
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Link(destination: AtelierLink.open(computer: computer, session: item.id).url) {
            HStack(spacing: 9) {
                WidgetAvatar(item: item, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(AuroraFont.ui(12.5, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text)
                        .lineLimit(1)
                        .privacySensitive()
                    Text(status.text)
                        .font(AuroraFont.ui(11, relativeTo: .caption2))
                        .foregroundStyle(status.color)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(waiting ? Aurora.waiting.opacity(0.07) : Color.white.opacity(0.045)))
            .overlay {
                shape.strokeBorder(waiting ? Aurora.waiting.opacity(0.24) : Color.white.opacity(0.06), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("widget-session-row")
    }
}
