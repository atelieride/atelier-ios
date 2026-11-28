import Foundation

/// What the Background sheet lists, in the words of Atelier's Background popover: sections in the chip's order (each
/// agent followed by what it launched), then the wake-ups; each row with what it is, how it runs and for how long.
public enum BackgroundLook {
    public enum Section: String, Sendable, CaseIterable {
        case agents, shells, monitors, tasks, scheduled

        public var title: String {
            switch self {
            case .agents: "Agents"
            case .shells: "Shells"
            case .monitors: "Monitors"
            case .tasks: "Tasks"
            case .scheduled: "Scheduled"
            }
        }
    }

    public enum Glyph: Sendable, Hashable { case agent, shell, monitor, task, loop, cron }

    public struct Row: Sendable, Hashable, Identifiable {
        public let id: String
        public let glyph: Glyph
        public let label: String
        /// A shell's or monitor's command, shown in the code font.
        public let command: String?
        /// How it runs when it isn't plain work: waiting on its shell, past its cap, a watcher, a server, a wake-up.
        public let note: String?
        /// Right side: how long it has run, or a wake-up's clock time.
        public let trailing: String?
        /// Counts as work now: the working dot.
        public let live: Bool
        /// Launched by the agent above it.
        public let nested: Bool
    }

    public struct Group: Sendable, Hashable, Identifiable {
        public let section: Section
        public let rows: [Row]
        public var id: String { section.rawValue }
    }

    /// The sections that have rows.
    public static func groups(_ list: BackgroundList, now: Date, calendar: Calendar = .current) -> [Group] {
        var rows: [Section: [Row]] = [:]
        for (index, item) in list.items.enumerated() {
            // A nested item comes right after the agent that launched it, and stays with it, whatever its kind.
            let section: Section = if item.nested {
                .agents
            } else {
                switch item.kind {
                case .agent: .agents
                case .shell: .shells
                case .monitor: .monitors
                case .other: .tasks
                }
            }
            rows[section, default: []].append(row(item, index: index, now: now, nested: item.nested))
        }
        for (index, wake) in list.wakes.enumerated() {
            rows[.scheduled, default: []].append(row(wake, index: index, now: now, calendar: calendar))
        }
        return Section.allCases.compactMap { section in rows[section].map { Group(section: section, rows: $0) } }
    }

    private static func row(_ item: BackgroundList.Item, index: Int, now: Date, nested: Bool) -> Row {
        let glyph: Glyph = switch item.kind {
        case .agent: .agent
        case .shell: .shell
        case .monitor: .monitor
        case .other: .task
        }
        let note: String? = switch item.state {
        case .running: item.waiting ? "Waiting on its shell" : nil
        case .idle: "Past 30 min · not counted"
        case .watcher: "Watcher · not counted"
        case .server: item.ports.isEmpty ? "Server · not counted" : "Server · " + item.ports.map { ":\($0)" }.joined(separator: " ")
        }
        let trailing = item.since.map { elapsed(now.timeIntervalSince1970 * 1000 - $0) }
        return Row(id: "item-\(index)", glyph: glyph, label: item.label, command: item.command, note: note,
                   trailing: trailing, live: item.state == .running, nested: nested)
    }

    private static func row(_ wake: BackgroundList.Wake, index: Int, now: Date, calendar: Calendar) -> Row {
        let nowMs = now.timeIntervalSince1970 * 1000
        let when: String? = wake.next.map { $0 <= nowMs ? "now" : "in \(elapsed($0 - nowMs))" }
        let note: String = if wake.loop {
            // A fired wake-up: Claude is on it (the computer says so), or the turn ended without the next one.
            ["Self-paced loop", when ?? (wake.checking ? "checking now" : "wake-up passed")].joined(separator: " · ")
        } else {
            [wake.recurring ? "Repeats" : "Once", when].compactMap { $0 }.joined(separator: " · ")
        }
        let time = wake.next.map { next -> String in
            let parts = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: next / 1000))
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        return Row(id: "wake-\(index)", glyph: wake.loop ? .loop : .cron, label: wake.label, command: nil, note: note,
                   trailing: time, live: false, nested: false)
    }

    /// "42 s", "12 min", "1 h 20 min", "2 h": at least 1 s, as the desktop's Background popover counts.
    public static func elapsed(_ ms: Double) -> String {
        let seconds = Int((ms / 1000).rounded())
        if seconds < 60 { return "\(max(1, seconds)) s" }
        let minutes = max(1, Int((ms / 60_000).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 || hours >= 10 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
