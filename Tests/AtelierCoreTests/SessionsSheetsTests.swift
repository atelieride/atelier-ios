import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Atelier
@testable import AtelierCore

@MainActor
@Suite("The sessions' sheets, hosted in a window of the test app")
struct SessionsSheetsTests {
    /// `SessionsStack` in a window of its own over the test app's scene; hidden again by the caller.
    static func host(_ model: AppModel, _ router: Router) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: SessionsStack().environment(model).environment(router))
        window.makeKeyAndVisible()
        return window
    }

    /// The computer an answer sheet confirms on was unpaired (here: was never paired): the sheet would show empty,
    /// with nothing to answer and no way out but a swipe.
    @Test("an answer sheet whose computer isn't paired goes by itself")
    func answerSheetForAnUnpairedComputerGoes() async throws {
        let model = FakeHostTests.model(host: FakeHost(options: FakeHostTests.options()))
        let router = Router()
        let window = try Self.host(model, router)
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        router.sheet = .answer(AnswerRequest(computer: UUID(), session: "s-refactor", wait: "w-refactor-1",
                                             choice: .allow))
        #expect(await eventually(timeout: .seconds(5)) { router.sheet == nil }, "the empty sheet stayed")
    }
}

@MainActor
@Suite("A New session sheet's session created: the sheet and the screen, as the router decides")
struct NewSessionCreatedTests {
    /// A router with a New session sheet up, the one `presentation` names.
    static func showing(_ presentation: UUID) -> Router {
        let router = Router()
        router.showsOnboarding = false
        router.sheet = .newSession(NewSessionTarget(), presentation: presentation)
        return router
    }

    @Test("the person waited on the sheet: it goes, and the session opens")
    func waitedOnTheSheet() {
        let sheet = UUID()
        let router = Self.showing(sheet)
        #expect(router.newSessionCreated(from: sheet, over: nil))
        #expect(router.sheet == nil)
    }

    @Test("its own sheet still up under an alert: the sheet goes all the same, so its Start can't start a second one")
    func ownSheetGoesUnderAnAlert() {
        let sheet = UUID()
        let router = Self.showing(sheet)
        router.alert = Router.Alert(title: "Can't connect", message: "Couldn't reach Studio Mac.")
        #expect(!router.newSessionCreated(from: sheet, over: nil), "opened over an alert")
        #expect(router.sheet == nil, "its sheet stayed up, ready to start the same session again")
        #expect(router.alert != nil)
    }

    @Test("a newer New session sheet is up: it stays, and nothing opens")
    func newerSheetStays() {
        let newer = UUID()
        let router = Self.showing(newer)
        #expect(!router.newSessionCreated(from: UUID(), over: nil))
        #expect(router.showsNewSession(newer))
    }

    @Test("another session opened meanwhile: nothing opens over it")
    func anotherSessionInFront() {
        let sheet = UUID()
        let router = Router()
        router.openTerminal("s-dev")
        #expect(!router.newSessionCreated(from: sheet, over: nil))
        #expect(router.openSessionID == "s-dev")
    }
}
