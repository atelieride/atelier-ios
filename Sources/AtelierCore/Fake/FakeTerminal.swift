#if DEBUG
import Foundation

/// One fake terminal: a few lines of history, a prompt, and a line editor that echoes what's typed. Enough to see
/// the terminal screen, type into it and watch it redraw at another size. A full-screen Claude draws as Claude Code's
/// full-screen renderer does: the alternate screen, the mouse tracked, a long transcript scrolled by the wheel.
@MainActor
final class FakeTerminal {
    let claude: Bool
    let fullScreen: Bool
    var size = TerminalSize(cols: 80, rows: 24)
    private var history: [String]
    private var line = ""
    private let projectName: String

    // Aurora's colors as 24-bit SGR.
    private static let violet = "\u{1b}[38;2;139;92;246m"
    private static let pink = "\u{1b}[38;2;236;72;153m"
    private static let teal = "\u{1b}[38;2;94;234;212m"
    private static let amber = "\u{1b}[38;2;251;191;36m"
    private static let green = "\u{1b}[38;2;52;211;153m"
    private static let rose = "\u{1b}[38;2;251;113;133m"
    private static let dim = "\u{1b}[38;2;100;98;133m"
    private static let bold = "\u{1b}[1m"
    private static let reset = "\u{1b}[0m"

    /// The full-screen transcript, and how many lines the wheel moved it back from its end.
    private var transcript: [String] = []
    private var scrolledBack = 0

    init(session: Session, projectName: String, fullScreen: Bool = false) {
        claude = session.claude
        self.fullScreen = fullScreen && session.claude
        self.projectName = projectName
        history = Self.opening(for: session)
        if self.fullScreen {
            // Numbered lines a test reads back to know how far the screen moved.
            transcript = (1...400).map { n in
                let number = String(format: "#%03d", n)
                return n % 4 == 0 ? "\(Self.dim)\(number)   ⎿  Updated docs/sidebar.md\(Self.reset)"
                    : "\(Self.dim)\(number)\(Self.reset) \(Self.violet)⏺\(Self.reset) Step \(n) of the docs pass."
            }
        }
    }

    private var prompt: String {
        claude ? "\(Self.violet)❯\(Self.reset) " : "\(Self.teal)~/\(projectName)\(Self.reset) \(Self.violet)❯\(Self.reset) "
    }

    /// The screen as a `snapshot` sends it: a full-screen Claude's also turns focus reporting (1004) on again, which
    /// Claude Code asked for once and Atelier's snapshot restores. A terminal answers 1004 at once with whether it has
    /// the focus.
    func snapshot() -> String {
        fullScreen ? "\u{1b}[?1004h" + screen() : screen()
    }

    /// The whole screen, as a redraw after a resize (or within a `snapshot`).
    func screen() -> String {
        // The alternate screen, then mouse tracking (1000) reported as SGR (1006), as Claude Code's renderer asks.
        if fullScreen { return "\u{1b}[?1049h\u{1b}[?1000h\u{1b}[?1006h" + frame() }
        var out = "\(Self.reset)\u{1b}[H\u{1b}[2J\u{1b}[3J"
        let lines = (claude ? banner() : []) + history
        // No history: the prompt goes on the first row.
        out += lines.map { $0 + "\r\n" }.joined()
        out += prompt + line.replacingOccurrences(of: "\n", with: "\r\n  ")
        return out
    }

    /// The full-screen picture: the transcript's visible part, a rule, the prompt.
    private func frame() -> String {
        let visible = max(size.rows - 2, 1)
        scrolledBack = min(max(scrolledBack, 0), max(transcript.count - visible, 0))
        let first = max(transcript.count - visible - scrolledBack, 0)
        var out = "\(Self.reset)\u{1b}[H\u{1b}[2J"
        for (row, text) in transcript[first..<min(first + visible, transcript.count)].enumerated() {
            out += "\u{1b}[\(row + 1);1H" + text
        }
        out += "\u{1b}[\(visible + 1);1H\(Self.dim)\(String(repeating: "─", count: max(min(size.cols, 80), 1)))\(Self.reset)"
        out += "\u{1b}[\(visible + 2);1H" + prompt + line
        return out
    }

    private func banner() -> [String] {
        let width = max(min(size.cols, 46) - 2, 20)
        let title = " ✻ Claude Code · \(projectName)"
        let padded = title + String(repeating: " ", count: max(width - title.count, 0))
        return [
            "\(Self.pink)╭\(String(repeating: "─", count: width))╮\(Self.reset)",
            "\(Self.pink)│\(Self.reset)\(Self.bold)\(padded)\(Self.reset)\(Self.pink)│\(Self.reset)",
            "\(Self.pink)╰\(String(repeating: "─", count: width))╯\(Self.reset)",
            "",
        ]
    }

    /// What the program prints back for typed input.
    func type(_ text: String) -> String {
        var out = ""
        var scalars = Array(text.unicodeScalars)[...]
        var wheeled = false
        while let scalar = scalars.popFirst() {
            switch scalar {
            case "\u{1b}":
                if fullScreen, scalars.starts(with: ["[", "<"] as [Unicode.Scalar]) {
                    // An SGR mouse report, ESC [ < button ; col ; row M: 64 is the wheel up, 65 down (the
                    // modifier bits 4, 8 and 16 aside). A notch moves the transcript one line.
                    scalars.removeFirst(2)
                    var report = ""
                    while let next = scalars.popFirst(), next != "M", next != "m" { report.unicodeScalars.append(next) }
                    let button = report.split(separator: ";").first.flatMap { Int($0) }.map { $0 & ~(4 | 8 | 16) }
                    if button == 64 { scrolledBack += 1 } else if button == 65 { scrolledBack -= 1 }
                    wheeled = true
                } else if scalars.first == "\r" {
                    // ESC CR: a newline inside the prompt (Shift+Return in Claude Code).
                    scalars.removeFirst()
                    line += "\n"
                    out += "\r\n  "
                } else if scalars.first == "[" || scalars.first == "O" {
                    // Arrows and other keys: consumed, nothing to show.
                    scalars.removeFirst()
                    while let next = scalars.popFirst(), !(next.properties.isAlphabetic || next == "~") {}
                }
            case "\r", "\n":
                out += submit()
            case "\u{7f}", "\u{8}":
                if !line.isEmpty, line.last != "\n" {
                    line.removeLast()
                    out += "\u{8} \u{8}"
                }
            case "\u{3}":
                history.append(prompt + line + "^C")
                line = ""
                out += "^C\r\n" + prompt
            case "\t":
                break
            default:
                if scalar.value >= 0x20 {
                    line.unicodeScalars.append(scalar)
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return wheeled ? out + frame() : out
    }

    private func submit() -> String {
        let command = line
        line = ""
        if fullScreen {
            // The prompt and its reply join the transcript, which follows its end again.
            transcript.append(prompt + command)
            transcript.append(contentsOf: claudeReply(command))
            scrolledBack = 0
            return frame()
        }
        history.append(prompt + command.replacingOccurrences(of: "\n", with: "\r\n  "))
        let reply = claude ? claudeReply(command) : shellReply(command)
        history.append(contentsOf: reply)
        return "\r\n" + reply.map { $0 + "\r\n" }.joined() + prompt
    }

    private func shellReply(_ command: String) -> [String] {
        let words = command.split(separator: " ", maxSplits: 1).map(String.init)
        switch words.first {
        case nil: return []
        case "echo": return [words.count > 1 ? words[1] : ""]
        case "ls": return ["README.md  package.json  src  tests"]
        case "pwd": return ["~/\(projectName)"]
        case "clear":
            history = []
            return []
        default: return ["zsh: command not found: \(words[0])"]
        }
    }

    private func claudeReply(_ prompt: String) -> [String] {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return ["", "\(Self.violet)⏺\(Self.reset) On it. Reading the files involved first.", "",
                "\(Self.dim)  ⎿  Read src/sidebar/Sidebar.tsx (214 lines)\(Self.reset)", ""]
    }

    private static func opening(for session: Session) -> [String] {
        switch session.id {
        case "s-refactor":
            return [
                "\(violet)❯\(reset) Split the sidebar into a list and a row component, keep the keyboard behaviour.",
                "",
                "\(violet)⏺\(reset) I'll extract SidebarRow and keep focus handling in the list.",
                "\(dim)  ⎿  Read src/sidebar/Sidebar.tsx (412 lines)\(reset)",
                "",
                "\(violet)⏺\(reset) \(bold)Bash\(reset)(npm test -- sidebar)",
                "",
                "\(amber)╭─ Allow this command? ─────────────────\(reset)",
                "\(amber)│\(reset) \(violet)❯\(reset) 1. Yes",
                "\(amber)│\(reset)   2. Yes, and don't ask again for npm test",
                "\(amber)│\(reset)   3. No, tell Claude what to do instead",
                "\(amber)╰───────────────────────────────────────\(reset)",
            ]
        case "s-dev":
            return [
                "\(teal)~/aurora-web\(reset) \(violet)❯\(reset) npm run dev",
                "",
                "  \(green)VITE v7.1.0\(reset)  ready in 412 ms",
                "",
                "  \(green)➜\(reset)  \(bold)Local\(reset):   http://localhost:5173/",
                "  \(dim)➜  Network: use --host to expose\(reset)",
                "",
                "\(dim)12:04:31\(reset) \(teal)[vite]\(reset) hmr update /src/sidebar/Sidebar.tsx",
                "\(dim)12:06:02\(reset) \(teal)[vite]\(reset) hmr update /src/sidebar/SidebarRow.tsx",
            ]
        case "s-limits":
            return [
                "\(violet)❯\(reset) Add per-room frame limits and close with 4429 beyond them.",
                "",
                "\(violet)⏺\(reset) Counting frames and bytes per connection in a 10 s window.",
                "\(dim)  ⎿  Updated src/room.ts with 38 additions\(reset)",
                "",
                "\(pink)✻\(reset) Running the tests…",
            ]
        case "s-flaky":
            return [
                "\(violet)❯\(reset) The reconnect test fails one run in ten. Find out why.",
                "",
                "\(violet)⏺\(reset) The test waited a fixed 50 ms; the backoff's jitter can exceed it.",
                "\(dim)  ⎿  Updated tests/reconnect.test.ts\(reset)",
                "",
                "\(green)⏺\(reset) The pull request is all green; it only waits for a review now.",
            ]
        case "s-pairing":
            return [
                "\(violet)❯\(reset) Polish the pairing screen's error states.",
                "",
                "\(rose)⏺\(reset) API Error: the request timed out. Retrying won't help until the network is back.",
            ]
        case "s-tests":
            return [
                "\(violet)❯\(reset) Snapshot tests for the new rows, every state.",
                "",
                "\(violet)⏺\(reset) Two agents are writing the waiting and error cases in parallel.",
                "\(dim)  ⎿  Edit SidebarRow.test.tsx\(reset)",
                "",
                "\(pink)✻\(reset) Planning…",
            ]
        case "s-docs":
            return [
                "\(violet)❯\(reset) Update the docs for the sidebar's new rows.",
                "",
                "\(green)⏺\(reset) Done: README and the sidebar guide, 212 lines added.",
            ]
        case "s-question":
            return [
                "\(violet)❯\(reset) Pick a cap for the reconnect backoff.",
                "",
                "\(amber)?\(reset) Which cap should reconnects use?",
                "\(amber)│\(reset) \(violet)❯\(reset) 1. 30 seconds",
                "\(amber)│\(reset)   2. 2 minutes",
            ]
        case "s-migrate":
            return [
                "\(violet)❯\(reset) Move the keychain items to the shared group.",
                "",
                "\(violet)⏺\(reset) \(bold)Edit\(reset)(Vault.swift)",
                "",
                "\(amber)╭─ Allow this edit? ────────────────────\(reset)",
                "\(amber)│\(reset) \(violet)❯\(reset) 1. Yes, allow all edits this session",
                "\(amber)│\(reset)   2. No, tell Claude what to do instead",
                "\(amber)╰───────────────────────────────────────\(reset)",
            ]
        case "s-logs":
            return [
                "\(teal)~/relay\(reset) \(violet)❯\(reset) wrangler dev",
                "",
                "  \(green)⎔\(reset) Ready on \(bold)http://localhost:8787\(reset)",
                "\(dim)[wrangler] GET /v1/health 200 OK (2ms)\(reset)",
            ]
        default:
            return []
        }
    }
}
#endif
