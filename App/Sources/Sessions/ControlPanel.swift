import AtelierCore
import SwiftUI

/// The home's control center, under the computer's name: three counters (the Claude sessions that need the person,
/// that work, that are done and unread), then the Claude accounts folded into one row. Nothing of the sessions shows
/// by itself: a tap on a counter opens a popup by it with its sessions, where a permission is answered and a tap
/// opens a session. A counter at zero stays grey and takes no tap. The accounts row unfolds into a usage ring per
/// account (the phone remembers which way it was left); a ring opens that account's details.
struct ControlPanel: View {
    let connection: ComputerConnection
    let counts: ControlCounts
    /// The counter whose popup is up: the list knows it is covered.
    @Binding var glance: ControlKind?
    let answers: [String: AnswerFeedback]
    /// Where the list ends on screen, in the window: with the counters' bottom, the room a popup has under them.
    let listBottom: CGFloat
    let answer: (Session, PermissionChoice) -> Void
    let enter: (String) -> Void
    /// A session's changes over the home, once its popup has gone.
    let openChanges: (Session) -> Void
    let openAccount: (String) -> Void
    /// The counters' bottom edge, in the window.
    @State private var countersBottom: CGFloat = 0
    @AppStorage(Self.accountsOpenKey) private var accountsOpen = false
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Where the phone remembers the accounts row unfolded.
    static let accountsOpenKey = "controlPanelAccountsOpen"

    private static let radius = Aurora.radiusLarge
    // Read each time: it follows the look worn.
    private static var look: LaunchSurfaceLook { LaunchSurfaceLook(radius: radius, fills: [Aurora.bg2], stroke: Aurora.line) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(ControlKind.allCases) { kind in
                    if kind != .needs {
                        Rectangle().fill(Aurora.lineSoft).frame(width: 1)
                    }
                    counter(kind)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { countersBottom = $0 }
            AccountsSection(accounts: connection.accounts, open: $accountsOpen, openAccount: openAccount)
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        // As the launch lands, the panel's content rises over its background, which stays put if a plate landed on it.
        .launchRiseContent(surface: "control-center", look: Self.look, step: 2) {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .fill(Aurora.bg2)
                .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                    .strokeBorder(Aurora.line, lineWidth: 1))
        }
        // A panel of counters, not a page: past the largest standard size its text stops growing, so the three
        // columns and the rings keep their shape.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-center")
        // A popup whose last session left (answered, or seen on the computer) has nothing to show: it goes, also when
        // the panel comes back with one still asked for.
        .onChange(of: glance.map { counts[$0].isEmpty } ?? false, initial: true) { _, empty in
            if empty { glance = nil }
        }
        // Gone with the panel (the last window closed, the computer stopped): nothing to point at any more.
        .onDisappear { glance = nil }
    }

    private func counter(_ kind: ControlKind) -> some View {
        let sessions = counts[kind]
        return CounterButton(kind: kind, count: sessions.count) { glance = kind }
            .popover(isPresented: Binding(get: { glance == kind }, set: { if !$0, glance == kind { glance = nil } }),
                     arrowEdge: .top) {
                GlancePopover(kind: kind, sessions: sessions, projects: connection.projects, answers: answers,
                              asSheet: typeSize.isAccessibilitySize, rowsRoom: rowsRoom, answer: answer, open: open,
                              openChanges: showChanges, offersFiles: offersFiles(kind))
                    // A popup by the counter on a phone too; at the accessibility sizes a sheet, which has the room.
                    .presentationCompactAdaptation(typeSize.isAccessibilitySize ? .sheet : .popover)
                    .presentationDetents([.medium, .large])
                    .presentationBackground(Aurora.bg1)
                    .wornScheme()
            }
    }

    /// The height a popup's rows may take: the screen below the counters, less the popup's arrow, title and margins.
    /// Never under three rows' worth, should the list not be measured yet.
    private var rowsRoom: CGFloat {
        max(listBottom - countersBottom - 76, 200)
    }

    /// To review's rows offer each session's files (what to look at before calling it done), while the computer is
    /// reachable: offline the counts could be stale.
    private func offersFiles(_ kind: ControlKind) -> Bool {
        kind == .review && connection.status == .online
    }

    /// The popup goes first, then the session's changes open: a sheet under a popup still leaving would start under it.
    /// Not if another popup came up meanwhile.
    private func showChanges(_ session: Session) {
        glance = nil
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if glance == nil { openChanges(session) }
        }
    }

    /// The popup goes first, then the session opens: a push under a popup still leaving would start under it. Not if
    /// another popup came up meanwhile.
    private func open(_ id: String) {
        glance = nil
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if glance == nil { enter(id) }
        }
    }
}

extension ControlKind {
    /// The counter's name, and its popup's.
    var title: String {
        switch self {
        case .needs: "Need you"
        case .working: "Working"
        case .review: "To review"
        }
    }

    /// The order its popup lists its sessions in.
    var order: String {
        self == .needs ? "Most urgent first" : "Newest first"
    }

    var tone: Color {
        switch self {
        case .needs: Aurora.waiting
        case .working: Aurora.working
        case .review: Aurora.done
        }
    }
}

/// A counter: the number, big, over its name and its state's dot. Zero is quiet (grey, its dot faint) and takes no
/// tap; Need you above zero is amber on a faint amber fill.
private struct CounterButton: View {
    let kind: ControlKind
    let count: Int
    let action: () -> Void

    var body: some View {
        let live = count > 0
        let amber = kind == .needs && live
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(count)")
                    .font(AuroraFont.ui(26, .semibold, relativeTo: .title))
                    .foregroundStyle(amber ? Aurora.waiting : live ? Aurora.text : Aurora.text4)
                    .contentTransition(.numericText())
                HStack(spacing: 6) {
                    Circle()
                        .fill(kind.tone)
                        .opacity(live ? 1 : 0.45)
                        .frame(width: 6, height: 6)
                    Text(kind.title)
                        .font(AuroraFont.ui(12.5, .medium, relativeTo: .footnote))
                        .foregroundStyle(amber ? Aurora.text2 : Aurora.text3)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(amber ? Aurora.waiting.opacity(0.06) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(HeadButtonStyle())
        .animation(Aurora.medium, value: count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title), \(count)")
        .accessibilityHint(live ? "Shows them" : "")
        .accessibilityIdentifier("counter-\(kind.rawValue)")
        // Outside the element made above: inside it, VoiceOver and the tests would still take it for enabled.
        .disabled(!live)
    }
}

/// A counter's popup: its sessions in its order, each one a tap away; a permission answered right in its row.
private struct GlancePopover: View {
    let kind: ControlKind
    let sessions: [Session]
    let projects: [Project]
    let answers: [String: AnswerFeedback]
    /// Shown as a sheet (the accessibility sizes): the whole width, its rows scrolling.
    let asSheet: Bool
    /// The height its rows may take on this screen; taller, they scroll.
    let rowsRoom: CGFloat
    let answer: (Session, PermissionChoice) -> Void
    let open: (String) -> Void
    let openChanges: (Session) -> Void
    /// Each row with changes has a files button (To review's, while online).
    let offersFiles: Bool
    /// The rows' height as laid out; until then, `estimatedHeight`.
    @State private var rowsHeight: CGFloat?

    /// A row, plus a permission's buttons under it: the popup's first height, before the rows are measured.
    private var estimatedHeight: CGFloat {
        sessions.reduce(0) { $0 + 63 + ($1.answerableWait != nil ? 60 : 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(kind.title)
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                    .foregroundStyle(Aurora.text)
                Text("\(sessions.count)")
                    .font(AuroraFont.mono(11.5, .medium, relativeTo: .caption))
                    .foregroundStyle(kind.tone)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(kind.tone.opacity(0.12)))
                Spacer(minLength: 8)
                // At the accessibility sizes there is no room beside the title: the order goes.
                if !asSheet {
                    Text(kind.order)
                        .font(AuroraFont.ui(12.5, relativeTo: .caption))
                        .foregroundStyle(Aurora.text4)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)
            // The rows show whole while they fit in the screen below the counter; taller (many, or a small phone),
            // they scroll inside the popup, as a sheet's always do.
            if asSheet {
                ScrollView { rows }
            } else {
                ScrollView {
                    rows.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(rowsHeight ?? estimatedHeight, rowsRoom))
            }
        }
        .frame(width: asSheet ? nil : 350)
        .frame(maxWidth: asSheet ? .infinity : nil, maxHeight: asSheet ? .infinity : nil, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("glance-\(kind.rawValue)")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(sessions) { session in
                Rectangle().fill(Aurora.line).frame(height: 1)
                GlanceRow(session: session, project: projects.first { $0.id == session.project },
                          feedback: answers[session.id], stacked: asSheet,
                          changes: offersFiles ? session.changes : nil, open: { open(session.id) },
                          openChanges: { openChanges(session) }) { choice in
                    answer(session, choice)
                }
            }
        }
        .animation(Aurora.medium, value: sessions.map(\.id))
    }
}

/// A session in a counter's popup: its avatar (ringed while it waits or failed), its name and project, what it is
/// at and since when. Waiting for a permission, it offers Deny and Allow under that.
private struct GlanceRow: View {
    let session: Session
    let project: Project?
    let feedback: AnswerFeedback?
    /// The accessibility sizes: the name, then its project and time, each on a line of its own (side by side they
    /// would run past the screen's edge).
    let stacked: Bool
    /// The session's changed files, when the row offers them (a files button beside it); nil otherwise.
    let changes: ChangeCounts?
    let open: () -> Void
    let openChanges: () -> Void
    let answer: (PermissionChoice) -> Void

    private var ring: Color? {
        switch session.state {
        case .waiting: Aurora.waiting
        case .error: Aurora.error
        default: nil
        }
    }

    private var detail: String {
        if let detail = session.detail { return detail }
        switch session.state {
        case .waiting: return session.waitingFor == .question ? "Has a question" : "Waiting for you"
        case .error: return "Stopped with an error"
        case .running: return "Working"
        case .done: return "Done"
        case .idle, .unknown: return "Ready"
        }
    }

    private var detailColor: Color {
        switch session.state {
        case .waiting: Aurora.waiting
        case .error: Aurora.textError
        default: Aurora.text3
        }
    }

    /// The name, then the project and time, then the state, each on a line of its own: at the accessibility sizes, and
    /// beside a files button, which takes the width the one-line form needs.
    private var lines: Bool { stacked || changes != nil }

    private var row: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                SessionAvatar(title: session.title, color: Aurora.sessionColor(session.color), ring: ring,
                              size: RowMetrics.avatar, quiet: true)
                VStack(alignment: .leading, spacing: 3) {
                    if lines {
                        title.lineLimit(stacked ? 3 : 2)
                        HStack(spacing: 8) {
                            projectName
                            ago
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            title.lineLimit(1)
                            // Whole (a long name cut to its start), the title gives way first: squeezed by a
                            // long title, the name would be a sliver.
                            projectName.fixedSize()
                            Spacer(minLength: 6)
                            ago.fixedSize()
                        }
                    }
                    Text(detail)
                        .font(AuroraFont.ui(14, session.state == .waiting ? .medium : .regular,
                                            relativeTo: .subheadline))
                        .foregroundStyle(detailColor)
                        .lineLimit(stacked ? 3 : 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if changes == nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Aurora.text4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens it")
        .accessibilityIdentifier("glance-row-\(session.id)")
    }

    @ViewBuilder
    private var filesButton: some View {
        if let changes {
            GlanceFilesButton(session: session, counts: changes, open: openChanges)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The row opens the conversation; the files button beside it (under it at the accessibility sizes) is a
            // tap of its own.
            if stacked {
                row
                filesButton
                    .padding(.leading, 16 + RowMetrics.avatar + 12)
                    .padding(.trailing, 16)
                    .padding(.bottom, 10)
            } else {
                HStack(spacing: 0) {
                    row
                    filesButton
                        .padding(.trailing, 16)
                }
            }

            if session.answerableWait != nil || feedback != nil {
                PermissionBar(session: session, feedback: feedback, idPrefix: "glance-", answer: answer)
                    .padding(.leading, 16 + RowMetrics.avatar + 12)
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .animation(Aurora.medium, value: feedback)
    }

    private var title: Text {
        Text(session.title)
            .font(AuroraFont.ui(15.5, .semibold, relativeTo: .body))
            .foregroundStyle(Aurora.text)
    }

    @ViewBuilder
    private var projectName: some View {
        if let project {
            Text(ProjectLabel.short(project.name))
                .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Aurora.projectName(project.color, else: Aurora.text3))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var ago: some View {
        if let last = session.lastMessageAt { AgoText(at: last) }
    }

    private var accessibilityLabel: String {
        var parts = [session.title]
        if let project { parts.append(project.name) }
        parts.append(detail)
        if let last = session.lastMessageAt { parts.append(AgoText.text(last, now: Date())) }
        return parts.joined(separator: ", ")
    }
}

// MARK: Claude accounts

/// The Claude accounts under the counters: folded, one row with each account's dot and the headline (one at its
/// limit, else the busiest 5 hours); unfolded, a usage ring per account. Gone while no account has a limit running.
private struct AccountsSection: View {
    let accounts: [Account]
    @Binding var open: Bool
    let openAccount: (String) -> Void
    @Environment(\.motionReduced) private var reduced

    var body: some View {
        // Every 30 s (the times to reset count in minutes), and as each window resets.
        TimelineView(MomentsSchedule(moments: accounts.flatMap(\.resets), every: 30)) { context in
            let now = context.date.timeIntervalSince1970 * 1000
            if let headline = AccountsHeadline.of(accounts, now: now) {
                VStack(spacing: 0) {
                    Rectangle().fill(Aurora.lineSoft).frame(height: 1)
                    header(headline, now: now)
                    if open {
                        tiles(now: now)
                            .transition(reduced ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    private func header(_ headline: AccountsHeadline, now: Double) -> some View {
        Button {
            withAnimation(Aurora.slow) { open.toggle() }
        } label: {
            HStack(spacing: 10) {
                Text("Claude accounts")
                    .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text2)
                    .lineLimit(1)
                if open {
                    Text("\(accounts.count)")
                        .font(AuroraFont.mono(11.5, .medium, relativeTo: .caption))
                        .foregroundStyle(Aurora.text3)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Aurora.bg3))
                } else {
                    AccountDots(accounts: accounts)
                }
                Spacer(minLength: 8)
                summary(headline, now: now)
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Aurora.text4)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(HeadButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Claude accounts. " + Self.spoken(headline, now: now))
        .accessibilityValue(open ? "unfolded" : "folded")
        .accessibilityHint(open ? "Hides each account's usage" : "Shows each account's usage")
        .accessibilityIdentifier("accounts-row")
    }

    /// The right of the row: the worst case. Unfolded with nobody at a limit, when the computer last read them.
    @ViewBuilder
    private func summary(_ headline: AccountsHeadline, now: Double) -> some View {
        switch headline {
        case .atLimit(let account, let resetsAt):
            HStack(spacing: 6) {
                Circle().fill(Aurora.error).frame(width: 6, height: 6)
                Text("\(account.name) at limit · ")
                    .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                + Text(UsageFormat.untilReset(resetsAt, now: now))
                    .font(AuroraFont.mono(12.5, .medium, relativeTo: .footnote))
            }
            .foregroundStyle(Aurora.textError)
            .lineLimit(1)
            .layoutPriority(1)
        case .busiest(let account, let pct, let window):
            if open, let updated = accounts.compactMap(\.updatedAt).max() {
                Text("Updated " + AgoText.text(updated, now: Date(timeIntervalSince1970: now / 1000)))
                    .font(AuroraFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
                    .lineLimit(1)
            } else if !open {
                HStack(spacing: 7) {
                    ProgressRing(pct: pct, tint: UsageTone.ring(pct), size: 16, lineWidth: 2.4)
                    Text(account.name)
                        .font(AuroraFont.ui(13.5, .medium, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(1)
                    Text("\(Int(pct.rounded()))%")
                        .font(AuroraFont.mono(13, .medium, relativeTo: .footnote))
                        .foregroundStyle(pct >= 80 ? Aurora.usageTone(pct) : Aurora.text)
                        .fixedSize()
                    // The week is the closer limit: said, since the ring would otherwise read as the 5 hours.
                    if window == .sevenDay {
                        Text("week")
                            .font(AuroraFont.ui(12, .medium, relativeTo: .caption))
                            .foregroundStyle(Aurora.text4)
                            .fixedSize()
                    }
                }
                .layoutPriority(1)
            }
        }
    }

    static func spoken(_ headline: AccountsHeadline, now: Double) -> String {
        switch headline {
        case .atLimit(let account, let resetsAt):
            "\(account.name) at its limit, back in \(UsageFormat.untilReset(resetsAt, now: now, spoken: true))"
        case .busiest(let account, let pct, let window):
            "\(account.name) at \(Int(pct.rounded())) percent of \(window == .fiveHour ? "5 hours" : "7 days")"
        }
    }

    /// Up to three accounts: large rings, one column each. More: small rings, three to a row.
    private func tiles(now: Double) -> some View {
        let large = accounts.count <= 3
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: min(max(accounts.count, 1), 3))
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(accounts) { account in
                AccountTile(account: account, now: now, large: large) { openAccount(account.id) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}

/// The ring's tint: the brand while there is headroom, then amber from 80%, rose from 95%.
enum UsageTone {
    static func ring(_ pct: Double) -> Color {
        pct >= 80 ? Aurora.usageTone(pct) : Aurora.brand
    }
}

/// Each account's dot, overlapping, in its person color: who the accounts are, folded.
private struct AccountDots: View {
    let accounts: [Account]

    var body: some View {
        HStack(spacing: -2) {
            ForEach(accounts.prefix(6)) { account in
                Circle()
                    .fill(Aurora.personColor(account.color))
                    .frame(width: 8, height: 8)
                    .background(Circle().fill(Aurora.bg2).padding(-2))
            }
        }
        .accessibilityHidden(true)
    }
}

/// One account unfolded: its 5 hours as a ring, its name, then (large) the 5 hours' reset and the week as a bar, or
/// (small) the week, or the reset when it is near or at its limit. Tinted amber near the limit, rose at it.
private struct AccountTile: View {
    let account: Account
    let now: Double
    let large: Bool
    let open: () -> Void

    private var live: Bool { account.hasUsage(at: now) }
    private var five: Account.Window? { account.fiveHour.flatMap { $0.resetsAt > now ? $0 : nil } }
    private var week: Account.Window? { account.sevenDay.flatMap { $0.resetsAt > now ? $0 : nil } }
    private var limit: Account.Window? { account.limit(now: now) }
    /// 5 hours used: 0 once its window reset while the week runs; unknown with nothing running.
    private var pct: Double? { live ? account.fiveHourUsed(now: now) : nil }

    private var tint: Color? {
        if limit != nil { return Aurora.error }
        if let pct, pct >= 80 { return Aurora.waiting }
        return nil
    }

    var body: some View {
        Button(action: open) {
            VStack(spacing: large ? 7 : 6) {
                ring
                HStack(spacing: 6) {
                    Circle().fill(Aurora.personColor(account.color)).frame(width: 7, height: 7)
                    Text(account.name)
                        .font(AuroraFont.ui(large ? 14 : 13, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text)
                        .lineLimit(1)
                }
                if large {
                    resetLine
                    weekBar
                } else if limit != nil || tint != nil {
                    resetLine
                } else {
                    Text(week.map { "7d \(Int($0.pct.rounded()))%" } ?? "7d —")
                        .font(AuroraFont.mono(11, relativeTo: .caption2))
                        .foregroundStyle(Aurora.text4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, large ? 12 : 10)
            .background {
                RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous)
                    .fill(tint.map { $0.opacity(0.06) } ?? Aurora.bg3.opacity(0.45))
                    .overlay(RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous)
                        .strokeBorder(tint.map { $0.opacity(0.3) } ?? Aurora.lineSoft, lineWidth: 1))
            }
            .contentShape(RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous))
        }
        .buttonStyle(HeadButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Shows its limits and sessions")
        .accessibilityIdentifier("account-tile-\(account.id)")
    }

    private var ring: some View {
        let size: CGFloat = large ? 60 : 44
        return ZStack {
            ProgressRing(pct: pct, tint: limit != nil ? Aurora.error : UsageTone.ring(pct ?? 0), size: size,
                         lineWidth: large ? 5 : 4)
            VStack(spacing: 1) {
                Text(pct.map { "\(Int($0.rounded()))" + (large ? "%" : "") } ?? "—")
                    .font(AuroraFont.mono(large ? 15 : 12, .medium, relativeTo: .footnote))
                    .foregroundStyle(tint ?? Aurora.text)
                if large {
                    Text("5h")
                        .font(AuroraFont.ui(10, .semibold, relativeTo: .caption2))
                        .foregroundStyle(Aurora.text4)
                }
            }
        }
        .frame(width: size, height: size)
    }

    /// When the 5 hours come back: rose "back in" at the limit, amber near it.
    @ViewBuilder
    private var resetLine: some View {
        if let limit {
            Text("back in " + UsageFormat.untilReset(limit.resetsAt, now: now))
                .font(AuroraFont.mono(11.5, .medium, relativeTo: .caption2))
                .foregroundStyle(Aurora.textError)
                .lineLimit(1)
        } else if let five {
            Label(UsageFormat.untilReset(five.resetsAt, now: now), systemImage: "arrow.clockwise")
                .labelStyle(TightLabel())
                .font(AuroraFont.mono(11.5, relativeTo: .caption2))
                .foregroundStyle(tint ?? Aurora.text4)
                .lineLimit(1)
        } else {
            Text(" ").font(AuroraFont.mono(11.5, relativeTo: .caption2))
        }
    }

    private var weekBar: some View {
        HStack(spacing: 6) {
            Text("7d")
                .font(AuroraFont.ui(11, .semibold, relativeTo: .caption2))
                .foregroundStyle(Aurora.text4)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Aurora.bg3)
                    if let week {
                        Capsule()
                            .fill(week.pct >= 80 ? Aurora.usageTone(week.pct) : Aurora.violetSoft)
                            .frame(width: max(proxy.size.width * min(week.pct, 100) / 100, 4))
                    }
                }
            }
            .frame(height: 4)
            Text(week.map { "\(Int($0.pct.rounded()))%" } ?? "—")
                .font(AuroraFont.mono(11, relativeTo: .caption2))
                .foregroundStyle(Aurora.text3)
                .fixedSize()
        }
        .padding(.horizontal, 4)
    }

    private var accessibilityLabel: String {
        var parts = [account.name + (account.isDefault ? ", default" : "")]
        if let limit {
            parts.append("at its limit, back in " + UsageFormat.untilReset(limit.resetsAt, now: now, spoken: true))
        }
        if let five {
            parts.append("5 hours: \(Int(five.pct.rounded())) percent, resets in "
                         + UsageFormat.untilReset(five.resetsAt, now: now, spoken: true))
        }
        if let week {
            parts.append("7 days: \(Int(week.pct.rounded())) percent")
        }
        if !live { parts.append("no limits known yet") }
        return parts.joined(separator: ". ")
    }
}

/// An icon and its text close together, the icon small.
private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
