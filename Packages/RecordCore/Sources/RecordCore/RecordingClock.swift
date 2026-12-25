import Foundation

/// Turns host clock times, shared by every source, into times in the recording.
///
/// Pauses are removed here and nowhere else, so picture, sound and events always agree.
public struct RecordingClock: Sendable {
    public private(set) var zero: Double?
    private var pauses: [(start: Double, end: Double)] = []
    private var pauseStart: Double?

    public init() {}

    public var isPaused: Bool { pauseStart != nil }

    public mutating func start(at host: Double) {
        if zero == nil { zero = host }
    }

    public mutating func pause(at host: Double) {
        if pauseStart == nil { pauseStart = host }
    }

    public mutating func resume(at host: Double) {
        guard let start = pauseStart else { return }
        pauses.append((start, max(start, host)))
        pauseStart = nil
    }

    /// `nil` for anything before the first frame or during a pause.
    public func mediaTime(_ host: Double) -> Double? {
        guard let zero, host >= zero else { return nil }
        if let pauseStart, host >= pauseStart { return nil }
        if pauses.contains(where: { host >= $0.start && host < $0.end }) { return nil }
        return host - zero - pausedTime(before: host, since: zero)
    }

    /// How long the recording is at `host`. Stands still during a pause.
    public func elapsed(_ host: Double) -> Double {
        guard let zero else { return 0 }
        let end = max(zero, min(host, pauseStart ?? host))
        return max(0, end - zero - pausedTime(before: end, since: zero))
    }

    private func pausedTime(before host: Double, since zero: Double) -> Double {
        pauses.reduce(0) { total, pause in
            guard pause.end <= host else { return total }
            return total + max(0, pause.end - max(pause.start, zero))
        }
    }
}
