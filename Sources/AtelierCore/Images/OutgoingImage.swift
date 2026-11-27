import Foundation

/// The two kinds of image a computer takes (protocol §6.2 `image`); the raw value is the message's `type`.
public enum ImageKind: String, Sendable, Hashable, Encodable {
    case png, jpeg

    /// The first bytes every file of this kind starts with.
    public var signature: [UInt8] {
        switch self {
        case .png: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        case .jpeg: [0xff, 0xd8, 0xff]
        }
    }
}

/// An image ready to hand to the computer: its bytes as they go (`ImagePreparation`), its size in pixels, and a small
/// JPEG the phone shows for it. Two values are the same image when they have the same id: comparing the bytes would
/// be slow, and views compare these often.
public struct OutgoingImage: Sendable, Identifiable, Hashable {
    public let id: UUID
    public let kind: ImageKind
    public let data: Data
    public let thumbnail: Data
    public let width: Int
    public let height: Int

    public init(id: UUID = UUID(), kind: ImageKind, data: Data, thumbnail: Data, width: Int, height: Int) {
        self.id = id
        self.kind = kind
        self.data = data
        self.thumbnail = thumbnail
        self.width = width
        self.height = height
    }

    /// The same image without its bytes, for what only shows it (a prompt on its way): its id and thumbnail.
    public var thumbnailOnly: OutgoingImage {
        OutgoingImage(id: id, kind: kind, data: Data(), thumbnail: thumbnail, width: width, height: height)
    }

    /// The bytes as the `image` message carries them: base64url without padding, as every binary value in the
    /// protocol.
    public var wireData: String { Base64URL.encode(data) }

    public static func == (a: OutgoingImage, b: OutgoingImage) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What an image that didn't reach the computer says to the person.
public enum ImageUpload {
    public static let needsNewerAtelier = "Images need a newer Atelier on the computer."
    public static let notReached = "The image didn't reach the computer. Try again."
    public static let noAnswer = "The computer didn't answer. Try again."
    public static let unreadable = "This image can't be read."
    public static let tooLarge = "This image is too large to send."

    public static func problem(_ error: any Error) -> String {
        switch error {
        case let error as RequestError where error.needsNewerHost:
            needsNewerAtelier
        case RequestError.host(_, let message) where !message.isEmpty:
            message
        case RequestError.timedOut:
            noAnswer
        case ImagePreparation.Failure.unreadable:
            unreadable
        case ImagePreparation.Failure.tooLarge:
            tooLarge
        default:
            notReached
        }
    }
}
