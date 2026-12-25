@preconcurrency import AVFoundation

/// Where every capture source, real or demo, delivers what it gets. Times are host clock seconds.
public protocol CaptureSink: AnyObject, Sendable {
    func screen(_ frame: CVPixelBuffer, at host: Double)
    func camera(_ frame: CVPixelBuffer, at host: Double)
    func sound(_ track: SoundTrack, _ buffer: CMSampleBuffer)
    func event(_ event: RecordedEvent, at host: Double)
    /// The source cannot go on: the display was unplugged, the window closed, permission was withdrawn.
    func sourceEnded(_ reason: CaptureEnd)
}

public enum SoundTrack: Sendable { case system, microphone }

public enum CaptureEnd: Equatable, Sendable {
    case sourceGone, permissionRevoked, failed(String)
}

public protocol CaptureSource: AnyObject, Sendable {
    func start(into sink: any CaptureSink) async throws
    func stop() async
}

public struct RecordingStatus: Equatable, Sendable {
    public var elapsed: Double = 0
    public var microphoneLevel: Double = 0
    public var droppedFrames = 0

    public init() {}
}

/// Writes a recording as it happens. Each source has its own file, so none can spoil another.
///
/// Movies are written in fragments, and events line by line: after a crash everything but the last
/// moments can still be read.
public final class RecordingWriter: CaptureSink, @unchecked Sendable {
    static let fragment = CMTime(seconds: 2, preferredTimescale: 600)
    /// A still screen sends no frames. The last one is repeated so the file keeps growing.
    static let heartbeat = 1.0

    public let package: RecordingPackage
    /// Called once, on a background queue, when the source cannot go on.
    public var onEnd: (@Sendable (CaptureEnd) -> Void)?

    private let queue = DispatchQueue(label: "dev.ividi.WindowRecord.writer", qos: .userInitiated)
    private let lock = NSLock()
    private var project: Project
    private var clock = RecordingClock()
    private var status = RecordingStatus()
    private var pendingFrames = 0
    /// Host clock seconds between which the microphone is written as silence. The end is open while it is muted.
    private var muted: ClosedRange<Double>?

    private var screen: PictureFile?
    private var camera: PictureFile?
    private var system: SoundFile?
    private var microphone: SoundFile?
    private var events: FileHandle?
    /// What happened before the start or during a pause, and still matters when the recording goes on.
    private var held: [RecordedEvent] = []
    private var isClosed = false
    /// Which source decides when the recording starts.
    private let leader: Leader

    private enum Leader { case screen, sound }

    /// Media made by the app instead of captured: waits for the encoder, so no frame is ever dropped.
    private let isOffline: Bool

    /// - Parameter bitsPerPixel: quality of the picture.
    public init(package: RecordingPackage, project: Project, bitsPerPixel: Double = 0.12, isOffline: Bool = false) throws {
        self.isOffline = isOffline
        self.package = package
        self.project = project
        leader = project.kind == .audio ? .sound : .screen
        if project.kind != .audio {
            self.project.media.screen = "screen.mov"
            screen = PictureFile(url: package.url.appendingPathComponent("screen.mov"), size: project.pixelSize, frameRate: project.frameRate, bitsPerPixel: bitsPerPixel)
        }
        try package.save(self.project)
        let url = package.eventsURL
        FileManager.default.createFile(atPath: url.path, contents: nil)
        events = try FileHandle(forWritingTo: url)
    }

    public var currentStatus: RecordingStatus {
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        return lock.withLock {
            var copy = status
            copy.elapsed = clock.elapsed(now)
            return copy
        }
    }

    /// Time in the recording right now, or `nil` before it starts and during a pause.
    public func mediaTime(at host: Double) -> Double? { lock.withLock { clock.mediaTime(host) } }

    // MARK: Sources

    public func screen(_ frame: CVPixelBuffer, at host: Double) {
        picture(frame, at: host, isScreen: true)
    }

    public func camera(_ frame: CVPixelBuffer, at host: Double) {
        picture(frame, at: host, isScreen: false)
    }

    private func picture(_ frame: CVPixelBuffer, at host: Double, isScreen: Bool) {
        // Never makes the capture wait. If the encoder is behind, the frame is counted and dropped.
        let accepted = lock.withLock { () -> Bool in
            guard isOffline || pendingFrames < 6 else {
                status.droppedFrames += 1
                return false
            }
            pendingFrames += 1
            return true
        }
        guard accepted else { return }
        nonisolated(unsafe) let frame = frame
        let work: @Sendable () -> Void = { [self] in
            defer { lock.withLock { pendingFrames -= 1 } }
            guard !isClosed else { return }
            if isScreen, leader == .screen { start(at: host) }
            guard let time = mediaTime(at: host) else { return }
            if !isScreen, camera == nil {
                let size = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
                camera = PictureFile(url: package.url.appendingPathComponent("camera.mov"), size: size, frameRate: 30, bitsPerPixel: 0.12)
                project.media.camera = "camera.mov"
                try? package.save(project)
            }
            let file = isScreen ? screen : camera
            if isOffline { file?.waitUntilReady() }
            if file?.append(frame, at: time) == false { lock.withLock { status.droppedFrames += 1 } }
            if isScreen { check(file) } else { beat(time) }
        }
        if isOffline { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    public func sound(_ track: SoundTrack, _ buffer: CMSampleBuffer) {
        let host = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        guard let (samples, rate, channels) = AudioSamples.read(buffer) else { return }
        // Silence instead of nothing, so that the voice after it stays in its place.
        let isMuted = track == .microphone && lock.withLock { muted?.contains(host) == true }
        let heard = isMuted ? [Float](repeating: 0, count: samples.count) : samples
        let level = AudioSamples.level(heard)
        queue.async { [self] in
            guard !isClosed else { return }
            if track == .microphone { lock.withLock { status.microphoneLevel = level } }
            if leader == .sound { start(at: host) }
            guard let time = mediaTime(at: host) else { return }
            var file = track == .system ? system : microphone
            if file == nil {
                let name = track == .system ? "system.mov" : "microphone.mov"
                file = SoundFile(url: package.url.appendingPathComponent(name), rate: rate, channels: min(channels, 2))
                if track == .system { system = file; project.media.system = name } else { microphone = file; project.media.microphone = name }
                try? package.save(project)
            }
            // Interfaces with many inputs: the first two are kept.
            let kept = channels <= 2 ? heard : (0..<(heard.count / channels)).flatMap { [heard[$0 * channels], heard[$0 * channels + 1]] }
            file?.append(kept, rate: rate, at: time)
            beat(time)
        }
    }

    public func event(_ event: RecordedEvent, at host: Double) {
        queue.async { [self] in
            guard !isClosed else { return }
            guard let time = mediaTime(at: host) else { return hold(event) }
            var event = event
            event.t = time
            if var stroke = event.stroke {
                // Points drawn during a pause do not exist in the recording.
                let kept = zip(stroke.points, stroke.times).compactMap { point, host in mediaTime(at: host).map { (point, $0) } }
                guard !kept.isEmpty else { return }
                stroke.points = kept.map(\.0)
                stroke.times = kept.map(\.1)
                event.stroke = stroke
                event.t = stroke.start
            }
            write(event)
        }
    }

    public func sourceEnded(_ reason: CaptureEnd) {
        queue.async { [self] in
            guard !isClosed, let onEnd else { return }
            self.onEnd = nil
            onEnd(reason)
        }
    }

    // MARK: Control

    public func pause(at host: Double) { lock.withLock { clock.pause(at: host) } }

    public func resume(at host: Double) {
        lock.withLock { clock.resume(at: host) }
        queue.async { [self] in if !isClosed, let time = mediaTime(at: host) { writeHeld(at: time) } }
    }

    /// Nothing said while it is muted reaches the disk, not even what was still on its way when it was turned on again.
    public func setMicrophoneMuted(_ isMuted: Bool, at host: Double) {
        lock.withLock {
            if isMuted { muted = 0...(.infinity) } else if let start = muted?.lowerBound { muted = start...max(start, host) }
        }
    }

    /// Closes every file and returns the finished project.
    public func finish(at host: Double) async throws -> Project {
        let (files, end): ([MediaFile], Double) = await withCheckedContinuation { continuation in
            queue.async { [self] in
                isClosed = true
                let end = lock.withLock { clock.elapsed(host) }
                try? events?.close()
                screen?.finish(at: end)
                camera?.finish(at: end)
                system?.finish(at: end)
                microphone?.finish(at: end)
                continuation.resume(returning: (openFiles, end))
            }
        }
        for file in files { await file.close() }
        guard end > 0.05, files.contains(where: { $0.hasContent }) else { throw RecordError.noFrames }
        if let screen, let message = screen.failure { throw RecordError.writerFailed(message) }

        var result = queue.sync { project }
        result.duration = end
        result.isFinished = true
        return result
    }

    /// Stops writing without finishing anything. The package is about to be deleted.
    public func cancel() {
        queue.sync {
            isClosed = true
            try? events?.close()
            openFiles.forEach { $0.cancel() }
        }
    }

    // MARK: Inside the queue

    private var openFiles: [any MediaFile] {
        let files: [(any MediaFile)?] = [screen, camera, system, microphone]
        return files.compactMap { $0 }
    }

    private func start(at host: Double) {
        let isFirst = lock.withLock { () -> Bool in
            guard clock.zero == nil else { return false }
            clock.start(at: host)
            return true
        }
        if isFirst { writeHeld(at: 0) }
    }

    /// Only the last of each kind counts. Clicks and keys are not kept: they belong to what is not recorded.
    private func hold(_ event: RecordedEvent) {
        guard [.move, .geometry, .cursor, .clear].contains(event.kind) else { return }
        held.removeAll { $0.kind == event.kind }
        held.append(event)
    }

    private func writeHeld(at time: Double) {
        for var event in held {
            event.t = time
            write(event)
        }
        held = []
    }

    private func beat(_ time: Double) {
        guard let screen, let last = screen.lastTime, time - last > Self.heartbeat else { return }
        screen.repeatLast(at: time)
        check(screen)
    }

    private func check(_ file: PictureFile?) {
        guard let message = file?.failure else { return }
        sourceEnded(.failed(message))
    }

    private func write(_ event: RecordedEvent) {
        guard var line = try? JSONEncoder().encode(event) else { return }
        line.append(0x0A)
        try? events?.write(contentsOf: line)
    }
}

// MARK: - Files

private protocol MediaFile: AnyObject {
    var hasContent: Bool { get }
    func close() async
    func cancel()
}

private final class PictureFile: MediaFile, @unchecked Sendable {
    private let writer: AVAssetWriter?
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let frameRate: Int
    private var last: CVPixelBuffer?
    private(set) var lastTime: Double?
    private var openError: String?

    init(url: URL, size: CGSize, frameRate: Int, bitsPerPixel: Double) {
        self.frameRate = frameRate
        // H.264 hardware encoders stop at 4096 pixels.
        let codec: AVVideoCodecType = max(size.width, size.height) > 4096 ? .hevc : .h264
        let rate = clamp(size.width * size.height * Double(frameRate) * bitsPerPixel, 2_000_000, 120_000_000)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: Int(rate),
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalDurationKey: 1,
            AVVideoAllowFrameReorderingKey: false
        ]
        if codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: compression
        ])
        input.expectsMediaDataInRealTime = true
        input.mediaTimeScale = SceneBuilder.timescale
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            writer.movieFragmentInterval = RecordingWriter.fragment
            writer.add(input)
            self.writer = writer
            if writer.startWriting() { writer.startSession(atSourceTime: .zero) } else { openError = writer.error?.localizedDescription ?? "writer" }
        } catch {
            writer = nil
            openError = error.localizedDescription
        }
    }

    var hasContent: Bool { lastTime != nil }

    var failure: String? {
        openError ?? (writer?.status == .failed ? writer?.error?.localizedDescription ?? "writer" : nil)
    }

    /// False when the frame had to be dropped.
    @discardableResult func append(_ frame: CVPixelBuffer, at time: Double) -> Bool {
        guard writer?.status == .writing else { return false }
        if let lastTime, time - lastTime < 0.001 { return true }
        last = frame
        guard input.isReadyForMoreMediaData, adaptor.append(frame, withPresentationTime: SceneBuilder.time(time)) else { return false }
        lastTime = time
        return true
    }

    func waitUntilReady() {
        for _ in 0..<500 where !input.isReadyForMoreMediaData && writer?.status == .writing { usleep(1000) }
    }

    func repeatLast(at time: Double) {
        if let last { append(last, at: time) }
    }

    /// Holds the last frame until the end, so picture and sound last the same.
    func finish(at end: Double) {
        guard let writer, writer.status == .writing else { return }
        if let last, let lastTime {
            let time = end - 1 / Double(frameRate)
            if time > lastTime + 0.001 {
                waitUntilReady()
                append(last, at: time)
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: SceneBuilder.time(end))
        last = nil
    }

    func close() async {
        guard let writer, writer.status == .writing else { return }
        await writer.finishWriting()
    }

    func cancel() {
        if writer?.status == .writing { writer?.cancelWriting() }
    }
}

private final class SoundFile: MediaFile, @unchecked Sendable {
    private let writer: AVAssetWriter?
    private let input: AVAssetWriterInput
    private var aligner: AudioAligner

    init(url: URL, rate: Double, channels: Int) {
        aligner = AudioAligner(sampleRate: rate, channels: channels)
        // AAC only accepts a few combinations of rate and bit rate. 64 kbit/s for each channel is one of them.
        let encodedRate = [44_100.0, 48_000].contains(rate) ? rate : 48_000
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: encodedRate, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 96_000 * channels
        ])
        input.expectsMediaDataInRealTime = true
        // A QuickTime movie, because M4A cannot be written in fragments.
        writer = try? AVAssetWriter(outputURL: url, fileType: .mov)
        writer?.movieFragmentInterval = RecordingWriter.fragment
        writer?.add(input)
        if writer?.startWriting() == true { writer?.startSession(atSourceTime: .zero) }
    }

    var hasContent: Bool { aligner.frames > 0 }

    func append(_ samples: [Float], rate: Double, at time: Double) {
        guard writer?.status == .writing, rate == aligner.sampleRate, input.isReadyForMoreMediaData else { return }
        // If the encoder was not ready, the next buffer finds the gap and fills it.
        write { $0.align(samples, at: time) }
    }

    private func write(_ make: (inout AudioAligner) -> [Float]) {
        let start = aligner.frames
        let output = make(&aligner)
        let step = Int(aligner.sampleRate) * aligner.channels
        var offset = 0
        while offset < output.count {
            let part = Array(output[offset..<min(offset + step, output.count)])
            if let buffer = AudioSamples.make(part, rate: aligner.sampleRate, channels: aligner.channels, startFrame: start + offset / aligner.channels) {
                for _ in 0..<50 where !input.isReadyForMoreMediaData { usleep(2000) }
                if input.isReadyForMoreMediaData { input.append(buffer) }
            }
            offset += step
        }
    }

    func finish(at end: Double) {
        guard writer?.status == .writing else { return }
        write { $0.pad(to: end) }
        input.markAsFinished()
        writer?.endSession(atSourceTime: SceneBuilder.time(end))
    }

    func close() async {
        guard let writer, writer.status == .writing else { return }
        await writer.finishWriting()
    }

    func cancel() {
        if writer?.status == .writing { writer?.cancelWriting() }
    }
}
