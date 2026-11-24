import AtelierCore
import Foundation
import Testing

/// The connection's state as the sessions list shows it: a tone for the dot on the computer's icon, and its words.
@Suite("Connection look")
struct ConnectionLookTests {
    private let now = Date(timeIntervalSince1970: 1_795_420_800)

    @Test("online: green, \"Online\", still")
    func online() {
        #expect(ConnectionLook.of(.online, now: now) == ConnectionLook(tone: .online, words: "Online", breathing: false))
    }

    @Test("on the way: amber and breathing, with what is going on")
    func busy() {
        #expect(ConnectionLook.of(.connecting, now: now) == ConnectionLook(tone: .busy, words: "Connecting…", breathing: true))
        #expect(ConnectionLook.of(.idle, now: now).words == "Connecting…")
        // Counting down to the next attempt is waiting, not trying: the dot rests until the attempt starts.
        #expect(ConnectionLook.of(.retrying(at: now.addingTimeInterval(2.2)), now: now)
            == ConnectionLook(tone: .busy, words: "Reconnecting in 3 s", breathing: false))
        #expect(ConnectionLook.of(.retrying(at: now), now: now)
            == ConnectionLook(tone: .busy, words: "Reconnecting…", breathing: true))
        #expect(ConnectionLook.of(.waitingForComputer, now: now)
            == ConnectionLook(tone: .busy, words: "Computer offline · waiting", breathing: true))
        #expect(ConnectionLook.of(.stopped(.remoteAccessOff), now: now)
            == ConnectionLook(tone: .busy, words: "Remote access off", breathing: false))
    }

    @Test("a problem that needs the user: rose; paused: grey")
    func problemAndPaused() {
        #expect(ConnectionLook.of(.stopped(.removed), now: now) == ConnectionLook(tone: .problem, words: "No longer paired", breathing: false))
        #expect(ConnectionLook.of(.stopped(.identityChanged), now: now).tone == .problem)
        #expect(ConnectionLook.of(.stopped(.identityChanged), now: now).words == "Identity changed")
        #expect(ConnectionLook.of(.paused, now: now) == ConnectionLook(tone: .paused, words: "Paused", breathing: false))
    }
}

/// When the state's words show under the computer's name: never online; at once for what needs saying; for the
/// moment of a reconnect (back from the background, a launch) only once it lasts, so the list doesn't jump each time.
@Suite("Connection words")
struct ConnectionWordsTests {
    private let since = Date(timeIntervalSince1970: 1_795_420_800)

    @Test("online: never")
    func online() {
        #expect(!ConnectionLook.showsWords(.online, since: since, now: since.addingTimeInterval(60)))
    }

    @Test("connecting, idle or paused: only after a moment")
    func brief() {
        for status: ComputerConnection.Status in [.connecting, .idle, .paused] {
            #expect(!ConnectionLook.showsWords(status, since: since, now: since.addingTimeInterval(0.9)))
            #expect(ConnectionLook.showsWords(status, since: since, now: since.addingTimeInterval(ConnectionLook.wordsDelay)))
        }
    }

    @Test("retrying, waiting for the computer, stopped: at once")
    func atOnce() {
        for status: ComputerConnection.Status in [.retrying(at: since.addingTimeInterval(3)), .waitingForComputer,
                                                  .stopped(.removed), .stopped(.remoteAccessOff)] {
            #expect(ConnectionLook.showsWords(status, since: since, now: since))
        }
    }
}

/// The usage bars under the computer's name: one per window whose reset is still ahead.
@Suite("Usage bars")
struct UsageBarsTests {
    private let now = 1_795_420_800_000.0

    @Test("both windows live: 5h then 7d; an expired one is left out; none: no bars")
    func liveWindows() {
        let five = Account.Window(pct: 34, resetsAt: now + 3_600_000)
        let seven = Account.Window(pct: 12, resetsAt: now + 86_400_000)
        let both = Account(id: "a", name: "Personal", fiveHour: five, sevenDay: seven)
        #expect(both.liveWindows(now: now) == [LiveUsage(label: "5h", spoken: "5 hours", window: five),
                                                LiveUsage(label: "7d", spoken: "7 days", window: seven)])
        let expired = Account(id: "a", name: "Personal", fiveHour: Account.Window(pct: 90, resetsAt: now - 1), sevenDay: seven)
        #expect(expired.liveWindows(now: now).map(\.label) == ["7d"])
        #expect(Account(id: "a", name: "Personal").liveWindows(now: now).isEmpty)
    }
}
