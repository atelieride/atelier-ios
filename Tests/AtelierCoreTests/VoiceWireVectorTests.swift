import Foundation
import Testing
@testable import AtelierCore

/// Atelier's voice wire vectors (Tests/Fixtures/voice-wire-vectors.json, from Atelier's tests/support/voice-vectors.ts):
/// every voice message this app sends is one the computer accepts, byte for byte as JSON, and what the computer sends
/// (voice views, the speech helper's commands) reads here; the commands a phone must refuse never come out as one.
@Suite("Voice on the wire, against the Mac side's vectors", .enabled(if: Fixtures.url("voice-wire-vectors.json") != nil,
                                                                    "voice-wire-vectors.json not provided"))
struct VoiceWireVectorTests {
    static func vectors() throws -> NSDictionary {
        try #require(Fixtures.json("voice-wire-vectors.json") as? NSDictionary)
    }

    static func list(_ path: String...) throws -> [Any] {
        var node: Any = try vectors()
        for key in path { node = try #require((node as? NSDictionary)?[key], "no \(path.joined(separator: "."))") }
        return try #require(node as? [Any])
    }

    static func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
    }

    static func object(_ data: Data) throws -> NSObject {
        try #require(JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? NSObject)
    }

    /// The vectors' accepted device messages, in their order, as this app makes them.
    static let deviceMessages: [DeviceMessage] = [
        .voiceStart(rid: 1, id: "t1"),
        .voiceStart(rid: 2, id: "t1", resume: true),
        .voiceStop,
        .voiceMute(true),
        .voiceMute(false),
        .voiceHold(true),
        .voiceHush,
        .voiceChoose(n: 1, key: VoiceDialogKey(ask: "w7", page: "Ab3-x_9Z")),
        .voiceChoose(n: 9, key: VoiceDialogKey(ask: nil, page: "")),
        .speech(.ready(locale: "it-IT")),
        .speech(.listening),
        .speech(.mic(device: "AirPods Pro", rate: 24000, voiceProcessing: true)),
        .speech(.speechStart),
        .speech(.volatile(text: "controlla i costi")),
        .speech(.utterance(text: "Controlla i costi.", speechEnd: 123456.5, finalizeMs: 42)),
        .speech(.playing(id: "r1")),
        .speech(.played(id: "cue-unmute")),
        .speech(.muted(true, by: .system)),
        .speech(.muted(false, by: .app)),
        .speech(.assets(locale: "it-IT", state: .installing, progress: 0.25)),
        .speech(.assets(locale: "it-IT", state: .installed, progress: nil)),
        .speech(.stopped(cancelled: false)),
        .speech(.voices([SpeechVoice(id: "com.apple.voice.premium.it-IT.Federica", name: "Federica", lang: "it-IT")])),
        .speech(.error(code: .micDenied, text: "The microphone is off for Atelier.", locale: nil)),
        .speech(.error(code: .assetsMissing, text: "No space for the model.", locale: "it-IT"))
    ]

    @Test("each voice message this app sends is exactly one the computer accepts")
    func deviceMessagesMatch() throws {
        let accepted = try Self.list("device", "accepted")
        #expect(accepted.count == Self.deviceMessages.count)
        for (message, vector) in zip(Self.deviceMessages, accepted) {
            let sent = try Self.object(message.encoded())
            #expect(sent == (vector as? NSObject), "\(message)")
        }
    }

    @Test("the speech events a phone sends read back as the same events")
    func speechEventsRoundTrip() throws {
        for message in Self.deviceMessages {
            guard case .speech(let event) = message else { continue }
            let data = try JSONEncoder().encode(event)
            #expect(try JSONDecoder().decode(SpeechEvent.self, from: data) == event)
        }
    }

    @Test("every speech command a phone acts on reads, and writes back as the computer sent it")
    func speechCommandsRead() throws {
        let accepted = try Self.list("host", "speech", "accepted")
        var kinds: Set<String> = []
        for vector in accepted {
            let message = try HostMessage.decode(Self.json(vector))
            guard case .speech(let command) = message else {
                Issue.record("not a speech command: \(vector)")
                continue
            }
            kinds.insert(command.type)
            let sent = try #require((vector as? NSDictionary)?["c"] as? NSObject)
            #expect(try Self.object(JSONEncoder().encode(command)) == sent, "\(command)")
        }
        #expect(kinds == ["prepare", "start", "context", "stop", "cancel", "mute", "unmute", "play", "playEnd",
                          "stopPlayback", "say", "voices"])
    }

    @Test("a speech command a phone must refuse is no command, and the message doesn't end the link")
    func speechCommandsRefused() throws {
        let refused = try Self.list("host", "speech", "refused")
        #expect(!refused.isEmpty)
        for vector in refused {
            let message = try HostMessage.decode(Self.json(vector))
            #expect(message == .unknown(type: "speech"), "\(vector)")
        }
    }

    @Test("voice views read whole: the session, the dialog, the phone's name, paused, and off as nil")
    func voiceViews() throws {
        let views = try Self.list("host", "voice").map { try HostMessage.decode(Self.json($0)) }.map { message -> VoiceView?? in
            guard case .voice(let view) = message else { return .none }
            return .some(view)
        }
        #expect(views.allSatisfy { $0 != nil }, "every vector is a voice message")
        let on = views.compactMap { $0 ?? nil }
        #expect(views.contains { $0 == .some(nil) }, "off is a nil view")
        #expect(Set(on.map(\.phase)) == [.starting, .listening, .hearing, .thinking, .speaking])
        let starting = try #require(on.first)
        #expect(starting.phase == .starting && starting.firstRun && starting.id == "t1" && starting.title == "Alfa")
        #expect(starting.device == "Test iPhone")
        let permission = try #require(on.first { $0.dialog?.wait == "permission" })
        #expect(permission.state == .dialog)
        #expect(permission.saying == 0..<24)
        let dialog = try #require(permission.dialog)
        #expect(dialog.title == "Bash command\nnpm test")
        #expect(dialog.question == "Do you want to proceed?")
        #expect(dialog.spoken == "Esegue npm test.")
        #expect(dialog.options.map(\.n) == [1, 2, 3])
        #expect(dialog.options.map(\.field) == [false, false, true])
        #expect(dialog.key == VoiceDialogKey(ask: "w7", page: "Ab3-x_9Z"))
        let question = try #require(on.first { $0.dialog?.wait == "question" })
        #expect(question.dialog?.several == true)
        #expect(question.dialog?.key == VoiceDialogKey(ask: nil, page: "Zz9-Yy8_"))
        #expect(on.contains { $0.muted && $0.halfDuplex })
        #expect(on.contains { $0.fellBack && $0.saying == 6..<6 && $0.device == nil })
        #expect(on.contains { $0.paused && $0.device == "Test iPhone" })
        #expect(on.contains { $0.error == "Voice moved to “Test iPhone”." })
        #expect(on.contains { $0.id == nil && $0.state == .ended })
    }

    @Test("where the voice is in its words never runs past them: a range past the caption is cut to it")
    func sayingInsideTheWords() throws {
        func saying(from: Int, to: Int) throws -> Range<Int>? {
            let json = #"{"t":"voice","view":{"phase":"speaking","id":"t1","title":"Alfa","claude":"Ciao.","saying":"#
                + #"{"from":\#(from),"to":\#(to)}}}"#
            guard case .voice(let view?) = try HostMessage.decode(Data(json.utf8)) else { return nil }
            return view.saying
        }
        #expect(try saying(from: 2, to: 4) == 2..<4)
        #expect(try saying(from: 2, to: 40) == 2..<5)
        #expect(try saying(from: 9, to: 12) == 5..<5)
    }

    @Test("a voice view this version can't read is no message, and a newer field is ignored")
    func voiceViewTolerance() throws {
        #expect(try HostMessage.decode(Data(#"{"t":"voice","view":42}"#.utf8)) == .unknown(type: "voice"))
        let newer = #"""
        {"t":"voice","view":{"phase":"listening","id":"t1","title":"Alfa","muted":false,"state":"idle","you":"",
        "claude":"","dialog":null,"error":null,"firstRun":false,"glow":3}}
        """#
        guard case .voice(let view?) = try HostMessage.decode(Data(newer.utf8)) else {
            Issue.record("a view with a newer field didn't read")
            return
        }
        #expect(view.phase == .listening && !view.paused && view.device == nil)
    }
}
