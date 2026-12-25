@preconcurrency import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A `.windowrecord` folder.
public struct RecordingPackage: Hashable, Sendable {
    public static let fileExtension = "windowrecord"
    public let url: URL

    /// The same folder always gives the same address, however it was reached.
    public init(url: URL) { self.url = URL(fileURLWithPath: url.resolvingSymlinksInPath().path, isDirectory: true) }

    public var projectURL: URL { url.appendingPathComponent("project.json") }
    public var eventsURL: URL { url.appendingPathComponent("events.jsonl") }
    public var thumbnailURL: URL { url.appendingPathComponent("thumbnail.jpg") }

    /// Creates an empty package, adding a number when the name is taken.
    public static func create(named name: String, in folder: URL) throws -> RecordingPackage {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = freeURL(name: name, extension: fileExtension, in: folder)
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        return RecordingPackage(url: url)
    }

    /// A name that works as a file name.
    public static func cleanName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "WindowRecord" : String(cleaned.prefix(120))
    }

    public static func freeURL(name: String, extension ext: String, in folder: URL) -> URL {
        let name = cleanName(name)
        var url = folder.appendingPathComponent(name).appendingPathExtension(ext)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return url
    }

    public func load() throws -> Project {
        guard let data = try? Data(contentsOf: projectURL) else { throw RecordError.damagedProject }
        return try Project.decode(data)
    }

    public func save(_ project: Project) throws {
        try project.encoded().write(to: projectURL, options: .atomic)
    }

    public func loadEvents() -> EventTrack {
        (try? Data(contentsOf: eventsURL)).map(EventTrack.parse) ?? EventTrack()
    }

    public var size: Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    // MARK: Pictures

    /// The recorded picture at a time, before any edit.
    public func frame(_ project: Project, at time: Double, maximumSize: CGSize = .zero) async -> CGImage? {
        guard let name = project.media.screen else { return nil }
        let file = url.appendingPathComponent(name)
        if project.kind == .image {
            return CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        return try? await generator.image(at: SceneBuilder.time(time)).image
    }

    /// Draws the thumbnail the way the video looks.
    public func writeThumbnail(_ project: Project, renderer: SceneRenderer = .shared) async {
        guard project.hasPicture else { return }
        let start = project.edits.timeline.pieces.first?.sourceStart ?? 0
        let time = start + min(1.2, project.edits.timeline.outputDuration / 2)
        guard let frame = await frame(project, at: time, maximumSize: CGSize(width: 1600, height: 1600)) else { return }
        let full = project.edits.canvas.size(source: project.pixelSize)
        let scale = 720 / max(full.width, full.height)
        let size = CGSize(width: ScreenCoordinates.even(full.width * scale), height: ScreenCoordinates.even(full.height * scale))
        let plan = ScenePlan(project: project, events: loadEvents(), packageURL: url)
        guard let image = await renderer.picture(plan, at: time, screen: CIImage(cgImage: frame), size: size) else { return }
        try? Self.write(image, to: thumbnailURL, type: .jpeg)
    }

    public static func write(_ image: CGImage, to url: URL, type: UTType) throws {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw RecordError.exportFailed("image") }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RecordError.exportFailed("image") }
        try (data as Data).write(to: url, options: .atomic)
    }

    // MARK: Recovery and import

    /// Rebuilds a recording that was cut short from whatever reached the disk.
    public func recover() async throws -> Project {
        var project = try load()
        func length(_ name: String) async -> Double {
            let asset = AVURLAsset(url: url.appendingPathComponent(name))
            guard let duration = try? await asset.load(.duration).seconds, duration.isFinite else { return 0 }
            return duration
        }
        // Files are looked for by name: the last save may have come before one of them was added.
        func readable(_ name: String) async -> (String, Double)? {
            guard FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path) else { return nil }
            let duration = await length(name)
            return duration > 0.05 ? (name, duration) : nil
        }
        let screen = await readable("screen.mov"), camera = await readable("camera.mov")
        let system = await readable("system.mov"), microphone = await readable("microphone.mov")
        project.media.screen = screen?.0
        project.media.camera = camera?.0
        project.media.system = system?.0
        project.media.microphone = microphone?.0
        if project.kind != .audio, screen == nil { throw RecordError.noFrames }
        project.duration = screen?.1 ?? max(system?.1 ?? 0, microphone?.1 ?? 0)
        guard project.duration > 0.05 else { throw RecordError.noFrames }
        project.isFinished = true
        return project
    }

    /// Copies a video into a new package.
    public static func importVideo(_ source: URL, name: String, into folder: URL, edits: Edits) async throws -> (RecordingPackage, Project) {
        let asset = AVURLAsset(url: source)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform, rate) = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate),
              let duration = try? await asset.load(.duration).seconds, duration > 0.05 else { throw RecordError.unsupportedFile }
        let package = try create(named: name, in: folder)
        do {
            let file = "screen." + (source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased())
            try FileManager.default.copyItem(at: source, to: package.url.appendingPathComponent(file))
            let upright = CGRect(origin: .zero, size: size).applying(transform)
            var project = Project()
            project.name = name
            project.kind = .imported
            project.createdAt = .wholeSecond
            project.duration = duration
            project.pixelWidth = abs(upright.width)
            project.pixelHeight = abs(upright.height)
            project.scale = 1
            project.frameRate = clamp(Int(rate.rounded()), 24, 60)
            project.media.screen = file
            if (try? await asset.loadTracks(withMediaType: .audio).first) != nil { project.media.system = file }
            project.edits = edits
            project.edits.timeline = Timeline(duration: duration)
            project.isFinished = true
            try package.save(project)
            return (package, project)
        } catch {
            try? FileManager.default.removeItem(at: package.url)
            throw error
        }
    }
}
