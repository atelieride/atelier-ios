import AtelierCore
import SwiftUI

// The rows of the sessions list, mirroring Atelier's sidebar: project heads, workspace and activity heads, section
// labels, sessions, sessions to resume and plain terminals.

// MARK: Heads

/// A project's head, one per window open on the computer: chevron, its color, name, its dot while folded, its "+".
/// Folding is this device's own.
struct ProjectHeadRow: View {
    let project: Project
    let dot: GroupDot?
    let folded: Bool
    let canCreate: Bool
    let toggle: () -> Void
    let newSession: () -> Void
    let newTerminal: () -> Void
    let newWorkspace: () -> Void
    let closeWindow: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Aurora.text4)
                        .rotationEffect(.degrees(folded ? 0 : 90))
                        .frame(width: 14)
                    ProjectDot(color: project.color, size: 10)
                        .shadow(color: Aurora.projectColor(project.color).opacity(0.6), radius: 4)
                    Text(project.name)
                        .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
                        .foregroundStyle(Aurora.text)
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
            PlusMenu(label: "New in \(project.name)", id: "plus-\(project.id)") { items }
                .disabled(!canCreate)
        }
        .padding(.top, 10)
        .contextMenu {
            items.disabled(!canCreate)
            Divider()
            Button("Close Window…", systemImage: "xmark", role: .destructive, action: closeWindow)
                .disabled(!canCreate)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-head-\(project.id)")
    }

    private var items: NewItems {
        NewItems(newSession: newSession, newTerminal: newTerminal,
                 newPlace: ("New Workspace…", "square.on.square", newWorkspace))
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
    let toggle: () -> Void
    let newSession: () -> Void
    let newTerminal: () -> Void
    let newActivity: () -> Void
    let rename: () -> Void
    let close: () -> Void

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
                        .opacity(group.containsActive ? 1 : 0.65)
                    Text(place.name.isEmpty ? "Workspace" : place.name)
                        .font(AuroraFont.ui(15.5, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(group.containsActive ? Aurora.text : Aurora.text2)
                        .lineLimit(1)
                    if let folder = place.folder {
                        Chip(tint: Aurora.text4) {
                            Image(systemName: "folder").font(.system(size: 9, weight: .semibold))
                            Text(folder)
                        }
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
            PlusMenu(label: "New in \(place.name)", id: "plus-\(place.id)") { items }
                .disabled(!canCreate)
        }
        .contextMenu {
            Button("Rename…", systemImage: "pencil", action: rename)
                .disabled(!canCreate)
            Divider()
            items.disabled(!canCreate)
            if canClose {
                Divider()
                Button("Close Workspace…", systemImage: "xmark", role: .destructive, action: close)
                    .disabled(!canCreate)
            }
        }
    }

    private var items: NewItems {
        NewItems(newSession: newSession, newTerminal: newTerminal,
                 newPlace: ("New Activity…", "rectangle.stack", newActivity))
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
    let toggle: () -> Void
    let newSession: () -> Void
    let newTerminal: () -> Void
    let rename: () -> Void
    let close: () -> Void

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
            PlusMenu(label: "New in \(place.name)", id: "plus-\(place.id)", size: 28) { items }
                .disabled(!canCreate)
        }
        .padding(.leading, 4)
        .contextMenu {
            Button("Rename…", systemImage: "pencil", action: rename)
                .disabled(!canCreate)
            Divider()
            items.disabled(!canCreate)
            Divider()
            Button("Close Activity…", systemImage: "xmark", role: .destructive, action: close)
                .disabled(!canCreate)
        }
    }

    private var items: NewItems {
        NewItems(newSession: newSession, newTerminal: newTerminal)
    }
}

/// "NEEDS YOU · 2"
struct SectionLabelRow: View {
    let kind: SidebarSection.Kind
    let count: Int

    var body: some View {
        HStack(spacing: 7) {
            if let color = Self.color(kind) {
                Circle().fill(color).frame(width: 6, height: 6)
                    .shadow(color: color.opacity(0.7), radius: 3)
            }
            Text(Self.title(kind))
                .sectionLabelStyle()
            Text("\(count)")
                .font(AuroraFont.mono(11, .medium, relativeTo: .caption2))
                .foregroundStyle(Aurora.text4)
        }
        .padding(.top, 8)
        .padding(.leading, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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

/// A Claude session: avatar with its state ring, title, what it's doing, and its chips. Waiting for a permission, it
/// offers Deny and Allow right there.
struct SessionRowView: View {
    let session: Session
    let account: Account?
    let pinned: Bool
    let selected: Bool
    let feedback: AnswerFeedback?
    let open: () -> Void
    let answer: (PermissionChoice) -> Void

    private var ring: Color? {
        if session.starting { return nil }
        switch session.state {
        case .waiting: return Aurora.waiting
        case .error: return Aurora.error
        case .running: return Aurora.working
        case .done: return session.unread ? Aurora.done : nil
        case .idle, .unknown: return nil
        }
    }

    private var strong: Bool { session.unread || session.state == .waiting || selected }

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
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    SessionAvatar(title: session.title, color: Aurora.sessionColor(session.color), state: session.state,
                                  ring: ring, pinned: pinned, dim: session.starting)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(session.title)
                                .font(AuroraFont.ui(16.5, strong ? .semibold : .medium, relativeTo: .body))
                                .foregroundStyle(strong ? Aurora.text : Aurora.text2)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let last = session.lastMessageAt, detail == nil || session.state == .done {
                                AgoText(at: last)
                            }
                        }
                        if let detail {
                            Text(detail)
                                .font(AuroraFont.ui(14, session.state == .waiting ? .medium : .regular, relativeTo: .subheadline))
                                .foregroundStyle(detailColor)
                                .lineLimit(2)
                        }
                        SessionChips(session: session, account: account)
                            .padding(.top, 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Opens its terminal")
            .accessibilityIdentifier("session-\(session.id)")

            if session.answerableWait != nil || feedback != nil {
                PermissionBar(session: session, feedback: feedback, answer: answer)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background { CardBackground(state: session.state, selected: selected) }
        .animation(Aurora.medium, value: feedback)
        .animation(Aurora.medium, value: session.answerableWait)
    }

    private var accessibilityLabel: String {
        var parts = [session.title]
        if pinned { parts.append("pinned") }
        parts.append(Aurora.label(session.state))
        if let detail { parts.append(detail) }
        if let model = session.model { parts.append(model) }
        if let pct = session.contextPct { parts.append("\(Int(pct.rounded())) percent of context used") }
        if let account { parts.append("account \(account.name)") }
        if let mode = session.mode { parts.append(mode == .plan ? "plan mode" : "bypassing permissions") }
        if let agents = session.agents { parts.append(agents == 1 ? "1 agent" : "\(agents) agents") }
        for port in session.ports { parts.append("port \(port.port)") }
        if let pr = session.pr { parts.append("pull request \(pr.number)") }
        if let last = session.lastMessageAt, detail == nil { parts.append(AgoText.text(last, now: Date())) }
        return parts.joined(separator: ", ")
    }
}

/// Model and context, account, mode, subagents, ports, pull request: what Atelier's row shows, wrapping as needed.
struct SessionChips: View {
    let session: Session
    let account: Account?

    var hasAny: Bool {
        session.model != nil || session.contextPct != nil || account != nil || session.mode != nil
            || session.agents != nil || !session.ports.isEmpty || session.pr != nil || session.folder != nil
    }

    var body: some View {
        if hasAny {
            FlowLayout(spacing: 5, lineSpacing: 5) {
                if session.model != nil || session.contextPct != nil {
                    ModelChip(model: session.model, contextPct: session.contextPct)
                }
                if let account { AccountChip(account: account) }
                if let mode = session.mode { ModeBadge(mode: mode) }
                if let agents = session.agents { AgentsChip(count: agents) }
                if let folder = session.folder {
                    Chip(tint: Aurora.text4) {
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 9, weight: .semibold))
                        Text(folder)
                    }
                    .accessibilityLabel("In \(folder)")
                }
                ForEach(session.ports, id: \.port) { PortChip(port: $0) }
                if let pr = session.pr { PRChip(pr: pr) }
            }
        }
    }
}

/// Deny / Allow under a row waiting for a permission, then what came of it.
struct PermissionBar: View {
    let session: Session
    let feedback: AnswerFeedback?
    let answer: (PermissionChoice) -> Void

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
                    .accessibilityIdentifier("answer-error-\(session.id)")
                    .transition(.opacity)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous).fill(Aurora.bg0.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
            .strokeBorder(Aurora.waiting.opacity(0.22), lineWidth: 1))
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
                .accessibilityIdentifier("answer-status-\(session.id)")
        case .failed, nil:
            if session.answerableWait != nil {
                HStack(spacing: 8) {
                    Button { answer(.deny) } label: {
                        Text("Deny")
                    }
                    .buttonStyle(SmallButtonStyle(kind: .secondary))
                    .accessibilityIdentifier("deny-\(session.id)")
                    Button { answer(.allow) } label: {
                        Text("Allow")
                    }
                    .buttonStyle(SmallButtonStyle(kind: .primary))
                    .accessibilityIdentifier("allow-\(session.id)")
                }
            }
        }
    }
}

// MARK: Resumables and terminals

/// A Claude session left without a process, resumed under the same name and color.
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
                          dim: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(resumable.title)
                    .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                    .foregroundStyle(Aurora.text2)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("Ended \(AgoText.text(resumable.endedAt, now: Date()))")
                        .font(AuroraFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text4)
                        .lineLimit(1)
                    if let account { AccountChip(account: account) }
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                .strokeBorder(Aurora.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .accessibilityElement(children: .contain)
    }
}

/// A plain terminal: its program and the ports it listens on.
struct TerminalRowView: View {
    let session: Session
    let pinned: Bool
    let selected: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                TerminalTile(running: session.command != nil)
                    .overlay(alignment: .topTrailing) {
                        if pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(40))
                                .frame(width: 15, height: 15)
                                .background(Circle().fill(Aurora.violet))
                                .offset(x: 7, y: -7)
                        }
                    }
                VStack(alignment: .leading, spacing: 5) {
                    Text(session.title)
                        .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                        .foregroundStyle(selected ? Aurora.text : Aurora.text2)
                        .lineLimit(1)
                    if session.command != nil || !session.ports.isEmpty {
                        FlowLayout(spacing: 5, lineSpacing: 5) {
                            if let command = session.command {
                                Chip(tint: Aurora.violetLight) {
                                    Image(systemName: "chevron.forward.2").font(.system(size: 8, weight: .heavy))
                                    Text(command)
                                }
                            }
                            ForEach(session.ports, id: \.port) { PortChip(port: $0) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let detail = session.detail {
                    Text(detail)
                        .font(AuroraFont.ui(12.5, relativeTo: .caption))
                        .foregroundStyle(Aurora.text4)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardButtonStyle())
        .background { CardBackground(state: .idle, selected: selected, quiet: true) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens the terminal")
        .accessibilityIdentifier("session-\(session.id)")
    }

    private var accessibilityLabel: String {
        var parts = ["Terminal \(session.title)"]
        if pinned { parts.append("pinned") }
        if let command = session.command { parts.append("running \(command)") }
        for port in session.ports { parts.append("port \(port.port)") }
        return parts.joined(separator: ", ")
    }
}

// MARK: Shared styling

/// A row's card: indigo with a hairline; amber while it waits for you, rose on an error, the selection's violet in
/// a split view.
struct CardBackground: View {
    let state: SessionState
    var selected = false
    var quiet = false

    private var tint: Color? {
        if selected { return Aurora.violet }
        switch state {
        case .waiting: return Aurora.waiting
        case .error: return Aurora.error
        default: return nil
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
        shape
            .fill(quiet ? Aurora.bg1 : Aurora.bg2)
            .overlay { if let tint { shape.fill(tint.opacity(selected ? 0.12 : 0.07)) } }
            .overlay { shape.strokeBorder(tint.map { $0.opacity(selected ? 0.55 : 0.42) } ?? Aurora.line, lineWidth: 1) }
            .shadow(color: (tint ?? .clear).opacity(0.16), radius: 12, y: 4)
    }
}

/// The card lifts a step while pressed.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .fill(Aurora.violet.opacity(configuration.isPressed ? 0.09 : 0))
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
            .foregroundStyle(kind == .primary ? .white : kind == .tinted ? Aurora.violetLight : Aurora.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background {
                switch kind {
                case .primary:
                    Capsule().fill(Aurora.brand)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        .shadow(color: Aurora.pink.opacity(0.35), radius: 8, y: 3)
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
