import AtelierCore
import SwiftUI

struct SessionsStack: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.sessionsPath) {
            Group {
                if let connection = model.selectedConnection {
                    SessionsView(connection: connection)
                } else {
                    Aurora.bg0.ignoresSafeArea()
                }
            }
            .navigationDestination(for: Router.SessionsRoute.self) { route in
                switch route {
                case .terminal(let id):
                    if let connection = model.selectedConnection {
                        TerminalScreen(connection: connection, sessionID: id)
                    }
                }
            }
        }
        .sheet(item: $router.sheet) { sheet in
            switch sheet {
            case .newSession:
                if let connection = model.selectedConnection {
                    NewSessionSheet(connection: connection, preselected: router.newSessionProject) { id in
                        router.sheet = nil
                        Task {
                            // Let the sheet go before pushing the terminal.
                            try? await Task.sleep(for: .milliseconds(350))
                            router.openTerminal(id)
                        }
                    }
                }
            case .settings:
                SettingsView()
            }
        }
    }
}

struct SessionsView: View {
    let connection: ComputerConnection
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                ComputerHeader(connection: connection)
                    .padding(.bottom, 18)
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .refreshable {
            if connection.status != .online { connection.retry() }
            try? await Task.sleep(for: .milliseconds(500))
        }
        .background(Aurora.bg0.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    router.sheet = .settings
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("open-settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    router.newSessionProject = nil
                    router.sheet = .newSession
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Aurora.brand))
                        .shadow(color: Aurora.pink.opacity(0.4), radius: 6, y: 2)
                }
                .disabled(connection.status != .online || connection.projects.isEmpty)
                .accessibilityLabel("New session")
                .accessibilityIdentifier("new-session")
            }
        }
        .toolbarBackground(Aurora.bg0, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var content: some View {
        if case .stopped(let problem) = connection.status {
            StoppedCard(connection: connection, problem: problem)
        } else if !connection.hasState {
            LoadingRows()
        } else if connection.projects.isEmpty {
            MessageView(symbol: "folder", title: "No projects yet",
                        message: "Open a project in Atelier on \(connection.computer.name) and it shows up here.")
                .padding(.top, 40)
        } else {
            sessions
        }
    }

    @ViewBuilder
    private var sessions: some View {
        let groups = SessionGroups(projects: connection.projects, sessions: connection.sessions)
        if connection.waitingCount > 0 {
            WaitingBanner(count: connection.waitingCount)
                .padding(.bottom, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        ForEach(groups.withSessions, id: \.project.id) { group in
            VStack(alignment: .leading, spacing: 8) {
                ProjectHeader(project: group.project) {
                    router.newSessionProject = group.project.id
                    router.sheet = .newSession
                }
                ForEach(group.sessions) { session in
                    Button {
                        router.openTerminal(session.id)
                    } label: {
                        SessionRow(session: session)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("session-\(session.id)")
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.bottom, 22)
        }
        if !groups.withoutSessions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Other projects").sectionLabelStyle().padding(.leading, 4)
                VStack(spacing: 0) {
                    ForEach(Array(groups.withoutSessions.enumerated()), id: \.element.id) { index, project in
                        if index > 0 { Divider().overlay(Aurora.lineSoft).padding(.leading, 40) }
                        Button {
                            router.newSessionProject = project.id
                            router.sheet = .newSession
                        } label: {
                            HStack(spacing: 12) {
                                ProjectDot(color: project.color)
                                    .frame(width: 16)
                                Text(project.name)
                                    .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                                    .foregroundStyle(Aurora.text2)
                                Spacer()
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(Aurora.text4)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowButtonStyle())
                        .disabled(connection.status != .online)
                        .accessibilityLabel("New session in \(project.name)")
                    }
                }
                .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .strokeBorder(Aurora.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
            }
        }
    }
}

/// Projects in the host's order, split into those with sessions and the rest.
struct SessionGroups {
    struct Group {
        let project: Project
        let sessions: [Session]
    }

    let withSessions: [Group]
    let withoutSessions: [Project]

    init(projects: [Project], sessions: [Session]) {
        var withSessions: [Group] = []
        var withoutSessions: [Project] = []
        for project in projects {
            // The host's order: the order Atelier shows them in.
            let own = sessions.filter { $0.project == project.id }
            if own.isEmpty { withoutSessions.append(project) } else { withSessions.append(Group(project: project, sessions: own)) }
        }
        self.withSessions = withSessions
        self.withoutSessions = withoutSessions
    }
}

// MARK: Header

private struct ComputerHeader: View {
    let connection: ComputerConnection
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                if model.computers.count > 1 {
                    Menu {
                        ForEach(model.computers) { computer in
                            Button {
                                model.select(computer.id)
                            } label: {
                                if computer.id == connection.id {
                                    Label(computer.name, systemImage: "checkmark")
                                } else {
                                    Text(computer.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            name
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Aurora.text4)
                        }
                    }
                } else {
                    name
                }
                Spacer(minLength: 0)
            }
            ConnectionPill(connection: connection)
        }
        .padding(.top, 4)
    }

    private var name: some View {
        HStack(spacing: 10) {
            Image(systemName: connection.computer.platform == "win32" ? "pc" : "laptopcomputer")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Aurora.violetLight)
            Text(connection.computer.name)
                .font(AuroraFont.ui(27, .semibold, relativeTo: .largeTitle))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityIdentifier("computer-name")
        }
    }
}

/// The connection's state in a word or two, with its dot.
struct ConnectionPill: View {
    let connection: ComputerConnection

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let (text, tint, busy) = describe(at: context.date)
            Pill(tint: tint) {
                if busy {
                    BrandSpinner(size: 11, lineWidth: 1.8)
                } else {
                    Circle().fill(tint).frame(width: 7, height: 7).shadow(color: tint.opacity(0.8), radius: 4)
                }
                Text(text)
                    .contentTransition(.numericText())
            }
            .animation(Aurora.medium, value: text)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connection-status")
    }

    private func describe(at now: Date) -> (String, Color, Bool) {
        switch connection.status {
        case .online: return ("Online", Aurora.done, false)
        case .idle, .connecting: return ("Connecting…", Aurora.working, true)
        case .waitingForComputer: return ("Computer offline · waiting", Aurora.waiting, true)
        case .retrying(let at):
            let seconds = max(Int(at.timeIntervalSince(now).rounded(.up)), 0)
            return (seconds > 0 ? "Reconnecting in \(seconds) s" : "Reconnecting…", Aurora.waiting, seconds == 0)
        case .paused: return ("Paused", Aurora.text3, false)
        case .stopped(.removed): return ("No longer paired", Aurora.error, false)
        case .stopped(.identityChanged): return ("Identity changed", Aurora.error, false)
        case .stopped(.remoteAccessOff): return ("Remote access off", Aurora.waiting, false)
        }
    }
}

private struct WaitingBanner: View {
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            StateDot(state: .waiting, size: 9)
            Text(count == 1 ? "1 session is waiting for you" : "\(count) sessions are waiting for you")
                .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Aurora.waiting)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous).fill(Aurora.waiting.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
            .strokeBorder(Aurora.waiting.opacity(0.3), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("waiting-banner")
    }
}

private struct ProjectHeader: View {
    let project: Project
    let newSession: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            ProjectDot(color: project.color)
            Text(project.name)
                .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text2)
            if !project.open {
                Text("window closed")
                    .font(AuroraFont.ui(12, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
            }
            Spacer()
            Button(action: newSession) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Aurora.text3)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("New session in \(project.name)")
        }
        .padding(.leading, 4)
    }
}

// MARK: Rows

struct SessionRow: View {
    let session: Session

    var body: some View {
        let waiting = session.state == .waiting
        HStack(spacing: 14) {
            StateDot(state: session.state)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(AuroraFont.ui(17, .medium, relativeTo: .body))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(stateText)
                        .foregroundStyle(Aurora.state(session.state))
                        .fontWeight(waiting ? .semibold : .regular)
                    Text("·").foregroundStyle(Aurora.text4)
                    Image(systemName: session.claude ? "sparkle" : "terminal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Aurora.text4)
                    Text(age).foregroundStyle(Aurora.text4)
                }
                .font(AuroraFont.ui(14, relativeTo: .footnote))
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Aurora.text4)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .background {
            RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                .fill(waiting ? Aurora.waiting.opacity(0.07) : Aurora.bg2)
                .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                .strokeBorder(waiting ? Aurora.waiting.opacity(0.45) : Aurora.line, lineWidth: 1)
        }
        .shadow(color: waiting ? Aurora.waiting.opacity(0.14) : .clear, radius: 12, y: 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(session.title), \(stateText)")
        .accessibilityHint(session.claude ? "Claude session" : "Terminal")
    }

    private var stateText: String {
        switch (session.state, session.waitingFor) {
        case (.waiting, .permission?): "waiting for you · permission"
        case (.waiting, .question?): "waiting for you · question"
        default: Aurora.label(session.state)
        }
    }

    private var age: String {
        let created = Date(timeIntervalSince1970: session.createdAt / 1000)
        return created.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))
    }
}

private struct LoadingRows: View {
    @State private var shimmer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 4).fill(Aurora.bg3).frame(width: 120, height: 12).padding(.leading, 4)
            ForEach(0..<4, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .fill(Aurora.bg2)
                    .frame(height: 64)
                    .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                        .strokeBorder(Aurora.line, lineWidth: 1))
            }
        }
        .opacity(shimmer ? 0.5 : 1)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { shimmer = true } }
        .accessibilityLabel("Loading sessions")
    }
}

/// The computer removed this device, changed identity, or turned remote access off.
private struct StoppedCard: View {
    let connection: ComputerConnection
    let problem: ComputerConnection.Problem
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let name = connection.computer.name
        switch problem {
        case .removed:
            MessageView(symbol: "iphone.slash", tint: Aurora.error, title: "This \(UIDevice.current.model) is no longer paired",
                        message: "\(name) removed it. Pair again to use \(name) from here.") {
                Button("Pair again") { pairAgain() }.buttonStyle(PrimaryButtonStyle())
                Button("Forget \(name)", role: .destructive) { model.unpair(connection.id) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 30)
        case .identityChanged:
            MessageView(symbol: "exclamationmark.shield.fill", tint: Aurora.error, title: "\(name) changed identity",
                        message: "It answered with another key than the one paired. If Atelier's iPhone access was reset there, pair again; otherwise someone may be impersonating it.") {
                Button("Pair again") { pairAgain() }.buttonStyle(PrimaryButtonStyle())
                Button("Forget \(name)", role: .destructive) { model.unpair(connection.id) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 30)
        case .remoteAccessOff:
            MessageView(symbol: "iphone.slash", tint: Aurora.waiting, title: "Remote access is off",
                        message: "Turn on “Allow access from iPhone” in Atelier's settings on \(name).") {
                Button("Try again") { connection.retry() }.buttonStyle(PrimaryButtonStyle())
            }
            .padding(.top, 30)
        }
    }

    private func pairAgain() {
        router.pairingAnotherPath = []
        router.pairingAnother = true
    }
}
