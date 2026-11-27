#if DEBUG
import AtelierCore
import UIKit
import UniformTypeIdentifiers

/// Debug: images drawn in place of a screenshot copied or photos picked, for the UI tests and their screenshots.
/// Image 1 is a tall phone screenshot (it comes down to 1568 px), the others small landscape ones; each is a gradient
/// in one of Aurora's colours with its number on it, so a thumbnail shows which one it is.
@MainActor
enum FixtureImages {
    static func providers(_ numbers: [Int]) -> [NSItemProvider] {
        numbers.map { NSItemProvider(item: png($0) as NSData, typeIdentifier: UTType.png.identifier) }
    }

    static func png(_ number: Int) -> Data {
        let palette = EffectiveLook.aurora.palette
        let tints = [palette.violet, palette.pink, palette.working, palette.done, palette.waiting, palette.error]
        let tint = UIColor(tints[(number - 1) % tints.count])
        let size = number == 1 ? CGSize(width: 1206, height: 2622) : CGSize(width: 900, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [tint.cgColor, UIColor(palette.bg0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors,
                                         locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            // A few rows, as a screenshot of a list would have.
            UIColor.white.withAlphaComponent(0.18).setFill()
            let rows = Int(size.height / 220)
            for row in 0..<rows {
                let rect = CGRect(x: size.width * 0.08, y: 120 + CGFloat(row) * 220, width: size.width * 0.84, height: 150)
                UIBezierPath(roundedRect: rect, cornerRadius: 36).fill()
            }
            let text = "\(number)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: min(size.width, size.height) * 0.45, weight: .bold),
                .foregroundColor: UIColor.white,
            ]
            let measured = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (size.width - measured.width) / 2, y: (size.height - measured.height) / 2),
                      withAttributes: attributes)
        }
        return image.pngData() ?? Data()
    }
}
#endif
