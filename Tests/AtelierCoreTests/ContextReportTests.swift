import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("What fills a session's context: the request, its steps, its report")
struct ContextReportTests {
    /// A report as Atelier sends it (src/main/remote/context.ts).
    static let reportJSON = #"""
    {"at":1700000000000,"model":"Opus 5.5","total":61000,"max":200000,"autoCompactAt":167000,"buffer":33000,
     "free":106000,"resumed":true,
     "groups":{"system":14000,"messages":31000,"mcp":6000,"memory":7000,"skills":3000},
     "system":[{"name":"System prompt","tokens":3000},{"name":"System tools","tokens":11000}],
     "deferred":{"mcp":22000,"system":9000},
     "servers":[{"name":"claude.ai Tasks","scope":"claudeai","inContext":2000,"loaded":2,"deferred":12,
                 "deferredTokens":8000}],
     "offline":2,
     "memory":[{"name":"CLAUDE.md","type":"Project","tokens":5000}],
     "skills":[{"kind":"skill","source":"plugin","plugin":"superpowers","count":9,"tokens":1500}],
     "messages":{"tools":[{"name":"Read","tokens":12000}],"otherTools":2000,"toolsTotal":14000,"user":4000,
                 "assistant":6000,"attachments":1000,"other":0}}
    """#

    static func report(_ json: String = reportJSON) throws -> ContextReport {
        try JSONDecoder().decode(ContextReport.self, from: Data(json.utf8))
    }

    @Test("a report reads every part Atelier sends")
    func decodes() throws {
        let r = try Self.report()
        #expect(r.model == "Opus 5.5" && r.total == 61000 && r.max == 200000 && r.autoCompactAt == 167000)
        #expect(r.buffer == 33000 && r.free == 106000 && r.resumed)
        #expect(r.groups.messages == 31000 && r.groups.system == 14000 && r.groups.skills == 3000)
        #expect(r.system.map(\.name) == ["System prompt", "System tools"])
        #expect(r.deferredMCP == 22000 && r.deferredSystem == 9000 && r.offline == 2)
        #expect(r.servers.first?.name == "claude.ai Tasks" && r.servers.first?.loaded == 2)
        #expect(r.memory.first?.name == "CLAUDE.md" && r.memory.first?.type == "Project")
        #expect(r.skills.first?.plugin == "superpowers")
        #expect(r.messages.tools.first?.name == "Read" && r.messages.toolsTotal == 14000)
    }

    @Test("a part missing or malformed reads as empty, never a failed report")
    func lenient() throws {
        let r = try Self.report(#"{"total":5000,"max":200000,"groups":{"messages":"lots"},"servers":[{"nope":1}]}"#)
        #expect(r.total == 5000 && r.model == nil && r.autoCompactAt == nil && r.resumed)
        #expect(r.groups.messages == 0 && r.servers.isEmpty && r.memory.isEmpty && r.messages.tools.isEmpty)
    }

    @Test("the request is `context`; its steps and its answer decode")
    func wire() throws {
        let sent = try JSONSerialization.jsonObject(
            with: DeviceMessage.analyzeContext(rid: 7, id: "t2").encoded()) as? [String: AnyHashable]
        #expect(sent == ["t": "context", "rid": 7, "id": "t2"])
        #expect(try MessageCodingTests.decode(#"{"t":"contextStep","rid":7,"id":"t2","phase":"mcp","connected":1,"total":3}"#)
                == .contextStep(rid: 7, id: "t2", step: ContextStep(phase: .mcp, connected: 1, total: 3)))
        #expect(try MessageCodingTests.decode(#"{"t":"contextStep","rid":7,"id":"t2","phase":"later"}"#)
                == .contextStep(rid: 7, id: "t2", step: ContextStep(phase: .start)))
        let answer = try MessageCodingTests.decode(#"{"t":"context","rid":7,"id":"t2","report":\#(Self.reportJSON)}"#)
        #expect(answer == .context(rid: 7, id: "t2", report: try Self.report()))
    }

    @Test("an analysis shows each step, then keeps its report through the next one and a failure")
    func analysis() async throws {
        let (connection, link) = try await ComputerConnectionTests.online()
        let analysis = connection.contextAnalysis("t2")
        #expect(connection.contextAnalysis("t2") === analysis)
        #expect(analysis.phase == .idle)
        analysis.analyze()
        #expect(analysis.phase == .analyzing(nil))
        let rid = try #require(await sentRid(link))
        link.host(.contextStep(rid: rid, id: "t2", step: ContextStep(phase: .mcp, connected: 1, total: 2)))
        #expect(await eventually { analysis.phase == .analyzing(ContextStep(phase: .mcp, connected: 1, total: 2)) })
        link.host(.context(rid: rid, id: "t2", report: try Self.report()))
        #expect(await eventually { analysis.phase == .done })
        #expect(analysis.report?.total == 61000)

        // Again: the last report stays while it runs, and after it fails.
        analysis.analyze()
        analysis.analyze()
        let again = try #require(await sentRid(link, after: rid))
        #expect(link.sent.filter { if case .analyzeContext = $0 { true } else { false } }.count == 2)
        #expect(analysis.report?.total == 61000)
        link.host(.error(rid: again, code: .failed, message: "Claude Code didn't answer in time."))
        #expect(await eventually { analysis.phase == .failed("Claude Code didn't answer in time.") })
        #expect(analysis.report?.total == 61000)
    }

    @Test("an Atelier older than the request: it needs an update, and the same one isn't asked again")
    func olderAtelier() async throws {
        let (connection, link) = try await ComputerConnectionTests.online()
        let analysis = connection.contextAnalysis("t2")
        analysis.analyze()
        let rid = try #require(await sentRid(link))
        link.host(.error(rid: rid, code: .invalid, message: "This message is not one Atelier understands."))
        #expect(await eventually { analysis.phase == .needsNewerAtelier })
        #expect(!analysis.wanted(contextPct: 30))
    }

    @Test("asked again when there is none, once it is 5 minutes old, or the context moved 5 points from it")
    func wanted() async throws {
        let (connection, link) = try await ComputerConnectionTests.online()
        let analysis = connection.contextAnalysis("t2")
        #expect(analysis.wanted(contextPct: 30))
        analysis.analyze()
        #expect(!analysis.wanted(contextPct: 30), "asked twice at once")
        let rid = try #require(await sentRid(link))
        // 61k of 200k: 30.5%.
        link.host(.context(rid: rid, id: "t2", report: try Self.report()))
        #expect(await eventually { analysis.phase == .done })
        let now = try #require(analysis.receivedAt)
        #expect(!analysis.wanted(contextPct: 30, now: now))
        #expect(!analysis.wanted(contextPct: 34, now: now.addingTimeInterval(299)))
        #expect(analysis.wanted(contextPct: 30, now: now.addingTimeInterval(300)))
        #expect(analysis.wanted(contextPct: 36, now: now), "a long reply since")
        #expect(analysis.wanted(contextPct: 4, now: now), "a compaction or /clear since")
    }

    /// The rid of the newest `analyzeContext` sent, once it is newer than `after`.
    private func sentRid(_ link: ScriptedLink, after: Int = 0) async -> Int? {
        func newest() -> Int? {
            link.sent.compactMap { if case .analyzeContext(let rid, _) = $0, rid > after { rid } else { nil } }.last
        }
        _ = await eventually { newest() != nil }
        return newest()
    }
}
