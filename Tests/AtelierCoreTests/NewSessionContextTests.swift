import Foundation
import Testing
@testable import AtelierCore

@Suite("The choices behind a quick new session")
struct NewSessionContextTests {
    static let now = 1_800_000_000_000.0

    static func context(_ world: FakeWorld = FakeWorld(now: now)) -> NewSessionContext {
        NewSessionContext(projects: world.projects, layouts: world.layouts, sessions: world.sessions,
                          accounts: world.accounts)
    }

    static func ref(_ project: String, _ place: String? = nil) -> PlaceRef {
        PlaceRef(project: project, place: place)
    }

    // MARK: resolving places

    @Test("a nil place becomes the workspace in front; an unknown project or place is nothing")
    func resolving() {
        let context = Self.context()
        #expect(context.resolved(Self.ref("p-aurora")) == Self.ref("p-aurora", "w-sidebar"))
        #expect(context.resolved(Self.ref("p-aurora", "w-main")) == Self.ref("p-aurora", "w-main"))
        #expect(context.resolved(Self.ref("p-relay")) == Self.ref("p-relay"))
        #expect(context.resolved(Self.ref("p-design")) == Self.ref("p-design"))
        #expect(context.resolved(Self.ref("p-aurora", "w-gone")) == nil)
        #expect(context.resolved(Self.ref("p-relay", "w-main")) == nil)
        #expect(context.resolved(Self.ref("p-unknown")) == nil)
    }

    @Test("an activity hidden by Atelier's switch becomes its workspace")
    func hiddenActivity() {
        let world = FakeWorld(now: Self.now)
        var layouts = world.layouts
        layouts["p-aurora"]?.workspaces?.activities = false
        let context = NewSessionContext(projects: world.projects, layouts: layouts, sessions: world.sessions,
                                        accounts: world.accounts)
        #expect(context.resolved(Self.ref("p-aurora", "a-review")) == Self.ref("p-aurora", "w-sidebar"))
        #expect(Self.context().resolved(Self.ref("p-aurora", "a-review")) == Self.ref("p-aurora", "a-review"))
    }

    @Test("a session's home is the place the sidebar shows it in")
    func homes() {
        let context = Self.context()
        #expect(context.home(ofSession: "s-refactor") == Self.ref("p-aurora", "w-sidebar"))
        #expect(context.home(ofSession: "s-tests") == Self.ref("p-aurora", "a-review"))
        #expect(context.home(ofSession: "s-limits") == Self.ref("p-relay"))
        #expect(context.home(ofSession: "nobody") == nil)
    }

    @Test("a session whose place is gone is at the place in front")
    func homeOfAGonePlace() {
        let world = FakeWorld(now: Self.now)
        var layouts = world.layouts
        layouts["p-aurora"]?.workspaces?.members["s-docs"] = "w-removed"
        let context = NewSessionContext(projects: world.projects, layouts: layouts, sessions: world.sessions,
                                        accounts: world.accounts)
        #expect(context.home(ofSession: "s-docs") == Self.ref("p-aurora", "w-sidebar"))
    }

    // MARK: the place

    @Test("with nothing remembered, the first open window and its workspace in front")
    func inFront() {
        let suggestion = Self.context().suggestedPlace(given: nil, memory: [])
        #expect(suggestion == .init(ref: Self.ref("p-aurora", "w-sidebar"), reason: .inFront))
    }

    @Test("the last place used wins when it still exists and its window is open")
    func lastUsed() {
        let context = Self.context()
        #expect(context.suggestedPlace(given: nil, memory: [Self.ref("p-relay")])
            == .init(ref: Self.ref("p-relay"), reason: .lastUsed))
        // A nil place in the memory means the workspace in front.
        #expect(context.suggestedPlace(given: nil, memory: [Self.ref("p-aurora")])
            == .init(ref: Self.ref("p-aurora", "w-sidebar"), reason: .lastUsed))
    }

    @Test("a remembered place that is closed or gone falls back silently")
    func staleMemory() {
        let suggestion = Self.context().suggestedPlace(
            given: nil, memory: [Self.ref("p-design"), Self.ref("p-aurora", "w-gone"), Self.ref("p-unknown")])
        #expect(suggestion == .init(ref: Self.ref("p-aurora", "w-sidebar"), reason: .inFront))
    }

    @Test("a later memory entry is used when the first one is stale")
    func laterMemory() {
        let suggestion = Self.context().suggestedPlace(
            given: nil, memory: [Self.ref("p-design"), Self.ref("p-mobile")])
        #expect(suggestion == .init(ref: Self.ref("p-mobile"), reason: .lastUsed))
    }

    @Test("a given place wins over the memory, even a closed window")
    func given() {
        let context = Self.context()
        #expect(context.suggestedPlace(given: Self.ref("p-aurora"), memory: [Self.ref("p-relay")])
            == .init(ref: Self.ref("p-aurora", "w-sidebar"), reason: .given))
        #expect(context.suggestedPlace(given: Self.ref("p-design"), memory: [])
            == .init(ref: Self.ref("p-design"), reason: .given))
    }

    @Test("a given place that doesn't exist is ignored")
    func givenGone() {
        let suggestion = Self.context().suggestedPlace(given: Self.ref("p-aurora", "w-gone"),
                                                       memory: [Self.ref("p-relay")])
        #expect(suggestion == .init(ref: Self.ref("p-relay"), reason: .lastUsed))
    }

    @Test("a first open window without workspaces says nothing about a workspace")
    func noWorkspaces() {
        let projects = [Project(id: "p1", name: "one", color: 1, open: true)]
        let context = NewSessionContext(projects: projects, layouts: [:], sessions: [], accounts: [])
        #expect(context.suggestedPlace(given: nil, memory: []) == .init(ref: Self.ref("p1"), reason: .none))
    }

    @Test("no open window and nothing given: no place")
    func nothingOpen() {
        let projects = [Project(id: "p1", name: "one", color: 1, open: false)]
        let context = NewSessionContext(projects: projects, layouts: [:], sessions: [], accounts: [])
        #expect(context.suggestedPlace(given: nil, memory: [Self.ref("p1")]) == nil)
    }

    // MARK: the account

    @Test("sessions that all use one other account make it the choice")
    func sharedHere() {
        let suggestion = Self.context().suggestedAccount(for: Self.ref("p-aurora", "w-sidebar"))
        #expect(suggestion?.account.id == "a-work")
        #expect(suggestion?.reason == .sharedHere)
    }

    @Test("a place with other sessions, or none, gets the default account")
    func defaultAccount() {
        let context = Self.context()
        for ref in [Self.ref("p-aurora", "w-main"), Self.ref("p-relay"), Self.ref("p-mobile"),
                    Self.ref("p-aurora", "w-docs")] {
            let suggestion = context.suggestedAccount(for: ref)
            #expect(suggestion?.account.id == "a-me", "\(ref)")
            #expect(suggestion?.reason == .defaultAccount, "\(ref)")
        }
    }

    @Test("terminals don't count, a missing account is the default, a tie goes to the latest, a nil place is in front")
    func accountRules() {
        let world = FakeWorld(now: Self.now)
        // w-main: a Claude session on Work and an older one with no account (the default): a tie, the newer wins.
        var sessions = world.sessions
        sessions.append(Session(id: "s-extra", project: "p-aurora", title: "extra", claude: true, state: .idle,
                                createdAt: Self.now, section: .idle, account: "a-work"))
        var layouts = world.layouts
        layouts["p-aurora"]?.workspaces?.members["s-extra"] = "w-main"
        let context = NewSessionContext(projects: world.projects, layouts: layouts, sessions: sessions,
                                        accounts: world.accounts)
        #expect(context.suggestedAccount(for: Self.ref("p-aurora", "w-main"))?.account.id == "a-work")
        #expect(context.suggestedAccount(for: Self.ref("p-aurora"))?.account.id == "a-work")

        // Only terminals and Work sessions: the terminal's missing account doesn't make it mixed.
        layouts["p-aurora"]?.workspaces?.members["s-polish"] = "w-docs"
        layouts["p-aurora"]?.workspaces?.members["s-dev"] = "w-sidebar"
        let withTerminal = NewSessionContext(projects: world.projects, layouts: layouts, sessions: sessions,
                                             accounts: world.accounts)
        #expect(withTerminal.suggestedAccount(for: Self.ref("p-aurora", "w-sidebar"))?.account.id == "a-work")
    }

    @Test("only the place's own window's sessions count: another window's, all on one account, don't")
    func otherWindowsDontCount() {
        let projects = [Project(id: "p1", name: "one", color: 1, open: true),
                        Project(id: "p2", name: "two", color: 2, open: true),
                        Project(id: "p3", name: "three", color: 3, open: true)]
        let sessions = [Session(id: "s1", project: "p1", title: "one", claude: true, state: .idle,
                                createdAt: Self.now, section: .idle, account: "a-work")]
        // p3 has workspaces: a session its layout doesn't list would be in its workspace in front.
        let layouts = ["p3": Layout(workspaces: Layout.Workspaces(
            active: "w3", activities: false, places: [Layout.Place(id: "w3", name: "Three", color: 3, open: true)]))]
        let context = NewSessionContext(projects: projects, layouts: layouts, sessions: sessions,
                                        accounts: Self.accounts(10, 10))
        #expect(context.suggestedAccount(for: Self.ref("p1"))?.reason == .sharedHere)
        #expect(context.suggestedAccount(for: Self.ref("p2"))?.reason == .defaultAccount)
        #expect(context.suggestedAccount(for: Self.ref("p3"))?.reason == .defaultAccount)
        #expect(context.suggestedAccount(for: Self.ref("p3", "w3"))?.reason == .defaultAccount)
    }

    @Test("with activities hidden, an activity's sessions count for its workspace")
    func hiddenActivitiesCount() {
        let world = FakeWorld(now: Self.now)
        var layouts = world.layouts
        layouts["p-aurora"]?.workspaces?.activities = false
        let context = NewSessionContext(projects: world.projects, layouts: layouts, sessions: world.sessions,
                                        accounts: world.accounts)
        // s-tests (default account) now shows in w-sidebar next to s-refactor (Work).
        #expect(context.suggestedAccount(for: Self.ref("p-aurora", "w-sidebar"))?.reason == .defaultAccount)
        #expect(Self.context().suggestedAccount(for: Self.ref("p-aurora", "w-sidebar"))?.reason == .sharedHere)
    }

    @Test("the default is the account marked default, else the first; none without accounts")
    func defaultOfTheList() {
        let world = FakeWorld(now: Self.now)
        let none = NewSessionContext(projects: world.projects, layouts: world.layouts, sessions: world.sessions,
                                     accounts: [])
        #expect(none.suggestedAccount(for: Self.ref("p-relay")) == nil)

        let unmarked = [Account(id: "x", name: "X"), Account(id: "y", name: "Y")]
        let context = NewSessionContext(projects: world.projects, layouts: [:], sessions: [], accounts: unmarked)
        #expect(context.suggestedAccount(for: Self.ref("p-relay"))?.account.id == "x")
    }

    // MARK: recent places

    @Test("recent places: the most recently active sessions' places, open windows only, never the current one")
    func recentFromSessions() {
        let places = Self.context().recentPlaces(memory: [], excluding: Self.ref("p-aurora", "w-sidebar"))
        #expect(places == [Self.ref("p-relay"), Self.ref("p-mobile"), Self.ref("p-aurora", "a-review")])
    }

    @Test("recent places start with the memory")
    func recentFromMemory() {
        let context = Self.context()
        let places = context.recentPlaces(memory: [Self.ref("p-aurora", "w-main")],
                                          excluding: Self.ref("p-aurora", "w-sidebar"))
        #expect(places == [Self.ref("p-aurora", "w-main"), Self.ref("p-relay"), Self.ref("p-mobile")])
    }

    @Test("recent places skip stale memory, duplicates and the current place, and honour the limit")
    func recentRules() {
        let context = Self.context()
        let memory = [Self.ref("p-design"), Self.ref("p-aurora", "w-gone"), Self.ref("p-relay"),
                      Self.ref("p-relay"), Self.ref("p-aurora")]
        // p-aurora's nil place resolves to the current place, so it is left out.
        let places = context.recentPlaces(memory: memory, excluding: Self.ref("p-aurora", "w-sidebar"), limit: 2)
        #expect(places == [Self.ref("p-relay"), Self.ref("p-mobile")])
        // The current place may be given unresolved.
        #expect(context.recentPlaces(memory: [], excluding: Self.ref("p-aurora"), limit: 10)
            .contains(Self.ref("p-aurora", "w-sidebar")) == false)
    }

    // MARK: the account to offer

    static func accounts(_ work: Double, _ personal: Double) -> [Account] {
        [Account(id: "a-me", name: "Personal", isDefault: true, fiveHour: .init(pct: personal, resetsAt: 0)),
         Account(id: "a-work", name: "Work", fiveHour: .init(pct: work, resetsAt: 0))]
    }

    static func offering(_ accounts: [Account]) -> NewSessionContext {
        NewSessionContext(projects: [], layouts: [:], sessions: [], accounts: accounts)
    }

    @Test("an account at 90% or more offers the other when that is under 90%")
    func offers() {
        let accounts = Self.accounts(92, 34)
        #expect(Self.offering(accounts).accountToOffer(instead: accounts[1])?.id == "a-me")
        let edge = Self.accounts(90, 34)
        #expect(Self.offering(edge).accountToOffer(instead: edge[1])?.id == "a-me")
        // Under the limit: nothing to say.
        let calm = Self.accounts(89, 34)
        #expect(Self.offering(calm).accountToOffer(instead: calm[1]) == nil)
    }

    @Test("nothing is offered when every account is near the limit, or there is only one")
    func offersNothing() {
        let both = Self.accounts(95, 91)
        #expect(Self.offering(both).accountToOffer(instead: both[1]) == nil)
        let one = [Account(id: "a-me", name: "Personal", isDefault: true, fiveHour: .init(pct: 99, resetsAt: 0))]
        #expect(Self.offering(one).accountToOffer(instead: one[0]) == nil)
    }

    @Test("the offered account is the one with the lowest use")
    func offersTheLowest() {
        let accounts = Self.accounts(95, 60) + [Account(id: "a-third", name: "Third", fiveHour: .init(pct: 10, resetsAt: 0))]
        #expect(Self.offering(accounts).accountToOffer(instead: accounts[1])?.id == "a-third")
    }
}
