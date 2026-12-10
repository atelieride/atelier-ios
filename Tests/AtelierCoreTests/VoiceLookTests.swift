import Foundation
import Testing
@testable import AtelierCore

/// What the voice screen shows for a view: the blob's state, the chip, the line between the buttons and the person's
/// caption. The same rules as the computer's own voice view.
@Suite("Voice screen: what a view looks like")
struct VoiceLookTests {
    static func view(_ phase: VoiceView.Phase = .listening, muted: Bool = false, state: VoiceView.SessionState = .idle,
                     you: String = "", dialog: Bool = false, firstRun: Bool = false, halfDuplex: Bool = false,
                     paused: Bool = false) -> VoiceView {
        VoiceView(phase: phase, id: "t1", title: "Alfa", muted: muted, state: state, you: you,
                  dialog: dialog ? FakeHost.voicePermission(1) : nil, firstRun: firstRun, halfDuplex: halfDuplex,
                  device: "iPhone", paused: paused)
    }

    @Test("the blob: a dialog wins, then getting ready, then a closed microphone, then who has the floor")
    func blob() {
        #expect(VoiceLook.blob(Self.view(.speaking, muted: true, dialog: true), phase: .live) == .needs)
        #expect(VoiceLook.blob(Self.view(.speaking, state: .dialog), phase: .live) == .needs)
        #expect(VoiceLook.blob(nil, phase: .starting) == .starting)
        #expect(VoiceLook.blob(Self.view(.starting), phase: .live) == .starting)
        #expect(VoiceLook.blob(Self.view(.speaking), phase: .paused) == .starting, "waiting for the connection")
        #expect(VoiceLook.blob(Self.view(.listening, paused: true), phase: .live) == .starting)
        #expect(VoiceLook.blob(Self.view(.speaking, muted: true), phase: .live) == .muted)
        #expect(VoiceLook.blob(Self.view(.speaking), phase: .live) == .speaking)
        #expect(VoiceLook.blob(Self.view(.thinking), phase: .live) == .thinking)
        #expect(VoiceLook.blob(Self.view(.hearing), phase: .live) == .hearing)
        #expect(VoiceLook.blob(Self.view(.listening, state: .working), phase: .live) == .working)
        #expect(VoiceLook.blob(Self.view(.listening), phase: .live) == .listening)
    }

    @Test("the chip: getting ready, reconnecting, then what Claude does")
    func chip() {
        #expect(VoiceLook.chip(nil, phase: .starting) == .init(tone: .starting, text: "Getting ready…"))
        #expect(VoiceLook.chip(Self.view(.starting), phase: .live) == .init(tone: .starting, text: "Getting ready…"))
        #expect(VoiceLook.chip(Self.view(.listening), phase: .paused)
                == .init(tone: .reconnecting, text: "Reconnecting…"))
        #expect(VoiceLook.chip(Self.view(.listening, paused: true), phase: .live)
                == .init(tone: .reconnecting, text: "Reconnecting…"))
        #expect(VoiceLook.chip(Self.view(state: .working), phase: .live)
                == .init(tone: .working, text: "Claude · working"))
        #expect(VoiceLook.chip(Self.view(state: .dialog), phase: .live)
                == .init(tone: .waiting, text: "Claude · waiting for you"))
        #expect(VoiceLook.chip(Self.view(state: .ended), phase: .live)
                == .init(tone: .idle, text: "Claude · session closed"))
        #expect(VoiceLook.chip(Self.view(state: .idle), phase: .live) == .init(tone: .idle, text: "Claude · idle"))
    }

    @Test("the line between the buttons: none while it gets ready, muted first, then the half-duplex note, then hints")
    func hint() {
        #expect(VoiceLook.hint(nil, phase: .starting) == nil)
        #expect(VoiceLook.hint(Self.view(.starting, firstRun: true), phase: .live) == nil)
        #expect(VoiceLook.hint(Self.view(muted: true, firstRun: true), phase: .paused) == nil)
        #expect(VoiceLook.hint(Self.view(muted: true, firstRun: true, halfDuplex: true), phase: .live)
                == .init(text: "Muted · hold Mute to talk", note: false))
        #expect(VoiceLook.hint(Self.view(firstRun: true, halfDuplex: true), phase: .live)
                == .init(text: "Tap the voice to cut in", note: true))
        #expect(VoiceLook.hint(Self.view(firstRun: true), phase: .live)
                == .init(text: "Ask where it’s at · Tell it what to do · Say “stop”", note: false))
        #expect(VoiceLook.hint(Self.view(), phase: .live) == nil)
    }

    @Test("the person's caption: this phone's own words while they speak, the computer's once they went up")
    func you() {
        #expect(VoiceLook.you(Self.view(.hearing, you: "contr"), local: "controlla i") == "controlla i")
        #expect(VoiceLook.you(Self.view(.listening, you: "Check it."), local: "") == "Check it.",
                "speech just started: the last words stay until new ones come")
        #expect(VoiceLook.you(Self.view(.thinking, you: "Controlla i costi."), local: "controlla i costi")
                == "Controlla i costi.")
        #expect(VoiceLook.you(Self.view(.speaking, you: "Controlla i costi."), local: "e poi") == "Controlla i costi.")
        #expect(VoiceLook.you(nil, local: "ciao") == "ciao")
    }

    @Test("with no levels from the engine, the blob still moves for whoever has the floor")
    func phaseLevel() {
        #expect(VoiceLook.phaseLevel(.listening, t: 1.3) == 0)
        #expect(VoiceLook.phaseLevel(.thinking, t: 1.3) == 0)
        let speaking = (0..<50).map { VoiceLook.phaseLevel(.speaking, t: Double($0) / 10) }
        #expect(speaking.allSatisfy { (0.18...0.58).contains($0) })
        let hearing = (0..<50).map { VoiceLook.phaseLevel(.hearing, t: Double($0) / 10) }
        #expect(hearing.allSatisfy { (0.14...0.42).contains($0) })
    }
}
