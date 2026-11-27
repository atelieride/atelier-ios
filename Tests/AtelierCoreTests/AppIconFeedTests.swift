import Foundation
import SwiftUI
import Testing
@testable import Atelier
@testable import AtelierCore

/// The Home Screen's icon as a test sees it: each change asked, and a failure when told to.
@MainActor
final class FakeIconSetter: AppIconSetter {
    var shown: String?
    private(set) var calls: [String?] = []
    /// How many of the next changes fail, as iOS refuses one (the app not in front, a change already under way).
    var failures = 0
    /// Changes wait for `release()`, as iOS's own does while its notice is up.
    var holds = false
    private var held: CheckedContinuation<Void, Never>?

    func release() {
        held?.resume()
        held = nil
    }

    func show(_ name: String?) async throws {
        calls.append(name)
        if holds { await withCheckedContinuation { held = $0 } }
        if failures > 0 {
            failures -= 1
            throw CocoaError(.featureUnsupported)
        }
        shown = name
    }
}

@MainActor
@Suite("The app icon follows the wish")
struct AppIconFeedTests {
    static let settle = Duration.milliseconds(200)
    /// A Debug build's icons: Aurora's is AppIconLocal, the other seven themes' alternates.
    static let icons = AppIcons(infoDictionary: AppIconTests.infoDictionary(
        primary: "AppIconLocal", themes: ["ember", "tide", "daylight", "ink", "paper", "docsy", "docsy-night"]))

    @MainActor
    struct Rig {
        let model: AppModel
        let setter: FakeIconSetter
        let feed: AppIconFeed

        /// Wishes for `theme`'s icon, as a pick while customized.
        func wish(_ theme: String) {
            model.changePhoneLook { phone, computer in
                phone.setCustomized(true, computer: computer)
                phone.appIcon = .theme(theme)
            }
        }
    }

    func rig(shown: String? = nil) throws -> Rig {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let model = AppModelLookTests.model(ScriptedLinkFactory(), defaults: defaults)
        let setter = FakeIconSetter()
        setter.shown = shown
        let feed = AppIconFeed(model: model, icons: Self.icons, setter: setter, settle: Self.settle)
        feed.start()
        return Rig(model: model, setter: setter, feed: feed)
    }

    /// Long enough for a settle to have passed, and for a change it would have asked to show.
    func afterSettle() async {
        try? await Task.sleep(for: Self.settle * 2)
    }

    @Test("a new wish waits for the settle, then sets the icon once")
    func settlesBeforeSetting() async throws {
        let rig = try rig()
        rig.feed.setActive(true)
        rig.wish("ember")
        await Task.yield()
        #expect(rig.setter.calls.isEmpty)
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-ember"] })
        #expect(rig.feed.shown == "AppIconLocal-ember")
        await afterSettle()
        #expect(rig.setter.calls == ["AppIconLocal-ember"])
    }

    @Test("two wishes in quick succession set the icon once, to the last")
    func quickChangesSetOnce() async throws {
        let rig = try rig()
        rig.feed.setActive(true)
        rig.wish("ember")
        for _ in 0..<5 { await Task.yield() }
        rig.wish("tide")
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-tide"] })
        await afterSettle()
        #expect(rig.setter.calls == ["AppIconLocal-tide"])
    }

    @Test("nothing is set while the app isn't in front, and leaving before the settle drops the change")
    func waitsUntilActive() async throws {
        let rig = try rig()
        rig.wish("ember")
        await afterSettle()
        #expect(rig.setter.calls.isEmpty)
        rig.feed.setActive(true)
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-ember"] })

        rig.wish("tide")
        for _ in 0..<5 { await Task.yield() }
        rig.feed.setActive(false)
        await afterSettle()
        #expect(rig.setter.calls == ["AppIconLocal-ember"])
    }

    @Test("the icon already shown is never set again")
    func skipsWhatIsShown() async throws {
        let rig = try rig(shown: "AppIconLocal-ember")
        #expect(rig.feed.shown == "AppIconLocal-ember")
        rig.wish("ember")
        rig.feed.setActive(true)
        await afterSettle()
        #expect(rig.setter.calls.isEmpty)
    }

    @Test("Aurora, and a theme the build has no icon for, bring back the primary icon")
    func auroraAndUnknownArePrimary() async throws {
        let rig = try rig(shown: "AppIconLocal-ember")
        rig.feed.setActive(true)
        #expect(await eventually { rig.setter.calls == [nil] })

        rig.setter.shown = "AppIconLocal-ember"
        rig.wish("mystery")
        #expect(await eventually { rig.setter.calls == [nil, nil] })
        #expect(rig.feed.shown == nil)
    }

    @Test("Face ID or iOS's notice over the app holds the change; back in front, a refused one is asked again")
    func inactiveSceneHoldsTheChange() async throws {
        let rig = try rig()
        rig.setter.failures = 1
        rig.feed.sceneChanged(to: .active)
        rig.wish("ember")
        #expect(await eventually { rig.setter.calls.count == 1 })
        // Inactive and back, without going to the background: Face ID's prompt, or the notice itself.
        rig.feed.sceneChanged(to: .inactive)
        rig.feed.sceneChanged(to: .active)
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-ember", "AppIconLocal-ember"] })

        rig.wish("tide")
        for _ in 0..<5 { await Task.yield() }
        rig.feed.sceneChanged(to: .inactive)
        await afterSettle()
        #expect(rig.setter.calls.count == 2)
        rig.feed.sceneChanged(to: .active)
        #expect(await eventually { rig.setter.calls.last == "AppIconLocal-tide" })
    }

    @Test("a wish made while a change is under way waits for it, then a settle of its own")
    func aWishDuringAChangeWaitsForIt() async throws {
        let rig = try rig()
        rig.setter.holds = true
        rig.feed.setActive(true)
        rig.wish("ember")
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-ember"] })
        // The notice is up: another wish's settle passes meanwhile.
        rig.wish("tide")
        await afterSettle()
        #expect(rig.setter.calls == ["AppIconLocal-ember"])

        rig.setter.holds = false
        rig.setter.release()
        for _ in 0..<10 { await Task.yield() }
        #expect(rig.setter.calls == ["AppIconLocal-ember"], "the next change didn't wait a settle")
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-ember", "AppIconLocal-tide"] })
        #expect(rig.feed.shown == "AppIconLocal-tide")
    }

    @Test("while Settings is open the icon waits, and changes once when it closes")
    func heldWhileSettingsAreOpen() async throws {
        let rig = try rig()
        rig.feed.setActive(true)
        rig.feed.hold(true)
        // Themes tried one after another, with Match theme: nothing until Settings closes.
        rig.wish("ember")
        await afterSettle()
        rig.wish("tide")
        await afterSettle()
        #expect(rig.setter.calls.isEmpty)
        rig.feed.hold(false)
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-tide"] })
        await afterSettle()
        #expect(rig.setter.calls == ["AppIconLocal-tide"])
    }

    @Test("an icon picked in Settings goes through the hold")
    func aPickGoesThroughTheHold() async throws {
        let rig = try rig()
        rig.feed.setActive(true)
        rig.feed.hold(true)
        rig.wish("docsy")
        rig.feed.picked()
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-docsy"] })
        // The hold is still on for what follows.
        rig.wish("ink")
        await afterSettle()
        #expect(rig.setter.calls == ["AppIconLocal-docsy"])
    }

    @Test("a change iOS refuses is asked once, then again the next time the app comes to the front")
    func failureRetriesOnNextActivation() async throws {
        let rig = try rig()
        rig.setter.failures = 1
        rig.feed.setActive(true)
        rig.wish("docsy")
        #expect(await eventually { rig.setter.calls.count == 1 })
        await afterSettle()
        #expect(rig.setter.calls == ["AppIconLocal-docsy"])
        #expect(rig.feed.shown == nil)

        rig.feed.setActive(false)
        rig.feed.setActive(true)
        #expect(await eventually { rig.setter.calls == ["AppIconLocal-docsy", "AppIconLocal-docsy"] })
        #expect(rig.feed.shown == "AppIconLocal-docsy")
    }
}
