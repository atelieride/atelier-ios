import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Images sent with a prompt or pasted into a terminal (protocol §6.2)")
struct ImagePromptTests {
    typealias Shown = ConversationStreamTests.Shown

    static func image(_ byte: UInt8 = 1) -> OutgoingImage {
        OutgoingImage(kind: .png, data: Data([0x89, 0x50, 0x4e, 0x47, byte]), thumbnail: Data([byte]), width: 4, height: 3)
    }

    /// The `image` messages sent so far.
    static func images(_ link: ScriptedLink) -> [(rid: Int, id: String, data: String)] {
        link.sent.compactMap { message in
            guard case .image(let rid, let id, _, let data) = message else { return nil }
            return (rid, id, data)
        }
    }

    static func says(_ link: ScriptedLink) -> [(rid: Int, text: String, images: [String])] {
        link.sent.compactMap { message in
            guard case .say(let rid, "t1", let text, let images) = message else { return nil }
            return (rid, text, images)
        }
    }

    static func prompt(_ n: Int, _ text: String) -> ChatUpdate {
        ConversationPromptTests.prompt(n, text)
    }

    @Test("a prompt's images go to the computer one at a time, then the say names them in order")
    func imagesThenSay() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let task = Task { try await stream.say("What color?", images: [Self.image(1), Self.image(2)]) }
        // The bubble shows at once, with its images, none on the computer yet.
        try #require(await eventually { Self.images(link).count == 1 })
        #expect(stream.pendingPrompts.map(\.images.count) == [2])
        #expect(stream.pendingPrompts.first?.uploaded == 0)
        #expect(stream.pendingPrompts.first?.state == .sending)
        #expect(Self.images(link).first?.id == "t1")
        #expect(Self.images(link).first?.data == Base64URL.encode(Self.image(1).data))
        // The next one waits for the first's answer.
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.images(link).count == 1)
        link.host(.ok(rid: Self.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Self.images(link).count == 2 })
        #expect(stream.pendingPrompts.first?.uploaded == 1)
        #expect(Self.says(link).isEmpty)
        link.host(.ok(rid: Self.images(link)[1].rid, image: "ref-b"))
        try #require(await eventually { Self.says(link).count == 1 })
        #expect(Self.says(link).first?.text == "What color?")
        #expect(Self.says(link).first?.images == ["ref-a", "ref-b"])
        #expect(stream.pendingPrompts.first?.uploaded == 2)
        link.host(.ok(rid: Self.says(link)[0].rid))
        try await task.value
        #expect(stream.pendingPrompts.first?.state == .sent)
    }

    @Test("images alone make a prompt; a prompt with images is never a slash command")
    func imagesAlone() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let task = Task { try await stream.say("  ", images: [Self.image()]) }
        try #require(await eventually { Self.images(link).count == 1 })
        link.host(.ok(rid: Self.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Self.says(link).count == 1 })
        #expect(Self.says(link).first?.text == "")
        link.host(.ok(rid: Self.says(link)[0].rid))
        try await task.value
        await #expect(throws: SayError.empty) { try await stream.say("  ") }
        let command = Task { try await stream.say("/model", images: [Self.image()]) }
        #expect(await eventually { stream.pendingPrompts.count == 2 })
        #expect(stream.pendingPrompts.last?.isCommand == false)
        command.cancel()
    }

    @Test("more than five images aren't sent")
    func tooMany() async throws {
        let shown = try await ConversationPromptTests.shown()
        await #expect(throws: SayError.tooManyImages) {
            try await shown.stream.say("x", images: (1...6).map { Self.image(UInt8($0)) })
        }
        #expect(Self.images(shown.link).isEmpty)
        #expect(shown.stream.pendingPrompts.isEmpty)
    }

    @Test("an Atelier older than images: nothing is typed, the prompt comes back saying it needs a newer one")
    func olderAtelier() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let task = Task { try await stream.say("What color?", images: [Self.image()]) }
        try #require(await eventually { Self.images(link).count == 1 })
        link.host(.error(rid: Self.images(link)[0].rid, code: .invalid,
                         message: "This message is not one Atelier understands."))
        await #expect(throws: SayError.imagesNotSent("Images need a newer Atelier on the computer.")) {
            try await task.value
        }
        #expect(Self.says(link).isEmpty)
        #expect(stream.pendingPrompts.isEmpty)
    }

    static let gone = "The image isn't on the computer any more. Send it again."

    @Test("a refused say gives everything back; sent again, it names the same references without sending the images")
    func refusedSayKeepsItsReferences() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let image = Self.image()
        let task = Task { try await stream.say("x", images: [image]) }
        try #require(await eventually { Self.images(link).count == 1 })
        link.host(.ok(rid: Self.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Self.says(link).count == 1 })
        link.host(.error(rid: Self.says(link)[0].rid, code: .failed, message: "The image didn't reach Claude's prompt."))
        await #expect(throws: SayError.refused("The image didn't reach Claude's prompt.")) { try await task.value }
        #expect(stream.pendingPrompts.isEmpty)
        // A refusal leaves the references usable: the retry sends no image.
        let retry = Task { try await stream.say("x", images: [image]) }
        try #require(await eventually { Self.says(link).count == 2 })
        #expect(Self.images(link).count == 1)
        #expect(Self.says(link)[1].images == ["ref-a"])
        link.host(.ok(rid: Self.says(link)[1].rid))
        try await retry.value
        // A prompt that went used them up: the same image goes again.
        let again = Task { try await stream.say("y", images: [image]) }
        try #require(await eventually { Self.images(link).count == 2 })
        link.host(.ok(rid: Self.images(link)[1].rid, image: "ref-b"))
        try #require(await eventually { Self.says(link).count == 3 })
        #expect(Self.says(link)[2].images == ["ref-b"])
        link.host(.ok(rid: Self.says(link)[2].rid))
        try await again.value
    }

    @Test("images the computer let go are sent again once, quietly; gone twice, the prompt comes back saying so")
    func goneImagesSentAgain() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let task = Task { try await stream.say("x", images: [Self.image()]) }
        try #require(await eventually { Self.images(link).count == 1 })
        link.host(.ok(rid: Self.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Self.says(link).count == 1 })
        link.host(.error(rid: Self.says(link)[0].rid, code: .invalid, message: Self.gone))
        try #require(await eventually { Self.images(link).count == 2 })
        link.host(.ok(rid: Self.images(link)[1].rid, image: "ref-b"))
        try #require(await eventually { Self.says(link).count == 2 })
        #expect(Self.says(link)[1].images == ["ref-b"])
        link.host(.ok(rid: Self.says(link)[1].rid))
        try await task.value
        #expect(stream.pendingPrompts.first?.state == .sent)

        let twice = Task { try await stream.say("y", images: [Self.image(2)]) }
        try #require(await eventually { Self.images(link).count == 3 })
        link.host(.ok(rid: Self.images(link)[2].rid, image: "ref-c"))
        try #require(await eventually { Self.says(link).count == 3 })
        link.host(.error(rid: Self.says(link)[2].rid, code: .invalid, message: Self.gone))
        try #require(await eventually { Self.images(link).count == 4 })
        link.host(.ok(rid: Self.images(link)[3].rid, image: "ref-d"))
        try #require(await eventually { Self.says(link).count == 4 })
        link.host(.error(rid: Self.says(link)[3].rid, code: .invalid, message: Self.gone))
        await #expect(throws: SayError.refused(Self.gone)) { try await twice.value }
        #expect(stream.pendingPrompts.count == 1)
    }

    @Test("the prompt's entry, with Claude Code's [Image #N] markers before its words, confirms it")
    func entryWithMarkersConfirms() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        try await Self.sayWithImages(shown, "What  color?", count: 2)
        // Its words alone, without the images: another prompt's (an earlier one typed on the computer).
        try await ConversationPromptTests.said(shown, "What color?", number: 2)
        link.host(.chat(Self.prompt(3, "[Image #4] [Image #5] What color?")))
        #expect(await eventually { stream.pendingPrompts.map(\.images.count) == [0] })
        link.host(.chat(Self.prompt(4, "What color?")))
        #expect(await eventually { stream.pendingPrompts.isEmpty })
    }

    @Test("a prompt of images alone is confirmed by an entry of markers alone")
    func imagesAloneConfirmed() async throws {
        let shown = try await ConversationPromptTests.shown()
        try await ConversationPromptTests.said(shown, "Run the tests", number: 1)
        try await Self.sayWithImages(shown, "", count: 1, sayNumber: 2)
        // The image prompt's entry first: the words-alone one keeps waiting.
        shown.link.host(.chat(Self.prompt(3, "[Image #1]")))
        #expect(await eventually { shown.stream.pendingPrompts.map(\.text) == ["Run the tests"] })
    }

    @Test("a prompt with images is never counted as joined into another entry")
    func neverJoined() async throws {
        let shown = try await ConversationPromptTests.shown()
        try await ConversationPromptTests.said(shown, "Add a test", number: 1)
        try await Self.sayWithImages(shown, "please", count: 1, sayNumber: 2)
        // The text prompt's entry, with other words: the oldest prompt's alone. The image prompt's words are in it,
        // but the computer never joins a prompt with images to another.
        shown.link.host(.chat(Self.prompt(3, "Add a test, please")))
        #expect(await eventually { shown.stream.pendingPrompts.count == 1 })
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(shown.stream.pendingPrompts.map(\.images.count) == [1])
    }

    /// Says `text` with `count` images and lets the computer take them all.
    static func sayWithImages(_ shown: Shown, _ text: String, count: Int, sayNumber: Int = 1) async throws {
        let link = shown.link
        let before = images(link).count
        let task = Task { try await shown.stream.say(text, images: (0..<count).map { image(UInt8($0)) }) }
        for index in 0..<count {
            try #require(await eventually { images(link).count == before + index + 1 })
            link.host(.ok(rid: images(link)[before + index].rid, image: "ref-\(before + index)"))
        }
        try #require(await eventually { says(link).count == sayNumber })
        link.host(.ok(rid: says(link)[sayNumber - 1].rid))
        try await task.value
    }

    // MARK: Pasting into a terminal

    @Test("pasting an image sends it, then pastes it; while another view owned the size, the paste takes it")
    func pasteIntoATerminal() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t2")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        link.host(.ok(rid: rid))
        #expect(await eventually { stream.phase == .live })
        link.host(.size(id: "t2", cols: 120, rows: 40))
        #expect(await eventually { !stream.ownsSize })
        let task = Task { try await stream.pasteImage(Self.image()) }
        try #require(await eventually { Self.images(link).count == 1 })
        #expect(Self.images(link).first?.id == "t2")
        // Sending the image takes nothing: it isn't typed yet.
        #expect(!stream.ownsSize)
        link.host(.ok(rid: Self.images(link)[0].rid, image: "ref-t"))
        #expect(await eventually { link.sent.contains { if case .paste = $0 { true } else { false } } })
        let tail = Array(link.sent.suffix(2))
        #expect(tail.first == .resize(id: "t2", cols: 50, rows: 30))
        guard case .paste(let pasteRid, "t2", "ref-t")? = tail.last else {
            Issue.record("expected the paste after the resize, got \(tail)")
            return
        }
        #expect(stream.ownsSize)
        link.host(.ok(rid: pasteRid))
        try await task.value
    }

    @Test("an image the computer let go before its paste is sent again once, quietly")
    func pasteOfAGoneImage() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t2")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        link.host(.ok(rid: rid))
        #expect(await eventually { stream.phase == .live })
        let task = Task { try await stream.pasteImage(Self.image()) }
        func pastes() -> [(rid: Int, image: String)] {
            link.sent.compactMap { if case .paste(let rid, _, let image) = $0 { (rid, image) } else { nil } }
        }
        try #require(await eventually { Self.images(link).count == 1 })
        link.host(.ok(rid: Self.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { pastes().count == 1 })
        link.host(.error(rid: pastes()[0].rid, code: .invalid, message: Self.gone))
        try #require(await eventually { Self.images(link).count == 2 })
        link.host(.ok(rid: Self.images(link)[1].rid, image: "ref-b"))
        try #require(await eventually { pastes().count == 2 })
        #expect(pastes()[1].image == "ref-b")
        link.host(.ok(rid: pastes()[1].rid))
        try await task.value
    }

    @Test("a paste into a terminal that isn't attached doesn't go")
    func pasteNotAttached() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t2")
        await #expect(throws: RequestError.notConnected) { try await stream.pasteImage(Self.image()) }
        #expect(Self.images(link).isEmpty)
    }

    @Test("the images of one computer go one at a time, whoever sends them")
    func oneAtATime() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let first = Task { try await connection.uploadImage(Self.image(1), for: "t1") }
        let second = Task { try await connection.uploadImage(Self.image(2), for: "t2") }
        try #require(await eventually { Self.images(link).count == 1 })
        try await ConversationStreamTests.settle(connection, link)
        #expect(Self.images(link).count == 1)
        link.host(.ok(rid: Self.images(link)[0].rid, image: "r1"))
        try #require(await eventually { Self.images(link).count == 2 })
        link.host(.ok(rid: Self.images(link)[1].rid, image: "r2"))
        let refs = [try await first.value, try await second.value]
        #expect(Set(refs) == ["r1", "r2"])
    }

    @Test("an ok without a reference answers no image")
    func okWithoutReference() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let task = Task { try await connection.uploadImage(Self.image(), for: "t1") }
        try #require(await eventually { Self.images(link).count == 1 })
        link.host(.ok(rid: Self.images(link)[0].rid))
        await #expect(throws: RequestError.unexpectedReply) { try await task.value }
    }
}

// MARK: Fix round: timeouts, order, what is held

@MainActor
@Suite("Images: a prompt never typed twice, prompts in order, keys after a paste")
struct ImageOrderTests {
    typealias Prompt = ImagePromptTests
    static let gone = "The image isn't on the computer any more. Send it again."

    @Test("a prompt with images waits longer for its answer; one that timed out isn't typed again quietly")
    func timedOutPromptNotRetyped() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let image = Prompt.image()
        let task = Task { try await stream.say("x", images: [image]) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        link.host(.ok(rid: Prompt.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Prompt.says(link).count == 1 })
        // Past the usual answer time the computer may still be typing the images' paths.
        try await Task.sleep(for: .seconds(3))
        #expect(stream.pendingPrompts.first?.state == .sending)
        await #expect(throws: RequestError.timedOut) { try await task.value }
        // Sent again: the computer no longer has the image, so the first prompt went. Nothing goes again.
        let again = Task { try await stream.say("x", images: [image]) }
        try #require(await eventually { Prompt.says(link).count == 2 })
        link.host(.error(rid: Prompt.says(link)[1].rid, code: .invalid, message: Self.gone))
        await #expect(throws: SayError.mayHaveReached) { try await again.value }
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Prompt.images(link).count == 1)
        #expect(Prompt.says(link).count == 2)
    }

    @Test("prompts are typed in the order they were sent: one waits for the images of the one before")
    func promptsKeepTheirOrder() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let first = Task { try await stream.say("with an image", images: [Prompt.image()]) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        let second = Task { try await stream.say("words alone") }
        try #require(await eventually { stream.pendingPrompts.count == 2 })
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Prompt.says(link).isEmpty)
        link.host(.ok(rid: Prompt.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Prompt.says(link).count == 1 })
        // A prompt with images keeps its turn until it is answered: it may have to send them again.
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Prompt.says(link).count == 1)
        link.host(.ok(rid: Prompt.says(link)[0].rid))
        try #require(await eventually { Prompt.says(link).count == 2 })
        #expect(Prompt.says(link).map(\.text) == ["with an image", "words alone"])
        link.host(.ok(rid: Prompt.says(link)[1].rid))
        try await first.value
        try await second.value
    }

    @Test("a prompt whose images didn't go lets the next one go")
    func failedImagesLetTheNextGo() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let first = Task { try await stream.say("with an image", images: [Prompt.image()]) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        let second = Task { try await stream.say("words alone") }
        try #require(await eventually { stream.pendingPrompts.count == 2 })
        link.host(.error(rid: Prompt.images(link)[0].rid, code: .busy,
                         message: "Too many images at once; try again in a minute."))
        await #expect(throws: SayError.imagesNotSent("Too many images at once; try again in a minute.")) {
            try await first.value
        }
        try #require(await eventually { Prompt.says(link).count == 1 })
        #expect(Prompt.says(link)[0].text == "words alone")
        link.host(.ok(rid: Prompt.says(link)[0].rid))
        try await second.value
    }

    @Test("a prompt still sending its images isn't taken for an entry that comes meanwhile")
    func notConfirmedBeforeItsSay() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let task = Task { try await stream.say("Look", images: [Prompt.image()]) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        // A prompt typed on the computer meanwhile.
        link.host(.chat(ConversationPromptTests.prompt(3, "Something else")))
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(stream.pendingPrompts.count == 1)
        link.host(.ok(rid: Prompt.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Prompt.says(link).count == 1 })
        link.host(.ok(rid: Prompt.says(link)[0].rid))
        try await task.value
        link.host(.chat(ConversationPromptTests.prompt(4, "[Image #1] Look")))
        #expect(await eventually { stream.pendingPrompts.isEmpty })
    }

    @Test("images sent again after the computer let them go keep the prompt's turn, and no entry takes it meanwhile")
    func goneRetryKeepsTheTurn() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let first = Task { try await stream.say("with an image", images: [Prompt.image()]) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        link.host(.ok(rid: Prompt.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Prompt.says(link).count == 1 })
        let second = Task { try await stream.say("words alone") }
        try #require(await eventually { stream.pendingPrompts.count == 2 })
        link.host(.error(rid: Prompt.says(link)[0].rid, code: .invalid, message: Self.gone))
        try #require(await eventually { Prompt.images(link).count == 2 })
        // Uploading again: the later prompt still waits, and another prompt's entry isn't this one's.
        link.host(.chat(ConversationPromptTests.prompt(3, "Something else")))
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Prompt.says(link).count == 1)
        #expect(stream.pendingPrompts.map(\.text) == ["with an image", "words alone"])
        link.host(.ok(rid: Prompt.images(link)[1].rid, image: "ref-b"))
        try #require(await eventually { Prompt.says(link).count == 2 })
        link.host(.ok(rid: Prompt.says(link)[1].rid))
        try #require(await eventually { Prompt.says(link).count == 3 })
        #expect(Prompt.says(link).map(\.text) == ["with an image", "with an image", "words alone"])
        link.host(.ok(rid: Prompt.says(link)[2].rid))
        try await first.value
        try await second.value
    }

    @Test("a prompt's images go together: another prompt's wait for all of them")
    func onePromptsImagesGoTogether() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let a = [Prompt.image(1), Prompt.image(2)], b = [Prompt.image(3), Prompt.image(4)]
        let first = Task { try await stream.say("a", images: a) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        let second = Task { try await stream.say("b", images: b) }
        try #require(await eventually { stream.pendingPrompts.count == 2 })
        for index in 0..<4 {
            try #require(await eventually { Prompt.images(link).count == index + 1 })
            link.host(.ok(rid: Prompt.images(link)[index].rid, image: "ref-\(index)"))
        }
        #expect(Prompt.images(link).map(\.data) == (a + b).map(\.wireData))
        try #require(await eventually { Prompt.says(link).count == 1 })
        link.host(.ok(rid: Prompt.says(link)[0].rid))
        try #require(await eventually { Prompt.says(link).count == 2 })
        link.host(.ok(rid: Prompt.says(link)[1].rid))
        try await first.value
        try await second.value
    }

    @Test("a lost link leaves no image doubted: the next channel starts afresh")
    func lostLinkLeavesNothingUnsure() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let task = Task { try await stream.say("x", images: [Prompt.image()]) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        link.host(.ok(rid: Prompt.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Prompt.says(link).count == 1 })
        link.emit(.closed(.network("gone")))
        await #expect(throws: RequestError.connectionLost) { try await task.value }
        #expect(stream.unsureImages.isEmpty)
    }

    @Test("a prompt on its way keeps its images' thumbnails, not their bytes")
    func pendingKeepsOnlyThumbnails() async throws {
        let shown = try await ConversationPromptTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        let image = Prompt.image(7)
        let task = Task { try await stream.say("x", images: [image]) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        let kept = try #require(stream.pendingPrompts.first?.images.first)
        #expect(kept.id == image.id)
        #expect(kept.thumbnail == image.thumbnail)
        #expect(kept.data.isEmpty)
        link.host(.ok(rid: Prompt.images(link)[0].rid, image: "ref-a"))
        try #require(await eventually { Prompt.says(link).count == 1 })
        link.host(.ok(rid: Prompt.says(link)[0].rid))
        try await task.value
    }

    @Test("the pacer keeps to the computer's minute too: 20 images and 12 MiB")
    func pacingPerMinute() {
        var pacer = UploadPacer()
        let mib = 1024 * 1024
        // Images going one after another, each the moment the pacer lets it.
        func run(_ count: Int, wire: Int, decoded: Int) -> [Double] {
            var starts: [Double] = []
            var now = 0.0
            for _ in 0..<count {
                now += pacer.reserve(wire, decoded: decoded, now: now)
                starts.append(now)
            }
            return starts
        }
        let small = run(25, wire: 1024, decoded: 768)
        // Never more than 20 in any minute.
        for (index, start) in small.enumerated() {
            #expect(small[index...].prefix { $0 < start + 60_000 }.count <= 20, "\(index) at \(start)")
        }
        pacer = UploadPacer()
        let large = run(40, wire: mib, decoded: 768 * 1024)
        for (index, start) in large.enumerated() {
            let inMinute = large[index...].prefix { $0 < start + 60_000 }.count
            #expect(inMinute * 768 * 1024 <= 12 * mib, "\(inMinute) images from \(start)")
        }
    }

    @Test("keys typed while an image is on its way are typed after its paste")
    func keysWaitForThePaste() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t2")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        try #require(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        link.host(.ok(rid: rid))
        try #require(await eventually { stream.phase == .live })
        func pastes() -> [Int] { link.sent.compactMap { if case .paste(let rid, _, _) = $0 { rid } else { nil } } }
        func typed() -> [String] { link.sent.compactMap { if case .input(_, let data) = $0 { data } else { nil } } }
        let task = Task { try await stream.pasteImage(Prompt.image()) }
        try #require(await eventually { Prompt.images(link).count == 1 })
        stream.send("ls")
        try await ConversationStreamTests.settle(connection, link)
        #expect(typed().isEmpty)
        link.host(.ok(rid: Prompt.images(link)[0].rid, image: "ref-t"))
        try #require(await eventually { pastes().count == 1 })
        #expect(typed().isEmpty)
        link.host(.ok(rid: pastes()[0]))
        try await task.value
        try #require(await eventually { typed() == ["ls"] })
        let paste = try #require(link.sent.firstIndex { if case .paste = $0 { true } else { false } })
        let input = try #require(link.sent.firstIndex { if case .input = $0 { true } else { false } })
        #expect(paste < input)
    }

    @Test("an image is counted from when the computer had it: a slow uplink can't put two in one window")
    func pacingFromTheAnswer() {
        var pacer = UploadPacer()
        let mib = 1024 * 1024
        #expect(pacer.reserve(2 * mib, now: 0) == 0)
        pacer.delivered(at: 8_000)
        #expect(pacer.reserve(2 * mib, now: 9_000) == 9_000)
    }

    @Test("prompt and field text lose what Atelier's schema refuses: line separators become lines, a BOM is trimmed")
    func separators() {
        #expect(DeviceMessage.sayText("\u{FEFF} a\u{2028}b\u{2029}c \u{FEFF}") == "a\nb\nc")
        #expect(DeviceMessage.sayText("\u{FEFF}") == "")
        #expect(DeviceMessage.fieldText("\u{FEFF}a\u{2028}b\u{2029}") == "a b")
    }

    @Test("the fake host refuses what Atelier's strict schemas refuse, and takes what the phone sends")
    func strictMessages() throws {
        func problem(_ object: [String: Any]) -> Bool { FakeHost.schemaProblem(object) != nil }
        let say: [String: Any] = ["t": "say", "rid": 1, "id": "s1", "text": "hi"]
        #expect(!problem(say))
        #expect(!problem(say.merging(["text": "", "images": ["ref-a"]]) { $1 }))
        #expect(problem(say.merging(["text": " ", "images": ["ref-a"]]) { $1 }))
        #expect(problem(say.merging(["text": ""]) { $1 }))
        #expect(problem(say.merging(["images": [String]()]) { $1 }))
        #expect(problem(say.merging(["images": ["a", "b", "c", "d", "e", "f"]]) { $1 }))
        #expect(problem(say.merging(["images": ["not a ref"]]) { $1 }))
        #expect(problem(say.merging(["text": "a\u{2028}b"]) { $1 }))
        #expect(problem(say.merging(["extra": true]) { $1 }))
        let image: [String: Any] = ["t": "image", "rid": 2, "id": "s1", "type": "png", "data": "iVBORw"]
        #expect(!problem(image))
        #expect(problem(image.merging(["name": "shot.png"]) { $1 }))
        #expect(problem(image.merging(["type": String(repeating: "p", count: 17)]) { $1 }))
        #expect(problem(image.merging(["data": 12]) { $1 }))
        #expect(problem(image.filter { $0.key != "rid" }))
        let paste: [String: Any] = ["t": "paste", "rid": 3, "id": "t2", "image": "ref-a"]
        #expect(!problem(paste))
        #expect(problem(paste.merging(["image": "a b"]) { $1 }))
        #expect(problem(paste.merging(["bracketed": true]) { $1 }))
        // What the phone itself encodes passes.
        let sent: [DeviceMessage] = [
            .say(rid: 1, id: "s1", text: "", images: ["ref-a"]), .say(rid: 1, id: "s1", text: "Look", images: ["a", "b"]),
            .image(rid: 2, id: "s1", kind: .jpeg, data: "_9j_"), .paste(rid: 3, id: "t2", image: "ref-a"),
        ]
        for message in sent {
            let object = try #require(try JSONSerialization.jsonObject(with: message.encoded()) as? [String: Any])
            #expect(!problem(object), "\(object)")
        }
    }
}
