import AtelierCore
import SwiftUI

/// One Claude account in full, from its ring in the control center: both limits big, in how long and at what time
/// each resets, then the sessions running on it, each one a tap from its screen. It follows the computer while up.
struct AccountSheet: View {
    let connection: ComputerConnection
    let accountID: String
    /// Opens a session: the sheet goes first.
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var account: Account? { connection.accounts.first { $0.id == accountID } }

    /// The Claude sessions on this account: a session names its account only when it isn't the default one.
    private func sessions(of account: Account) -> [Session] {
        let open = Set(connection.projects.filter(\.open).map(\.id))
        return connection.sessions.filter { session in
            session.claude && open.contains(session.project)
                && (session.account == account.id || (account.isDefault && session.account == nil))
        }
    }

    var body: some View {
        NavigationStack {
            // Every 30 s (the times to reset count in minutes), and as each window resets.
            TimelineView(MomentsSchedule(moments: account?.resets ?? [], every: 30)) { context in
                let now = context.date
                ScrollView {
                    if let account {
                        VStack(alignment: .leading, spacing: 0) {
                            header(account, now: now)
                                .sheetCascade(step: 0)
                            limits(account, now: now)
                                .padding(.top, 18)
                                .sheetCascade(step: 1)
                            sessionList(account)
                                .padding(.top, 24)
                                .sheetCascade(step: 2)
                        }
                        .padding(16)
                    } else {
                        MessageView(symbol: "person.crop.circle.badge.questionmark", title: "No longer listed",
                                    message: "The computer no longer lists this Claude account.")
                            .padding(.top, 40)
                    }
                }
            }
            .background(Aurora.bg1.ignoresSafeArea())
            .navigationTitle("Claude account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("account-done")
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
        }
        .sheetDepth(detents: [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .accessibilityIdentifier("account-sheet")
    }

    private func header(_ account: Account, now: Date) -> some View {
        let color = Aurora.personColor(account.color)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Circle().fill(color).frame(width: 12, height: 12).shadow(color: color.opacity(0.6), radius: 6)
                Text(account.name)
                    .font(AuroraFont.ui(28, .semibold, relativeTo: .title))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if account.isDefault {
                    Text("Default")
                        .font(AuroraFont.ui(12, .semibold, relativeTo: .caption))
                        .foregroundStyle(Aurora.text3)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
                }
            }
            if let updated = account.updatedAt {
                Text("Updated " + AgoText.text(updated, now: now))
                    .font(AuroraFont.ui(14, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text4)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Both limits side by side, each a big ring with when it resets.
    private func limits(_ account: Account, now: Date) -> some View {
        HStack(spacing: 0) {
            limit("5 hours", id: "5h", account.fiveHour, now: now, tint: UsageTone.ring)
            Rectangle().fill(Aurora.lineSoft).frame(width: 1)
            limit("7 days", id: "7d", account.sevenDay, now: now) { $0 >= 80 ? Aurora.usageTone($0) : Aurora.violetSoft }
        }
        .fixedSize(horizontal: false, vertical: true)
        // Two rings side by side: their numbers stop growing where they would spill out of them.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background {
            RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                .fill(Aurora.bg2)
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .strokeBorder(Aurora.line, lineWidth: 1))
        }
    }

    private func limit(_ label: String, id: String, _ window: Account.Window?, now: Date,
                       tint: (Double) -> Color) -> some View {
        let ms = now.timeIntervalSince1970 * 1000
        let live = window.flatMap { $0.resetsAt > ms ? $0 : nil }
        return VStack(spacing: 10) {
            Text(label.uppercased())
                .font(AuroraFont.ui(11.5, .semibold, relativeTo: .caption))
                .tracking(1.1)
                .foregroundStyle(Aurora.text4)
            ZStack {
                ProgressRing(pct: live?.pct, tint: live.map { tint($0.pct) } ?? Aurora.text4, size: 112, lineWidth: 9)
                if let live {
                    Text("\(Int(live.pct.rounded()))")
                        .font(AuroraFont.mono(28, .medium, relativeTo: .title))
                        .foregroundStyle(live.pct >= 80 ? Aurora.usageTone(live.pct) : Aurora.text)
                    + Text("%")
                        .font(AuroraFont.mono(15, .medium, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text3)
                } else {
                    Text("—")
                        .font(AuroraFont.mono(24, relativeTo: .title))
                        .foregroundStyle(Aurora.text4)
                }
            }
            VStack(spacing: 2) {
                if let live {
                    Text("Resets in " + UsageFormat.untilReset(live.resetsAt, now: ms))
                        .font(AuroraFont.ui(14, .medium, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text2)
                    Text(ResetClock.text(live.resetsAt, now: now))
                        .font(AuroraFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text4)
                } else {
                    Text("Not known yet")
                        .font(AuroraFont.ui(14, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text4)
                }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(live.map {
            "\(label): \(Int($0.pct.rounded())) percent, resets in "
                + "\(UsageFormat.untilReset($0.resetsAt, now: ms, spoken: true)), \(ResetClock.text($0.resetsAt, now: now))"
        } ?? "\(label): not known yet")
        .accessibilityIdentifier("account-limit-\(id)")
    }

    @ViewBuilder
    private func sessionList(_ account: Account) -> some View {
        let sessions = sessions(of: account)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("SESSIONS ON THIS ACCOUNT")
                    .font(AuroraFont.ui(11.5, .semibold, relativeTo: .caption))
                    .tracking(1.1)
                    .foregroundStyle(Aurora.text4)
                Text("\(sessions.count)")
                    .font(AuroraFont.mono(11.5, .medium, relativeTo: .caption))
                    .foregroundStyle(Aurora.text3)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Aurora.bg3))
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            if sessions.isEmpty {
                Text("No session runs on it in the open windows.")
                    .font(AuroraFont.ui(14, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text4)
                    .padding(.horizontal, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                        if index > 0 { Rectangle().fill(Aurora.lineSoft).frame(height: 1) }
                        AccountSessionRow(session: session,
                                          project: connection.projects.first { $0.id == session.project }) {
                            open(session.id)
                        }
                    }
                }
                .background {
                    RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                        .fill(Aurora.bg2)
                        .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                            .strokeBorder(Aurora.line, lineWidth: 1))
                }
                .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
            }
        }
    }
}

/// A session on the account: its avatar, name and project, its state's dot and what it is doing.
private struct AccountSessionRow: View {
    let session: Session
    let project: Project?
    let open: () -> Void

    private var words: String {
        if let detail = session.detail { return detail }
        if session.state == .waiting { return session.waitingFor == .question ? "Has a question" : "Waiting for you" }
        if let last = session.lastMessageAt, session.state != .running {
            return "\(Aurora.label(session.state).capitalizedFirst) · \(AgoText.text(last, now: Date()))"
        }
        return Aurora.label(session.state).capitalizedFirst
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                SessionAvatar(title: session.title, color: Aurora.sessionColor(session.color), size: RowMetrics.avatar,
                              quiet: true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(session.title)
                            .font(AuroraFont.ui(15.5, .semibold, relativeTo: .body))
                            .foregroundStyle(Aurora.text)
                            .lineLimit(1)
                        if let project {
                            // Whole (a long name cut to its start): the title gives way first.
                            Text(ProjectLabel.short(project.name))
                                .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                                .foregroundStyle(Aurora.projectName(project.color, else: Aurora.text3))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    HStack(spacing: 6) {
                        StateDot(state: session.state, size: 6)
                        Text(words)
                            .font(AuroraFont.ui(14, relativeTo: .subheadline))
                            .foregroundStyle(session.state == .waiting ? Aurora.waiting
                                             : session.state == .error ? Aurora.textError : Aurora.text3)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Aurora.text4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([session.title, project?.name, words].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens it")
        .accessibilityIdentifier("account-session-\(session.id)")
    }
}

private extension String {
    /// "working" → "Working".
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
