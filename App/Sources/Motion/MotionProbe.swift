import SwiftUI

private struct ExposeMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether motion probes are visible to accessibility (Debug's `-ExposeMotion YES`). Set at the root.
    var exposesMotion: Bool {
        get { self[ExposeMotionKey.self] }
        set { self[ExposeMotionKey.self] = newValue }
    }
}

private struct MotionProbe: ViewModifier {
    let name: String
    let active: Bool
    @Environment(\.exposesMotion) private var exposes

    func body(content: Content) -> some View {
        if exposes && active {
            // An element UI tests can find by its identifier while the animation's state is on.
            content
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("motion-\(name)")
        } else {
            content.accessibilityHidden(true)
        }
    }
}

extension View {
    /// Marks a view as showing the named animation's state, for UI tests: with probes exposed and `active`, it is an
    /// accessibility element `motion-<name>`; otherwise it stays out of accessibility. Layout and look don't change.
    /// Put it on a decorative view (an overlay), not on one people read or tap.
    func motionProbe(_ name: String, active: Bool = true) -> some View {
        modifier(MotionProbe(name: name, active: active))
    }
}
