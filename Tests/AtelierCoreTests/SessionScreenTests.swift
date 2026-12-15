import Foundation
import Testing
@testable import Atelier
@testable import AtelierCore

@MainActor
@Suite("The session on screen: its conversation, the live terminal in its place, and the way back")
struct SessionRouterTests {
    @Test("a session opens as its own screen; Open Terminal swaps its conversation for the live terminal in place")
    func paths() {
        let router = Router()
        router.openSession("s-refactor")
        #expect(router.sessionsPath == [.session("s-refactor")])
        #expect(!router.showsTerminal)
        router.openLiveTerminal()
        #expect(router.showsTerminal)
        // The stack doesn't grow: the system back arrow and the swipe leave the session.
        #expect(router.sessionsPath == [.session("s-refactor")])
        router.backToConversation()
        #expect(!router.showsTerminal)
        #expect(router.openSessionID == "s-refactor")
        // Back to the list, from the live terminal.
        router.openLiveTerminal()
        router.sessionsPath = []
        #expect(router.openSessionID == nil)
        #expect(!router.showsTerminal)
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
}

@MainActor
@Suite("The live terminal takes the conversation's place")
struct LiveTerminalChoiceTests {
    @Test("only a conversation is swapped for the live terminal")
    func onlyAConversationSwaps() {
        #expect(SessionRoute.conversation.showsLiveTerminal(chosen: true))
        #expect(!SessionRoute.conversation.showsLiveTerminal(chosen: false))
        #expect(!SessionRoute.pending.showsLiveTerminal(chosen: true))
        #expect(!SessionRoute.terminal(fit: true, notice: "n").showsLiveTerminal(chosen: true))
        #expect(!SessionRoute.terminal(fit: false, notice: nil).showsLiveTerminal(chosen: true))
    }

    @Test("leaving the session clears the router's choice, but the outgoing screen keeps what it showed")
    func leavingKeepsTheTerminalOnTheOutgoingScreen() {
        // While the session is open the screen follows the router.
        #expect(SessionRoute.chosenTerminal(was: false, routerChose: true, open: "s1", session: "s1"))
        #expect(!SessionRoute.chosenTerminal(was: true, routerChose: false, open: "s1", session: "s1"))
        // No session open (left from the terminal), or another one: it keeps its own.
        #expect(SessionRoute.chosenTerminal(was: true, routerChose: false, open: nil, session: "s1"))
        #expect(!SessionRoute.chosenTerminal(was: false, routerChose: true, open: "s2", session: "s1"))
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
                      hasEntries: Bool = false, waitingPrompts: Bool = false, online: Bool = true) -> ConversationState? {
        ConversationState.of(listed: listed, starting: starting, phase: phase, hasEntries: hasEntries,
                             waitingPrompts: waitingPrompts, online: online)
    }

    @Test("a prompt said before anything is written shows in the conversation, never under Nothing yet")
    func aPromptSaidBeforeAnythingIsWritten() {
        #expect(Self.state(phase: .live, waitingPrompts: true) == nil)
        #expect(Self.state(starting: true, phase: .live, waitingPrompts: true) == nil)
        #expect(Self.state(phase: .loading, waitingPrompts: true) == nil)
        #expect(Self.state(phase: .waiting, waitingPrompts: true, online: false) == nil)
        #expect(Self.state(phase: .failed("Too many conversations open."), waitingPrompts: true)
                == .failed("Too many conversations open."))
        #expect(Self.state(listed: false, phase: .live, waitingPrompts: true) == .ended)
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
