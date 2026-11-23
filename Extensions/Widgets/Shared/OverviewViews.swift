import AtelierCore
import SwiftUI
import WidgetKit

// Overview: the computer's sessions by state (Needs you, Working, Ready for review) and a bar of the three. A tap
// opens the list.

struct OverviewSmall: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot)
                .widgetURL(AtelierLink.needs(computer: snapshot.computer.id).url)
                .widgetChrome(.plain, family: family)
        } else {
            PairYourMac(widget: "Overview", family: family)
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let counts = StateCount.all(snapshot)
        // The labels line up after the widest count: every number cell is as wide as that many 8s.
        let widest = String(repeating: "8", count: String(counts.map(\.value).max() ?? 0).count)
        let number = AuroraFont.ui(24, .semibold, relativeTo: .title2)
        return VStack(alignment: .leading, spacing: 10) {
            WidgetComputerHeader(computer: snapshot.computer)
                .frame(height: 18)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(counts) { count in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        ZStack(alignment: .leading) {
                            Text(widest).font(number).hidden()
                            Text("\(count.value)")
                                .font(number)
                                .foregroundStyle(count.value == 0 ? Aurora.text4 : count.color)
                                .widgetAccentable()
                        }
                        .lineLimit(1)
                        .frame(minWidth: 22, alignment: .leading)
                        Text(count.label)
                            .font(AuroraFont.ui(12, relativeTo: .caption))
                            .foregroundStyle(Aurora.text2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(height: 28)
                    .accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 0)
            if snapshot.isStale(at: entry.date) {
                // Old data: how old says more than the bar.
                UpdatedNote(snapshot: snapshot, date: entry.date)
            } else {
                StateBar(counts: counts)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// One of the three states the overview counts.
struct StateCount: Identifiable {
    let section: SessionSection
    let label: String
    let color: Color
    let value: Int

    var id: SessionSection { section }

    /// How bright its share is where widgets are drawn in one color (the Lock Screen): who needs the person most.
    var shade: Double {
        switch section {
        case .needs: 0.95
        case .working: 0.55
        default: 0.28
        }
    }

    static func all(_ snapshot: WidgetSnapshot) -> [StateCount] {
        [StateCount(section: .needs, label: "Needs you", color: Aurora.waiting, value: snapshot.count(.needs)),
         StateCount(section: .working, label: "Working", color: Aurora.working, value: snapshot.count(.working)),
         StateCount(section: .review, label: "Ready for review", color: Aurora.done, value: snapshot.count(.review))]
    }
}

/// The computer the widgets follow: a laptop, its name, and a dot that glows green while it was online.
struct WidgetComputerHeader: View {
    let computer: WidgetSnapshot.Computer

    var body: some View {
        HStack(spacing: 6) {
            LaptopGlyph()
                .stroke(Aurora.text2, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                .frame(width: 15, height: 15)
                .accessibilityHidden(true)
            Text(computer.name)
                .font(AuroraFont.ui(12.5, .semibold, relativeTo: .footnote))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
            Spacer(minLength: 6)
            Circle()
                .fill(computer.online ? Aurora.done : Aurora.text4)
                .frame(width: 7, height: 7)
                .shadow(color: computer.online ? Aurora.done.opacity(0.7) : .clear, radius: 4)
                .accessibilityLabel(computer.online ? "Online" : "Offline")
        }
    }
}

/// A laptop in a 20-unit square, stroked as Atelier's icons are: the lid, then the base.
struct LaptopGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 20
        var path = Path(roundedRect: CGRect(x: rect.minX + 4 * unit, y: rect.minY + 5 * unit, width: 12 * unit,
                                            height: 8 * unit), cornerRadius: 1.5 * unit)
        path.move(to: CGPoint(x: rect.minX + 2.5 * unit, y: rect.minY + 15.5 * unit))
        path.addLine(to: CGPoint(x: rect.minX + 17.5 * unit, y: rect.minY + 15.5 * unit))
        return path
    }
}

/// The counts as one bar, each state's share in its color (or, `monochrome`, in its shade of the text's color); an
/// empty track when there is nothing to count.
struct StateBar: View {
    let counts: [StateCount]
    var monochrome = false
    var height: CGFloat = 6
    /// The narrowest a share gets, so one session among hundreds still shows.
    private let least: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            let shown = counts.filter { $0.value > 0 }
            let total = CGFloat(shown.reduce(0) { $0 + $1.value })
            let spare = geometry.size.width - CGFloat(max(shown.count - 1, 0)) * 3 - least * CGFloat(shown.count)
            HStack(spacing: 3) {
                if shown.isEmpty {
                    Capsule().fill(monochrome ? Color.primary.opacity(0.2) : Aurora.widgetControl)
                }
                ForEach(shown) { count in
                    Capsule()
                        .fill(monochrome ? Color.primary.opacity(count.shade) : count.color)
                        .frame(width: least + max(spare, 0) * CGFloat(count.value) / total)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
