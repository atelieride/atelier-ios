import AtelierCore
import SwiftUI

// The small pieces a sidebar row is made of, as Atelier draws them: the session's avatar, a workspace's glyph, the
// context ring, and the chips for account, mode, subagents, ports, the pull request and the time.

// MARK: Avatar

/// A session's initial on a rounded tile in its color. A ring in the state's color says what it's doing: amber
/// (breathing a few times) while it waits for you, rose on an error, sky while it works, green when it is done and
/// unread. A pinned session wears a small pin.
struct SessionAvatar: View {
    let title: String
    let color: Color
    var state: SessionState? = nil
    var ring: Color? = nil
    var pinned = false
    var dim = false
    var size: CGFloat = 36
    /// The sidebar row's ring: a hairline on the tile's edge, no glow, as the desktop's rows draw it.
    var quiet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    private var initial: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first.map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        let radius = size * 0.3
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(color.opacity(0.16))
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Aurora.bg3))
            .overlay {
                Text(initial)
                    .font(AuroraFont.ui(size * 0.46, .bold, relativeTo: .body))
                    .foregroundStyle(color)
                    .minimumScaleFactor(0.5)
            }
            .overlay {
                if let ring, quiet {
                    RoundedRectangle(cornerRadius: radius + 1.5, style: .continuous)
                        .strokeBorder(ring.opacity(breathe ? 0.35 : 1), lineWidth: 1.5)
                        .padding(-1.5)
                } else if let ring {
                    RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                        .strokeBorder(ring.opacity(breathe ? 0.35 : 1), lineWidth: 2)
                        .padding(-3.5)
                        .shadow(color: ring.opacity(0.55), radius: 5)
                }
            }
            .frame(width: size, height: size)
            .overlay(alignment: .topTrailing) {
                if pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: size * 0.24, weight: .bold))
                        .foregroundStyle(.white)
                        .rotationEffect(.degrees(40))
                        .frame(width: size * 0.42, height: size * 0.42)
                        .background(Circle().fill(Aurora.violet))
                        .overlay(Circle().strokeBorder(quiet ? Aurora.bg0 : Aurora.bg2, lineWidth: 1.5))
                        .offset(x: size * 0.2, y: -size * 0.2)
                }
            }
            .opacity(dim ? 0.55 : 1)
            .onAppear(perform: animate)
            .onChange(of: state) { animate() }
            .accessibilityHidden(true)
    }

    /// Waiting breathes three times and rests, as Atelier's ring cue does.
    private func animate() {
        breathe = false
        guard !reduceMotion, state == .waiting else { return }
        withAnimation(.easeInOut(duration: 1.1).repeatCount(6, autoreverses: true)) { breathe = true }
    }
}

/// A plain terminal's tile, the size of a session's avatar so their rows line up.
struct TerminalTile: View {
    var running = false
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Aurora.bg3)
            .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .strokeBorder(Aurora.lineStrong, lineWidth: 1))
            .overlay {
                Image(systemName: "apple.terminal")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(running ? Aurora.violetLight : Aurora.text3)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: Workspaces

/// A workspace's glyph: two stacked panes in its color, the brand mark's shape.
struct WorkspaceGlyph: View {
    let color: Color
    var size: CGFloat = 18
    /// Activities use the outline alone.
    var outline = false

    var body: some View {
        Canvas { context, canvasSize in
            let unit = canvasSize.width / 20
            let back = Path(roundedRect: CGRect(x: 6 * unit, y: 2.5 * unit, width: 11 * unit, height: 9.5 * unit),
                            cornerRadius: 2.4 * unit)
            let front = Path(roundedRect: CGRect(x: 3 * unit, y: 7 * unit, width: 11 * unit, height: 9.5 * unit),
                             cornerRadius: 2.4 * unit)
            context.fill(back, with: .color(color.opacity(outline ? 0 : 0.14)))
            context.stroke(back, with: .color(color), lineWidth: 1.3 * unit)
            context.fill(front, with: .color(outline ? Aurora.bg1 : Aurora.bg1))
            context.fill(front, with: .color(color.opacity(outline ? 0.12 : 0.34)))
            context.stroke(front, with: .color(color), lineWidth: 1.5 * unit)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A folded group's dot: the most pressing kind in its color, and how many.
struct GroupDotView: View {
    let dot: GroupDot

    var body: some View {
        let color = Self.color(dot.kind)
        HStack(spacing: 5) {
            ZStack {
                if dot.kind == .resume {
                    Circle().strokeBorder(color, lineWidth: 1.5)
                } else {
                    Circle().fill(color)
                        .shadow(color: dot.kind == .waiting ? color.opacity(0.6) : .clear, radius: 4)
                }
            }
            .frame(width: 8, height: 8)
            Text("\(dot.count)")
                .font(AuroraFont.mono(12, .medium, relativeTo: .caption))
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.label(dot))
    }

    static func color(_ kind: GroupDot.Kind) -> Color {
        switch kind {
        case .waiting: Aurora.waiting
        case .working: Aurora.working
        case .done: Aurora.done
        case .resume: Aurora.violetSoft
        }
    }

    static func label(_ dot: GroupDot) -> String {
        switch dot.kind {
        case .waiting: "\(dot.count) waiting"
        case .working: "\(dot.count) working"
        case .done: "\(dot.count) done"
        case .resume: "\(dot.count) to resume"
        }
    }
}

// MARK: Rings

/// A ring that fills clockwise from 12 o'clock.
struct ProgressRing: View {
    let pct: Double
    let tint: Color
    var size: CGFloat = 14
    var lineWidth: CGFloat = 2

    var body: some View {
        ZStack {
            Circle().stroke(Aurora.lineStrong, lineWidth: lineWidth)
            if pct > 0 {
                Circle()
                    .trim(from: 0, to: min(pct, 100) / 100)
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(0.45), radius: 2)
            }
        }
        .frame(width: size, height: size)
        .animation(Aurora.slow, value: pct)
        .accessibilityHidden(true)
    }
}

// MARK: Chips

/// A small capsule with a hairline: the row's facts.
struct Chip<Content: View>: View {
    var tint: Color = Aurora.text3
    var fill: Color? = nil
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 5) { content }
            .font(AuroraFont.mono(11.5, .medium, relativeTo: .caption2))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(minHeight: 22)
            .background(Capsule().fill(fill ?? Aurora.bg3.opacity(0.7)))
            .overlay(Capsule().strokeBorder(fill == nil ? Aurora.lineStrong : tint.opacity(0.35), lineWidth: 1))
    }
}

/// Model and context: "Opus 5.5 ◔ 64%".
struct ModelChip: View {
    let model: String?
    let contextPct: Double?

    var body: some View {
        Chip {
            if let contextPct {
                ProgressRing(pct: contextPct, tint: Aurora.contextTone(contextPct), size: 12, lineWidth: 1.8)
            }
            if let model { Text(model).foregroundStyle(Aurora.text2) }
            if let contextPct {
                Text("\(Int(contextPct.rounded()))%")
                    .foregroundStyle(contextPct >= 80 ? Aurora.waiting : Aurora.text3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([model, contextPct.map { "\(Int($0.rounded())) percent of context used" }]
            .compactMap { $0 }.joined(separator: ", "))
    }
}

/// The account a session runs as, in its color, when it isn't the default one.
struct AccountChip: View {
    let account: Account

    var body: some View {
        let color = Aurora.personColor(account.color)
        Chip(tint: color, fill: color.opacity(0.1)) {
            Image(systemName: "person.fill").font(.system(size: 9, weight: .bold))
            Text(account.name)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Account \(account.name)")
    }
}

/// Plan mode, or bypassing permissions (in rose: nothing asks first).
struct ModeBadge: View {
    let mode: PermissionMode

    var body: some View {
        let bypass = mode == .bypass
        Text(bypass ? "Bypass" : "Plan")
            .font(AuroraFont.ui(10.5, .semibold, relativeTo: .caption2))
            .tracking(0.7)
            .textCase(.uppercase)
            .foregroundStyle(bypass ? Aurora.textError : Aurora.violetLight)
            .padding(.horizontal, 7)
            .frame(minHeight: 22)
            .background(Capsule().fill((bypass ? Aurora.error : Aurora.violet).opacity(0.12)))
            .overlay(Capsule().strokeBorder((bypass ? Aurora.error : Aurora.violetSoft).opacity(0.45), lineWidth: 1))
            .accessibilityLabel(bypass ? "Bypassing permissions" : "Plan mode")
    }
}

struct AgentsChip: View {
    let count: Int

    var body: some View {
        Chip(tint: Aurora.working) {
            Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 10, weight: .semibold))
            Text(count == 1 ? "1 agent" : "\(count) agents")
        }
        .accessibilityElement(children: .combine)
    }
}

/// A listening port, with its live dot.
struct PortChip: View {
    let port: ListeningPort

    var body: some View {
        Chip(tint: Aurora.text2) {
            Circle().fill(Aurora.done).frame(width: 6, height: 6).shadow(color: Aurora.done.opacity(0.7), radius: 3)
            Text(verbatim: ":\(port.port)")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Port \(port.port)\(port.name.map { ", \($0)" } ?? "")")
    }
}

/// The pull request: its glyph, `#128`, and a dot for its checks (green passing, rose failing, amber pending).
struct PRChip: View {
    let pr: PullRequest

    var body: some View {
        Chip(tint: Aurora.text2) {
            Image(systemName: glyph).font(.system(size: 10, weight: .semibold)).foregroundStyle(glyphColor)
            Text(verbatim: "#\(pr.number)")
            if let checks = pr.checks {
                Circle().fill(Self.color(checks)).frame(width: 6, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var glyph: String {
        switch pr.state {
        case .merged: "arrow.triangle.merge"
        case .closed: "xmark.circle"
        case .open, .draft: "arrow.triangle.pull"
        }
    }

    private var glyphColor: Color {
        switch pr.state {
        case .open: Aurora.done
        case .draft: Aurora.text3
        case .merged: Aurora.violetSoft
        case .closed: Aurora.error
        }
    }

    static func color(_ checks: PullRequest.Checks) -> Color {
        switch checks {
        case .pass: Aurora.done
        case .fail: Aurora.error
        case .pending: Aurora.waiting
        }
    }

    private var label: String {
        let state = switch pr.state {
        case .open: "open"
        case .draft: "draft"
        case .merged: "merged"
        case .closed: "closed"
        }
        let checks = pr.checks.map { checks -> String in
            switch checks {
            case .pass: ", checks passing"
            case .fail: ", checks failing"
            case .pending: ", checks running"
            }
        } ?? ""
        return "Pull request \(pr.number), \(state)\(checks)"
    }
}

// MARK: The second line's chips, as the desktop row draws them

/// Background work as Atelier's chip shows it: the working dot (grey when only capped items remain), then the kinds in
/// words ("2 agents · 1 shell"), as glyphs with counts, or the total alone.
struct WorkChip: View {
    enum Form { case full, compact, total }
    let work: WorkCounts
    let form: Form

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(work.idle ? Aurora.text4 : Aurora.working).frame(width: 5, height: 5)
            switch form {
            case .full:
                Text(RowLook.workFull(work))
            case .compact:
                HStack(spacing: 6) {
                    part("sparkle", work.agents)
                    part("apple.terminal", work.shells)
                    part("waveform.path.ecg", work.monitors)
                    part("circle.dashed", work.tasks)
                }
            case .total:
                Text("\(work.agents + work.shells + work.monitors + work.tasks)")
            }
        }
        .font(AuroraFont.ui(12, .medium, relativeTo: .caption))
        .monospacedDigit()
        .foregroundStyle(work.idle ? Aurora.text3 : Aurora.text2)
        .lineLimit(1)
        .padding(.leading, 6)
        .padding(.trailing, 7)
        .frame(minHeight: 19)
        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func part(_ symbol: String, _ count: Int) -> some View {
        if count > 0 {
            HStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).opacity(0.85)
                Text("\(count)")
            }
        }
    }
}

/// A wake-up set: a clock, and the next one's time when it has one (the narrow forms keep the clock alone).
struct WakeChip: View {
    let time: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "clock").font(.system(size: 10, weight: .semibold))
            if let time {
                Text(time).font(AuroraFont.mono(11.5, relativeTo: .caption2))
            }
        }
        .foregroundStyle(Aurora.text3)
        .padding(.horizontal, time == nil ? 4 : 6)
        .frame(minHeight: 19)
        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// Plan mode as the desktop row's outlined "PLAN" ("P" when short); bypassing permissions as a rose "!" ring.
struct RowModeBadge: View {
    let mode: PermissionMode
    var short = false

    var body: some View {
        if mode == .bypass {
            Text("!")
                .font(AuroraFont.ui(11, .bold, relativeTo: .caption2))
                .foregroundStyle(Aurora.textError)
                .frame(width: 19, height: 19)
                .overlay(Circle().strokeBorder(Aurora.error.opacity(0.55), lineWidth: 1))
                .accessibilityHidden(true)
        } else {
            Text(short ? "P" : "PLAN")
                .font(AuroraFont.ui(10.5, .semibold, relativeTo: .caption2))
                .tracking(short ? 0 : 0.6)
                .foregroundStyle(Aurora.text2)
                .padding(.horizontal, short ? 0 : 6)
                .frame(minWidth: 19, minHeight: 19)
                .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
                .accessibilityHidden(true)
        }
    }
}

/// The ports at the end of a row's second line: the first one with its live dot, and how many more.
struct RowPorts: View {
    let first: ListeningPort
    let more: Int

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Aurora.done).frame(width: 5, height: 5)
            Text(verbatim: ":\(first.port)")
            if more > 0 { Text("+\(more)").foregroundStyle(Aurora.text4) }
        }
        .font(AuroraFont.mono(11.5, relativeTo: .caption2))
        .foregroundStyle(Aurora.text3)
        .padding(.horizontal, 6)
        .frame(minHeight: 19)
        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
        .fixedSize()
        .accessibilityHidden(true)
    }
}

/// "28m ago", kept current.
struct AgoText: View {
    /// Milliseconds since 1970.
    let at: Double

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(Self.text(at, now: context.date))
                .font(AuroraFont.mono(12.5, relativeTo: .footnote))
                .foregroundStyle(Aurora.text4)
                .lineLimit(1)
        }
    }

    static func text(_ at: Double, now: Date) -> String {
        let seconds = max(now.timeIntervalSince1970 - at / 1000, 0)
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60))m ago"
        case ..<86_400: return "\(Int(seconds / 3600))h ago"
        default: return "\(Int(seconds / 86_400))d ago"
        }
    }
}

// MARK: Layout

/// Lays its children out in lines, wrapping to the next line when one is full: chips never get cut.
struct FlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let lines = arrange(subviews, width: width)
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(lines.count - 1, 0))
        let used = lines.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = line.indices.isEmpty ? size.width : line.width + spacing + size.width
            if needed > width, !line.indices.isEmpty {
                lines.append(line)
                line = Line()
            }
            line.width = line.indices.isEmpty ? size.width : line.width + spacing + size.width
            line.height = max(line.height, size.height)
            line.indices.append(index)
        }
        if !line.indices.isEmpty { lines.append(line) }
        return lines
    }
}
