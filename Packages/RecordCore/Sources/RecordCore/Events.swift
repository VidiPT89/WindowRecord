import CoreGraphics
import Foundation

public enum CursorKind: String, Codable, Sendable, CaseIterable {
    case arrow, hand, text, cross
}

public enum DrawingTool: String, Codable, Sendable, CaseIterable {
    case pen, arrow, rectangle, spotlight
}

/// Something drawn over the screen while recording. Kept as data, never burnt into the picture.
public struct Stroke: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var tool: DrawingTool
    public var color: RGB
    /// Relative to the height of the content.
    public var width: Double
    public var points: [CGPoint]
    /// When each point was drawn.
    public var times: [Double]

    public init(id: UUID = UUID(), tool: DrawingTool, color: RGB, width: Double, points: [CGPoint], times: [Double]) {
        self.id = id
        self.tool = tool
        self.color = color
        self.width = width
        self.points = points
        self.times = times
    }

    public var start: Double { times.first ?? 0 }
}

/// One line of `events.jsonl`.
public struct RecordedEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case move, down, up, cursor, key, marker, stroke, clear, geometry
    }

    public var t: Double
    public var kind: Kind
    public var x: Double?
    public var y: Double?
    public var cursor: CursorKind?
    public var keys: String?
    public var stroke: Stroke?
    public var geometry: CaptureGeometry?

    public init(t: Double, kind: Kind, point: CGPoint? = nil, cursor: CursorKind? = nil, keys: String? = nil,
                stroke: Stroke? = nil, geometry: CaptureGeometry? = nil) {
        self.t = t
        self.kind = kind
        self.x = point.map { Double($0.x) }
        self.y = point.map { Double($0.y) }
        self.cursor = cursor
        self.keys = keys
        self.stroke = stroke
        self.geometry = geometry
    }

    public var point: CGPoint? {
        guard let x, let y else { return nil }
        return CGPoint(x: x, y: y)
    }
}

public struct TimedPoint: Equatable, Sendable {
    public var t: Double
    public var p: CGPoint

    public init(t: Double, p: CGPoint) {
        self.t = t
        self.p = p
    }
}

/// Everything that happened during a recording, sorted and ready to be looked up.
public struct EventTrack: Equatable, Sendable {
    public struct Key: Equatable, Sendable { public var t: Double; public var keys: String }
    public struct Drawing: Equatable, Sendable, Identifiable {
        public var stroke: Stroke
        /// When it was cleared, or `nil` if it stayed until the end.
        public var end: Double?
        public var id: UUID { stroke.id }
    }

    public var moves: [TimedPoint] = []
    public var clicks: [TimedPoint] = []
    public var cursors: [(t: Double, kind: CursorKind)] = []
    public var keys: [Key] = []
    public var markers: [Double] = []
    public var drawings: [Drawing] = []

    public init() {}

    public init(_ events: [RecordedEvent]) {
        for event in events.sorted(by: { $0.t < $1.t }) {
            switch event.kind {
            case .move, .up:
                if let point = event.point { moves.append(TimedPoint(t: event.t, p: point)) }
            case .down:
                guard let point = event.point else { continue }
                moves.append(TimedPoint(t: event.t, p: point))
                clicks.append(TimedPoint(t: event.t, p: point))
            case .cursor:
                if let kind = event.cursor { cursors.append((event.t, kind)) }
            case .key:
                if let text = event.keys { keys.append(Key(t: event.t, keys: text)) }
            case .marker:
                markers.append(event.t)
            case .stroke:
                if let stroke = event.stroke { drawings.append(Drawing(stroke: stroke, end: nil)) }
            case .clear:
                for index in drawings.indices where drawings[index].end == nil { drawings[index].end = event.t }
            case .geometry:
                break
            }
        }
    }

    public static func == (a: EventTrack, b: EventTrack) -> Bool {
        a.moves == b.moves && a.clicks == b.clicks && a.keys == b.keys && a.markers == b.markers
            && a.drawings == b.drawings && a.cursors.elementsEqual(b.cursors) { $0.t == $1.t && $0.kind == $1.kind }
    }

    public var hasPointer: Bool { !moves.isEmpty }

    public func cursorKind(at time: Double) -> CursorKind {
        cursors.last { $0.t <= time }?.kind ?? .arrow
    }

    /// Reads the file line by line. A line cut short by a crash is skipped, the rest is kept.
    public static func parse(_ data: Data) -> EventTrack {
        let decoder = JSONDecoder()
        return EventTrack(data.split(separator: 0x0A).compactMap { try? decoder.decode(RecordedEvent.self, from: Data($0)) })
    }
}

/// Decides which keys may be shown on the video. Typed text is never one of them.
public enum KeyFilter {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    private static let special: [Int: String] = [
        36: "↩", 48: "⇥", 51: "⌫", 53: "esc", 76: "⌤", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    /// The text to show, or `nil` when the key must not be recorded.
    ///
    /// Option on its own types characters such as "@" or "ç" on many keyboards, so it only counts
    /// together with Command or Control.
    public static func display(keyCode: Int, character: String?, modifiers: Modifiers) -> String? {
        let isShortcut = modifiers.contains(.command) || modifiers.contains(.control)
        let name: String
        if let key = special[keyCode] {
            name = key
        } else if isShortcut, keyCode == 49 {
            name = "␣"
        } else if isShortcut, let character, character.count == 1,
                  let scalar = character.unicodeScalars.first, scalar.value > 0x20, scalar.value < 0xF700 {
            name = character.uppercased()
        } else {
            return nil
        }
        var symbols: [String] = []
        if modifiers.contains(.control) { symbols.append("⌃") }
        if modifiers.contains(.option) { symbols.append("⌥") }
        if modifiers.contains(.shift) { symbols.append("⇧") }
        if modifiers.contains(.command) { symbols.append("⌘") }
        return (symbols + [name]).joined(separator: " ")
    }
}
