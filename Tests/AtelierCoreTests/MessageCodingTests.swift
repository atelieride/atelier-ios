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
        guard case .state(let projects, let sessions) = try Self.decode(json) else {
            Issue.record("not a state message")
            return
        }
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
        {"t":"state","projects":[{"id":"p","name":"n","color":9,"open":true,"icon":"star"}],
         "sessions":[{"id":"s","project":"p","title":"t","claude":true,"state":"dreaming","createdAt":1,"tokens":5}],
         "devices":[]}
        """#
        guard case .state(let projects, let sessions) = try Self.decode(json) else {
            Issue.record("not a state message")
            return
        }
        #expect(projects[0].color == nil, "a color outside 1…8 is no color")
        #expect(sessions[0].state == .unknown("dreaming"))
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
    }
}
