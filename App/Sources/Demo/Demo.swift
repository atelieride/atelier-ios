import AtelierCore
import SwiftUI

/// "Try without a computer": the whole app on a made-up computer (the in-app fake host), for people who don't have
/// Atelier yet and for App Review. It runs beside the real app rather than in it: its own model, lock and router, every
/// pairing, key and setting in memory (`AppServices.demoModel`), and no widget, icon or notification fed from it. Ending
/// it drops everything and puts the real app back as it was.
@MainActor
final class DemoSession {
    let model: AppModel
    let lock: AppLock
    let router: Router
    /// Voice mode's own controller, with no ears or mouth: the demo offers no Talk, and the real app's voice (and its
    /// Live Activity) never hears of the made-up computer.
    let voice = VoiceController(engines: VoiceEngines(available: false, make: { nil }, microphone: { false }))
    /// The demo computer's look, worn while the demo shows; dropped with the session, so it stops following.
    private let looks: LookFeed

    init(reduceMotion: Bool) {
        model = AppServices.demoModel()
        lock = AppLock(defaults: model.environment.defaults, suppressed: true, paired: true)
        router = Router()
        router.showsOnboarding = false
        router.lock = lock
        looks = LookFeed(model: model, reduceMotion: reduceMotion)
        looks.start()
        model.startSelected()
    }

    /// Stops the made-up computer's connection before the session goes.
    func end() {
        model.setActive(false)
    }
}

/// Starts the demo. Always the same action, so views reading it never redraw for a new closure.
struct StartDemoAction: Equatable {
    let run: () -> Void

    func callAsFunction() { run() }

    static func == (_: StartDemoAction, _: StartDemoAction) -> Bool { true }
}

extension EnvironmentValues {
    /// Starts the demo; nil where it isn't offered (inside the demo).
    @Entry var startDemo: StartDemoAction?
}

/// Where the site sends people: the home page explains Atelier and leads to its download, which the link sent to a
/// computer opens directly. Never the donations page: the App Store doesn't take one from an app.
enum AtelierSite {
    static let home = URL(string: "https://useatelier.dev")!
    static let download = URL(string: "https://useatelier.dev/download")!
}

/// The bar over the demo: says it's one, gives a hint at a time, and leads back out.
struct DemoBar: View {
    var onExit: () -> Void
    @Environment(\.motionReduced) private var motionReduced
    @State private var hint = 0

    private static let hints = [
        "Made-up sessions on a made-up computer. Try answering the one that needs you.",
        "Open a session to follow Claude's conversation; its terminal is under ···.",
        "Nothing here leaves this iPhone. Pair your computer to see your own sessions.",
    ]

    var body: some View {
        HStack(spacing: 10) {
            Text("Demo")
                .font(AuroraFont.mono(11, .semibold, relativeTo: .caption))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(Aurora.onBrand)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Aurora.brand))
                .accessibilityHidden(true)
            Text(Self.hints[hint])
                .font(AuroraFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Aurora.text2)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(hint)
                .transition(.opacity)
                .accessibilityLabel("Demo. \(Self.hints[hint])")
                .accessibilityIdentifier("demo-hint")
            Button("Exit", action: onExit)
                .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Aurora.violetLight)
                .padding(.vertical, 6)
                .padding(.leading, 4)
                .contentShape(Rectangle())
                .accessibilityIdentifier("demo-exit")
                .accessibilityHint("Leaves the demo")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(Aurora.bgFloat)
                .overlay(alignment: .bottom) { Rectangle().fill(Aurora.line).frame(height: 1) }
                .ignoresSafeArea(edges: .top)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("demo-bar")
        .task {
            // One hint at a time, each long enough to read.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled else { return }
                withAnimation(motionReduced ? nil : Aurora.medium) { hint = (hint + 1) % Self.hints.count }
            }
        }
    }
}

/// The welcome's way in for someone without Atelier: the demo, and Atelier itself on the site.
struct NewToAtelierCard: View {
    var startDemo: StartDemoAction

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New to Atelier?")
                .sectionLabelStyle()
            Text("Atelier is free for Mac and Windows. Try this app on a made-up computer first, or get Atelier for yours.")
                .font(AuroraFont.ui(15, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text2)
                .fixedSize(horizontal: false, vertical: true)
            Button { startDemo() } label: {
                Label("Try without a computer", systemImage: "play.circle")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("welcome-demo")
            HStack(spacing: 4) {
                Link(destination: AtelierSite.home) {
                    Label("Get Atelier", systemImage: "arrow.up.right.square")
                }
                .accessibilityIdentifier("welcome-get-atelier")
                Spacer(minLength: 8)
                ShareLink(item: AtelierSite.download,
                          message: Text("Atelier, for my computer: run many Claude Code sessions side by side.")) {
                    Label("Send the link", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("welcome-send-link")
                .accessibilityHint("Send Atelier's download link to your computer")
            }
            .buttonStyle(QuietButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
