import SwiftUI

extension EnvironmentValues {
    /// The layer the parts below belong to for the launch's reveal: the lock screen sets `.lock`.
    @Entry var launchLayer: LaunchLayer = .app
    /// The rise step of a list row, for the parts inside it that rise on their own (over a permission card).
    @Entry var launchStep = 0
}

/// A part of the screen while the launch is up: hidden 6 pt low under the overlay, then rising into place when
/// its step's turn comes (or shown at once when the launch was skipped, cut, or motion is reduced). The turn counts
/// from when its layer began to rise, so a part laid out later (a row scrolled in) starts hidden too and rises at
/// its turn, or shows at once if its turn has passed. Layout never changes.
private struct LaunchRise: ViewModifier {
    /// How far below its place a hidden part waits.
    static let distance: CGFloat = 6

    let step: Int?
    /// Shown in place, without rising: a surface the plates landed on, a mark they gathered onto.
    var still = false
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?
    @Environment(\.launchLayer) private var layer
    @Environment(\.launchStep) private var rowStep

    private enum Place { case unknown, waiting, placed }

    /// Unknown until the part has a turn to wait for; untouched (and so free) for parts that never need one.
    @State private var place = Place.unknown

    private var turn: Int { step ?? rowStep }

    func body(content: Content) -> some View {
        let hidden = switch place {
        case .placed: false
        case .waiting: true
        case .unknown: launch.map { still ? $0.hides(layer) : $0.holdsHidden(layer, step: turn) } ?? false
        }
        content
            .opacity(hidden ? 0 : 1)
            .offset(y: hidden && !still ? Self.distance : 0)
            .onAppear(perform: wait)
            .onChange(of: launch?.reveals[layer]) { wait() }
    }

    /// Waits for the part's turn, then rises; skipped or cut while waiting, it shows at once.
    private func wait() {
        guard let launch, !still else { return }
        guard launch.placementLag > .zero else { return settle(launch) }
        Task { @MainActor in
            try? await Task.sleep(for: launch.placementLag)
            settle(launch)
        }
    }

    private func settle(_ launch: LaunchCoordinator) {
        if place == .waiting, launch.reveals[layer] == false {
            place = .placed
            return
        }
        guard place == .unknown, launch.reveals[layer] == true else { return }
        guard let left = launch.untilRise(layer, step: turn) else {
            // Its turn has passed already (it was laid out, or heard of the landing, late): it comes into place now,
            // rising if it was drawn hidden, so no part stays hidden on a clock nothing watches.
            withAnimation(launch.riseAnimation) { place = .placed }
            return
        }
        place = .waiting
        Task { @MainActor in
            try? await Task.sleep(for: left)
            guard place == .waiting else { return }
            withAnimation(launch.riseAnimation) { place = .placed }
        }
    }
}

/// A surface's background: registered (frame, radius, paint) for the plates to land on. Landed on, it stays still
/// while its content rises; otherwise it rises with its row.
private struct LaunchSurface: ViewModifier {
    let id: String
    /// Which part of the surface this view is, for a surface drawn across several list rows.
    let part: String
    let look: LaunchSurfaceLook
    let step: Int?
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?

    func body(content: Content) -> some View {
        content
            .modifier(LaunchRise(step: step, still: launch?.landedOn.contains(id) ?? false))
            // Measured outside its own rise: the frame where it rests, not where it waits 6 pt low. Only while the
            // plates need it: afterwards nothing measures it, so nothing runs as the list scrolls.
            .background {
                if let launch, launch.tracks(id) {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            launch.registerSurface(id, part: part, frame: frame, look: look)
                        }
                }
            }
            // A plate landed on it: where it rests, for UI tests to compare with where the plate flew.
            .motionProbe("surface-\(id)", active: launch?.landedOn.contains(id) ?? false)
            .onDisappear { launch?.unregisterSurface(id, part: part) }
    }
}

/// A screen's own brand mark, for the plates to gather onto; hidden under them until they land, then shown as is.
private struct LaunchMark: ViewModifier {
    let kind: LaunchCoordinator.MarkKind
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?

    func body(content: Content) -> some View {
        content
            // Only while the plates choose where to go: afterwards nothing measures it.
            .background {
                if let launch, launch.isCollecting {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            launch.registerMark(kind, frame: frame)
                        }
                }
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

    /// Registers this view (a surface's background) for the plates to land on. A surface drawn across several list
    /// rows registers each row's `part`: the plates land on their union.
    func launchSurface(_ id: String, part: String = "", look: LaunchSurfaceLook, step: Int? = nil) -> some View {
        modifier(LaunchSurface(id: id, part: part, look: look, step: step))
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
