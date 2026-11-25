import AtelierCore
import SwiftUI
import UIKit

/// Keeps the look the app wears in step with the model: the shown computer's, or the phone's own. A change crossfades
/// quietly; with Reduce Motion it is instant.
@MainActor
final class LookFeed {
    private let model: AppModel
    private let reduceMotion: Bool

    init(model: AppModel, reduceMotion: Bool) {
        self.model = model
        self.reduceMotion = reduceMotion
    }

    /// Wears the model's look at once, then follows it.
    func start() {
        follow(animated: false)
    }

    private func follow(animated: Bool) {
        let look = withObservationTracking {
            model.effectiveLook
        } onChange: { [weak self] in
            // Called before the change lands: look again once it has.
            Task { @MainActor [weak self] in self?.follow(animated: true) }
        }
        if animated, !reduceMotion, !UIAccessibility.isReduceMotionEnabled {
            withAnimation(Aurora.medium) { LiveLook.shared.wear(look) }
        } else {
            LiveLook.shared.wear(look)
        }
    }
}

/// The system's parts (status bar, keyboards, alerts, a sheet's chrome and its default text) follow the theme worn,
/// and controls take its accent; read in a view's body, so a new look redraws them.
private struct WornScheme: ViewModifier {
    func body(content: Content) -> some View {
        content
            .preferredColorScheme(LiveLook.shared.colorScheme)
            .tint(Aurora.violet)
    }
}

extension View {
    /// Wears the look's scheme. On the root, and again inside every sheet: a sheet already open keeps the scheme it
    /// was presented with unless it asks again itself, so a new look would leave its labels in the old one.
    func wornScheme() -> some View {
        modifier(WornScheme())
    }
}
