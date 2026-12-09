import AtelierCore
import Foundation

/// Following a link from outside the app (`AtelierLink`): widgets, controls and shortcuts can't act themselves. Any app
/// can open a link, so nothing happens until the app lock is open (`AppLock.letsLinksAct`), and again just before
/// acting. Then the link's computer comes on screen, the app waits for its connection to bring a fresh state (never
/// acting on the one kept from before the background), and acts, only on what that computer lists. A computer that
/// can't be reached in time is said so, and nothing is kept to do later. An Allow or Deny is never sent from the link
/// itself: it opens a Face ID confirmation of that very request (`AnswerSheet`).
extension Router {
    /// `showingSession`: an Allow or Deny on a notification, which is about one session: that session opens, and the
    /// confirmation comes up over it, so the person is there once it is answered.
    func handle(_ link: AtelierLink, model: AppModel, showingSession: Bool = false) async {
        let arrived = ContinuousClock.now
        guard await waitUntilUnlocked() else { return }
        // The link takes over the screen: while it waits, the list shows how the connection is going, and what it
        // has to say isn't hidden behind a sheet.
        sheet = nil
        guard let connection = connection(for: link.computer, model: model) else { return }
        if model.selectedComputerID != connection.id {
            // Another computer's session doesn't stay over this one's list.
            openSessionID = nil
            model.select(connection.id)
        }
        // Where the person starts from: the screen as the link leaves it, the session open then and anything already
        // over it. A session the link starts opens only if nothing new has come over it by then (the waits below
        // included).
        let origin = currentOrigin
        let name = connection.computer.name
        // Counted from the unlock: the lock screen may have stayed up for a while.
        let deadline = ContinuousClock.now + linkWait
        guard await wait(until: deadline, for: { connection.status == .online && connection.hasFreshState }) else {
            if !Task.isCancelled { alert = Alert(title: "Can't connect", message: "Couldn't reach \(name).") }
            return
        }
        // The lock may have come back while the link waited for its computer: nothing is done behind it.
        guard await waitUntilUnlocked() else { return }
        // Switched to another computer, or this one unpaired, meanwhile.
        guard model.selectedConnection === connection else { return }
        switch link {
        case .open(_, let session):
            show(session, on: connection)
        case .answer(_, let session, let wait, let choice):
            // Nothing is sent from the link alone: the sheet shows that very request and asks for Face ID first.
            guard connection.sessions.contains(where: { $0.id == session }) else {
                alert = Alert(title: "Can't answer", message: "That session has ended.")
                return
            }
            if showingSession { openSession(session) }
            // The Face ID of an unlock made after this link arrived (the app was locked, and opened for this tap)
            // counts for its answer from now, however long the computer took after the unlock. Any earlier unlock
            // was for something else: the sheet asks its own Face ID.
            lock?.claimUnlockCredit(forLinkArrivedAt: arrived)
            sheet = .answer(AnswerRequest(computer: connection.id, session: session, wait: wait, choice: choice))
        case .needs:
            // The list, what waits for the person on top.
            sheet = nil
            openSessionID = nil
        case .new(_, let project, let kind, let account):
            // No project named: the app asks, as its own "+" does, and starts nothing by itself.
            guard !project.isEmpty else {
                sheet = .newSession(NewSessionTarget(kind: kind))
                return
            }
            await create(link, in: project, kind: kind, account: account, from: origin, on: connection,
                         model: model, deadline: deadline)
        case .usage:
            // Every account's limits, as the computer header's usage opens them.
            sheet = .usage(nil)
        }
    }

    /// The New session link whose session is being started comes again (a control tapped twice, the Action button
    /// pressed again): it takes the screen over again as it did, once the app lock lets links act, and the session
    /// opens where it leaves it. No second request goes.
    func takeOverAgain() {
        guard lock?.letsLinksAct != false else { return }
        sheet = nil
        startingOrigin = currentOrigin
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

    /// Waits, with no time limit, while the app lock is up or may come back (its own Face ID is the gate); false when
    /// a newer link took over or the app went to the background.
    private func waitUntilUnlocked() async -> Bool {
        while let lock, !lock.letsLinksAct {
            guard !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return !Task.isCancelled
    }

    /// Waits for `connection`'s Claude accounts, which come with `usage` after the state, until `deadline`: a computer
    /// that lists none by then is taken to have none, never waited for longer. Whether they came; false too when a
    /// newer link took over.
    func waitForAccounts(on connection: ComputerConnection, until deadline: ContinuousClock.Instant) async -> Bool {
        await wait(until: deadline, for: { !connection.accounts.isEmpty })
    }

    /// Whether `condition` came true before `deadline`; false too when a newer link took over.
    private func wait(until deadline: ContinuousClock.Instant, for condition: () -> Bool) async -> Bool {
        while !condition() {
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
        openSession(session)
    }

    /// Starts a session as the New session sheet does: only in a project the computer lists, and on an account it
    /// lists (named only when it isn't the default one; Claude sessions only). While the request is out, `link` again
    /// starts no second one (`starting`). Its terminal opens only if nothing new has come over the screen the link took
    /// over (`origin`, or where the same link again last took it over) when the computer answers; otherwise its row
    /// simply shows in the list.
    private func create(_ link: AtelierLink, in project: String, kind: SessionKind, account: String?,
                        from origin: Origin, on connection: ComputerConnection, model: AppModel,
                        deadline: ContinuousClock.Instant) async {
        let name = connection.computer.name
        let title = kind == .claude ? "Can't start the session" : "Can't start the terminal"
        guard connection.projects.contains(where: { $0.id == project }) else {
            alert = Alert(title: title, message: "That project isn't on \(name) any more.")
            return
        }
        var named: String?
        if kind == .claude, let account {
            // The accounts come with `usage`, after the state: they are waited for within the same time.
            if connection.accounts.isEmpty {
                _ = await waitForAccounts(on: connection, until: deadline)
                guard !Task.isCancelled, model.selectedConnection === connection else { return }
            }
            // Another account than the one asked for would start the session elsewhere: refused, not replaced.
            guard let listed = connection.accounts.first(where: { $0.id == account }) else {
                alert = Alert(title: title, message: "That account isn't set up on \(name).")
                return
            }
            // The default account is what Atelier uses anyway: only another one is named.
            named = listed.isDefault ? nil : listed.id
        }
        // The accounts' wait may have let the lock come back.
        guard await waitUntilUnlocked(), model.selectedConnection === connection else { return }
        starting = link
        startingOrigin = origin
        // A newer link may be starting its own by the time this one's answer comes.
        defer {
            if starting == link {
                starting = nil
                startingOrigin = nil
            }
        }
        do {
            let id = try await connection.create(project: project, kind: kind, account: named)
            guard !Task.isCancelled else { return }
            // Moved on (another session, a sheet, an alert…): nothing is dismissed or pushed over where they went. A
            // slow computer may answer long after the link took over, or after the same link again took over anew.
            guard stayedForLinkSession(from: startingOrigin ?? origin) else { return }
            openSession(id)
        } catch {
            guard !Task.isCancelled else { return }
            let message = switch error {
            case RequestError.host(_, let text) where !text.isEmpty: text
            case RequestError.host(_, _): "The computer couldn't start it."
            default: "Couldn't reach \(name)."
            }
            alert = Alert(title: title, message: message)
        }
    }
}

private extension AtelierLink {
    var computer: UUID? {
        switch self {
        case .open(let computer, _), .answer(let computer, _, _, _): computer
        case .needs(let computer), .new(let computer, _, _, _), .usage(let computer): computer
        }
    }
}
