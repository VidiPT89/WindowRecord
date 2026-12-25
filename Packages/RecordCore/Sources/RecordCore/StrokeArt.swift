import CoreGraphics
import Foundation

/// Draws pen strokes, arrows, rectangles and spotlights. The same code draws them live over the
/// screen and later on the video.
public enum StrokeArt {
    public struct Item {
        public var tool: DrawingTool
        public var color: RGB
        public var width: Double
        public var points: [CGPoint]
        public var opacity: Double

        public init(tool: DrawingTool, color: RGB, width: Double, points: [CGPoint], opacity: Double = 1) {
            self.tool = tool
            self.color = color
            self.width = width
            self.points = points
            self.opacity = opacity
        }
    }

    /// - Parameter bounds: what a spotlight darkens.
    public static func draw(_ items: [Item], in context: CGContext, bounds: CGRect) {
        let spotlights = items.filter { $0.tool == .spotlight && $0.points.count > 1 }
        if let strongest = spotlights.map(\.opacity).max() {
            // One veil with a hole for each spotlight.
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setFillColor(CGColor(gray: 0, alpha: 0.58 * strongest))
            context.fill(bounds)
            context.setBlendMode(.clear)
            for item in spotlights {
                let rect = box(item)
                context.addPath(CGPath(roundedRect: rect, cornerWidth: min(item.width * 3, rect.width / 2), cornerHeight: min(item.width * 3, rect.height / 2), transform: nil))
                context.fillPath()
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }

        for item in items where item.tool != .spotlight {
            guard let first = item.points.first, let last = item.points.last else { continue }
            context.saveGState()
            context.setAlpha(item.opacity)
            context.setStrokeColor(item.color.cgColor)
            context.setFillColor(item.color.cgColor)
            context.setLineWidth(item.width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            switch item.tool {
            case .pen:
                context.addPath(smoothPath(item.points))
                context.strokePath()
            case .rectangle:
                let rect = box(item), radius = min(item.width * 1.6, rect.width / 2, rect.height / 2)
                context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.strokePath()
            case .arrow:
                let length = hypot(last.x - first.x, last.y - first.y)
                guard length > 1 else { break }
                let direction = CGPoint(x: (last.x - first.x) / length, y: (last.y - first.y) / length)
                let head = min(item.width * 4.2, length)
                let neck = CGPoint(x: last.x - direction.x * head * 0.8, y: last.y - direction.y * head * 0.8)
                context.move(to: first)
                context.addLine(to: neck)
                context.strokePath()
                let side = head * 0.55
                let base = CGPoint(x: last.x - direction.x * head, y: last.y - direction.y * head)
                context.move(to: last)
                context.addLine(to: CGPoint(x: base.x - direction.y * side, y: base.y + direction.x * side))
                context.addLine(to: CGPoint(x: base.x + direction.y * side, y: base.y - direction.x * side))
                context.closePath()
                context.fillPath()
            case .spotlight:
                break
            }
            context.restoreGState()
        }
    }

    private static func box(_ item: Item) -> CGRect {
        guard let a = item.points.first, let b = item.points.last else { return .zero }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: max(1, abs(a.x - b.x)), height: max(1, abs(a.y - b.y)))
    }

    private static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            path.addLine(to: points.last ?? first)
            return path
        }
        for index in 1..<(points.count - 1) {
            let middle = CGPoint(x: (points[index].x + points[index + 1].x) / 2, y: (points[index].y + points[index + 1].y) / 2)
            path.addQuadCurve(to: middle, control: points[index])
        }
        path.addLine(to: points[points.count - 1])
        return path
    }
}
