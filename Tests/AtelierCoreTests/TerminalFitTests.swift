import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Open Terminal: a fitted attach")
struct TerminalFitTests {
    static let size = TerminalSize(cols: 50, rows: 30)

    final class Sink {
        var events: [TerminalEvent] = []
    }

    /// An online connection that has listed its sessions (t1 Claude, t2 a plain terminal). With `follows`, its
    /// Atelier also answered a `follow`, which is how a phone learns that it knows conversations.
    static func online(follows: Bool, unsupported: Bool = false) async throws -> (ComputerConnection, ScriptedLink, ScriptedLinkFactory) {
        let (connection, link, factory) = try await ConversationStreamTests.online()
        link.host(.state(projects: ComputerConnectionTests.projects, sessions: ComputerConnectionTests.sessions,
                         resumables: []))
        #expect(await eventually { connection.sessions.count == 2 })
        if unsupported {
            _ = connection.openConversation("t1")
            let follow = try await ConversationStreamTests.follow(1, on: link)
            link.host(.error(rid: follow.rid, code: .invalid, message: "This message is not one Atelier understands."))
            #expect(await eventually { connection.conversationSupport == .unsupported })
        } else if follows {
            let conversation = connection.openConversation("t1")
            let follow = try await ConversationStreamTests.follow(1, on: link)
            link.host(.error(rid: follow.rid, code: .failed, message: "The conversation can't be read. Open the terminal."))
            #expect(await eventually { connection.conversationSupport == .supported })
            #expect(conversation.phase != .live)
        }
        return (connection, link, factory)
    }

    static func attaches(_ link: ScriptedLink) -> [DeviceMessage] {
        link.sent.filter { if case .attach = $0 { true } else { false } }
    }

    static func resizes(_ link: ScriptedLink) -> [DeviceMessage] {
        link.sent.filter { if case .resize = $0 { true } else { false } }
    }

    @Test("a Claude session of a computer that follows attaches fitted and leaves the size alone")
    func fittedForAHostThatFollows() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1", fit: true)
        #expect(stream.fit)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        guard case .attach(_, "t1", 50, 30, true)? = Self.attaches(link).first else {
            Issue.record("expected a fitted attach, got \(Self.attaches(link))")
            return
        }
        #expect(!stream.ownsSize)
        #expect(stream.hostSize == nil)

        // A rotation or keyboard before the snapshot must not resize the computer.
        stream.setViewSize(TerminalSize(cols: 50, rows: 20))
        try await Task.sleep(for: .milliseconds(30))
        #expect(Self.resizes(link).isEmpty)

        link.host(.snapshot(id: "t1", cols: 120, rows: 40, data: "hello"))
        #expect(await eventually { stream.hostSize == TerminalSize(cols: 120, rows: 40) })
        #expect(!stream.ownsSize)
    }

    @Test("a computer that never answered follow is not asked to fit")
    func notForAnUnknownHost() async throws {
        let (connection, link, _) = try await Self.online(follows: false)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        guard case .attach(_, "t1", 50, 30, false)? = Self.attaches(link).first else {
            Issue.record("expected a plain attach, got \(Self.attaches(link))")
            return
        }
        #expect(stream.ownsSize)
    }

    @Test("a plain terminal never fits")
    func notForAPlainTerminal() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t2", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        guard case .attach(_, "t2", 50, 30, false)? = Self.attaches(link).first else {
            Issue.record("expected a plain attach, got \(Self.attaches(link))")
            return
        }
        #expect(stream.ownsSize)
    }

    @Test("a terminal opened without asking to fit attaches plain")
    func notAskedNotFitted() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1")
        #expect(!stream.fit)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        guard case .attach(_, "t1", 50, 30, false)? = Self.attaches(link).first else {
            Issue.record("expected a plain attach, got \(Self.attaches(link))")
            return
        }
    }

    @Test("typing takes the size: the host restores the attach's size, so no resize goes first")
    func typingTakesTheSize() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1", fit: true)
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        link.host(.snapshot(id: "t1", cols: 120, rows: 40, data: "hello"))
        #expect(await eventually { stream.hostSize == TerminalSize(cols: 120, rows: 40) })

        stream.send("x")
        #expect(await eventually { link.sent.contains(.input(id: "t1", data: "x")) })
        #expect(Self.resizes(link).isEmpty)
        #expect(stream.ownsSize)
        #expect(sink.events.last == .resize(Self.size, owned: true))
    }

    @Test("a reconnect to the same Atelier attaches fitted again")
    func aReconnectKeepsItFitted() async throws {
        let (connection, link, factory) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })

        link.emit(.closed(.network("lost")))
        let next = try #require(await factory.link(2))
        next.comeOnline()
        #expect(await eventually { !Self.attaches(next).isEmpty })
        guard case .attach(_, "t1", 50, 30, true)? = Self.attaches(next).first else {
            Issue.record("expected a fitted attach, got \(Self.attaches(next))")
            return
        }
        #expect(!stream.ownsSize)
    }

    @Test("a computer that doesn't know conversations is not asked to fit")
    func notForAnUnsupportedHost() async throws {
        let (connection, link, _) = try await Self.online(follows: false, unsupported: true)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        guard case .attach(_, "t1", 50, 30, false)? = Self.attaches(link).first else {
            Issue.record("expected a plain attach, got \(Self.attaches(link))")
            return
        }
    }

    @Test("a view size that changed before the first key is sent once, before the input")
    func theSizeIsSentOnceWhenTyping() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        link.host(.snapshot(id: "t1", cols: 120, rows: 40, data: "hello"))
        #expect(await eventually { stream.hostSize == TerminalSize(cols: 120, rows: 40) })
        let moved = TerminalSize(cols: 50, rows: 20)
        stream.setViewSize(moved)
        stream.send("x")
        stream.send("y")
        #expect(await eventually { link.sent.contains(.input(id: "t1", data: "y")) })
        let after = Array(link.sent.drop { if case .attach = $0 { false } else { true } }.dropFirst())
        #expect(after == [.resize(id: "t1", cols: 50, rows: 20), .input(id: "t1", data: "x"),
                          .input(id: "t1", data: "y")])
    }

    @Test("the newest request decides the fit of a stream that isn't attached yet")
    func theNewestRequestDecidesWhileWaiting() async throws {
        let (connection, _, _) = try await Self.online(follows: true)
        let plain = connection.openTerminal("t1")
        #expect(!plain.fit)
        #expect(connection.openTerminal("t1", fit: true) === plain)
        #expect(plain.fit)
        #expect(connection.openTerminal("t1") === plain)
        #expect(!plain.fit)
    }

    @Test("asked fitted while attached plain, it attaches again fitted and the computer keeps its size")
    func attachedPlainThenFitted() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1")
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        #expect(stream.ownsSize)

        #expect(connection.openTerminal("t1", fit: true) === stream)
        #expect(await eventually { Self.attaches(link).count == 2 })
        #expect(link.sent.contains(.detach(id: "t1")))
        guard case .attach(_, "t1", 50, 30, true)? = Self.attaches(link).last else {
            Issue.record("expected a fitted attach, got \(Self.attaches(link))")
            return
        }
        #expect(!stream.ownsSize)
        #expect(stream.phase == .attaching)
    }

    @Test("asked plain while attached fitted, it stays fitted")
    func attachedFittedThenPlain() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })

        #expect(connection.openTerminal("t1") === stream)
        try await Task.sleep(for: .milliseconds(30))
        #expect(Self.attaches(link).count == 1)
        #expect(stream.fit)
        #expect(!stream.ownsSize)
    }
}
