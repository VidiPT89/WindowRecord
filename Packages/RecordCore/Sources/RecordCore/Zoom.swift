import CoreGraphics
import Foundation

public struct ZoomBlock: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var scale: Double
    /// Where it looks, 0...1 from the top left of the content.
    public var focus: CGPoint
    /// Keeps the pointer in view. Off, it stays on `focus`.
    public var followsPointer: Bool
    /// Placed or changed by hand, so generating zooms again leaves it alone.
    public var isManual: Bool

    public init(start: Double, end: Double, scale: Double, focus: CGPoint, followsPointer: Bool = true, isManual: Bool = false) {
        self.start = start
        self.end = end
        self.scale = scale
        self.focus = focus
        self.followsPointer = followsPointer
        self.isManual = isManual
    }
}

public enum ZoomDefaults {
    public static let groupTime = 3.0
    public static let groupDistance = 0.25
    public static let scale = 1.8
    public static let scaleRange = 1.2...4.0
    public static let anticipation = 0.4
    public static let minimumHold = 1.5
    public static let mergeGap = 1.0
    public static let transition = 0.7
    /// Shortest block that still has room to go in and out.
    public static let minimumLength = 1.0
    /// Share of the visible picture where the pointer moves without dragging the view along.
    static let comfort = 0.5
    static let followTime = 0.38
}

public enum AutoZoom {
    /// Groups clicks that are close in time and place, and gives each group a zoom.
    public static func blocks(clicks: [TimedPoint], duration: Double, scale: Double = ZoomDefaults.scale,
                              keeping manual: [ZoomBlock] = []) -> [ZoomBlock] {
        guard duration >= ZoomDefaults.minimumLength else { return manual }
        var groups: [[TimedPoint]] = []
        for click in clicks.sorted(by: { $0.t < $1.t }) where click.t >= 0 && click.t <= duration && unit.contains(click.p) {
            if let last = groups.last?.last, click.t - last.t <= ZoomDefaults.groupTime,
               hypot(click.p.x - last.p.x, click.p.y - last.p.y) <= ZoomDefaults.groupDistance {
                groups[groups.count - 1].append(click)
            } else {
                groups.append([click])
            }
        }

        var blocks: [ZoomBlock] = []
        for group in groups {
            let start = max(0, group[0].t - ZoomDefaults.anticipation)
            var end = group[group.count - 1].t + ZoomDefaults.minimumHold + ZoomDefaults.transition
            end = min(duration, max(end, start + ZoomDefaults.minimumLength))
            guard end - start >= ZoomDefaults.minimumLength else { continue }
            // The view opens on the first click and then follows the pointer to the others.
            if let last = blocks.last, start - last.end < ZoomDefaults.mergeGap {
                blocks[blocks.count - 1].end = max(last.end, end)
            } else {
                blocks.append(ZoomBlock(start: start, end: end, scale: scale, focus: group[0].p))
            }
        }
        let free = blocks.filter { block in !manual.contains { $0.start < block.end && $0.end > block.start } }
        return (free + manual).sorted { $0.start < $1.start }
    }

    private static let unit = CGRect(x: -0.001, y: -0.001, width: 1.002, height: 1.002)
}

/// What part of the content is visible at each moment, worked out for the whole recording at once.
public struct ViewportPath: Sendable {
    static let rate = 60.0
    private let base: CGSize
    private let area: CGRect
    private let blocks: [ZoomBlock]
    private let focuses: [CGPoint]

    /// - Parameters:
    ///   - base: the visible part without any zoom, 0...1 of the area.
    ///   - area: the part of the content that is used. Everything here is worked out inside it.
    init(blocks: [ZoomBlock], base: CGSize, area: CGRect = CanvasSettings.whole, duration: Double, pointer: PointerPath?) {
        let blocks = blocks.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        self.base = base
        self.area = area
        func inside(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - area.minX) / area.width, y: (point.y - area.minY) / area.height) }
        self.blocks = blocks

        let framesPointer = base.width < 0.999 || base.height < 0.999
        guard duration > 0, framesPointer || !blocks.isEmpty else {
            focuses = [CGPoint(x: 0.5, y: 0.5)]
            return
        }
        let count = Int(duration * Self.rate) + 2
        var path = [CGPoint]()
        path.reserveCapacity(count)
        var focus = framesPointer ? (pointer.map { inside($0.position(at: 0)) } ?? CGPoint(x: 0.5, y: 0.5)) : CGPoint(x: 0.5, y: 0.5)
        var target = focus
        var velocity = CGPoint.zero
        var current: UUID?
        var index = 0
        let omega = 2 / ZoomDefaults.followTime, dt = 1 / Self.rate

        for step in 0..<count {
            let time = Double(step) * dt
            while index < blocks.count, blocks[index].end <= time { index += 1 }
            let block = index < blocks.count && blocks[index].start <= time ? blocks[index] : nil
            let scale = Self.scale(at: time, in: blocks, near: index)
            let half = CGPoint(x: base.width / scale / 2, y: base.height / scale / 2)

            if let block, block.id != current {
                target = inside(block.focus)
                // From the full picture the view opens straight at its focus. Otherwise it travels there.
                let connected = index > 0 && block.start - blocks[index - 1].end < Self.joinGap
                if !framesPointer, !connected { focus = target; velocity = .zero }
            }
            current = block?.id
            if block?.followsPointer ?? framesPointer, let position = pointer.map({ inside($0.position(at: time)) }) {
                let reach = CGPoint(x: half.x * ZoomDefaults.comfort, y: half.y * ZoomDefaults.comfort)
                target.x = clamp(target.x, position.x - reach.x, position.x + reach.x)
                target.y = clamp(target.y, position.y - reach.y, position.y + reach.y)
            } else if let block {
                target = inside(block.focus)
            }
            target = Self.keepInside(target, half: half)
            // A critically damped spring: it arrives without overshooting.
            let decay = exp(-omega * dt)
            func advance(_ value: inout CGFloat, _ speed: inout CGFloat, to goal: CGFloat) {
                let offset = value - goal, change = (speed + omega * offset) * dt
                speed = (speed - omega * change) * decay
                value = goal + (offset + change) * decay
            }
            advance(&focus.x, &velocity.x, to: target.x)
            advance(&focus.y, &velocity.y, to: target.y)
            path.append(focus)
        }
        focuses = path
    }

    private static let joinGap = 0.02

    private static func keepInside(_ point: CGPoint, half: CGPoint) -> CGPoint {
        CGPoint(x: half.x >= 0.5 ? 0.5 : clamp(point.x, half.x, 1 - half.x),
                y: half.y >= 0.5 ? 0.5 : clamp(point.y, half.y, 1 - half.y))
    }

    public func scale(at time: Double) -> Double {
        let index = blocks.firstIndex { $0.end > time } ?? blocks.count
        return Self.scale(at: time, in: blocks, near: index)
    }

    private static func scale(at time: Double, in blocks: [ZoomBlock], near index: Int) -> Double {
        guard index < blocks.count, blocks[index].start <= time else { return 1 }
        let block = blocks[index]
        let ramp = min(ZoomDefaults.transition, (block.end - block.start) / 2)
        let previous = index > 0 && block.start - blocks[index - 1].end < joinGap ? blocks[index - 1].scale : 1
        let joinsNext = index + 1 < blocks.count && blocks[index + 1].start - block.end < joinGap
        // Going in and coming out never overlap: each takes at most half of the block.
        if time < block.start + ramp { return lerp(previous, block.scale, smoothstep((time - block.start) / ramp)) }
        return joinsNext ? block.scale : lerp(1, block.scale, smoothstep((block.end - time) / ramp))
    }

    /// The visible part of the content, always within its limits.
    public func viewport(at time: Double) -> CGRect {
        let position = max(0, time * Self.rate)
        let index = min(Int(position), focuses.count - 1)
        let next = min(index + 1, focuses.count - 1)
        let focus = lerp(focuses[index], focuses[next], min(1, position - Double(index)))
        let zoom = scale(at: time)
        let half = CGPoint(x: base.width / zoom / 2, y: base.height / zoom / 2)
        let center = Self.keepInside(focus, half: half)
        return CGRect(x: area.minX + (center.x - half.x) * area.width, y: area.minY + (center.y - half.y) * area.height,
                      width: half.x * 2 * area.width, height: half.y * 2 * area.height)
    }
}
