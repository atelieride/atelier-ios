import AtelierCore
import Foundation

/// Following a link from outside the app (`AtelierLink`): widgets, controls and shortcuts can't act themselves. The
/// link's computer comes on screen, the app waits for its connection to bring a fresh state (never acting on the one
/// kept from before the background), then acts. A computer that can't be reached in time is said so, and nothing is
/// kept to do later.
extension Router {
    func handle(_ link: AtelierLink, model: AppModel) async {
        // The link takes over the screen: while it waits, the list shows how the connection is going, and what it
        // has to say isn't hidden behind a sheet.
        sheet = nil
        guard let connection = connection(for: link.computer, model: model) else { return }
        if model.selectedComputerID != connection.id {
            // Another computer's terminal doesn't stay over this one's list.
            openSessionID = nil
            model.select(connection.id)
        }
        let name = connection.computer.name
        guard await waitForFreshState(connection) else {
            if !Task.isCancelled { alert = Alert(title: "Can't connect", message: "Couldn't reach \(name).") }
            return
        }
        // Switched to another computer, or this one unpaired, meanwhile.
        guard model.selectedConnection === connection else { return }
        switch link {
        case .open(_, let session), .answer(_, let session, _, _):
            // Until Allow and Deny get a confirmation of their own, an answer opens the session it is about.
            show(session, on: connection)
        case .needs:
            // The list, what waits for the person on top.
            sheet = nil
            openSessionID = nil
        case .new(_, let project, let kind, let account):
            await create(in: project, kind: kind, account: account, on: connection)
        }
    }

    /// The link's computer, or the one on screen when it names none; nil (with an alert) when it isn't paired.
    private func connection(for computer: UUID?, model: AppModel) -> ComputerConnection? {
        guard let computer else {
            // Nothing paired: the onboarding is on screen, there is nothing to open.
            return model.selectedConnection
        }
        guard let connection = model.connections[computer] else {
            alert = Alert(title: "Can't connect", message: "That computer is no longer paired.")
            return nil
        }
        return connection
    }

    /// Whether the connection came online with a state of its own before `linkWait` ran out; false too when a newer
    /// link took over.
    private func waitForFreshState(_ connection: ComputerConnection) async -> Bool {
        let deadline = ContinuousClock.now + linkWait
        while !(connection.status == .online && connection.hasFreshState) {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return !Task.isCancelled
    }

    private func show(_ session: String, on connection: ComputerConnection) {
        guard connection.sessions.contains(where: { $0.id == session }) else {
            alert = Alert(title: "Can't open the session", message: "That session has ended.")
            return
        }
        sheet = nil
        openTerminal(session)
    }

    private func create(in project: String, kind: SessionKind, account: String?,
                        on connection: ComputerConnection) async {
        do {
            // Accounts are for Claude sessions only.
            let id = try await connection.create(project: project, kind: kind, account: kind == .claude ? account : nil)
            guard !Task.isCancelled else { return }
            sheet = nil
            openTerminal(id)
        } catch {
            guard !Task.isCancelled else { return }
            let message = switch error {
            case RequestError.host(_, let text) where !text.isEmpty: text
            case RequestError.host(_, _): "The computer couldn't start it."
            default: "Couldn't reach \(connection.computer.name)."
            }
            alert = Alert(title: kind == .claude ? "Can't start the session" : "Can't start the terminal",
                          message: message)
        }
    }
}

private extension AtelierLink {
    var computer: UUID? {
        switch self {
        case .open(let computer, _), .answer(let computer, _, _, _): computer
        case .needs(let computer), .new(let computer, _, _, _): computer
        }
    }
}
