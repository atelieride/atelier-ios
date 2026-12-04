import Foundation
import Observation

/// One file's diff as the Changes sheet shows it.
public enum FileDiffState: Equatable, Sendable {
    case loaded(FileDiff)
    /// The file was committed or reverted since the list was read (the computer answered `not-found`).
    case noLongerChanged
    /// The project's window closed meanwhile.
    case closedWindow
    case failed(String)
}

/// What the Changes sheet of one session shows: a project's changed files, the scope they are narrowed to, and each
/// file's diff on request. One per open sheet. The list is read again whenever the project's or the session's counts
/// change in `state`, so the sheet follows the work while it is open.
@MainActor
@Observable
public final class ChangesModel {
    public enum State: Equatable, Sendable {
        case loading
        case loaded(ChangeList)
        /// The project's window is closed on the computer: its changes can't be read, which is not "no changes".
        case closedWindow
        /// The computer's Atelier predates the changes view.
        case needsUpdate
        case failed(String)
    }

    /// What Atelier answers `changes` for a project whose window is closed.
    static let closedWindowMessage = "Open this project's window on the computer to see its changes."

    public let project: String
    public let session: String
    public private(set) var state: State = .loading
    /// Starts on the session itself; the sheet doesn't keep the choice between openings.
    public var scope: ChangeScope
    @ObservationIgnored private weak var connection: ComputerConnection?
    /// How many reads have gone out: each read knows its number, so an older answer never replaces a newer one.
    @ObservationIgnored private var loads = 0

    public init(connection: ComputerConnection, project: String, session: String) {
        self.connection = connection
        self.project = project
        self.session = session
        scope = .session(session)
    }

    /// The scopes this session offers on this computer.
    public var choices: [ScopeChoice] {
        guard let connection, let session = connection.sessions.first(where: { $0.id == session }) else {
            return [ScopeChoice(scope: .session(session), title: ChangeScopes.sessionTitle),
                    ScopeChoice(scope: .project, title: ChangeScopes.projectTitle)]
        }
        return ChangeScopes.offered(session: session, layout: connection.layouts[project], features: connection.features)
    }

    /// The files the chosen scope lists.
    public var files: [ChangedFile] {
        guard case .loaded(let list) = state, let connection else { return [] }
        let live = Set(connection.sessions.filter(\.claude).map(\.id))
        return ChangeScopes.files(list, scope: scope, layout: connection.layouts[project], liveSessions: live)
    }

    /// Reads the list. A list on screen stays while it is read again, and through a failure that says nothing about
    /// the changes themselves (a dropped link); a closed window or an older computer replaces it. Reads can overlap
    /// (opening, a pull, a count that changed): only the latest one's answer is kept. Returns why the read failed
    /// when it left a list on screen as it was, which nothing on screen says; nil otherwise.
    @discardableResult
    public func load() async -> String? {
        guard let connection else { return nil }
        loads += 1
        let mine = loads
        if connection.predatesChanges {
            state = .needsUpdate
            return nil
        }
        if case .loaded = state {} else { state = .loading }
        let outcome: State
        do {
            outcome = .loaded(try await connection.changes(in: project))
        } catch let error as RequestError {
            outcome = Self.refusal(error, predates: connection.predatesChanges) ?? .failed(Self.describe(error))
        } catch {
            outcome = .failed("The changes couldn't be read.")
        }
        // A later read went out meanwhile: its answer is the one that counts.
        guard mine == loads else { return nil }
        if case .failed(let message) = outcome, case .loaded = state { return message }
        state = outcome
        return nil
    }

    /// One file's diff, by the key the list gave it.
    public func diff(_ key: String) async -> FileDiffState {
        guard let connection else { return .failed("The computer isn't connected.") }
        do {
            return .loaded(try await connection.diff(in: project, key: key))
        } catch let error as RequestError {
            if case .host(.notFound, _) = error { return .noLongerChanged }
            if case .host(.invalid, let message) = error, message == Self.closedWindowMessage { return .closedWindow }
            return .failed(Self.describe(error))
        } catch {
            return .failed("The file couldn't be read.")
        }
    }

    /// Keeps the list current: reads it again each time the project's or the session's counts change, until the task
    /// is cancelled (which returns at once, without another read). Run it beside `load()` for as long as the sheet is
    /// open.
    public func follow() async {
        var seen = counts()
        while !Task.isCancelled {
            await nextChange(from: seen)
            if Task.isCancelled { return }
            let now = counts()
            guard now != seen else { continue }
            seen = now
            await load()
        }
    }

    private struct Counts: Equatable {
        var project: ChangeCounts?
        var session: ChangeCounts?
    }

    private func counts() -> Counts {
        Counts(project: connection?.projects.first { $0.id == project }?.changes,
               session: connection?.sessions.first { $0.id == session }?.changes)
    }

    /// Returns when anything `counts()` reads changes, when the counts already differ from `seen` (a change that landed
    /// while the list was being read: the tracking is registered before they are compared, so none slips between), or
    /// when the task is cancelled.
    private func nextChange(from seen: Counts) async {
        let gate = Wakeup()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.install(continuation)
                withObservationTracking {
                    if counts() != seen { gate.fire() }
                } onChange: {
                    gate.fire()
                }
            }
        } onCancel: {
            gate.fire()
        }
    }

    /// Resumes a waiting continuation exactly once, whichever of the change, the cancellation or an early firing comes
    /// first, in whichever order they come.
    private final class Wakeup: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Never>?
        private var fired = false

        func install(_ continuation: CheckedContinuation<Void, Never>) {
            lock.lock()
            if fired {
                lock.unlock()
                continuation.resume()
            } else {
                self.continuation = continuation
                lock.unlock()
            }
        }

        func fire() {
            lock.lock()
            fired = true
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume()
        }
    }

    /// What a refused `changes` means for the sheet, when it means something other than a failure.
    private static func refusal(_ error: RequestError, predates: Bool) -> State? {
        guard case .host(let code, let message) = error else { return nil }
        if code == .invalid, message == closedWindowMessage { return .closedWindow }
        if error.needsNewerHost || (code == .invalid && predates) { return .needsUpdate }
        return nil
    }

    private static func describe(_ error: RequestError) -> String {
        switch error {
        case .host(_, let message) where !message.isEmpty: message
        case .notConnected, .connectionLost: "The computer isn't connected."
        case .timedOut: "The computer didn't answer in time."
        default: "The changes couldn't be read."
        }
    }
}
