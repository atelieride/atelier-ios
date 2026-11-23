import AtelierCore
import SwiftUI
import WidgetKit

// Claude usage: the five-hour and seven-day limits of an account, as rings (small) or bars for two accounts
// (medium), each with the time left until it resets. A window that is not known shows "—"; amber from 80% and rose
// from 95%, as the app's usage shows them. A tap opens the app's usage.

extension Account {
    /// Whether the computer reported either limit.
    var hasLimits: Bool { fiveHour != nil || sevenDay != nil }
}

extension WidgetSnapshot {
    /// The accounts a usage widget can show: those with a limit, the default one first.
    var usageAccounts: [Account] {
        let shown = accounts.filter(\.hasLimits)
        return shown.filter(\.isDefault) + shown.filter { !$0.isDefault }
    }

    /// The account a usage widget shows first: the one it was set up with while that reported a limit, else the
    /// default one, else the first that reported a limit.
    func usageAccount(preferring id: String?) -> Account? {
        if let id, let chosen = accounts.first(where: { $0.id == id && $0.hasLimits }) { return chosen }
        return defaultAccount.flatMap { $0.hasLimits ? $0 : nil } ?? usageAccounts.first
    }
}

/// Where a tap on a usage widget leads: every account's limits, in the app.
func usageLink(_ snapshot: WidgetSnapshot) -> URL {
    AtelierLink.usage(computer: snapshot.computer.id).url
}

/// How a window draws: the fill (the brand gradient, then the app's usage tones near the limit), and its numbers.
struct UsageWindow {
    let label: String
    let window: Account.Window?
    let date: Date

    var percent: String { window.map { "\(Int($0.pct.rounded()))%" } ?? "—" }
    var reset: String? { window.map { WidgetTime.remaining(until: $0.resetsAt, at: date) } }
    var fraction: Double { (window?.pct ?? 0) / 100 }
    /// The color near the limit, as the app's usage has it (`Aurora.usageTone`: amber from 80%, rose from 95%); nil
    /// below, where the brand gradient fills.
    var tone: Color? {
        guard let pct = window?.pct, pct >= 80 else { return nil }
        return Aurora.usageTone(pct)
    }
    var fill: AnyShapeStyle { tone.map(AnyShapeStyle.init) ?? AnyShapeStyle(Aurora.brand) }
    var barFill: AnyShapeStyle { tone.map(AnyShapeStyle.init) ?? AnyShapeStyle(Aurora.brandHorizontal) }
    var text: Color { tone ?? Aurora.text }

    static func pair(_ account: Account, at date: Date, long: Bool) -> [UsageWindow] {
        [UsageWindow(label: long ? "5 hours" : "5h", window: account.fiveHour, date: date),
         UsageWindow(label: long ? "7 days" : "7d", window: account.sevenDay, date: date)]
    }
}

/// "No data yet": accounts are listed but none has reported a limit.
private struct NoUsageYet: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("No data yet")
                .font(AuroraFont.ui(15, .semibold, relativeTo: .headline))
                .foregroundStyle(Aurora.text)
            Text("Limits show once Claude has run on your Mac")
                .font(AuroraFont.ui(11, relativeTo: .caption))
                .foregroundStyle(Aurora.text3)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// An account's name beside its color.
private struct AccountName: View {
    let account: Account
    var size: CGFloat = 11
    var dot: CGFloat = 6
    var weight: AuroraFont.Weight = .regular
    var color: Color = Aurora.text2

    var body: some View {
        HStack(spacing: dot > 6 ? 6 : 5) {
            Circle().fill(Aurora.personColor(account.color)).frame(width: dot, height: dot)
            Text(account.name)
                .font(AuroraFont.ui(size, weight, relativeTo: .caption))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Small

struct UsageSmall: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot)
                .widgetURL(usageLink(snapshot))
                .widgetChrome(.plain, family: family)
        } else {
            PairYourMac(widget: "Usage", family: family)
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let account = snapshot.usageAccount(preferring: entry.account)
        let stale = snapshot.isStale(at: entry.date)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                WidgetLabel("Usage")
                Spacer(minLength: 6)
                if let account { AccountName(account: account) }
            }
            .frame(height: 16)
            if let account {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(UsageWindow.pair(account, at: entry.date, long: true), id: \.label) { window in
                        // Old data: how old it is takes the reset times' room.
                        Ring(window: window, showsReset: !stale)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                NoUsageYet()
            }
            if stale {
                UpdatedNote(snapshot: snapshot, date: entry.date)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct Ring: View {
    let window: UsageWindow
    var showsReset = true

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(Aurora.widgetControl, lineWidth: 5.5)
                Circle()
                    .trim(from: 0, to: window.fraction)
                    .stroke(window.fill, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(window.percent)
                    .font(AuroraFont.mono(12, .semibold, relativeTo: .caption))
                    .foregroundStyle(window.text)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 58, height: 58)
            Text(window.label)
                .font(AuroraFont.ui(11, relativeTo: .caption))
                .foregroundStyle(Aurora.text2)
                .lineLimit(1)
            if showsReset {
                Text(window.reset ?? " ")
                    .font(AuroraFont.mono(10, relativeTo: .caption2))
                    .foregroundStyle(Aurora.text3)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(window.label), \(window.percent)\(window.reset.map { ", resets in \($0)" } ?? "")")
    }
}

// MARK: Medium

struct UsageMedium: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot)
                .widgetURL(usageLink(snapshot))
                .widgetChrome(.plain, family: family)
        } else {
            PairYourMac(widget: "Usage", family: family)
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        // The one it was set up with first, then the others that reported a limit.
        let first = snapshot.usageAccount(preferring: entry.account)
        let accounts = Array(([first].compactMap { $0 } + snapshot.usageAccounts.filter { $0.id != first?.id }).prefix(2))
        return VStack(alignment: .leading, spacing: 12) {
            header(accounts, snapshot)
            if accounts.isEmpty {
                NoUsageYet()
            } else {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                        if index > 0 {
                            Rectangle().fill(Aurora.widgetDivider).frame(width: 1).frame(maxHeight: .infinity)
                                .padding(.horizontal, 14)
                        }
                        Column(account: account, date: entry.date)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(_ accounts: [Account], _ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 8) {
            WidgetMark()
            Text("Claude usage")
                .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
            Spacer(minLength: 6)
            if !accounts.isEmpty {
                // The latest reading shown.
                let at = accounts.compactMap(\.updatedAt).max() ?? snapshot.updatedAt.timeIntervalSince1970 * 1000
                Text("as of \(Self.ago(at, entry.date))")
                    .font(AuroraFont.ui(11, relativeTo: .caption))
                    .foregroundStyle(Aurora.text3)
                    .lineLimit(1)
            }
        }
        .frame(height: 18)
    }

    /// "just now", "2 min ago", "3 h ago", "4 d ago".
    static func ago(_ ms: Double, _ date: Date) -> String {
        let seconds = max(date.timeIntervalSince1970 - ms / 1000, 0)
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<86_400: return "\(Int(seconds / 3600)) h ago"
        default: return "\(Int(seconds / 86_400)) d ago"
        }
    }

    private struct Column: View {
        let account: Account
        let date: Date

        var body: some View {
            VStack(alignment: .leading, spacing: 11) {
                AccountName(account: account, size: 12.5, dot: 7, weight: .semibold, color: Aurora.text)
                ForEach(UsageWindow.pair(account, at: date, long: false), id: \.label) { window in
                    Bar(window: window)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private struct Bar: View {
        let window: UsageWindow

        var body: some View {
            VStack(spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    HStack(spacing: 4) {
                        Text(window.label)
                            .font(AuroraFont.ui(11.5, relativeTo: .caption))
                            .foregroundStyle(Aurora.text2)
                        if let reset = window.reset {
                            Text("· \(reset)")
                                .font(AuroraFont.mono(10, relativeTo: .caption2))
                                .foregroundStyle(Aurora.text3)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(window.percent)
                        .font(AuroraFont.mono(12, .semibold, relativeTo: .caption))
                        .foregroundStyle(window.text)
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Aurora.widgetControl)
                        Capsule()
                            .fill(window.barFill)
                            .frame(width: geometry.size.width * window.fraction)
                            .shadow(color: window.tone?.opacity(0.6) ?? .clear, radius: 5)
                    }
                }
                .frame(height: 6)
                .clipShape(Capsule())
            }
            .accessibilityElement(children: .combine)
        }
    }
}
