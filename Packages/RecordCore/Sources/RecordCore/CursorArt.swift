import CoreGraphics

/// The pointers drawn on the video, as vectors, so they stay sharp at any size.
enum CursorArt {
    /// Height of the artwork in points at size 1, close to the system pointer.
    static let height: CGFloat = 26
    private static let canvas: CGFloat = 32

    /// The point that clicks, 0...1 from the top left of the image.
    static func hotspot(_ kind: CursorKind) -> CGPoint {
        switch kind {
        case .arrow: CGPoint(x: 6 / canvas, y: 4 / canvas)
        case .hand: CGPoint(x: 12 / canvas, y: 4 / canvas)
        case .text, .cross: CGPoint(x: 0.5, y: 0.5)
        }
    }

    static func make(_ kind: CursorKind, pixels: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let scale = CGFloat(pixels) / canvas
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        let ink = RGB(hex: 0x17151C).cgColor, paper = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

        func fill(_ path: CGPath, outline: CGFloat) {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1.2 * scale), blur: 2.4 * scale, color: CGColor(gray: 0, alpha: 0.35))
            context.setStrokeColor(paper)
            context.setLineWidth(outline * 2)
            context.addPath(path)
            context.strokePath()
            context.restoreGState()
            context.setFillColor(ink)
            context.addPath(path)
            context.fillPath()
        }

        switch kind {
        case .arrow:
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 6, y: 4))
            path.addLine(to: CGPoint(x: 6, y: 23.5))
            path.addLine(to: CGPoint(x: 11, y: 19.2))
            path.addLine(to: CGPoint(x: 14.3, y: 26.6))
            path.addLine(to: CGPoint(x: 18, y: 25))
            path.addLine(to: CGPoint(x: 14.8, y: 17.8))
            path.addLine(to: CGPoint(x: 21.2, y: 17.2))
            path.closeSubpath()
            fill(path, outline: 1.6)
        case .hand:
            // White with a dark outline, built from rounded fingers over a palm.
            var hand: CGPath = CGPath(roundedRect: CGRect(x: 8.6, y: 14, width: 14.6, height: 13.4), cornerWidth: 5, cornerHeight: 5, transform: nil)
            for finger in [CGRect(x: 10, y: 3.6, width: 4, height: 16), CGRect(x: 13.4, y: 10.6, width: 3.8, height: 10),
                           CGRect(x: 16.6, y: 11.4, width: 3.6, height: 10), CGRect(x: 19.6, y: 12.6, width: 3.6, height: 10)] {
                hand = hand.union(CGPath(roundedRect: finger, cornerWidth: finger.width / 2, cornerHeight: finger.width / 2, transform: nil))
            }
            var turn = CGAffineTransform(translationX: 8.4, y: 19.4).rotated(by: -0.7)
            let thumb = CGPath(roundedRect: CGRect(x: -2, y: -4.4, width: 4.2, height: 10), cornerWidth: 2.1, cornerHeight: 2.1, transform: &turn)
            hand = hand.union(thumb)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1.2 * scale), blur: 2.4 * scale, color: CGColor(gray: 0, alpha: 0.35))
            context.setStrokeColor(ink)
            context.setLineWidth(2.4)
            context.addPath(hand)
            context.strokePath()
            context.restoreGState()
            context.setFillColor(paper)
            context.addPath(hand)
            context.fillPath()
        case .text, .cross:
            let path = CGMutablePath()
            if kind == .text {
                path.move(to: CGPoint(x: 12.4, y: 5)); path.addQuadCurve(to: CGPoint(x: 16, y: 7.4), control: CGPoint(x: 16, y: 5))
                path.addQuadCurve(to: CGPoint(x: 19.6, y: 5), control: CGPoint(x: 16, y: 5))
                path.move(to: CGPoint(x: 16, y: 7)); path.addLine(to: CGPoint(x: 16, y: 25))
                path.move(to: CGPoint(x: 12.4, y: 27)); path.addQuadCurve(to: CGPoint(x: 16, y: 24.6), control: CGPoint(x: 16, y: 27))
                path.addQuadCurve(to: CGPoint(x: 19.6, y: 27), control: CGPoint(x: 16, y: 27))
            } else {
                path.move(to: CGPoint(x: 16, y: 5)); path.addLine(to: CGPoint(x: 16, y: 27))
                path.move(to: CGPoint(x: 5, y: 16)); path.addLine(to: CGPoint(x: 27, y: 16))
            }
            for (color, width) in [(paper, 4.2), (ink, 1.7)] {
                context.setStrokeColor(color)
                context.setLineWidth(width)
                context.addPath(path)
                context.strokePath()
            }
        }
        return context.makeImage()
    }
}
