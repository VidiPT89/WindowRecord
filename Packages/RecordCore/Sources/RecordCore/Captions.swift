import Foundation

/// What is said, and when, in recording time.
public struct Caption: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct CaptionSettings: Codable, Hashable, Sendable {
    public enum Place: String, Codable, Sendable, CaseIterable { case bottom, top }
    /// Drawn on the video. A subtitle file can be saved either way.
    public var visible = true
    public var size: Double = 1
    public var place: Place = .bottom

    public init() {}
}

/// A word, or a few, as they come from speech recognition. The text keeps its spaces.
public struct TimedText: Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(_ text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public enum Captions {
    /// Two comfortable lines.
    public static let maximumLength = 74
    static let maximumTime = 6.0, minimumTime = 0.9, breath = 0.7

    /// Groups words into captions that can be read: they break at pauses, at the end of sentences and before they get too long.
    public static func group(_ words: [TimedText], duration: Double) -> [Caption] {
        var result: [Caption] = []
        var current: [TimedText] = []
        func text(_ list: [TimedText]) -> String {
            list.map(\.text).joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        func close() {
            let line = text(current)
            if !line.isEmpty, let first = current.first, let last = current.last {
                result.append(Caption(start: max(0, first.start), end: min(duration, max(last.end, first.start + 0.1)), text: line))
            }
            current = []
        }
        for word in words where word.start < duration {
            if let first = current.first, let last = current.last {
                let sentence = text(current)
                let ended = sentence.last.map { ".!?…".contains($0) } ?? false
                if word.start - last.end > breath || word.end - first.start > maximumTime || text(current + [word]).count > maximumLength
                    || (ended && sentence.count > 18) { close() }
            }
            current.append(word)
        }
        close()
        // A short one stays long enough to be read, without reaching the next.
        for index in result.indices {
            let next = index + 1 < result.count ? result[index + 1].start : duration
            result[index].end = min(max(result[index].end, result[index].start + minimumTime), max(next, result[index].start + 0.1))
        }
        return result
    }

    /// Recognition can count a pause as part of the words around it. The sound itself says when they really start and end.
    public static func fit(_ captions: [Caption], to speech: [ClosedRange<Double>]) -> [Caption] {
        guard !speech.isEmpty else { return captions }
        return captions.map { caption in
            let inside = speech.filter { $0.upperBound > caption.start + 0.05 && $0.lowerBound < caption.end - 0.05 }
            guard let first = inside.first, let last = inside.last else { return caption }
            var copy = caption
            copy.start = max(caption.start, first.lowerBound - 0.05)
            // It stays a moment after the last word.
            copy.end = min(caption.end, max(last.upperBound + 0.4, copy.start + minimumTime))
            return copy
        }
    }

    /// Where the captions play in the edited video. The ones that were cut are left out.
    public static func placed(_ captions: [Caption], on timeline: Timeline) -> [Caption] {
        captions.sorted { $0.start < $1.start }.compactMap { caption in
            let text = caption.text.trimmed
            let start = timeline.outputTime(source: caption.start), end = timeline.outputTime(source: caption.end)
            guard !text.isEmpty, end - start > 0.08 else { return nil }
            var copy = caption
            copy.start = start
            copy.end = end
            copy.text = text
            return copy
        }
    }

    /// The contents of an `.srt` file.
    /// - Parameter delay: seconds of title before the recording.
    public static func srt(_ captions: [Caption], on timeline: Timeline, delay: Double = 0) -> String {
        placed(captions, on: timeline).enumerated().map { index, caption in
            // An empty line would end the caption early.
            let text = caption.text.split(whereSeparator: \.isNewline).joined(separator: "\n")
            return "\(index + 1)\n\(stamp(caption.start + delay)) --> \(stamp(caption.end + delay))\n\(text)\n"
        }.joined(separator: "\n")
    }

    static func stamp(_ time: Double) -> String {
        let total = Int((max(0, time) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", total / 3_600_000, total / 60_000 % 60, total / 1000 % 60, total % 1000)
    }
}
