#if DEBUG
import AtelierCore
import AVFAudio
import SwiftUI
import UIKit

/// Debug only, Settings › Voice check: the phone's microphone, recognizer and voice on their own, with no computer.
/// Each sentence heard is said back ("I heard: …") and timed from the end of the speech: until the utterance, the words
/// settling, until the voice starts. It shows the route, the microphone and whether echo cancellation is on, who muted
/// it, and which sentences came in with the phone locked, so talking over the voice, locking the phone mid-sentence and
/// an AirPods stem press can each be tried and read back here.
struct VoiceCheckScreen: View {
    let engines: VoiceEngines
    @State private var locale = VoiceCheckScreen.defaultLocale
    @State private var check: VoiceCheck?
    @State private var route = AudioRoute.current()
    @State private var denied = false

    private static var defaultLocale: String {
        Locale.current.language.languageCode?.identifier == "it" ? "it-IT" : "en-US"
    }

    private var running: Bool { check.map { $0.phase != .ended } ?? false }

    var body: some View {
        List {
            Section {
                heard
                controls
            }
            Section {
                row("Status", status, id: "voice-check-status")
                row("Route", route.text, id: "voice-check-route")
                row("Microphone", check?.microphone ?? "—", id: "voice-check-microphone")
                row("Echo cancellation", processing, id: "voice-check-processing")
                row("Muted", muted, id: "voice-check-muted")
                if let model = check?.model { row("Speech model", model, id: "voice-check-model") }
                if let problem = check?.problem {
                    Text(problem)
                        .foregroundStyle(Aurora.textError)
                        .accessibilityIdentifier("voice-check-problem")
                        .listRowBackground(Aurora.bg2)
                }
            } header: {
                Text("Now").sectionLabelStyle()
            }
            if let turns = check?.turns, !turns.isEmpty {
                Section {
                    ForEach(turns) { TurnRow(turn: $0) }
                } header: {
                    Text("Heard, newest first").sectionLabelStyle()
                } footer: {
                    Text("Times run from the end of the speech: until the sentence came, how long its words took to settle, until the voice began saying it back.")
                }
            }
            if let log = check?.log, !log.isEmpty {
                Section {
                    ForEach(log.reversed()) { line in
                        Text(String(format: "%6.1f s  ", line.seconds) + line.text)
                            .font(AuroraFont.mono(12, relativeTo: .caption))
                            .foregroundStyle(Aurora.text2)
                            .listRowBackground(Aurora.bg2)
                    }
                } header: {
                    Text("Log").sectionLabelStyle()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Aurora.bg1.ignoresSafeArea())
        .font(AuroraFont.ui(16, relativeTo: .body))
        .navigationTitle("Voice check")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("voice-check-screen")
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            route = AudioRoute.current()
        }
        .onDisappear { check?.stop() }
    }

    // MARK: Parts

    private var heard: some View {
        let words = check?.heard ?? ""
        return Text(words.isEmpty ? "Say something: the voice says back what it heard." : words)
            .font(AuroraFont.ui(20, relativeTo: .title3))
            .foregroundStyle(words.isEmpty ? Aurora.text3 : Aurora.text)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .accessibilityIdentifier("voice-check-heard")
            .listRowBackground(Aurora.bg2)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("Language", selection: $locale) {
                Text("Italiano").tag("it-IT")
                Text("English").tag("en-US")
            }
            .pickerStyle(.segmented)
            .disabled(running)
            .accessibilityIdentifier("voice-check-language")
            HStack(spacing: 12) {
                Button(running ? "Stop" : "Start") { running ? stop() : start() }
                    .buttonStyle(.borderedProminent)
                    .tint(running ? Aurora.error : Aurora.violet)
                    .accessibilityIdentifier("voice-check-start")
                Button(check?.mutedBy == nil ? "Mute" : "Unmute") { check?.setMuted(check?.mutedBy == nil) }
                    .buttonStyle(.bordered)
                    .disabled(!running)
                    .accessibilityIdentifier("voice-check-mute")
                Spacer()
            }
            if denied {
                Text("The microphone is off for Atelier: allow it in Settings › Atelier.")
                    .foregroundStyle(Aurora.textError)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("voice-check-denied")
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Aurora.bg2)
    }

    private func row(_ title: String, _ value: String, id: String) -> some View {
        LabeledContent(title, value: value)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(id)
            .listRowBackground(Aurora.bg2)
    }

    private var status: String {
        guard let check else { return "Not started" }
        switch check.phase {
        case .idle, .preparing: return "Getting ready…"
        case .listening: return check.speaking ? "Speaking" : "Listening"
        case .ended: return "Ended"
        }
    }

    private var processing: String {
        switch check?.voiceProcessing {
        case true?: "On"
        case false?: "Off (half duplex)"
        case nil: "—"
        }
    }

    private var muted: String {
        switch check?.mutedBy {
        case .app?: "By the app"
        case .system?: "By the system"
        case nil: "No"
        }
    }

    // MARK: Start and stop

    private func start() {
        denied = false
        Task {
            guard await engines.microphone() else {
                denied = true
                return
            }
            guard let engine = engines.make() else { return }
            let check = VoiceCheck(engine: engine, locale: locale,
                                   background: { UIApplication.shared.applicationState == .background })
            self.check = check
            check.start()
        }
    }

    private func stop() {
        check?.stop()
    }
}

/// One sentence the check heard, with its times.
private struct TurnRow: View {
    let turn: VoiceCheck.Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("“\(turn.text)”")
                    .foregroundStyle(Aurora.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if turn.background { chip("Locked", Aurora.working) }
                if turn.echo { chip("Echo", Aurora.waiting) }
            }
            Text(times)
                .font(AuroraFont.mono(12, relativeTo: .caption))
                .foregroundStyle(Aurora.text3)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityIdentifier("voice-check-turn-\(turn.id)")
        .listRowBackground(Aurora.bg2)
    }

    private var times: String {
        let voice = turn.echo ? "not said back" : turn.replied.map { "voice +\(Self.ms($0))" } ?? "voice …"
        return "sentence +\(Self.ms(turn.waited)) · settled \(Self.ms(turn.settled)) · \(voice)"
    }

    private var label: String {
        var parts = ["“\(turn.text)”", "sentence after \(Self.ms(turn.waited))", "settled in \(Self.ms(turn.settled))"]
        if turn.echo {
            parts.append("its own voice heard back")
        } else if let replied = turn.replied {
            parts.append("voice after \(Self.ms(replied))")
        }
        if turn.background { parts.append("heard while locked") }
        return parts.joined(separator: ", ")
    }

    private static func ms(_ value: Double) -> String { "\(Int(value.rounded())) ms" }

    private func chip(_ text: String, _ tint: Color) -> some View {
        Text(text)
            .font(AuroraFont.ui(11, .semibold, relativeTo: .caption2))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.16), in: Capsule())
    }
}

/// The audio route as the system has it: where the sound comes in and goes out.
struct AudioRoute {
    var text: String

    static func current() -> AudioRoute {
        let route = AVAudioSession.sharedInstance().currentRoute
        let inputs = route.inputs.map(\.portName).joined(separator: ", ")
        let outputs = route.outputs.map(\.portName).joined(separator: ", ")
        return AudioRoute(text: "\(inputs.isEmpty ? "—" : inputs) → \(outputs.isEmpty ? "—" : outputs)")
    }
}
#endif
