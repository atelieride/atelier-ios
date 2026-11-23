import AtelierCore
import SwiftUI
import WidgetKit

// The Lock Screen's widgets: a line above the clock (inline), discs and panels under it (circular, rectangular). iOS
// draws them in one color there, so a state reads from its glyph and its words, never from a color, and the system's
// own disc or panel stands for the widget's background. Session titles and commands are privacy-sensitive: hidden
// while the phone is locked, the counts staying. Every tap is a link into the app.

// MARK: Parts

/// The system's disc or panel behind a circular or rectangular Lock Screen widget; in the gallery, where the system's
/// draws nothing, a stand-in of the same veil.
private struct AccessoryPanel<Shape: SwiftUI.Shape>: View {
    let shape: Shape
    @Environment(\.widgetGallery) private var gallery

    var body: some View {
        Group {
            if gallery {
                shape.fill(Aurora.lockPanel)
            } else {
                AccessoryWidgetBackground().clipShape(shape)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The rectangular widgets' panel, rounded about as the Lock Screen's own panels are.
private let panel = RoundedRectangle(cornerRadius: 16, style: .continuous)

private struct AccessoryChrome: ViewModifier {
    @Environment(\.widgetGallery) private var gallery

    func body(content: Content) -> some View {
        // Text grows with Dynamic Type up to what the widget's fixed size still holds whole.
        let content = content.dynamicTypeSize(...DynamicTypeSize.xLarge)
        if gallery {
            content
        } else {
            // Nothing of the widget's own behind it: the system's rendering of the Lock Screen.
            content.containerBackground(.clear, for: .widget)
        }
    }
}

private extension View {
    func accessoryChrome() -> some View {
        modifier(AccessoryChrome())
    }

    /// The text's color at `opacity`: the system maps it onto its own vibrancy on the Lock Screen.
    func dimmed(_ opacity: Double) -> some View {
        foregroundStyle(Color.primary.opacity(opacity))
    }
}

/// Before any pairing, or once the last computer is unpaired.
private enum Pairing {
    static let symbol = "laptopcomputer.and.iphone"
    static let title = "Pair your Mac"
}

/// A rectangular widget's first line: a glyph and a bold label.
private struct AccessoryHeader: View {
    let text: String
    let symbol: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .accessibilityHidden(true)
            Text(text)
                .font(AuroraFont.ui(12, .bold, relativeTo: .caption))
                .lineLimit(1)
        }
    }
}

/// "Pair your Mac" in a rectangular panel.
private struct AccessoryPairYourMac: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            AccessoryHeader(text: Pairing.title, symbol: Pairing.symbol)
            Text("Open the app and scan the code on your Mac")
                .font(AuroraFont.ui(12, relativeTo: .caption))
                .dimmed(0.72)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
    }
}

/// A rectangular widget's content on its panel, 11 pt in from its sides and 8 pt from its top and bottom: three lines
/// fit, none touching the panel's rounded corners.
private struct RectangularFace<Content: View>: View {
    let url: URL?
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { AccessoryPanel(shape: panel) }
            .widgetURL(url)
            .accessoryChrome()
    }
}

/// A circular widget's content on its disc.
private struct CircularFace<Content: View>: View {
    let url: URL?
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            AccessoryPanel(shape: Circle())
            content.padding(6)
        }
        .widgetURL(url)
        .accessoryChrome()
    }
}

// MARK: Needs you

/// Above the clock: "2 waiting · 3 working"; "All clear" when nobody waits. A tap opens the list.
struct NeedsYouInline: View {
    let entry: SnapshotEntry

    /// The line; `short` drops who works when the whole doesn't fit.
    nonisolated static func line(_ snapshot: WidgetSnapshot?, short: Bool = false) -> String {
        guard let snapshot else { return Pairing.title }
        let waiting = snapshot.count(.needs)
        guard waiting > 0 else { return "All clear" }
        let working = snapshot.count(.working)
        return working > 0 && !short ? "\(waiting) waiting · \(working) working" : "\(waiting) waiting"
    }

    private var symbol: String {
        guard let snapshot = entry.snapshot else { return Pairing.symbol }
        return snapshot.count(.needs) > 0 ? "hand.raised" : "checkmark.circle"
    }

    var body: some View {
        ViewThatFits {
            Label(Self.line(entry.snapshot), systemImage: symbol)
            Label(Self.line(entry.snapshot, short: true), systemImage: symbol)
        }
        .font(AuroraFont.ui(15, .semibold, relativeTo: .body))
        .dimmed(0.92)
        .widgetURL(entry.snapshot.map { AtelierLink.needs(computer: $0.computer.id).url })
        .accessoryChrome()
    }
}

/// The count on a disc, under a raised hand. A tap opens the list.
struct NeedsYouCircular: View {
    let entry: SnapshotEntry

    var body: some View {
        CircularFace(url: entry.snapshot.map { AtelierLink.needs(computer: $0.computer.id).url }) {
            if let snapshot = entry.snapshot {
                let waiting = snapshot.count(.needs)
                VStack(spacing: 0) {
                    Image(systemName: "hand.raised")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(waiting)")
                        .font(AuroraFont.ui(26, .bold, relativeTo: .title))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(waiting == 1 ? "1 session waiting" : "\(waiting) sessions waiting")
            } else {
                Image(systemName: Pairing.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityLabel(Pairing.title)
            }
        }
    }
}

/// The first in line: "Needs you · 2", its title, its command. A tap opens that session; "All clear" when nobody waits.
struct NeedsYouRectangular: View {
    let entry: SnapshotEntry

    private var url: URL? {
        guard let snapshot = entry.snapshot else { return nil }
        guard let first = snapshot.waiting.first else { return AtelierLink.needs(computer: snapshot.computer.id).url }
        return AtelierLink.open(computer: snapshot.computer.id, session: first.id).url
    }

    var body: some View {
        RectangularFace(url: url) {
            if let snapshot = entry.snapshot {
                if let first = snapshot.waiting.first {
                    waiting(first, in: snapshot)
                } else {
                    allClear(snapshot)
                }
            } else {
                AccessoryPairYourMac()
            }
        }
    }

    private func waiting(_ first: WidgetSnapshot.Item, in snapshot: WidgetSnapshot) -> some View {
        let request = WaitingRequest(first)
        return VStack(alignment: .leading, spacing: 1) {
            AccessoryHeader(text: "Needs you · \(snapshot.count(.needs))", symbol: "hand.raised")
            Text(first.title)
                .font(AuroraFont.ui(13.5, .semibold, relativeTo: .footnote))
                .lineLimit(1)
                .privacySensitive()
            Group {
                if snapshot.isStale(at: entry.date) {
                    // Old data: how old matters more than the command.
                    Text(WidgetTime.updated(snapshot.updatedAt, at: entry.date))
                } else if case .permission(let command, _) = request {
                    Text(command).privacySensitive()
                } else {
                    Text(request.status)
                }
            }
            .font(AuroraFont.ui(12, relativeTo: .caption))
            .dimmed(0.72)
            .lineLimit(1)
        }
    }

    private func allClear(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            AccessoryHeader(text: "Needs you", symbol: "checkmark.circle")
            Text("All clear")
                .font(AuroraFont.ui(13.5, .semibold, relativeTo: .footnote))
                .lineLimit(1)
            Text(snapshot.isStale(at: entry.date) ? WidgetTime.updated(snapshot.updatedAt, at: entry.date)
                    : restLine(snapshot))
                .font(AuroraFont.ui(12, relativeTo: .caption))
                .dimmed(0.72)
                .lineLimit(1)
        }
    }
}

// MARK: Overview

/// The computer's name, "2 wait  3 work  1 ready", and their bar in shades of one color. A tap opens the list.
struct OverviewRectangular: View {
    let entry: SnapshotEntry

    var body: some View {
        RectangularFace(url: entry.snapshot.map { AtelierLink.needs(computer: $0.computer.id).url }) {
            if let snapshot = entry.snapshot {
                content(snapshot)
            } else {
                AccessoryPairYourMac()
            }
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let counts = StateCount.all(snapshot)
        return VStack(alignment: .leading, spacing: 4) {
            Text(snapshot.computer.name)
                .font(AuroraFont.ui(12, .bold, relativeTo: .caption))
                .lineLimit(1)
            // Closer together when the counts grow.
            ViewThatFits(in: .horizontal) {
                countsLine(counts, spacing: 10)
                countsLine(counts, spacing: 6)
            }
            if snapshot.isStale(at: entry.date) {
                Text(WidgetTime.updated(snapshot.updatedAt, at: entry.date))
                    .font(AuroraFont.ui(12, relativeTo: .caption))
                    .dimmed(0.72)
                    .lineLimit(1)
            } else {
                StateBar(counts: counts, monochrome: true, height: 5)
            }
        }
    }

    private func countsLine(_ counts: [StateCount], spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(counts) { count in
                Text(Self.count(count))
                    .font(AuroraFont.ui(12, relativeTo: .caption))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// "2 wait": the number bright and bold, the word dimmer.
    private static func count(_ count: StateCount) -> AttributedString {
        var number = AttributedString("\(count.value)")
        number.font = AuroraFont.ui(12, .bold, relativeTo: .caption)
        var word = AttributedString(" " + shortLabel(count.section))
        word.foregroundColor = Color.primary.opacity(0.78)
        return number + word
    }

    private static func shortLabel(_ section: SessionSection) -> String {
        switch section {
        case .needs: "wait"
        case .working: "work"
        default: "ready"
        }
    }
}

// MARK: New session

/// "+" and "New" on a disc: the shortcut the widget was set up with, or the app's own sheet, which asks.
struct LauncherCircular: View {
    let entry: SnapshotEntry

    private var shortcut: LaunchShortcut? { entry.shortcuts?.first }

    private var url: URL? {
        guard let snapshot = entry.snapshot else { return nil }
        guard let shortcut else { return askLink(snapshot) }
        return AtelierLink.new(computer: snapshot.computer.id, project: shortcut.project, kind: shortcut.kind,
                               account: shortcut.account).url
    }

    private var label: String {
        guard let shortcut, let entity = entry.snapshot.flatMap({ LaunchShortcutEntity.resolve(shortcut, in: $0) })
        else { return "New session" }
        return "New session, \(entity.title)"
    }

    var body: some View {
        CircularFace(url: url) {
            if entry.snapshot != nil {
                VStack(spacing: 2) {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .semibold))
                    Text("New")
                        .font(AuroraFont.ui(10.5, .semibold, relativeTo: .caption2))
                        .lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
            } else {
                Image(systemName: Pairing.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityLabel(Pairing.title)
            }
        }
    }
}

// MARK: Usage

/// "Claude usage" and the 5-hour and 7-day bars of the account the widget was set up with, or the default one. A tap
/// opens the app's usage.
struct UsageRectangular: View {
    let entry: SnapshotEntry

    var body: some View {
        RectangularFace(url: entry.snapshot.map(usageLink)) {
            if let snapshot = entry.snapshot {
                content(snapshot)
            } else {
                AccessoryPairYourMac()
            }
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let account = snapshot.usageAccount(preferring: entry.account)
        // Another account than the default one says which.
        let title = account.map { $0.isDefault ? "Claude usage" : "Claude usage · \($0.name)" } ?? "Claude usage"
        return VStack(alignment: .leading, spacing: 5) {
            // Old data: how old matters more than the title, the bars still saying what this is.
            Text(snapshot.isStale(at: entry.date) ? WidgetTime.updated(snapshot.updatedAt, at: entry.date) : title)
                .font(AuroraFont.ui(12, .bold, relativeTo: .caption))
                .lineLimit(1)
            if let account {
                ForEach(UsageWindow.pair(account, at: entry.date, long: false), id: \.label) { window in
                    bar(window)
                }
            } else {
                Text("No data yet")
                    .font(AuroraFont.ui(12, relativeTo: .caption))
                    .dimmed(0.72)
                    .lineLimit(1)
            }
        }
    }

    private func bar(_ window: UsageWindow) -> some View {
        HStack(spacing: 7) {
            Text(window.label)
                .dimmed(0.72)
                .frame(width: 18, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.2))
                    Capsule().fill(Color.primary).frame(width: geometry.size.width * window.fraction)
                }
            }
            .frame(height: 5)
            .clipShape(Capsule())
            Text(window.percent)
                .fixedSize()
        }
        .font(AuroraFont.mono(10.5, relativeTo: .caption2))
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(window.label), \(window.percent)\(window.reset.map { ", resets in \($0)" } ?? "")")
    }
}
