import AtelierCore
import SwiftUI
import UIKit

/// The small pictures of the images on their way (the composer's, a prompt's while it is sent), decoded once each.
@MainActor
enum Thumbnails {
    private static let cache = NSCache<NSUUID, UIImage>()

    static func image(_ image: OutgoingImage) -> UIImage? {
        let key = image.id as NSUUID
        if let decoded = cache.object(forKey: key) { return decoded }
        guard let decoded = UIImage(data: image.thumbnail) else { return nil }
        cache.setObject(decoded, forKey: key)
        return decoded
    }
}

/// An image on its way as a rounded square: its thumbnail filling it, cut to the square.
struct ThumbnailTile: View {
    let image: OutgoingImage?
    let side: CGFloat
    var radius: CGFloat = Aurora.radius

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(Aurora.bg3)
            if let image, let picture = Thumbnails.image(image) {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .transition(.opacity)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Aurora.lineStrong, lineWidth: 1))
    }
}
