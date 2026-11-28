import AtelierCore
import Foundation
import Testing

/// The Background sheet's rows, read from the computer's `background`, in the words of Atelier's Background popover.
@Suite("Background look")
struct BackgroundLookTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var nowMs: Double { now.timeIntervalSince1970 * 1000 }
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test("reads the computer's background leniently: an item it can't read is left out, an unknown kind is a task")
    func decodes() throws {
        let json = """
        {"id":"s","project":"p","title":"t","claude":true,"state":"running","createdAt":0,"background":{
          "items":[{"kind":"agent","label":"Explore","since":1,"state":"running","waiting":true},
                   {"kind":"shell","label":"Tests","command":"npm test","since":2,"state":"server","ports":[5173],"nested":true},
                   {"kind":"robot","label":"Something new","state":"dancing"},
                   {"kind":"shell"}],
          "wakes":[{"label":"check the build","loop":true,"next":null,"checking":true},{"label":"Nightly","recurring":true,"next":9}]}}
        """
        let session = try JSONDecoder().decode(Session.self, from: Data(json.utf8))
        let list = try #require(session.background)
        #expect(list.items == [
            .init(kind: .agent, label: "Explore", since: 1, waiting: true),
            .init(kind: .shell, label: "Tests", command: "npm test", since: 2, state: .server, ports: [5173], nested: true),
            .init(kind: .other, label: "Something new"),
        ])
        #expect(list.wakes == [.init(label: "check the build", loop: true, checking: true),
                               .init(label: "Nightly", recurring: true, next: 9)])
        // Back as the computer sends it.
        let again = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        #expect(again.background == list)
    }

    @Test("an empty background or none at all reads as none")
    func empty() throws {
        let json = #"{"id":"s","project":"p","title":"t","state":"idle","background":{"items":[],"wakes":[]}}"#
        #expect(try JSONDecoder().decode(Session.self, from: Data(json.utf8)).background == nil)
    }

    @Test("durations as the desktop counts them")
    func elapsed() {
        #expect(BackgroundLook.elapsed(200) == "1 s")
        #expect(BackgroundLook.elapsed(42_000) == "42 s")
        #expect(BackgroundLook.elapsed(59_600) == "1 min")
        #expect(BackgroundLook.elapsed(12 * 60_000) == "12 min")
        #expect(BackgroundLook.elapsed(80 * 60_000) == "1 h 20 min")
        #expect(BackgroundLook.elapsed(120 * 60_000) == "2 h")
        #expect(BackgroundLook.elapsed(11 * 3_600_000 + 5 * 60_000) == "11 h")
    }

    @Test("sections in the chip's order, each agent with what it launched, each row with how it runs and for how long")
    func groups() {
        let list = BackgroundList(items: [
            .init(kind: .agent, label: "Explore the code", since: nowMs - 3 * 60_000, waiting: true),
            .init(kind: .shell, label: "npm run e2e", since: nowMs - 42 * 60_000, state: .idle, nested: true),
            .init(kind: .shell, label: "Run the tests", command: "npm test", since: nowMs - 42_000),
            .init(kind: .shell, label: "Dev server", since: nowMs - 90 * 60_000, state: .server, ports: [5173]),
            .init(kind: .monitor, label: "Watch the build", state: .watcher),
            .init(kind: .agent, label: "Subagent"),
        ])
        let groups = BackgroundLook.groups(list, now: now)
        #expect(groups.map(\.section) == [.agents, .shells, .monitors])
        let agents = groups[0].rows
        #expect(agents.map(\.label) == ["Explore the code", "npm run e2e", "Subagent"])
        #expect(agents[0].note == "Waiting on its shell" && agents[0].trailing == "3 min" && agents[0].live)
        #expect(agents[1].nested && agents[1].note == "Past 30 min · not counted" && !agents[1].live)
        #expect(agents[2].trailing == nil)
        let shells = groups[1].rows
        #expect(shells[0].command == "npm test" && shells[0].note == nil && shells[0].trailing == "42 s")
        #expect(shells[1].note == "Server · :5173" && shells[1].trailing == "1 h 30 min" && !shells[1].live)
        #expect(groups[2].rows[0].note == "Watcher · not counted")
    }

    @Test("wake-ups: a loop's next check, or whether the computer says it is being checked, a cron's repeat, the time")
    func wakes() {
        let list = BackgroundList(wakes: [
            .init(label: "check the build", loop: true, next: nowMs + 12 * 60_000),
            .init(label: "check the deploy", loop: true),
            .init(label: "check the logs", loop: true, checking: true),
            .init(label: "Nightly report", recurring: true, next: nowMs + 2 * 3_600_000),
            .init(label: "Remind me", next: nowMs - 1000),
        ])
        let groups = BackgroundLook.groups(list, now: now, calendar: utc)
        #expect(groups.map(\.section) == [.scheduled])
        let rows = groups[0].rows
        #expect(rows.map(\.note) == ["Self-paced loop · in 12 min", "Self-paced loop · wake-up passed",
                                     "Self-paced loop · checking now", "Repeats · in 2 h", "Once · now"])
        #expect(rows[0].trailing == "08:12" && rows[1].trailing == nil)
        #expect(rows[0].glyph == .loop && rows[3].glyph == .cron)
    }
}
