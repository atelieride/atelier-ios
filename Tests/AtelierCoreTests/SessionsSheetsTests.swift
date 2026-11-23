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
