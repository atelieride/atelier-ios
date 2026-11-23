import Foundation
import Testing
@testable import AtelierCore

@Suite("atelier:// links from widgets, controls and shortcuts: open, needs, new, answer, usage")
struct AtelierLinkTests {
    static let computer = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    /// Ids as a host may make them: slashes, ampersands, equals and plus signs, spaces, non-ASCII.
    static let awkward = "a/b&c=d+e f?g#h·ü"

    static let links: [AtelierLink] = [
        .open(computer: computer, session: "s-refactor"),
        .open(computer: computer, session: awkward),
        .needs(computer: computer),
        .needs(computer: nil),
        .new(computer: computer, project: "p-aurora", kind: .claude, account: "a-work"),
        .new(computer: nil, project: awkward, kind: .terminal, account: nil),
        .new(computer: computer, project: "p/x y", kind: .claude, account: awkward),
        .answer(computer: computer, session: awkward, wait: "w&1 /2", choice: .allow),
        .answer(computer: computer, session: "s-migrate", wait: "w-migrate-1", choice: .deny),
        .usage(computer: computer),
        .usage(computer: nil),
    ]

    @Test("every link reads back as itself", arguments: links)
    func roundTripsEveryCase(link: AtelierLink) throws {
        #expect(AtelierLink.parse(link.url) == link)
    }

    @Test("the shapes: values percent-encoded, an absent computer or account left out")
    func shapes() {
        let c = Self.computer.uuidString
        #expect(AtelierLink.open(computer: Self.computer, session: "a/b&c d").url.absoluteString
            == "atelier://open?c=\(c)&s=a%2Fb%26c%20d")
        #expect(AtelierLink.needs(computer: nil).url.absoluteString == "atelier://needs")
        #expect(AtelierLink.new(computer: nil, project: "p-1", kind: .terminal, account: nil).url.absoluteString
            == "atelier://new?p=p-1&k=terminal")
        #expect(AtelierLink.answer(computer: Self.computer, session: "s", wait: "w", choice: .deny).url.absoluteString
            == "atelier://answer?c=\(c)&s=s&w=w&choice=deny")
        #expect(AtelierLink.usage(computer: Self.computer).url.absoluteString == "atelier://usage?c=\(c)")
    }

    @Test("links written by hand read as the shapes say")
    func readsHandWrittenLinks() throws {
        let c = Self.computer.uuidString.lowercased()
        #expect(AtelierLink.parse(try #require(URL(string: "atelier://new?c=\(c)&p=p-notes&k=claude&a=a-work")))
            == .new(computer: Self.computer, project: "p-notes", kind: .claude, account: "a-work"))
        #expect(AtelierLink.parse(try #require(URL(string: "ATELIER://Needs/")))
            == .needs(computer: nil))
        // An empty account is the default one.
        #expect(AtelierLink.parse(try #require(URL(string: "atelier://new?p=p-notes&k=terminal&a=")))
            == .new(computer: nil, project: "p-notes", kind: .terminal, account: nil))
    }

    @Test("a new link without a project asks in the app: the project may be absent or empty")
    func newWithoutProjectAsksInTheApp() throws {
        let asking = AtelierLink.new(computer: nil, project: "", kind: .claude, account: nil)
        #expect(asking.url.absoluteString == "atelier://new?k=claude")
        #expect(AtelierLink.parse(asking.url) == asking)
        #expect(AtelierLink.parse(try #require(URL(string: "atelier://new?p=&k=claude"))) == asking)
        #expect(AtelierLink.parse(try #require(URL(string: "atelier://new?k=claude"))) == asking)
        // The kind is still needed.
        #expect(AtelierLink.parse(try #require(URL(string: "atelier://new"))) == nil)
    }

    @Test("pairing links, other links and other schemes aren't widget links", arguments: [
        "atelier://pair?v=1&c=7K4Q9MXD2HTR&r=http%3A%2F%2Flocalhost%3A8787&k=\(String(repeating: "A", count: 43))",
        "atelier://settings",
        "atelier://open/extra?c=6F9619FF-8B86-D011-B42D-00C04FC964FF&s=s-1",
        "https://open?c=6F9619FF-8B86-D011-B42D-00C04FC964FF&s=s-1",
    ])
    func pairingLinksAreNotWidgetLinks(_ string: String) throws {
        #expect(AtelierLink.parse(try #require(URL(string: string))) == nil)
    }

    @Test("a link missing what it needs, or saying it twice, is refused", arguments: [
        "atelier://open?s=s-1",
        "atelier://open?c=6F9619FF-8B86-D011-B42D-00C04FC964FF",
        "atelier://open?c=6F9619FF-8B86-D011-B42D-00C04FC964FF&s=",
        "atelier://open?c=not-a-uuid&s=s-1",
        "atelier://needs?c=not-a-uuid",
        "atelier://usage?c=not-a-uuid",
        "atelier://new?p=p-1",
        "atelier://new?p=p-1&k=vim",
        "atelier://answer?c=6F9619FF-8B86-D011-B42D-00C04FC964FF&s=s-1&choice=allow",
        "atelier://answer?c=6F9619FF-8B86-D011-B42D-00C04FC964FF&s=s-1&w=w-1",
        "atelier://answer?c=6F9619FF-8B86-D011-B42D-00C04FC964FF&s=s-1&w=w-1&choice=maybe",
        "atelier://answer?s=s-1&w=w-1&choice=allow",
        "atelier://open?c=6F9619FF-8B86-D011-B42D-00C04FC964FF&s=s-1&s=s-2",
    ])
    func rejectsMissingFields(_ string: String) throws {
        #expect(AtelierLink.parse(try #require(URL(string: string))) == nil)
    }
}
