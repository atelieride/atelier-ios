import AppIntents
import AtelierCore
import SwiftUI
import WidgetKit

// What voice mode's Live Activity draws: the session's name, what the voice does, the last line it said, and Mute and
// End. Compiled into the widget extension, which shows it, and into the app.

extension VoiceActivityAttributes.ContentState.Mode {
    var words: String {
        switch self {
        case .starting: "Getting ready…"
        case .listening: "Listening"
        case .hearing: "Hearing you"
        case .thinking: "Thinking"
        case .speaking: "Speaking"
        case .working: "Claude is working"
        case .needs: "Claude needs you"
        case .muted: "Muted"
        case .reconnecting: "Reconnecting…"
        }
    }

    var tint: Color {
        switch self {
        case .needs, .reconnecting: Aurora.waiting
        case .working, .thinking: Aurora.working
        case .muted, .starting: Aurora.text3
        case .listening, .hearing, .speaking: Aurora.violetLight
        }
    }

    var symbol: String {
        switch self {
        case .starting, .listening, .hearing: "waveform"
        case .thinking: "ellipsis"
        case .speaking: "speaker.wave.2.fill"
        case .working: "hammer.fill"
        case .needs: "exclamationmark.bubble.fill"
        case .muted: "mic.slash.fill"
        case .reconnecting: "wifi.exclamationmark"
        }
    }
}

/// A small disc in the brand's colours with the state's symbol: the voice at a glance.
struct VoiceActivityMark: View {
    let mode: VoiceActivityAttributes.ContentState.Mode
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Aurora.violet, Aurora.pink], startPoint: .topLeading,
                                         endPoint: .bottomTrailing))
                .opacity(mode == .muted || mode == .starting || mode == .reconnecting ? 0.45 : 1)
            Image(systemName: mode.symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Aurora.onBrand)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Mute or Unmute, and End.
struct VoiceActivityButtons: View {
    let muted: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: VoiceMuteIntent(muted: !muted)) {
                Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(muted ? Aurora.waiting : Aurora.text)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Aurora.bg3))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(muted ? "Unmute" : "Mute")
            Button(intent: VoiceEndIntent()) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Aurora.onBrand)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Aurora.error))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("End")
        }
    }
}

/// The Lock Screen's banner.
struct VoiceActivityLockView: View {
    let title: String
    let state: VoiceActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                VoiceActivityMark(mode: state.mode)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text)
                        .lineLimit(1)
                    Text(state.mode.words)
                        .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                        .foregroundStyle(state.mode.tint)
                }
                Spacer(minLength: 8)
                VoiceActivityButtons(muted: state.muted)
            }
            if !state.line.isEmpty {
                Text(state.line)
                    .font(AuroraFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text2)
                    .lineLimit(2)
            }
        }
        .padding(16)
    }
}
