@testable import AtelierCore
import Foundation
import Testing
@testable import Atelier

/// What VoiceOver and the UI tests read for each kind of entry, and the working line's words.
@Suite("Entry labels")
@MainActor
struct EntryLabelTests {
    @Test("a prompt and a reply say who spoke; a reply reads as plain words")
    func promptAndReply() {
        #expect(entryLabel(Entry(n: 1, .prompt("Fix the login"))) == "You: Fix the login")
        #expect(entryLabel(Entry(n: 2, .reply("**Found it**: `refresh()` runs twice.\n\n- share one refresh")))
                == "Claude: Found it: refresh() runs twice. share one refresh")
    }

    @Test("a tool call: name and target, its state, its summary, what the user said instead")
    func tools() {
        let edit = ToolCall(tool: "Edit", target: "src/a.ts", status: .ok, summary: "+3 −1")
        #expect(entryLabel(Entry(n: 1, .tool(edit))) == "Edit src/a.ts, done, +3 −1")
        let running = ToolCall(tool: "Bash", target: "npm test", status: .running)
        #expect(entryLabel(Entry(n: 2, .tool(running))) == "Bash npm test, running")
        #expect(entryLabel(Entry(n: 2, .tool(running)), waiting: true) == "Bash npm test, waiting for you")
        let rejected = ToolCall(tool: "Bash", target: "npm test -- --watch", status: .error, summary: "Rejected",
                                feedback: "Run it once.")
        #expect(entryLabel(Entry(n: 3, .tool(rejected)))
                == "Bash npm test -- --watch, failed, Rejected, you said: Run it once.")
        #expect(entryLabel(Entry(n: 4, .tool(ToolCall(tool: "TodoWrite", status: .ok)))) == "TodoWrite, done")
    }

    @Test("an agent, a question, an answer, the task list, a compaction")
    func otherKinds() {
        #expect(entryLabel(Entry(n: 1, .agent(AgentRun(description: "Find the handlers", status: .running))))
                == "Agent: Find the handlers, running")
        #expect(entryLabel(Entry(n: 2, .agent(AgentRun(description: "Check tokens", status: .ok, report: "All good"))))
                == "Agent: Check tokens, done")
        let questions = [AskedQuestion(header: "Cap", question: "Which cap?", options: [.init(label: "25%")]),
                         AskedQuestion(question: "Jitter too?")]
        #expect(entryLabel(Entry(n: 3, .question(questions, status: .running)))
                == "Claude asked: Which cap? Jitter too?, waiting for your answer")
        #expect(entryLabel(Entry(n: 3, .question(questions, status: .error)))
                == "Claude asked: Which cap? Jitter too?, not answered")
        #expect(entryLabel(Entry(n: 3, .question(questions, status: .ok))) == "Claude asked: Which cap? Jitter too?")
        #expect(entryLabel(Entry(n: 4, .answer("Which cap? → 25%"))) == "You answered: Which cap? → 25%")
        let todos = [TodoItem(text: "a", status: .completed), TodoItem(text: "b", status: .completed),
                     TodoItem(text: "c", status: .inProgress), TodoItem(text: "d", status: .pending),
                     TodoItem(text: "e", status: .pending)]
        #expect(entryLabel(Entry(n: 5, .todos(todos))) == "Tasks: 2 of 5 done")
        #expect(entryLabel(Entry(n: 6, .compact)) == "Conversation compacted")
    }

    @Test("a prompt on its way, in both styles: sending, then sent")
    func pending() {
        var prompt = PendingPrompt(text: "Add a test", isCommand: false, after: 4)
        #expect(pendingLabel(prompt) == "You: Add a test, sending")
        prompt.state = .sent
        #expect(pendingLabel(prompt) == "You: Add a test, sent")
    }

    @Test("Esc stopped Claude there: every kind says so last")
    func interrupted() {
        #expect(entryLabel(Entry(n: 1, interrupted: true, .reply("The arrow keys move")))
                == "Claude: The arrow keys move, interrupted")
        let stopped = ToolCall(tool: "Bash", target: "npm run storybook", status: .error, summary: "Interrupted")
        #expect(entryLabel(Entry(n: 2, interrupted: true, .tool(stopped)))
                == "Bash npm run storybook, failed, Interrupted, interrupted")
    }

    @Test("the working line: the detail or Working, and the time spelled out; short on screen")
    func workingLine() {
        #expect(WorkingLine.label(detail: "Edit README.md", elapsed: 72) == "Edit README.md, 1 minute 12 seconds")
        #expect(WorkingLine.label(detail: nil, elapsed: 72) == "Working, 1 minute 12 seconds")
        #expect(WorkingLine.label(detail: "", elapsed: nil) == "Working")
        #expect(WorkingLine.spoken(1) == "1 second")
        #expect(WorkingLine.spoken(60) == "1 minute")
        #expect(WorkingLine.spoken(125) == "2 minutes 5 seconds")
        #expect(WorkingLine.spoken(3 * 3600 + 60) == "3 hours 1 minute")
        #expect(WorkingLine.short(12) == "12s")
        #expect(WorkingLine.short(72) == "1m 12s")
        #expect(WorkingLine.short(3600 + 180) == "1h 3m")
    }
}
