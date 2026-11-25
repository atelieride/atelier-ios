import CoreGraphics
import Foundation

/// The brand mark's geometry on a 72-point grid, scaled to whatever rect the mark is drawn in.
public enum MarkGeometry {
    /// Plate opacities, back to front.
    public static let opacities: [Double] = [0.35, 0.6, 1]
    /// A plate's corner radius as a fraction of its side.
    public static let roundness: Double = 11.0 / 40.0

    /// The three stacked plates, back to front.
    public static func plates(in mark: CGRect) -> [CGRect] {
        let s = mark.width / 72
        return [(4.0, 22.0), (16.0, 16.0), (28.0, 10.0)].map { x, y in
            CGRect(x: mark.minX + x * s, y: mark.minY + y * s, width: 40 * s, height: 40 * s)
        }
    }

    /// The Λ stroke's three points (left foot, apex, right foot).
    public static func lambda(in mark: CGRect) -> [CGPoint] {
        let s = mark.width / 72
        return [(40.0, 40.0), (48.0, 20.0), (56.0, 40.0)].map { x, y in
            CGPoint(x: mark.minX + x * s, y: mark.minY + y * s)
        }
    }

    /// Where each plate lands: the three topmost surfaces, top to bottom, assigned back to front. With fewer
    /// surfaces than plates the back plates share the first one; with none there is nowhere to land.
    public static func targets(surfaces: [CGRect], plates: [CGRect]) -> [CGRect] {
        let sorted = surfaces.sorted { $0.minY < $1.minY }.prefix(plates.count)
        guard let first = sorted.first else { return [] }
        return Array(repeating: first, count: plates.count - sorted.count) + sorted
    }
}

/// The path a spark follows between two points: a quadratic curve that bows below its end.
public enum SparkArc {
    /// `steps` + 1 points from `from` to `to`; a step at least, so the ends are always there.
    public static func points(from: CGPoint, to: CGPoint, steps: Int = 12) -> [CGPoint] {
        let steps = max(steps, 1)
        let control = CGPoint(x: from.x - 12, y: to.y + 26)
        return (0...steps).map { i in
            let t = Double(i) / Double(steps), u = 1 - t
            return CGPoint(x: u * u * from.x + 2 * u * t * control.x + t * t * to.x,
                           y: u * u * from.y + 2 * u * t * control.y + t * t * to.y)
        }
    }
}

/// A horizontal extent.
public struct Span: Equatable, Sendable {
    public var x: Double
    public var width: Double
    public init(x: Double, width: Double) { self.x = x; self.width = width }
}

/// The selector pill's stretch: it grows to cover both segments, then settles on the new one.
public enum SelectorStretch {
    /// Fraction of the move at which the pill covers both segments.
    public static let midpoint: Double = 0.45

    public static func spans(from: Span, to: Span) -> [Span] {
        let left = min(from.x, to.x), right = max(from.x + from.width, to.x + to.width)
        return [from, Span(x: left, width: right - left), to]
    }
}
