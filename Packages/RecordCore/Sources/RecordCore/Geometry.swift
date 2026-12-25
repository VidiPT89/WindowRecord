import CoreGraphics
import Foundation

/// Conversions between the three coordinate systems involved in a recording.
///
/// AppKit counts from the bottom left of the main display, ScreenCaptureKit and Core Graphics events
/// from its top left. Everything stored in a recording is normalised to the recorded content,
/// 0...1 from the top left, so it does not depend on where the content was on screen.
public enum ScreenCoordinates {
    /// The same formula works in both directions.
    public static func flip(_ point: CGPoint, mainDisplayHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: mainDisplayHeight - point.y)
    }

    public static func flip(_ rect: CGRect, mainDisplayHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainDisplayHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Video encoders need even dimensions.
    public static func pixelSize(points: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: even(points.width * scale), height: even(points.height * scale))
    }

    public static func even(_ value: CGFloat) -> CGFloat {
        max(2, (value / 2).rounded() * 2)
    }
}

/// Where the recorded content is on screen, and where it lands in the video frame.
public struct CaptureGeometry: Codable, Equatable, Sendable {
    /// Global screen points, from the top left of the main display.
    public var screenRect: CGRect
    /// The part of the frame the content fills, 0...1. Not the whole frame after a window changes shape.
    public var frameRect: CGRect

    public init(screenRect: CGRect, frameRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) {
        self.screenRect = screenRect
        self.frameRect = frameRect
    }

    public func normalize(_ global: CGPoint) -> CGPoint {
        guard screenRect.width > 0, screenRect.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let x = (global.x - screenRect.minX) / screenRect.width
        let y = (global.y - screenRect.minY) / screenRect.height
        return CGPoint(x: frameRect.minX + x * frameRect.width, y: frameRect.minY + y * frameRect.height)
    }

    /// How content of `size` sits in a frame of `frame`, scaled to fit from the top left corner.
    public static func fitted(content size: CGSize, in frame: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, frame.width > 0, frame.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let scale = min(frame.width / size.width, frame.height / size.height)
        return CGRect(x: 0, y: 0, width: size.width * scale / frame.width, height: size.height * scale / frame.height)
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    /// The largest rectangle with `aspect` that fits inside, centred.
    func fitting(aspect: CGFloat) -> CGRect {
        let size = width / max(height, 0.0001) > aspect
            ? CGSize(width: height * aspect, height: height)
            : CGSize(width: width, height: width / aspect)
        return CGRect(x: midX - size.width / 2, y: midY - size.height / 2, width: size.width, height: size.height)
    }
}

func clamp<T: Comparable>(_ value: T, _ low: T, _ high: T) -> T { min(max(value, low), high) }

func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

func lerp(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
    CGPoint(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t))
}

/// Eases both ends without overshooting.
func smoothstep(_ t: Double) -> Double {
    let x = clamp(t, 0, 1)
    return x * x * x * (x * (x * 6 - 15) + 10)
}
