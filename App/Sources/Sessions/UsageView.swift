import AtelierCore
import SwiftUI

/// The 5-hour and 7-day limits of one Claude account: a ring per window, how much is used and when it resets. A tap
/// shows every account.
struct UsageSummary: View {
    let account: Account
    /// Name the account: more than one is configured.
    let named: Bool
    let showAll: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date.timeIntervalSince1970 * 1000
            Button(action: showAll) {
                // Narrow windows drop the times to reset, then the account's name; the sheet has them all.
                ViewThatFits(in: .horizontal) {
                    summary(now: now, named: named, resets: true)
                    summary(now: now, named: false, resets: true)
                    summary(now: now, named: false, resets: false)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(Capsule().fill(Aurora.bg2))
                .overlay(Capsule().strokeBorder(Aurora.line, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(HeadButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel(now: now))
            .accessibilityHint("Shows every account's limits")
            .accessibilityIdentifier("usage-summary")
        }
    }

    private func summary(now: Double, named: Bool, resets: Bool) -> some View {
        HStack(spacing: 12) {
            if named {
                HStack(spacing: 6) {
                    Circle().fill(Aurora.personColor(account.color)).frame(width: 7, height: 7)
                    Text(account.name)
                        .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text2)
                        .lineLimit(1)
                }
                Rectangle().fill(Aurora.lineStrong).frame(width: 1, height: 16)
            }
            if let window = live(account.fiveHour, now) {
                part("5h", window, now: now, reset: resets)
            }
            if let window = live(account.sevenDay, now) {
                part("7d", window, now: now, reset: resets)
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Aurora.text4)
        }
        .fixedSize()
    }

    private func live(_ window: Account.Window?, _ now: Double) -> Account.Window? {
        window.flatMap { $0.resetsAt > now ? $0 : nil }
    }

    private func part(_ label: String, _ window: Account.Window, now: Double, reset: Bool) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(AuroraFont.ui(11.5, .semibold, relativeTo: .caption2))
                .foregroundStyle(Aurora.text4)
            ProgressRing(pct: window.pct, tint: Aurora.usageTone(window.pct), size: 15, lineWidth: 2.2)
            Text("\(Int(window.pct.rounded()))%")
                .font(AuroraFont.mono(12.5, .medium, relativeTo: .footnote))
                .foregroundStyle(window.pct >= 80 ? Aurora.usageTone(window.pct) : Aurora.text2)
            if reset {
                Text(UsageFormat.untilReset(window.resetsAt, now: now))
                    .font(AuroraFont.mono(11.5, relativeTo: .caption2))
                    .foregroundStyle(Aurora.text4)
            }
        }
    }

    private func accessibilityLabel(now: Double) -> String {
        var parts = ["Usage" + (named ? " of \(account.name)" : "")]
        if let window = live(account.fiveHour, now) {
            parts.append("5 hours: \(Int(window.pct.rounded())) percent, resets in \(UsageFormat.untilReset(window.resetsAt, now: now, spoken: true))")
        }
        if let window = live(account.sevenDay, now) {
            parts.append("7 days: \(Int(window.pct.rounded())) percent, resets in \(UsageFormat.untilReset(window.resetsAt, now: now, spoken: true))")
        }
        return parts.joined(separator: ". ")
    }
}

enum UsageFormat {
    /// "47m", "2h 14m", "3d 4h".
    static func untilReset(_ resetsAt: Double, now: Double, spoken: Bool = false) -> String {
        let minutes = max(Int(((resetsAt - now) / 60_000).rounded(.up)), 0)
        let (d, h, m) = (minutes / 1440, minutes % 1440 / 60, minutes % 60)
        if spoken {
            if d > 0 { return "\(d) days \(h) hours" }
            if h > 0 { return "\(h) hours \(m) minutes" }
            return "\(m) minutes"
        }
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return "\(m)m"
    }

    /// The account whose limits the list shows: the default one, else the first with any.
    static func relevant(_ accounts: [Account], now: Double) -> Account? {
        accounts.first { $0.isDefault && $0.hasUsage(at: now) } ?? accounts.first { $0.hasUsage(at: now) }
    }
}

/// Every account's limits, as Atelier's usage popover lists them.
struct AccountsUsageSheet: View {
    let accounts: [Account]
    /// The account the screen shows: marked.
    let current: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let now = context.date.timeIntervalSince1970 * 1000
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(accounts) { account in
                            AccountUsageCard(account: account, current: account.id == current, now: now)
                        }
                        Text("Limits as Atelier last saw them on your computer.")
                            .font(AuroraFont.ui(13, relativeTo: .footnote))
                            .foregroundStyle(Aurora.text4)
                            .padding(.top, 4)
                    }
                    .padding(16)
                }
            }
            .background(Aurora.bg1.ignoresSafeArea())
            .navigationTitle("Claude usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("usage-done")
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .accessibilityIdentifier("usage-sheet")
    }
}

private struct AccountUsageCard: View {
    let account: Account
    let current: Bool
    let now: Double

    var body: some View {
        let color = Aurora.personColor(account.color)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 9, height: 9).shadow(color: color.opacity(0.7), radius: 4)
                Text(account.name)
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                    .foregroundStyle(Aurora.text)
                if account.isDefault {
                    Text("Default")
                        .font(AuroraFont.ui(11, .semibold, relativeTo: .caption2))
                        .foregroundStyle(Aurora.text3)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
                }
                Spacer()
                if current {
                    Text("This session")
                        .font(AuroraFont.ui(12, .medium, relativeTo: .caption))
                        .foregroundStyle(Aurora.violetLight)
                }
            }
            if account.hasUsage(at: now) {
                bar("5 hours", account.fiveHour)
                bar("7 days", account.sevenDay)
            } else {
                Text("No limits known yet")
                    .font(AuroraFont.ui(14, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text4)
            }
        }
        .card(tint: current ? Aurora.violet : nil)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func bar(_ label: String, _ window: Account.Window?) -> some View {
        if let window, window.resetsAt > now {
            let tone = Aurora.usageTone(window.pct)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(label)
                        .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text3)
                    Spacer()
                    Text("\(Int(window.pct.rounded()))%")
                        .font(AuroraFont.mono(13, .medium, relativeTo: .footnote))
                        .foregroundStyle(window.pct >= 80 ? tone : Aurora.text)
                    Text("· resets in \(UsageFormat.untilReset(window.resetsAt, now: now))")
                        .font(AuroraFont.mono(12, relativeTo: .caption))
                        .foregroundStyle(Aurora.text4)
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Aurora.bg3)
                        Capsule()
                            .fill(window.pct >= 80 ? AnyShapeStyle(tone) : AnyShapeStyle(Aurora.brandHorizontal))
                            .frame(width: max(proxy.size.width * min(window.pct, 100) / 100, 6))
                            .shadow(color: (window.pct >= 80 ? tone : Aurora.pink).opacity(0.4), radius: 6)
                    }
                }
                .frame(height: 6)
            }
        }
    }
}
