import AtelierCore
import UIKit
import UniformTypeIdentifiers

/// Where a paste's images come from: the system pasteboard, or in Debug with `-FakeClipboardImages <n>` that many
/// fixture images and no text, so UI tests never touch the real pasteboard (a simulator can share it with the Mac's).
/// Asking whether it holds images or text reads nothing, so no "Allow Paste" prompt; only a paste the person chose
/// (the edit menu, the keyboard's, the Paste key) reads it, and the system asks nothing for those.
@MainActor
enum ImageClipboard {
    /// Debug: the fixture images held in place of the system pasteboard's contents.
    nonisolated(unsafe) static var fixtures: Int?
    /// Debug: what the stand-in holds besides its images (unit tests: a link copied with a picture).
    nonisolated(unsafe) static var fixtureExtras: [NSItemProvider] = []

    static var hasImages: Bool {
        #if DEBUG
        if let fixtures { return fixtures > 0 }
        #endif
        return UIPasteboard.general.hasImages
    }

    static var hasStrings: Bool {
        #if DEBUG
        if fixtures != nil { return false }
        #endif
        return UIPasteboard.general.hasStrings
    }

    /// A paste takes images when there are some and no text: a copied screenshot or photo. Text wins otherwise (rich
    /// text with pictures in it pastes as its words, as before).
    static var pastesImages: Bool { hasImages && !hasStrings }

    /// Debug: the fixtures stand in for the pasteboard, which is then never asked anything.
    static var standsIn: Bool {
        #if DEBUG
        return fixtures != nil
        #else
        return false
        #endif
    }

    /// What a paste the person chose hands over.
    static func itemProviders() -> [NSItemProvider] {
        #if DEBUG
        if let fixtures { return FixtureImages.providers((0..<fixtures).map { $0 + 1 }) + fixtureExtras }
        #endif
        return UIPasteboard.general.itemProviders
    }
}

/// Debug: with `-FakePhotoPicks <n>`, the composer's "+" adds that many fixture images instead of opening the Photos
/// picker, which runs out of the app's process where a UI test can't pick.
enum PhotoPicks {
    nonisolated(unsafe) static var fixtures: Int?
}

/// Turns what a paste or the Photos picker hands over into images ready to send, the work off the main thread.
@MainActor
enum ImageIntake {
    /// The providers among `providers` that hold an image.
    static func images(in providers: [NSItemProvider]) -> [NSItemProvider] {
        providers.filter { provider in
            provider.registeredContentTypes.contains { $0.conforms(to: .image) }
                || provider.canLoadObject(ofClass: UIImage.self)
        }
    }

    /// A provider's image as encoded bytes: the first image type it offers as it is (a screenshot's PNG, a photo's
    /// HEIC or JPEG), else the image it hands over as an object, as PNG.
    static func data(_ provider: NSItemProvider) async -> Data? {
        if let type = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) }) {
            let data: Data? = await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(for: type) { data, _ in continuation.resume(returning: data) }
            }
            if let data { return data }
        }
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        let image: UIImage? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                continuation.resume(returning: object as? UIImage)
            }
        }
        return image?.pngData()
    }

    /// Bytes made ready to send (`ImagePreparation`), away from the main thread.
    static func prepare(_ data: Data) async throws -> OutgoingImage {
        try await Task.detached(priority: .userInitiated) { try ImagePreparation.prepare(data) }.value
    }
}
