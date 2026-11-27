import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("The fake host takes images: for a prompt, pasted into a terminal, and refused as an older Atelier")
struct FakeHostImageTests {
    static func png(_ byte: UInt8 = 1) -> OutgoingImage {
        OutgoingImage(kind: .png, data: Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, byte]),
                      thumbnail: Data(), width: 1, height: 1)
    }

    static func prompts(_ stream: ConversationStream) -> [String] {
        stream.entries.compactMap { entry in if case .prompt(let text) = entry.body { text } else { nil } }
    }

    @Test("a prompt's images show in its entry as Claude Code's [Image #N] markers before the words, numbered on")
    func promptWithImages() async throws {
        let (host, connection) = try await FakeHostTests.conversing()
        let stream = await FakeHostTests.live(connection, "s-polish")
        try await stream.say("What color is it?", images: [Self.png(1)])
        #expect(await eventually { Self.prompts(stream).last == "[Image #1] What color is it?" })
        #expect(await eventually { stream.pendingPrompts.isEmpty })
        #expect(await eventually { FakeHostTests.session(connection, "s-polish")?.state == .idle })
        try await stream.say("", images: [Self.png(2), Self.png(3)])
        #expect(await eventually { Self.prompts(stream).last == "[Image #2] [Image #3]" })
        #expect(await eventually { stream.pendingPrompts.isEmpty })
        #expect(host.log.counts["image"] == 3)
    }

    @Test("a say naming an image the computer doesn't have is refused")
    func unknownImage() async throws {
        let (_, connection) = try await FakeHostTests.conversing()
        _ = await FakeHostTests.live(connection, "s-polish")
        await #expect(throws: RequestError.host(code: .invalid,
                                                message: "The image isn't on the computer any more. Send it again.")) {
            try await connection.say("s-polish", text: "x", images: ["img-404"])
        }
    }

    @Test("an image for another terminal can't be named in this one's prompt")
    func anotherTerminalsImage() async throws {
        let (_, connection) = try await FakeHostTests.conversing()
        _ = await FakeHostTests.live(connection, "s-polish")
        let ref = try await connection.uploadImage(Self.png(), for: "s-question")
        await #expect(throws: RequestError.host(code: .invalid,
                                                message: "The image isn't on the computer any more. Send it again.")) {
            try await connection.say("s-polish", text: "x", images: [ref])
        }
    }

    @Test("bytes that aren't the image their type names are refused")
    func wrongSignature() async throws {
        let (_, connection) = try await FakeHostTests.conversing()
        let jpegNamedPNG = OutgoingImage(kind: .jpeg, data: Self.png().data, thumbnail: Data(), width: 1, height: 1)
        await #expect(throws: RequestError.host(code: .invalid, message: "This image can't be used.")) {
            try await connection.uploadImage(jpegNamedPNG, for: "s-polish")
        }
    }

    @Test("ten images held at once: an eleventh lets the oldest go")
    func heldImages() async throws {
        let (_, connection) = try await FakeHostTests.conversing()
        let stream = await FakeHostTests.live(connection, "s-polish")
        var references: [String] = []
        for byte in 1...11 { references.append(try await connection.uploadImage(Self.png(UInt8(byte)), for: "s-polish")) }
        await #expect(throws: RequestError.host(code: .invalid,
                                                message: "The image isn't on the computer any more. Send it again.")) {
            try await connection.say("s-polish", text: "x", images: [references[0]])
        }
        try await connection.say("s-polish", text: "x", images: [references[10]])
        _ = stream
    }

    @Test("a prompt that went uses its images up")
    func referencesUsedUp() async throws {
        let (_, connection) = try await FakeHostTests.conversing()
        let stream = await FakeHostTests.live(connection, "s-polish")
        let reference = try await connection.uploadImage(Self.png(), for: "s-polish")
        try await connection.say("s-polish", text: "What color is it?", images: [reference])
        #expect(await eventually { FakeHostTests.session(connection, "s-polish")?.state == .idle })
        await #expect(throws: RequestError.host(code: .invalid,
                                                message: "The image isn't on the computer any more. Send it again.")) {
            try await connection.say("s-polish", text: "And this?", images: [reference])
        }
        _ = stream
    }

    @Test("an Atelier older than images refuses them: the prompt needs a newer one")
    func olderAtelier() async throws {
        let (host, connection) = try await FakeHostTests.conversing { $0.images = false }
        let stream = await FakeHostTests.live(connection, "s-polish")
        let before = Self.prompts(stream)
        await #expect(throws: SayError.imagesNotSent("Images need a newer Atelier on the computer.")) {
            try await stream.say("What color is it?", images: [Self.png()])
        }
        #expect(host.log.counts["say"] == nil)
        #expect(Self.prompts(stream) == before)
    }

    @Test("pasting an image types its file's path into the terminal")
    func pasteTypesThePath() async throws {
        let (host, connection) = try await FakeHostTests.conversing()
        let terminal = connection.openTerminal("s-zsh")
        var screen = ""
        terminal.sink = { event in
            switch event {
            case .reset(_, let data): screen = data
            case .output(let data): screen += data
            default: break
            }
        }
        terminal.setViewSize(TerminalSize(cols: 60, rows: 30))
        #expect(await eventually { terminal.phase == .live })
        try await terminal.pasteImage(Self.png())
        #expect(await eventually { screen.contains("/tmp/atelier/pasted-1.png") })
        #expect(host.log.counts["paste"] == 1)
        // An image already pasted isn't held any more; a terminal not attached takes none.
        await #expect(throws: RequestError.host(code: .invalid,
                                                message: "The image isn't on the computer any more. Send it again.")) {
            try await connection.paste("img-1", into: "s-zsh")
        }
        await #expect(throws: RequestError.host(code: .invalid,
                                                message: "Open this terminal before typing into it.")) {
            try await connection.paste("img-1", into: "s-dev")
        }
    }

    @Test("an Atelier older than images can't paste one into a terminal")
    func olderAtelierPaste() async throws {
        let (_, connection) = try await FakeHostTests.conversing { $0.images = false }
        let terminal = connection.openTerminal("s-zsh")
        terminal.setViewSize(TerminalSize(cols: 60, rows: 30))
        #expect(await eventually { terminal.phase == .live })
        await #expect(throws: RequestError.host(code: .invalid, message: "This message is not one Atelier understands.")) {
            try await terminal.pasteImage(Self.png())
        }
    }
}
