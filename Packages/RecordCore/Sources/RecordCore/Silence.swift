import Foundation

public enum Silence {
    /// Kept on each side, so that words are not clipped.
    public static let margin = 0.15

    /// Stretches with nobody speaking, ready to be cut.
    /// - Parameters:
    ///   - minimum: shorter pauses are left alone.
    ///   - busy: moments that matter even without a voice, such as clicks.
    public static func ranges(in wave: Waveform, duration: Double, minimum: Double, busy: [Double] = []) -> [ClosedRange<Double>] {
        let threshold = wave.speechThreshold
        // Nothing but silence is more likely a muted microphone than something to cut.
        guard wave.peaks.contains(where: { $0 > threshold }) else { return [] }
        let count = min(wave.peaks.count, Int((duration * Waveform.rate).rounded(.up)))
        var quiet: [(Double, Double)] = []
        var start: Int? = 0
        for index in 0...count {
            let loud = index < count && wave.peaks[index] > threshold
            if loud || index == count {
                if let from = start, index > from { quiet.append((Double(from) / Waveform.rate, index == count ? duration : Double(index) / Waveform.rate)) }
                start = nil
            } else if start == nil { start = index }
        }
        var result: [ClosedRange<Double>] = []
        for (from, to) in quiet {
            var low = from == 0 ? 0 : from + margin
            let high = to >= duration ? duration : to - margin
            for moment in busy.sorted() where moment > low - 1 && moment < high + 0.4 {
                let end = moment - 0.4
                if end - low >= minimum { result.append(low...end) }
                low = max(low, moment + 1)
            }
            if high - low >= minimum { result.append(low...high) }
        }
        return result
    }
}

public extension Timeline {
    /// Takes several stretches out in one go. Pieces already cut or sped up stay as they are elsewhere.
    @discardableResult
    mutating func remove(_ ranges: [ClosedRange<Double>]) -> Bool {
        var copy = self
        for range in ranges {
            copy.split(at: range.lowerBound)
            copy.split(at: range.upperBound)
            for segment in copy.segments where !segment.isRemoved {
                let middle = (segment.start + segment.end) / 2
                // The edges may have been too close to another cut to split exactly there.
                if range.contains(middle), segment.start >= range.lowerBound - Self.minimumLength, segment.end <= range.upperBound + Self.minimumLength {
                    copy.remove(segment.id)
                }
            }
        }
        guard copy != self, copy.outputDuration >= Self.minimumLength else { return false }
        self = copy
        return true
    }
}
