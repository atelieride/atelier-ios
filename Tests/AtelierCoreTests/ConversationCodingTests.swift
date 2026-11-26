import Foundation
import Testing
@testable import AtelierCore

@Suite("Conversation messages (protocol §6)")
struct ConversationCodingTests {
    static func decode(_ json: String) throws -> HostMessage {
        try HostMessage.decode(Data(json.utf8))
    }

    static func chat(_ json: String) throws -> ChatUpdate {
        let message = try decode(json)
        guard case .chat(let update) = message else { throw Failure.notAChat(message) }
        return update
    }

    enum Failure: Error { case notAChat(HostMessage) }

    @Test("a page with one entry of every kind")
    func pageWithEveryKind() throws {
        let json = #"""
        {"t":"chat","id":"s1","rid":3,"conversation":"c1","start":true,"entries":[
         {"n":1,"at":1000,"k":"prompt","text":"hello"},
         {"n":2,"at":null,"k":"tool","tool":"Bash","target":"touch second.txt","status":"error","summary":"Rejected","feedback":"do not create it, just say ok"},
         {"n":3,"at":3000,"k":"reply","text":"Stopped.","interrupted":true},
         {"n":4,"k":"agent","description":"Explore","status":"ok","report":"Found it."},
         {"n":5,"k":"question","status":"running","questions":[{"header":"Color","question":"What is your favorite color?","several":true,"options":[{"label":"Red","description":"Red"}]}]},
         {"n":6,"k":"answer","text":"Red"},
         {"n":7,"k":"todos","items":[{"text":"a","status":"pending"},{"text":"b","status":"in_progress"},{"text":"c","status":"completed"},{"text":"d","status":"blocked"}]},
         {"n":8,"k":"compact"}]}
        """#
        let expected: [Entry] = [
            Entry(n: 1, at: 1000, .prompt("hello")),
            Entry(n: 2, .tool(ToolCall(tool: "Bash", target: "touch second.txt", status: .error, summary: "Rejected",
                                       detail: nil, feedback: "do not create it, just say ok"))),
            Entry(n: 3, at: 3000, interrupted: true, .reply("Stopped.")),
            Entry(n: 4, .agent(AgentRun(description: "Explore", status: .ok, report: "Found it."))),
            Entry(n: 5, .question([AskedQuestion(header: "Color", question: "What is your favorite color?", several: true,
                                                 options: [.init(label: "Red", description: "Red")])],
                                  status: .running)),
            Entry(n: 6, .answer("Red")),
            Entry(n: 7, .todos([TodoItem(text: "a", status: .pending), TodoItem(text: "b", status: .inProgress),
                                TodoItem(text: "c", status: .completed), TodoItem(text: "d", status: .pending)])),
            Entry(n: 8, .compact),
        ]
        #expect(try Self.decode(json)
                == .chat(ChatUpdate(id: "s1", rid: 3, conversation: "c1", entries: expected, start: true, pending: false)))
        #expect(expected[4].isUnfinished)
        #expect(!expected[1].isUnfinished)
        #expect(Entry(n: 9, .tool(ToolCall(tool: "Read", status: .running))).isUnfinished)
        #expect(Entry(n: 9, .agent(AgentRun(description: "x", status: .running))).isUnfinished)
        #expect(expected[1].id == 2)
    }

    @Test("entries that can't be read are skipped, defaults hold")
    func unknownAndBrokenEntriesAreSkipped() throws {
        let page = try Self.chat(#"""
        {"t":"chat","id":"s1","conversation":"c1","entries":[{"n":1,"k":"reply","text":"a"},{"n":2,"k":"hologram"},{"n":3,"k":"tool"},{"n":4,"k":"prompt","text":"b"}]}
        """#)
        #expect(page.entries.map(\.n) == [1, 4])
        #expect(page.rid == nil)
        #expect(!page.start)
        #expect(!page.pending)

        let paused = try Self.chat(#"""
        {"t":"chat","id":"s1","conversation":"c1","entries":[{"n":1,"k":"tool","tool":"Bash","status":"paused"}]}
        """#)
        #expect(paused.entries == [Entry(n: 1, .tool(ToolCall(tool: "Bash", status: .ok)))])

        let pending = try Self.chat(#"{"t":"chat","id":"s1","rid":2,"conversation":"k9","entries":[],"start":true,"pending":true}"#)
        #expect(pending == ChatUpdate(id: "s1", rid: 2, conversation: "k9", entries: [], start: true, pending: true))
    }

    @Test("an unreadable option or todo item never costs its neighbour")
    func unreadableElementsKeepTheirNeighbours() throws {
        let page = try Self.chat(#"""
        {"t":"chat","id":"s1","conversation":"c1","entries":[
         {"n":1,"k":"question","status":"running","questions":[{"question":"Q?","options":[{"label":"A"},{"description":"x"},{"label":"C"}]}]},
         {"n":2,"k":"todos","items":[{"text":"A"},{"status":"completed"},{"text":"C","status":"completed"}]}]}
        """#)
        #expect(page.entries == [
            Entry(n: 1, .question([AskedQuestion(question: "Q?", options: [.init(label: "A"), .init(label: "C")])],
                                  status: .running)),
            Entry(n: 2, .todos([TodoItem(text: "A", status: .pending), TodoItem(text: "C", status: .completed)])),
        ])
    }

    @Test("a dialog screen")
    func dialogScreen() throws {
        let permission = try Self.decode(#"""
        {"t":"dialog","rid":7,"id":"s1","ask":"a1.Pg3x_9Qz","kind":"permission","rows":["Bash command","touch x"],
         "options":[{"n":1,"label":"Yes"},{"n":2,"label":"Yes, and don't ask again"},{"n":3,"label":"Type here","field":true},{"n":4,"label":"No","amend":true}],"entry":5}
        """#)
        let screen = DialogScreen(id: "s1", ask: "a1.Pg3x_9Qz", kind: .permission, rows: ["Bash command", "touch x"],
                                  options: [.init(n: 1, label: "Yes"), .init(n: 2, label: "Yes, and don't ask again"),
                                            .init(n: 3, label: "Type here", field: true),
                                            .init(n: 4, label: "No", amend: true)],
                                  several: false, entry: 5, trust: false)
        #expect(permission == .dialog(rid: 7, screen: screen))
        #expect(screen.isAnswerable)
        #expect(screen.options[0].id == 1)
        #expect(!screen.options[0].field && !screen.options[0].amend)

        let question = try Self.decode(#"""
        {"t":"dialog","rid":8,"id":"s1","ask":"a2.x","kind":"question","rows":[],"options":[{"n":3,"label":"Type something.","field":true}]}
        """#)
        guard case .dialog(_, let asked) = question else { Issue.record("not a dialog"); return }
        #expect(asked.options == [.init(n: 3, label: "Type something.", field: true)])
        #expect(asked.entry == nil)

        let trust = try Self.decode(#"{"t":"dialog","rid":9,"id":"s1","kind":"menu","options":[],"rows":["Do you trust the files in this folder?"],"trust":true}"#)
        guard case .dialog(_, let trusted) = trust else { Issue.record("not a dialog"); return }
        #expect(trusted.trust)
        #expect(trusted.kind == .menu)
        #expect(!trusted.isAnswerable)

        let wizard = try Self.decode(#"{"t":"dialog","rid":9,"id":"s1","kind":"wizard","rows":[],"options":[]}"#)
        guard case .dialog(_, let other) = wizard else { Issue.record("not a dialog"); return }
        #expect(other.kind == .other("wizard"))

        var several = screen
        several.several = true
        #expect(!several.isAnswerable)
        var noAsk = screen
        noAsk.ask = nil
        #expect(!noAsk.isAnswerable)
        var noOptions = screen
        noOptions.options = []
        #expect(!noOptions.isAnswerable)
    }

    @Test("device messages encode exactly as §6.2")
    func deviceMessages() throws {
        func object(_ message: DeviceMessage) throws -> NSDictionary { try MessageCodingTests.object(message) }
        #expect(try object(.follow(rid: 1, id: "s1")) == ["t": "follow", "rid": 1, "id": "s1"] as NSDictionary)
        #expect(try object(.follow(rid: 1, id: "s1", before: 120))
                == ["t": "follow", "rid": 1, "id": "s1", "before": 120] as NSDictionary)
        #expect(try object(.unfollow(id: "s1")) == ["t": "unfollow", "id": "s1"] as NSDictionary)
        #expect(try object(.say(rid: 2, id: "s1", text: "hi"))
                == ["t": "say", "rid": 2, "id": "s1", "text": "hi"] as NSDictionary)
        #expect(try object(.stop(rid: 3, id: "s1")) == ["t": "stop", "rid": 3, "id": "s1"] as NSDictionary)
        #expect(try object(.escape(rid: 3, id: "s1")) == ["t": "escape", "rid": 3, "id": "s1"] as NSDictionary)
        #expect(try object(.readDialog(rid: 4, id: "s1")) == ["t": "dialog", "rid": 4, "id": "s1"] as NSDictionary)
        #expect(try object(.choose(rid: 5, id: "s1", ask: "a1.x", n: 2, label: "Yes"))
                == ["t": "choose", "rid": 5, "id": "s1", "ask": "a1.x", "n": 2, "label": "Yes"] as NSDictionary)
        #expect(try object(.choose(rid: 5, id: "s1", ask: "a1.x", n: 4, label: "No", text: "why"))
                == ["t": "choose", "rid": 5, "id": "s1", "ask": "a1.x", "n": 4, "label": "No", "text": "why"] as NSDictionary)
        #expect(try object(.attach(rid: 1, id: "t1", cols: 80, rows: 24, fit: true))
                == ["t": "attach", "rid": 1, "id": "t1", "cols": 80, "rows": 24, "fit": true] as NSDictionary)
        #expect(try object(.attach(rid: 1, id: "t1", cols: 80, rows: 24))
                == ["t": "attach", "rid": 1, "id": "t1", "cols": 80, "rows": 24] as NSDictionary)
        #expect(DeviceMessage.sayLimitBytes == 16384)
        #expect(DeviceMessage.fieldLimitBytes == 4096)
    }

    @Test("say and field text as the host takes them")
    func textsAsTheHostTakesThem() {
        #expect(DeviceMessage.sayText(" a\r\nb\u{1b}[1mc\td ") == "a\nb[1mc\td")
        #expect(DeviceMessage.sayText("a\rb") == "a\nb")
        #expect(DeviceMessage.fieldText("two\nlines\tok\u{7}") == "two lines ok")
    }

    @Test("a session's ask")
    func sessionAsk() throws {
        func state(_ ask: String) throws -> Session {
            let json = #"{"t":"state","projects":[],"resumables":[],"sessions":[{"id":"s1","project":"p","title":"T","claude":true,"state":"waiting","ask":"\#(ask)"}]}"#
            guard case .state(_, let sessions, _, _) = try Self.decode(json) else { throw Failure.notAChat(.unknown(type: "")) }
            return sessions[0]
        }
        let session = try state("a-9")
        #expect(session.ask == "a-9")
        #expect(try state("").ask == nil)
        let back = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        #expect(back.ask == "a-9")
        #expect(back == session)
    }
}
