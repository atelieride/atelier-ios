import AtelierCore
import SwiftUI

/// The home's control center, under the computer's name: three counters (the Claude sessions that need the person,
/// that work, that are done and unread), then the Claude accounts folded into one row. Nothing of the sessions shows
/// by itself: a tap on a counter opens a popup by it with its sessions, where a permission is answered and a tap
/// opens a session. A counter at zero stays grey and takes no tap.
struct ControlPanel: View {
    let connection: ComputerConnection
    let counts: ControlCounts
    /// The counter whose popup is up: the list knows it is covered.
    @Binding var glance: ControlKind?
    let answers: [String: AnswerFeedback]
    let answer: (Session, PermissionChoice) -> Void
    let enter: (String) -> Void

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
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        // As the launch lands, the panel's content rises over its background, which stays put if a plate landed on it.
        .launchRiseContent(surface: "control-center", look: Self.look, step: 2) {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .fill(Aurora.bg2)
                .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                    .strokeBorder(Aurora.line, lineWidth: 1))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-center")
        // A popup whose last session left (answered, or seen on the computer) has nothing to show: it goes.
        .onChange(of: glance.map { counts[$0].isEmpty } ?? false) { _, empty in
            if empty { glance = nil }
        }
    }

    private func counter(_ kind: ControlKind) -> some View {
        let sessions = counts[kind]
        return CounterButton(kind: kind, count: sessions.count) { glance = kind }
            .popover(isPresented: Binding(get: { glance == kind }, set: { if !$0, glance == kind { glance = nil } }),
                     arrowEdge: .top) {
                GlancePopover(kind: kind, sessions: sessions, projects: connection.projects, answers: answers,
                              answer: answer, open: open)
                    // A popup by the counter on a phone too, not a sheet.
                    .presentationCompactAdaptation(.popover)
                    .presentationBackground(Aurora.bg1)
                    .wornScheme()
            }
    }

    /// The popup goes first, then the session opens: a push under a popup still leaving would start under it.
    private func open(_ id: String) {
        glance = nil
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            enter(id)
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
        .disabled(!live)
        .animation(Aurora.medium, value: count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title), \(count)")
        .accessibilityHint(live ? "Shows them" : "")
        .accessibilityIdentifier("counter-\(kind.rawValue)")
    }
}

/// A counter's popup: its sessions in its order, each one a tap away; a permission answered right in its row.
private struct GlancePopover: View {
    let kind: ControlKind
    let sessions: [Session]
    let projects: [Project]
    let answers: [String: AnswerFeedback]
    let answer: (Session, PermissionChoice) -> Void
    let open: (String) -> Void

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
                Text(kind.order)
                    .font(AuroraFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)
            // Up to four rows show whole; more scroll inside the popup.
            if sessions.count > 4 {
                ScrollView { rows }
                    .frame(height: 420)
            } else {
                rows
            }
        }
        .frame(width: 350)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("glance-\(kind.rawValue)")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(sessions) { session in
                Rectangle().fill(Aurora.line).frame(height: 1)
                GlanceRow(session: session, project: projects.first { $0.id == session.project },
                          feedback: answers[session.id], open: { open(session.id) }) { choice in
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
    let open: () -> Void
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                HStack(spacing: 12) {
                    SessionAvatar(title: session.title, color: Aurora.sessionColor(session.color), ring: ring,
                                  size: RowMetrics.avatar, quiet: true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(session.title)
                                .font(AuroraFont.ui(15.5, .semibold, relativeTo: .body))
                                .foregroundStyle(Aurora.text)
                                .lineLimit(1)
                            if let project {
                                // Whole (a long name cut to its start), the title gives way first: squeezed by a
                                // long title, the name would be a sliver.
                                Text(Self.short(project.name))
                                    .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                                    .foregroundStyle(Aurora.projectName(project.color, else: Aurora.text3))
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            Spacer(minLength: 6)
                            if let last = session.lastMessageAt {
                                AgoText(at: last)
                                    .fixedSize()
                            }
                        }
                        Text(detail)
                            .font(AuroraFont.ui(14, session.state == .waiting ? .medium : .regular,
                                                relativeTo: .subheadline))
                            .foregroundStyle(detailColor)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Aurora.text4)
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

    /// A project's name as the row shows it: up to 16 characters, else its first 15 and "…".
    static func short(_ name: String) -> String {
        name.count > 16 ? name.prefix(15) + "…" : name
    }

    private var accessibilityLabel: String {
        var parts = [session.title]
        if let project { parts.append(project.name) }
        parts.append(detail)
        if let last = session.lastMessageAt { parts.append(AgoText.text(last, now: Date())) }
        return parts.joined(separator: ", ")
    }
}
