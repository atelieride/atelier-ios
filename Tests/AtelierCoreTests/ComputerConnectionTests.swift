import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Computer connection: status, state, reconnects, requests")
struct ComputerConnectionTests {
    static let computer = PairedComputer(
        id: UUID(), name: "Studio", platform: "darwin", roomId: String(repeating: "R", count: 43),
        relay: try! RelayEndpoint(validating: "https://relay.example.org", policy: .release),
        hostKey: Data(repeating: 9, count: 32), pairedAt: Date(timeIntervalSince1970: 1_763_800_000))

    static func connection(_ factory: ScriptedLinkFactory, backoff: Backoff = Backoff(base: 0.02, cap: 0.05),
                           saved: (@MainActor (PairedComputer) -> Void)? = nil) -> ComputerConnection {
        ComputerConnection(record: VaultRecord(computer: computer, deviceKey: Data(repeating: 1, count: 32)),
                           factory: factory, deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"),
                           backoff: backoff, requestTimeout: .seconds(2), onComputerChanged: saved ?? { _ in })
    }

    static let projects = [Project(id: "p1", name: "aurora-web", color: 1, open: true)]
    static let sessions = [
        Session(id: "t1", project: "p1", title: "Refactor", claude: true, state: .waiting, waitingFor: .permission, createdAt: 1),
        Session(id: "t2", project: "p1", title: "zsh", claude: false, state: .idle, createdAt: 2),
    ]

    @Test("connects with the pinned host key and the device channel, then goes online with the state")
    func online() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        #expect(link.request.channel.kind == .device(roomId: Self.computer.roomId))
        #expect(link.request.channel.pinnedHostKey == Self.computer.hostKey)
        #expect(link.request.channel.deviceStaticKey == Data(repeating: 1, count: 32))
        #expect(await eventually { link.started })
        #expect(connection.status == .connecting)

        link.emit(.hostPresence(online: false))
        #expect(await eventually { connection.status == .waitingForComputer })
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        #expect(!connection.hasState)
        link.host(.state(projects: Self.projects, sessions: Self.sessions))
        #expect(await eventually { connection.hasState })
        #expect(connection.projects == Self.projects)
        #expect(connection.sessions == Self.sessions)
        #expect(connection.waitingCount == 1)
    }

    @Test("remembers a renamed computer and when it was last reached")
    func persistsName() async throws {
        let factory = ScriptedLinkFactory()
        var saved: [PairedComputer] = []
        let connection = Self.connection(factory) { saved.append($0) }
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline(name: "Studio Pro")
        #expect(await eventually { connection.status == .online })
        #expect(connection.computer.name == "Studio Pro")
        #expect(saved.last?.name == "Studio Pro")
        #expect(saved.last?.lastConnectedAt != nil)
    }

    @Test("retries after a dropped connection, with backoff")
    func retries() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let first = try #require(await factory.link(1))
        first.comeOnline()
        first.host(.state(projects: Self.projects, sessions: Self.sessions))
        #expect(await eventually { connection.hasState })
        first.emit(.closed(.network("lost")))
        #expect(await eventually { if case .retrying = connection.status { true } else { false } })
        // The last state stays visible while reconnecting.
        #expect(connection.sessions == Self.sessions)
        let second = try #require(await factory.link(2))
        second.comeOnline()
        #expect(await eventually { connection.status == .online })
    }

    @Test("stops for good when the computer removed this device, or its identity changed", arguments: [
        (LinkClosure.relay(code: 4401), ComputerConnection.Problem.removed),
        (LinkClosure.hostKeyMismatch, ComputerConnection.Problem.identityChanged),
    ])
    func stops(closure: LinkClosure, problem: ComputerConnection.Problem) async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.emit(.closed(closure))
        #expect(await eventually { connection.status == .stopped(problem) })
        try await Task.sleep(for: .milliseconds(150))
        #expect(factory.links.count == 1)
    }

    @Test("bye: revoked and disabled stop, quitting retries")
    func bye() async throws {
        for (reason, expected) in [(HostMessage.ByeReason.revoked, ComputerConnection.Status.stopped(.removed)),
                                   (.disabled, .stopped(.remoteAccessOff))] {
            let factory = ScriptedLinkFactory()
            let connection = Self.connection(factory)
            connection.start()
            let link = try #require(await factory.link(1))
            link.comeOnline()
            link.host(.bye(reason))
            link.emit(.closed(.relay(code: 4410)))
            #expect(await eventually { connection.status == expected })
        }
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        link.host(.bye(.quitting))
        link.emit(.closed(.relay(code: 4410)))
        #expect(await factory.link(2) != nil)
    }

    @Test("pausing closes the link without retrying; resuming connects again")
    func pause() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        connection.pause()
        #expect(await eventually { link.closed })
        #expect(await eventually { connection.status == .paused })
        try await Task.sleep(for: .milliseconds(120))
        #expect(factory.links.count == 1)
        connection.resume()
        #expect(await factory.link(2) != nil)
    }

    @Test("create answers with the new session's id")
    func create() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        async let created = connection.create(project: "p1", kind: .claude)
        #expect(await eventually { !link.sent.isEmpty })
        guard case .create(let rid, "p1", .claude)? = link.sent.last else {
            Issue.record("expected create, got \(link.sent)")
            return
        }
        link.host(.created(rid: rid, id: "t9"))
        #expect(try await created == "t9")
    }

    @Test("a failed request throws the host's message; a lost connection fails what's pending")
    func requestFailures() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })

        let refused = Task { try await connection.create(project: "p1", kind: .terminal) }
        #expect(await eventually { !link.sent.isEmpty })
        guard case .create(let rid, _, _)? = link.sent.last else { Issue.record("no create"); return }
        link.host(.error(rid: rid, code: .busy, message: "Too many sessions"))
        await #expect(throws: RequestError.host(code: .busy, message: "Too many sessions")) { try await refused.value }

        let lost = Task { try await connection.create(project: "p1", kind: .terminal) }
        #expect(await eventually { link.sent.count == 2 })
        link.emit(.closed(.network("gone")))
        await #expect(throws: RequestError.connectionLost) { try await lost.value }
    }

    @Test("an error with rid 0 (a message that had no rid) leaves pending requests alone")
    func ridZero() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        let created = Task { try await connection.create(project: "p1", kind: .claude) }
        #expect(await eventually { !link.sent.isEmpty })
        guard case .create(let rid, _, _)? = link.sent.last else { Issue.record("no create"); return }
        link.host(.error(rid: 0, code: .invalid, message: "Not attached"))
        link.host(.created(rid: rid, id: "t9"))
        #expect(try await created.value == "t9")
    }

    @Test("requests while offline fail at once")
    func offlineRequest() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        await #expect(throws: RequestError.notConnected) { try await connection.create(project: "p1", kind: .claude) }
    }
}

@MainActor
@Suite("Terminal streams: attach, output, size ownership (protocol §6.2, §6.3)")
struct TerminalStreamTests {
    static func online() async throws -> (ComputerConnection, ScriptedLink, ScriptedLinkFactory) {
        let factory = ScriptedLinkFactory()
        let connection = ComputerConnectionTests.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        return (connection, link, factory)
    }

    final class Sink {
        var events: [TerminalEvent] = []
    }

    @Test("attaches once the view knows its size, then shows the snapshot and the output")
    func attach() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        #expect(link.sent.isEmpty)
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, "t1", 50, 30)? = link.sent.first else {
            Issue.record("expected attach, got \(link.sent)")
            return
        }
        #expect(stream.phase == .attaching)
        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "hello"))
        link.host(.output(id: "t1", data: " world"))
        link.host(.output(id: "t2", data: "not mine"))
        link.host(.ok(rid: rid))
        #expect(await eventually { stream.phase == .live })
        #expect(sink.events == [.reset(TerminalSize(cols: 50, rows: 30), "hello"), .output(" world")])
        #expect(stream.ownsSize)
    }

    @Test("output that arrives before the view is ready is kept for it")
    func buffers() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        stream.setViewSize(TerminalSize(cols: 40, rows: 20))
        #expect(await eventually { !link.sent.isEmpty })
        link.host(.snapshot(id: "t1", cols: 40, rows: 20, data: "a"))
        link.host(.output(id: "t1", data: "b"))
        #expect(await eventually { stream.pendingEventCount == 2 })
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        #expect(sink.events == [.reset(TerminalSize(cols: 40, rows: 20), "a"), .output("b")])
    }

    @Test("another view taking the size shows it scaled; typing or Fit to iPhone takes it back")
    func sizeOwnership() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        link.host(.size(id: "t1", cols: 120, rows: 40))
        #expect(await eventually { !stream.ownsSize })
        #expect(stream.hostSize == TerminalSize(cols: 120, rows: 40))
        #expect(sink.events.last == .resize(TerminalSize(cols: 120, rows: 40), owned: false))

        // The view resizing while it doesn't own the size sends nothing.
        stream.setViewSize(TerminalSize(cols: 50, rows: 20))
        try await Task.sleep(for: .milliseconds(30))
        #expect(link.sent.count == 1)

        // Typing takes the size back (§6.3). The host would restore the last size it was told, so the device first
        // says its current one.
        stream.send("x")
        #expect(await eventually { link.sent.count == 3 })
        #expect(Array(link.sent.suffix(2)) == [.resize(id: "t1", cols: 50, rows: 20), .input(id: "t1", data: "x")])
        #expect(stream.ownsSize)
        #expect(sink.events.last == .resize(TerminalSize(cols: 50, rows: 20), owned: true))

        link.host(.size(id: "t1", cols: 100, rows: 30))
        #expect(await eventually { !stream.ownsSize })
        stream.takeSize()
        #expect(await eventually { link.sent.last == .resize(id: "t1", cols: 50, rows: 20) })
        #expect(stream.ownsSize)
        #expect(sink.events.last == .resize(TerminalSize(cols: 50, rows: 20), owned: true))
    }

    @Test("a snapshot that comes on its own (the terminal daemon reconnected) redraws the screen")
    func unsolicitedSnapshot() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        // The Mac's order: snapshot, ok, then output.
        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "one"))
        link.host(.ok(rid: rid))
        link.host(.output(id: "t1", data: "+"))
        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "two"))
        #expect(await eventually { sink.events.count == 3 })
        #expect(sink.events == [.reset(TerminalSize(cols: 50, rows: 30), "one"), .output("+"),
                                .reset(TerminalSize(cols: 50, rows: 30), "two")])
        #expect(stream.phase == .live)
    }

    @Test("resizing the view while owning the size tells the host")
    func resize() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        stream.setViewSize(TerminalSize(cols: 50, rows: 18))
        #expect(await eventually { link.sent.last == .resize(id: "t1", cols: 50, rows: 18) })
        stream.setViewSize(TerminalSize(cols: 50, rows: 18))
        try await Task.sleep(for: .milliseconds(30))
        #expect(link.sent.count == 2)
    }

    @Test("closing detaches; exit ends the stream")
    func detachAndExit() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        link.host(.exit(id: "t1"))
        #expect(await eventually { stream.phase == .ended })
        #expect(sink.events.last == .ended)
        connection.closeTerminal(stream)
        #expect(await eventually { link.sent.last == .detach(id: "t1") })
    }

    @Test("a session the host doesn't know fails the attach")
    func notFound() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("gone")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        link.host(.error(rid: rid, code: .notFound, message: "No such terminal"))
        #expect(await eventually { stream.phase == .failed("No such terminal") })
    }

    @Test("after a reconnect the open terminal attaches again and gets a fresh snapshot")
    func reattach() async throws {
        let (connection, first, factory) = try await Self.online()
        let stream = connection.openTerminal("t1")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !first.sent.isEmpty })
        first.emit(.closed(.network("lost")))
        #expect(await eventually { stream.phase == .waiting })
        let second = try #require(await factory.link(2))
        second.comeOnline()
        #expect(await eventually { second.sent.first.map { if case .attach(_, "t1", 50, 30) = $0 { true } else { false } } ?? false })
    }
}
