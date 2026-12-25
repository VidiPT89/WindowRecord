@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

public struct ExportSettings: Codable, Hashable, Sendable {
    public enum Format: String, Codable, Sendable, CaseIterable {
        case mp4, mp4HEVC, movHEVC, movProRes, gif, m4a

        public var fileExtension: String {
            switch self {
            case .mp4, .mp4HEVC: "mp4"
            case .movHEVC, .movProRes: "mov"
            case .gif: "gif"
            case .m4a: "m4a"
            }
        }

        public var hasPicture: Bool { self != .m4a }
    }

    public enum Resolution: String, Codable, Sendable, CaseIterable {
        case original, p2160, p1440, p1080, p720

        public var shortSide: Double? {
            switch self {
            case .original: nil
            case .p2160: 2160
            case .p1440: 1440
            case .p1080: 1080
            case .p720: 720
            }
        }
    }

    public var format: Format = .mp4
    public var resolution: Resolution = .p1080
    public var frameRate = 60
    /// 0...1
    public var quality = 0.6

    public init(format: Format = .mp4, resolution: Resolution = .p1080, frameRate: Int = 60, quality: Double = 0.6) {
        self.format = format
        self.resolution = resolution
        self.frameRate = frameRate
        self.quality = quality
    }

    public static let gifLimit = 60.0
    static let gifRate = 15
    static let gifSide = 960.0

    public func size(for project: Project) -> CGSize {
        let full = project.edits.canvas.size(source: project.pixelSize)
        var scale = resolution.shortSide.map { $0 / min(full.width, full.height) } ?? 1
        if format == .gif { scale = min(scale, Self.gifSide / max(full.width, full.height)) }
        // The H.264 encoder does not go past 4096 pixels.
        if format == .mp4 { scale = min(scale, 4096 / max(full.width, full.height)) }
        // And a narrow strip would grow past what the others can do.
        if format != .mp4, format != .gif { scale = min(scale, max(1, 8192 / max(full.width, full.height))) }
        return CGSize(width: ScreenCoordinates.even(full.width * scale), height: ScreenCoordinates.even(full.height * scale))
    }

    /// Larger than what was recorded: more pixels, no more detail.
    public func enlarges(_ project: Project) -> Bool {
        guard format.hasPicture, format != .gif, let side = resolution.shortSide else { return false }
        let full = project.edits.canvas.size(source: project.pixelSize)
        return side > min(full.width, full.height) + 1
    }

    var effectiveFrameRate: Int { format == .gif ? min(frameRate, Self.gifRate) : frameRate }

    func videoBitRate(_ size: CGSize) -> Double {
        let pixels = size.width * size.height * Double(effectiveFrameRate)
        let factor: Double = switch format {
        case .mp4: lerp(0.03, 0.14, quality)
        case .mp4HEVC, .movHEVC: lerp(0.018, 0.085, quality)
        case .movProRes: 2.36
        case .gif: 1.4
        case .m4a: 0
        }
        return max(format == .m4a ? 0 : 600_000, pixels * factor)
    }

    /// In bytes. Only an estimate: a still screen takes much less.
    public func estimatedSize(for project: Project) -> Int64 {
        let video = format.hasPicture ? videoBitRate(size(for: project)) : 0
        return Int64((video + (format == .gif ? 0 : 192_000)) * prepared(project).outputDuration / 8)
    }

    /// Without a picture there is nowhere to write a title.
    public func prepared(_ project: Project) -> Project {
        guard !format.hasPicture else { return project }
        var copy = project
        copy.edits.opening.visible = false
        copy.edits.closing.visible = false
        return copy
    }
}

public enum ExportPreset: String, CaseIterable, Codable, Sendable {
    case share, best, small, vertical, gif

    public var settings: ExportSettings {
        switch self {
        case .share, .vertical: ExportSettings(format: .mp4, resolution: .p1080, frameRate: 60, quality: 0.6)
        case .best: ExportSettings(format: .movHEVC, resolution: .original, frameRate: 60, quality: 1)
        case .small: ExportSettings(format: .mp4HEVC, resolution: .p720, frameRate: 30, quality: 0.35)
        case .gif: ExportSettings(format: .gif, resolution: .p720, frameRate: 24, quality: 0.6)
        }
    }

    /// The vertical preset also changes the shape of the video.
    public func apply(to project: Project) -> Project {
        guard self == .vertical else { return project }
        var copy = project
        copy.edits.canvas.aspect = .vertical
        copy.edits.canvas.framing = .follow
        return copy
    }
}

public enum Exporter {
    /// Writes the finished video. Cancelling the task deletes the incomplete file.
    /// - Parameter progress: 0...1, from the frames actually written.
    public static func export(_ project: Project, package: RecordingPackage, settings: ExportSettings, to url: URL,
                              renderer: SceneRenderer = .shared, progress: @escaping @Sendable (Double) -> Void) async throws {
        do {
            try await run(settings.prepared(project), package: package, settings: settings, to: url, renderer: renderer, progress: progress)
            try Task.checkCancellation()
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error is CancellationError ? RecordError.cancelled : error
        }
    }

    private static func run(_ project: Project, package: RecordingPackage, settings: ExportSettings, to url: URL,
                            renderer: SceneRenderer, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard !settings.format.hasPicture || (project.hasPicture && project.kind != .image) else { throw RecordError.nothingToExport }
        if settings.format == .gif, project.outputDuration > ExportSettings.gifLimit { throw RecordError.gifTooLong }
        try? FileManager.default.removeItem(at: url)

        let media = await RecordingMedia.open(project, in: package.url)
        var speech: [ClosedRange<Double>] = []
        let edits = project.edits
        if (edits.audio.ducking && media.hasSystemAudio && media.hasMicrophone) || (edits.music.file != nil && edits.music.ducking),
           let name = project.spokenTrack {
            speech = await Waveform.load(package.url.appendingPathComponent(name))?.speech ?? []
        }
        let plan = ScenePlan(project: project, events: package.loadEvents(), packageURL: package.url, rotation: media.rotation)
        let size = settings.size(for: project)
        let scene = try SceneBuilder.build(plan: plan, media: media, size: size, frameRate: settings.effectiveFrameRate, speech: speech, renderer: renderer)
        try Task.checkCancellation()

        let job = try ExportJob(scene: scene, settings: settings, size: size, url: url, progress: progress)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                job.start { continuation.resume(with: $0) }
            }
        } onCancel: {
            job.cancel()
        }
    }
}

/// Reads the composed frames and sound, and writes them.
private final class ExportJob: @unchecked Sendable {
    private let scene: BuiltScene
    private let settings: ExportSettings
    private let size: CGSize
    private let url: URL
    private let progress: @Sendable (Double) -> Void
    private let reader: AVAssetReader
    private var video: AVAssetReaderVideoCompositionOutput?
    private var audio: AVAssetReaderAudioMixOutput?
    private let lock = NSLock()
    private var isCancelled = false

    init(scene: BuiltScene, settings: ExportSettings, size: CGSize, url: URL, progress: @escaping @Sendable (Double) -> Void) throws {
        self.scene = scene
        self.settings = settings
        self.size = size
        self.url = url
        self.progress = progress
        reader = try AVAssetReader(asset: scene.composition)
        reader.timeRange = CMTimeRange(start: .zero, duration: SceneBuilder.time(scene.duration))

        if settings.format.hasPicture, let composition = scene.videoComposition {
            let tracks = scene.composition.tracks(withMediaType: .video)
            let output = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true
            ])
            output.videoComposition = composition
            output.alwaysCopiesSampleData = false
            reader.add(output)
            video = output
        }
        let tracks = scene.composition.tracks(withMediaType: .audio)
        if settings.format != .gif, !tracks.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
            ])
            output.audioMix = scene.audioMix
            output.audioTimePitchAlgorithm = .spectral
            output.alwaysCopiesSampleData = false
            reader.add(output)
            audio = output
        }
        guard video != nil || audio != nil else { throw RecordError.nothingToExport }
    }

    func cancel() { lock.withLock { isCancelled = true } }

    private var cancelled: Bool { lock.withLock { isCancelled } }

    func start(_ completion: @escaping @Sendable (Result<Void, any Error>) -> Void) {
        DispatchQueue(label: "dev.ividi.WindowRecord.export", qos: .userInitiated).async { [self] in
            do {
                guard reader.startReading() else { throw RecordError.exportFailed(reader.error?.localizedDescription ?? "reader") }
                if settings.format == .gif { try writeGIF() } else { try writeMovie() }
                progress(1)
                completion(.success(()))
            } catch {
                reader.cancelReading()
                completion(.failure(cancelled ? CancellationError() : error))
            }
        }
    }

    // MARK: Movie

    private func writeMovie() throws {
        let type: AVFileType = switch settings.format {
        case .mp4, .mp4HEVC: .mp4
        case .m4a: .m4a
        default: .mov
        }
        nonisolated(unsafe) let writer = try AVAssetWriter(outputURL: url, fileType: type)
        writer.shouldOptimizeForNetworkUse = true
        var pumps: [(AVAssetReaderOutput, AVAssetWriterInput)] = []
        if let video {
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings())
            input.expectsMediaDataInRealTime = false
            input.mediaTimeScale = SceneBuilder.timescale
            guard writer.canAdd(input) else { throw RecordError.exportFailed("video") }
            writer.add(input)
            pumps.append((video, input))
        }
        if let audio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000
            ])
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw RecordError.exportFailed("sound") }
            writer.add(input)
            pumps.append((audio, input))
        }
        guard writer.startWriting() else { throw RecordError.exportFailed(writer.error?.localizedDescription ?? "writer") }
        writer.startSession(atSourceTime: .zero)

        let group = DispatchGroup()
        for (index, (output, input)) in pumps.enumerated() {
            group.enter()
            let queue = DispatchQueue(label: "dev.ividi.WindowRecord.export.\(index)", qos: .userInitiated)
            nonisolated(unsafe) let output = output, input = input
            nonisolated(unsafe) var isDone = false
            input.requestMediaDataWhenReady(on: queue) { [self] in
                while !isDone, input.isReadyForMoreMediaData {
                    if cancelled || writer.status != .writing { isDone = true } else if let sample = output.copyNextSampleBuffer() {
                        if !input.append(sample) { isDone = true }
                        if index == 0 { report(CMSampleBufferGetPresentationTimeStamp(sample)) }
                    } else {
                        isDone = true
                    }
                    if isDone {
                        input.markAsFinished()
                        group.leave()
                    }
                }
            }
        }
        group.wait()
        if cancelled {
            writer.cancelWriting()
            throw CancellationError()
        }
        guard reader.status != .failed else {
            writer.cancelWriting()
            throw RecordError.exportFailed(reader.error?.localizedDescription ?? "reader")
        }
        writer.endSession(atSourceTime: SceneBuilder.time(scene.duration))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw RecordError.exportFailed(writer.error?.localizedDescription ?? "writer") }
    }

    private func report(_ time: CMTime) {
        guard time.isNumeric, scene.duration > 0 else { return }
        progress(clamp(time.seconds / scene.duration, 0, 0.99))
    }

    private func videoSettings() -> [String: Any] {
        let codec: AVVideoCodecType = switch settings.format {
        case .mp4: .h264
        case .movProRes: .proRes422
        default: .hevc
        }
        var result: [String: Any] = [
            AVVideoCodecKey: codec, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        ]
        if codec != .proRes422 {
            result[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: Int(settings.videoBitRate(size)),
                                                       AVVideoExpectedSourceFrameRateKey: settings.frameRate,
                                                       AVVideoMaxKeyFrameIntervalDurationKey: 2]
        }
        return result
    }

    // MARK: GIF

    private func writeGIF() throws {
        guard let video else { throw RecordError.nothingToExport }
        let rate = settings.effectiveFrameRate
        let count = max(1, Int((scene.duration * Double(rate)).rounded()))
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw RecordError.exportFailed("gif")
        }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 1 / Double(rate)]] as CFDictionary
        var written = 0
        var last: CGImage?
        while written < count, let sample = video.copyNextSampleBuffer() {
            if cancelled { throw CancellationError() }
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            try autoreleasepool {
                guard let image = Self.copy(buffer) else { throw RecordError.exportFailed("gif") }
                CGImageDestinationAddImage(destination, image, frame)
                last = image
            }
            written += 1
            progress(Double(written) / Double(count) * 0.9)
        }
        // The file was promised a number of frames, and rounding can leave it one short.
        while written > 0, written < count, let last {
            CGImageDestinationAddImage(destination, last, frame)
            written += 1
        }
        guard reader.status != .failed, written > 0 else { throw RecordError.exportFailed(reader.error?.localizedDescription ?? "gif") }
        guard CGImageDestinationFinalize(destination) else { throw RecordError.exportFailed("gif") }
    }

    private static func copy(_ buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: SceneRenderer.colorSpace,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return context?.makeImage()
    }
}
