import AtelierCore
import SwiftUI

/// The split terminal column's timings, in milliseconds before `Motion.scale`.
enum SplitTiming {
    static let spring: Double = 520
    static let fade: Double = 200
    static let dissolve: Double = 200
    /// How far to the right the terminal starts.
    static let distance: CGFloat = 48
}

/// The session in the split's column (its conversation or its terminal), entering as `entry` says. Leaving the
/// placeholder it enters from 48 pt to the right on the elastic curve while it fades in (opacity alone under Reduce
/// Motion); a new session's is still while the column opens in a circle over it; otherwise it rises as one block, as
/// always. Offset and opacity only: a terminal is never resized.
struct SplitTerminal: View {
    enum Entry: Equatable {
        /// Between sessions: it rises as one block, at once.
        case rise
        /// Replacing the placeholder: the spring from the right.
        case spring
        /// A new session's, after its spark: the column opens in a circle over it (`ColumnOpening`).
        case circle
    }

    let connection: ComputerConnection
    let sessionID: String
    /// Fixed when the terminal appears: the column's own bookkeeping moves on once it has.
    @State private var entry: Entry
    @Binding var springing: Bool
    @Environment(\.motionReduced) private var reduced
    @State private var arrived: Bool
    @State private var visible: Bool
    @State private var signpost: MotionInterval?
    @State private var settle: Task<Void, Never>?

    init(connection: ComputerConnection, sessionID: String, entry: Entry, springing: Binding<Bool>) {
        self.connection = connection
        self.sessionID = sessionID
        _entry = State(initialValue: entry)
        _arrived = State(initialValue: entry != .spring)
        _visible = State(initialValue: entry != .spring)
        _springing = springing
    }

    var body: some View {
        SessionScreen(connection: connection, sessionID: sessionID)
            .enterRise(step: 0, lead: EnterTiming.columnLead, if: entry == .rise)
            .opacity(visible ? 1 : 0)
            .offset(x: arrived || reduced ? 0 : SplitTiming.distance)
            .onAppear(perform: spring)
    }

    private func spring() {
        guard entry == .spring, !arrived else { return }
        // The fade is quicker than the spring and never overshoots.
        withAnimation(Motion.standard(SplitTiming.fade)) { visible = true }
        // Reduce Motion: the fade alone, with no spring to probe or sign.
        guard !reduced else {
            arrived = true
            return
        }
        settle?.cancel()
        signpost?.end()
        springing = true
        signpost = MotionSignposts.interval(.split)
        withAnimation(Motion.elastic(SplitTiming.spring)) { arrived = true }
        settle = Task {
            try? await Task.sleep(for: .seconds(Motion.seconds(SplitTiming.spring)))
            guard !Task.isCancelled else { return }
            springing = false
            signpost?.end()
            signpost = nil
        }
    }
}

/// The whole terminal column, its bar included, opening in a circle onto a new session's terminal: covered by what
/// it showed before (the placeholder, its message where it was; or nothing) but for the circle.
struct ColumnOpening: View {
    /// The new row's height in the window; nil (no dot flew): the column's middle.
    let y: CGFloat?
    /// Closed while the dot lands.
    let hold: Bool
    /// The placeholder's frame in the window, as last laid out.
    let placeholder: CGRect?
    let opened: () -> Void
    /// Fixed when the circle starts: the column's own bookkeeping moves on at once.
    @State private var overPlaceholder: Bool

    init(y: CGFloat?, hold: Bool, overPlaceholder: Bool, placeholder: CGRect?, opened: @escaping () -> Void) {
        self.y = y
        self.hold = hold
        self.placeholder = placeholder
        self.opened = opened
        _overPlaceholder = State(initialValue: overPlaceholder)
    }

    var body: some View {
        SparkCircle(y: y, hold: hold, opened: opened) {
            ZStack {
                Aurora.bg0
                if overPlaceholder, let placeholder {
                    GeometryReader { proxy in
                        let origin = proxy.frame(in: .global).origin
                        SplitPlaceholder.message
                            .frame(width: placeholder.width, height: placeholder.height)
                            .position(x: placeholder.midX - origin.x, y: placeholder.midY - origin.y)
                    }
                }
            }
        }
    }
}
