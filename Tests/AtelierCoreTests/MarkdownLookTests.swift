import AtelierCore
import Testing
@testable import Atelier

/// A reply's styled text wears the look the app wears now, not the one it was first drawn in.
@MainActor
@Suite("Markdown in the look worn", .serialized)
struct MarkdownLookTests {
    @Test("inline text styled in one look is styled again in the next, and kept while that look lasts")
    func styledAgainInANewLook() {
        defer { LiveLook.shared.wear(.aurora) }
        let reply = "The row takes `item`, **bold** and a [link](docs/guide.md)."
        LiveLook.shared.wear(.aurora)
        let dark = MarkdownCache.text(reply, look: .conversation)
        #expect(dark.palette == EffectiveLook.aurora.palette)

        let daylight = FakeHost.look(theme: "daylight", terminalColors: .theme)
        #expect(daylight.palette != EffectiveLook.aurora.palette)
        LiveLook.shared.wear(daylight)
        let light = MarkdownCache.text(reply, look: .conversation)
        #expect(light.palette == daylight.palette, "the reply kept Aurora's colours on Daylight")
        #expect(MarkdownCache.text(reply, look: .conversation).palette == daylight.palette)

        LiveLook.shared.wear(.aurora)
        #expect(MarkdownCache.text(reply, look: .conversation).palette == EffectiveLook.aurora.palette)
    }
}
