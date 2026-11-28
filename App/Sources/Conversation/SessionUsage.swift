import AtelierCore
import SwiftUI

/// The session's context as a ring beside ··· in its conversation's bar: amber from 80%, an empty ring while the
/// computer hasn't said. A tap shows the context and the limits of the Claude account the session runs as.
struct SessionUsageButton: View {
    let session: Session
    let open: () -> Void

    var body: some View {
        // Rounded once, so the ring's colour and the percentage VoiceOver says agree at 79.6.
        let pct = session.contextPct.map { $0.rounded() }
        Button(action: open) {
            ProgressRing(pct: pct ?? 0, tint: Aurora.contextTone(pct ?? 0), size: 19, lineWidth: 2.6)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Context and usage")
        .accessibilityValue(pct.map { "\(Int($0)) percent of context used" } ?? "Context not known yet")
        .accessibilityIdentifier("conversation-usage")
    }
}

/// One session's context and what fills it, the limits of the account it runs as, and its lines and cost, as the
/// computer last sent them; it follows them while it is up. `shown` stands in once the computer no longer lists the
/// session.
struct SessionUsageSheet: View {
    let connection: ComputerConnection
    let shown: Session
    @Environment(\.dismiss) private var dismiss

    private var session: Session { connection.sessions.first { $0.id == shown.id } ?? shown }

    var body: some View {
        let session = session
        let account = connection.account(session.account)
        let analysis = connection.contextAnalysis(session.id)
        NavigationStack {
            // Every 30 s (the times to reset count in minutes), and as each window resets, so a reset one leaves.
            TimelineView(MomentsSchedule(moments: account?.resets ?? [], every: 30)) { context in
                let now = context.date.timeIntervalSince1970 * 1000
                ScrollView {
                    VStack(spacing: 12) {
                        ContextCard(session: session)
                            .sheetCascade(step: 0)
                        if session.claude {
                            ContextBreakdownCard(analysis: analysis, now: now)
                                .sheetCascade(step: 1)
                        }
                        Group {
                            if let account {
                                AccountUsageCard(account: account, current: false, now: now)
                            } else {
                                NoAccountCard()
                            }
                        }
                        .accessibilityIdentifier("session-usage-account")
                        .sheetCascade(step: 2)
                        if let cost = session.cost, cost.usd > 0 || cost.added > 0 || cost.removed > 0 {
                            TotalsCard(cost: cost)
                                .sheetCascade(step: 3)
                        }
                        Text("As Atelier last saw them on your computer.")
                            .font(AuroraFont.ui(13, relativeTo: .footnote))
                            .foregroundStyle(Aurora.text4)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                    .padding(16)
                }
            }
            .background(Aurora.bg1.ignoresSafeArea())
            .navigationTitle("Context and usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("session-usage-done")
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
        }
        // What fills the context is analysed on opening when the last report doesn't hold any more, and as the computer
        // comes back while the sheet is up (ContextAnalysis.wanted).
        .task(id: connection.status == .online) {
            if session.claude, analysis.wanted(contextPct: session.contextPct) { analysis.analyze() }
        }
        .sheetDepth(detents: [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .accessibilityIdentifier("session-usage-sheet")
    }
}

/// The context's ring, large, with its percentage inside; the model beside it.
private struct ContextCard: View {
    let session: Session

    var body: some View {
        let pct = session.contextPct.map { $0.rounded() }
        let high = (pct ?? 0) >= 80
        HStack(spacing: 14) {
            ZStack {
                ProgressRing(pct: pct ?? 0, tint: Aurora.contextTone(pct ?? 0), size: 56, lineWidth: 5)
                Text(pct.map { "\(Int($0))%" } ?? "—")
                    .font(AuroraFont.mono(14, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(pct == nil ? Aurora.text4 : high ? Aurora.waiting : Aurora.text)
                    // The ring doesn't grow with the text: past this size "81%" would no longer fit inside it.
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .frame(width: 44)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Context")
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                    .foregroundStyle(Aurora.text)
                Text(Self.room(pct))
                    .font(AuroraFont.ui(13.5, relativeTo: .footnote))
                    .foregroundStyle(high ? Aurora.waiting : Aurora.text3)
                if let model = session.model {
                    Text(model)
                        .font(AuroraFont.mono(12.5, relativeTo: .caption))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Context", pct.map { "\(Int($0)) percent used" } ?? "not known yet", session.model]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("session-usage-context")
    }

    /// What the ring doesn't say: the room left, "Nearly full" from 80%.
    private static func room(_ pct: Double?) -> String {
        guard let pct else { return "Not known yet" }
        let left = 100 - Int(pct)
        return pct >= 80 ? "Nearly full, \(left)% left" : "\(left)% left"
    }
}

/// While the computer hasn't listed the session's account (an older Atelier, or its limits not read yet).
private struct NoAccountCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Claude account")
                .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                .foregroundStyle(Aurora.text)
            Text("No limits known yet")
                .font(AuroraFont.ui(14, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Lines added and removed, and the cost when there is one, as Atelier's session panel shows them.
private struct TotalsCard: View {
    let cost: SessionCost

    private var hasCost: Bool { cost.usd > 0 }

    var body: some View {
        // Side by side; one above the other once large text no longer fits them so.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) {
                lines
                if hasCost {
                    Rectangle().fill(Aurora.line).frame(width: 1).padding(.vertical, 2)
                    price.padding(.leading, 16)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                lines
                if hasCost { price }
            }
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Lines: \(cost.added) added, \(cost.removed) removed",
                             hasCost ? "Cost: \(Self.usd(cost.usd)), at API prices" : nil]
            .compactMap { $0 }.joined(separator: ". "))
        .accessibilityIdentifier("session-usage-totals")
    }

    private var lines: some View {
        stat("Lines") {
            HStack(spacing: 8) {
                Text("+\(Self.kilo(cost.added))").foregroundStyle(Aurora.done)
                Text("−\(Self.kilo(cost.removed))").foregroundStyle(Aurora.error)
            }
        }
    }

    // Claude Code counts it at API prices: a subscription isn't billed it.
    private var price: some View {
        stat("Cost", note: "At API prices") {
            Text(Self.usd(cost.usd)).foregroundStyle(Aurora.text)
        }
    }

    private func stat<Value: View>(_ key: String, note: String? = nil, @ViewBuilder value: () -> Value) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(key).sectionLabelStyle()
            value().font(AuroraFont.mono(17, .semibold, relativeTo: .body))
            if let note {
                Text(note)
                    .font(AuroraFont.ui(12, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 940, 1.2k, 12k.
    static func kilo(_ n: Int) -> String {
        if n < 1000 { return String(n) }
        if n < 10000 {
            let k = (Double(n) / 1000 * 10).rounded() / 10
            return k == k.rounded() ? "\(Int(k))k" : String(format: "%.1fk", k)
        }
        return "\(Int((Double(n) / 1000).rounded()))k"
    }

    /// "$0.84", "<$0.01", "$140".
    static func usd(_ value: Double) -> String {
        if value <= 0 { return "—" }
        if value < 0.01 { return "<$0.01" }
        if value >= 100 { return String(format: "$%.0f", value) }
        return String(format: "$%.2f", value)
    }
}
