import Foundation
import Testing
@testable import AtelierCore

@Suite("The widget snapshot: built from the connection, patched by notices")
struct WidgetSnapshotTests {
    static let computer = PairedComputer(
        id: UUID(), name: "Studio", platform: "darwin", roomId: String(repeating: "R", count: 43),
        relay: try! RelayEndpoint(validating: "https://relay.example.org", policy: .release),
        hostKey: Data(repeating: 9, count: 32), pairedAt: Date(timeIntervalSince1970: 1_763_800_000))
    static let now = Date(timeIntervalSince1970: 1_763_900_000)
    static let nowMs = now.timeIntervalSince1970 * 1000
    static let projects = [Project(id: "p1", name: "aurora-web", color: 1, open: true)]

    static func session(_ id: String, _ section: SessionSection, last: Double? = nil, claude: Bool = true,
                        wait: String? = nil) -> Session {
        let state: SessionState = switch section {
        case .needs: .waiting
        case .review: .done
        case .working: .running
        case .idle: .idle
        }
        return Session(id: id, project: "p1", title: id, claude: claude, state: state,
                       waitingFor: section == .needs ? .permission : nil, createdAt: 1, section: section,
                       color: "#112233", wait: wait, lastMessageAt: last)
    }

    static func snapshot(_ sessions: [Session], entries: [String: Double] = [:], accounts: [Account] = []) -> WidgetSnapshot {
        WidgetSnapshot.make(
            computer: computer, online: true, projects: projects, sessions: sessions,
            entries: entries.reduce(into: [:]) { result, pair in
                result[pair.key] = SectionTracker.Entry(
                    section: sessions.first { $0.id == pair.key }?.section ?? .idle, at: pair.value)
            },
            accounts: accounts, now: now)
    }

    static func notice(_ kind: PushNotice.Kind, id: String = "t1") -> PushNotice {
        PushNotice(kind: kind, title: "Refactor", subtitle: "aurora-web", body: "Run npm test?", project: "p1", id: id,
                   at: 1_763_899_000_000)
    }

    @Test func makeKeepsSectionsAndEntryTimes() {
        let snap = Self.snapshot([Self.session("a", .needs), Self.session("b", .working)], entries: ["a": 1000])
        #expect(snap.waiting.first?.enteredAt == 1000)
        #expect(snap.count(.working) == 1)
        #expect(snap.computer.name == "Studio" && snap.computer.online)
        // Without an entry, a row entered when the snapshot was made.
        #expect(snap.item("b")?.enteredAt == Self.nowMs)
        #expect(snap.item("a")?.color == "#112233")
    }

    @Test func waitingIsNewestFirst() {
        let snap = Self.snapshot([Self.session("a", .needs), Self.session("b", .needs), Self.session("c", .needs)],
                                 entries: ["a": 100, "b": 300, "c": 200])
        #expect(snap.waiting.map(\.id) == ["b", "c", "a"])
    }

    @Test func recentOrdersByLastActivity() {
        let sessions = (1...6).map { Self.session("s\($0)", .idle, last: Double($0) * 10) }
        // s1 was entered later than any message: its activity is the entry time.
        let snap = Self.snapshot(sessions, entries: ["s1": 55, "s2": 0, "s3": 0, "s4": 0, "s5": 0, "s6": 0])
        #expect(snap.recent(4).map(\.id) == ["s6", "s1", "s5", "s4"])
    }

    @Test func defaultPinnedPrefersWorking() {
        let sessions = [Self.session("idle", .idle, last: 900), Self.session("work", .working, last: 10)]
        #expect(Self.snapshot(sessions, entries: ["idle": 0, "work": 0]).defaultPinned?.id == "work")
        let none = [Self.session("a", .idle, last: 10), Self.session("b", .review, last: 20)]
        #expect(Self.snapshot(none, entries: ["a": 0, "b": 0]).defaultPinned?.id == "b")
        #expect(Self.snapshot([]).defaultPinned == nil)
    }

    @Test func requestAtWrapsAroundTheWaitingOnes() {
        let snap = Self.snapshot([Self.session("a", .needs), Self.session("b", .needs), Self.session("c", .working)],
                                 entries: ["a": 100, "b": 300, "c": 400])
        #expect(snap.request(at: 0)?.id == "b")
        #expect(snap.request(at: 1)?.id == "a")
        // The arrow keeps counting: past the last request it comes back to the first.
        #expect(snap.request(at: 2)?.id == "b")
        // A damaged index still lands on one of them.
        #expect(snap.request(at: -1)?.id == "a")
        #expect(snap.position(of: 5) == 1)
        #expect(Self.snapshot([Self.session("c", .working)]).request(at: 0) == nil)
    }

    @Test func onlyAPermissionWithItsWaitIsAnswerable() throws {
        let snap = Self.snapshot([Self.session("a", .needs, wait: "w1")])
        var item = try #require(snap.item("a"))
        #expect(item.answerableWait == "w1")
        // Patched in from a notice: no wait to repeat.
        item.wait = nil
        #expect(item.answerableWait == nil)
        item.wait = "w1"
        item.waitingFor = .question
        #expect(item.answerableWait == nil)
        item.waitingFor = .permission
        item.state = .error
        #expect(item.answerableWait == nil)
    }

    @Test func defaultShortcutsTakeTheFirstProjects() {
        let projects = (1...8).map { Project(id: "p\($0)", name: "n\($0)", color: $0, open: true) }
        var snapshot = Self.snapshot([])
        snapshot.projects = projects
        #expect(snapshot.defaultShortcuts(5) == projects.prefix(5).map { LaunchShortcut(project: $0.id, kind: .claude, account: nil) })
        // Fewer projects than asked: all of them; none asked: none.
        #expect(Self.snapshot([]).defaultShortcuts(6).count == 1)
        #expect(snapshot.defaultShortcuts(0).isEmpty)
    }

    @Test func staleAfterTenMinutes() {
        let snap = Self.snapshot([])
        #expect(!snap.isStale(at: Self.now.addingTimeInterval(599)))
        #expect(snap.isStale(at: Self.now.addingTimeInterval(601)))
    }

    @Test func noticeWaitingMovesSessionToNeeds() {
        let later = Self.now.addingTimeInterval(30)
        let snap = Self.snapshot([Self.session("t1", .working, wait: "old")]).applying(Self.notice(.waiting), now: later)
        let item = snap.item("t1")
        #expect(item?.section == .needs)
        #expect(item?.state == .waiting)
        #expect(item?.detail == "Run npm test?")
        #expect(item?.wait == nil)
        #expect(item?.enteredAt == later.timeIntervalSince1970 * 1000)
        #expect(item?.lastMessageAt == 1_763_899_000_000)
        #expect(snap.updatedAt == later)
    }

    @Test func noticeDoneMovesToReview() {
        let snap = Self.snapshot([Self.session("t1", .working)]).applying(Self.notice(.done), now: Self.now)
        #expect(snap.item("t1")?.section == .review)
        #expect(snap.item("t1")?.state == .done)
        #expect(snap.item("t1")?.waitingFor == nil)
    }

    @Test func noticeErrorMovesToNeeds() {
        let snap = Self.snapshot([Self.session("t1", .working)]).applying(Self.notice(.error), now: Self.now)
        #expect(snap.item("t1")?.section == .needs)
        #expect(snap.item("t1")?.state == .error)
    }

    @Test func noticeForUnknownSessionAddsIt() {
        let snap = Self.snapshot([]).applying(Self.notice(.waiting, id: "new"), now: Self.now)
        #expect(snap.item("new")?.title == "Refactor")
        #expect(snap.item("new")?.project == "p1")
        #expect(snap.item("new")?.section == .needs)
        #expect(snap.sessions.count == 1)
    }

    @Test func noticeOfAnotherKindChangesNothing() {
        let before = Self.snapshot([Self.session("t1", .working)])
        #expect(before.applying(Self.notice(.other("x")), now: Self.now).sessions == before.sessions)
    }

    @Test func roundTripsJSON() throws {
        let account = Account(id: "a", name: "Work", isDefault: true, fiveHour: .init(pct: 40, resetsAt: 5))
        let snap = Self.snapshot([Self.session("a", .needs, last: 5)], entries: ["a": 1000], accounts: [account])
        let data = try JSONEncoder().encode(snap)
        #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: data) == snap)
    }
}
