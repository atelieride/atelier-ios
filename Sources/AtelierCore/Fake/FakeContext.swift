#if DEBUG
import Foundation

/// `context` (protocol §6.2): the fake computer "analyses" a Claude session in a few steps and answers a report made
/// from its context percentage, so the phone's breakdown agrees with its ring.
extension FakeHost {
    static let windowTokens = 200_000

    func receiveContext(id: String, rid: Int, link: FakeHostLink) {
        guard options.contextUsage else { return refuse(rid, "invalid", Self.notUnderstood, link) }
        guard let session = sessions.first(where: { $0.id == id }) else {
            return refuse(rid, "not-found", "This session is not on this computer any more.", link)
        }
        guard session.claude else { return refuse(rid, "invalid", "This is not a Claude session.", link) }
        let steps: [[String: Any]] = [
            ["phase": "start"], ["phase": "mcp", "connected": 1, "total": 2], ["phase": "mcp", "connected": 2, "total": 2],
            ["phase": "count"]
        ]
        let step = options.contextLag / (steps.count + 1)
        let report = Self.contextReport(session, at: Date().timeIntervalSince1970 * 1000)
        Task { [weak self] in
            for fields in steps {
                try? await Task.sleep(for: step)
                var message: [String: Any] = ["t": "contextStep", "rid": rid, "id": id]
                message.merge(fields) { $1 }
                self?.deliver(message, to: link)
            }
            try? await Task.sleep(for: step)
            self?.deliver(["t": "context", "rid": rid, "id": id, "report": report], to: link)
        }
    }

    private func deliver(_ message: [String: Any], to link: FakeHostLink) {
        link.deliver(Self.json(message))
    }

    /// A session's report: its percentage of a 200k window, split as a session with two MCP servers, two memory files
    /// and a plugin's skills would be; the conversation takes the rest, mostly tool results.
    static func contextReport(_ session: Session, at: Double) -> [String: Any] {
        let total = Int((session.contextPct ?? 0) / 100 * Double(windowTokens))
        let system = 14_200, mcp = 4_800, memory = 3_100, skills = 2_400
        let messages = max(total - system - mcp - memory - skills, 0)
        let tools = messages * 7 / 10, user = messages * 8 / 100, assistant = messages * 18 / 100
        let buffer = 33_000
        var report: [String: Any] = [
            "at": at, "total": total, "max": windowTokens, "autoCompactAt": windowTokens - buffer, "buffer": buffer,
            "free": max(windowTokens - total - buffer, 0), "resumed": true,
            "groups": ["system": system, "messages": messages, "mcp": mcp, "memory": memory, "skills": skills],
            "system": [["name": "System prompt", "tokens": 3_300], ["name": "System tools", "tokens": 10_900]],
            "deferred": ["mcp": 18_400, "system": 7_600],
            "servers": [
                ["name": "claude.ai Linear", "scope": "claudeai", "inContext": 2_900, "loaded": 3, "deferred": 21,
                 "deferredTokens": 12_600],
                ["name": "playwright", "scope": "project", "inContext": 1_900, "loaded": 2, "deferred": 19,
                 "deferredTokens": 5_800]
            ],
            "offline": 1,
            "memory": [["name": "CLAUDE.md", "type": "Project", "tokens": 2_400],
                       ["name": "CLAUDE.md", "type": "User", "tokens": 700]],
            "skills": [["kind": "skill", "source": "plugin", "plugin": "superpowers", "count": 14, "tokens": 1_600],
                       ["kind": "skill", "source": "user", "count": 3, "tokens": 500],
                       ["kind": "agent", "source": "built-in", "count": 4, "tokens": 300]],
            "messages": [
                "tools": [["name": "Read", "tokens": tools / 2], ["name": "Bash", "tokens": tools * 3 / 10],
                          ["name": "Edit", "tokens": tools * 15 / 100]],
                "otherTools": tools - tools / 2 - tools * 3 / 10 - tools * 15 / 100, "toolsTotal": tools,
                "user": user, "assistant": assistant, "attachments": messages - tools - user - assistant, "other": 0
            ]
        ]
        if let model = session.model { report["model"] = model }
        return report
    }
}
#endif
