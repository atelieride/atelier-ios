import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Conversation stream: follow, pages, reconnects")
struct ConversationStreamTests {
    typealias Follow = (rid: Int, id: String, before: Int?)

    static func online() async throws -> (ComputerConnection, ScriptedLink, ScriptedLinkFactory) {
        let factory = ScriptedLinkFactory()
        let connection = ComputerConnectionTests.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        return (connection, link, factory)
    }

    /// Replies numbered as given, as a page's entries.
    static func replies(_ numbers: some Sequence<Int>) -> [Entry] {
        numbers.map { Entry(n: $0, .reply("r\($0)")) }
    }

    static func ns(_ stream: ConversationStream) -> [Int] { stream.entries.map(\.n) }

    static func follows(_ link: ScriptedLink) -> [Follow] {
        link.sent.compactMap { message -> Follow? in
            guard case .follow(let rid, let id, let before) = message else { return nil }
            return (rid: rid, id: id, before: before)
        }
    }

    /// Waits for the link's `number`-th follow (from 1).
    static func follow(_ number: Int, on link: ScriptedLink) async throws -> Follow {
        #expect(await eventually { follows(link).count >= number })
        let all = follows(link)
        try #require(all.count >= number)
        return all[number - 1]
    }

    /// Waits until the connection has handled everything the link delivered before, and the device's own messages
    /// had time to go out.
    static func settle(_ connection: ComputerConnection, _ link: ScriptedLink) async throws {
        let probe = "probe-\(UUID().uuidString)"
        link.host(.layout(project: probe, layout: Layout()))
        #expect(await eventually { connection.layouts[probe] != nil })
        try await Task.sleep(for: .milliseconds(50))
    }

    /// t1 followed and showing a page, with what drives it. Holding it keeps the connection alive: a stream holds
    /// its connection weakly.
    struct Shown {
        let connection: ComputerConnection
        let link: ScriptedLink
        let factory: ScriptedLinkFactory
        let stream: ConversationStream
    }

    /// t1 followed and showing `entries` as its newest page, under `c1`.
    static func shown(_ entries: [Entry], start: Bool = false) async throws -> Shown {
        let (connection, link, factory) = try await online()
        let stream = connection.openConversation("t1")
        let follow = try await follow(1, on: link)
        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1", entries: entries, start: start)))
        #expect(await eventually { stream.phase == .live })
        return Shown(connection: connection, link: link, factory: factory, stream: stream)
    }

    /// Drops the first link; the next one comes online and the stream follows again. Returns that link and its
    /// follow.
    static func reconnect(_ shown: Shown) async throws -> (ScriptedLink, Follow) {
        let stream = shown.stream
        shown.link.emit(.closed(.network("lost")))
        #expect(await eventually { stream.phase == .waiting })
        let next = try #require(await shown.factory.link(2))
        next.comeOnline()
        let follow = try await follow(1, on: next)
        #expect(follow.id == stream.id)
        #expect(follow.before == nil)
        #expect(stream.phase == .loading)
        return (next, follow)
    }

    @Test("follows once the computer is online, and shows the newest page")
    func followsOnceOnline() async throws {
        let factory = ScriptedLinkFactory()
        let connection = ComputerConnectionTests.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        let stream = connection.openConversation("t1")
        try await Task.sleep(for: .milliseconds(50))
        #expect(link.sent.isEmpty)
        #expect(stream.phase == .waiting)

        link.comeOnline()
        #expect(await eventually { !link.sent.isEmpty })
        guard case .follow(let rid, "t1", nil)? = link.sent.first else {
            Issue.record("expected follow, got \(link.sent)")
            return
        }
        #expect(stream.phase == .loading)
        #expect(connection.conversationSupport == .unknown)
        link.host(.chat(ChatUpdate(id: "t1", rid: rid, conversation: "c1", entries: Self.replies(10...12))))
        #expect(await eventually { stream.phase == .live })
        #expect(Self.ns(stream) == [10, 11, 12])
        #expect(stream.conversation == "c1")
        #expect(!stream.reachedStart)
        #expect(!stream.awaitingTranscript)
        #expect(!stream.startedOver)
        #expect(connection.conversationSupport == .supported)
        #expect(stream.entry(11) == Entry(n: 11, .reply("r11")))
        #expect(stream.entry(13) == nil)
        // One stream per session: opening it again hands back the same one.
        #expect(connection.openConversation("t1") === stream)
    }

    @Test("a live chat replaces the entries of the same n and adds the new ones")
    func liveReplacesByN() async throws {
        let running = Entry(n: 12, .tool(ToolCall(tool: "Bash", target: "npm test", status: .running)))
        let shown = try await Self.shown(Self.replies(10...11) + [running])
        let (link, stream) = (shown.link, shown.stream)
        let done = Entry(n: 12, .tool(ToolCall(tool: "Bash", target: "npm test", status: .ok, summary: "12 lines")))
        link.host(.chat(ChatUpdate(id: "t1", conversation: "c1", entries: [done, Entry(n: 13, .reply("r13"))])))
        #expect(await eventually { stream.entries.count == 4 })
        #expect(Self.ns(stream) == [10, 11, 12, 13])
        #expect(stream.entry(12) == done)
    }

    @Test("a live chat before the page, or for another session, changes nothing")
    func liveBeforeThePageOrForAnotherSessionIsIgnored() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openConversation("t1")
        let follow = try await Self.follow(1, on: link)
        link.host(.chat(ChatUpdate(id: "t1", conversation: "c1", entries: Self.replies(13...13))))
        try await Self.settle(connection, link)
        #expect(stream.entries.isEmpty)
        #expect(stream.phase == .loading)
        #expect(stream.conversation == nil)

        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1", entries: Self.replies(10...12))))
        #expect(await eventually { stream.phase == .live })
        #expect(Self.ns(stream) == [10, 11, 12])

        // Another session's chats, live or answering a follow t1 didn't send, never reach t1.
        link.host(.chat(ChatUpdate(id: "t2", conversation: "c9", entries: Self.replies(1...3))))
        link.host(.chat(ChatUpdate(id: "t2", rid: 999, conversation: "c9", entries: Self.replies(1...3), start: true)))
        try await Self.settle(connection, link)
        #expect(Self.ns(stream) == [10, 11, 12])
        #expect(stream.conversation == "c1")
        #expect(!stream.startedOver)
        #expect(!stream.reachedStart)
        // No stream shows t2, yet the computer follows it: that is stopped.
        #expect(link.sent.contains(.unfollow(id: "t2")))
    }

    @Test("older pages go before what is shown, until the start")
    func olderPages() async throws {
        let shown = try await Self.shown(Self.replies(10...12))
        let (connection, link, stream) = (shown.connection, shown.link, shown.stream)
        stream.loadOlder()
        #expect(stream.loadingOlder)
        let older = try await Self.follow(2, on: link)
        #expect(older.id == "t1")
        #expect(older.before == 10)
        // Asking again while that page is on its way sends nothing more.
        stream.loadOlder()
        try await Self.settle(connection, link)
        #expect(Self.follows(link).count == 2)

        link.host(.chat(ChatUpdate(id: "t1", rid: older.rid, conversation: "c1", entries: Self.replies(7...9))))
        #expect(await eventually { !stream.loadingOlder })
        #expect(Self.ns(stream) == Array(7...12))
        #expect(!stream.reachedStart)

        stream.loadOlder()
        let oldest = try await Self.follow(3, on: link)
        #expect(oldest.before == 7)
        link.host(.chat(ChatUpdate(id: "t1", rid: oldest.rid, conversation: "c1", entries: Self.replies(1...6),
                                   start: true)))
        #expect(await eventually { stream.reachedStart })
        #expect(Self.ns(stream) == Array(1...12))
        #expect(stream.phase == .live)

        // Nothing is older than the start.
        stream.loadOlder()
        #expect(!stream.loadingOlder)
        try await Self.settle(connection, link)
        #expect(Self.follows(link).count == 3)
    }

    @Test("the computer going offline puts the stream back to waiting and forgets the older page asked")
    func computerOfflineWaitsAndForgetsTheOlderPage() async throws {
        let shown = try await Self.shown(Self.replies(10...12))
        let (link, stream) = (shown.link, shown.stream)
        stream.loadOlder()
        #expect(stream.loadingOlder)
        _ = try await Self.follow(2, on: link)
        link.emit(.hostPresence(online: false))
        #expect(await eventually { stream.phase == .waiting })
        #expect(!stream.loadingOlder)

        link.comeOnline()
        let again = try await Self.follow(3, on: link)
        #expect(again.id == "t1")
        #expect(again.before == nil)
        link.host(.chat(ChatUpdate(id: "t1", rid: again.rid, conversation: "c1", entries: Self.replies(10...12))))
        #expect(await eventually { stream.phase == .live })
        stream.loadOlder()
        let older = try await Self.follow(4, on: link)
        #expect(older.before == 10)
    }

    @Test("an older page that fails or never comes leaves what is shown")
    func olderPageFailures() async throws {
        let shown = try await Self.shown(Self.replies(10...12))
        let (link, stream) = (shown.link, shown.stream)
        stream.loadOlder()
        let refused = try await Self.follow(2, on: link)
        link.host(.error(rid: refused.rid, code: .busy, message: "Too many requests; try again in a minute."))
        #expect(await eventually { !stream.loadingOlder })
        #expect(stream.phase == .live)
        #expect(Self.ns(stream) == [10, 11, 12])

        stream.loadOlder()
        _ = try await Self.follow(3, on: link)
        #expect(stream.loadingOlder)
        #expect(await eventually(timeout: .seconds(4)) { !stream.loadingOlder })
        #expect(stream.phase == .live)
        #expect(Self.ns(stream) == [10, 11, 12])
    }

    @Test("a chat under another conversation key replaces everything, marked as a new start")
    func newKeyStartsOverAndMarks() async throws {
        let shown = try await Self.shown(Self.replies(10...12))
        let (link, stream) = (shown.link, shown.stream)
        #expect(!stream.startedOver)
        link.host(.chat(ChatUpdate(id: "t1", conversation: "c2", entries: Self.replies(1...1))))
        #expect(await eventually { stream.conversation == "c2" })
        #expect(Self.ns(stream) == [1])
        #expect(stream.startedOver)
    }

    @Test("a session without a transcript yet gets its entries under the same key")
    func pendingThenEntriesUnderTheSameKey() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openConversation("t1")
        let follow = try await Self.follow(1, on: link)
        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1", entries: [], start: true,
                                   pending: true)))
        #expect(await eventually { stream.phase == .live })
        #expect(stream.awaitingTranscript)
        #expect(stream.reachedStart)
        #expect(stream.entries.isEmpty)

        link.host(.chat(ChatUpdate(id: "t1", conversation: "c1",
                                   entries: [Entry(n: 1, .prompt("Hello")), Entry(n: 2, .reply("Hi"))])))
        #expect(await eventually { !stream.awaitingTranscript })
        #expect(!stream.startedOver)
        #expect(Self.ns(stream) == [1, 2])
    }

    @Test("after a reconnect, a page that continues what is shown merges into it")
    func reconnectMergesAContiguousPage() async throws {
        let reading = Entry(n: 12, .tool(ToolCall(tool: "Read", target: "README.md", status: .running)))
        let shown = try await Self.shown(Self.replies(10...11) + [reading, Entry(n: 13, .reply("r13"))])
        let stream = shown.stream
        let (second, follow) = try await Self.reconnect(shown)
        let read = Entry(n: 12, .tool(ToolCall(tool: "Read", target: "README.md", status: .ok, summary: "12 lines")))
        second.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1",
                                     entries: [read] + Self.replies(13...15))))
        #expect(await eventually { stream.phase == .live })
        #expect(Self.ns(stream) == Array(10...15))
        #expect(stream.entry(12) == read)

        // A page that starts with the last entry shown (an overlap of one) continues it, with that entry's change:
        // Esc stopped Claude there while the link was down.
        let other = try await Self.shown(Self.replies(10...13))
        let again = other.stream
        let (next, nextFollow) = try await Self.reconnect(other)
        let stopped = Entry(n: 13, interrupted: true, .reply("r13"))
        next.host(.chat(ChatUpdate(id: "t1", rid: nextFollow.rid, conversation: "c1",
                                   entries: [stopped] + Self.replies(14...16))))
        #expect(await eventually { again.phase == .live })
        #expect(Self.ns(again) == Array(10...16))
        #expect(again.entry(13) == stopped)
    }

    @Test("after a reconnect, a page that doesn't re-send the last entry shown starts the conversation from it",
          arguments: [14...16, 15...17])
    func reconnectWithoutAnOverlapStartsFromThePage(page: ClosedRange<Int>) async throws {
        let shown = try await Self.shown(Self.replies(10...13))
        let stream = shown.stream
        let (second, follow) = try await Self.reconnect(shown)
        second.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1", entries: Self.replies(page))))
        #expect(await eventually { stream.phase == .live })
        #expect(Self.ns(stream) == Array(page))
        #expect(!stream.reachedStart)
        #expect(!stream.startedOver)
    }

    @Test("after a reconnect past a gap, the conversation starts from the page")
    func reconnectPastAGapStartsFromThePage() async throws {
        let shown = try await Self.shown(Self.replies(1...13), start: true)
        let stream = shown.stream
        let (second, follow) = try await Self.reconnect(shown)
        second.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1", entries: Self.replies(40...45))))
        #expect(await eventually { stream.phase == .live })
        #expect(Self.ns(stream) == Array(40...45))
        #expect(!stream.reachedStart)
        #expect(!stream.startedOver)
    }

    @Test("after a reconnect, an entry still running below the page is not kept (its change won't come again)")
    func reconnectNeverLeavesARunningEntryBehind() async throws {
        let agent = Entry(n: 10, .agent(AgentRun(description: "Explore the code", status: .running)))
        let shown = try await Self.shown([agent] + Self.replies(11...12))
        let stream = shown.stream
        let (second, follow) = try await Self.reconnect(shown)
        second.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1", entries: Self.replies(11...13))))
        #expect(await eventually { stream.phase == .live })
        #expect(Self.ns(stream) == [11, 12, 13])
    }

    @Test("a live change older than the oldest loaded entry is ignored, until the start is loaded")
    func liveOlderThanLoadedIsIgnored() async throws {
        let shown = try await Self.shown(Self.replies(10...12))
        let (link, stream) = (shown.link, shown.stream)
        let report = Entry(n: 3, .agent(AgentRun(description: "Explore the code", status: .ok, report: "Done.")))
        link.host(.chat(ChatUpdate(id: "t1", conversation: "c1", entries: [report, Entry(n: 13, .reply("r13"))])))
        #expect(await eventually { stream.entries.count == 4 })
        #expect(Self.ns(stream) == [10, 11, 12, 13])

        stream.loadOlder()
        let older = try await Self.follow(2, on: link)
        link.host(.chat(ChatUpdate(id: "t1", rid: older.rid, conversation: "c1", entries: Self.replies(1...9),
                                   start: true)))
        #expect(await eventually { stream.reachedStart })
        #expect(stream.entry(3) == Entry(n: 3, .reply("r3")))
        link.host(.chat(ChatUpdate(id: "t1", conversation: "c1", entries: [report])))
        #expect(await eventually { stream.entry(3) == report })
        #expect(Self.ns(stream) == Array(1...13))

        // A start page whose entry 1 this version couldn't read: nothing is older, so a live entry 1 still goes in.
        let other = try await Self.shown(Self.replies(2...12), start: true)
        other.link.host(.chat(ChatUpdate(id: "t1", conversation: "c1", entries: Self.replies(1...1))))
        #expect(await eventually { other.stream.entries.count == 12 })
        #expect(Self.ns(other.stream) == Array(1...12))
    }

    @Test("an older page from another conversation starts over; one asked of a conversation no longer shown is dropped")
    func olderPageUnderAnotherKeyStartsOver() async throws {
        let shown = try await Self.shown(Self.replies(10...12))
        let (link, stream) = (shown.link, shown.stream)
        stream.loadOlder()
        let older = try await Self.follow(2, on: link)
        // The conversation changed before the computer answered: the page is the new one's.
        link.host(.chat(ChatUpdate(id: "t1", rid: older.rid, conversation: "c2", entries: Self.replies(4...9))))
        let again = try await Self.follow(3, on: link)
        #expect(again.id == "t1")
        #expect(again.before == nil)
        #expect(stream.entries.isEmpty)
        #expect(stream.phase == .loading)
        #expect(!stream.loadingOlder)
        link.host(.chat(ChatUpdate(id: "t1", rid: again.rid, conversation: "c2", entries: Self.replies(1...2),
                                   start: true)))
        #expect(await eventually { stream.phase == .live })
        #expect(Self.ns(stream) == [1, 2])
        #expect(stream.conversation == "c2")
        #expect(stream.startedOver)

        // Asked under c1, answered once c2 is shown (its live chat came first), labelled c2: dropped, since its
        // `before` counted c1's entries.
        let second = try await Self.shown(Self.replies(10...12))
        let (other, later) = (second.link, second.stream)
        later.loadOlder()
        let asked = try await Self.follow(2, on: other)
        other.host(.chat(ChatUpdate(id: "t1", conversation: "c2", entries: Self.replies(20...21))))
        #expect(await eventually { later.conversation == "c2" })
        other.host(.chat(ChatUpdate(id: "t1", rid: asked.rid, conversation: "c2", entries: Self.replies(17...19))))
        #expect(await eventually { !later.loadingOlder })
        #expect(Self.ns(later) == [20, 21])
        #expect(later.phase == .live)
        try await Self.settle(second.connection, other)
        #expect(Self.follows(other).count == 2)
    }

    @Test("an older Atelier falls back to the terminal, until a newer one may know conversations")
    func olderAtelier() async throws {
        let (connection, first, factory) = try await Self.online()
        let stream = connection.openConversation("t1")
        let follow = try await Self.follow(1, on: first)
        first.host(.error(rid: follow.rid, code: .invalid, message: "This message is not one Atelier understands."))
        #expect(await eventually { stream.phase == .unsupported })
        #expect(connection.conversationSupport == .unsupported)

        // The same Atelier after a reconnect: nothing is asked again, and a conversation opened now falls back at once.
        first.emit(.closed(.network("lost")))
        let second = try #require(await factory.link(2))
        second.comeOnline()
        #expect(await eventually { connection.status == .online })
        let other = connection.openConversation("t3")
        #expect(other.phase == .unsupported)
        try await Self.settle(connection, second)
        #expect(Self.follows(second).isEmpty)
        #expect(stream.phase == .unsupported)
        #expect(connection.conversationSupport == .unsupported)

        // Another Atelier version may know conversations: both are asked again.
        second.emit(.closed(.network("lost")))
        let third = try #require(await factory.link(3))
        third.emit(.hostPresence(online: true))
        third.host(.welcome(host: HostInfo(name: "Studio", platform: "darwin", app: "2.5.0"), room: nil))
        #expect(await eventually { connection.status == .online })
        #expect(connection.conversationSupport == .unknown)
        #expect(await eventually { Self.follows(third).count == 2 })
        #expect(Set(Self.follows(third).map(\.id)) == ["t1", "t3"])
        #expect(stream.phase == .loading)
    }

    @Test("a session that can't be followed shows its terminal with the computer's line", arguments: [
        (HostMessage.ErrorCode.invalid, "This is not a Claude session."),
        (HostMessage.ErrorCode.failed, "The conversation can't be read. Open the terminal."),
    ])
    func theTerminalShowsWhatCantBeFollowed(code: HostMessage.ErrorCode, message: String) async throws {
        let (connection, link, factory) = try await Self.online()
        let stream = connection.openConversation("t1")
        let follow = try await Self.follow(1, on: link)
        link.host(.error(rid: follow.rid, code: code, message: message))
        #expect(await eventually { stream.phase == .terminal(message) })
        // The computer answered `follow`: its Atelier knows conversations.
        #expect(connection.conversationSupport == .supported)

        // A dropped link leaves the terminal in place, and the next link doesn't ask again.
        link.emit(.closed(.network("lost")))
        let next = try #require(await factory.link(2))
        next.comeOnline()
        #expect(await eventually { connection.status == .online })
        try await Self.settle(connection, next)
        #expect(stream.phase == .terminal(message))
        #expect(Self.follows(next).isEmpty)
    }

    @Test("a followed conversation that can't be read any more shows its terminal; an earlier follow's error doesn't")
    func aFollowedConversationThatStopsReading() async throws {
        let unreadable = "The conversation can't be read. Open the terminal."
        let shown = try await Self.shown(Self.replies(10...12))
        let stream = shown.stream
        let earlier = try await Self.follow(1, on: shown.link)
        let (link, follow) = try await Self.reconnect(shown)
        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1", entries: Self.replies(10...13))))
        #expect(await eventually { stream.phase == .live })

        // The follow of the link before, and another refusal under the page's follow, change nothing.
        link.host(.error(rid: earlier.rid, code: .failed, message: unreadable))
        link.host(.error(rid: follow.rid, code: .busy, message: "Too many requests; try again in a minute."))
        try await Self.settle(shown.connection, link)
        #expect(stream.phase == .live)

        // The computer tells it once, under the follow its page answered.
        link.host(.error(rid: follow.rid, code: .failed, message: unreadable))
        #expect(await eventually { stream.phase == .terminal(unreadable) })
        #expect(Self.ns(stream) == Array(10...13))
        // It still follows the session (its entries come again once it reads): closing the stream stops that.
        shown.connection.closeConversation(stream)
        #expect(await eventually { link.sent.last == .unfollow(id: "t1") })
    }

    @Test("refusals that leave nothing to show fail with the computer's message; Try Again follows again", arguments: [
        (HostMessage.ErrorCode.busy, "Too many conversations open."),
        (HostMessage.ErrorCode.busy, "Too many requests; try again in a minute."),
        (HostMessage.ErrorCode.notFound, "This session is not on this computer any more."),
    ])
    func refusalsThatFail(code: HostMessage.ErrorCode, message: String) async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openConversation("t1")
        let follow = try await Self.follow(1, on: link)
        link.host(.error(rid: follow.rid, code: code, message: message))
        #expect(await eventually { stream.phase == .failed(message) })
        #expect(connection.conversationSupport == .supported)

        stream.retry()
        let again = try await Self.follow(2, on: link)
        #expect(again.id == "t1")
        #expect(again.before == nil)
        #expect(stream.phase == .loading)
    }

    @Test("a follow unanswered within the request timeout fails; Try Again asks again")
    func unansweredFollowTimesOut() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openConversation("t1")
        let first = try await Self.follow(1, on: link)
        #expect(await eventually(timeout: .seconds(4)) {
            stream.phase == .failed("The computer didn't answer. Try again.")
        })
        #expect(connection.conversationSupport == .unknown)

        stream.retry()
        let again = try await Self.follow(2, on: link)
        #expect(again.rid != first.rid)
        #expect(stream.phase == .loading)
        // The first follow's late answer answers nothing any more; the second's shows.
        link.host(.chat(ChatUpdate(id: "t1", rid: first.rid, conversation: "c1", entries: Self.replies(1...2))))
        link.host(.chat(ChatUpdate(id: "t1", rid: again.rid, conversation: "c1", entries: Self.replies(10...12))))
        #expect(await eventually { stream.phase == .live })
        #expect(Self.ns(stream) == [10, 11, 12])
    }

    @Test("a late page after a timeout stops the follow when no stream shows it, and counts as heard when one does")
    func aLatePageAfterATimeout() async throws {
        let (connection, link, _) = try await Self.online()
        let closing = connection.openConversation("t1")
        let kept = connection.openConversation("t2")
        let first = try await Self.follow(1, on: link)
        let second = try await Self.follow(2, on: link)
        #expect(first.id == "t1")
        #expect(second.id == "t2")
        #expect(await eventually(timeout: .seconds(4)) {
            closing.phase == .failed("The computer didn't answer. Try again.")
                && kept.phase == .failed("The computer didn't answer. Try again.")
        })

        // Closed before its late page: nothing to stop yet; the page that comes says the computer follows it.
        connection.closeConversation(closing)
        try await Self.settle(connection, link)
        #expect(!link.sent.contains(.unfollow(id: "t1")))
        link.host(.chat(ChatUpdate(id: "t1", rid: first.rid, conversation: "c1", entries: Self.replies(1...2))))
        #expect(await eventually { link.sent.contains(.unfollow(id: "t1")) })

        // Still open, failed: the late page shows nothing, but closing it then stops the follow.
        link.host(.chat(ChatUpdate(id: kept.id, rid: second.rid, conversation: "c2", entries: Self.replies(1...2))))
        try await Self.settle(connection, link)
        #expect(kept.entries.isEmpty)
        #expect(kept.phase == .failed("The computer didn't answer. Try again."))
        connection.closeConversation(kept)
        #expect(await eventually { link.sent.last == .unfollow(id: "t2") })
    }

    @Test("an earlier follow's refusal never marks a stream opened again; its own refusal after a page doesn't either")
    func aReopenedStreamIgnoresAnEarlierFollowsRefusal() async throws {
        let (connection, link, _) = try await Self.online()
        let closed = connection.openConversation("t1")
        let earlier = try await Self.follow(1, on: link)
        connection.closeConversation(closed)
        let reopened = connection.openConversation("t1")
        #expect(reopened !== closed)
        let own = try await Self.follow(2, on: link)
        link.host(.error(rid: earlier.rid, code: .busy, message: "Too many conversations open."))
        try await Self.settle(connection, link)
        #expect(reopened.phase == .loading)
        link.host(.chat(ChatUpdate(id: "t1", rid: own.rid, conversation: "c1", entries: Self.replies(1...2),
                                   start: true)))
        #expect(await eventually { reopened.phase == .live })

        // The earlier follow's page shows; a refusal of the stream's own follow then leaves it shown.
        let first = connection.openConversation("t2")
        let before = try await Self.follow(3, on: link)
        connection.closeConversation(first)
        let again = connection.openConversation("t2")
        let mine = try await Self.follow(4, on: link)
        link.host(.chat(ChatUpdate(id: "t2", rid: before.rid, conversation: "c2", entries: Self.replies(1...2),
                                   start: true)))
        #expect(await eventually { again.phase == .live })
        link.host(.error(rid: mine.rid, code: .busy, message: "Too many requests; try again in a minute."))
        try await Self.settle(connection, link)
        #expect(again.phase == .live)
        #expect(Self.ns(again) == [1, 2])
    }

    @Test("closing a followed stream unfollows it; one the computer never sent a chat posts nothing")
    func closeUnfollows() async throws {
        let shown = try await Self.shown(Self.replies(1...2), start: true)
        let (connection, link, stream) = (shown.connection, shown.link, shown.stream)
        connection.closeConversation(stream)
        #expect(await eventually { link.sent.last == .unfollow(id: "t1") })

        // A refused follow has nothing to stop.
        let refused = connection.openConversation("t2")
        let follow = try await Self.follow(2, on: link)
        link.host(.error(rid: follow.rid, code: .invalid, message: "This is not a Claude session."))
        #expect(await eventually { refused.phase == .terminal("This is not a Claude session.") })
        connection.closeConversation(refused)

        // Closed while its page is on the way: the page that comes ends the follow it started.
        let hurried = connection.openConversation("t3")
        let asked = try await Self.follow(3, on: link)
        connection.closeConversation(hurried)
        try await Self.settle(connection, link)
        #expect(!link.sent.contains(.unfollow(id: "t3")))
        link.host(.chat(ChatUpdate(id: "t3", rid: asked.rid, conversation: "c3", entries: Self.replies(1...1),
                                   start: true)))
        #expect(await eventually { link.sent.last == .unfollow(id: "t3") })
        #expect(!link.sent.contains(.unfollow(id: "t2")))

        // One closed before the computer is online posts nothing at all.
        let factory = ScriptedLinkFactory()
        let offline = ComputerConnectionTests.connection(factory)
        offline.start()
        let first = try #require(await factory.link(1))
        let early = offline.openConversation("t1")
        offline.closeConversation(early)
        first.comeOnline()
        #expect(await eventually { offline.status == .online })
        try await Self.settle(offline, first)
        #expect(first.sent.isEmpty)
    }
}
