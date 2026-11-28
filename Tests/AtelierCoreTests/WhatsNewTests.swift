import AtelierCore
import Foundation
import Testing

/// "What's new": CHANGELOG.md read into builds, the builds an update shows, and the Atelier a change needs.
@Suite("What's new")
struct WhatsNewTests {
    private let notes = """
    # Changelog

    Intro text that isn't a build.

    ## 222

    - **First**: wraps
      onto a second line.
    - [Atelier > 0.2.0-beta.36] **Second** needs the computer.

    ## 217

    - **Only**.

    ## Unreleased

    - Not a build: left out.

    ## 214

    * **Star bullet**.
    """

    @Test("reads each build's bullets, a wrapped line joined to its bullet, the Atelier tag taken apart")
    func parses() {
        let releases = WhatsNew.releases(in: notes)
        #expect(releases.map(\.build) == [222, 217, 214])
        #expect(releases[0].items == [
            WhatsNew.Item(text: "**First**: wraps onto a second line."),
            WhatsNew.Item(text: "**Second** needs the computer.", needsAtelierAfter: "0.2.0-beta.36"),
        ])
        #expect(releases[1].items.map(\.text) == ["**Only**."])
        #expect(releases[2].items.map(\.text) == ["**Star bullet**."])
    }

    @Test("an update shows the builds since the last one opened, newest first, never past the running build")
    func dueAfterAnUpdate() {
        let releases = WhatsNew.releases(in: notes)
        let shown = WhatsNew.toShow(releases, lastSeen: 214, current: 222, paired: true)
        #expect(shown?.releases.map(\.build) == [222, 217])
        #expect(shown?.updatedFrom == 214)
        #expect(WhatsNew.toShow(releases, lastSeen: 214, current: 217, paired: true)?.releases.map(\.build) == [217])
        #expect(WhatsNew.due(releases, since: 0, current: 999, max: 2).map(\.build) == [222, 217])
    }

    @Test("nothing after the same build, a build without notes, or a first install; the newest alone for a phone updated from before What's new")
    func notDue() {
        let releases = WhatsNew.releases(in: notes)
        #expect(WhatsNew.toShow(releases, lastSeen: 222, current: 222, paired: true) == nil)
        #expect(WhatsNew.toShow(releases, lastSeen: 222, current: 223, paired: true) == nil)
        #expect(WhatsNew.toShow(releases, lastSeen: nil, current: 222, paired: false) == nil)
        let updated = WhatsNew.toShow(releases, lastSeen: nil, current: 222, paired: true)
        #expect(updated?.releases.map(\.build) == [222])
        #expect(updated?.updatedFrom == nil)
    }

    @Test("a change's Atelier is met only by a newer one; unknown while no computer has said its version")
    func needsAtelier() {
        let item = WhatsNew.Item(text: "x", needsAtelierAfter: "0.2.0-beta.36")
        #expect(item.isMet(by: "0.2.0-beta.36") == false)
        #expect(item.isMet(by: "0.2.0-beta.9") == false)
        #expect(item.isMet(by: "0.2.0-beta.37") == true)
        #expect(item.isMet(by: "0.2.0") == true)
        #expect(item.isMet(by: "0.3.0-alpha.1") == true)
        #expect(item.isMet(by: nil) == nil)
        #expect(WhatsNew.Item(text: "x").isMet(by: nil) == true)
    }

    @Test("Atelier versions compare as semantic versions")
    func versions() {
        #expect(AtelierVersion.compare("0.2.0-beta.10", "0.2.0-beta.9") == .orderedDescending)
        #expect(AtelierVersion.compare("0.2.0-beta.36", "0.2.0") == .orderedAscending)
        #expect(AtelierVersion.compare("0.2.0-alpha.1", "0.2.0-beta.1") == .orderedAscending)
        #expect(AtelierVersion.compare("0.2.0-beta", "0.2.0-beta.1") == .orderedAscending)
        #expect(AtelierVersion.compare("2.4.0", "0.2.0-beta.36") == .orderedDescending)
        #expect(AtelierVersion.compare("1.0.0+5", "1.0.0") == .orderedSame)
    }

    @Test("the app ships CHANGELOG.md: every build has changes, newest first, and every Atelier tag is a version")
    func shippedChangelog() throws {
        // The unit tests run inside the app, so its bundle is the one that ships.
        let url = try #require(Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"), "the app doesn't ship CHANGELOG.md")
        let text = try String(contentsOf: url, encoding: .utf8)
        let releases = WhatsNew.releases(in: text)
        #expect(!releases.isEmpty)
        #expect(releases.map(\.build) == releases.map(\.build).sorted(by: >))
        for release in releases {
            #expect(!release.items.isEmpty, "build \(release.build) lists no changes")
            for item in release.items {
                #expect(item.text.hasPrefix("**"), "build \(release.build): \"\(item.text)\" doesn't start with what changed")
                if let version = item.needsAtelierAfter {
                    #expect(version.wholeMatch(of: /\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?/) != nil, "\(version) isn't a version")
                }
            }
        }
    }
}
