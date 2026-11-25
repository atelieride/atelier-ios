import AtelierCore
import SwiftUI

// MARK: Backgrounds

/// Indigo night with two soft glows, violet and pink: the backdrop of the onboarding screens.
struct AuroraBackground: View {
    var body: some View {
        ZStack {
            Aurora.bg0
            RadialGradient(colors: [Aurora.violet.opacity(0.28), .clear], center: .topLeading, startRadius: 0,
                           endRadius: 420)
            RadialGradient(colors: [Aurora.pink.opacity(0.16), .clear], center: .bottomTrailing, startRadius: 0,
                           endRadius: 380)
        }
        .ignoresSafeArea()
    }
}

/// The Atelier mark (stacked panes, Λ without crossbar) in the theme's brand and on-brand, as the computer's window
/// draws it, with a soft glow. The launch's plates are the same shapes, so they land on it exactly.
struct BrandMark: View {
    var size: CGFloat = 72
    var glow = true

    var body: some View {
        let mark = CGRect(x: 0, y: 0, width: size, height: size)
        ZStack {
            ForEach(Array(MarkGeometry.plates(in: mark).enumerated()), id: \.offset) { i, plate in
                PlateShape(rect: plate, radius: plate.width * MarkGeometry.roundness)
                    .fill(Aurora.brand.opacity(MarkGeometry.opacities[i]))
            }
            LambdaShape(mark: mark, drawn: 1)
                .fill(Aurora.onBrand)
        }
        .frame(width: size, height: size)
        .shadow(color: glow ? Aurora.brand.opacity(0.35) : .clear, radius: size / 4, y: size / 10)
        .accessibilityHidden(true)
    }
}

// MARK: Surfaces

struct CardModifier: ViewModifier {
    var tint: Color?
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .fill(tint.map { $0.opacity(0.07) } ?? Aurora.bg2)
                    .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .strokeBorder(tint.map { $0.opacity(0.32) } ?? Aurora.line, lineWidth: 1)
            }
    }
}

extension View {
    func card(tint: Color? = nil, padding: CGFloat = 16) -> some View {
        modifier(CardModifier(tint: tint, padding: padding))
    }

    func sectionLabelStyle() -> some View {
        font(AuroraFont.sectionLabel).tracking(1.1).textCase(.uppercase).foregroundStyle(Aurora.text4)
    }
}

// MARK: Buttons

/// Filled with the brand and a soft glow of it. Pressed, it darkens; nothing shrinks or shifts.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
            .foregroundStyle(Aurora.onBrand)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .fill(Aurora.brand)
                    .overlay {
                        RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                    }
                    .shadow(color: Aurora.brand.opacity(isEnabled ? 0.38 : 0), radius: 16, y: 8)
            }
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// Raised indigo with a hairline.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
            .foregroundStyle(Aurora.text)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .fill(configuration.isPressed ? Aurora.lineStrong : Aurora.bg3)
                    .overlay {
                        RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                            .strokeBorder(Aurora.lineStrong, lineWidth: 1)
                    }
            }
            .opacity(isEnabled ? 1 : 0.4)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// Plain text in violet, for "Cancel", "Enter code instead".
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AuroraFont.ui(16, .medium, relativeTo: .callout))
            .foregroundStyle(configuration.isPressed ? Aurora.violetSoft.opacity(0.6) : Aurora.violetLight)
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// Rows and tiles: a background that lifts while pressed.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.04 : 0)
            .background(configuration.isPressed ? Aurora.violet.opacity(0.07) : .clear)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

// MARK: Dots and chips

/// A session's state dot. Working pulses softly for a while; waiting breathes twice then rests (as Atelier does). A
/// pulse is a ring that spreads from the dot and fades; at rest there is none (under Reduce Motion it stays drawn,
/// still).
struct StateDot: View {
    /// When the dot pulses.
    enum Pulse: Equatable {
        /// By itself, when shown and when its state changes.
        case own
        /// Working by itself; waiting only at each step of a state cue's count, never by itself.
        case cued(Int)
    }

    let state: SessionState
    var size: CGFloat = 10
    var pulse = Pulse.own
    @Environment(\.motionReduced) private var reduceMotion
    /// The pulses under way. Each new beat restarts the ring from where it is, so working's pulses end as soon as
    /// the state leaves running.
    @State private var beat = DotBeat(kind: .rest, id: 0)

    var body: some View {
        let color = Aurora.state(state)
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: state == .idle ? .clear : color.opacity(0.7), radius: size * 0.6)
            .overlay {
                if state == .waiting || state == .running {
                    DotRing(color: color, beat: beat, rest: reduceMotion ? 0 : 1)
                }
            }
            .onAppear { follow(state) }
            .onChange(of: state) { follow(state) }
            .onChange(of: pulse) { if case .cued = pulse, state == .waiting { play(.waiting) } }
            .accessibilityHidden(true)
    }

    /// Working pulses by itself; waiting by itself only for `.own`; anything else stops what was pulsing.
    private func follow(_ state: SessionState) {
        switch state {
        case .running: play(.working)
        case .waiting where pulse == .own: play(.waiting)
        default: if beat.kind != .rest { play(.rest) }
        }
    }

    private func play(_ kind: DotBeat.Kind) {
        guard !reduceMotion else { return }
        beat = DotBeat(kind: kind, id: beat.id + 1)
    }
}

/// What a state dot's ring is doing: resting, working's eight soft pulses, or waiting's two breaths.
private struct DotBeat: Equatable {
    enum Kind { case rest, working, waiting }
    let kind: Kind
    let id: Int

    var pulses: Int {
        switch kind {
        case .rest: 0
        case .working: 8
        case .waiting: StateCueTiming.breaths
        }
    }
}

/// The ring a state dot's pulses spread. The animation runs `t` from 0 to the beat's number of pulses; each unit of
/// it is one pulse, the ring spreading from the dot (eased out) and fading. Before and after a beat the ring is at
/// `rest`: gone, or drawn still under Reduce Motion. Each beat plays once, from its trigger, cutting short the one
/// before.
private struct DotRing: View {
    let color: Color
    let beat: DotBeat
    let rest: Double

    var body: some View {
        let pulses = Double(beat.pulses)
        Circle()
            .stroke(color, lineWidth: 1.5)
            .keyframeAnimator(initialValue: 0.0, trigger: beat) { ring, t in
                let pulsing = t > 0 && t < pulses
                let spread = pulsing ? UnitCurve.easeOut.value(at: t - t.rounded(.down)) : rest
                ring
                    .opacity(0.6 * (1 - spread))
                    .scaleEffect(1 + 1.2 * spread)
                    // Which waiting breath it draws, for UI tests to count (Debug only).
                    .reportsBreath(pulsing && beat.kind == .waiting ? Int(t) + 1 : 0, to: DotBreathKey.self)
            } keyframes: { _ in
                KeyframeTrack(\.self) {
                    MoveKeyframe(0.0)
                    LinearKeyframe(pulses, duration: pulses * Motion.seconds(StateCueTiming.dotPulse))
                }
            }
    }
}

struct ProjectDot: View {
    let color: Int?
    var size: CGFloat = 9

    var body: some View {
        Circle()
            .fill(Aurora.projectColor(color))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Aurora.veil(0.15), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// A pill: status, notices.
struct Pill<Content: View>: View {
    var tint: Color = Aurora.text3
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 6) { content }
            .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(0.1)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 1))
    }
}

/// A rotating brand ring, its tail fading: waiting on something, length unknown.
struct BrandSpinner: View {
    var size: CGFloat = 22
    var lineWidth: CGFloat = 2.5
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.9)
            .stroke(AngularGradient(colors: [Aurora.brand.opacity(0), Aurora.brand], center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
            }
            .accessibilityLabel("Loading")
    }
}

/// Waiting on something, length unknown: the brand spinner over a line saying what.
struct ProgressMessage: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        VStack(spacing: 14) {
            BrandSpinner(size: 28, lineWidth: 3)
            Text(text)
                .font(AuroraFont.ui(15, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text3)
        }
    }
}

/// A centered message for empty and error states.
struct MessageView<Actions: View>: View {
    let symbol: String
    var tint: Color = Aurora.violetSoft
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(tint.opacity(0.1)).frame(width: 72, height: 72)
                Circle().strokeBorder(tint.opacity(0.3), lineWidth: 1).frame(width: 72, height: 72)
                Image(systemName: symbol)
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(tint)
            }
            .padding(.bottom, 4)
            Text(title)
                .font(AuroraFont.ui(21, .semibold, relativeTo: .title3))
                .foregroundStyle(Aurora.text)
                .multilineTextAlignment(.center)
            Text(message)
                .font(AuroraFont.ui(16, relativeTo: .body))
                .foregroundStyle(Aurora.text3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) { actions }
                .padding(.top, 8)
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 28)
    }
}

extension MessageView where Actions == EmptyView {
    init(symbol: String, tint: Color = Aurora.violetSoft, title: String, message: String) {
        self.init(symbol: symbol, tint: tint, title: title, message: message) { EmptyView() }
    }
}
