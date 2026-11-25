import Foundation
import Testing
@testable import Atelier
@testable import AtelierCore

@MainActor
@Suite("The session on screen: its conversation, the live terminal over it, and the way back")
struct SessionRouterTests {
    @Test("a session opens as its own screen; Open Terminal pushes the live terminal over it")
    func paths() {
        let router = Router()
        router.openSession("s-refactor")
        #expect(router.sessionsPath == [.session("s-refactor")])
        #expect(!router.showsTerminal)
        router.openLiveTerminal()
        #expect(router.showsTerminal)
        #expect(router.sessionsPath == [.session("s-refactor"), .terminal("s-refactor")])
        // Back from the terminal: the session's screen again.
        router.sessionsPath = [.session("s-refactor")]
        #expect(router.openSessionID == "s-refactor")
        #expect(!router.showsTerminal)
        // Back to the list.
        router.sessionsPath = []
        #expect(router.openSessionID == nil)
    }

    @Test("Open Terminal needs a session on screen")
    func liveTerminalNeedsASession() {
        let router = Router()
        router.openLiveTerminal()
        #expect(!router.showsTerminal)
        #expect(router.sessionsPath.isEmpty)
    }

    @Test("another session, or none, takes the live terminal away; the same one again keeps it")
    func anotherSessionResetsTheTerminal() {
        let router = Router()
        router.openSession("s-refactor")
        router.openLiveTerminal()
        router.openSession("s-refactor")
        #expect(router.showsTerminal)
        router.openSession("s-polish")
        #expect(!router.showsTerminal)
        #expect(router.sessionsPath == [.session("s-polish")])
        router.openLiveTerminal()
        router.openSessionID = nil
        #expect(!router.showsTerminal)
    }

    @Test("the conversation kept under the live terminal closes when the session is left from there")
    func coveredConversationClosesWhenLeft() {
        let router = Router()
        var closed: [String] = []
        router.openSession("s-refactor")
        router.openLiveTerminal()
        router.coveredConversation = (session: "s-refactor", close: { closed.append("s-refactor") })
        // Back to the conversation: it is still shown, so nothing closes.
        router.sessionsPath = [.session("s-refactor")]
        #expect(closed.isEmpty)
        // Straight from the terminal to another session.
        router.openLiveTerminal()
        router.openSession("s-polish")
        #expect(closed == ["s-refactor"])
        #expect(router.coveredConversation == nil)
        // From the terminal to the list.
        router.openLiveTerminal()
        router.coveredConversation = (session: "s-polish", close: { closed.append("s-polish") })
        router.sessionsPath = []
        #expect(closed == ["s-refactor", "s-polish"])
    }
}

@MainActor
@Suite("What a session's screen shows")
struct SessionRouteTests {
    static func session(claude: Bool = true) -> Session {
        Session(id: "s1", project: "p1", title: "One", claude: claude, state: .idle, createdAt: 0)
    }

    @Test("a plain terminal opens its terminal, not fitted, whatever the computer knows")
    func plainTerminal() {
        for support in [ComputerConnection.ConversationSupport.unknown, .supported, .unsupported] {
            #expect(SessionRoute.pick(session: Self.session(claude: false), support: support, phase: nil,
                                      waitedOut: false) == .terminal(fit: false, notice: nil))
        }
    }

    @Test("a Claude session opens its conversation while the computer may show it")
    func claudeSession() {
        let phases: [ConversationStream.Phase?] = [nil, .waiting, .loading, .live, .failed("Too many conversations open.")]
        for phase in phases {
            for support in [ComputerConnection.ConversationSupport.unknown, .supported] {
                #expect(SessionRoute.pick(session: Self.session(), support: support, phase: phase, waitedOut: true)
                        == .conversation, "\(String(describing: phase)), \(support)")
            }
        }
    }

    @Test("an Atelier older than conversations: the terminal, not fitted, with the notice")
    func olderAtelier() {
        let older = SessionRoute.terminal(fit: false, notice: ConversationScreen.olderAtelier)
        #expect(SessionRoute.pick(session: Self.session(), support: .unsupported, phase: nil, waitedOut: false)
                == older)
        #expect(SessionRoute.pick(session: Self.session(), support: .unknown, phase: .unsupported, waitedOut: false)
                == older)
        #expect(ConversationScreen.olderAtelier == "The conversation needs a newer Atelier on the computer.")
    }

    @Test("a conversation the computer can't show: its terminal, fitted, with the computer's words")
    func terminalWithItsLine() {
        let line = "The conversation can't be read. Open the terminal."
        #expect(SessionRoute.pick(session: Self.session(), support: .supported, phase: .terminal(line),
                                  waitedOut: false) == .terminal(fit: true, notice: line))
    }

    @Test("a session not listed yet waits a moment, then opens its terminal, fitted on a computer that follows")
    func notListedYet() {
        #expect(SessionRoute.pick(session: nil, support: .supported, phase: nil, waitedOut: false) == .pending)
        // It may be a Claude session the Mac window shows: a computer that knows `fit` keeps its size for it (and
        // ignores `fit` for a plain terminal).
        #expect(SessionRoute.pick(session: nil, support: .supported, phase: nil, waitedOut: true)
                == .terminal(fit: true, notice: nil))
        for support in [ComputerConnection.ConversationSupport.unknown, .unsupported] {
            #expect(SessionRoute.pick(session: nil, support: support, phase: nil, waitedOut: true)
                    == .terminal(fit: false, notice: nil))
        }
        #expect(SessionScreen.listingWait == .seconds(3))
    }

    @Test("under the live terminal only a conversation keeps its screen: one view at a time draws the terminal")
    func drawsUnderTheLiveTerminal() {
        #expect(SessionRoute.conversation.draws(covered: true))
        #expect(!SessionRoute.terminal(fit: true, notice: "The conversation can't be read. Open the terminal.")
            .draws(covered: true))
        #expect(!SessionRoute.terminal(fit: false, notice: nil).draws(covered: true))
        #expect(SessionRoute.terminal(fit: false, notice: nil).draws(covered: false))
        #expect(SessionRoute.pending.draws(covered: false))
    }

    @Test("a session no longer reported as Claude's opens its terminal")
    func noLongerClaude() {
        #expect(SessionRoute.pick(session: Self.session(claude: false), support: .supported, phase: .live,
                                  waitedOut: false) == .terminal(fit: false, notice: nil))
    }
}

@MainActor
@Suite("What the conversation screen shows while there is no conversation to show")
struct ConversationStateTests {
    static func state(listed: Bool = true, starting: Bool = false, phase: ConversationStream.Phase,
                      hasEntries: Bool = false, online: Bool = true) -> ConversationState? {
        ConversationState.of(listed: listed, starting: starting, phase: phase, hasEntries: hasEntries, online: online)
    }

    @Test("waiting for the computer, then opening")
    func waitingAndOpening() {
        #expect(Self.state(phase: .waiting, online: false) == .waiting)
        #expect(Self.state(phase: .waiting) == .opening)
        #expect(Self.state(phase: .loading) == .opening)
    }

    @Test("what was shown stays shown while it is asked for again")
    func entriesStayAcrossAReconnect() {
        #expect(Self.state(phase: .waiting, hasEntries: true, online: false) == nil)
        #expect(Self.state(phase: .loading, hasEntries: true) == nil)
        #expect(Self.state(phase: .live, hasEntries: true) == nil)
    }

    @Test("a refusal or no answer says so, with its words")
    func failed() {
        #expect(Self.state(phase: .failed("Too many conversations open.")) == .failed("Too many conversations open."))
        #expect(Self.state(phase: .failed("Too many conversations open."), hasEntries: true)
                == .failed("Too many conversations open."))
    }

    @Test("nothing in it yet: Claude is starting, or nothing was said")
    func nothingYet() {
        #expect(Self.state(starting: true, phase: .live) == .starting)
        #expect(Self.state(phase: .live) == .empty)
    }

    @Test("a session the computer no longer lists has ended")
    func ended() {
        #expect(Self.state(listed: false, phase: .live, hasEntries: true) == .ended)
        #expect(Self.state(listed: false, phase: .waiting, online: false) == .ended)
    }

    @Test("the terminal stands in for the screens the conversation can't show")
    func terminalPhases() {
        #expect(Self.state(phase: .unsupported) == nil)
        #expect(Self.state(phase: .terminal("This is not a Claude session.")) == nil)
    }
}
