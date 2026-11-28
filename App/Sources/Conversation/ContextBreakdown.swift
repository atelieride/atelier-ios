import AtelierCore
import SwiftUI

/// The five groups of a session's context, as Atelier's Context Usage sheet names them.
enum ContextGroup: String, CaseIterable, Identifiable {
    case messages, mcp, memory, skills, system

    var id: String { rawValue }

    var name: String {
        switch self {
        case .messages: "Messages"
        case .mcp: "MCP servers"
        case .memory: "Memory files"
        case .skills: "Skills"
        case .system: "System"
        }
    }

    /// What the group is and what to do about it, as Atelier's sheet explains it.
    var hint: String {
        switch self {
        case .messages:
            "Your prompts, Claude's replies and what its tools returned. Tool results are usually the biggest part; "
                + "Compact keeps a summary and frees most of it."
        case .mcp:
            "Claude Code keeps most MCP tools out of the context until Claude searches for one. A server costs its "
                + "instructions, plus the tools Claude loaded in this session."
        case .memory:
            "CLAUDE.md files and auto memory load into every session in this folder. A shorter file saves context in "
                + "all of them."
        case .skills:
            "Only each skill's name and description sit in the context; the rest loads when Claude uses it."
        case .system:
            "The system prompt and the built-in tools: Claude Code's own, the same in every session."
        }
    }

    func tokens(_ r: ContextReport) -> Int {
        switch self {
        case .messages: r.groups.messages
        case .mcp: r.groups.mcp
        case .memory: r.groups.memory
        case .skills: r.groups.skills
        case .system: r.groups.system
        }
    }
}

extension Aurora {
    /// What fills a session's context, one hue per group (`--ctx-*`), as Atelier's Context Usage sheet draws them:
    /// the same in every theme, but Messages and System a step darker on a light one, for paper.
    static func contextGroup(_ group: ContextGroup) -> Color {
        switch group {
        case .messages: Color(hex: isLight ? 0x6250D6 : 0x9085E9)
        case .mcp: Color(hex: 0x199E70)
        case .memory: Color(hex: 0xC98500)
        case .skills: Color(hex: 0xD55181)
        case .system: Color(hex: isLight ? 0x85839E : 0x6E6C8F)
        }
    }
}

/// Numbers as Claude Code writes them.
enum ContextFigures {
    /// 450, 8k, 19.4k, 860.2k, 1M.
    static func tokens(_ n: Int) -> String {
        func one(_ x: Double) -> String {
            let s = String(format: "%.1f", x)
            return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
        }
        if n < 1000 { return String(n) }
        if n < 999_950 { return "\(one(Double(n) / 1000))k" }
        return "\(one(Double(n) / 1_000_000))M"
    }

    /// A share of the window: one decimal, "<0.1%" for a sliver.
    static func share(_ n: Int, of max: Int) -> String {
        guard max > 0, n > 0 else { return "0%" }
        let pct = Double(n) / Double(max) * 100
        if pct < 0.05 { return "<0.1%" }
        let s = String(format: "%.1f", pct)
        return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + "%"
    }

    /// "just now", "4m ago", "2h ago".
    static func ago(_ at: Double, now: Double) -> String {
        let minutes = Int((now - at) / 60_000)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }
}

/// What fills the session's context, as the computer last analysed it (a private copy of the session, nothing sent to
/// Claude): a bar of the window split by group, then each group, which a tap opens on its parts. While an analysis
/// runs, its step; a refresh keeps the last report in view.
struct ContextBreakdownCard: View {
    let analysis: ContextAnalysis
    let now: Double
    @State private var open: ContextGroup?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let report = analysis.report {
                WindowBar(report: report)
                VStack(spacing: 0) {
                    ForEach(ranked(report)) { group in
                        GroupRow(group: group, report: report, open: open == group) {
                            withAnimation(Aurora.medium) { open = open == group ? nil : group }
                        }
                    }
                }
            }
            status
            if analysis.report != nil || analysis.analyzing {
                Text(footnote)
                    .font(AuroraFont.ui(12, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("context-breakdown")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("What fills it").sectionLabelStyle()
            Spacer(minLength: 0)
            if analysis.analyzing {
                // A first analysis shows its own spinner beside its step; this one is a refresh's.
                if analysis.report != nil {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Aurora.text3)
                        .accessibilityLabel("Analyzing")
                }
            } else if analysis.phase != .needsNewerAtelier {
                Button { analysis.analyze() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Aurora.text3)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(analysis.report == nil ? "Analyze" : "Analyze again")
                .accessibilityIdentifier("context-breakdown-refresh")
            }
        }
    }

    /// The analysis on its way, why it failed, or that the computer's Atelier needs an update.
    @ViewBuilder private var status: some View {
        switch analysis.phase {
        case .analyzing(let step):
            HStack(spacing: 8) {
                if analysis.report == nil { ProgressView().controlSize(.small).tint(Aurora.text3) }
                Text(Self.describe(step))
                    .font(AuroraFont.ui(13.5, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text3)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("context-breakdown-progress")
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(AuroraFont.ui(13.5, relativeTo: .footnote))
                    .foregroundStyle(Aurora.textError)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("context-breakdown-failed")
                if analysis.report == nil {
                    Button("Try Again") { analysis.analyze() }
                        .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.link)
                        .accessibilityIdentifier("context-breakdown-retry")
                }
            }
        case .needsNewerAtelier:
            Text("Update Atelier on the computer to see what fills the context.")
                .font(AuroraFont.ui(13.5, relativeTo: .footnote))
                .foregroundStyle(Aurora.text3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("context-breakdown-update")
        case .idle where analysis.report == nil:
            Text("Not analyzed yet.")
                .font(AuroraFont.ui(13.5, relativeTo: .footnote))
                .foregroundStyle(Aurora.text4)
        case .idle, .done:
            EmptyView()
        }
    }

    private var footnote: String {
        let own = "Claude Code's own count, the same as /\u{2060}context. Nothing is sent to Claude."
        guard let received = analysis.receivedAt else { return own }
        return "Analyzed \(ContextFigures.ago(received.timeIntervalSince1970 * 1000, now: now)). \(own)"
    }

    private func ranked(_ r: ContextReport) -> [ContextGroup] {
        ContextGroup.allCases.sorted { $0.tokens(r) > $1.tokens(r) }
    }

    static func describe(_ step: ContextStep?) -> String {
        guard let step else { return "Asking the computer…" }
        switch step.phase {
        case .start: return "Opening a private copy of the session…"
        case .mcp:
            if let connected = step.connected, let total = step.total {
                return "Connecting MCP servers · \(connected) of \(total)"
            }
            return "Connecting MCP servers…"
        case .count: return "Counting tokens…"
        }
    }
}

/// The whole window: each group's share in its color, then the free space, the auto-compact buffer at its end.
private struct WindowBar: View {
    let report: ContextReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                let scale = report.max > 0 ? width / CGFloat(report.max) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Aurora.lineSoft)
                    // The buffer auto-compact keeps free, at the window's end.
                    if report.buffer > 0 {
                        Rectangle()
                            .fill(Aurora.lineStrong)
                            .frame(width: CGFloat(report.buffer) * scale)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    HStack(spacing: 1.5) {
                        ForEach(ContextGroup.allCases) { group in
                            let tokens = group.tokens(report)
                            if tokens > 0 {
                                Rectangle()
                                    .fill(Aurora.contextGroup(group))
                                    .frame(width: max(CGFloat(tokens) * scale - 1.5, 2))
                            }
                        }
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            Text(summary)
                .font(AuroraFont.mono(12, relativeTo: .caption))
                .foregroundStyle(Aurora.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("context-window")
    }

    private var summary: String {
        let used = "\(ContextFigures.tokens(report.total)) of \(ContextFigures.tokens(report.max))"
        guard let at = report.autoCompactAt else { return "\(used) · auto-compact off" }
        return "\(used) · compacts at \(ContextFigures.tokens(at))"
    }

    private var spoken: String {
        let used = "Context window: \(ContextFigures.tokens(report.total)) of \(ContextFigures.tokens(report.max)) in use"
        guard let at = report.autoCompactAt else { return "\(used), auto-compact off" }
        return "\(used), auto-compact at \(ContextFigures.tokens(at))"
    }
}

/// One group: its color, name, tokens and share of the window; open, what it is and its parts.
private struct GroupRow: View {
    let group: ContextGroup
    let report: ContextReport
    let open: Bool
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let tokens = group.tokens(report)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                // At accessibility sizes the numbers go under the name: beside it they leave it no room.
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                dot
                                name
                                Spacer(minLength: 8)
                                chevron
                            }
                            HStack(spacing: 10) { figures(tokens) }
                                .padding(.leading, 19)
                        }
                        .padding(.vertical, 6)
                    } else {
                        HStack(spacing: 10) {
                            dot
                            name
                            Spacer(minLength: 8)
                            figures(tokens)
                            chevron
                        }
                    }
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.name), \(ContextFigures.tokens(tokens)) tokens, \(ContextFigures.share(tokens, of: report.max)) of the window")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityHint(open ? "Hides its parts" : "Shows its parts")
            .accessibilityIdentifier("context-group-\(group.rawValue)")
            if open {
                GroupDetails(group: group, report: report)
                    .padding(.leading, 19)
                    .padding(.bottom, 10)
                    .transition(.opacity)
            }
        }
    }
}

private extension GroupRow {
    var dot: some View { Circle().fill(Aurora.contextGroup(group)).frame(width: 9, height: 9) }

    var name: some View {
        Text(group.name)
            .font(AuroraFont.ui(15, relativeTo: .body))
            .foregroundStyle(Aurora.text)
    }

    var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Aurora.text4)
            .rotationEffect(.degrees(open ? 90 : 0))
    }

    @ViewBuilder func figures(_ tokens: Int) -> some View {
        Text(ContextFigures.tokens(tokens))
            .font(AuroraFont.mono(13.5, .medium, relativeTo: .subheadline))
            .foregroundStyle(Aurora.text2)
        Text(ContextFigures.share(tokens, of: report.max))
            .font(AuroraFont.mono(12.5, relativeTo: .caption))
            .foregroundStyle(Aurora.text4)
            .frame(minWidth: 44, alignment: .trailing)
    }
}

/// A group's parts, as Atelier's sheet lists them: largest first, names only.
private struct GroupDetails: View {
    let group: ContextGroup
    let report: ContextReport

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(group.hint)
                .font(AuroraFont.ui(12.5, relativeTo: .caption))
                .foregroundStyle(Aurora.text3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 2)
            switch group {
            case .messages: messages
            case .mcp: servers
            case .memory: memory
            case .skills: skills
            case .system: system
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("context-details-\(group.rawValue)")
    }

    @ViewBuilder private var messages: some View {
        let m = report.messages
        if !report.resumed {
            note("The conversation couldn't be read: not counted.")
        }
        ForEach(m.tools, id: \.name) { part($0.name, $0.tokens, mono: true) }
        if m.otherTools > 0 { part("Other tools", m.otherTools) }
        part("Your messages", m.user)
        part("Claude's replies", m.assistant)
        if m.attachments > 0 { part("Attachments and reminders", m.attachments) }
        if m.other > 0 { part("Other", m.other) }
    }

    @ViewBuilder private var servers: some View {
        if report.servers.isEmpty { note("No MCP servers in this session.") }
        ForEach(report.servers, id: \.name) { server in
            let tools = server.loaded + server.deferred
            part(server.name, server.inContext,
                 caption: tools > 0 ? "\(server.loaded) of \(tools) tools loaded" : server.scope.map(Self.scope))
        }
        if report.deferredMCP > 0 {
            note("\(ContextFigures.tokens(report.deferredMCP)) of tools wait outside the context.")
        }
        if report.offline > 0 {
            note("\(report.offline) \(report.offline == 1 ? "server" : "servers") not connected · cost nothing")
        }
    }

    @ViewBuilder private var memory: some View {
        if report.memory.isEmpty { note("No memory files.") }
        ForEach(Array(report.memory.enumerated()), id: \.offset) { _, file in
            part(file.name, file.tokens, mono: true, caption: Self.memoryType(file.type))
        }
    }

    @ViewBuilder private var skills: some View {
        if report.skills.isEmpty { note("No skills.") }
        ForEach(Array(report.skills.enumerated()), id: \.offset) { _, s in
            let what = s.kind == "agent" ? (s.count == 1 ? "agent" : "agents") : (s.count == 1 ? "skill" : "skills")
            part(s.plugin ?? Self.source(s.source), s.tokens, caption: "\(s.count) \(what)")
        }
    }

    @ViewBuilder private var system: some View {
        ForEach(report.system, id: \.name) { part($0.name, $0.tokens) }
        if report.deferredSystem > 0 {
            part("Deferred built-in tools", report.deferredSystem, caption: "not in context")
        }
    }

    private func part(_ name: String, _ tokens: Int, mono: Bool = false, caption: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(mono ? AuroraFont.mono(13, relativeTo: .footnote) : AuroraFont.ui(13.5, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text2)
                    .lineLimit(2)
                if let caption {
                    Text(caption)
                        .font(AuroraFont.ui(12, relativeTo: .caption))
                        .foregroundStyle(Aurora.text4)
                }
            }
            Spacer(minLength: 8)
            Text(ContextFigures.tokens(tokens))
                .font(AuroraFont.mono(12.5, relativeTo: .caption))
                .foregroundStyle(Aurora.text3)
        }
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(AuroraFont.ui(12.5, relativeTo: .caption))
            .foregroundStyle(Aurora.text4)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func scope(_ raw: String) -> String {
        ["project": "project", "user": "user", "local": "local", "claudeai": "claude.ai", "plugin": "plugin",
         "dynamic": "dynamic", "enterprise": "managed", "managed": "managed"][raw] ?? raw
    }

    static func memoryType(_ raw: String) -> String {
        ["Project": "Project", "User": "User", "Local": "Local", "AutoMem": "Auto memory", "Managed": "Managed"][raw]
            ?? raw
    }

    static func source(_ raw: String) -> String {
        ["built-in": "Built-in", "claude.ai": "claude.ai", "user": "Your skills", "project": "This project",
         "local": "Local", "managed": "Managed", "bundled": "Bundled", "mcp": "From MCP servers"][raw] ?? raw
    }
}
