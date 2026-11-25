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

/// The Atelier mark (stacked panes, Λ without crossbar), with a soft glow.
struct BrandMark: View {
    var size: CGFloat = 72
    var glow = true

    var body: some View {
        Image("Mark")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .shadow(color: glow ? Aurora.pink.opacity(0.35) : .clear, radius: size / 4, y: size / 10)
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

/// Filled with the brand gradient and a soft pink glow. Pressed, it darkens; nothing shrinks or shifts.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .fill(Aurora.brand)
                    .overlay {
                        RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                    }
                    .shadow(color: Aurora.pink.opacity(isEnabled ? 0.38 : 0), radius: 16, y: 8)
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

/// A session's state dot. Waiting breathes twice then rests (as Atelier does); working pulses softly.
struct StateDot: View {
    /// When the dot pulses.
    enum Pulse: Equatable {
        /// By itself, when shown and when its state changes.
        case own
        /// Working by itself; waiting only at each step of a state cue's count, never by itself.
        case cued(Int)
        /// Never.
        case steady
    }

    let state: SessionState
    var size: CGFloat = 10
    var pulse = Pulse.own
    @Environment(\.motionReduced) private var reduceMotion
    @State private var phase = false

    var body: some View {
        let color = Aurora.state(state)
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: state == .idle ? .clear : color.opacity(0.7), radius: size * 0.6)
            .overlay {
                if state == .waiting || state == .running {
                    Circle()
                        .stroke(color.opacity(phase ? 0 : 0.6), lineWidth: 1.5)
                        .scaleEffect(phase ? 2.2 : 1)
                }
            }
            .onAppear { animate() }
            .onChange(of: state) { animate() }
            .onChange(of: pulse) { if case .cued = pulse, state == .waiting { play() } }
            .accessibilityHidden(true)
    }

    private func animate() {
        switch pulse {
        case .steady: return
        case .cued: if state == .running { play() }
        case .own: if state == .waiting || state == .running { play() }
        }
    }

    private func play() {
        guard !reduceMotion else { return }
        phase = false
        let cycles = state == .waiting ? StateCueTiming.breaths : 8
        withAnimation(.easeOut(duration: Motion.seconds(StateCueTiming.dotPulse))
            .repeatCount(cycles, autoreverses: false)) { phase = true }
    }
}

struct ProjectDot: View {
    let color: Int?
    var size: CGFloat = 9

    var body: some View {
        Circle()
            .fill(Aurora.projectColor(color))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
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

/// A rotating brand-gradient ring: waiting on something, length unknown.
struct BrandSpinner: View {
    var size: CGFloat = 22
    var lineWidth: CGFloat = 2.5
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.9)
            .stroke(AngularGradient(colors: [Aurora.violet.opacity(0), Aurora.violet, Aurora.pink], center: .center),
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
