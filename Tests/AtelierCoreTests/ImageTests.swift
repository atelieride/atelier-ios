import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AtelierCore

@Suite("Images from the phone: messages, preparation, pacing, markers (protocol §6.2, §6.4, §6.6)")
struct ImageTests {
    static func object(_ message: DeviceMessage) throws -> NSDictionary { try MessageCodingTests.object(message) }

    // MARK: Messages

    @Test("image, paste and say with images encode exactly as §6.2")
    func deviceMessages() throws {
        #expect(try Self.object(.image(rid: 7, id: "s1", kind: .png, data: "iVBORw"))
                == ["t": "image", "rid": 7, "id": "s1", "type": "png", "data": "iVBORw"] as NSDictionary)
        #expect(try Self.object(.image(rid: 8, id: "s1", kind: .jpeg, data: "_9j_"))
                == ["t": "image", "rid": 8, "id": "s1", "type": "jpeg", "data": "_9j_"] as NSDictionary)
        #expect(try Self.object(.paste(rid: 9, id: "t2", image: "img-1"))
                == ["t": "paste", "rid": 9, "id": "t2", "image": "img-1"] as NSDictionary)
        #expect(try Self.object(.say(rid: 2, id: "s1", text: "What color?", images: ["a", "b"]))
                == ["t": "say", "rid": 2, "id": "s1", "text": "What color?", "images": ["a", "b"]] as NSDictionary)
        // Without images the field is left out, as an older Atelier knows `say`.
        #expect(try Self.object(.say(rid: 2, id: "s1", text: "hi"))
                == ["t": "say", "rid": 2, "id": "s1", "text": "hi"] as NSDictionary)
        // The type names the message in logs, never its bytes.
        #expect(DeviceMessage.image(rid: 1, id: "s1", kind: .png, data: "x").type == "image")
        #expect(DeviceMessage.paste(rid: 1, id: "s1", image: "x").type == "paste")
    }

    @Test("ok names the image the computer keeps; an ok without one is a plain ok")
    func okWithAnImage() throws {
        #expect(try MessageCodingTests.decode(#"{"t":"ok","rid":4,"image":"img-12"}"#) == .ok(rid: 4, image: "img-12"))
        #expect(try MessageCodingTests.decode(#"{"t":"ok","rid":4}"#) == .ok(rid: 4))
    }

    @Test("image bytes go as base64url without padding, as every binary value in the protocol")
    func imageDataEncoding() {
        let image = OutgoingImage(kind: .png, data: Data([0xfb, 0xff, 0xfe, 0x01]), thumbnail: Data(), width: 1, height: 1)
        #expect(image.wireData == "-__-AQ")
    }

    // MARK: Claude Code's image markers

    @Test("a prompt's [Image #N] markers, where Claude Code wrote them")
    func markers() {
        #expect(PromptText.parts("[Image #1] What color is it?") == [.image(1), .text(" What color is it?")])
        #expect(PromptText.parts("Compare [Image #2] and [Image #10]")
                == [.text("Compare "), .image(2), .text(" and "), .image(10)])
        // Not quite a marker: text as it is.
        #expect(PromptText.parts("[Image #] and [Image #x] and [image #1]")
                == [.text("[Image #] and [Image #x] and [image #1]")])
        #expect(PromptText.parts("plain") == [.text("plain")])
        let leading = PromptText.leadingImages("[Image #3] [Image #4]  Which is darker?")
        #expect(leading.images == [3, 4])
        #expect(leading.rest == "Which is darker?")
        #expect(PromptText.leadingImages("[Image #1]").rest == "")
        #expect(PromptText.leadingImages("No images [Image #1]").images == [])
    }

    @Test("VoiceOver hears an image marker as words")
    func spokenMarkers() {
        #expect(PromptText.spoken("[Image #1] [Image #2] What color?") == "Image 1, Image 2, What color?")
        #expect(PromptText.spoken("[Image #5]") == "Image 5")
        #expect(PromptText.spoken("Compare [Image #2] with this") == "Compare Image 2 with this")
        #expect(PromptText.spoken("No images") == "No images")
    }

    @Test("a prompt's words for matching leave its markers out and count them")
    func wordsWithoutMarkers() {
        let matched = PromptText.withoutImages("[Image #7]\n[Image #8]  What  color?")
        #expect(matched.words == "What color?")
        #expect(matched.images == 2)
        #expect(PromptText.withoutImages("[Image #1]") == ("", 1))
        #expect(PromptText.withoutImages("Run the tests") == ("Run the tests", 0))
    }

    // MARK: Pacing

    @Test("the first image goes at once, and images within the budget follow at once")
    func pacingWithinTheBudget() {
        var pacer = UploadPacer()
        #expect(pacer.reserve(1_000_000, now: 0) == 0)
        #expect(pacer.reserve(1_000_000, now: 100) == 0)
        #expect(pacer.reserve(1_000_000, now: 200) == 0)
    }

    @Test("an image that would pass the budget waits until the window has room for it")
    func pacingWaits() {
        var pacer = UploadPacer()
        let mib = 1024 * 1024
        #expect(pacer.reserve(2 * mib, now: 0) == 0)
        // 4 MiB in 10 s would pass 3 MiB: it waits for the first to leave the window.
        #expect(pacer.reserve(2 * mib, now: 1_000) == 9_000)
        // Booked at 10 s: the next small one fits beside it then, not before.
        #expect(pacer.reserve(512 * 1024, now: 2_000) == 8_000)
        // Long after, the window is empty again.
        #expect(pacer.reserve(2 * mib, now: 60_000) == 0)
    }

    @Test("an image larger than the whole budget goes once the window is empty")
    func pacingAnOversizedImage() {
        var pacer = UploadPacer(window: 10_000, budget: 100)
        #expect(pacer.reserve(60, now: 0) == 0)
        #expect(pacer.reserve(150, now: 1_000) == 9_000)
    }

    @Test("the budget keeps clear of the relay's 4 MiB per 10 s, and a largest image fits it alone")
    func pacingBudget() {
        #expect(UploadPacer.defaultBudget == 3 * 1024 * 1024)
        #expect(UploadPacer.defaultWindow == 10_000)
        // The base64url of the host's largest image, with room for the message around it.
        #expect((ImagePreparation.hostLimit + 2) / 3 * 4 < UploadPacer.defaultBudget)
    }

    // MARK: Preparation

    /// A test image: smooth (a gradient, which PNG keeps small) or noisy (which only JPEG keeps small).
    static func picture(width: Int, height: Int, noisy: Bool, alpha: Bool = false) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: info)!
        let pixels = context.data!.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
        var seed: UInt32 = 2463534242
        for y in 0..<height {
            for x in 0..<width {
                let i = y * context.bytesPerRow + x * 4
                if noisy {
                    seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
                    pixels[i] = UInt8(truncatingIfNeeded: seed)
                    pixels[i + 1] = UInt8(truncatingIfNeeded: seed >> 8)
                    pixels[i + 2] = UInt8(truncatingIfNeeded: seed >> 16)
                } else {
                    pixels[i] = UInt8(x * 255 / max(width - 1, 1))
                    pixels[i + 1] = UInt8(y * 255 / max(height - 1, 1))
                    pixels[i + 2] = 180
                }
                pixels[i + 3] = 255
            }
        }
        return context.makeImage()!
    }

    static func encoded(_ image: CGImage, _ type: UTType) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func size(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return (image.width, image.height)
    }

    @Test("the long side comes down to 1568 px, the ratio kept; smaller images keep their size")
    func scaledSizes() {
        #expect(ImagePreparation.scaled(width: 3000, height: 2000) == (1568, 1045))
        #expect(ImagePreparation.scaled(width: 1179, height: 2556) == (723, 1568))
        #expect(ImagePreparation.scaled(width: 1568, height: 1568) == (1568, 1568))
        #expect(ImagePreparation.scaled(width: 400, height: 300) == (400, 300))
        #expect(ImagePreparation.scaled(width: 5000, height: 1) == (1568, 1))
    }

    @Test("a small crisp screenshot stays a PNG, at its own size")
    func smallScreenshotStaysPNG() throws {
        let png = Self.encoded(Self.picture(width: 600, height: 400, noisy: false), .png)
        let prepared = try ImagePreparation.prepare(png)
        #expect(prepared.kind == .png)
        #expect(prepared.data.count <= ImagePreparation.pngLimit)
        #expect(prepared.data.starts(with: [0x89, 0x50, 0x4e, 0x47]))
        #expect(Self.size(of: prepared.data)! == (600, 400))
        #expect((prepared.width, prepared.height) == (600, 400))
    }

    @Test("a large photo becomes a JPEG of at most 1.5 MiB, its long side 1568 px")
    func largePhotoBecomesJPEG() throws {
        let photo = Self.encoded(Self.picture(width: 2400, height: 1800, noisy: true), .png)
        let prepared = try ImagePreparation.prepare(photo)
        #expect(prepared.kind == .jpeg)
        #expect(prepared.data.starts(with: [0xff, 0xd8, 0xff]))
        #expect(prepared.data.count <= ImagePreparation.jpegLimit)
        #expect(Self.size(of: prepared.data)! == (1568, 1176))
    }

    @Test("a transparent image sent as JPEG is laid on white, not black")
    func transparentBecomesWhite() throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 1600, height: 1600, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Noise in one corner makes it too heavy for PNG; the rest is transparent.
        context.draw(Self.picture(width: 1200, height: 1200, noisy: true), in: CGRect(x: 400, y: 0, width: 1200, height: 1200))
        let prepared = try ImagePreparation.prepare(Self.encoded(context.makeImage()!, .png))
        #expect(prepared.kind == .jpeg)
        let source = try #require(CGImageSourceCreateWithData(prepared.data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let probe = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        // The top-left pixel, transparent in the original (Core Graphics draws from the bottom-left).
        probe.draw(image, in: CGRect(x: 0, y: -CGFloat(image.height - 1), width: CGFloat(image.width),
                                     height: CGFloat(image.height)))
        let pixel = probe.data!.bindMemory(to: UInt8.self, capacity: 4)
        #expect(pixel[0] > 240 && pixel[1] > 240 && pixel[2] > 240, "\(pixel[0]) \(pixel[1]) \(pixel[2])")
    }

    @Test("every prepared image has a small thumbnail")
    func thumbnails() throws {
        let prepared = try ImagePreparation.prepare(Self.encoded(Self.picture(width: 1200, height: 900, noisy: false), .png))
        let size = try #require(Self.size(of: prepared.thumbnail))
        #expect(max(size.width, size.height) == ImagePreparation.thumbnailSide)
        #expect(prepared.thumbnail.count < 64 * 1024)
    }

    @Test("data that isn't an image can't be prepared")
    func unreadable() {
        #expect(throws: ImagePreparation.Failure.unreadable) { try ImagePreparation.prepare(Data("not an image".utf8)) }
        #expect(throws: ImagePreparation.Failure.unreadable) { try ImagePreparation.prepare(Data()) }
    }

    @Test("at most five images in a message, never more than the host's 2 MiB each")
    func limits() {
        #expect(ImagePreparation.perMessage == 5)
        #expect(ImagePreparation.hostLimit == 2 * 1024 * 1024)
        #expect(ImagePreparation.jpegLimit == 1536 * 1024)
        #expect(ImagePreparation.pngLimit == 600 * 1024)
        #expect(ImagePreparation.longSide == 1568)
    }

    // MARK: Words

    @Test("what an image that didn't go says")
    func problems() {
        #expect(ImageUpload.problem(RequestError.host(code: .invalid, message: "This message is not one Atelier understands."))
                == "Images need a newer Atelier on the computer.")
        #expect(ImageUpload.problem(RequestError.host(code: .busy, message: "Too many images at once; try again in a minute."))
                == "Too many images at once; try again in a minute.")
        #expect(ImageUpload.problem(RequestError.timedOut) == "The computer didn't answer. Try again.")
        #expect(ImageUpload.problem(RequestError.connectionLost) == "The image didn't reach the computer. Try again.")
        #expect(ImageUpload.problem(RequestError.notConnected) == "The image didn't reach the computer. Try again.")
        #expect(ImageUpload.problem(ImagePreparation.Failure.unreadable) == "This image can't be read.")
        #expect(ImageUpload.problem(ImagePreparation.Failure.tooLarge) == "This image is too large to send.")
    }
}
