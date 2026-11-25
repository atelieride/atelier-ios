import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("The app wears the shown computer's look, or its own")
struct AppModelLookTests {
    static func model(_ factory: ScriptedLinkFactory, defaults: UserDefaults) -> AppModel {
        let vault = InMemoryVault([VaultRecord(computer: ComputerConnectionTests.computer,
                                               deviceKey: Data(repeating: 1, count: 32))])
        return AppModel(environment: AppEnvironment(
            vault: vault, linkFactory: factory, deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"),
            defaults: defaults, relayPolicy: .debug, backoff: Backoff(base: 0.02, cap: 0.05)))
    }

    @Test("a computer's look dresses the app and its widgets, and is still there after a relaunch, offline")
    func wearsAndKeeps() async throws {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let factory = ScriptedLinkFactory()
        let model = Self.model(factory, defaults: defaults)
        #expect(model.effectiveLook == .aurora)
        model.startSelected()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        let look = try LookTests.look()
        link.host(.look(look))
        #expect(await eventually { model.effectiveLook.themeID == "daylight" })
        #expect(model.widgetSnapshot(now: Date())?.palette == model.effectiveLook.palette)

        // A new launch, the computer not reached yet.
        let again = Self.model(ScriptedLinkFactory(), defaults: defaults)
        #expect(again.effectiveLook.themeID == "daylight")

        // The phone's own look wins, and is kept too.
        again.changePhoneLook { phone, computer in phone.setCustomized(true, computer: computer) }
        let aurora = try #require(look.theme("aurora"))
        again.changePhoneLook { phone, computer in phone.choose(theme: aurora, among: look.themes, computer: computer) }
        #expect(again.effectiveLook.themeID == "aurora")
        #expect(Self.model(ScriptedLinkFactory(), defaults: defaults).effectiveLook.themeID == "aurora")

        // Unpairing forgets the computer's look.
        again.changePhoneLook { phone, computer in phone.setCustomized(false, computer: computer) }
        again.unpair(ComputerConnectionTests.computer.id)
        #expect(LookCache(defaults: defaults).look(for: ComputerConnectionTests.computer.id) == nil)
    }
}
