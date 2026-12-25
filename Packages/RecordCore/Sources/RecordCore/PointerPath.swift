import CoreGraphics
import Foundation

/// The smoothed route of the pointer, worked out for the whole recording at once so that any moment
/// gives the same answer no matter how it is reached.
///
/// A critically damped spring runs forwards and then backwards, which cancels its delay. What is left
/// of the difference at each click is then taken away, so the pointer is exactly on the clicked point.
public final class PointerPath: Sendable {
    static let rate = 120.0
    /// How far around a click its correction reaches.
    static let correctionTime = 0.35

    private let samples: [CGPoint]
    private let corrections: [(t: Double, offset: CGPoint)]
    private let raw: [TimedPoint]

    public init?(events: EventTrack, duration: Double, smoothing: Double) {
        guard !events.moves.isEmpty, duration > 0 else { return nil }
        raw = events.moves
        let count = Int(duration * Self.rate) + 2
        var path = [CGPoint]()
        path.reserveCapacity(count)
        var index = 0
        for step in 0..<count {
            path.append(Self.position(in: raw, at: Double(step) / Self.rate, from: &index))
        }
        let time = clamp(smoothing, 0, 1) * 0.16
        if time > 0.001 {
            Self.smooth(&path, time: time)
            path.reverse()
            Self.smooth(&path, time: time)
            path.reverse()
        }
        samples = path
        corrections = events.clicks.map { click in
            let smooth = Self.sample(path, at: click.t)
            return (click.t, CGPoint(x: click.p.x - smooth.x, y: click.p.y - smooth.y))
        }
    }

    public func position(at time: Double) -> CGPoint {
        let base = Self.sample(samples, at: time)
        let offset = correction(at: time)
        return CGPoint(x: base.x + offset.x, y: base.y + offset.y)
    }

    /// Seconds since the pointer last moved.
    public func idleTime(at time: Double) -> Double {
        let index = Self.lastIndex(in: raw, at: time)
        return max(0, time - raw[index].t)
    }

    private func correction(at time: Double) -> CGPoint {
        guard !corrections.isEmpty else { return .zero }
        var low = 0, high = corrections.count
        while low < high {
            let middle = (low + high) / 2
            if corrections[middle].t <= time { low = middle + 1 } else { high = middle }
        }
        let before = low > 0 ? corrections[low - 1] : nil
        let after = low < corrections.count ? corrections[low] : nil
        let reach = Self.correctionTime
        if let before, let after, after.t - before.t < reach * 2 {
            return lerp(before.offset, after.offset, smoothstep((time - before.t) / max(0.0001, after.t - before.t)))
        }
        var result = CGPoint.zero
        if let before, time - before.t < reach {
            result = lerp(before.offset, .zero, smoothstep((time - before.t) / reach))
        }
        if let after, after.t - time < reach {
            result = lerp(after.offset, .zero, smoothstep((after.t - time) / reach))
        }
        return result
    }

    private static func sample(_ path: [CGPoint], at time: Double) -> CGPoint {
        let position = max(0, time * rate)
        let index = min(Int(position), path.count - 1)
        return lerp(path[index], path[min(index + 1, path.count - 1)], min(1, position - Double(index)))
    }

    private static func smooth(_ path: inout [CGPoint], time: Double) {
        let omega = 2 / time, dt = 1 / rate, decay = exp(-omega * dt)
        var value = path[0], speed = CGPoint.zero
        for index in path.indices {
            let goal = path[index]
            let offset = CGPoint(x: value.x - goal.x, y: value.y - goal.y)
            let change = CGPoint(x: (speed.x + omega * offset.x) * dt, y: (speed.y + omega * offset.y) * dt)
            speed = CGPoint(x: (speed.x - omega * change.x) * decay, y: (speed.y - omega * change.y) * decay)
            value = CGPoint(x: goal.x + (offset.x + change.x) * decay, y: goal.y + (offset.y + change.y) * decay)
            path[index] = value
        }
    }

    private static func position(in raw: [TimedPoint], at time: Double, from index: inout Int) -> CGPoint {
        while index + 1 < raw.count, raw[index + 1].t <= time { index += 1 }
        let a = raw[index]
        guard index + 1 < raw.count, time > a.t else { return a.p }
        let b = raw[index + 1]
        // No samples are written while the pointer is still: it waits, and only then moves on.
        let start = max(a.t, b.t - 0.05)
        return lerp(a.p, b.p, clamp((time - start) / max(0.0001, b.t - start), 0, 1))
    }

    private static func lastIndex(in raw: [TimedPoint], at time: Double) -> Int {
        var low = 0, high = raw.count
        while low < high {
            let middle = (low + high) / 2
            if raw[middle].t <= time { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }
}
