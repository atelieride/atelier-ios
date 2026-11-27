@testable import AtelierCore
import Foundation
import Testing
@testable import Atelier

/// The composer's images: how they come in (at most five), go with a send and come back; what Send and the problem
/// line make of them; how a prompt with images reads.
@Suite("The composer's images")
@MainActor
struct ComposerImagesTests {
    static let png = ImageTests.encoded(ImageTests.picture(width: 120, height: 80, noisy: false), .png)

    static func loaders(_ count: Int, data: Data? = png) -> [ComposerImages.Load] {
        (0..<count).map { _ in { data } }
    }

    @Test("images come in as thumbnails, made ready; at most five, the rest left out, saying so")
    func comeIn() async {
        let images = ComposerImages()
        images.add(Self.loaders(3))
        #expect(images.items.count == 3)
        #expect(images.preparing)
        #expect(await eventually { !images.preparing })
        #expect(images.items.allSatisfy { $0.image?.kind == .png })
        #expect(images.problem == nil)
        images.add(Self.loaders(4))
        #expect(images.items.count == 5)
        #expect(images.problem == "Up to 5 images in a message.")
        #expect(images.remaining == 0)
        #expect(await eventually { !images.preparing })
    }

    @Test("one that can't be read goes, saying so; the others stay")
    func unreadable() async {
        let images = ComposerImages()
        images.add(Self.loaders(1) + Self.loaders(1, data: Data("not an image".utf8)))
        #expect(await eventually { images.items.count == 1 && !images.preparing })
        #expect(images.problem == "This image can't be read.")
    }

    @Test("× takes one out; a send takes them all, and what didn't go comes back first")
    func takeAndGiveBack() async {
        let images = ComposerImages()
        images.add(Self.loaders(3))
        #expect(await eventually { !images.preparing })
        let second = images.items[1].id
        images.remove(second)
        #expect(images.items.count == 2 && !images.ids.contains(second))
        let sent = images.take()
        #expect(sent.count == 2)
        #expect(images.isEmpty)
        images.add(Self.loaders(1))
        #expect(await eventually { !images.preparing })
        let added = images.items[0].id
        images.giveBack(sent)
        #expect(images.items.count == 3)
        #expect(images.ids.last == added)
        #expect(images.items.prefix(2).map(\.image) == sent.map { Optional($0) })
    }

    @Test("Send goes with images alone, once they are ready; an answer takes words only")
    func canSend() {
        #expect(Composer.canSend("", answering: false, enabled: true, images: 1))
        #expect(!Composer.canSend("", answering: false, enabled: true, images: 1, preparing: true))
        #expect(!Composer.canSend("Look", answering: false, enabled: true, images: 1, preparing: true))
        #expect(!Composer.canSend("", answering: false, enabled: false, images: 1))
        #expect(!Composer.canSend("", answering: true, enabled: true, images: 1))
        #expect(Composer.canSend("Yes", answering: true, enabled: true, images: 0))
    }

    @Test("a refusal shows while the composer holds what it gave back, the images too; else why an image didn't come")
    func problemLine() {
        let one = UUID(), two = UUID()
        let refusal = Composer.Refusal(message: "Images need a newer Atelier on the computer.", text: "Look",
                                       images: [one])
        #expect(Composer.problem(text: "Look", answering: false, refusal: refusal, images: [one])
                == "Images need a newer Atelier on the computer.")
        #expect(Composer.problem(text: "Look", answering: false, refusal: refusal, images: []) == nil)
        #expect(Composer.problem(text: "Look", answering: false, refusal: nil, images: [one, two],
                                 imagesProblem: "Up to 5 images in a message.") == "Up to 5 images in a message.")
        // An answer has no images to speak of.
        #expect(Composer.problem(text: "Yes", answering: true, refusal: nil, imagesProblem: "x") == nil)
        let answered = Composer.Refusal(message: "The request changed.", text: "Yes")
        #expect(Composer.problem(text: "Yes", answering: true, refusal: answered, images: [one]) == "The request changed.")
    }

    @Test("images that didn't reach the computer come back with why")
    func outcomes() {
        #expect(Composer.outcome(SayError.imagesNotSent("Images need a newer Atelier on the computer."), answering: false)
                == .giveBack(problem: "Images need a newer Atelier on the computer."))
        #expect(Composer.outcome(SayError.tooManyImages, answering: false)
                == .giveBack(problem: "Up to 5 images in a message."))
    }

    @Test("a prompt with images reads them first: counted on its way, by Claude Code's numbers once in")
    func labels() {
        let image = OutgoingImage(kind: .png, data: Data(), thumbnail: Data(), width: 1, height: 1)
        var prompt = PendingPrompt(text: "What color?", images: [image, image], isCommand: false, after: 4)
        #expect(pendingLabel(prompt) == "You: 2 images, What color?, sending")
        prompt.state = .sent
        #expect(pendingLabel(prompt) == "You: 2 images, What color?, sent")
        let alone = PendingPrompt(text: "", images: [image], isCommand: false, after: 4)
        #expect(pendingLabel(alone) == "You: 1 image, sending")
        #expect(entryLabel(Entry(n: 5, .prompt("[Image #1] [Image #2] What color?")))
                == "You: Image 1, Image 2, What color?")
        #expect(entryLabel(Entry(n: 6, .prompt("[Image #3]"))) == "You: Image 3")
    }
}

/// The live terminal's pastes of images, through the screen's controller.
@Suite("The terminal's image pastes")
@MainActor
struct TerminalPasteTests {
    @Test("a paste while another is on its way goes after it, not dropped; past five, the pill says so")
    func pastesQueue() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t2")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        try #require(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        link.host(.ok(rid: rid))
        try #require(await eventually { stream.phase == .live })
        func images() -> [Int] { link.sent.compactMap { if case .image(let rid, _, _, _) = $0 { rid } else { nil } } }
        func pastes() -> [Int] { link.sent.compactMap { if case .paste(let rid, _, _) = $0 { rid } else { nil } } }
        /// Answers the computer's part of `count` more pastes.
        func answer(_ count: Int) async throws {
            let done = pastes().count
            for index in done..<(done + count) {
                try #require(await eventually(timeout: .seconds(10)) { images().count == index + 1 },
                             "image \(index + 1) never went: \(String(describing: controller.imagePaste))")
                link.host(.ok(rid: images()[index], image: "ref-\(index)"))
                try #require(await eventually { pastes().count == index + 1 })
                link.host(.ok(rid: pastes()[index]))
            }
        }
        let controller = TerminalController()
        controller.pasteImages(FixtureImages.providers([2]), into: stream)
        controller.pasteImages(FixtureImages.providers([3]), into: stream)
        #expect(controller.imagePaste == .sending)
        try await answer(2)
        #expect(await eventually { controller.imagePaste == nil })
        controller.pasteImages(FixtureImages.providers(Array(2...7)), into: stream)
        try await answer(5)
        #expect(await eventually { controller.imagePaste == .notice(TerminalController.fiveAtATime) })
        try await Task.sleep(for: .milliseconds(200))
        #expect(images().count == 7)
    }
}

extension TerminalPasteTests {
    @Test("keys typed while several images are pasted wait for the last one's path")
    func keysWaitForTheWholePaste() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t2")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        try #require(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        link.host(.ok(rid: rid))
        try #require(await eventually { stream.phase == .live })
        func images() -> [Int] { link.sent.compactMap { if case .image(let rid, _, _, _) = $0 { rid } else { nil } } }
        func pastes() -> [Int] { link.sent.compactMap { if case .paste(let rid, _, _) = $0 { rid } else { nil } } }
        let controller = TerminalController()
        controller.pasteImages(FixtureImages.providers([2, 3, 4]), into: stream)
        try #require(await eventually(timeout: .seconds(10)) { images().count == 1 })
        stream.send("compare these\r")
        for index in 0..<3 {
            try #require(await eventually(timeout: .seconds(10)) { images().count == index + 1 })
            link.host(.ok(rid: images()[index], image: "ref-\(index)"))
            try #require(await eventually { pastes().count == index + 1 })
            link.host(.ok(rid: pastes()[index]))
        }
        try #require(await eventually { link.sent.contains { if case .input = $0 { true } else { false } } })
        let lastPaste = try #require(link.sent.lastIndex { if case .paste = $0 { true } else { false } })
        let input = try #require(link.sent.firstIndex { if case .input = $0 { true } else { false } })
        #expect(input > lastPaste, "typed before the last image's path")
    }

    @Test("the terminal's Paste of a clipboard with images and a link sends the images alone")
    func pasteTakesTheImagesAlone() {
        ImageClipboard.fixtures = 2
        ImageClipboard.fixtureExtras = [NSItemProvider(object: URL(string: "https://example.org/shot")! as NSURL)]
        defer {
            ImageClipboard.fixtures = nil
            ImageClipboard.fixtureExtras = []
        }
        let view = AtelierTerminalView()
        var handed: [NSItemProvider] = []
        view.onPasteImages = { handed = $0 }
        view.paste(nil)
        #expect(handed.count == 2)
    }
}

extension ComposerImagesTests {
    @Test("images given back past five: the last ones go, saying so")
    func giveBackPastFive() async {
        let images = ComposerImages()
        images.add(Self.loaders(4))
        #expect(await eventually { !images.preparing })
        let sent = images.take()
        images.add(Self.loaders(3))
        #expect(await eventually { !images.preparing })
        images.giveBack(sent)
        #expect(images.items.count == 5)
        #expect(images.problem == "Up to 5 images in a message.")
    }
}
