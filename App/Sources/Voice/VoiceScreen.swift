import AtelierCore
import SwiftUI

/// Voice mode, full screen over the session, laid out as the computer's voice view: the session and its chips on top,
/// the blob, the captions (the person's words as this phone hears them, the voice's reply with the clause it says
/// marked), the request the voice asks about with its options, and Mute and End at the bottom. A tap on the blob or the
/// reply while the voice speaks stops it; holding Mute while muted opens the microphone for as long as it is held. While
/// the connection is down it dims and says it is reconnecting, the captions kept.
struct VoiceScreen: View {
    let controller: VoiceController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            AuroraBackground()
            if controller.microphoneDenied {
                microphoneDenied
                    .transition(.opacity)
            } else {
                live(controller.session)
                    .transition(.opacity)
            }
        }
        .animation(Aurora.medium, value: controller.microphoneDenied)
        .wornScheme()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice-screen")
    }

    // MARK: The voice

    private func live(_ session: VoiceSession?) -> some View {
        let view = session?.view
        let phase = session?.phase ?? .starting
        let blob = VoiceLook.blob(view, phase: phase)
        let away = phase == .paused || view?.paused == true
        return VStack(spacing: 0) {
            top(view: view, phase: phase)
            Spacer(minLength: 12)
            VoiceBlob(state: blob) { controller.engine?.level }
                .frame(width: 240, height: 240)
                .contentShape(Circle().inset(by: 40))
                .onTapGesture { if view?.phase == .speaking { session?.hush() } }
                .accessibilityAddTraits(view?.phase == .speaking ? .isButton : [])
                .accessibilityHint(view?.phase == .speaking ? "Stops it talking" : "")
                .accessibilityIdentifier("voice-blob")
            captions(view: view, heard: session?.heard ?? "")
                .onTapGesture { if view?.phase == .speaking { session?.hush() } }
            if let dialog = view?.dialog, let session {
                VoiceDialogOptions(dialog: dialog) { session.choose($0, key: dialog.key) }
                    .padding(.top, 14)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
            Spacer(minLength: 12)
            hint(VoiceLook.hint(view, phase: phase))
            controls(session: session, muted: view?.muted ?? false)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 12)
        .opacity(away ? 0.55 : 1)
        .animation(Aurora.medium, value: away)
        .animation(reduceMotion ? nil : Aurora.medium, value: view?.dialog)
    }

    private func top(view: VoiceView?, phase: VoiceSession.Phase) -> some View {
        let chip = VoiceLook.chip(view, phase: phase)
        return VStack(spacing: 8) {
            Text(view?.title ?? controller.title)
                .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .accessibilityIdentifier("voice-title")
            HStack(spacing: 6) {
                Circle().fill(Self.tint(chip.tone)).frame(width: 7, height: 7)
                Text(chip.text)
                    .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(chip.tone == .reconnecting ? Aurora.waiting : Aurora.text2)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(Aurora.bg2))
            .overlay(Capsule().strokeBorder(Self.tint(chip.tone).opacity(0.35), lineWidth: 1))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("voice-chip")
        }
        .padding(.top, 18)
        .animation(Aurora.medium, value: chip)
    }

    static func tint(_ tone: VoiceLook.Chip.Tone) -> Color {
        switch tone {
        case .starting: Aurora.text3
        case .reconnecting, .waiting: Aurora.waiting
        case .working: Aurora.working
        case .idle: Aurora.done
        }
    }

    // MARK: Captions

    private func captions(view: VoiceView?, heard: String) -> some View {
        let you = VoiceLook.you(view, local: heard)
        return VStack(alignment: .leading, spacing: 14) {
            if !you.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("You")
                        .font(AuroraFont.sectionLabel)
                        .textCase(.uppercase)
                        .tracking(0.6)
                        .foregroundStyle(Aurora.text4)
                    // The end in view: the words being said.
                    Text(you)
                        .font(AuroraFont.ui(17, relativeTo: .body))
                        .foregroundStyle(Aurora.text2)
                        .lineLimit(3)
                        .truncationMode(.head)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("voice-you")
            }
            if let view, !view.claude.isEmpty {
                ScrollView {
                    Text(Self.reply(view.claude, saying: view.saying))
                        .font(AuroraFont.ui(20, .medium, relativeTo: .title3))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: 190)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(view.claude)
                .accessibilityIdentifier("voice-reply")
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .animation(Aurora.medium, value: you.isEmpty)
    }

    /// The reply: what was said a little quieter, the clause being said bright, what is still to come dimmer; all of it
    /// bright when nothing is being said.
    static func reply(_ text: String, saying: Range<Int>?) -> AttributedString {
        guard let saying else {
            var whole = AttributedString(text)
            whole.foregroundColor = Aurora.text
            return whole
        }
        let units = Array(text.utf16)
        func part(_ range: Range<Int>, _ color: Color) -> AttributedString {
            let clamped = range.clamped(to: 0..<units.count)
            var piece = AttributedString(String(decoding: units[clamped], as: UTF16.self))
            piece.foregroundColor = color
            return piece
        }
        return part(0..<saying.lowerBound, Aurora.text2) + part(saying, Aurora.text)
            + part(saying.upperBound..<units.count, Aurora.text4)
    }

    // MARK: Bottom

    @ViewBuilder
    private func hint(_ hint: VoiceLook.Hint?) -> some View {
        Text(hint?.text ?? " ")
            .font(AuroraFont.ui(13.5, relativeTo: .footnote))
            .foregroundStyle(hint?.note == true ? Aurora.waiting : Aurora.text3)
            .multilineTextAlignment(.center)
            .frame(minHeight: 20)
            .padding(.bottom, 14)
            .accessibilityHidden(hint == nil)
            .accessibilityIdentifier("voice-hint")
            .animation(Aurora.medium, value: hint)
    }

    private func controls(session: VoiceSession?, muted: Bool) -> some View {
        HStack(spacing: 44) {
            MuteButton(muted: muted, enabled: session?.phase == .live,
                       toggle: { session?.setMuted(!muted) }, hold: { session?.hold($0) })
            VoiceRoundButton(symbol: "xmark", label: "End", tint: Aurora.error, filled: true) { controller.end() }
                .accessibilityIdentifier("voice-end")
        }
        .padding(.bottom, 8)
    }

    // MARK: The microphone refused

    private var microphoneDenied: some View {
        MessageView(symbol: "mic.slash", tint: Aurora.waiting, title: "Atelier can't use the microphone",
                    message: "Allow it in Settings to talk with Claude. What you say is turned into text on this iPhone.") {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("voice-open-settings")
            Button("Close") { controller.close() }
                .buttonStyle(QuietButtonStyle())
                .accessibilityIdentifier("voice-close")
        }
        // A container: its buttons keep identifiers of their own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice-microphone-denied")
    }
}

/// A round button with its label under it, as the voice screen's controls are.
struct VoiceRoundButton: View {
    let symbol: String
    let label: String
    var tint: Color = Aurora.text
    var filled = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VoiceRoundFace(symbol: symbol, label: label, tint: tint, filled: filled)
        }
        .buttonStyle(VoicePressStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

struct VoiceRoundFace: View {
    let symbol: String
    let label: String
    var tint: Color = Aurora.text
    var filled = false
    var pressed = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(filled ? tint.opacity(0.9) : Aurora.bg2)
                Circle().strokeBorder(filled ? .clear : Aurora.lineStrong, lineWidth: 1)
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(filled ? Aurora.onBrand : tint)
            }
            .frame(width: 64, height: 64)
            .scaleEffect(pressed ? 0.92 : 1)
            Text(label)
                .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Aurora.text2)
        }
        .animation(Aurora.fast, value: pressed)
    }
}

struct VoicePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// Mute and Unmute; held while muted, it opens the microphone for as long as it is held and sends the sentence when let
/// go, as holding Space does on the computer.
private struct MuteButton: View {
    let muted: Bool
    let enabled: Bool
    let toggle: () -> Void
    let hold: (Bool) -> Void
    @State private var pressed = false
    @State private var holding = false
    @State private var holdTimer: Task<Void, Never>?

    var body: some View {
        VoiceRoundFace(symbol: muted ? (holding ? "mic.fill" : "mic.slash.fill") : "mic.fill",
                       label: holding ? "Talking…" : (muted ? "Unmute" : "Mute"),
                       tint: muted && !holding ? Aurora.waiting : Aurora.text, pressed: pressed)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .gesture(press, isEnabled: enabled)
            .sensoryFeedback(.impact(weight: .light), trigger: holding) { _, now in now }
            .sensoryFeedback(.selection, trigger: muted)
            .accessibilityElement()
            .accessibilityLabel(muted ? "Unmute" : "Mute")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { toggle() } }
            .accessibilityIdentifier("voice-mute")
    }

    /// A press that lasts while muted is a hold; anything shorter is a tap.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !pressed else { return }
                pressed = true
                guard muted else { return }
                holdTimer = Task {
                    try? await Task.sleep(for: .milliseconds(280))
                    guard !Task.isCancelled, pressed else { return }
                    holding = true
                    hold(true)
                }
            }
            .onEnded { _ in
                pressed = false
                holdTimer?.cancel()
                holdTimer = nil
                if holding {
                    holding = false
                    hold(false)
                } else {
                    toggle()
                }
            }
    }
}

/// The request the voice asks about: its title and question, and its options as buttons. A tap answers the request the
/// view showed, by its key: one that changed meanwhile takes nothing.
struct VoiceDialogOptions: View {
    let dialog: VoiceView.Dialog
    let choose: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(dialog.title)
                .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text)
            if let question = dialog.question {
                Text(question)
                    .font(AuroraFont.mono(13.5, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text2)
            }
            VStack(spacing: 8) {
                ForEach(dialog.options, id: \.n) { option in
                    Button { choose(option.n) } label: {
                        HStack(spacing: 10) {
                            Text("\(option.n)")
                                .font(AuroraFont.mono(13, .semibold, relativeTo: .footnote))
                                .foregroundStyle(Aurora.waiting)
                                .frame(width: 18)
                            Text(option.label)
                                .font(AuroraFont.ui(15, .medium, relativeTo: .body))
                                .foregroundStyle(Aurora.text)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: Aurora.radius).fill(Aurora.bg2))
                        .overlay(RoundedRectangle(cornerRadius: Aurora.radius).strokeBorder(Aurora.lineStrong))
                    }
                    .buttonStyle(VoicePressStyle())
                    .accessibilityLabel(option.label)
                    .accessibilityIdentifier("voice-option-\(option.n)")
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge).fill(Aurora.bg1))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge).strokeBorder(Aurora.waiting.opacity(0.45)))
        .frame(maxWidth: 520)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice-dialog")
    }
}
