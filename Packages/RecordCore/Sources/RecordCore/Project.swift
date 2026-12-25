import CoreGraphics
import Foundation

public enum RecordingKind: String, Codable, Sendable, CaseIterable {
    case display, window, area, app, camera, audio, image, imported
}

public struct RGB: Codable, Hashable, Sendable {
    public var r: Double, g: Double, b: Double

    public init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(hex: UInt32) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    /// Black or white, whichever can be read on top of this one.
    var readable: RGB {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let light = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        return light > 0.3 ? RGB(hex: 0x17151C) : RGB(1, 1, 1)
    }
}

// MARK: - Look

public struct Background: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case none, color, gradient, image }
    public var kind: Kind = .gradient
    public var colors: [RGB] = [RGB(hex: 0x2B1B3D), RGB(hex: 0xD93A2B), RGB(hex: 0xFFB04A)]
    /// Degrees, clockwise from the top.
    public var angle: Double = 135
    /// A file inside the recording package.
    public var image: String?
    /// 0...1
    public var blur: Double = 0

    public init() {}

    public init(kind: Kind, colors: [RGB] = [], angle: Double = 135) {
        self.kind = kind
        self.colors = colors
        self.angle = angle
    }
}

public struct Look: Codable, Hashable, Sendable {
    public var background = Background()
    /// Share of the shorter side of the video, on each side.
    public var padding: Double = 0.07
    /// Share of the shorter side of the content.
    public var cornerRadius: Double = 0.022
    /// 0...1
    public var shadow: Double = 0.55

    public init() {}

    public init(background: Background, padding: Double, cornerRadius: Double, shadow: Double) {
        self.background = background
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadow = shadow
    }
}

/// The ready-made looks. Names shown to people are up to the app.
public enum LookPreset: String, CaseIterable, Codable, Sendable {
    case ember, lagoon, paper, dusk, meadow, plain

    public var look: Look {
        switch self {
        case .ember:
            Look()
        case .lagoon:
            Look(background: Background(kind: .gradient, colors: [RGB(hex: 0x0B2A3C), RGB(hex: 0x1F7A8C), RGB(hex: 0xBFE3DE)], angle: 155),
                 padding: 0.08, cornerRadius: 0.028, shadow: 0.5)
        case .paper:
            Look(background: Background(kind: .gradient, colors: [RGB(hex: 0xF6F1E7), RGB(hex: 0xE9DFCE)], angle: 180),
                 padding: 0.09, cornerRadius: 0.018, shadow: 0.32)
        case .dusk:
            Look(background: Background(kind: .gradient, colors: [RGB(hex: 0x131A35), RGB(hex: 0x2F62D9), RGB(hex: 0xF2A79B)], angle: 200),
                 padding: 0.07, cornerRadius: 0.03, shadow: 0.6)
        case .meadow:
            Look(background: Background(kind: .gradient, colors: [RGB(hex: 0x12372A), RGB(hex: 0x3E8E5A), RGB(hex: 0xF3D98B)], angle: 120),
                 padding: 0.08, cornerRadius: 0.024, shadow: 0.5)
        case .plain:
            Look(background: Background(kind: .none), padding: 0, cornerRadius: 0, shadow: 0)
        }
    }
}

public struct CanvasSettings: Codable, Equatable, Sendable {
    public enum Aspect: String, Codable, Sendable, CaseIterable {
        case original, wide, vertical, square, classic

        public var ratio: Double? {
            switch self {
            case .original: nil
            case .wide: 16.0 / 9
            case .vertical: 9.0 / 16
            case .square: 1
            case .classic: 4.0 / 3
            }
        }
    }

    public enum Framing: String, Codable, Sendable, CaseIterable {
        /// The whole picture, with the background around it.
        case fit
        /// Fills the format and follows the pointer.
        case follow
    }

    public var aspect: Aspect = .original
    public var framing: Framing = .fit
    /// The part of the recording that is used, 0...1 from the top left. Nil for all of it.
    public var crop: CGRect?

    public init() {}

    public static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// The smallest side left by a crop, in pixels. Encoders refuse much less.
    static let smallestSide = 64.0

    /// The smallest crop of a picture, 0...1.
    public static func smallest(source: CGSize) -> CGSize {
        CGSize(width: min(1, smallestSide / max(1, source.width)), height: min(1, smallestSide / max(1, source.height)))
    }

    /// The crop, always inside the picture and never too small.
    public func area(source: CGSize) -> CGRect {
        guard let crop, source.width > 0, source.height > 0 else { return Self.whole }
        let smallest = Self.smallest(source: source)
        let width = clamp(crop.width, smallest.width, 1), height = clamp(crop.height, smallest.height, 1)
        return CGRect(x: clamp(crop.minX, 0, 1 - width), y: clamp(crop.minY, 0, 1 - height), width: width, height: height)
    }

    /// The size of the video at full resolution: the longer side of what is used from the source is kept.
    public func size(source: CGSize) -> CGSize {
        let area = area(source: source)
        let source = CGSize(width: source.width * area.width, height: source.height * area.height)
        guard let ratio = aspect.ratio else {
            return CGSize(width: ScreenCoordinates.even(source.width), height: ScreenCoordinates.even(source.height))
        }
        let long = max(source.width, source.height)
        return ratio >= 1
            ? CGSize(width: ScreenCoordinates.even(long), height: ScreenCoordinates.even(long / ratio))
            : CGSize(width: ScreenCoordinates.even(long * ratio), height: ScreenCoordinates.even(long))
    }
}

// MARK: - Pointer, keys, camera, sound

public struct CursorSettings: Codable, Hashable, Sendable {
    public enum ClickEffect: String, Codable, Sendable, CaseIterable { case wave, ring, none }
    public var visible = true
    public var size: Double = 1.5
    /// 0 follows the hand exactly, 1 is the smoothest.
    public var smoothing: Double = 0.5
    public var clickEffect: ClickEffect = .wave
    public var clickSound = false
    public var hideWhenIdle = false

    public init() {}
}

public struct CameraSettings: Codable, Hashable, Sendable {
    public enum Shape: String, Codable, Sendable, CaseIterable { case circle, square, rectangle }
    /// What happens to the room behind the person.
    public enum Backdrop: String, Codable, Sendable, CaseIterable { case keep, blur, remove }
    public var visible = true
    public var shape: Shape = .circle
    /// Share of the shorter side of the video.
    public var size: Double = 0.26
    /// Centre, 0...1 from the top left of the video.
    public var center = CGPoint(x: 0.88, y: 0.82)
    public var mirrored = true
    public var backdrop: Backdrop = .keep

    public init() {}
}

/// A stretch of the recording where the camera is shown in another way.
public struct CameraBlock: Codable, Equatable, Sendable, Identifiable {
    public enum Mode: String, Codable, Sendable, CaseIterable { case featured, hidden }
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var mode: Mode

    public init(start: Double, end: Double, mode: Mode) {
        self.start = start
        self.end = end
        self.mode = mode
    }
}

public struct Redaction: Codable, Equatable, Sendable, Identifiable {
    public enum Style: String, Codable, Sendable, CaseIterable { case solid, blur }
    public var id = UUID()
    public var start: Double
    public var end: Double
    /// 0...1 from the top left of the content.
    public var rect: CGRect
    public var style: Style
    public var color = RGB(hex: 0x17151C)

    public init(start: Double, end: Double, rect: CGRect, style: Style = .solid) {
        self.start = start
        self.end = end
        self.rect = rect
        self.style = style
    }
}

public struct AudioSettings: Codable, Hashable, Sendable {
    public var systemVolume: Double = 1
    public var microphoneVolume: Double = 1
    public var systemMuted = false
    public var microphoneMuted = false
    /// Lowers the system sound while someone is speaking.
    public var ducking = true
    public var fadeIn: Double = 0
    public var fadeOut: Double = 0
    /// Plays the voice without the noise of the room, once that file has been made.
    public var cleanVoice = false
    public var narrationVolume: Double = 1
    /// Silences the recorded voice while one added later is speaking.
    public var narrationReplacesVoice = true

    public init() {}
}

// MARK: - Project

/// Every change made in the editor. The recorded media never changes.
public struct Edits: Codable, Equatable, Sendable {
    public var timeline = Timeline(duration: 0)
    public var zooms: [ZoomBlock] = []
    public var look = Look()
    public var canvas = CanvasSettings()
    public var cursor = CursorSettings()
    public var camera = CameraSettings()
    public var cameraBlocks: [CameraBlock] = []
    public var redactions: [Redaction] = []
    public var showsDrawings = true
    public var removedDrawings: [UUID] = []
    public var showsKeys = true
    public var audio = AudioSettings()
    public var captions: [Caption] = []
    public var captionStyle = CaptionSettings()
    public var annotations: [Annotation] = []
    public var watermark = Watermark()
    public var opening = TitleCard()
    public var closing = TitleCard()
    public var chapters: [Chapter] = []
    public var narrations: [Narration] = []
    public var music = Music()

    public init() {}
}

/// The contents of `project.json`.
public struct Project: Codable, Equatable, Sendable, Identifiable {
    public static let currentVersion = 1

    /// File names inside the package.
    public struct Media: Codable, Equatable, Sendable {
        public var screen: String?
        public var system: String?
        public var microphone: String?
        public var camera: String?
        public init() {}
    }

    public var formatVersion = Project.currentVersion
    public var id = UUID()
    public var name = ""
    public var createdAt = Date(timeIntervalSince1970: 0)
    public var kind: RecordingKind = .display
    public var isDemo = false
    /// False while recording. Still false when the app opens again means it was interrupted.
    public var isFinished = false
    public var duration: Double = 0
    public var pixelWidth: Double = 0
    public var pixelHeight: Double = 0
    /// Pixels per point of the display it was recorded on.
    public var scale: Double = 2
    public var frameRate = 60
    public var media = Media()
    public var isFavourite = false
    public var tags: [String] = []
    public var edits = Edits()

    public init() {}

    public var pixelSize: CGSize { CGSize(width: pixelWidth, height: pixelHeight) }
    /// The part of the picture that is used, 0...1 from the top left.
    public var usedArea: CGRect { edits.canvas.area(source: pixelSize) }
    /// Width over height of the part that is used.
    var usedAspect: Double { pixelWidth * usedArea.width / max(1, pixelHeight * usedArea.height) }
    public var hasPicture: Bool { media.screen != nil }
    /// The voice when there is one, or else the sound of the system: that is where an imported video keeps it.
    public var spokenTrack: String? { media.microphone ?? media.system }
    /// Anything that can be heard, recorded or added later.
    public var hasSound: Bool { spokenTrack != nil || !edits.soundFiles.isEmpty }

    /// Reads a project, filling whatever an older version did not have with its default.
    public static func decode(_ data: Data) throws -> Project {
        guard let stored = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RecordError.damagedProject }
        if let version = stored["formatVersion"] as? Int, version > currentVersion { throw RecordError.newerProject }
        guard stored["id"] != nil else { throw RecordError.damagedProject }
        do {
            return try LenientJSON.decode(data, over: Project())
        } catch {
            throw RecordError.damagedProject
        }
    }

    public func encoded() throws -> Data { try LenientJSON.encode(self) }
}

public extension Date {
    /// Now, without the fraction, so it reads back from JSON exactly as it was written.
    static var wholeSecond: Date { Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)) }
}

/// Reads JSON written by an older version: whatever it does not have keeps the value of a default.
public enum LenientJSON {
    public static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(value)
    }

    public static func decode<Value: Codable>(_ data: Data, over defaults: Value) throws -> Value {
        guard let stored = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try JSONSerialization.jsonObject(with: encode(defaults)) as? [String: Any] else { throw RecordError.damagedProject }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(Value.self, from: JSONSerialization.data(withJSONObject: merge(stored, over: base)))
    }

    private static func merge(_ new: [String: Any], over old: [String: Any]) -> [String: Any] {
        old.merging(new) { before, after in
            if let before = before as? [String: Any], let after = after as? [String: Any] { return merge(after, over: before) }
            return after
        }
    }
}

public enum RecordError: Error, Equatable, Sendable {
    case damagedProject
    case newerProject
    case noFrames
    case writerFailed(String)
    case exportFailed(String)
    case unsupportedFile
    case nothingToExport
    case gifTooLong
    case noAnswer
    case speechUnavailable
    case cancelled
}
