import AtelierCore
import SwiftUI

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
