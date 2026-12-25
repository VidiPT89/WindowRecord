import AppKit
import SwiftUI

/// Four corners that frame something, more or less closed in on it. The shape that ties the app together.
struct FrameCorners: Shape {
    var arm: CGFloat = 0.2
    var radius: CGFloat = 10
    var spread: CGFloat = 0

    var animatableData: CGFloat {
        get { spread }
        set { spread = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: -spread, dy: -spread)
        let length = min(box.width, box.height) * arm, bend = min(radius, min(box.width, box.height) / 2)
        var path = Path()
        for (x, y, sx, sy) in [(box.minX, box.minY, 1.0, 1.0), (box.maxX, box.minY, -1.0, 1.0), (box.minX, box.maxY, 1.0, -1.0), (box.maxX, box.maxY, -1.0, -1.0)] {
            path.move(to: CGPoint(x: x, y: y + sy * (bend + length)))
            path.addLine(to: CGPoint(x: x, y: y + sy * bend))
            path.addQuadCurve(to: CGPoint(x: x + sx * bend, y: y), control: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + sx * (bend + length), y: y))
        }
        return path
    }
}

/// A ring that breathes. It runs in Core Animation, so it costs nothing while the app is idle.
struct BreathingRing: NSViewRepresentable {
    var isActive: Bool

    final class RingView: NSView {
        let ring = CAShapeLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(ring)
            ring.fillColor = nil
            ring.lineWidth = 2
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            ring.frame = bounds
            ring.path = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: bounds.height / 2 - 1, cornerHeight: bounds.height / 2 - 1, transform: nil)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func breathe(_ active: Bool) {
            ring.strokeColor = NSColor(Tokens.Palette.record).cgColor
            guard active != (ring.animation(forKey: "breathe") != nil) else { return }
            ring.removeAllAnimations()
            ring.opacity = active ? 1 : 0
            guard active else { return }
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 1
            scale.toValue = 1.07
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.55
            fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [scale, fade]
            group.duration = 2.6
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ring.add(group, forKey: "breathe")
        }
    }

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) { view.breathe(isActive) }
}
