import AtelierCore
import SwiftUI

/// The usage limits of one Claude account under the computer's name, as Atelier's usage popover draws them: a bar per
/// window (5 hours, 7 days), how much is used and when it resets; with more than one account, its name above them. A
/// tap shows every account. The account is the one that matters at the time (`UsageFormat.relevant`): when its limits
/// run out the card moves on to another, and goes once none has limits running.
struct UsageBars: View {
    let accounts: [Account]
    let showAll: () -> Void

    /// The other accounts configured: the shown one is named when there are any.
    private var others: Int { accounts.count - 1 }

    /// The bars' panel: its radius, and its paint for a launch plate landing on it.
    private static let radius: CGFloat = 12
    // Read each time: it follows the look worn.
    private static var look: LaunchSurfaceLook { LaunchSurfaceLook(radius: radius, fills: [Aurora.bg2], stroke: Aurora.line) }

    var body: some View {
        // Every 30 s (the times to reset count in minutes), and as each window resets, so an expired bar leaves at once.
        TimelineView(MomentsSchedule(moments: accounts.flatMap(\.resets), every: 30)) { context in
            let now = context.date.timeIntervalSince1970 * 1000
            if let account = UsageFormat.relevant(accounts, now: now) {
                card(account, now: now)
            }
        }
    }

    private func card(_ account: Account, now: Double) -> some View {
        let windows = account.liveWindows(now: now)
        return Button(action: showAll) {
            VStack(alignment: .leading, spacing: 7) {
                if others > 0 { name(account) }
                // Narrow screens and large text drop the times to reset first; the sheet has them all.
                ViewThatFits(in: .horizontal) {
                    bars(windows, now: now, resets: true)
                    bars(windows, now: now, resets: false)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, others > 0 ? 9 : 0)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            // As the launch lands, the bars rise over a panel that stays put if a plate landed on it.
            .launchRiseContent(surface: "usage-summary", look: Self.look) {
                RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                    .fill(Aurora.bg2)
                    .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                        .strokeBorder(Aurora.line, lineWidth: 1))
            }
            .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        }
        .buttonStyle(HeadButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(account, windows, now: now))
        .accessibilityHint("Shows every account's limits")
        .accessibilityIdentifier("usage-summary")
    }

    private func name(_ account: Account) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Aurora.personColor(account.color)).frame(width: 7, height: 7)
            Text(account.name)
                .font(AuroraFont.ui(12.5, .semibold, relativeTo: .footnote))
                .foregroundStyle(Aurora.text2)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(others == 1 ? "+1 account" : "+\(others) accounts")
                .font(AuroraFont.ui(12, .medium, relativeTo: .caption))
                .foregroundStyle(Aurora.text4)
        }
    }

    private func bars(_ windows: [LiveUsage], now: Double, resets: Bool) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(windows.enumerated()), id: \.element.label) { index, window in
                if index > 0 {
                    Rectangle().fill(Aurora.lineStrong).frame(width: 1, height: 18)
                }
                part(window, now: now, reset: resets)
            }
        }
    }

    private func part(_ usage: LiveUsage, now: Double, reset: Bool) -> some View {
        let pct = usage.window.pct
        let tone = Aurora.usageTone(pct)
        return HStack(spacing: 7) {
            Text(usage.label)
                .font(AuroraFont.ui(12, .semibold, relativeTo: .caption))
                .foregroundStyle(Aurora.text4)
            // The bar: the brand while there is headroom, amber from 80%, rose from 95%.
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Aurora.bg3)
                    Capsule()
                        .fill(pct >= 80 ? AnyShapeStyle(tone) : AnyShapeStyle(Aurora.brand))
                        .frame(width: max(proxy.size.width * min(pct, 100) / 100, 5))
                }
            }
            .frame(minWidth: 32, maxWidth: .infinity)
            .frame(height: 5)
            Text("\(Int(pct.rounded()))%")
                .font(AuroraFont.mono(13, .medium, relativeTo: .footnote))
                .foregroundStyle(pct >= 80 ? tone : Aurora.text2)
                .fixedSize()
            if reset {
                Text(UsageFormat.untilReset(usage.window.resetsAt, now: now))
                    .font(AuroraFont.mono(12, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
                    .fixedSize()
            }
        }
    }

    private func accessibilityLabel(_ account: Account, _ windows: [LiveUsage], now: Double) -> String {
        var parts = ["Usage" + (others > 0 ? " of \(account.name)" : "")]
        for usage in windows {
            parts.append("\(usage.spoken): \(Int(usage.window.pct.rounded())) percent, resets in \(UsageFormat.untilReset(usage.window.resetsAt, now: now, spoken: true))")
        }
        return parts.joined(separator: ". ")
    }
}

extension Account {
    /// When each of its windows resets: the moments a usage timeline redraws at.
    var resets: [Date] {
        [fiveHour, sevenDay].compactMap { $0.map { Date(timeIntervalSince1970: $0.resetsAt / 1000) } }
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
                        ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                            AccountUsageCard(account: account, current: account.id == current, now: now)
                                .sheetCascade(step: index)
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
        .sheetDepth(detents: [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .accessibilityIdentifier("usage-sheet")
    }
}

/// One account's limits: its name, a bar per window and when it resets (the usage sheets).
struct AccountUsageCard: View {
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
                            .fill(window.pct >= 80 ? AnyShapeStyle(tone) : AnyShapeStyle(Aurora.brand))
                            .frame(width: max(proxy.size.width * min(window.pct, 100) / 100, 6))
                            .shadow(color: (window.pct >= 80 ? tone : Aurora.brand).opacity(0.4), radius: 6)
                    }
                }
                .frame(height: 6)
            }
        }
    }
}
