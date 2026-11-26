@testable import AtelierCore
import Foundation
import Testing
@testable import Atelier

/// What the composer decides by itself: which buttons show, what the field says, when Send can go, and what a send
/// that didn't go leaves behind.
@Suite("The composer")
@MainActor
struct ComposerTests {
    static let field = SessionDialog.Field(option: DialogScreen.Option(n: 3, label: "Type something.", field: true),
                                           amends: false, placeholder: "Type something.")

    @Test("Stop while Claude works, Send beside it once there is text; Send alone otherwise")
    func buttons() {
        #expect(Composer.buttons(working: false, hasText: false) == .init(stop: false, send: true))
        #expect(Composer.buttons(working: false, hasText: true) == .init(stop: false, send: true))
        #expect(Composer.buttons(working: true, hasText: false) == .init(stop: true, send: false))
        #expect(Composer.buttons(working: true, hasText: true) == .init(stop: true, send: true))
    }

    @Test("the placeholder: the session ended, the computer away, an armed option's words, or Message Claude")
    func placeholder() {
        #expect(Composer.placeholder(computer: "Studio", online: true, listed: true, field: nil) == "Message Claude")
        #expect(Composer.placeholder(computer: "Studio", online: true, listed: true, field: Self.field)
                == "Type something.")
        #expect(Composer.placeholder(computer: "Studio", online: false, listed: true, field: Self.field)
                == "Waiting for Studio…")
        #expect(Composer.placeholder(computer: "Studio", online: false, listed: false, field: nil)
                == "This session ended")
    }

    @Test("the chip's × says what it cancels: the option's words, or the amend's")
    func cancelLabel() {
        #expect(Composer.cancelLabel(Self.field) == "Cancel Type something.")
        let no = DialogScreen.Option(n: 4, label: "No", amend: true)
        let amend = SessionDialog.Field(option: no, amends: true, placeholder: SessionDialog.amendText(no))
        #expect(Composer.cancelLabel(amend) == "Cancel No, and tell Claude what to do differently")
    }

    @Test("Send goes with words, online and within the limit: 16 KB for a prompt, 4 KB for an answer")
    func limits() {
        let prompt = String(repeating: "a", count: DeviceMessage.sayLimitBytes)
        #expect(Composer.canSend(prompt, answering: false, enabled: true))
        // What the computer would trim isn't counted.
        #expect(Composer.canSend(prompt + "  \n", answering: false, enabled: true))
        #expect(!Composer.canSend(prompt + "a", answering: false, enabled: true))
        #expect(Composer.problem(text: prompt + "a", answering: false, refusal: nil)
                == "Too long to send from here (16 KB at most).")
        let answer = String(repeating: "é", count: DeviceMessage.fieldLimitBytes / 2)
        #expect(Composer.canSend(answer, answering: true, enabled: true))
        #expect(!Composer.canSend(answer + "e", answering: true, enabled: true))
        #expect(Composer.problem(text: answer + "e", answering: true, refusal: nil)
                == "Too long to send from here (4 KB at most).")
        #expect(!Composer.canSend(" \n\t", answering: false, enabled: true))
        #expect(!Composer.canSend("Add a test", answering: false, enabled: false))
        #expect(Composer.problem(text: "Add a test", answering: false, refusal: nil) == nil)
    }

    @Test("a refusal shows while the field holds the text it gave back")
    func refusalFollowsTheText() {
        let refusal = Composer.Refusal(message: "Answer Claude's request first.", text: "Add a test")
        #expect(Composer.problem(text: "Add a test", answering: false, refusal: refusal)
                == "Answer Claude's request first.")
        #expect(Composer.problem(text: "Add a test!", answering: false, refusal: refusal) == nil)
    }

    @Test("a prompt refused or not sent comes back with why; one left in Claude's prompt doesn't")
    func promptOutcomes() {
        #expect(Composer.outcome(SayError.refused("Answer Claude's request first."), answering: false)
                == .giveBack(problem: "Answer Claude's request first."))
        #expect(Composer.outcome(SayError.leftInClaudesPrompt("Claude asked something meanwhile. Check the terminal."),
                                 answering: false) == .leftOnComputer)
        #expect(Composer.outcome(SayError.tooLong, answering: false)
                == .giveBack(problem: "Too long to send from here (16 KB at most)."))
        #expect(Composer.outcome(SayError.empty, answering: false) == .giveBack(problem: nil))
        // Unanswered once it went, or the link lost after: the computer may have typed it, so no "Try again".
        #expect(Composer.outcome(RequestError.timedOut, answering: false)
                == .giveBack(problem: "It may have reached Claude. Look at the conversation before sending it again."))
        #expect(Composer.outcome(RequestError.connectionLost, answering: false)
                == .giveBack(problem: "It may have reached Claude. Look at the conversation before sending it again."))
        #expect(Composer.outcome(RequestError.notConnected, answering: false)
                == .giveBack(problem: "Couldn't reach the computer. Try again."))
        #expect(Composer.outcome(RequestError.host(code: .invalid, message: "Claude isn't working."), answering: false)
                == .giveBack(problem: "Claude isn't working."))
    }

    @Test("an answer not taken comes back; what the card says already isn't said again")
    func answerOutcomes() {
        #expect(Composer.outcome(SayError.tooLong, answering: true)
                == .giveBack(problem: "Too long to send from here (4 KB at most)."))
        #expect(Composer.outcome(SessionDialog.SendError.notArmed, answering: true)
                == .giveBack(problem: "The request changed. Look at it again before answering."))
        #expect(Composer.outcome(SessionDialog.SendError.answering, answering: true) == .giveBack(problem: nil))
        // The card shows the computer's refusal.
        #expect(Composer.outcome(RequestError.host(code: .busy, message: "The request changed"), answering: true)
                == .giveBack(problem: nil))
        #expect(Composer.outcome(RequestError.timedOut, answering: true) == .giveBack(problem: nil))
        // A link that dropped leaves the card without a word on it.
        #expect(Composer.outcome(RequestError.connectionLost, answering: true)
                == .giveBack(problem: "Couldn't reach the computer. Try again."))
        #expect(Composer.outcome(RequestError.notConnected, answering: true)
                == .giveBack(problem: "Couldn't reach the computer. Try again."))
        // Whatever the card shows on its problem line isn't said here too; a prompt's refusal has nothing to do with it.
        #expect(Composer.outcome(RequestError.notConnected, answering: true, cardSays: true) == .giveBack(problem: nil))
        #expect(Composer.outcome(RequestError.connectionLost, answering: true, cardSays: true)
                == .giveBack(problem: nil))
        #expect(Composer.outcome(SessionDialog.SendError.notArmed, answering: true, cardSays: true)
                == .giveBack(problem: nil))
        #expect(Composer.outcome(RequestError.notConnected, answering: false, cardSays: true)
                == .giveBack(problem: "Couldn't reach the computer. Try again."))
    }
}
