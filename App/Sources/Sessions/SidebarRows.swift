import AtelierCore
import SwiftUI

// The rows of the sessions list, mirroring Atelier's sidebar: project heads, workspace and activity heads, section
// labels, sessions, sessions to resume and plain terminals.

// MARK: Heads

/// A project's head, one per window open on the computer, on a band of the project's color as the window's header
/// there (drawn by the list, `ItemBackground`): chevron, name tinted toward that color, its dot while folded, its "+".
/// No dot of its own: on the list, dots are states. Folding is this device's own.
struct ProjectHeadRow: View {
    let project: Project
    let dot: GroupDot?
    let folded: Bool
    let canCreate: Bool
    /// Atelier has workspaces on in this project (only the computer turns them on).
    let canNewWorkspace: Bool
    /// The accounts its "+" offers.
    let accounts: StartAccounts
    let toggle: () -> Void
    /// A Claude session at once, told the "+" the choice came from (nil: the context menu) and the account (nil: the
    /// one the place suggests); a terminal at once; the New session sheet for this window (a tap on its "+").
    let newSession: (String?, Account?) -> Void
    let newTerminal: (String?) -> Void
    let moreOptions: (String?) -> Void
    let newWorkspace: () -> Void
    let closeWindow: () -> Void
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Aurora.text4)
                        .rotationEffect(.degrees(folded ? 0 : 90))
                        .frame(width: 14)
                    Text(project.name)
                        .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
                        .foregroundStyle(Aurora.windowName(project.color))
                        .lineLimit(1)
                    if folded, let dot {
                        GroupDotView(dot: dot)
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(HeadButtonStyle())
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(folded ? "folded" : "open")
            .accessibilityHint(folded ? "Shows its sessions" : "Hides its sessions")
            .accessibilityIdentifier("fold-\(project.id)")
            .accessibilityActions {
                if canCreate { Button("Close Window", action: closeWindow) }
            }
            PlusMenu(label: "New session in \(project.name)", id: plus, busy: router.startingPluses.contains(plus)) {
                moreOptions(plus)
            } items: {
                items(from: plus)
            }
            .disabled(!canCreate)
        }
        .padding(.vertical, 5)
        .contextMenu {
            items(from: nil).disabled(!canCreate)
            Divider()
            Button("Close Window…", systemImage: "xmark", role: .destructive, action: closeWindow)
                .disabled(!canCreate)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-head-\(project.id)")
    }

    private var plus: String { NewSessionTarget.plus(of: project.id) }

    private func items(from plus: String?) -> NewItems {
        NewItems(startSession: { newSession(plus, nil) }, account: accounts.automatic, otherAccounts: accounts.others,
                 startAs: { newSession(plus, $0) }, newTerminal: { newTerminal(plus) }, moreOptions: plus == nil ? { moreOptions(nil) } : nil,
                 newPlace: canNewWorkspace ? ("New Workspace…", "square.on.square", newWorkspace) : nil)
    }

    private var accessibilityLabel: String {
        var parts = ["Window \(project.name)"]
        if folded, let dot { parts.append(GroupDotView.label(dot)) }
        return parts.joined(separator: ", ")
    }
}

/// A workspace's head: chevron, glyph in its color, name, folder chip, and its dot while folded.
struct WorkspaceHeadRow: View {
    let group: SidebarGroup
    let place: AtelierCore.Layout.Place
    let folded: Bool
    let canCreate: Bool
    /// False for the project's last workspace, which stays.
    let canClose: Bool
    /// Atelier has activities on (only the computer turns them on).
    let canNewActivity: Bool
    /// The accounts its "+" offers.
    let accounts: StartAccounts
    let toggle: () -> Void
    /// A Claude session at once, told the "+" the choice came from (nil: the context menu) and the account (nil: the
    /// one the place suggests); a terminal at once; the New session sheet for this workspace (a tap on its "+").
    let newSession: (String?, Account?) -> Void
    let newTerminal: (String?) -> Void
    let moreOptions: (String?) -> Void
    let newActivity: () -> Void
    let rename: () -> Void
    let close: () -> Void
    @Environment(Router.self) private var router

    var body: some View {
        let color = Aurora.projectColor(place.color)
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Aurora.text4)
                        .rotationEffect(.degrees(folded ? 0 : 90))
                        .frame(width: 14)
                    WorkspaceGlyph(color: color, size: 19)
                        .opacity(group.containsActive ? 1 : 0.6)
                    Text(place.name.isEmpty ? "Workspace" : place.name)
                        .font(AuroraFont.ui(15.5, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(group.containsActive ? Aurora.text : Aurora.text2)
                        .lineLimit(1)
                    if let folder = place.folder {
                        Text(folder)
                            .font(AuroraFont.ui(12.5, relativeTo: .footnote))
                            .foregroundStyle(Aurora.text4)
                            .lineLimit(1)
                            .layoutPriority(-1)
                    }
                    if folded, let dot = group.dot {
                        GroupDotView(dot: dot)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(HeadButtonStyle())
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(folded ? "folded" : "open")
            .accessibilityHint(folded ? "Shows its sessions" : "Hides its sessions")
            .accessibilityIdentifier("workspace-\(place.id)")
            .accessibilityActions {
                if canCreate { Button("Rename", action: rename) }
                if canCreate, canClose { Button("Close Workspace", action: close) }
            }
            PlusMenu(label: "New session in \(place.name)", id: plus, busy: router.startingPluses.contains(plus)) {
                moreOptions(plus)
            } items: {
                items(from: plus)
            }
            .disabled(!canCreate)
        }
        .contextMenu {
            Button("Rename…", systemImage: "pencil", action: rename)
                .disabled(!canCreate)
            Divider()
            items(from: nil).disabled(!canCreate)
            if canClose {
                Divider()
                Button("Close Workspace…", systemImage: "xmark", role: .destructive, action: close)
                    .disabled(!canCreate)
            }
        }
    }

    private var plus: String { NewSessionTarget.plus(of: place.id) }

    private func items(from plus: String?) -> NewItems {
        NewItems(startSession: { newSession(plus, nil) }, account: accounts.automatic, otherAccounts: accounts.others,
                 startAs: { newSession(plus, $0) }, newTerminal: { newTerminal(plus) }, moreOptions: plus == nil ? { moreOptions(nil) } : nil,
                 newPlace: canNewActivity ? ("New Activity…", "rectangle.stack", newActivity) : nil)
    }

    private var accessibilityLabel: String {
        var parts = ["Workspace \(place.name)"]
        if group.containsActive { parts.append("in front") }
        if folded, let dot = group.dot { parts.append(GroupDotView.label(dot)) }
        return parts.joined(separator: ", ")
    }
}

/// An activity's head, on the band of its color.
struct ActivityHeadRow: View {
    let group: SidebarGroup
    let place: AtelierCore.Layout.Place
    let folded: Bool
    let canCreate: Bool
    /// The accounts its "+" offers.
    let accounts: StartAccounts
    let toggle: () -> Void
    /// A Claude session at once, told the "+" the choice came from (nil: the context menu) and the account (nil: the
    /// one the place suggests); a terminal at once; the New session sheet for this activity (a tap on its "+").
    let newSession: (String?, Account?) -> Void
    let newTerminal: (String?) -> Void
    let moreOptions: (String?) -> Void
    let rename: () -> Void
    let close: () -> Void
    @Environment(Router.self) private var router

    var body: some View {
        let color = Aurora.projectColor(place.color)
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Aurora.text4)
                        .rotationEffect(.degrees(folded ? 0 : 90))
                        .frame(width: 14)
                    WorkspaceGlyph(color: color, size: 16, outline: true)
                    Text(place.name.isEmpty ? "Activity" : place.name)
                        .font(AuroraFont.ui(14.5, group.isActive ? .semibold : .medium, relativeTo: .subheadline))
                        .foregroundStyle(group.isActive ? Aurora.text : Aurora.text2)
                        .lineLimit(1)
                    if folded, let dot = group.dot {
                        GroupDotView(dot: dot)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(HeadButtonStyle())
            .accessibilityLabel("Activity \(place.name)\(folded ? group.dot.map { ", " + GroupDotView.label($0) } ?? "" : "")")
            .accessibilityValue(folded ? "folded" : "open")
            .accessibilityIdentifier("activity-\(place.id)")
            .accessibilityActions {
                if canCreate {
                    Button("Rename", action: rename)
                    Button("Close Activity", action: close)
                }
            }
            PlusMenu(label: "New session in \(place.name)", id: plus, size: 28,
                     busy: router.startingPluses.contains(plus)) {
                moreOptions(plus)
            } items: {
                items(from: plus)
            }
            .disabled(!canCreate)
        }
        .padding(.leading, 4)
        .contextMenu {
            Button("Rename…", systemImage: "pencil", action: rename)
                .disabled(!canCreate)
            Divider()
            items(from: nil).disabled(!canCreate)
            Divider()
            Button("Close Activity…", systemImage: "xmark", role: .destructive, action: close)
                .disabled(!canCreate)
        }
    }

    private var plus: String { NewSessionTarget.plus(of: place.id) }

    private func items(from plus: String?) -> NewItems {
        NewItems(startSession: { newSession(plus, nil) }, account: accounts.automatic, otherAccounts: accounts.others,
                 startAs: { newSession(plus, $0) }, newTerminal: { newTerminal(plus) }, moreOptions: plus == nil ? { moreOptions(nil) } : nil)
    }
}

/// "● NEEDS YOU", as the desktop's section heads: a dot in the section's color, its name, and a hairline above every
/// section but its group's first.
struct SectionLabelRow: View {
    let kind: SidebarSection.Kind
    let first: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first {
                Rectangle().fill(Aurora.lineSoft).frame(height: 1)
                    .padding(.bottom, 10)
            }
            HStack(spacing: 7) {
                if let color = Self.color(kind) {
                    Circle().fill(color).frame(width: 6, height: 6)
                }
                Text(Self.title(kind))
                    .sectionLabelStyle()
            }
            .padding(.leading, 10)
        }
        .padding(.top, first ? 6 : 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("section-\(kind.rawValue)")
    }

    static func title(_ kind: SidebarSection.Kind) -> String {
        switch kind {
        case .needs: "Needs you"
        case .review: "Ready for review"
        case .working: "Working"
        case .idle: "Idle"
        case .sessions: "Sessions"
        case .resume: "Resume"
        case .terminals: "Terminals"
        }
    }

    static func color(_ kind: SidebarSection.Kind) -> Color? {
        switch kind {
        case .needs: Aurora.waiting
        case .review: Aurora.done
        case .working: Aurora.working
        case .idle: Aurora.text4
        default: nil
        }
    }
}

// MARK: Sessions

/// What happened to an Allow or Deny from the list.
enum AnswerFeedback: Equatable {
    case sending(PermissionChoice)
    case answered(PermissionChoice)
    case failed(String)

    /// A refusal on screen doesn't stop another answer (Deny after "Open the session to answer").
    var isFailure: Bool {
        if case .failed = self { true } else { false }
    }
}

/// A Claude session, as Atelier's sidebar row: its avatar (ringed only while it waits or failed), then three lines —
/// its name; what it is doing with the live chips; who and where it runs, only when that isn't the default. Waiting
/// for a permission, it offers Deny and Allow right there. Its state cues play on it: finished, a wave crosses it and
/// its avatar's ring draws itself; waiting, the ring breathes twice.
struct SessionRowView: View {
    let session: Session
    let account: Account?
    let pinned: Bool
    let selection: RowSelection
    /// The list is seen (no terminal, sheet, lock or launch over it): the row's cues may play.
    let inSight: Bool
    let feedback: AnswerFeedback?
    let open: () -> Void
    let answer: (PermissionChoice) -> Void
    @Environment(\.motionReduced) private var reduced
    @Environment(StateCues.self) private var cues: StateCues?
    @State private var cue: PlayingCue?
    /// The section the row was last placed in. The list puts a row that changes section in its new place at once
    /// (it doesn't slide rows between sections): seen as it happened, it fades in there, its new colours with it (under
    /// Reduce Motion as the short dissolve). A move made while the app was away, or not in sight, just shows.
    @State private var placedIn: SessionSection?
    /// The section the row is fading in at.
    @State private var fadingTo: SessionSection?

    /// The row is in another section than it was placed in, in sight: hidden from that very frame until its fade
    /// starts (or, if the move wasn't seen as it happened, until it is placed there at once).
    private var arriving: Bool {
        guard let placedIn else { return false }
        return placedIn != session.section && inSight
    }

    /// Waiting amber, failed rose; every other state shows by its section, as on the desktop.
    private var ring: Color? {
        if session.starting { return nil }
        switch session.state {
        case .waiting: return Aurora.waiting
        case .error: return Aurora.error
        default: return nil
        }
    }

    private var strong: Bool { session.unread || session.state == .waiting || selection.fill == .lit }

    private var detail: String? {
        if let detail = session.detail { return detail }
        if session.starting { return "Starting…" }
        switch session.state {
        case .running: return "Working"
        case .waiting: return session.waitingFor == .question ? "Has a question" : "Waiting for you"
        default: return nil
        }
    }

    private var detailColor: Color {
        switch session.state {
        case .waiting: Aurora.waiting
        case .error: Aurora.textError
        default: Aurora.text3
        }
    }

    var body: some View {
        // Drawn again when the next wake-up falls due: a time that has passed leaves even if nothing else changes (the
        // computer asleep sends no new one).
        let wake = session.wakeAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        TimelineView(MomentsSchedule(moments: wake.map { [$0] } ?? [], every: 60)) { context in
            // The time now: the schedule's date is when it last ticked, and a redraw for another reason keeps it.
            row(now: max(context.date, Date()))
        }
        .opacity(arriving ? 0 : 1)
        .motionProbe("move", active: fadingTo != nil)
        // The list applies a move to its cells in a pass that animates nothing, so an animation begun there would end
        // at once: the fade starts from a view of its own, as it appears once the row is placed.
        .background {
            if let section = fadingTo {
                Color.clear
                    .onAppear {
                        let fade = Motion.standard(reduced ? StateCueTiming.dissolve : StateCueTiming.move)
                        withAnimation(fade) { placedIn = section } completion: {
                            if fadingTo == section { fadingTo = nil }
                        }
                    }
                    .id(section)
            }
        }
        .onAppear { placedIn = session.section }
        .onChange(of: session.section) { _, section in
            // Seen as it happened, it fades in; otherwise it shows there at once.
            if arriving, cues?.movedLive(session.id, to: section) == true {
                fadingTo = section
            } else {
                placedIn = section
            }
        }
        .modifier(StateCueStage(id: session.id, state: session.state, viewer: .row, inSight: inSight, playing: $cue))
        // The avatar's ring breathing, breath by breath as its animation draws them.
        .breathProbe("ring-breath", key: RingBreathKey.self)
    }

    private func row(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    SessionAvatar(title: session.title, color: Aurora.sessionColor(session.color), ring: ring,
                                  pinned: pinned, dim: session.starting, size: RowMetrics.avatar, quiet: true, cue: cue)
                        .sparkTarget(session.id)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.title)
                            .font(AuroraFont.ui(16, strong ? .semibold : .medium, relativeTo: .body))
                            .foregroundStyle(strong ? Aurora.text : Aurora.text2)
                            .lineLimit(1)
                            // Two weights crossfading show a doubled title: it changes at once while the row's
                            // selection fades.
                            .animation(nil, value: strong)
                        LiveLine(session: session, detail: detail, detailColor: detailColor, now: now)
                        WhoLine(session: session, account: account)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(SidebarRowButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel(now: now))
            .accessibilityHint("Opens its terminal")
            .accessibilityAddTraits(selection.current ? .isSelected : [])
            .accessibilityIdentifier("session-\(session.id)")
            // As the launch lands the row rises (at its list row's step) around its permission card, which stays put
            // if a plate landed on it.
            .launchRise()

            if session.answerableWait != nil || feedback != nil {
                PermissionBar(session: session, feedback: feedback, launchSurface: true, answer: answer)
                    .padding(.leading, RowMetrics.textInset)
                    .padding(.trailing, 10)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        // The wave crosses the row over its selection box, inside the box's shape.
        .background {
            if let cue, cue.waves {
                StateWave()
                    .clipShape(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous))
                    .id(cue.id)
            }
        }
        .background { RowBackground(fill: selection.fill).launchRise() }
        .animation(Aurora.medium, value: feedback)
        .animation(Aurora.medium, value: session.answerableWait)
    }

    private func accessibilityLabel(now: Date) -> String {
        var parts = [session.title]
        if pinned { parts.append("pinned") }
        parts.append(Aurora.label(session.state))
        if let detail { parts.append(detail) }
        if let mode = session.mode { parts.append(mode == .plan ? "plan mode" : "bypassing permissions") }
        if let work = RowLook.work(session) { parts.append(RowLook.workFull(work)) }
        if let scheduled = session.scheduled {
            if let time = RowLook.wakeTime(session, now: now) {
                parts.append("wakes at \(time)")
            } else {
                parts.append(scheduled == 1 ? "a wake-up set" : "\(scheduled) wake-ups set")
            }
        }
        for port in session.ports { parts.append("port \(port.port)") }
        if let account { parts.append("account \(account.name)") }
        if let folder = session.folder { parts.append(session.worktree ? "worktree \(folder)" : "in \(folder)") }
        if let profile = session.profile { parts.append("profile \(profile)") }
        if let last = session.lastMessageAt, detail == nil { parts.append(AgoText.text(last, now: now)) }
        return parts.joined(separator: ", ")
    }
}

/// The sizes a sidebar row shares with its neighbours, so their columns line up.
enum RowMetrics {
    /// The avatar or tile.
    static let avatar: CGFloat = 30
    /// Where the lines of text start: the row's padding, the avatar and the gap after it.
    static let textInset: CGFloat = 10 + avatar + 12
}

/// The second line, as Atelier's: what the session is doing (or, with nothing going on, when its last message was),
/// then the live chips — its mode, its background work, its next wake-up — and its ports at the end. Always one line,
/// so a row never changes height while a turn runs: the text gives way first, then the chips compact.
struct LiveLine: View {
    let session: Session
    let detail: String?
    let detailColor: Color
    let now: Date

    var body: some View {
        let work = RowLook.work(session)
        let chips = session.mode != nil || work != nil || session.scheduled != nil
        HStack(spacing: 6) {
            text
                // The reason a session waits or failed keeps more room, as on the desktop.
                .frame(minWidth: session.state == .waiting || session.state == .error ? 84 : 40, alignment: .leading)
            if chips {
                ViewThatFits(in: .horizontal) {
                    LiveChips(session: session, work: work, form: .full, now: now)
                    LiveChips(session: session, work: work, form: .compact, now: now)
                    LiveChips(session: session, work: work, form: .total, now: now)
                }
                .layoutPriority(1)
            }
            Spacer(minLength: 0)
                .layoutPriority(-1)
            if let first = session.ports.first {
                RowPorts(first: first, more: session.ports.count - 1)
                    .layoutPriority(2)
            }
        }
        .frame(minHeight: 20)
    }

    @ViewBuilder
    private var text: some View {
        if let detail {
            Text(detail)
                .font(AuroraFont.ui(14, session.state == .waiting ? .medium : .regular, relativeTo: .subheadline))
                .foregroundStyle(detailColor)
                .lineLimit(1)
        } else if let last = session.lastMessageAt {
            AgoText(at: last)
        } else {
            Text(" ").font(AuroraFont.ui(14, relativeTo: .subheadline))
        }
    }
}

/// The live chips of a row's second line in one of the desktop's three forms: words, glyphs with counts, totals.
private struct LiveChips: View {
    let session: Session
    let work: WorkCounts?
    let form: WorkChip.Form
    let now: Date

    var body: some View {
        HStack(spacing: 5) {
            if let mode = session.mode { RowModeBadge(mode: mode, short: form == .total) }
            if let work { WorkChip(work: work, form: form) }
            if session.scheduled != nil {
                WakeChip(time: form == .full ? RowLook.wakeTime(session, now: now) : nil)
            }
        }
        .fixedSize()
    }
}

/// The third line: who and where the session runs when that isn't the default — its account, its folder or worktree,
/// its profile — as glyphs and text, no pills, as on the desktop. Nothing at all otherwise.
struct WhoLine: View {
    let session: Session
    let account: Account?

    var body: some View {
        if account != nil || session.folder != nil || session.profile != nil {
            HStack(spacing: 12) {
                if let account {
                    let color = Aurora.personColor(account.color)
                    item("person.fill", glyph: color) {
                        Text(account.name).foregroundStyle(color.mix(with: Aurora.text, by: 0.45))
                    }
                }
                if let folder = session.folder {
                    if session.worktree {
                        item("arrow.triangle.branch", glyph: Aurora.worktree) {
                            Text(folder).font(AuroraFont.mono(12, relativeTo: .caption)).foregroundStyle(Aurora.worktreeText)
                        }
                        .layoutPriority(-1)
                    } else {
                        item("folder", glyph: Aurora.text4) {
                            Text(folder).font(AuroraFont.mono(12, relativeTo: .caption)).foregroundStyle(Aurora.text3)
                        }
                        .layoutPriority(-1)
                    }
                }
                if let profile = session.profile {
                    // Not the "terminal" symbol: a symbol image carries its name as its identifier, and "terminal" is
                    // the terminal screen's.
                    item("apple.terminal", glyph: Aurora.violetSoft) {
                        Text(profile).foregroundStyle(Aurora.text3)
                    }
                    .layoutPriority(-1)
                }
            }
            .font(AuroraFont.ui(13, relativeTo: .footnote))
            .lineLimit(1)
            .frame(minHeight: 18)
            .padding(.top, 1)
        }
    }

    private func item<Label: View>(_ symbol: String, glyph: Color, @ViewBuilder label: () -> Label) -> some View {
        HStack(spacing: 5) {
            // Decorative: the row's label says what each part is ("profile bash").
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(glyph)
                .accessibilityHidden(true)
            label()
        }
    }
}

/// Deny / Allow under a row waiting for a permission, then what came of it.
struct PermissionBar: View {
    let session: Session
    let feedback: AnswerFeedback?
    /// In the sessions list its card is one of the surfaces the launch's plates land on.
    var launchSurface = false
    /// Before its identifiers, where the same session's bar shows twice (a counter's popup over the list).
    var idPrefix = ""
    let answer: (PermissionChoice) -> Void

    // Read each time: they follow the look worn.
    private static var fill: Color { Aurora.bg0.opacity(0.55) }
    private static var stroke: Color { Aurora.waiting.opacity(0.22) }
    private static var look: LaunchSurfaceLook { LaunchSurfaceLook(radius: Aurora.radius, fills: [fill], stroke: stroke) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.answerableWait == nil {
                // Answered, and the row already moved on: what came of it is all there is to say.
                controls
            } else {
                // Side by side where they fit; on a narrow row the buttons go under what's asked.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        request
                        controls.fixedSize()
                    }
                    VStack(alignment: .trailing, spacing: 8) {
                        request
                        controls.fixedSize()
                    }
                }
            }
            if case .failed(let message) = feedback {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(Aurora.textError)
                    // One element that reads the message (not the icon's "Warning").
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(message)
                    .accessibilityIdentifier("\(idPrefix)answer-error-\(session.id)")
                    .transition(.opacity)
            }
        }
        .padding(10)
        .modifier(PermissionCard(surface: launchSurface ? "permission-\(session.id)" : nil))
    }

    /// The card under the bar: as the launch lands, the bar rises over it, and it stays put if a plate landed on it.
    private struct PermissionCard: ViewModifier {
        let surface: String?

        func body(content: Content) -> some View {
            if let surface {
                content.launchRiseContent(surface: surface, look: PermissionBar.look) { card }
            } else {
                content.background { card }
            }
        }

        private var card: some View {
            RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
                .fill(PermissionBar.fill)
                .overlay(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
                    .strokeBorder(PermissionBar.stroke, lineWidth: 1))
        }
    }

    private var request: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Aurora.waiting)
            Text(session.permission ?? "A permission")
                .font(AuroraFont.mono(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Aurora.text2)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Wants to run \(session.permission ?? "a tool")")
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch feedback {
        case .sending:
            BrandSpinner(size: 18, lineWidth: 2)
                .frame(width: 60, height: 34)
        case .answered(let choice):
            Label(choice == .allow ? "Allowed" : "Denied",
                  systemImage: choice == .allow ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(choice == .allow ? Aurora.done : Aurora.text3)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .accessibilityIdentifier("\(idPrefix)answer-status-\(session.id)")
        case .failed, nil:
            if session.answerableWait != nil {
                HStack(spacing: 8) {
                    Button { answer(.deny) } label: {
                        Text("Deny")
                    }
                    .buttonStyle(SmallButtonStyle(kind: .secondary))
                    .accessibilityIdentifier("\(idPrefix)deny-\(session.id)")
                    Button { answer(.allow) } label: {
                        Text("Allow")
                    }
                    .buttonStyle(SmallButtonStyle(kind: .primary))
                    .accessibilityIdentifier("\(idPrefix)allow-\(session.id)")
                }
            }
        }
    }
}

// MARK: Resumables and terminals

/// A Claude session left without a process, resumed under the same name and color: its avatar dimmed, when it ended
/// and as which account, Resume and dismiss.
struct ResumeRowView: View {
    let resumable: Resumable
    let account: Account?
    let pinned: Bool
    let busy: Bool
    let resume: () -> Void
    let dismiss: () -> Void

    @ViewBuilder
    private var resumeGlyph: some View {
        if busy {
            BrandSpinner(size: 13, lineWidth: 1.8)
        } else {
            Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .bold))
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            SessionAvatar(title: resumable.title, color: Aurora.sessionColor(resumable.color), pinned: pinned,
                          dim: true, size: RowMetrics.avatar, quiet: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(resumable.title)
                    .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                    .foregroundStyle(Aurora.text2)
                    .lineLimit(1)
                HStack(spacing: 10) {
                    Text("Ended \(AgoText.text(resumable.endedAt, now: Date()))")
                        .font(AuroraFont.ui(14, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text4)
                        .lineLimit(1)
                    if let account {
                        let color = Aurora.personColor(account.color)
                        HStack(spacing: 5) {
                            Image(systemName: "person.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(color)
                            Text(account.name).foregroundStyle(color.mix(with: Aurora.text, by: 0.45))
                        }
                        .font(AuroraFont.ui(13, relativeTo: .footnote))
                        .lineLimit(1)
                    }
                }
            }
            .layoutPriority(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(action: resume) {
                // The name keeps the room: on a narrow row the button keeps its glyph alone.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        resumeGlyph
                        Text("Resume")
                    }
                    resumeGlyph
                }
            }
            .buttonStyle(SmallButtonStyle(kind: .tinted))
            .disabled(busy)
            .accessibilityLabel("Resume \(resumable.title)")
            .accessibilityIdentifier("resume-\(resumable.id)")
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Aurora.text4)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HeadButtonStyle())
            .disabled(busy)
            .accessibilityLabel("Dismiss \(resumable.title)")
            .accessibilityIdentifier("dismiss-\(resumable.id)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }
}

/// A plain terminal, as Atelier's row: its tile, its name, then the program in front and the ports it listens on; under
/// them, as a session's third line, its folder and its profile when they aren't the default.
struct TerminalRowView: View {
    let session: Session
    let pinned: Bool
    let selection: RowSelection
    let open: () -> Void

    var body: some View {
        let lit = selection.fill == .lit
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                TerminalTile(running: session.command != nil, size: RowMetrics.avatar)
                    .overlay(alignment: .topTrailing) {
                        if pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(40))
                                .frame(width: 14, height: 14)
                                .background(Circle().fill(Aurora.violet))
                                .overlay(Circle().strokeBorder(Aurora.bg0, lineWidth: 1.5))
                                .offset(x: 5, y: -5)
                        }
                    }
                    .sparkTarget(session.id)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(AuroraFont.ui(16, lit ? .semibold : .medium, relativeTo: .body))
                        .foregroundStyle(lit ? Aurora.text : Aurora.text2)
                        .lineLimit(1)
                        // As a session's title: its weight changes at once while the selection fades.
                        .animation(nil, value: lit)
                    HStack(spacing: 6) {
                        if let command = session.command {
                            Text(command)
                                .font(AuroraFont.mono(12.5, relativeTo: .footnote))
                                .foregroundStyle(Aurora.text3)
                                .lineLimit(1)
                        } else if let detail = session.detail {
                            Text(detail)
                                .font(AuroraFont.ui(14, relativeTo: .subheadline))
                                .foregroundStyle(Aurora.text4)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if let first = session.ports.first {
                            RowPorts(first: first, more: session.ports.count - 1)
                                .layoutPriority(1)
                        }
                    }
                    .frame(minHeight: 20)
                    WhoLine(session: session, account: nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowButtonStyle())
        .background { RowBackground(fill: selection.fill) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens the terminal")
        .accessibilityAddTraits(selection.current ? .isSelected : [])
        .accessibilityIdentifier("session-\(session.id)")
    }

    private var accessibilityLabel: String {
        var parts = ["Terminal \(session.title)"]
        if pinned { parts.append("pinned") }
        if let command = session.command { parts.append("running \(command)") }
        for port in session.ports { parts.append("port \(port.port)") }
        if let folder = session.folder { parts.append(session.worktree ? "worktree \(folder)" : "in \(folder)") }
        if let profile = session.profile { parts.append("profile \(profile)") }
        return parts.joined(separator: ", ")
    }
}

// MARK: Shared styling

/// How a row shows the selection.
struct RowSelection: Equatable {
    enum Fill: Equatable {
        case unlit
        /// The row wears the selection's box.
        case lit
        /// Letting it go: the box fades out.
        case fading
    }

    var fill = Fill.unlit
    /// The session open beside the list: what accessibility reports as selected.
    var current = false
}

/// Behind a row: nothing, as on the desktop, but for the selection: the one box in the list, while the row is lit
/// (beside the terminal, or a moment around entering it on a phone).
struct RowBackground: View {
    var fill = RowSelection.Fill.unlit

    var body: some View {
        if fill != .unlit {
            // Lit it is exactly the selected row; fading, the box goes out. Unlit, it goes at once, even halfway
            // through a fade.
            SelectionBox()
                .opacity(fill == .lit ? 1 : 0)
        }
    }
}

/// The selection's box: the violet-to-pink wash and its hairline.
struct SelectionBox: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
        shape
            .fill(Aurora.selection)
            .overlay(shape.strokeBorder(Aurora.violetSoft.opacity(0.28), lineWidth: 1))
    }
}

/// A row tints a step while pressed, as the desktop's rows do under the pointer.
struct SidebarRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
                    .fill(Aurora.violet.opacity(configuration.isPressed ? 0.07 : 0))
            }
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// Heads and icon buttons: dims a little while pressed.
struct HeadButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// Compact buttons inside rows.
struct SmallButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, tinted }
    let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
            .foregroundStyle(kind == .primary ? Aurora.onBrand : kind == .tinted ? Aurora.violetLight : Aurora.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background {
                switch kind {
                case .primary:
                    Capsule().fill(Aurora.brand)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        .shadow(color: Aurora.brand.opacity(0.35), radius: 8, y: 3)
                case .secondary:
                    Capsule().fill(Aurora.bg3).overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
                case .tinted:
                    Capsule().fill(Aurora.violet.opacity(0.14))
                        .overlay(Capsule().strokeBorder(Aurora.violetSoft.opacity(0.4), lineWidth: 1))
                }
            }
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}
