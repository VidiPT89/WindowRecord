import CoreGraphics
import Foundation

/// A logo or a name in a corner of the video, over everything else.
public struct Watermark: Codable, Equatable, Sendable {
    public enum Place: String, Codable, Sendable, CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

    public var visible = false
    /// A file inside the recording package. Without one, the text is used.
    public var image: String?
    public var text = ""
    public var place = Place.topRight
    public var size: Double = 1
    public var opacity: Double = 0.85

    public init() {}

    var isShown: Bool { visible && (image != nil || !text.trimmed.isEmpty) }
}

/// A few seconds of text before or after the recording. They are added to it: nothing is covered.
public struct TitleCard: Codable, Equatable, Sendable {
    public static let range = 1.5...8.0

    public var visible = false
    public var title = ""
    public var subtitle = ""
    public var seconds: Double = 3

    public init() {}

    var length: Double { visible && !(title.trimmed.isEmpty && subtitle.trimmed.isEmpty) ? clamp(seconds, Self.range.lowerBound, Self.range.upperBound) : 0 }
}

/// The start of a part of the recording, with a name.
public struct Chapter: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    /// Seconds of the recording.
    public var time: Double
    public var title: String

    public init(time: Double, title: String) {
        self.time = time
        self.title = title
    }
}

public enum Chapters {
    /// What YouTube asks for before it shows them.
    public static let minimumCount = 3, minimumLength = 10

    public struct Entry: Equatable, Sendable {
        public var second: Int
        public var title: String
    }

    /// In the finished video, in whole seconds. The first one is always at zero.
    /// - Parameter opening: the name of what comes before the first chapter, when that is long enough to be one.
    public static func entries(of project: Project, opening: String) -> [Entry] {
        let timeline = project.edits.timeline
        var result: [Entry] = []
        for chapter in project.edits.chapters.sorted(by: { $0.time < $1.time }) where timeline.isKept(chapter.time) {
            let second = Int(project.outputTime(source: chapter.time))
            let title = chapter.title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmed
            if title.isEmpty || result.last?.second == second { continue }
            result.append(Entry(second: second, title: title))
        }
        guard let first = result.first else { return [] }
        // Too close to the beginning for another before it, as after a title: it starts there.
        if first.second < minimumLength { result[0].second = 0 } else { result.insert(Entry(second: 0, title: opening), at: 0) }
        return result
    }

    /// One line for each, the way video sites read them in a description.
    public static func text(_ entries: [Entry]) -> String {
        let isLong = (entries.last?.second ?? 0) >= 3600
        return entries.map { entry in
            let hours = entry.second / 3600, minutes = entry.second / 60 % 60, seconds = entry.second % 60
            return (isLong ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)) + " " + entry.title
        }.joined(separator: "\n") + "\n"
    }

    /// - Parameter duration: of the finished video.
    public static func areReady(_ entries: [Entry], duration: Double) -> Bool {
        let ends = entries.dropFirst().map(\.second) + [Int(duration)]
        return entries.count >= minimumCount && zip(entries, ends).allSatisfy { $1 - $0.second >= minimumLength }
    }
}

// MARK: - The finished video

extension Project {
    /// Seconds of title before and after the recording.
    public var lead: Double { hasPicture && kind != .image ? edits.opening.length : 0 }
    public var tail: Double { hasPicture && kind != .image ? edits.closing.length : 0 }
    /// How long the finished video is, titles included.
    public var outputDuration: Double { lead + edits.timeline.outputDuration + tail }

    /// From a time in the recording to a time in the finished video, and back.
    public func outputTime(source: Double) -> Double { lead + edits.timeline.outputTime(source: source) }
    public func sourceTime(output: Double) -> Double { edits.timeline.sourceTime(output: max(0, output - lead)) }
}

/// A title at one moment of its life.
struct CardMoment {
    static let fade = 0.45

    var card: TitleCard
    var elapsed: Double
    var isOpening: Bool

    /// The opening fades into the recording, and the recording fades into the closing.
    var opacity: Double {
        isOpening ? 1 - smoothstep((elapsed - card.length + Self.fade) / Self.fade) : smoothstep(elapsed / Self.fade)
    }

    /// How far each line has come in: the logo, the title and then the subtitle.
    func entrance(_ line: Int) -> Double { smoothstep((elapsed - (isOpening ? 0.1 : 0.3) - Double(line) * 0.13) / 0.5) }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
