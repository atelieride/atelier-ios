import Foundation

/// The kind of state the dot on the computer's icon shows: green online, amber on the way (or waiting on the
/// computer), rose a problem only the user can solve, grey paused.
public enum ConnectionTone: Sendable {
    case online, busy, problem, paused
}

/// A connection's state as the sessions list shows it: its dot's tone, its words, and whether the dot breathes (the
/// app is trying right now).
public struct ConnectionLook: Equatable, Sendable {
    public var tone: ConnectionTone
    public var words: String
    public var breathing: Bool

    public init(tone: ConnectionTone, words: String, breathing: Bool) {
        self.tone = tone
        self.words = words
        self.breathing = breathing
    }

    /// How long a reconnect's ordinary moment (connecting, back from the background) lasts before its words show.
    public static let wordsDelay: TimeInterval = 1.5

    /// Whether the state's words show under the computer's name, `since` the status last changed: never online; at
    /// once when something is wrong or slow (retrying, the computer away, stopped); for the moment of a reconnect only
    /// once it lasts, so the list doesn't move down and back on every return to the app.
    public static func showsWords(_ status: ComputerConnection.Status, since: Date, now: Date) -> Bool {
        switch status {
        case .online: false
        case .idle, .connecting, .paused: now.timeIntervalSince(since) >= wordsDelay
        case .retrying, .waitingForComputer, .stopped: true
        }
    }

    public static func of(_ status: ComputerConnection.Status, now: Date) -> ConnectionLook {
        switch status {
        case .online:
            return ConnectionLook(tone: .online, words: "Online", breathing: false)
        case .idle, .connecting:
            return ConnectionLook(tone: .busy, words: "Connecting…", breathing: true)
        case .waitingForComputer:
            return ConnectionLook(tone: .busy, words: "Computer offline · waiting", breathing: true)
        case .retrying(let at):
            let seconds = max(Int(at.timeIntervalSince(now).rounded(.up)), 0)
            // The countdown waits for the next attempt: only the attempt itself is trying.
            return ConnectionLook(tone: .busy, words: seconds > 0 ? "Reconnecting in \(seconds) s" : "Reconnecting…",
                                  breathing: seconds == 0)
        case .paused:
            return ConnectionLook(tone: .paused, words: "Paused", breathing: false)
        case .stopped(.removed):
            return ConnectionLook(tone: .problem, words: "No longer paired", breathing: false)
        case .stopped(.identityChanged):
            return ConnectionLook(tone: .problem, words: "Identity changed", breathing: false)
        case .stopped(.remoteAccessOff):
            // Nothing is tried until it is turned back on there: amber, still.
            return ConnectionLook(tone: .busy, words: "Remote access off", breathing: false)
        }
    }
}

/// One of an account's usage windows as a bar shows it: its short label ("5h"), its spoken name and its numbers.
public struct LiveUsage: Equatable, Sendable {
    public var label: String
    public var spoken: String
    public var window: Account.Window

    public init(label: String, spoken: String, window: Account.Window) {
        self.label = label
        self.spoken = spoken
        self.window = window
    }
}

extension Account {
    /// The windows whose reset is still ahead, 5 hours first: one bar each.
    public func liveWindows(now: Double) -> [LiveUsage] {
        var list: [LiveUsage] = []
        if let w = fiveHour, w.resetsAt > now { list.append(LiveUsage(label: "5h", spoken: "5 hours", window: w)) }
        if let w = sevenDay, w.resetsAt > now { list.append(LiveUsage(label: "7d", spoken: "7 days", window: w)) }
        return list
    }
}
