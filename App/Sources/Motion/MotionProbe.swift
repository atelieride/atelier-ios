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

    /// The content keeps its identity and accessibility; a clear, untouchable overlay carries the probe, so flipping
    /// `active` never rebuilds what is animating.
    func body(content: Content) -> some View {
        content.overlay {
            if exposes && active {
                // A label keeps the clear view in the accessibility tree, where UI tests find it by identifier.
                Color.clear
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityIdentifier("motion-\(name)")
            }
        }
    }
}

extension View {
    /// Marks a view as showing the named animation's state, for UI tests: with probes exposed and `active`, an
    /// accessibility element `motion-<name>` sits over it. Layout, look and the view's own accessibility don't change.
    func motionProbe(_ name: String, active: Bool = true) -> some View {
        modifier(MotionProbe(name: name, active: active))
    }
}
