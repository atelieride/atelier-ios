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
/// file's diff on request. One per open sheet. The list is read again as the project's or the session's counts change
/// in `state` (at most once every few seconds: the computer answers 20 `changes` a minute), so the sheet follows the
/// work while it is open. A computer still reading a window that just opened is asked again until it has.
@MainActor
@Observable
public final class ChangesModel {
    public enum State: Equatable, Sendable {
        case loading
        /// The computer is still reading the project's changes (its window just opened, or Atelier just started):
        /// shown as loading, and asked again.
        case reading
        case loaded(ChangeList)
        /// The project's window is closed on the computer: its changes can't be read, which is not "no changes".
        case closedWindow
        /// The computer's Atelier predates the changes view.
        case needsUpdate
        case failed(String)
    }

    /// What Atelier answers `changes` for a project whose window is closed.
    static let closedWindowMessage = "Open this project's window on the computer to see its changes."
    /// What it answers (`busy`) while git hasn't read a window that just opened, after waiting a while for it.
    static let stillReadingMessage = "Atelier is still reading this project's changes."

    /// How long the model waits before it reads again by itself.
    public struct Timing: Sendable {
        /// The reads the sheet makes by itself (a count that changed) go at most this often: what changes meanwhile is
        /// read together, after it. The computer answers at most 20 `changes` a minute.
        public var followSpacing: Duration
        /// A read the computer refused as too many is tried once more after this.
        public var busyRetry: Duration
        /// While the computer still reads a window just opened, it is asked again this often, at most this many
        /// times.
        public var readingRetry: Duration
        public var readingTries: Int

        public init(followSpacing: Duration, busyRetry: Duration, readingRetry: Duration, readingTries: Int) {
            self.followSpacing = followSpacing
            self.busyRetry = busyRetry
            self.readingRetry = readingRetry
            self.readingTries = readingTries
        }

        public static let standard = Timing(followSpacing: .seconds(3), busyRetry: .seconds(3),
                                            readingRetry: .seconds(1), readingTries: 10)
    }

    public let project: String
    public let session: String
    public private(set) var state: State = .loading
    /// Starts on the session itself; the sheet doesn't keep the choice between openings.
    public var scope: ChangeScope
    @ObservationIgnored private weak var connection: ComputerConnection?
    /// How many reads have gone out: each read knows its number, so an older answer never replaces a newer one.
    @ObservationIgnored private var loads = 0
    @ObservationIgnored private let timing: Timing
    /// How many times `follow` has started waiting for a change (tests).
    @ObservationIgnored private(set) var followWaits = 0

    public init(connection: ComputerConnection, project: String, session: String, timing: Timing = .standard) {
        self.connection = connection
        self.project = project
        self.session = session
        self.timing = timing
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

    /// The files the chosen scope lists, by repository: the sheet's sections, the repositories in the order their first
    /// file comes.
    public var groups: [ChangeGroup] {
        guard case .loaded(let list) = state, let connection else { return [] }
        let live = Set(connection.sessions.filter(\.claude).map(\.id))
        let files = ChangeScopes.files(list, scope: scope, layout: connection.layouts[project], liveSessions: live)
        return ChangeGroup.of(files, in: list)
    }

    /// The files the chosen scope lists, in the order the sheet shows them (one section after the other), which is
    /// the order previous and next go through: with several repositories the computer's order differs (its hand edits
    /// come after every repository's authored files).
    public var files: [ChangedFile] { groups.flatMap(\.files) }

    /// Reads the list. A list on screen stays while it is read again, and through a failure that says nothing about
    /// the changes themselves (a dropped link); a closed window or an older computer replaces it. Reads can overlap
    /// (opening, a pull, a count that changed): only the latest one's answer is kept. Returns why the read failed
    /// when it left a list on screen as it was, which nothing on screen says; nil otherwise.
    @discardableResult
    public func load() async -> String? {
        await read().failure
    }

    /// What a read came to: why it failed when it left a list on screen (`load`'s answer), and whether the computer
    /// refused it as one too many.
    private struct Read {
        var failure: String?
        var busy = false
    }

    /// `load`, saying also whether the computer refused the read as one too many (`follow` tries once more). While
    /// the computer still reads a window that just opened, the list on screen stays, or the sheet says it is reading
    /// (never an empty list), and the computer is asked again a little later, a few times at most.
    private func read() async -> Read {
        guard let connection else { return Read() }
        loads += 1
        let mine = loads
        if connection.predatesChanges {
            state = .needsUpdate
            return Read()
        }
        if case .loaded = state {} else { state = .loading }
        var tries = 0
        while true {
            let outcome: State
            var busy = false
            do {
                outcome = .loaded(try await connection.changes(in: project))
            } catch let error as RequestError {
                if Self.stillReading(error), tries < timing.readingTries {
                    // A later read went out meanwhile: it asks for itself.
                    guard mine == loads else { return Read() }
                    tries += 1
                    if case .loaded = state {} else { state = .reading }
                    try? await Task.sleep(for: timing.readingRetry)
                    guard !Task.isCancelled, mine == loads else { return Read() }
                    continue
                }
                busy = Self.tooMany(error)
                outcome = Self.refusal(error, predates: connection.predatesChanges) ?? .failed(Self.describe(error))
            } catch {
                outcome = .failed("The changes couldn't be read.")
            }
            // A later read went out meanwhile: its answer is the one that counts.
            guard mine == loads else { return Read() }
            if case .failed(let message) = outcome, case .loaded = state { return Read(failure: message, busy: busy) }
            state = outcome
            return Read(busy: busy)
        }
    }

    /// One file's diff, by the key the list gave it. While the computer still reads a window that just opened, it is
    /// asked again a little later (a few times at most): the file isn't "no longer changed" then.
    public func diff(_ key: String) async -> FileDiffState {
        guard let connection else { return .failed("The computer isn't connected.") }
        var tries = 0
        while true {
            do {
                return .loaded(try await connection.diff(in: project, key: key))
            } catch let error as RequestError {
                if Self.stillReading(error), tries < timing.readingTries, !Task.isCancelled {
                    tries += 1
                    try? await Task.sleep(for: timing.readingRetry)
                    if Task.isCancelled { return .failed(Self.describe(error)) }
                    continue
                }
                if case .host(.notFound, _) = error { return .noLongerChanged }
                if case .host(.invalid, let message) = error, message == Self.closedWindowMessage {
                    return .closedWindow
                }
                return .failed(Self.describe(error))
            } catch {
                return .failed("The file couldn't be read.")
            }
        }
    }

    /// Keeps the list current: reads it again as the project's or the session's counts change, until the task is
    /// cancelled (which returns at once, without another read). Run it beside `load()` for as long as the sheet is
    /// open. Sessions at work change the counts at every edit: these reads go at most once per `followSpacing`, what
    /// changed meanwhile read together after it, so the last change is always read and the computer's budget of 20
    /// `changes` a minute is never spent by them alone. One the computer refuses as too many is tried once more after
    /// `busyRetry`.
    public func follow() async {
        var seen = counts()
        var lastRead: ContinuousClock.Instant?
        while !Task.isCancelled {
            await nextChange(from: seen)
            if Task.isCancelled { return }
            guard counts() != seen else { continue }
            if let lastRead {
                let due = lastRead.advanced(by: timing.followSpacing)
                if ContinuousClock.now < due { try? await Task.sleep(until: due, clock: .continuous) }
                if Task.isCancelled { return }
            }
            seen = counts()
            lastRead = .now
            guard await read().busy else { continue }
            try? await Task.sleep(for: timing.busyRetry)
            if Task.isCancelled { return }
            seen = counts()
            lastRead = .now
            await read()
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
        followWaits += 1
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

    /// The computer hasn't read a window that just opened yet: asked again, shown as loading.
    private static func stillReading(_ error: RequestError) -> Bool {
        guard case .host(.busy, let message) = error else { return false }
        return message == stillReadingMessage
    }

    /// The computer refused a read as one too many (past its budget).
    private static func tooMany(_ error: RequestError) -> Bool {
        guard case .host(.busy, _) = error else { return false }
        return !stillReading(error)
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
