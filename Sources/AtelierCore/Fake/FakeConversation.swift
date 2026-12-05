#if DEBUG
import Foundation
import notify

/// What the fake host's Claude sessions hold as conversations (protocol §6.6): their transcripts as entries, and the
/// dialogs their screens show. s-refactor has a long transcript (160 entries, every kind) to page through, s-flaky a
/// long one of Markdown replies (47 entries) that opens at its very bottom; the other sessions a few entries from their
/// terminal's opening.
enum FakeConversation {
    /// Entries per page: within the contract's 200, and small enough that s-refactor takes four pages.
    static let pageSize = 40

    // MARK: Transcripts

    /// Entries numbered from 1, `step` milliseconds apart from `start`.
    private struct Transcript {
        var entries: [Entry] = []
        let start: Double
        let step: Double

        var count: Int { entries.count }

        mutating func add(_ body: Entry.Body, interrupted: Bool = false) {
            let n = entries.count + 1
            entries.append(Entry(n: n, at: start + Double(n - 1) * step, interrupted: interrupted, body))
        }
    }

    private static let minute = 60_000.0

    /// The sidebar refactor, from the first prompt to the tests it waits to run (entry 160, the Bash call its
    /// permission is about).
    static func refactor(now: Double, richReply: Bool = false) -> [Entry] {
        // The last entry two minutes ago, as s-refactor's row says, 20 seconds apart.
        var t = Transcript(start: now - 2 * minute - 159 * 20_000, step: 20_000)
        t.add(.prompt("Split the sidebar into a list and a row component, keep the keyboard behaviour."))
        t.add(.tool(ToolCall(tool: "Read", target: "src/sidebar/Sidebar.tsx", status: .ok, summary: "412 lines")))
        t.add(.tool(ToolCall(tool: "Grep", target: "onKeyDown|tabIndex", status: .ok, summary: "3 files", detail: """
            src/sidebar/Sidebar.tsx
            src/sidebar/useRovingFocus.ts
            src/sidebar/Sidebar.test.tsx
            """)))
        t.add(.reply(overview))
        if richReply { t.add(.reply(richSample)) }
        t.add(.question([AskedQuestion(header: "Focus ring", question: "Where should the focus ring live?", options: [
            AskedQuestion.Option(label: "In the row", description: "Each row draws its own ring"),
            AskedQuestion.Option(label: "In the list", description: "One ring that moves with the focus"),
        ])], status: .ok))
        t.add(.answer("Where should the focus ring live? → In the row"))
        t.add(.tool(ToolCall(tool: "ExitPlanMode", status: .ok, summary: "Approved", detail: refactorPlan)))
        t.add(.todos([
            TodoItem(text: "Extract SidebarRow", status: .inProgress),
            TodoItem(text: "Move the roving focus into SidebarList", status: .pending),
            TodoItem(text: "Update the keyboard tests", status: .pending),
            TodoItem(text: "Run the sidebar tests", status: .pending),
        ]))
        t.add(.agent(AgentRun(description: "Find every keyboard handler in the sidebar", status: .ok, report: """
            Three handlers, all in `Sidebar.tsx`:

            - `onKeyDown` on the list: arrows, Home, End
            - `onKeyDown` on each row: Enter opens, Space pins
            - `onFocus` on each row: keeps `focused` in step

            Nothing outside the sidebar listens to these keys.
            """)))
        t.add(.tool(ToolCall(tool: "Write", target: "src/sidebar/SidebarRow.tsx", status: .ok, summary: "64 lines")))
        t.add(.tool(ToolCall(tool: "Edit", target: "src/sidebar/Sidebar.tsx", status: .ok, summary: "+1 −4",
                             detail: sidebarDiff)))
        t.add(.tool(ToolCall(tool: "Bash", target: "npx tsc --noEmit", status: .ok, summary: "No output")))
        t.add(.reply("`SidebarRow` is out. The list still owns the focus; next, `SidebarList` takes the arrow keys."))
        t.add(.tool(ToolCall(tool: "Read", target: "src/sidebar/SidebarList.tsx", status: .ok, summary: "214 lines")))

        // The long middle: each part of the sidebar read, edited, type-checked and tested in turn.
        let specials: [Int: (Entry.Body, Bool)] = [
            60: (.agent(AgentRun(description: "Check the rows against the design tokens", status: .ok, report: """
                Every row uses the tokens. Two hover colors were hard-coded; both now use `--bg-2`.
                """)), false),
            90: (.compact, false),
            91: (.reply("Where things stand: rows are split out and the list owns the focus. Four parts are left."),
                 false),
            118: (.tool(ToolCall(tool: "Bash", target: "npm run storybook", status: .error, summary: "Interrupted")),
                  true),
            119: (.prompt("Skip Storybook, a build is enough."), false),
            120: (.tool(ToolCall(tool: "Bash", target: "npm run build-storybook", status: .ok, summary: "3 lines",
                                 detail: """
                                     info => Building manager..
                                     info => Building preview..
                                     info => Output directory: storybook-static
                                     """)), false),
            135: (.todos([
                TodoItem(text: "Extract SidebarRow", status: .completed),
                TodoItem(text: "Move the roving focus into SidebarList", status: .completed),
                TodoItem(text: "Update the keyboard tests", status: .inProgress),
                TodoItem(text: "Run the sidebar tests", status: .pending),
            ]), false),
        ]
        let parts = ["SidebarSection", "SidebarHeader", "SidebarFooter", "SidebarGroup", "SidebarBadge",
                     "SidebarSearch", "SidebarEmpty", "SidebarMenu"]
        var step = 0
        while t.count < 148 {
            if let special = specials[t.count + 1] {
                t.add(special.0, interrupted: special.1)
                continue
            }
            let part = parts[(step / 5) % parts.count]
            let path = "src/sidebar/\(part).tsx"
            switch step % 5 {
            case 0:
                t.add(.tool(ToolCall(tool: "Read", target: path, status: .ok,
                                     summary: "\(40 + (step * 7) % 90) lines")))
            case 1:
                t.add(.tool(ToolCall(tool: "Edit", target: path, status: .ok, summary: "+2 −1",
                                     detail: propsDiff(part, line: 8 + step % 13))))
            case 2:
                t.add(.tool(ToolCall(tool: "Bash", target: "npx tsc --noEmit", status: .ok, summary: "No output")))
            case 3:
                t.add(.tool(ToolCall(tool: "Bash", target: "npm test -- \(part)", status: .ok, summary: "3 lines",
                                     detail: "PASS src/sidebar/\(part).test.tsx\n\nTests: \(3 + step % 6) passed")))
            default:
                let said = ["takes its item from the list now, like the row.", "no longer reads the sidebar's state.",
                            "passes its tests with the new props."]
                t.add(.reply("`\(part)` \(said[(step / (5 * parts.count)) % said.count])"))
            }
            step += 1
        }

        t.add(.prompt("Explain the focus handling before you go on."))
        t.add(.reply("""
            The list keeps a single roving tab stop: only the focused row has `tabIndex={0}`, every other row \
            `-1`. The arrow keys move
            """), interrupted: true)
        t.add(.prompt("Shorter. Show me the handler."))
        t.add(.reply("""
            The list's handler, in one line as it is now:

            ```tsx
            \(longLine)
            ```

            Rows never move the focus themselves.
            """))
        t.add(.tool(ToolCall(tool: "Read", target: "src/sidebar/SidebarRow.tsx", status: .ok, summary: "96 lines")))
        t.add(.tool(ToolCall(tool: "Edit", target: "src/sidebar/SidebarRow.tsx", status: .ok, summary: "+12 −4",
                             detail: rowDiff)))
        t.add(.reply("The row takes `item`, `focused` and `onOpen` from the list, and handles Enter itself."))
        t.add(.tool(ToolCall(tool: "Bash", target: "npm test -- --watch", status: .error, summary: "Rejected",
                             feedback: "Run it once, without watch mode.")))
        t.add(.tool(ToolCall(tool: "Grep", target: "\"test\":", status: .ok, summary: "1 file",
                             detail: "package.json:9:    \"test\": \"jest\",")))
        t.add(.todos([
            TodoItem(text: "Extract SidebarRow", status: .completed),
            TodoItem(text: "Move the roving focus into SidebarList", status: .completed),
            TodoItem(text: "Update the keyboard tests", status: .completed),
            TodoItem(text: "Run the sidebar tests", status: .inProgress),
        ]))
        t.add(.reply("Running the sidebar tests."))
        t.add(.tool(ToolCall(tool: "Bash", target: "npm test -- sidebar", status: .running)))
        return t.entries
    }

    private static let overview = """
        ## What moves where

        `Sidebar.tsx` does three jobs today: it lists the sections, draws each row and handles the keys.

        | Part | Today | After |
        |---|---|---|
        | Sections and their order | `Sidebar.tsx` | `SidebarList.tsx` |
        | One row | `Sidebar.tsx` | `SidebarRow.tsx` |
        | Arrows, Home, End | `Sidebar.tsx` | `SidebarList.tsx` |

        > The keyboard behaviour stays in the list: a row never moves the focus by itself.

        ---

        1. Extract `SidebarRow` with the props the list passes today.
        2. Move the roving focus into `SidebarList`.
        3. Keep every keyboard test passing.

        - No visual change.
        - No new dependency.
        """

    /// A reply with every Markdown construct the conversation draws: inline styles, a link, nested and task lists,
    /// a code block wider than the screen, a quote and a rule.
    private static let richSample = """
        # Selection sample

        A paragraph with **bold**, *italic*, ~~struck~~, a [link](https://example.org) and `inline code` that wraps \
        onto a second line at the phone's width.

        ## Lists

        1. First step with `code`
        2. Second step
           - nested bullet
           - another nested bullet
        - [x] a done task
        - [ ] an open task

        ### Code

        ```swift
        let selection = text.selectedRange // a line long enough to scroll sideways inside its block on any iPhone width
        ```

        > A quote with **bold** inside.

        ---

        Last paragraph after a rule.
        """

    private static let refactorPlan = """
        # Plan

        1. Extract `SidebarRow` from `Sidebar.tsx`.
        2. Move the roving focus into `SidebarList`.
        3. Keep the keyboard tests as they are, and make them pass.
        """

    /// A line of exactly 200 columns, for a code block that scrolls sideways.
    private static let longLine = "const onKeyDown = (event: KeyboardEvent<HTMLElement>) => { const next = event.key "
        + "=== \"ArrowDown\" ? focused + 1 : event.key === \"ArrowUp\" ? focused - 1 : event.key === \"Home\" ? 0 : "
        + "end; focus(next) };"

    private static let sidebarDiff = """
        @@ -1,5 +1,2 @@
        -import { useRovingFocus } from "./useRovingFocus";
        +import { SidebarRow } from "./SidebarRow";
        -function Row({ item, focused }: RowProps) {
        -  return <li className="row">{item.title}</li>;
        -}
         export function Sidebar() {
        """

    /// SidebarRow's props, from the list rather than its own hook: 12 lines added, 4 removed.
    private static let rowDiff = [
        "@@ -1,10 +1,18 @@",
        " import type { KeyboardEvent } from \"react\";",
        "-import { useSidebar } from \"./useSidebar\";",
        "+import type { SidebarItem } from \"./types\";",
        " ",
        "-export function SidebarRow({ id }: { id: string }) {",
        "-  const { item, focused } = useSidebar(id);",
        "+type Props = {",
        "+  item: SidebarItem;",
        "+  focused: boolean;",
        "+  onOpen: (id: string) => void;",
        "+};",
        "+",
        "+export function SidebarRow({ item, focused, onOpen }: Props) {",
        "+  const onKeyDown = (event: KeyboardEvent<HTMLLIElement>) => {",
        "+    if (event.key === \"Enter\") onOpen(item.id);",
        "+  };",
        "   return (",
        "-    <li className=\"row\" aria-selected={focused}>",
        "+    <li className=\"row\" aria-selected={focused} onKeyDown={onKeyDown}>",
        "       {item.title}",
        "     </li>",
        "   );",
    ].joined(separator: "\n")

    private static func propsDiff(_ part: String, line: Int) -> String {
        """
        @@ -\(line),3 +\(line),4 @@
         export function \(part)(props: Props) {
        -  const { item } = useSidebar(props.id);
        +  const { item } = props;
        +  const label = item.title;
           return (
        """
    }

    /// A few entries from the session's terminal opening, for the Claude sessions other than s-refactor; s-flaky's
    /// long conversation (`flaky`), with `longCode` at its end when asked for.
    static func short(for session: Session, now: Double, longCode: Bool = false) -> [Entry] {
        let last = session.lastMessageAt ?? now
        var t = Transcript(start: last - 4 * minute, step: minute)
        switch session.id {
        case "s-tests":
            t.add(.prompt("Snapshot tests for the new rows, every state."))
            t.add(.reply("Two agents are writing the waiting and error cases in parallel."))
            t.add(.agent(AgentRun(description: "Write the waiting cases", status: .running)))
            t.add(.agent(AgentRun(description: "Write the error cases", status: .running)))
            t.add(.tool(ToolCall(tool: "Edit", target: "src/sidebar/SidebarRow.test.tsx", status: .running)))
        case "s-docs":
            t.add(.prompt("Update the docs for the sidebar's new rows."))
            t.add(.tool(ToolCall(tool: "Edit", target: "docs/sidebar.md", status: .ok, summary: "+180 −32")))
            t.add(.tool(ToolCall(tool: "Edit", target: "README.md", status: .ok, summary: "+32 −8")))
            t.add(.reply("Done: README and the sidebar guide, 212 lines added."))
        case "s-polish":
            t.add(.prompt("Polish the empty states."))
            t.add(.tool(ToolCall(tool: "Read", target: "src/components/EmptyState.tsx", status: .ok,
                                 summary: "58 lines")))
            t.add(.tool(ToolCall(tool: "Edit", target: "src/components/EmptyState.tsx", status: .ok,
                                 summary: "+9 −2")))
            t.add(.reply("Each empty state now says what to do next, with one button for it."))
        case "s-limits":
            t.add(.prompt("Add per-room frame limits and close with 4429 beyond them."))
            t.add(.reply("Counting frames and bytes per connection in a 10 s window."))
            t.add(.tool(ToolCall(tool: "Edit", target: "src/room.ts", status: .ok, summary: "+38 −0")))
            t.add(.tool(ToolCall(tool: "Bash", target: "npm test -- limits", status: .running)))
        case "s-question":
            t.add(.prompt("Pick a cap for the reconnect backoff."))
            t.add(.tool(ToolCall(tool: "Read", target: "src/backoff.ts", status: .ok, summary: "64 lines")))
            t.add(.reply("Two things to settle before I change it."))
            t.add(.question(backoffQuestions, status: .running))
        case "s-flaky":
            return flaky(last: last, longCode: longCode)
        case "s-pairing":
            t.add(.prompt("Polish the pairing screen's error states."))
            t.add(.tool(ToolCall(tool: "Read", target: "Sources/Pairing/PairingView.swift", status: .ok,
                                 summary: "143 lines")))
            t.add(.reply("API Error: the request timed out. Retrying won't help until the network is back."))
        case "s-migrate":
            t.add(.prompt("Move the keychain items to the shared group."))
            t.add(.tool(ToolCall(tool: "Read", target: "Sources/Vault.swift", status: .ok, summary: "120 lines")))
            t.add(.tool(ToolCall(tool: "Edit", target: "Sources/Vault.swift", status: .running, detail: """
                @@ -12,2 +12,3 @@
                 let query: [String: Any] = [
                     kSecAttrService as String: service,
                +    kSecAttrAccessGroup as String: group,
                """)))
        default:
            t.add(.prompt(session.title))
            t.add(.reply("On it."))
        }
        return t.entries
    }

    /// s-flaky's conversation: a long hunt for a flaky test, as real conversations go, mostly long Markdown replies
    /// (paragraphs, lists, a bold line) with tool rows between them, ending on two long replies with a tool row
    /// between, and with `longCode` one more reply, the test file in a code block of 40 lines. Longer than a page, the
    /// last entry at `last`, a minute apart.
    static func flaky(last: Double, longCode: Bool = false) -> [Entry] {
        var bodies: [Entry.Body] = [
            .prompt("The reconnect test fails one run in ten. Find out why."),
            .tool(ToolCall(tool: "Read", target: "tests/reconnect.test.ts", status: .ok, summary: "88 lines")),
            .tool(ToolCall(tool: "Read", target: "src/backoff.ts", status: .ok, summary: "64 lines")),
            .reply(flakyFindings),
        ]
        let suspects = ["the fixed 50 ms wait", "the shared fake clock", "the socket's close event",
                        "the retry counter", "the jitter's seed", "the test's teardown", "the relay stub",
                        "the timer queue", "the reconnect event", "the ping interval", "the buffer flush",
                        "the room's cleanup", "the token refresh", "the clock skew", "the DNS cache",
                        "the keep-alive", "the log writer", "the port reuse"]
        for (index, suspect) in suspects.enumerated() {
            let runs = 50 * (index + 1)
            bodies.append(.tool(ToolCall(tool: "Bash", target: "npm test -- reconnect --repeat \(runs)", status: .ok,
                                         summary: "3 lines", detail: """
                                             PASS tests/reconnect.test.ts
                                             Tests: \(runs - 1 - index % 3) passed, \(1 + index % 3) failed
                                             Time: \(3 + index).2 s
                                             """)))
            bodies.append(.reply(flakyRound(suspect, runs: runs)))
        }
        bodies += [
            .prompt("Fix it, open the pull request and tell me what is left."),
            .tool(ToolCall(tool: "Edit", target: "tests/reconnect.test.ts", status: .ok, summary: "+6 −3")),
            .tool(ToolCall(tool: "Bash", target: "npm test -- reconnect --repeat 200", status: .ok,
                           summary: "2 lines", detail: "PASS tests/reconnect.test.ts\nTests: 200 passed")),
            .tool(ToolCall(tool: "Bash", target: "gh pr create --fill", status: .ok, summary: "1 line")),
            .reply(flakyWrapUp),
            .tool(ToolCall(tool: "Bash", target: "gh pr checks 41 --repo aurora/relay", status: .ok,
                           summary: "3 lines", detail: "build  pass  2m 10s\ntest   pass  4m 02s\nlint   pass  38s")),
            .reply(flakyLast),
        ]
        if longCode { bodies.append(.reply("The test file as it is now:\n\n```ts\n\(longTestFile)\n```")) }
        var t = Transcript(start: last - Double(bodies.count - 1) * minute, step: minute)
        for body in bodies { t.add(body) }
        return t.entries
    }

    /// A test file of 40 lines: longer than the 30 lines a code block shows folded.
    private static let longTestFile = (["import { describe, expect, it } from \"vitest\";",
                                        "import { backoff } from \"../src/backoff\";", "",
                                        "describe(\"backoff\", () => {"]
        + (1...35).map { n in
            "  it(\"caps attempt \(n) at 30 s\", () => expect(backoff(\(n))).toBeLessThanOrEqual(30_000));"
        }
        + ["});"]).joined(separator: "\n")

    private static let flakyFindings = """
        ## What the test does

        It drops the socket, waits a fixed **50 ms**, then expects the client to be connected again. The client \
        waits for the backoff before it dials, and the backoff adds up to 20 % jitter on top of its base delay.

        - The first retry waits 40 ms, plus up to 8 ms of jitter.
        - The test's own wait starts before the socket's close event fires, a few milliseconds early.
        - On a busy machine the timers fire late, and the two add up past 50 ms.

        So the test passes as long as the jitter stays small, and fails when it doesn't: about one run in ten.
        """

    private static func flakyRound(_ suspect: String, runs: Int) -> String {
        """
        Checked \(suspect): it isn't the cause on its own. Over \(runs) runs the failures still line up with the \
        longest jitter, never with anything else the test does.

        - **Failures:** every one waited more than 48 ms for the first retry.
        - **Passes:** the retry came within 45 ms, whatever else happened.
        - **Timing:** the suite takes the same time either way, so nothing hangs.

        Next I rule out the one after it, so the fix can't hide a second problem.
        """
    }

    private static let flakyWrapUp = """
        Done. Where things are:

        - **Test:** it waits for the reconnect event itself, with a 2 s limit, instead of a fixed 50 ms.
        - **Backoff:** unchanged; the jitter was right, the test wasn't.
        - **Runs:** 200 in a row, all green, and the suite is 300 ms faster.

        One check is still running: the pull request's. The build is green already, the tests and the linter are \
        still going. It only touches a test, so I don't expect surprises. If it goes red, I fix it.

        From here on it's yours, whenever you like:

        - Try the reconnect on the staging relay once the release is out. Try it from the phone too: that path never \
        ran against a real relay here.
        - The relay and the client only live on this computer. Pushing them is only a backup; the release doesn't \
        need it.
        - There is an old backup branch of the relay: say so and I delete it.

        **TODO**

        - The pull request's checks (running). Once it is merged, I delete the branch.
        - The things above, whenever you like.
        """

    private static let flakyLast = """
        The pull request is all green: build, tests and linter. It only waits for a review now. Nothing else is \
        running, the work is done.

        The notes for the project's guide are written too: the client's are on its main branch, the relay's are in \
        the pull request.

        **TODO**

        - Once the pull request is merged, I delete its branch.
        - Once the release is out, try the reconnect from the staging relay, from the phone too.
        - Whenever you like: push the relay and the client as a backup, and tell me whether to delete the old \
        backup branch.
        """

    /// s-refactor's conversation after a `/clear` on the computer (`startOverSignal`): a new one, 60 entries long
    /// (longer than the screen), ending in Claude's answer.
    static func startedOver(now: Double) -> [Entry] {
        var t = Transcript(start: now - 30 * minute, step: minute / 2)
        t.add(.prompt("List the sidebar's components."))
        let parts = ["SidebarList", "SidebarRow", "SidebarSection", "SidebarHeader", "SidebarFooter"]
        for index in 0..<29 {
            let part = parts[index % parts.count]
            t.add(.tool(ToolCall(tool: "Read", target: "src/sidebar/\(part).tsx", status: .ok, summary: "40 lines")))
            t.add(.reply("`\(part)` is one of them."))
        }
        t.add(.reply("Five: `SidebarList`, `SidebarRow`, `SidebarSection`, `SidebarHeader` and `SidebarFooter`."))
        return t.entries
    }

    /// A resumed session: the prompt it ended on, and Claude's last reply.
    static func resumed(title: String, now: Double) -> [Entry] {
        var t = Transcript(start: now - 2 * minute, step: minute)
        t.add(.prompt(title))
        t.add(.reply("Where we left off: \(title). Tell me when to go on."))
        return t.entries
    }

    /// What Claude reads first for a prompt, by the session's project.
    static func readTarget(project: String) -> String {
        switch project {
        case "p-aurora": "src/sidebar/Sidebar.tsx"
        case "p-relay": "src/room.ts"
        case "p-mobile": "Sources/App/RootView.swift"
        default: "README.md"
        }
    }

    static func reply(after target: String) -> String {
        "Done. I read `\(target)` first; nothing else needed a change."
    }

    // MARK: Plans

    /// The plan Claude writes for a prompt about steps.
    static let plan = """
        # Plan

        1. List every empty state and what it says now.
        2. Give each one a line that says what to do next.
        3. Add an illustration slot to `EmptyState`, off by default.
        4. Cover the three busiest screens with snapshot tests.
        5. Run the tests and the linter.
        """

    // MARK: Dialogs

    static let backoffQuestions = [
        AskedQuestion(header: "Cap", question: "Which cap should reconnects use?", options: [
            AskedQuestion.Option(label: "30 seconds", description: "Recovers fast; more reconnects at once"),
            AskedQuestion.Option(label: "2 minutes", description: "Gentler on the relay; slower back online"),
        ]),
        AskedQuestion(header: "Jitter", question: "Add jitter to each retry?", options: [
            AskedQuestion.Option(label: "Yes, up to 20%"),
            AskedQuestion.Option(label: "No"),
        ]),
    ]

    /// A Bash call's permission, as Claude Code draws it.
    static func permission(_ work: FakePermission, title: String, command: String, rule: String) -> FakeDialog {
        FakeDialog(kind: "permission", page: "page0001",
                   rows: ["Bash command", title, command, "Do you want to proceed?"],
                   options: [
                       DialogScreen.Option(n: 1, label: "Yes"),
                       DialogScreen.Option(n: 2,
                                           label: "Yes, and don't ask again for \(rule) commands in this project"),
                       DialogScreen.Option(n: 3, label: "Yes, and switch to auto mode"),
                       DialogScreen.Option(n: 4, label: "No", amend: true),
                   ],
                   entry: work.entry, purpose: .permission(work))
    }

    /// s-refactor's: the sidebar tests, entry 160.
    static let refactorPermission = permission(
        FakePermission(entry: 160, activity: "Bash npm test -- sidebar", summary: "14 lines", detail: """
            > aurora-web@0.9.0 test
            > jest sidebar

            PASS src/sidebar/SidebarList.test.tsx
            PASS src/sidebar/SidebarRow.test.tsx
            PASS src/sidebar/SidebarSection.test.tsx
            PASS src/sidebar/SidebarHeader.test.tsx
            PASS src/sidebar/keyboard.test.ts

            Test Suites: 5 passed, 5 total
            Snapshots:   12 passed, 12 total
            Time:        2.41 s
            Ran all test suites matching /sidebar/i.
            Tests: 42 passed
            """, reply: "All 42 sidebar tests pass."),
        title: "Run the sidebar tests", command: "npm test -- sidebar", rule: "npm test")

    /// The migration Claude asks about meanwhile, for the call entry `n`.
    static func migratePermission(entry n: Int) -> FakeDialog {
        permission(FakePermission(entry: n, activity: "Bash npm run db:migrate", summary: "3 lines", detail: """
            > aurora-web@0.9.0 db:migrate
            > prisma migrate deploy
            2 migrations applied.
            """, reply: "The migrations ran: two applied, nothing pending."),
                   title: "Run the database migrations", command: "npm run db:migrate", rule: "npm run")
    }

    /// Question `index` of s-question's questions, about entry `n`.
    static func questionPage(_ index: Int, entry n: Int) -> FakeDialog {
        let question = backoffQuestions[index]
        let own = question.options.enumerated().map { DialogScreen.Option(n: $0.offset + 1, label: $0.element.label) }
        return FakeDialog(kind: "question", page: String(format: "page%04d", index + 1),
                          rows: [questionTabs(answered: index), question.question],
                          options: own + [DialogScreen.Option(n: own.count + 1, label: "Type something.", field: true),
                                          DialogScreen.Option(n: own.count + 2, label: "Chat about this")],
                          entry: n, purpose: .question(index))
    }

    /// The review page after the questions, with the answers given.
    static func review(_ answers: [String], entry n: Int) -> FakeDialog {
        let lines = zip(backoffQuestions, answers).flatMap { ["● \($0.question)", "→ \($1)"] }
        return FakeDialog(kind: "question", page: "review01",
                          rows: [questionTabs(answered: backoffQuestions.count), "Review your answers"] + lines,
                          options: [DialogScreen.Option(n: 1, label: "Submit answers"),
                                    DialogScreen.Option(n: 2, label: "Cancel")],
                          entry: n, purpose: .review)
    }

    /// The tabs above a question: one box per question, ticked once answered.
    private static func questionTabs(answered: Int) -> String {
        let tabs = backoffQuestions.enumerated().map { index, question in
            "\(index < answered ? "☒" : "☐") \(question.header ?? "")"
        }
        return "←  " + tabs.joined(separator: "  ") + "  ✔ Submit  →"
    }

    /// A plan's approval, about the ExitPlanMode entry `n`.
    static func planApproval(entry n: Int) -> FakeDialog {
        FakeDialog(kind: "plan", page: "page0001",
                   rows: ["Claude has written up a plan and is ready to execute. Would you like to proceed?"],
                   options: [DialogScreen.Option(n: 1, label: "Yes, and use auto mode"),
                             DialogScreen.Option(n: 2, label: "Yes, manually approve edits"),
                             DialogScreen.Option(n: 3, label: "Tell Claude what to change", field: true)],
                   entry: n, purpose: .plan)
    }

    /// What every slash command opens in the fake.
    static let agentsMenu = FakeDialog(kind: "menu",
                                       rows: ["Agents", "No agents yet", "Enter to select · Esc to go back"],
                                       purpose: .menu)

    /// The folder trust dialog a Claude session started in a new folder shows first.
    static let trust = FakeDialog(kind: "menu",
                                  rows: ["Do you trust the files in this folder?", "❯ No, exit",
                                         "  Yes, I trust this folder", "Enter to confirm · Esc to cancel"],
                                  trust: true, purpose: .menu)

    // MARK: Messages

    /// A `chat`: the newest page or an older one (with the follow's `rid`), or what changed (without).
    static func chat(id: String, key: String, entries: [Entry], rid: Int? = nil, start: Bool = false,
                     pending: Bool = false) -> [String: Any] {
        var message: [String: Any] = ["t": "chat", "id": id, "conversation": key, "entries": entries.map(json)]
        if let rid { message["rid"] = rid }
        if start { message["start"] = true }
        if pending { message["pending"] = true }
        return message
    }

    /// An entry as the protocol writes it.
    static func json(_ entry: Entry) -> [String: Any] {
        var object: [String: Any] = ["n": entry.n]
        if let at = entry.at { object["at"] = at }
        if entry.interrupted { object["interrupted"] = true }
        switch entry.body {
        case .prompt(let text):
            object["k"] = "prompt"
            object["text"] = text
        case .reply(let text):
            object["k"] = "reply"
            object["text"] = text
        case .tool(let call):
            object["k"] = "tool"
            object["tool"] = call.tool
            object["status"] = status(call.status)
            object["target"] = call.target
            object["summary"] = call.summary
            object["detail"] = call.detail
            object["feedback"] = call.feedback
        case .agent(let run):
            object["k"] = "agent"
            object["description"] = run.description
            object["status"] = status(run.status)
            object["report"] = run.report
        case .question(let questions, let state):
            object["k"] = "question"
            object["status"] = status(state)
            object["questions"] = questions.map { question -> [String: Any] in
                var asked: [String: Any] = [
                    "question": question.question,
                    "options": question.options.map { option -> [String: Any] in
                        var out: [String: Any] = ["label": option.label]
                        out["description"] = option.description
                        return out
                    },
                ]
                asked["header"] = question.header
                if question.several { asked["several"] = true }
                return asked
            }
        case .answer(let text):
            object["k"] = "answer"
            object["text"] = text
        case .todos(let items):
            object["k"] = "todos"
            object["items"] = items.map { item -> [String: Any] in
                let status = switch item.status {
                case .pending: "pending"
                case .inProgress: "in_progress"
                case .completed: "completed"
                }
                return ["text": item.text, "status": status]
            }
        case .compact:
            object["k"] = "compact"
        }
        return object
    }

    private static func status(_ status: EntryStatus) -> String {
        switch status {
        case .running: "running"
        case .ok: "ok"
        case .error: "error"
        }
    }
}

/// What allowing a waiting call does: Claude runs it for a while, then it ends with this result and Claude replies.
struct FakePermission {
    /// The call's entry.
    var entry: Int
    /// The session's line while the call runs.
    var activity: String
    var summary: String
    var detail: String
    var reply: String
}

/// The dialog at the bottom of a fake session's screen, and what answering it does.
struct FakeDialog {
    enum Purpose {
        case permission(FakePermission)
        /// Question `index` of s-question's, one page each.
        case question(Int)
        /// The review page after the questions.
        case review
        /// A plan approval for the ExitPlanMode entry.
        case plan
        /// A slash command's menu, or the folder trust dialog: answered in the terminal.
        case menu
    }

    var kind: String
    /// What follows the Session's `ask` and a "." in the dialog's `ask`; nil for a menu, which has none.
    var page: String?
    var rows: [String]
    var options: [DialogScreen.Option] = []
    var entry: Int?
    var trust = false
    var purpose: Purpose

    /// The `dialog` answering a read under `rid`.
    func json(rid: Int, id: String, ask: String?) -> [String: Any] {
        var message: [String: Any] = [
            "t": "dialog", "rid": rid, "id": id, "kind": kind, "rows": rows,
            "options": options.map { option -> [String: Any] in
                var out: [String: Any] = ["n": option.n, "label": option.label]
                if option.field { out["field"] = true }
                if option.amend { out["amend"] = true }
                return out
            },
        ]
        message["ask"] = ask
        message["entry"] = entry
        if trust { message["trust"] = true }
        return message
    }
}

/// One Claude session's conversation in the fake host: its transcript, the dialog its screen shows, and the work its
/// Claude has in hand.
@MainActor
final class FakeChat {
    /// The `conversation` key: one per session, as the fake never starts a conversation over.
    let key: String
    private(set) var entries: [Entry]
    /// No transcript yet: the session hasn't had a prompt.
    private(set) var pending: Bool
    var dialog: FakeDialog?
    /// What Claude reads first for a prompt.
    let readTarget: String
    /// The dialog asks answered from a device: a second answer to one is refused.
    var answered: Set<String> = []
    /// The answers given so far to the question pages, one per page.
    var answers: [String] = []
    /// Bumped whenever Claude's work ends, is interrupted or answered: a step scheduled for earlier work then does
    /// nothing.
    var turn = 0
    /// A prompt typed into Claude's prompt whose entry the transcript hasn't written yet, and whether Claude starts it
    /// with a Read.
    var due: (text: String, reads: Bool)?
    /// The Read entry of the prompt Claude works on.
    var reading: Int?
    /// Prompts said while Claude works: it takes them in order once done, as Claude Code does.
    var queued: [String] = []
    /// Claude Code's counter of the images pasted into this conversation's prompt: each shows as `[Image #N]`.
    var imagesPasted = 0

    init(key: String, entries: [Entry], pending: Bool = false, dialog: FakeDialog? = nil, readTarget: String) {
        self.key = key
        self.entries = entries
        self.pending = pending
        self.dialog = dialog
        self.readTarget = readTarget
    }

    /// A prompt as Claude Code's transcript writes it once `count` images were pasted before its words: a marker per
    /// image, numbered on from the conversation's last, then the words after a space.
    func promptText(_ text: String, images count: Int) -> String {
        var markers: [String] = []
        for _ in 0..<count {
            imagesPasted += 1
            markers.append("[Image #\(imagesPasted)]")
        }
        return (markers + (text.isEmpty ? [] : [text])).joined(separator: " ")
    }

    /// The newest page, or the page just older than entry `before`; `start` when it holds entry 1.
    func page(before: Int?) -> (entries: [Entry], start: Bool) {
        let older = before.map { before in entries.filter { $0.n < before } } ?? entries
        let page = Array(older.suffix(FakeConversation.pageSize))
        return (page, page.first.map { $0.n == 1 } ?? true)
    }

    func append(_ body: Entry.Body, interrupted: Bool = false) -> Entry {
        let entry = Entry(n: (entries.last?.n ?? 0) + 1, at: Date().timeIntervalSince1970 * 1000,
                          interrupted: interrupted, body)
        entries.append(entry)
        pending = false
        return entry
    }

    /// Changes entry `n`; nil when there is none.
    func change(_ n: Int, _ edit: (inout Entry) -> Void) -> Entry? {
        guard let index = entries.firstIndex(where: { $0.n == n }) else { return nil }
        edit(&entries[index])
        return entries[index]
    }

    /// Entry `n`'s tool call, changed.
    func changeCall(_ n: Int, _ edit: (inout ToolCall) -> Void) -> Entry? {
        change(n) { entry in
            guard case .tool(var call) = entry.body else { return }
            edit(&call)
            entry.body = .tool(call)
        }
    }
}

// MARK: The conversation messages

extension FakeHost {
    static let notUnderstood = "This message is not one Atelier understands."
    static let notClaude = "This is not a Claude session."
    static let answerFirst = "Answer Claude's request first."
    static let askedMeanwhile = "Claude asked something meanwhile. Check the terminal."
    static let answerInTheTerminal = "Answer in the terminal"
    static let requestChanged = "The request changed"
    static let answeredAlready = "This request was answered already"

    /// `follow`, `unfollow`, `say`, `stop`, `escape`, `dialog` and `choose` (protocol §6.2), all unknown to an Atelier
    /// older than conversations.
    func receiveConversation(_ type: String, _ message: [String: Any], id: String, rid: Int?, link: FakeHostLink) {
        guard options.conversations else {
            if let rid { refuse(rid, "invalid", Self.notUnderstood, link) }
            return
        }
        if type == "unfollow" {
            link.following.remove(id)
            return
        }
        guard let rid else { return }
        guard let session = sessions.first(where: { $0.id == id }) else {
            return refuse(rid, "not-found", "This session has ended.", link)
        }
        guard session.claude, let chat = chats[id] else { return refuse(rid, "invalid", Self.notClaude, link) }
        switch type {
        case "follow":
            follow(session, chat, before: message["before"] as? Int, rid: rid, link: link)
        case "say":
            say(session, chat, text: message["text"] as? String ?? "", images: message["images"] as? [String] ?? [],
                rid: rid, link: link)
        case "stop":
            interrupt(session, chat, rid: rid, link: link)
        case "escape":
            escape(session, chat, rid: rid, link: link)
        case "dialog":
            readDialog(session, chat, rid: rid, link: link)
        case "choose":
            choose(session, chat, message, rid: rid, link: link)
        default:
            break
        }
    }

    private func ok(_ rid: Int, _ link: FakeHostLink) {
        link.deliver(Self.json(["t": "ok", "rid": rid]))
    }

    /// The newest page, at once, and the link follows the session from then on; an older page a moment later.
    private func follow(_ session: Session, _ chat: FakeChat, before: Int?, rid: Int, link: FakeHostLink) {
        let id = session.id
        guard let before else {
            link.following.insert(id)
            let page = chat.page(before: nil)
            if let signal = options.startOverSignal, id == "s-refactor", !startOverScheduled {
                startOverScheduled = true
                onSignal(signal, id) { host, chat in host.startOver(id, chat) }
            }
            return link.deliver(Self.json(FakeConversation.chat(id: id, key: chat.key, entries: page.entries, rid: rid,
                                                                start: page.start, pending: chat.pending)))
        }
        let send: @MainActor (FakeHost, FakeChat) -> Void = { [weak link] host, chat in
            guard let link else { return }
            if host.options.dropOnOlderPage, !host.droppedOnOlderPage {
                host.droppedOnOlderPage = true
                return link.drop()
            }
            let page = chat.page(before: before)
            link.deliver(Self.json(FakeConversation.chat(id: id, key: chat.key, entries: page.entries, rid: rid,
                                                         start: page.start)))
        }
        if let signal = options.olderPageSignal { onSignal(signal, id, send) } else { after(options.olderPageLag, id, send) }
    }

    /// Another conversation replaces the one shown, as `/clear` on the computer does: a new key and its own entries,
    /// to every link following the session.
    private func startOver(_ id: String, _ chat: FakeChat) {
        let now = Date().timeIntervalSince1970 * 1000
        let fresh = FakeChat(key: chat.key + "-2", entries: FakeConversation.startedOver(now: now),
                             readTarget: chat.readTarget)
        chats[id] = fresh
        let json = Self.json(FakeConversation.chat(id: id, key: fresh.key, entries: fresh.entries, start: true))
        for link in followers(of: id) { link.deliver(json) }
    }

    /// Entries added or changed, to every link following the session.
    func chatChanged(_ id: String, _ changed: [Entry]) {
        guard let chat = chats[id], !changed.isEmpty else { return }
        let json = Self.json(FakeConversation.chat(id: id, key: chat.key, entries: changed.sorted { $0.n < $1.n }))
        for link in followers(of: id) { link.deliver(json) }
    }

    /// Runs `step` after `delay`, unless the session is gone or, given a `turn`, its Claude moved on meanwhile.
    private func after(_ delay: Duration, _ id: String, turn: Int? = nil,
                       _ step: @escaping @MainActor (FakeHost, FakeChat) -> Void) {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, let chat = self.chats[id], turn == nil || turn == chat.turn else { return }
            step(self, chat)
        }
    }

    /// A step of Claude's work on a prompt: after `delay`, or, with `promptSignal`, once the signal is posted. Like
    /// `after`, it does nothing if the session is gone or, given a `turn`, its Claude moved on meanwhile.
    private func promptStep(_ delay: Duration, _ id: String, turn: Int? = nil,
                            _ step: @escaping @MainActor (FakeHost, FakeChat) -> Void) {
        guard let signal = options.promptSignal else { return after(delay, id, turn: turn, step) }
        onSignal(signal, id, turn: turn, step)
    }

    /// Runs `step` once the Darwin notification `signal` is next posted, with the same conditions as `after`.
    private func onSignal(_ signal: String, _ id: String, turn: Int? = nil,
                          _ step: @escaping @MainActor (FakeHost, FakeChat) -> Void) {
        var token: Int32 = 0
        notify_register_dispatch(signal, &token, .main) { [weak self] token in
            notify_cancel(token)
            MainActor.assumeIsolated {
                guard let self, let chat = self.chats[id], turn == nil || turn == chat.turn else { return }
                step(self, chat)
            }
        }
    }

    private func nextAsk(_ kind: String) -> Int {
        let next = (askCounts[kind] ?? 0) + 1
        askCounts[kind] = next
        return next
    }

    // MARK: Prompts

    /// A prompt, with the images it names pasted before its words: the transcript writes them as Claude Code's
    /// `[Image #N]` markers. The images are let go once the prompt went.
    private func say(_ session: Session, _ chat: FakeChat, text raw: String, images references: [String], rid: Int,
                     link: FakeHostLink) {
        let text = DeviceMessage.sayText(raw)
        guard !text.isEmpty || !references.isEmpty, text.utf8.count <= DeviceMessage.sayLimitBytes,
              references.count <= ImagePreparation.perMessage else {
            return refuse(rid, "invalid", "A prompt takes 1 to \(DeviceMessage.sayLimitBytes) bytes.", link)
        }
        if !references.isEmpty {
            guard options.images else { return refuse(rid, "invalid", Self.notUnderstood, link) }
            guard heldImages(references, for: session.id, link: link) != nil else {
                return refuse(rid, "invalid", Self.imageGone, link)
            }
        }
        // A wait, a dialog or a menu is in front of Claude's prompt.
        guard session.state != .waiting, chat.dialog == nil else { return refuse(rid, "busy", Self.answerFirst, link) }
        let working = session.state == .running
        if !working, text.lowercased().contains("database") {
            // Claude asks something before the Enter goes: the text stays in its prompt, unsent.
            askMeanwhile(session.id, chat)
            return refuse(rid, "busy", Self.askedMeanwhile, link)
        }
        for reference in references { link.images[reference] = nil }
        let prompt = chat.promptText(text, images: references.count)
        ok(rid, link)
        if working {
            chat.queued.append(prompt)
        } else {
            take(prompt, in: session.id, chat)
        }
    }

    /// Claude takes a prompt: a slash command opens its menu, a prompt about steps gets a plan, any other a Read and a
    /// reply. The transcript writes the prompt's entry `promptLag` after the Enter (or on `promptSignal`).
    private func take(_ text: String, in id: String, _ chat: FakeChat) {
        if text.lowercased().contains("untracked") {
            // Claude works a moment and stops, and the transcript never has this prompt: as when Claude Code puts a
            // prompt queued behind an Esc back into its input.
            chat.turn += 1
            let turn = chat.turn
            update(id) { $0.startWorking("Thinking") }
            return after(options.claudeLag, id, turn: turn) { host, chat in host.finishWork(id, chat) }
        }
        if Entry.isCompactCommand(text) { return compact(text, in: id) }
        let command = text.hasPrefix("/")
        let plans = !command && text.lowercased().contains("steps")
        chat.due = (text: text, reads: !command && !plans)
        let claudeLag = options.claudeLag
        if command {
            // Its screen is there as soon as the Enter goes.
            chat.dialog = FakeConversation.agentsMenu
            return promptStep(options.promptLag, id) { host, chat in host.writeDue(id, chat) }
        }
        chat.turn += 1
        let turn = chat.turn
        update(id) { $0.startWorking(plans ? "Writing the plan" : "Reading the files involved") }
        promptStep(options.promptLag, id, turn: turn) { host, chat in
            host.writeDue(id, chat)
            host.promptStep(claudeLag, id, turn: turn) { host, chat in
                if plans { host.planReady(id, chat) } else { host.replied(id, chat) }
            }
        }
    }

    /// `/compact`: Claude Code compacts the context, the session idle all along with Atelier's "Compacting…" as its
    /// detail; done, its transcript has the compaction's boundary and only then the command, as Claude Code writes
    /// them. The compaction takes `claudeLag` (or waits for `promptSignal`).
    private func compact(_ text: String, in id: String) {
        update(id) { $0.detail = Session.compactingDetail }
        promptStep(options.claudeLag, id) { host, chat in
            host.chatChanged(id, [chat.append(.compact), chat.append(.prompt(text))])
            host.update(id) { $0.becomeIdle() }
        }
    }

    /// The prompt Claude took, in the transcript, with the Read it starts with.
    private func writeDue(_ id: String, _ chat: FakeChat) {
        guard let due = chat.due else { return }
        chat.due = nil
        var changed = [chat.append(.prompt(due.text))]
        if due.reads {
            let read = chat.append(.tool(ToolCall(tool: "Read", target: chat.readTarget, status: .running)))
            chat.reading = read.n
            changed.append(read)
        }
        chatChanged(id, changed)
    }

    private func replied(_ id: String, _ chat: FakeChat) {
        var changed: [Entry] = []
        if let n = chat.reading, let read = chat.changeCall(n, { call in
            call.status = .ok
            call.summary = "214 lines"
        }) {
            changed.append(read)
        }
        changed.append(chat.append(.reply(FakeConversation.reply(after: chat.readTarget))))
        chatChanged(id, changed)
        finishWork(id, chat)
    }

    /// Claude is done: the session is idle, and takes the next prompt said meanwhile.
    private func finishWork(_ id: String, _ chat: FakeChat) {
        chat.turn += 1
        chat.reading = nil
        update(id) { $0.becomeIdle() }
        if !chat.queued.isEmpty { take(chat.queued.removeFirst(), in: id, chat) }
    }

    private func planReady(_ id: String, _ chat: FakeChat) {
        let lines = FakeConversation.plan.components(separatedBy: "\n").count
        let write = chat.append(.tool(ToolCall(tool: "Write", target: "~/.claude/plans/next-steps.md", status: .ok,
                                               summary: "\(lines) lines")))
        let exit = chat.append(.tool(ToolCall(tool: "ExitPlanMode", status: .running, detail: FakeConversation.plan)))
        chatChanged(id, [write, exit])
        chat.dialog = FakeConversation.planApproval(entry: exit.n)
        let ask = "a-plan-\(nextAsk("plan"))"
        update(id) { $0.startWaiting(ask: ask, detail: "Has a plan to approve") }
    }

    /// A call that needs permission comes up while a prompt is being typed.
    private func askMeanwhile(_ id: String, _ chat: FakeChat) {
        let call = chat.append(.tool(ToolCall(tool: "Bash", target: "npm run db:migrate", status: .running)))
        chatChanged(id, [call])
        chat.dialog = FakeConversation.migratePermission(entry: call.n)
        let number = nextAsk("db")
        update(id) { session in
            session.startWaiting(ask: "a-db-\(number)", wait: "w-db-\(number)", permission: "Bash npm run db:migrate",
                                 detail: "Needs permission: Bash npm run db:migrate")
        }
    }

    // MARK: Stop and Esc

    private func interrupt(_ session: Session, _ chat: FakeChat, rid: Int, link: FakeHostLink) {
        guard session.state != .waiting, chat.dialog == nil else { return refuse(rid, "busy", Self.answerFirst, link) }
        guard session.state == .running else { return refuse(rid, "invalid", "Claude isn't working.", link) }
        ok(rid, link)
        let id = session.id
        // What was scheduled for this work won't come; a prompt Claude took is in the transcript all the same.
        chat.turn += 1
        writeDue(id, chat)
        let running = chat.entries.filter { entry in
            switch entry.body {
            case .tool(let call): call.status == .running
            case .agent(let run): run.status == .running
            default: false
            }
        }.map(\.n)
        var changed: [Entry] = []
        for n in running {
            let entry = chat.change(n) { entry in
                switch entry.body {
                case .tool(var call):
                    call.status = .error
                    call.summary = "Interrupted"
                    entry.body = .tool(call)
                case .agent(var run):
                    run.status = .error
                    entry.body = .agent(run)
                default:
                    break
                }
                // Esc stopped Claude at the last of them.
                entry.interrupted = n == running.last
            }
            if let entry { changed.append(entry) }
        }
        if running.isEmpty, let n = chat.entries.last?.n, let entry = chat.change(n, { $0.interrupted = true }) {
            changed.append(entry)
        }
        chatChanged(id, changed)
        finishWork(id, chat)
    }

    private func escape(_ session: Session, _ chat: FakeChat, rid: Int, link: FakeHostLink) {
        guard let dialog = chat.dialog, dialog.kind == "menu", session.state != .waiting else {
            return refuse(rid, "invalid", "No menu to close.", link)
        }
        guard !dialog.trust else { return refuse(rid, "invalid", Self.answerInTheTerminal, link) }
        chat.dialog = nil
        ok(rid, link)
    }

    /// The folder trust dialog takes the keys that reach the session's terminal: once answered, Claude Code starts.
    func answerTrust(_ id: String) -> Bool {
        guard let chat = chats[id], chat.dialog?.trust == true else { return false }
        chat.dialog = nil
        update(id) { session in
            session.starting = false
            session.detail = nil
        }
        return true
    }

    // MARK: Dialogs

    private func readDialog(_ session: Session, _ chat: FakeChat, rid: Int, link: FakeHostLink) {
        guard let dialog = chat.dialog else { return refuse(rid, "invalid", Self.answerInTheTerminal, link) }
        // The Session's ask and the page; none for a menu, nor while the Session has none.
        let ask = dialog.page.flatMap { page in session.ask.map { "\($0).\(page)" } }
        link.deliver(Self.json(dialog.json(rid: rid, id: session.id, ask: ask)))
    }

    private func choose(_ session: Session, _ chat: FakeChat, _ message: [String: Any], rid: Int, link: FakeHostLink) {
        guard let ask = message["ask"] as? String, let n = message["n"] as? Int, let label = message["label"] as? String
        else { return refuse(rid, "invalid", Self.answerInTheTerminal, link) }
        let text = (message["text"] as? String).map(DeviceMessage.fieldText).flatMap { $0.isEmpty ? nil : $0 }
        // As Atelier checks: the Session's ask first, then whether this page was answered, then the page on screen.
        guard let dot = ask.firstIndex(of: "."), let current = session.ask, ask[..<dot] == current else {
            return refuse(rid, "busy", Self.requestChanged, link)
        }
        guard !chat.answered.contains(ask) else { return refuse(rid, "busy", Self.answeredAlready, link) }
        guard let dialog = chat.dialog, let page = dialog.page, ask[ask.index(after: dot)...] == page else {
            return refuse(rid, "busy", Self.requestChanged, link)
        }
        guard let option = dialog.options.first(where: { $0.n == n }) else {
            return refuse(rid, "invalid", Self.answerInTheTerminal, link)
        }
        guard option.label == label else { return refuse(rid, "busy", Self.requestChanged, link) }
        if option.field, text == nil { return refuse(rid, "invalid", "This option needs text.", link) }
        if !option.field, !option.amend, message["text"] != nil {
            return refuse(rid, "invalid", "This option takes no text.", link)
        }
        if let text, text.utf8.count > DeviceMessage.fieldLimitBytes {
            return refuse(rid, "invalid", "An answer takes 1 to \(DeviceMessage.fieldLimitBytes) bytes.", link)
        }
        chat.answered.insert(ask)
        ok(rid, link)
        let id = session.id
        switch dialog.purpose {
        case .permission(let work):
            if option.amend { rejected(id, entry: work.entry, feedback: text) } else { allowed(id, work) }
        case .plan:
            guard let entry = dialog.entry else { return }
            if option.field { rejected(id, entry: entry, feedback: text) } else { approved(id, entry: entry) }
        case .question(let index):
            guard let entry = dialog.entry else { return }
            guard option.label != "Chat about this" else { return endQuestions(id, chat, entry: entry) }
            chat.answers = Array(chat.answers.prefix(index)) + [option.field ? text ?? "" : option.label]
            let next = index + 1
            let page = next < FakeConversation.backoffQuestions.count
                ? FakeConversation.questionPage(next, entry: entry)
                : FakeConversation.review(chat.answers, entry: entry)
            if options.questionGap > .zero {
                // Nothing to read until Claude Code draws the next page.
                chat.dialog = nil
                after(options.questionGap, id) { _, chat in chat.dialog = page }
            } else {
                chat.dialog = page
            }
        case .review:
            guard let entry = dialog.entry else { return }
            if option.n == 1 { submit(id, chat, entry: entry) } else { endQuestions(id, chat, entry: entry) }
        case .menu:
            break
        }
    }

    /// Yes: Claude runs the call a while, then it ends with its result and Claude says so.
    func allowed(_ id: String, _ work: FakePermission) {
        guard let chat = chats[id] else { return }
        chat.dialog = nil
        chat.turn += 1
        let turn = chat.turn
        update(id) { $0.startWorking(work.activity) }
        after(options.claudeLag * 2, id, turn: turn) { host, chat in
            var changed: [Entry] = []
            if let call = chat.changeCall(work.entry, { call in
                call.status = .ok
                call.summary = work.summary
                call.detail = work.detail
            }) {
                changed.append(call)
            }
            changed.append(chat.append(.reply(work.reply)))
            host.chatChanged(id, changed)
            host.finishWork(id, chat)
        }
    }

    /// No: the call is rejected. With what to do instead, Claude answers that before it waits again.
    func rejected(_ id: String, entry: Int, feedback: String?) {
        guard let chat = chats[id] else { return }
        chat.dialog = nil
        if let call = chat.changeCall(entry, { call in
            call.status = .error
            call.summary = "Rejected"
            call.feedback = feedback
        }) {
            chatChanged(id, [call])
        }
        guard let feedback else { return finishWork(id, chat) }
        chat.turn += 1
        let turn = chat.turn
        update(id) { $0.startWorking("Thinking") }
        after(options.claudeLag, id, turn: turn) { host, chat in
            let said = feedback.hasSuffix(".") ? feedback : feedback + "."
            host.chatChanged(id, [chat.append(.reply("Understood: \(said)"))])
            host.finishWork(id, chat)
        }
    }

    private func approved(_ id: String, entry: Int) {
        guard let chat = chats[id] else { return }
        chat.dialog = nil
        if let call = chat.changeCall(entry, { call in
            call.status = .ok
            call.summary = "Approved"
        }) {
            chatChanged(id, [call])
        }
        finishWork(id, chat)
    }

    /// Submit answers: the question is answered with every page's answer, and Claude goes on with them.
    private func submit(_ id: String, _ chat: FakeChat, entry: Int) {
        chat.dialog = nil
        let text = zip(FakeConversation.backoffQuestions, chat.answers).map { "\($0.question) → \($1)" }
        var changed: [Entry] = []
        if let question = chat.change(entry, { entry in
            if case .question(let questions, _) = entry.body { entry.body = .question(questions, status: .ok) }
        }) {
            changed.append(question)
        }
        changed.append(chat.append(.answer(text.joined(separator: "\n"))))
        chatChanged(id, changed)
        chat.turn += 1
        let turn = chat.turn
        update(id) { $0.startWorking("Edit src/backoff.ts") }
        after(options.claudeLag, id, turn: turn) { host, chat in
            host.chatChanged(id, [chat.append(.reply("Thanks. `src/backoff.ts` now follows those answers."))])
            host.finishWork(id, chat)
        }
    }

    /// Cancel, or Chat about this: the question ends unanswered and Claude waits for a prompt.
    private func endQuestions(_ id: String, _ chat: FakeChat, entry: Int) {
        chat.dialog = nil
        if let question = chat.change(entry, { entry in
            if case .question(let questions, _) = entry.body { entry.body = .question(questions, status: .error) }
        }) {
            chatChanged(id, [question])
        }
        finishWork(id, chat)
    }
}
#endif
