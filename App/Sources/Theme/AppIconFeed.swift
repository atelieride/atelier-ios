import AtelierCore
import Observation
import os
import SwiftUI
import UIKit

/// What changes the Home Screen icon: the system, or a test's stand-in.
@MainActor
protocol AppIconSetter: AnyObject {
    /// The alternate icon shown; nil for the primary one.
    var shown: String? { get }
    func show(_ name: String?) async throws
}

/// The system's: iOS confirms each change with a notice of its own, and refuses one while the app isn't in front.
@MainActor
final class SystemAppIconSetter: AppIconSetter {
    var shown: String? { UIApplication.shared.alternateIconName }

    func show(_ name: String?) async throws {
        try await UIApplication.shared.setAlternateIconName(name)
    }
}

private struct AppIconFeedKey: EnvironmentKey {
    static let defaultValue: AppIconFeed? = nil
}

extension EnvironmentValues {
    /// The app's `AppIconFeed`, for Settings to hold it and to say an icon was picked; nil when the icon doesn't
    /// follow (the fake host, unless asked).
    var appIconFeed: AppIconFeed? {
        get { self[AppIconFeedKey.self] }
        set { self[AppIconFeedKey.self] = newValue }
    }
}

/// Keeps the Home Screen icon on the wished theme's (`AppModel.appIconTheme`): the icon picked in Settings, or with
/// Match theme the theme the phone wears. Each change shows iOS's notice, so the icon is set only while the app is in
/// front, once the wish has held still for `settle` (a look still settling, at launch or on a computer switch, asks
/// once), never while Settings is open unless picked there, and never to the icon already shown.
@MainActor
@Observable
final class AppIconFeed {
    /// The alternate icon on the Home Screen, nil for the primary one (Debug's probe reads it).
    private(set) var shown: String?

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let icons: AppIcons
    @ObservationIgnored private let setter: AppIconSetter
    @ObservationIgnored private let settle: Duration
    @ObservationIgnored private var active = false
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// A change under way: one at a time, each with its own notice.
    @ObservationIgnored private var applying = false
    /// A settle ended while a change was under way: once that one ends, the wish gets a settle of its own.
    @ObservationIgnored private var waiting = false
    /// Settings is open (`hold`).
    @ObservationIgnored private var held = false
    /// An icon picked there, which goes through the hold once (`picked`).
    @ObservationIgnored private var forced = false
    @ObservationIgnored private let log = Logger(subsystem: "dev.useatelier.ios", category: "app-icon")

    init(model: AppModel, icons: AppIcons, setter: AppIconSetter, settle: Duration = .seconds(1)) {
        self.model = model
        self.icons = icons
        self.setter = setter
        self.settle = settle
    }

    func start() {
        shown = setter.shown
        follow()
    }

    /// The scene's phase: only `.active` is in front. Inactive (Face ID's prompt, iOS's own notice for a change, the
    /// app switcher) holds a change as the background does, and coming back looks again.
    func sceneChanged(to phase: ScenePhase) {
        setActive(phase == .active)
    }

    /// The scene came to the front or left it. Leaving drops a change still settling; coming back looks again, so a
    /// wish made in the background, or one iOS refused, is set now.
    func setActive(_ active: Bool) {
        guard active != self.active else { return }
        self.active = active
        schedule()
    }

    /// Settings opened or closed. While it is open the icon waits: themes tried one after another, or another computer
    /// picked, make one change, as Settings closes.
    func hold(_ on: Bool) {
        guard on != held else { return }
        held = on
        schedule()
    }

    /// An icon picked by hand in Settings: set after the settle, hold or not.
    func picked() {
        forced = true
        schedule()
    }

    private func follow() {
        _ = withObservationTracking {
            model.appIconTheme
        } onChange: { [weak self] in
            // Called before the change lands: look again once it has.
            Task { @MainActor [weak self] in
                self?.follow()
                self?.schedule()
            }
        }
    }

    private func schedule() {
        pending?.cancel()
        pending = nil
        guard active, !held || forced else { return }
        pending = Task { [weak self, settle] in
            try? await Task.sleep(for: settle)
            guard !Task.isCancelled else { return }
            await self?.apply()
        }
    }

    /// Makes one change at most. A wish that changes meanwhile waits for it and then settles again, so two notices
    /// never follow each other at once; nothing here asks twice by itself, so a refusal, or a change iOS reports done
    /// that didn't take, never loops.
    private func apply() async {
        guard !applying else {
            waiting = true
            return
        }
        guard active, !held || forced else { return }
        forced = false
        let wanted = icons.name(forTheme: model.appIconTheme)
        guard wanted != setter.shown else {
            shown = setter.shown
            return
        }
        applying = true
        do {
            try await setter.show(wanted)
        } catch {
            // Asked again the next time the app comes to the front.
            log.error("App icon \(wanted ?? "primary", privacy: .public) not set: \(error.localizedDescription, privacy: .public)")
        }
        applying = false
        shown = setter.shown
        if waiting {
            waiting = false
            schedule()
        }
    }
}
