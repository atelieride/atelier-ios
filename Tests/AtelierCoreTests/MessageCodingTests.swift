import Foundation
import Testing
@testable import AtelierCore

@Suite("Application messages (protocol §6)")
struct MessageCodingTests {
    static func decode(_ json: String) throws -> HostMessage {
        try HostMessage.decode(Data(json.utf8))
    }

    @Test("welcome, with and without a room")
    func welcome() throws {
        #expect(try Self.decode(#"{"t":"welcome","host":{"name":"Studio","platform":"darwin"},"room":"abc"}"#)
                == .welcome(host: HostInfo(name: "Studio", platform: "darwin"), room: "abc"))
        #expect(try Self.decode(#"{"t":"welcome","host":{"name":"Studio","platform":"win32"}}"#)
                == .welcome(host: HostInfo(name: "Studio", platform: "win32"), room: nil))
        let welcome = try Self.decode(#"{"t":"welcome","host":{"name":"Studio","platform":"darwin","app":"0.3.0"}}"#)
        guard case .welcome(let host, _) = welcome else { Issue.record("not a welcome: \(welcome)"); return }
        #expect(host.app == "0.3.0")
    }

    @Test("denied and bye reasons, known and new")
    func reasons() throws {
        #expect(try Self.decode(#"{"t":"denied","reason":"declined"}"#) == .denied(.declined))
        #expect(try Self.decode(#"{"t":"denied","reason":"expired"}"#) == .denied(.expired))
        #expect(try Self.decode(#"{"t":"denied","reason":"unknown-device"}"#) == .denied(.unknownDevice))
        #expect(try Self.decode(#"{"t":"denied","reason":"disabled"}"#) == .denied(.disabled))
        #expect(try Self.decode(#"{"t":"denied","reason":"sunspots"}"#) == .denied(.other("sunspots")))
        #expect(try Self.decode(#"{"t":"bye","reason":"revoked"}"#) == .bye(.revoked))
        #expect(try Self.decode(#"{"t":"bye","reason":"disabled"}"#) == .bye(.disabled))
        #expect(try Self.decode(#"{"t":"bye","reason":"quitting"}"#) == .bye(.quitting))
        #expect(try Self.decode(#"{"t":"bye","reason":"later"}"#) == .bye(.other("later")))
    }

    @Test("state with projects and sessions")
    func state() throws {
        let json = #"""
        {"t":"state","projects":[
            {"id":"p1","name":"aurora-web","color":3,"open":true},
            {"id":"p2","name":"notes","color":null,"open":false}
         ],"sessions":[
            {"id":"t1","project":"p1","title":"Refactor","claude":true,"state":"waiting","waitingFor":"permission","createdAt":1763800000000},
            {"id":"t2","project":"p1","title":"zsh","claude":false,"state":"idle","createdAt":1763800000001.5}
         ]}
        """#
        guard case .state(let projects, let sessions, let resumables, _) = try Self.decode(json) else {
            Issue.record("not a state message")
            return
        }
        #expect(resumables.isEmpty, "a host without resumables offers none")
        #expect(projects == [
            Project(id: "p1", name: "aurora-web", color: 3, open: true),
            Project(id: "p2", name: "notes", color: nil, open: false),
        ])
        #expect(sessions.count == 2)
        #expect(sessions[0] == Session(id: "t1", project: "p1", title: "Refactor", claude: true, state: .waiting,
                                       waitingFor: .permission, createdAt: 1763800000000))
        #expect(sessions[1].state == .idle)
        #expect(sessions[1].waitingFor == nil)
    }

    @Test("terminal traffic")
    func terminal() throws {
        #expect(try Self.decode(#"{"t":"snapshot","id":"t1","cols":80,"rows":24,"data":"\u001b[2Jhi"}"#)
                == .snapshot(id: "t1", cols: 80, rows: 24, data: "\u{1b}[2Jhi"))
        #expect(try Self.decode(#"{"t":"out","id":"t1","data":"é✓"}"#) == .output(id: "t1", data: "é✓"))
        #expect(try Self.decode(#"{"t":"size","id":"t1","cols":120,"rows":40}"#) == .size(id: "t1", cols: 120, rows: 40))
        #expect(try Self.decode(#"{"t":"exit","id":"t1"}"#) == .exit(id: "t1"))
    }

    @Test("answers")
    func answers() throws {
        #expect(try Self.decode(#"{"t":"ok","rid":4}"#) == .ok(rid: 4))
        #expect(try Self.decode(#"{"t":"created","rid":5,"id":"t9"}"#) == .created(rid: 5, id: "t9"))
        #expect(try Self.decode(#"{"t":"error","rid":6,"code":"busy","message":"Slow down"}"#)
                == .error(rid: 6, code: .busy, message: "Slow down"))
        // Input to a terminal that isn't attached has no request id to answer.
        #expect(try Self.decode(#"{"t":"error","code":"invalid","message":"Not attached"}"#)
                == .error(rid: nil, code: .invalid, message: "Not attached"))
        #expect(try Self.decode(#"{"t":"error","rid":7,"code":"teapot","message":"?"}"#)
                == .error(rid: 7, code: .other("teapot"), message: "?"))
    }

    @Test("unknown fields are ignored, unknown messages kept as unknown")
    func forwardCompatible() throws {
        #expect(try Self.decode(#"{"t":"ok","rid":1,"extra":{"nested":[1,2]},"more":true}"#) == .ok(rid: 1))
        #expect(try Self.decode(#"{"t":"hologram","x":1}"#) == .unknown(type: "hologram"))
        let json = #"""
        {"t":"state","projects":[{"id":"p","name":"n","color":13,"open":true,"icon":"star"}],
         "sessions":[{"id":"s","project":"p","title":"t","claude":true,"state":"dreaming","createdAt":1,"tokens":5}],
         "devices":[]}
        """#
        guard case .state(let projects, let sessions, _, _) = try Self.decode(json) else {
            Issue.record("not a state message")
            return
        }
        #expect(projects[0].color == nil, "a color outside 1…12 is no color")
        #expect(sessions[0].state == .unknown("dreaming"))
    }

    @Test("state: Atelier's switches for workspaces and activities; none from an older computer")
    func stateFeatures() throws {
        let json = #"{"t":"state","projects":[],"sessions":[],"features":{"workspacesEverywhere":true,"activities":false}}"#
        guard case .state(_, _, _, let features) = try Self.decode(json) else {
            Issue.record("not a state message")
            return
        }
        #expect(features == HostFeatures(workspacesEverywhere: true, activities: false))
        guard case .state(_, _, _, let none) = try Self.decode(#"{"t":"state","projects":[],"sessions":[]}"#) else {
            Issue.record("not a state message")
            return
        }
        #expect(none == nil, "an older computer sends no switches")
        let partial = #"{"t":"state","projects":[],"sessions":[],"features":{"activities":true,"later":1}}"#
        guard case .state(_, _, _, let some) = try Self.decode(partial) else {
            Issue.record("not a state message")
            return
        }
        #expect(some == HostFeatures(workspacesEverywhere: false, activities: true), "a missing switch is off")
    }

    @Test("malformed messages throw", arguments: [
        "not json", "[]", "{}", #"{"t":5}"#, #"{"t":"ok"}"#, #"{"t":"out","id":"t1"}"#,
        #"{"t":"state","projects":[{"id":"p"}],"sessions":[]}"#,
    ])
    func malformed(json: String) {
        #expect(throws: (any Error).self) { try Self.decode(json) }
    }

    static func object(_ message: DeviceMessage) throws -> NSDictionary {
        let data = try message.encoded()
        return try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    @Test("device messages encode exactly as §6.2")
    func deviceMessages() throws {
        #expect(try Self.object(.attach(rid: 1, id: "t1", cols: 80, rows: 24))
                == ["t": "attach", "rid": 1, "id": "t1", "cols": 80, "rows": 24] as NSDictionary)
        #expect(try Self.object(.detach(id: "t1")) == ["t": "detach", "id": "t1"] as NSDictionary)
        #expect(try Self.object(.input(id: "t1", data: "ls\r\u{1b}")) == ["t": "input", "id": "t1", "data": "ls\r\u{1b}"] as NSDictionary)
        #expect(try Self.object(.resize(id: "t1", cols: 50, rows: 30))
                == ["t": "resize", "id": "t1", "cols": 50, "rows": 30] as NSDictionary)
        #expect(try Self.object(.create(rid: 2, project: "p1", kind: .claude))
                == ["t": "create", "rid": 2, "project": "p1", "kind": "claude"] as NSDictionary)
        #expect(try Self.object(.create(rid: 3, project: "p1", kind: .terminal))
                == ["t": "create", "rid": 3, "project": "p1", "kind": "terminal"] as NSDictionary)
        #expect(try Self.object(.create(rid: 4, project: "p1", kind: .claude, place: "w2", account: "a-work"))
                == ["t": "create", "rid": 4, "project": "p1", "kind": "claude", "place": "w2", "account": "a-work"]
                as NSDictionary)
        #expect(try Self.object(.answer(rid: 5, id: "t1", wait: "w-9f", choice: .allow))
                == ["t": "answer", "rid": 5, "id": "t1", "wait": "w-9f", "choice": "allow"] as NSDictionary)
        #expect(try Self.object(.answer(rid: 6, id: "t1", wait: "w-9f", choice: .deny))
                == ["t": "answer", "rid": 6, "id": "t1", "wait": "w-9f", "choice": "deny"] as NSDictionary)
        #expect(try Self.object(.rename(rid: 7, id: "t1", name: "Docs pass"))
                == ["t": "rename", "rid": 7, "id": "t1", "name": "Docs pass"] as NSDictionary)
        #expect(try Self.object(.rename(rid: 8, id: "t1", name: ""))
                == ["t": "rename", "rid": 8, "id": "t1", "name": ""] as NSDictionary)
        #expect(try Self.object(.close(rid: 9, id: "t1")) == ["t": "close", "rid": 9, "id": "t1"] as NSDictionary)
        #expect(try Self.object(.resume(rid: 10, id: "r1")) == ["t": "resume", "rid": 10, "id": "r1"] as NSDictionary)
        #expect(try Self.object(.dismiss(rid: 11, id: "r1")) == ["t": "dismiss", "rid": 11, "id": "r1"] as NSDictionary)
        #expect(try Self.object(.push(rid: 12, registration: PushRegistration(token: "ab12", environment: .sandbox,
                                                                               key: "a2V5")))
                == ["t": "push", "rid": 12, "token": "ab12", "env": "sandbox", "key": "a2V5"] as NSDictionary)
        // Unregistering: a null token, no environment or key.
        #expect(try Self.object(.push(rid: 13, registration: nil)) == ["t": "push", "rid": 13, "token": NSNull()] as NSDictionary)
        #expect(try Self.object(.unpair(rid: 14)) == ["t": "unpair", "rid": 14] as NSDictionary)
    }

    @Test("workspaces and activities: new, renamed, a row moved, as §6.2")
    func placeMessages() throws {
        #expect(try Self.object(.workspace(rid: 1, project: "p1"))
                == ["t": "workspace", "rid": 1, "project": "p1"] as NSDictionary)
        #expect(try Self.object(.workspace(rid: 2, project: "p1", name: "  Backend "))
                == ["t": "workspace", "rid": 2, "project": "p1", "name": "Backend"] as NSDictionary)
        // A blank name is left out: the host gives its default.
        #expect(try Self.object(.workspace(rid: 3, project: "p1", name: "   "))
                == ["t": "workspace", "rid": 3, "project": "p1"] as NSDictionary)
        #expect(try Self.object(.activity(rid: 4, project: "p1", workspace: "w1"))
                == ["t": "activity", "rid": 4, "project": "p1", "workspace": "w1"] as NSDictionary)
        #expect(try Self.object(.activity(rid: 5, project: "p1", workspace: "w1", name: "Review"))
                == ["t": "activity", "rid": 5, "project": "p1", "workspace": "w1", "name": "Review"] as NSDictionary)
        #expect(try Self.object(.renamePlace(rid: 6, project: "p1", place: "a1", name: " Hotfix "))
                == ["t": "renamePlace", "rid": 6, "project": "p1", "place": "a1", "name": "Hotfix"] as NSDictionary)
        #expect(try Self.object(.move(rid: 7, id: "t1", place: "a1"))
                == ["t": "move", "rid": 7, "id": "t1", "place": "a1"] as NSDictionary)
        // Names are cut to 60 UTF-16 units, as a rename's.
        let long = String(repeating: "w", count: 75)
        #expect(try Self.object(.workspace(rid: 8, project: "p1", name: long))["name"] as? String
                == String(repeating: "w", count: 60))
        #expect(try Self.object(.renamePlace(rid: 9, project: "p1", place: "w1", name: long))["name"] as? String
                == String(repeating: "w", count: 60))
    }

    @Test("windows and places closing, a window opening, as §6.2")
    func windowMessages() throws {
        #expect(try Self.object(.closePlace(rid: 1, project: "p1", place: "w2"))
                == ["t": "closePlace", "rid": 1, "project": "p1", "place": "w2", "sessions": "move"] as NSDictionary)
        #expect(try Self.object(.closePlace(rid: 2, project: "p1", place: "a1", sessions: .stop))
                == ["t": "closePlace", "rid": 2, "project": "p1", "place": "a1", "sessions": "stop"] as NSDictionary)
        #expect(try Self.object(.openWindow(rid: 3, project: "p2"))
                == ["t": "openWindow", "rid": 3, "project": "p2"] as NSDictionary)
        // No answer of the user's: the computer follows its setting.
        #expect(try Self.object(.closeWindow(rid: 4, project: "p1"))
                == ["t": "closeWindow", "rid": 4, "project": "p1"] as NSDictionary)
        #expect(try Self.object(.closeWindow(rid: 5, project: "p1", sessions: .keep))
                == ["t": "closeWindow", "rid": 5, "project": "p1", "sessions": "keep"] as NSDictionary)
        #expect(try Self.object(.closeWindow(rid: 6, project: "p1", sessions: .stop))
                == ["t": "closeWindow", "rid": 6, "project": "p1", "sessions": "stop"] as NSDictionary)
    }

    @Test("a rename is cut to 60 UTF-16 units, never inside a character")
    func renameLimit() throws {
        let long = String(repeating: "é", count: 55) + "👩‍💻👩‍💻"
        let object = try Self.object(.rename(rid: 1, id: "t1", name: long))
        let name = try #require(object["name"] as? String)
        #expect(name == String(repeating: "é", count: 55) + "👩‍💻", "the first emoji (5 units) fits, the second doesn't")
        let plain = String(repeating: "a", count: 80)
        #expect(try Self.object(.rename(rid: 2, id: "t1", name: plain))["name"] as? String == String(repeating: "a", count: 60))
    }

    @Test("a session with every field of §6.1")
    func fullSession() throws {
        let json = #"""
        {"t":"state","projects":[],"sessions":[
          {"id":"t1","project":"p1","title":"Refactor auth","claude":true,"state":"waiting","waitingFor":"permission",
           "createdAt":1795400000000,"section":"needs","color":"#A78BFA","unread":true,
           "detail":"Needs permission: Bash npm test","permission":"Bash npm test","wait":"k-1",
           "lastMessageAt":1795400100000,"model":"Opus 5.5","contextPct":42,"mode":"plan","agents":2,
           "work":{"agents":2,"shells":1,"idle":true},"scheduled":2,"wakeAt":1795410000000,"profile":"bash",
           "account":"a-work","folder":"auth-fix","worktree":true,"ports":[{"port":5173,"name":"vite"},{"port":3000}],
           "pr":{"number":128,"title":"Auth","state":"draft","checks":"pending"},
           "cost":{"usd":1.25,"added":120,"removed":30}},
          {"id":"t2","project":"p1","title":"zsh","claude":false,"state":"running","createdAt":1,"section":"idle",
           "command":"npm","starting":true}
        ],"resumables":[
          {"id":"r1","project":"p1","title":"Old idea","color":"#5EEAD4","endedAt":1795300000000,
           "lastMessageAt":1795200000000,"account":"a-work"}
        ]}
        """#
        guard case .state(_, let sessions, let resumables, _) = try Self.decode(json) else {
            Issue.record("not a state message")
            return
        }
        let s = sessions[0]
        #expect(s.section == .needs)
        #expect(s.color == "#A78BFA")
        #expect(RGB(hex: s.color ?? "")?.value == 0xA78BFA)
        #expect(s.unread && !s.starting)
        #expect(s.detail == "Needs permission: Bash npm test")
        #expect(s.permission == "Bash npm test")
        #expect(s.wait == "k-1")
        #expect(s.answerableWait == "k-1")
        #expect(s.lastMessageAt == 1795400100000)
        #expect(s.model == "Opus 5.5")
        #expect(s.contextPct == 42)
        #expect(s.mode == .plan)
        #expect(s.agents == 2)
        #expect(s.work == WorkCounts(agents: 2, shells: 1, idle: true))
        #expect(s.scheduled == 2)
        #expect(s.wakeAt == 1795410000000)
        #expect(s.profile == "bash")
        #expect(s.worktree)
        #expect(s.account == "a-work")
        #expect(s.folder == "auth-fix")
        #expect(s.ports == [ListeningPort(port: 5173, name: "vite"), ListeningPort(port: 3000)])
        #expect(s.pr == PullRequest(number: 128, title: "Auth", state: .draft, checks: .pending))
        #expect(s.cost == SessionCost(usd: 1.25, added: 120, removed: 30))
        #expect(sessions[1].command == "npm")
        #expect(sessions[1].starting)
        #expect(sessions[1].answerableWait == nil)
        #expect(resumables == [Resumable(id: "r1", project: "p1", title: "Old idea", color: "#5EEAD4",
                                         endedAt: 1795300000000, lastMessageAt: 1795200000000, account: "a-work")])
    }

    @Test("optional session fields of an unknown shape read as absent; a missing section follows the state")
    func lenientSession() throws {
        let json = #"""
        {"t":"state","projects":[],"sessions":[
          {"id":"t1","project":"p","title":"a","state":"error","color":"violet","contextPct":"lots","mode":"yolo",
           "agents":0,"ports":[{"port":"x"},{"port":8080},5],"pr":{"title":"no number"},"detail":"","section":"later"},
          {"id":"t2","project":"p","title":"b","state":"done","unread":true,"work":"x","scheduled":"y",
           "wakeAt":"soon","profile":"","worktree":"z"},
          {"id":"t3","project":"p","title":"c","state":"done","work":{"agents":0,"shells":"2"},"scheduled":0},
          {"id":"t4","project":"p","title":"d","state":"running","contextPct":140,"work":{"shells":-1,"tasks":3}}
        ],"resumables":[{"id":"r1"},{"id":"r2","project":"p","title":"ok","endedAt":5}]}
        """#
        guard case .state(_, let sessions, let resumables, _) = try Self.decode(json) else {
            Issue.record("not a state message")
            return
        }
        #expect(sessions[0].color == nil)
        #expect(sessions[0].contextPct == nil)
        #expect(sessions[0].mode == nil)
        #expect(sessions[0].agents == nil, "no subagents running reads as none")
        #expect(sessions[0].ports == [ListeningPort(port: 8080)])
        #expect(sessions[0].pr == nil)
        #expect(sessions[0].detail == nil)
        #expect(sessions[0].section == .needs, "an unknown section: the one an error implies")
        #expect(sessions[1].section == .review)
        #expect(sessions[2].section == .idle)
        #expect(sessions[3].section == .working)
        #expect(sessions[3].contextPct == 100)
        #expect(sessions[1].work == nil)
        #expect(sessions[1].scheduled == nil)
        #expect(sessions[1].wakeAt == nil)
        #expect(sessions[1].profile == nil)
        #expect(!sessions[1].worktree)
        #expect(sessions[2].work == nil, "counts that are all zero or unreadable: no work")
        #expect(sessions[2].scheduled == nil, "no wake-ups set reads as none")
        #expect(sessions[3].work == WorkCounts(tasks: 3), "a negative count reads as none")
        #expect(resumables.map(\.id) == ["r2"], "a resumable that can't be read is left out")
    }

    @Test("projects and places take colors 1…12; accounts 1…8, their own palette")
    func colorRanges() throws {
        func project(_ color: Int) throws -> Int? {
            try JSONDecoder().decode(Project.self, from: Data(#"{"id":"p","name":"n","color":\#(color),"open":true}"#.utf8)).color
        }
        func place(_ color: Int) throws -> Int? {
            try JSONDecoder().decode(Layout.Place.self, from: Data(#"{"id":"w","name":"W","color":\#(color),"open":true}"#.utf8)).color
        }
        func account(_ color: Int) throws -> Int? {
            try JSONDecoder().decode(Account.self, from: Data(#"{"id":"a","name":"A","color":\#(color),"default":false}"#.utf8)).color
        }
        #expect(try project(9) == 9)
        #expect(try project(12) == 12)
        #expect(try project(13) == nil)
        #expect(try project(0) == nil)
        #expect(try place(12) == 12)
        #expect(try place(13) == nil)
        #expect(try account(8) == 8)
        #expect(try account(9) == nil, "accounts have eight colors: a ninth is none")
    }

    @Test("layout, with workspaces and activities, and null")
    func layout() throws {
        let json = #"""
        {"t":"layout","project":"p1","layout":{"groupByState":false,"pins":["t2","r1"],
          "order":{"sessions":["t3","t1"],"terminals":["t9"]},
          "workspaces":{"active":"w2","activities":true,"places":[
            {"id":"w1","name":"Main","color":1,"open":true},
            {"id":"w2","name":"Auth","color":4,"folder":"auth-fix","open":false},
            {"id":"a1","name":"Review","color":7,"parent":"w2","open":true},
            {"id":"bad"}
          ],"members":{"t1":"w2","t2":"a1"}},"future":1}}
        """#
        let expected = Layout(
            groupByState: false, pins: ["t2", "r1"], order: Layout.Order(sessions: ["t3", "t1"], terminals: ["t9"]),
            workspaces: Layout.Workspaces(active: "w2", activities: true, places: [
                Layout.Place(id: "w1", name: "Main", color: 1, open: true),
                Layout.Place(id: "w2", name: "Auth", color: 4, folder: "auth-fix", open: false),
                Layout.Place(id: "a1", name: "Review", color: 7, parent: "w2", open: true),
                Layout.Place(id: "bad", name: "", color: nil, open: true),
            ], members: ["t1": "w2", "t2": "a1"]))
        #expect(try Self.decode(json) == .layout(project: "p1", layout: expected))
        #expect(try Self.decode(#"{"t":"layout","project":"p1","layout":null}"#) == .layout(project: "p1", layout: nil))
        #expect(try Self.decode(#"{"t":"layout","project":"p1"}"#) == .layout(project: "p1", layout: nil))
        // Everything optional: Atelier's defaults.
        #expect(try Self.decode(#"{"t":"layout","project":"p1","layout":{}}"#) == .layout(project: "p1", layout: Layout()))
    }

    @Test("usage with two accounts")
    func usage() throws {
        let json = #"""
        {"t":"usage","accounts":[
          {"id":"a-me","name":"Personal","color":null,"default":true,"fiveHour":{"pct":34,"resetsAt":1795400000000},
           "sevenDay":{"pct":61,"resetsAt":1795800000000},"updatedAt":1795390000000},
          {"id":"a-work","name":"Work","color":3,"default":false},
          {"name":"no id"}
        ]}
        """#
        guard case .usage(let accounts) = try Self.decode(json) else {
            Issue.record("not a usage message")
            return
        }
        #expect(accounts == [
            Account(id: "a-me", name: "Personal", color: nil, isDefault: true,
                    fiveHour: Account.Window(pct: 34, resetsAt: 1795400000000),
                    sevenDay: Account.Window(pct: 61, resetsAt: 1795800000000), updatedAt: 1795390000000),
            Account(id: "a-work", name: "Work", color: 3),
        ])
        #expect(accounts[0].hasUsage(at: 1795500000000), "the 7-day window still runs")
        #expect(!accounts[0].hasUsage(at: 1795900000000))
        #expect(!accounts[1].hasUsage(at: 0))
    }

    @Test("terminal sizes are clamped to 2…1000")
    func clamp() throws {
        #expect(try Self.object(.resize(id: "t", cols: 1, rows: 5000)) == ["t": "resize", "id": "t", "cols": 2, "rows": 1000] as NSDictionary)
        #expect(try Self.object(.attach(rid: 1, id: "t", cols: 0, rows: -3)) == ["t": "attach", "rid": 1, "id": "t", "cols": 2, "rows": 2] as NSDictionary)
    }

    @Test("long input is split into messages well under 64 KiB, never inside a character")
    func inputChunks() throws {
        let text = String(repeating: "é\u{1b}x✓", count: 20_000)
        let messages = DeviceMessage.input(id: "t1", text: text)
        #expect(messages.count > 1)
        var joined = ""
        for message in messages {
            #expect(try message.encoded().count <= 64 * 1024)
            guard case .input(let id, let data) = message else { Issue.record("not input"); return }
            #expect(id == "t1")
            joined += data
        }
        #expect(joined == text)
        #expect(DeviceMessage.input(id: "t1", text: "ls\r") == [.input(id: "t1", data: "ls\r")])
        #expect(DeviceMessage.input(id: "t1", text: "").isEmpty)
    }

    @Test("the device hello stays within what the host accepts")
    func helloLimits() throws {
        // name: 1–64 characters, no control characters; model: [A-Za-z0-9,._ -]{1,64}; app: [A-Za-z0-9.+_-]{1,32}.
        let long = DeviceHello(name: String(repeating: "é", count: 100) + "\u{7}", model: "iPhone17,1\n<x>",
                               app: "1.0.0 (beta/2)")
        #expect(long.name.utf16.count <= 64 && !long.name.isEmpty)
        #expect(!long.name.unicodeScalars.contains { $0.properties.generalCategory == .control })
        #expect(long.model == "iPhone17,1x")
        #expect(long.app == "1.0.0beta2")
        let emoji = DeviceHello(name: String(repeating: "👩‍💻", count: 40), model: "", app: "")
        #expect(emoji.name.utf16.count <= 64 && emoji.name.count > 0)
        #expect(emoji.name.allSatisfy { $0 == "👩‍💻" }, "never cut inside a character")
        #expect(emoji.model == "iPhone")
        #expect(emoji.app == "0")
        let blank = DeviceHello(name: " \t\u{0} ", model: String(repeating: "a", count: 80), app: String(repeating: "1", count: 40))
        #expect(blank.name == "iPhone")
        #expect(blank.model.count == 64)
        #expect(blank.app.count == 32)
        #expect(DeviceHello(name: "Ada’s iPhone", model: "iPhone17,1", app: "1.0.0")
                == DeviceHello(name: "Ada’s iPhone", model: "iPhone17,1", app: "1.0.0"))
    }

    @Test("hellos")
    func hellos() throws {
        let device = DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0")
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(device)) as? NSDictionary)
        #expect(object == ["v": 1, "name": "iPhone", "model": "iPhone17,1", "app": "1.0.0"] as NSDictionary)
        // Message 3's payload: the keys in protocol.md's order, so the handshake's bytes are reproducible.
        #expect(String(decoding: DeviceHello(name: "Ada’s \"iPhone\"/2", model: "iPhone17,1", app: "1.0.0").payload(), as: UTF8.self)
                == #"{"v":1,"name":"Ada’s \"iPhone\"/2","model":"iPhone17,1","app":"1.0.0"}"#)
        let host = try JSONDecoder().decode(HostHello.self, from: Data(#"{"v":1,"name":"Studio","app":"2.4.0","platform":"darwin","x":1}"#.utf8))
        #expect(host == HostHello(name: "Studio", app: "2.4.0", platform: "darwin"))
        #expect(host.givenName == "Studio")
        // Message 2 names nothing now: who the computer is comes in welcome.
        for nameless in [#"{"v":1,"name":""}"#, #"{"v":1}"#] {
            #expect(try JSONDecoder().decode(HostHello.self, from: Data(nameless.utf8)).givenName == nil)
        }
    }
}
