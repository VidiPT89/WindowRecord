import Foundation

/// How the recording is cut. Always covers the whole source, so whatever is removed can come back.
public struct Timeline: Codable, Equatable, Sendable {
    public struct Segment: Codable, Equatable, Sendable, Identifiable {
        public var id = UUID()
        public var start: Double
        public var end: Double
        public var speed: Double = 1
        public var isRemoved = false

        public init(start: Double, end: Double, speed: Double = 1, isRemoved: Bool = false) {
            self.start = start
            self.end = end
            self.speed = speed
            self.isRemoved = isRemoved
        }

        public var length: Double { end - start }
    }

    /// A stretch of source that plays at one speed.
    public struct Piece: Equatable, Sendable {
        public var sourceStart: Double
        public var sourceEnd: Double
        public var speed: Double
        public var outputStart: Double
        public var outputEnd: Double { outputStart + (sourceEnd - sourceStart) / speed }
    }

    public static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]
    public static let minimumLength = 0.1

    public private(set) var duration: Double
    public private(set) var trimStart: Double
    public private(set) var trimEnd: Double
    public private(set) var segments: [Segment]

    public init(duration: Double) {
        self.duration = duration
        trimStart = 0
        trimEnd = duration
        segments = duration > 0 ? [Segment(start: 0, end: duration)] : []
    }

    public var isUntouched: Bool {
        trimStart == 0 && trimEnd == duration && segments.count <= 1 && segments.allSatisfy { !$0.isRemoved && $0.speed == 1 }
    }

    // MARK: Looking up

    public var pieces: [Piece] {
        var output = 0.0
        var result: [Piece] = []
        for segment in segments where !segment.isRemoved {
            let start = max(segment.start, trimStart), end = min(segment.end, trimEnd)
            guard end - start > 0.0005 else { continue }
            let piece = Piece(sourceStart: start, sourceEnd: end, speed: segment.speed, outputStart: output)
            result.append(piece)
            output = piece.outputEnd
        }
        return result
    }

    public var outputDuration: Double { pieces.last?.outputEnd ?? 0 }

    public func sourceTime(output: Double) -> Double {
        Self.sourceTime(output: output, in: pieces)
    }

    static func sourceTime(output: Double, in pieces: [Piece]) -> Double {
        guard let last = pieces.last else { return 0 }
        let piece = pieces.first { output < $0.outputEnd } ?? last
        return clamp(piece.sourceStart + (output - piece.outputStart) * piece.speed, piece.sourceStart, piece.sourceEnd)
    }

    /// Where a source time plays. For a removed one, the place where playback jumps over it.
    public func outputTime(source: Double) -> Double {
        let pieces = pieces
        for piece in pieces {
            if source < piece.sourceStart { return piece.outputStart }
            if source <= piece.sourceEnd { return piece.outputStart + (source - piece.sourceStart) / piece.speed }
        }
        return pieces.last?.outputEnd ?? 0
    }

    public func isKept(_ source: Double) -> Bool {
        pieces.contains { source >= $0.sourceStart && source <= $0.sourceEnd }
    }

    public func segment(at source: Double) -> Segment? {
        segments.first { source >= $0.start && source < $0.end } ?? segments.last
    }

    // MARK: Editing

    @discardableResult
    public mutating func split(at source: Double) -> Bool {
        guard let index = segments.firstIndex(where: { source - $0.start >= Self.minimumLength && $0.end - source >= Self.minimumLength }) else {
            return false
        }
        var second = segments[index]
        second.id = UUID()
        second.start = source
        segments[index].end = source
        segments.insert(second, at: index + 1)
        return true
    }

    /// Refuses to remove the last piece that still plays.
    @discardableResult
    public mutating func remove(_ id: UUID) -> Bool {
        var copy = self
        guard let index = copy.segments.firstIndex(where: { $0.id == id }) else { return false }
        copy.segments[index].isRemoved = true
        guard copy.outputDuration >= Self.minimumLength else { return false }
        self = copy
        return true
    }

    public mutating func restore(_ id: UUID) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].isRemoved = false
    }

    public mutating func setSpeed(_ speed: Double, for id: UUID) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].speed = clamp(speed, 0.5, 4)
    }

    public mutating func trim(start: Double) {
        var copy = self
        copy.trimStart = clamp(start, 0, max(0, trimEnd - Self.minimumLength))
        if copy.outputDuration >= Self.minimumLength { self = copy }
    }

    public mutating func trim(end: Double) {
        var copy = self
        copy.trimEnd = clamp(end, min(duration, trimStart + Self.minimumLength), duration)
        if copy.outputDuration >= Self.minimumLength { self = copy }
    }
}
