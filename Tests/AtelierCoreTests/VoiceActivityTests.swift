import Foundation
import Testing
@testable import AtelierCore

/// What the Live Activity shows of a voice: its state, whether it is muted, and the last line the voice said.
@Suite("Voice mode's Live Activity")
struct VoiceActivityTests {
    typealias Mode = VoiceActivityAttributes.ContentState.Mode

    static func view(_ phase: VoiceView.Phase = .listening, muted: Bool = false, state: VoiceView.SessionState = .idle,
                     claude: String = "", saying: Range<Int>? = nil, paused: Bool = false) -> VoiceView {
        VoiceView(phase: phase, id: "t1", title: "Alfa", muted: muted, state: state, claude: claude, saying: saying,
                  device: "iPhone", paused: paused)
    }

    actor Log {
        var done: [String] = []
        func add(_ s: String) { done.append(s) }
    }

    @Test("changes to the Live Activity land in the order they were made, the end last")
    @MainActor
    func changesInOrder() async {
        let changes = VoiceActivity.Changes()
        let log = Log()
        changes.add {
            try? await Task.sleep(for: .milliseconds(150))
            await log.add("speaking")
        }
        changes.add { await log.add("listening") }
        changes.add { await log.add("end") }
        await changes.done()
        #expect(await log.done == ["speaking", "listening", "end"])
    }

    @Test("its state follows the screen's blob; a dropped connection reads reconnecting", arguments: [
        (VoiceView?.none, VoiceSession.Phase.starting, Mode.starting),
        (view(.listening), .live, .listening),
        (view(.hearing), .live, .hearing),
        (view(.thinking), .live, .thinking),
        (view(.speaking), .live, .speaking),
        (view(.listening, state: .working), .live, .working),
        (view(.speaking, state: .dialog), .live, .needs),
        (view(.speaking, muted: true), .live, .muted),
        (view(.speaking), .paused, .reconnecting),
        (view(.listening, paused: true), .live, .reconnecting),
    ])
    func mode(view: VoiceView?, phase: VoiceSession.Phase, mode: Mode) {
        #expect(VoiceActivity.content(view, phase: phase).mode == mode)
    }

    @Test("muted as the view says")
    func muted() {
        #expect(VoiceActivity.content(Self.view(muted: true), phase: .live).muted)
        #expect(!VoiceActivity.content(Self.view(), phase: .live).muted)
        #expect(!VoiceActivity.content(nil, phase: .starting).muted)
    }

    @Test("the line: what the voice has said so far, its end kept when it is long")
    func line() {
        let reply = "Done. I read the sidebar first, and nothing else needed a change."
        #expect(VoiceActivity.content(Self.view(claude: reply), phase: .live).line == reply)
        // While it speaks, up to the clause being said.
        let first = "Done. I read the sidebar first,"
        let saying = 6..<first.utf16.count
        #expect(VoiceActivity.content(Self.view(.speaking, claude: reply, saying: saying), phase: .live).line == first)
        let long = String(repeating: "The tests pass and the build is green. ", count: 6) + "Ready to merge."
        let cut = VoiceActivity.content(Self.view(claude: long), phase: .live).line
        #expect(cut.hasPrefix("…"))
        #expect(cut.hasSuffix("Ready to merge."))
        #expect(cut.count <= VoiceActivity.lineLimit + 1)
        #expect(!cut.dropFirst().hasPrefix(" "), "cut at a word")
        #expect(VoiceActivity.content(nil, phase: .starting).line == "")
    }
}
