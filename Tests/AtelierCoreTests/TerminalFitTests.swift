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

    /// Everything the connection posted so far has reached the link: a message posted now comes after it, in order.
    static func flushed(_ connection: ComputerConnection, _ link: ScriptedLink) async {
        let marker = DeviceMessage.unfollow(id: "marker-\(UUID().uuidString)")
        connection.send(marker)
        #expect(await eventually { link.sent.contains(marker) })
    }

    /// t1's conversation followed on `link`, its follow answered with a page.
    static func followed(_ connection: ComputerConnection, on link: ScriptedLink, number: Int = 1) async throws
        -> ConversationStream {
        let conversation = connection.openConversation("t1")
        let follow = try await ConversationStreamTests.follow(number, on: link)
        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1",
                                   entries: ConversationStreamTests.replies(1...2), start: true)))
        #expect(await eventually { conversation.phase == .live })
        return conversation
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
        await Self.flushed(connection, link)
        #expect(Self.resizes(link).isEmpty)

        link.host(.snapshot(id: "t1", cols: 120, rows: 40, data: "hello"))
        #expect(await eventually { stream.hostSize == TerminalSize(cols: 120, rows: 40) })
        #expect(!stream.ownsSize)
    }

    @Test("a computer whose Atelier hasn't answered a follow is asked one first: fitted if it knows them, plain if not",
          arguments: [true, false])
    func anUnknownHostIsAskedFirst(knows: Bool) async throws {
        let (connection, link, _) = try await Self.online(follows: false)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        let ask = try await ConversationStreamTests.follow(1, on: link)
        #expect(ask.id == "t1")
        #expect(ask.before == nil)
        await Self.flushed(connection, link)
        #expect(Self.attaches(link).isEmpty, "attached before the computer said: \(Self.attaches(link))")
        if knows {
            link.host(.chat(ChatUpdate(id: "t1", rid: ask.rid, conversation: "c1",
                                       entries: ConversationStreamTests.replies(1...2))))
        } else {
            link.host(.error(rid: ask.rid, code: .invalid, message: "This message is not one Atelier understands."))
        }
        #expect(await eventually { !Self.attaches(link).isEmpty })
        guard case .attach(_, "t1", 50, 30, let fit)? = Self.attaches(link).first else {
            Issue.record("expected one attach, got \(Self.attaches(link))")
            return
        }
        #expect(fit == knows)
        #expect(stream.ownsSize == !knows)
        #expect(connection.conversationSupport == (knows ? .supported : .unsupported))
        // Asked only to learn that: the computer doesn't go on following the session for it.
        if knows { #expect(await eventually { link.sent.contains(.unfollow(id: "t1")) }) }
    }

    @Test("the follow that asks never stops a conversation's own, and one left unanswered is asked again")
    func theAskLeavesTheConversationAlone() async throws {
        let (connection, link, _) = try await Self.online(follows: false)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        let ask = try await ConversationStreamTests.follow(1, on: link)
        // The conversation opens meanwhile: its own follow, answered after the one that asked.
        let conversation = connection.openConversation("t1")
        let own = try await ConversationStreamTests.follow(2, on: link)
        link.host(.chat(ChatUpdate(id: "t1", rid: ask.rid, conversation: "c1",
                                   entries: ConversationStreamTests.replies(1...2))))
        link.host(.chat(ChatUpdate(id: "t1", rid: own.rid, conversation: "c1",
                                   entries: ConversationStreamTests.replies(1...2))))
        #expect(await eventually { conversation.phase == .live && !Self.attaches(link).isEmpty })
        await Self.flushed(connection, link)
        #expect(!link.sent.contains(.unfollow(id: "t1")), "the conversation's follow was stopped")
        guard case .attach(_, "t1", 50, 30, true)? = Self.attaches(link).first else {
            Issue.record("expected a fitted attach, got \(Self.attaches(link))")
            return
        }

        // Nothing answers: once the request times out, the computer is asked again, and the terminal still waits.
        let (other, next, _) = try await Self.online(follows: false)
        let waiting = other.openTerminal("t1", fit: true)
        waiting.setViewSize(Self.size)
        let first = try await ConversationStreamTests.follow(1, on: next)
        // The test connection's requests time out after 2 s.
        #expect(await eventually(timeout: .seconds(6)) { ConversationStreamTests.follows(next).count == 2 })
        let again = try await ConversationStreamTests.follow(2, on: next)
        #expect(again.rid != first.rid)
        #expect(again.id == "t1")
        #expect(Self.attaches(next).isEmpty)
        #expect(waiting.phase == .waiting)
    }

    @Test("after a reconnect to an updated Atelier, a fitted terminal waits for the follow's answer: never plain")
    func anUpdatedAtelierAnswersBeforeTheAttach() async throws {
        let (connection, link, factory) = try await Self.online(follows: false)
        _ = try await Self.followed(connection, on: link)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { Self.attaches(link).count == 1 })

        // Atelier was updated on the computer: what its version knows is asked again.
        link.emit(.closed(.network("lost")))
        let next = try #require(await factory.link(2))
        next.emit(.hostPresence(online: true))
        next.host(.welcome(host: HostInfo(name: "Studio", platform: "darwin", app: "2.5.0"), room: nil))
        let follow = try await ConversationStreamTests.follow(1, on: next)
        await Self.flushed(connection, next)
        #expect(connection.conversationSupport == .unknown)
        #expect(Self.attaches(next).isEmpty, "attached before the follow answered: \(Self.attaches(next))")

        next.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1",
                                   entries: ConversationStreamTests.replies(1...2), start: true)))
        #expect(await eventually { !Self.attaches(next).isEmpty })
        await Self.flushed(connection, next)
        #expect(Self.attaches(next).count == 1)
        guard case .attach(_, "t1", 50, 30, true)? = Self.attaches(next).first else {
            Issue.record("expected a fitted attach, got \(Self.attaches(next))")
            return
        }
        #expect(!stream.ownsSize)
        #expect(Self.resizes(next).isEmpty)
    }

    @Test("kept at the computer's size, the terminal reports no taps or drags until the person types or fits")
    func noMouseUntilTypingOrFit() async throws {
        let (connection, link, factory) = try await Self.online(follows: true)
        let typed = connection.openTerminal("t1", fit: true)
        typed.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        link.host(.snapshot(id: "t1", cols: 120, rows: 40, data: "hello"))
        #expect(await eventually { typed.hostSize == TerminalSize(cols: 120, rows: 40) })
        // A tap or a wheel notch is input, and input takes the size: none goes while nobody typed.
        #expect(!typed.reportsMouse)
        typed.send("x")
        #expect(typed.reportsMouse)

        // Attached again fitted after a reconnect: nothing typed there yet.
        link.emit(.closed(.network("lost")))
        let next = try #require(await factory.link(2))
        next.comeOnline()
        #expect(await eventually { !Self.attaches(next).isEmpty })
        next.host(.snapshot(id: "t1", cols: 120, rows: 40, data: "hello"))
        #expect(await eventually { typed.hostSize == TerminalSize(cols: 120, rows: 40) && !typed.ownsSize })
        #expect(!typed.reportsMouse)
        // Fit to iPhone takes the size: taps and drags go from then on.
        typed.takeSize()
        #expect(typed.reportsMouse)

        // A terminal attached plain owns its size from the start: it reports, even once a window takes it back.
        let plain = connection.openTerminal("t2")
        plain.setViewSize(Self.size)
        #expect(await eventually { Self.attaches(next).count == 2 })
        #expect(plain.reportsMouse)
        next.host(.size(id: "t2", cols: 120, rows: 40))
        #expect(await eventually { !plain.ownsSize })
        #expect(plain.reportsMouse)
    }

    @Test("typed into, then an Atelier window takes the size back: view-only again, and typing still goes")
    func viewOnlyAgainOnceAWindowTakesTheSizeBack() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        link.host(.snapshot(id: "t1", cols: 120, rows: 40, data: "hello"))
        #expect(await eventually { stream.hostSize == TerminalSize(cols: 120, rows: 40) })
        stream.send("x")
        #expect(stream.ownsSize)
        #expect(stream.reportsMouse)

        // Someone types in the Atelier window: the computer has its size again, and a tap or a drag here would take
        // it from them (a click or a wheel notch is input).
        link.host(.size(id: "t1", cols: 120, rows: 40))
        #expect(await eventually { !stream.ownsSize })
        #expect(!stream.reportsMouse)

        // Typing is the person's choice: it still goes, and takes the size.
        stream.send("y")
        #expect(await eventually { link.sent.contains(.input(id: "t1", data: "y")) })
        #expect(stream.ownsSize)
        #expect(stream.reportsMouse)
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

    /// What the link carried after the attach, the attach itself left out.
    static func afterAttach(_ link: ScriptedLink) -> [DeviceMessage] {
        Array(link.sent.drop { if case .attach = $0 { false } else { true } }.dropFirst())
    }

    /// t1 attached fitted at `size`, its snapshot in at the computer's 120×40.
    static func fittedAtTheComputersSize(_ connection: ComputerConnection, _ link: ScriptedLink) async
        -> TerminalStream {
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        link.host(.snapshot(id: "t1", cols: 120, rows: 40, data: "hello"))
        #expect(await eventually { stream.hostSize == TerminalSize(cols: 120, rows: 40) })
        return stream
    }

    @Test("typing takes the size, and says so with a resize before the input")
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
        #expect(Self.afterAttach(link) == [.resize(id: "t1", cols: 50, rows: 30), .input(id: "t1", data: "x")])
        #expect(stream.ownsSize)
        #expect(sink.events.last == .resize(Self.size, owned: true))
    }

    /// Full-screen Claude Code turns focus reporting on, so the snapshot does too: the phone's terminal answers it
    /// with a focus report the moment it is drawn. Taken for typing, that report made the phone draw the terminal at
    /// its own size while the computer kept its own, and every wheel notch then had Claude redraw at the computer's
    /// width into the phone's narrower one.
    @Test("the terminal's own answers never take the size: while the phone only looks they stay on the phone",
          arguments: ["\u{1b}[I", "\u{1b}[O", "\u{1b}[12;40R", "\u{1b}[?1;2c", "\u{1b}[?2026;2$y",
                      "\u{1b}]11;rgb:0808/0808/0f0f\u{1b}\\"])
    func answersNeverTakeTheSize(answer: String) async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = await Self.fittedAtTheComputersSize(connection, link)
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        // The screen kept for a view arrives with the sink: only what follows counts.
        sink.events = []

        stream.send(answer)
        await Self.flushed(connection, link)
        #expect(!stream.ownsSize)
        #expect(!stream.reportsMouse)
        #expect(sink.events.isEmpty, "the terminal changed size: \(sink.events)")
        #expect(Self.resizes(link).isEmpty)
        // An Atelier window shows the session and answers its program: nothing goes from a phone that only looks.
        #expect(!link.sent.contains(.input(id: "t1", data: answer)))
    }

    @Test("a key that types nothing (an arrow, Esc, Tab) takes the size with a resize first",
          arguments: ["\u{1b}[A", "\u{1b}", "\t"])
    func aKeyTakesTheSizeWithAResize(key: String) async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = await Self.fittedAtTheComputersSize(connection, link)

        stream.send(key)
        #expect(await eventually { link.sent.contains(.input(id: "t1", data: key)) })
        #expect(Self.afterAttach(link) == [.resize(id: "t1", cols: 50, rows: 30), .input(id: "t1", data: key)])
        #expect(stream.ownsSize)
        #expect(stream.reportsMouse)
    }

    @Test("an Atelier window took the size back: the next key says the size again, and the terminal's answers go without taking it")
    func aWindowTookTheSizeBack() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t2")
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        link.host(.snapshot(id: "t2", cols: 50, rows: 30, data: "hello"))
        #expect(await eventually { stream.hostSize == Self.size && stream.ownsSize })
        link.host(.size(id: "t2", cols: 120, rows: 40))
        #expect(await eventually { !stream.ownsSize })

        // Attached plain, the phone isn't only looking: its terminal answers its program, as a window's does.
        stream.send("\u{1b}[I")
        #expect(await eventually { link.sent.contains(.input(id: "t2", data: "\u{1b}[I")) })
        #expect(!stream.ownsSize)
        #expect(Self.resizes(link).isEmpty)

        stream.send("\u{1b}[A")
        #expect(await eventually { link.sent.contains(.input(id: "t2", data: "\u{1b}[A")) })
        #expect(Self.afterAttach(link) == [.input(id: "t2", data: "\u{1b}[I"), .resize(id: "t2", cols: 50, rows: 30),
                                          .input(id: "t2", data: "\u{1b}[A")])
        #expect(stream.ownsSize)
    }

    /// An Atelier that doesn't know a terminal's size (one no window has drawn since it started) answers a fitted
    /// attach with the phone's own size while the terminal keeps another: the phone draws at its size, so it gives
    /// the computer that size at once, and the program redraws at it before anything is touched.
    @Test("a fitted attach answered at the phone's own size: the phone tells the computer its size at once")
    func aFittedSnapshotAtThePhonesSize() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "hello"))
        #expect(await eventually { stream.hostSize == Self.size })
        #expect(stream.ownsSize)
        #expect(await eventually { Self.resizes(link) == [.resize(id: "t1", cols: 50, rows: 30)] })
        #expect(!link.sent.contains { if case .input = $0 { true } else { false } })

        // The computer has it now: typing sends no other.
        stream.send("x")
        stream.send("y")
        #expect(await eventually { link.sent.contains(.input(id: "t1", data: "y")) })
        #expect(Self.afterAttach(link) == [.resize(id: "t1", cols: 50, rows: 30), .input(id: "t1", data: "x"),
                                          .input(id: "t1", data: "y")])
    }

    @Test("typed into, then a window takes the size back: the terminal's answers stay on the phone again, and the next key says the size")
    func answersStayOnceAWindowTakesTheSizeBack() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = await Self.fittedAtTheComputersSize(connection, link)
        stream.send("x")
        #expect(await eventually { link.sent.contains(.input(id: "t1", data: "x")) })
        #expect(stream.ownsSize)

        link.host(.size(id: "t1", cols: 120, rows: 40))
        #expect(await eventually { !stream.ownsSize })
        stream.send("\u{1b}[I")
        #expect(!stream.ownsSize)
        #expect(!stream.reportsMouse)

        stream.send("\u{1b}[A")
        #expect(await eventually { link.sent.contains(.input(id: "t1", data: "\u{1b}[A")) })
        #expect(Self.afterAttach(link) == [.resize(id: "t1", cols: 50, rows: 30), .input(id: "t1", data: "x"),
                                          .resize(id: "t1", cols: 50, rows: 30), .input(id: "t1", data: "\u{1b}[A")])
        #expect(stream.ownsSize)
    }

    /// The view changed while the attach was on its way (the keyboard, a rotation), and an Atelier that doesn't know
    /// the terminal's size answers with the size the attach asked for: the phone gives the computer its view's size now.
    @Test("a fitted attach answered at the size it asked, the view changed meanwhile: the phone tells the computer its view's size at once")
    func aFittedSnapshotAtTheAskedSizeAfterTheViewChanged() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = connection.openTerminal("t1", fit: true)
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        let shorter = TerminalSize(cols: 50, rows: 20)
        stream.setViewSize(shorter)
        await Self.flushed(connection, link)
        #expect(Self.resizes(link).isEmpty)

        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "hello"))
        #expect(await eventually { Self.resizes(link) == [.resize(id: "t1", cols: 50, rows: 20)] })
        #expect(!link.sent.contains { if case .input = $0 { true } else { false } })
        #expect(stream.ownsSize)
        #expect(stream.reportsMouse)
        #expect(stream.hostSize == shorter)
        #expect(sink.events.last == .resize(shorter, owned: true))
    }

    /// The Atelier window that had the terminal closes while the phone only looks: Atelier gives the terminal the size
    /// the phone's attach asked for, which the keyboard may have changed since. Taking the size from that would race
    /// a window that takes it back at the same moment (a tab moved from a pop-out, a pane divider dragged through that
    /// size): the phone stays looking, Fit to iPhone shown, until a key or that tap.
    @Test("the window gone, Atelier gives back the size the phone attached at: the phone keeps only looking and sends nothing")
    func theWindowGoneLeavesThePhoneLooking() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = await Self.fittedAtTheComputersSize(connection, link)
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        // The keyboard came up: a shorter view. The phone only looks, so the computer isn't told.
        stream.setViewSize(TerminalSize(cols: 50, rows: 20))

        link.host(.size(id: "t1", cols: 50, rows: 30))
        #expect(await eventually { stream.hostSize == Self.size })
        await Self.flushed(connection, link)
        #expect(Self.resizes(link).isEmpty)
        #expect(!stream.ownsSize)
        #expect(!stream.reportsMouse)
        #expect(sink.events.last == .resize(Self.size, owned: false))
    }

    /// The size an attach asked for tells an Atelier that doesn't know the terminal's size only until the computer
    /// names another: a snapshot still on its way from before (a reattach) that happens to name it then is old news,
    /// and the window that has the terminal keeps it.
    @Test("a window has the size: a late snapshot at the size the attach asked for takes nothing, and the phone keeps looking")
    func aLateSnapshotAtTheAskedSizeAfterAWindowTookIt() async throws {
        let (connection, link, _) = try await Self.online(follows: true)
        let stream = await Self.fittedAtTheComputersSize(connection, link)
        // The keyboard came up: a shorter view. The phone only looks, so the computer isn't told.
        stream.setViewSize(TerminalSize(cols: 50, rows: 20))
        link.host(.size(id: "t1", cols: 120, rows: 44))
        #expect(await eventually { stream.hostSize == TerminalSize(cols: 120, rows: 44) })

        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "hello"))
        #expect(await eventually { stream.hostSize == Self.size })
        await Self.flushed(connection, link)
        #expect(Self.resizes(link).isEmpty, "the phone took the size: \(Self.resizes(link))")
        #expect(!stream.ownsSize)
        #expect(!stream.reportsMouse)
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
        #expect(Self.afterAttach(link) == [.resize(id: "t1", cols: 50, rows: 20), .input(id: "t1", data: "x"),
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
        await Self.flushed(connection, link)
        #expect(Self.attaches(link).count == 1)
        #expect(stream.fit)
        #expect(!stream.ownsSize)
    }
}
