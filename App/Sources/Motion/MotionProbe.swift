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
    let value: String?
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
                    .accessibilityValue(value ?? "")
                    .accessibilityIdentifier("motion-\(name)")
            }
        }
    }
}

/// A probe on one point in a corner of the view instead of over all of it: XCTest taps an element where accessibility
/// finds it uncovered, and a probe over a sheet sent a tap on its Start (a phone on its side) to a strip of its bar
/// beside the probe, off the button. Nothing at all unless probes are exposed.
private struct CornerProbe: ViewModifier {
    let name: String
    let active: Bool
    let alignment: Alignment
    let value: String?
    @Environment(\.exposesMotion) private var exposes

    func body(content: Content) -> some View {
        content.overlay(alignment: alignment) {
            if exposes {
                Color.clear
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .motionProbe(name, active: active, value: value)
            }
        }
    }
}

extension View {
    /// Marks a view as showing the named animation's state, for UI tests: with probes exposed and `active`, an
    /// accessibility element `motion-<name>` sits over it, `value` its accessibility value. Layout, look and the view's
    /// own accessibility don't change.
    func motionProbe(_ name: String, active: Bool = true, value: String? = nil) -> some View {
        modifier(MotionProbe(name: name, active: active, value: value))
    }

    /// `motionProbe` on a point in the view's corner (`alignment`), for a view people tap.
    func cornerProbe(_ name: String, active: Bool, alignment: Alignment = .topLeading, value: String? = nil)
        -> some View {
        modifier(CornerProbe(name: name, active: active, alignment: alignment, value: value))
    }
}

// MARK: Breaths, counted by the animation that draws them

/// Which breath an avatar's ring is drawing (1 for the first), from the ring's own animation; 0 at rest.
struct RingBreathKey: PreferenceKey {
    static let defaultValue = 0

    static func reduce(value: inout Int, nextValue: () -> Int) {
        value = max(value, nextValue())
    }
}

/// Which waiting breath a state dot is drawing (1 for the first), from its ring's own animation; 0 at rest.
struct DotBreathKey: PreferenceKey {
    static let defaultValue = 0

    static func reduce(value: inout Int, nextValue: () -> Int) {
        value = max(value, nextValue())
    }
}

#if DEBUG
private struct BreathProbe<Key: PreferenceKey>: ViewModifier where Key.Value == Int {
    let name: String
    @Environment(\.exposesMotion) private var exposes
    /// The breath being drawn below, as last reported.
    @State private var breath = 0

    func body(content: Content) -> some View {
        if exposes {
            content
                .onPreferenceChange(Key.self) { now in breath = now }
                .motionProbe(name, active: breath > 0, value: "\(breath)")
        } else {
            content
        }
    }
}
#endif

extension View {
    /// Debug: tells `breathProbe` above which breath this view's animation is drawing (0 at rest); only a probe
    /// exposed reads it. Nothing in a Release build. Callable from an animator's content, which runs off the main
    /// actor.
    nonisolated func reportsBreath<Key: PreferenceKey>(_ breath: Int, to key: Key.Type) -> some View
        where Key.Value == Int {
        #if DEBUG
        preference(key: Key.self, value: breath)
        #else
        self
        #endif
    }

    /// Debug, with probes exposed: a probe `motion-<name>` while a view below draws a breath (`reportsBreath`), its
    /// value the breath's number, so a UI test counts the breaths the animation itself draws. Nothing in a Release
    /// build.
    func breathProbe<Key: PreferenceKey>(_ name: String, key: Key.Type) -> some View where Key.Value == Int {
        #if DEBUG
        modifier(BreathProbe<Key>(name: name))
        #else
        self
        #endif
    }
}
