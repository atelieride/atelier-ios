import SwiftUI

extension EnvironmentValues {
    /// The layer the parts below belong to for the launch's reveal: the lock screen sets `.lock`.
    @Entry var launchLayer: LaunchLayer = .app
    /// The rise step of a list row, for the parts inside it that rise on their own (a card's content).
    @Entry var launchStep = 0
}

/// A part of the screen while the launch is up: hidden 6 pt low under the overlay, then rising into place (or
/// shown at once when the launch was skipped, cut, or motion is reduced). Layout never changes.
private struct LaunchRise: ViewModifier {
    let step: Int?
    /// Shown in place, without rising: a surface the plates landed on, a mark they gathered onto.
    var still = false
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?
    @Environment(\.launchLayer) private var layer
    @Environment(\.launchStep) private var rowStep

    func body(content: Content) -> some View {
        let hidden = launch?.hides(layer) ?? false
        content
            .opacity(hidden ? 0 : 1)
            .offset(y: hidden && !still ? 6 : 0)
            .animation(still ? nil : launch?.rise(layer, step: step ?? rowStep), value: hidden)
    }
}

/// A surface's background: registered (frame, radius, paint) for the plates to land on. Landed on, it stays still
/// while its content rises; otherwise it rises with its row.
private struct LaunchSurface: ViewModifier {
    let id: String
    let look: LaunchSurfaceLook
    let step: Int?
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                launch?.registerSurface(id, frame: frame, look: look)
            }
            .onDisappear { launch?.unregisterSurface(id) }
            .modifier(LaunchRise(step: step, still: launch?.landedOn.contains(id) ?? false))
    }
}

/// A screen's own brand mark, for the plates to gather onto; hidden under them until they land, then shown as is.
private struct LaunchMark: ViewModifier {
    let kind: LaunchCoordinator.MarkKind
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                launch?.registerMark(kind, frame: frame)
            }
            .modifier(LaunchRise(step: 0, still: true))
    }
}

extension View {
    /// Rises into place as the launch lands, `step` 18 ms after the one before (steps past the eighth together).
    func launchRise(step: Int) -> some View {
        modifier(LaunchRise(step: step))
    }

    /// A whole list row rising as the launch lands. A row's outermost modifiers don't animate in a `List` cell (the
    /// row would pop into place), so the rise sits one level in.
    func listRowRise(step: Int) -> some View {
        VStack(spacing: 0) { launchRise(step: step) }
    }

    /// Rises into place as the launch lands, at its list row's step (`launchStep`).
    func launchRise() -> some View {
        modifier(LaunchRise(step: nil))
    }

    /// A surface's content rises as the launch lands, over its background, `background`, which is registered for
    /// the plates as `id` and stays still if one landed on it. `step`: the row's (`launchStep`) when nil.
    func launchRiseContent<Background: View>(surface id: String, look: LaunchSurfaceLook, step: Int? = nil,
                                             @ViewBuilder background: () -> Background) -> some View {
        modifier(LaunchRise(step: step))
            .background { background().launchSurface(id, look: look, step: step) }
    }

    /// Registers this view (a surface's background) for the plates to land on.
    func launchSurface(_ id: String, look: LaunchSurfaceLook, step: Int? = nil) -> some View {
        modifier(LaunchSurface(id: id, look: look, step: step))
    }

    /// Registers this view as the screen's brand mark, for the plates to gather onto.
    func launchMark(_ kind: LaunchCoordinator.MarkKind) -> some View {
        modifier(LaunchMark(kind: kind))
    }

    /// The rise step of the row's parts that rise on their own.
    func launchStep(_ step: Int) -> some View {
        environment(\.launchStep, step)
    }
}
