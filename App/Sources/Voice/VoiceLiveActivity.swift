import ActivityKit
import AtelierCore
import Observation

/// Keeps voice mode's Live Activity: started with a voice, updated as what it shows changes, ended with it. Its Mute
/// and End reach the voice through `VoiceControls`. Off with the fake host unless asked, so UI tests leave nothing on
/// the Lock Screen.
@MainActor
final class VoiceActivityFeed {
    private let controller: VoiceController
    private let enabled: Bool
    /// The Live Activity shown, by id: each change looks it up where it is made, off the main actor.
    private var activity: String?
    private var shown: VoiceActivityAttributes.ContentState?
    private weak var following: VoiceSession?
    private let changes = VoiceActivity.Changes()

    init(controller: VoiceController, enabled: Bool) {
        self.controller = controller
        self.enabled = enabled
    }

    func start() {
        // One left by an earlier run (the app ended while a voice ran) shows a voice that no longer is.
        Task.detached {
            for left in Activity<VoiceActivityAttributes>.activities { await left.end(nil, dismissalPolicy: .immediate) }
        }
        VoiceControls.setMuted = { [weak controller] muted in controller?.session?.setMuted(muted) }
        VoiceControls.end = { [weak controller] in controller?.end() }
        watch()
    }

    private func watch() {
        let session = withObservationTracking { controller.session } onChange: { [weak self] in
            Task { @MainActor in self?.watch() }
        }
        guard session !== following else { return }
        following = session
        finish()
        if let session { begin(session) }
    }

    private func begin(_ session: VoiceSession) {
        guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = VoiceActivity.content(session.view, phase: session.phase)
        activity = (try? Activity.request(attributes: VoiceActivityAttributes(title: controller.title),
                                          content: ActivityContent(state: state, staleDate: nil), pushType: nil))?.id
        shown = state
        follow(session)
    }

    private func follow(_ session: VoiceSession) {
        let state = withObservationTracking {
            VoiceActivity.content(session.view, phase: session.phase)
        } onChange: { [weak self, weak session] in
            Task { @MainActor in
                guard let self, let session, self.following === session else { return }
                self.follow(session)
            }
        }
        guard let activity, state != shown else { return }
        shown = state
        changes.add {
            for shown in Activity<VoiceActivityAttributes>.activities where shown.id == activity {
                await shown.update(ActivityContent(state: state, staleDate: nil))
            }
        }
    }

    private func finish() {
        guard let activity else { return }
        self.activity = nil
        shown = nil
        changes.add {
            for shown in Activity<VoiceActivityAttributes>.activities where shown.id == activity {
                await shown.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
