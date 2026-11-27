import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How an image from the phone (a screenshot pasted, a photo picked) is made ready to send: its long side at most
/// 1568 px, as Claude's API scales larger ones down anyway; a PNG when one stays small (a crisp screenshot), else a
/// JPEG at 0.85, lower until it is at most 1.5 MiB; never past the 2 MiB the computer takes (protocol §6.2 `image`).
/// Pure ImageIO, so it runs off the main thread and in the unit tests.
public enum ImagePreparation {
    /// The longest side sent, in pixels.
    public static let longSide = 1568
    /// A PNG this small or smaller goes as it is: a screenshot stays crisp.
    public static let pngLimit = 600 * 1024
    /// What a JPEG aims for.
    public static let jpegLimit = 1536 * 1024
    /// The most the computer takes, decoded.
    public static let hostLimit = 2 * 1024 * 1024
    /// The most images one message carries.
    public static let perMessage = 5
    /// The long side of the thumbnail the phone shows, in pixels (56 pt at 3×, and some).
    public static let thumbnailSide = 192
    /// The JPEG qualities tried, in order, until one fits.
    static let qualities: [Double] = [0.85, 0.75, 0.65, 0.55, 0.45, 0.35, 0.25]

    public enum Failure: Error, Equatable, Sendable {
        /// Not an image ImageIO can read.
        case unreadable
        /// Still past the computer's limit at the lowest quality.
        case tooLarge
    }

    /// The size an image of `width` × `height` pixels goes at: its long side at most `longSide`, its ratio kept.
    public static func scaled(width: Int, height: Int) -> (width: Int, height: Int) {
        let long = max(width, height)
        guard long > longSide else { return (width, height) }
        let scale = Double(longSide) / Double(long)
        func side(_ value: Int) -> Int { max(1, Int((Double(value) * scale).rounded())) }
        return width >= height ? (longSide, side(height)) : (side(width), longSide)
    }

    /// An image's bytes in any format ImageIO reads (PNG, JPEG, HEIC…) made ready to send, upright.
    public static func prepare(_ data: Data) throws -> OutgoingImage {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let image = downscaled(source, to: longSide) else { throw Failure.unreadable }
        // A photo is never a crisp screenshot: trying PNG first would only cost time.
        let photo = (CGImageSourceGetType(source) as String?).flatMap(UTType.init)
            .map { $0.conforms(to: .jpeg) || $0.conforms(to: .heic) || $0.conforms(to: .heif) } ?? false
        let (kind, bytes) = try encode(image, tryPNG: !photo)
        let thumbnail = downscaled(source, to: thumbnailSide).flatMap { encoded(opaque($0), as: .jpeg, quality: 0.7) }
        return OutgoingImage(kind: kind, data: bytes, thumbnail: thumbnail ?? Data(), width: image.width,
                             height: image.height)
    }

    /// The image upright (its orientation applied), its long side at most `side` pixels; never larger than it is.
    private static func downscaled(_ source: CGImageSource, to side: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// PNG when it stays small, else the first JPEG quality that fits; the smallest JPEG while it is under the
    /// computer's limit.
    static func encode(_ image: CGImage, tryPNG: Bool = true) throws -> (ImageKind, Data) {
        if tryPNG, let png = encoded(image, as: .png), png.count <= pngLimit { return (.png, png) }
        let flat = opaque(image)
        var smallest: Data?
        for quality in qualities {
            guard let jpeg = encoded(flat, as: .jpeg, quality: quality) else { continue }
            smallest = jpeg
            if jpeg.count <= jpegLimit { return (.jpeg, jpeg) }
        }
        if let smallest, smallest.count <= hostLimit { return (.jpeg, smallest) }
        throw Failure.tooLarge
    }

    private static func encoded(_ image: CGImage, as type: UTType, quality: Double? = nil) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        var properties: [CFString: Any] = [:]
        if let quality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// JPEG has no transparency, and ImageIO would turn transparent pixels black: they are laid on white first.
    private static func opaque(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }
}
