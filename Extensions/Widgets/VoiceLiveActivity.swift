import ActivityKit
import AtelierCore
import SwiftUI
import WidgetKit

/// Voice mode's Live Activity: the banner on the Lock Screen, and the Dynamic Island, compact (the voice and its
/// state), minimal, and expanded with the last line and Mute and End. A tap opens the app on the voice screen.
struct VoiceLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoiceActivityAttributes.self) { context in
            VoiceActivityLockView(title: context.attributes.title, state: context.state)
                .activityBackgroundTint(Aurora.bg1)
                .activitySystemActionForegroundColor(Aurora.text)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VoiceActivityMark(mode: state.mode, size: 40)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.title)
                            .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                            .foregroundStyle(Aurora.text)
                            .lineLimit(1)
                        Text(state.mode.words)
                            .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                            .foregroundStyle(state.mode.tint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VoiceActivityButtons(muted: state.muted)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !state.line.isEmpty {
                        Text(state.line)
                            .font(AuroraFont.ui(14, relativeTo: .footnote))
                            .foregroundStyle(Aurora.text2)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } compactLeading: {
                Image(systemName: "waveform")
                    .foregroundStyle(Aurora.violetLight)
            } compactTrailing: {
                Image(systemName: state.mode.symbol)
                    .foregroundStyle(state.mode.tint)
            } minimal: {
                Image(systemName: state.muted ? "mic.slash.fill" : "waveform")
                    .foregroundStyle(state.mode.tint)
            }
        }
    }
}
