import AtelierCore
import SwiftUI

/// The voice's blob, as the computer's voice view draws it: a soft body in the brand's colours that breathes while it
/// listens, has an edge while it hears the person, turns quickly while it thinks, sends ripples while it speaks, carries
/// a small orbit while Claude works, an amber ring while a request waits, and a turning arc while it gets ready. Its size
/// follows the level of whoever has the floor. It holds still under Reduce Motion and while muted.
struct VoiceBlob: View {
    let state: VoiceLook.Blob
    /// The engine's level now, 0…1; nil when it measures none (the blob pulses by state instead).
    let level: @MainActor () -> Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var smoothed = Smoothed()

    var body: some View {
        let still = reduceMotion || state == .muted
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: still)) { context in
            Canvas { g, size in
                let t = still ? 0 : context.date.timeIntervalSinceReferenceDate
                let target = still ? 0 : (level() ?? VoiceLook.phaseLevel(state, t: t))
                draw(&g, size: size, t: t, level: smoothed.next(target), look: Look.of(state))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Voice")
        .accessibilityValue(Self.words(state))
    }

    static func words(_ state: VoiceLook.Blob) -> String {
        switch state {
        case .starting: "Getting ready"
        case .listening: "Listening"
        case .hearing: "Hearing you"
        case .thinking: "Thinking"
        case .speaking: "Speaking"
        case .working: "Claude is working"
        case .needs: "Waiting for your answer"
        case .muted: "Muted"
        }
    }

    /// The level eases toward its target, so the body never jumps with the microphone.
    final class Smoothed {
        private var value = 0.0
        func next(_ target: Double) -> Double {
            value += (target - value) * 0.22
            return value
        }
    }

    /// How a state looks. The parts only some states draw are weights: 1 in full, 0 not at all.
    struct Look {
        var scale = 1.0, halo = 1.0, amber = 0.0, gray = 0.0, fade = 1.0
        var ripples = 0.0, orbit = 0.0, ring = 0.0, spinner = 0.0, edge = 0.0, breathe = 0.0
        /// The periods, in seconds, of the body's wobble and of its colours' turn.
        var morph = 9.0, spin = 16.0

        static func of(_ state: VoiceLook.Blob) -> Look {
            switch state {
            case .starting: Look(scale: 0.78, halo: 0.25, gray: 0.75, fade: 0.55, spinner: 1, morph: 14, spin: 24)
            case .listening: Look(breathe: 1)
            case .hearing: Look(edge: 1, morph: 6, spin: 10)
            case .thinking: Look(scale: 0.9, halo: 0.7, morph: 3.2, spin: 2.6)
            case .speaking: Look(ripples: 1, morph: 5, spin: 8)
            case .working: Look(scale: 0.94, halo: 0.6, orbit: 1, morph: 12, spin: 20)
            case .needs: Look(amber: 1, ring: 1, breathe: 0.6)
            case .muted: Look(scale: 0.86, halo: 0.2, gray: 0.85, fade: 0.6)
            }
        }
    }

    private func draw(_ g: inout GraphicsContext, size: CGSize, t: Double, level: Double, look: Look) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let base = min(size.width, size.height) * 0.3
        let breath = 1 + look.breathe * 0.025 * sin(t * 1.3)
        let radius = base * look.scale * breath * (1 + 0.12 * level)
        let warm = Aurora.waiting
        let first = Aurora.violet.mix(with: warm, by: look.amber).mix(with: Aurora.text3, by: look.gray)
        let second = Aurora.pink.mix(with: warm, by: look.amber).mix(with: Aurora.text3, by: look.gray)

        // The halo.
        if look.halo > 0 {
            let halo = radius * 1.7
            g.fill(Path(ellipseIn: CGRect(x: center.x - halo, y: center.y - halo, width: halo * 2, height: halo * 2)),
                   with: .radialGradient(Gradient(colors: [first.opacity(0.32 * look.halo * look.fade), .clear]),
                                         center: center, startRadius: radius * 0.6, endRadius: halo))
        }

        // The voice's ripples.
        if look.ripples > 0 {
            for i in 0..<3 {
                let p = (t * 0.55 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                let r = radius * (1 + 0.65 * p)
                g.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                         with: .color(second.opacity((1 - p) * 0.4 * look.ripples * (0.5 + level))), lineWidth: 1.5)
            }
        }

        // The body: a wobbling round shape, its gradient turning.
        let body = Self.body(center: center, radius: radius, t: t, morph: look.morph, level: level)
        let angle = t * 2 * .pi / look.spin
        let reach = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        g.fill(body, with: .linearGradient(Gradient(colors: [first.opacity(look.fade), second.opacity(look.fade)]),
                                           startPoint: CGPoint(x: center.x - reach.x, y: center.y - reach.y),
                                           endPoint: CGPoint(x: center.x + reach.x, y: center.y + reach.y)))

        // The edge of someone speaking.
        if look.edge > 0 {
            g.stroke(body, with: .color(Aurora.text.opacity(look.edge * (0.25 + 0.5 * level))), lineWidth: 2)
        }

        // Claude's orbit while it works.
        if look.orbit > 0 {
            let a = t * 2 * .pi / 4
            let r = radius * 1.28
            let dot = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
            g.fill(Path(ellipseIn: CGRect(x: dot.x - 4, y: dot.y - 4, width: 8, height: 8)),
                   with: .color(Aurora.working.opacity(0.9 * look.orbit)))
        }

        // The amber ring of a request waiting for the person.
        if look.ring > 0 {
            let r = radius * 1.25
            g.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                     with: .color(warm.opacity(look.ring * (0.6 + 0.3 * sin(t * 3)))), lineWidth: 2.5)
        }

        // The arc turning while it gets ready.
        if look.spinner > 0 {
            let r = radius * 1.22
            var arc = Path()
            let start = Angle(radians: t * 2 * .pi / 1.4)
            arc.addArc(center: center, radius: r, startAngle: start, endAngle: start + .degrees(80), clockwise: false)
            g.stroke(arc, with: .color(Aurora.text3.opacity(0.8 * look.spinner)),
                     style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
    }

    /// A round shape whose edge waves slowly, a little more with the level.
    private static func body(center: CGPoint, radius: Double, t: Double, morph: Double, level: Double) -> Path {
        var path = Path()
        let steps = 72
        let w = t * 2 * .pi / morph
        for i in 0...steps {
            let theta = Double(i) / Double(steps) * 2 * .pi
            let wave = 1 + (0.035 + 0.03 * level) * sin(3 * theta + w) + 0.025 * sin(5 * theta - w * 1.4)
            let point = CGPoint(x: center.x + cos(theta) * radius * wave, y: center.y + sin(theta) * radius * wave)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
