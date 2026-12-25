@preconcurrency import AVFoundation
import CoreImage

/// Makes the picture, the sound and the pointer of a pretend recording. Nothing on the real screen is read.
public final class DemoSource: CaptureSource, @unchecked Sendable {
    public enum Picture: Sendable { case screen, camera, none }

    public struct Options: Sendable {
        public var picture = Picture.screen
        public var scene: DemoScene
        public var camera: Bool
        public var microphone: Bool
        public var system: Bool
        public var frameRate: Int

        public init(scene: DemoScene = .poster, camera: Bool = false, microphone: Bool = false, system: Bool = true, frameRate: Int = 30) {
            self.scene = scene
            self.camera = camera
            self.microphone = microphone
            self.system = system
            self.frameRate = frameRate
        }
    }

    public static let pixelSize = CGSize(width: 1920, height: 1200)
    public static let cameraSize = CGSize(width: 960, height: 720)
    static let audioRate = 48_000.0

    private let options: Options
    private let size: CGSize
    private let queue = DispatchQueue(label: "dev.ividi.WindowRecord.demo", qos: .userInitiated)
    private var timer: (any DispatchSourceTimer)?
    private var started = 0.0
    private var audioFrame = 0
    private var last = 0.0

    public init(options: Options, size: CGSize = DemoSource.pixelSize) {
        self.options = options
        self.size = size
    }

    /// Plays in real time, starting over when the script ends.
    public func start(into sink: any CaptureSink) async throws {
        queue.sync {
            started = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1 / Double(options.frameRate))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds - started
                deliver(until: now, base: started, to: sink)
            }
            self.timer = timer
            timer.resume()
        }
    }

    public func stop() async {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
    }

    private func deliver(until now: Double, base: Double, to sink: any CaptureSink) {
        let time = now.truncatingRemainder(dividingBy: DemoScene.duration)
        switch options.picture {
        case .screen: if let buffer = Self.screen(options.scene, at: time, size: size) { sink.screen(buffer, at: base + now) }
        case .camera: if let buffer = Self.camera(at: now) { sink.screen(buffer, at: base + now) }
        case .none: break
        }
        if options.picture == .screen { for event in options.scene.events(from: min(last.truncatingRemainder(dividingBy: DemoScene.duration), time), to: time) {
            sink.event(event, at: base + now - time + event.t)
        } }
        if options.camera, let buffer = Self.camera(at: now) { sink.camera(buffer, at: base + now) }
        deliverSound(until: now, base: base, to: sink)
        last = now
    }

    private func deliverSound(until now: Double, base: Double, to sink: any CaptureSink) {
        let end = Int(now * Self.audioRate)
        guard end > audioFrame else { return }
        for (track, isOn) in [(SoundTrack.system, options.system), (.microphone, options.microphone)] where isOn {
            let samples = (audioFrame..<end).map { Self.sample(track, at: Double($0) / Self.audioRate) }
            if let buffer = AudioSamples.make(samples, rate: Self.audioRate, channels: 1, startFrame: 0) {
                var moved: CMSampleBuffer?
                var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(Self.audioRate)),
                                                presentationTimeStamp: CMTime(seconds: base + Double(audioFrame) / Self.audioRate, preferredTimescale: 1_000_000_000),
                                                decodeTimeStamp: .invalid)
                CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &moved)
                if let moved { sink.sound(track, moved) }
            }
        }
        audioFrame = end
    }

    // MARK: Ready-made recordings

    /// Writes a whole demo recording as fast as the Mac allows.
    public static func make(_ scene: DemoScene, name: String, in folder: URL, size: CGSize = pixelSize, duration: Double = DemoScene.duration,
                            frameRate: Int = 30, camera: Bool = true, microphone: Bool = true, edits: Edits = Edits()) async throws -> (RecordingPackage, Project) {
        let package = try RecordingPackage.create(named: name, in: folder)
        do {
            var project = Project()
            project.name = package.url.deletingPathExtension().lastPathComponent
            project.kind = .display
            project.isDemo = true
            project.createdAt = .wholeSecond
            project.pixelWidth = size.width
            project.pixelHeight = size.height
            project.scale = size.height / DemoScene.size.height
            project.frameRate = frameRate
            let writer = try RecordingWriter(package: package, project: project, isOffline: true)
            let source = DemoSource(options: Options(scene: scene, camera: camera, microphone: microphone, frameRate: frameRate), size: size)
            let base = 1000.0
            for index in 0..<Int(duration * Double(frameRate)) {
                try Task.checkCancellation()
                autoreleasepool { source.deliver(until: Double(index) / Double(frameRate), base: base, to: writer) }
            }
            source.deliverSound(until: duration, base: base, to: writer)
            project = try await writer.finish(at: base + duration)
            project.edits = edits
            project.edits.timeline = Timeline(duration: project.duration)
            project.edits.zooms = AutoZoom.blocks(clicks: package.loadEvents().clicks, duration: project.duration)
            try package.save(project)
            await package.writeThumbnail(project)
            return (package, project)
        } catch {
            try? FileManager.default.removeItem(at: package.url)
            throw error
        }
    }

    // MARK: Pictures

    static func buffer(_ size: CGSize, _ draw: (CGContext) -> Void) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: SceneRenderer.colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        // Count from the top left.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        draw(context)
        SceneRenderer.tag(buffer)
        return buffer
    }

    static func screen(_ scene: DemoScene, at time: Double, size: CGSize) -> CVPixelBuffer? {
        buffer(size) { context in
            context.scaleBy(x: size.width / DemoScene.size.width, y: size.height / DemoScene.size.height)
            scene.draw(in: context, at: time)
        }
    }

    /// A still of a demo screen, for pickers and samples.
    public static func still(_ scene: DemoScene, at time: Double = 5, width: Int = 960) -> CGImage? {
        let size = CGSize(width: width, height: width * 5 / 8)
        guard let context = CGContext(data: nil, width: width, height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: size.width / DemoScene.size.width, y: -size.height / DemoScene.size.height)
        scene.draw(in: context, at: time)
        return context.makeImage()
    }

    /// The demo screen as it moves, with its pointer. For showing what a demo recording is recording.
    public static func drawScene(_ scene: DemoScene, in context: CGContext, size: CGSize, at time: Double) {
        let time = time.truncatingRemainder(dividingBy: DemoScene.duration)
        context.saveGState()
        context.scaleBy(x: size.width / DemoScene.size.width, y: size.height / DemoScene.size.height)
        scene.draw(in: context, at: time)
        let pointer = scene.pointer(at: time)
        if let arrow = CursorArt.make(.arrow, pixels: 96) {
            let side = 44.0, tip = CursorArt.hotspot(.arrow)
            context.translateBy(x: pointer.x - tip.x * side, y: pointer.y - tip.y * side + side)
            context.scaleBy(x: 1, y: -1)
            context.draw(arrow, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        context.restoreGState()
    }

    /// A simple figure that sways and blinks in place of a real camera.
    static func camera(at time: Double) -> CVPixelBuffer? {
        buffer(cameraSize) { drawFigure(in: $0, at: time) }
    }

    /// Where the figure is, in white. It is a drawing, and only people are found in a picture.
    static func figureMask(at time: Double) -> CIImage? {
        buffer(cameraSize) { context in
            DemoArt(context: context).fill(CGRect(origin: .zero, size: cameraSize), RGB(0, 0, 0), corners: 0)
            drawPerson(in: context, at: time, silhouette: RGB(1, 1, 1))
        }.map { CIImage(cvPixelBuffer: $0, options: [.colorSpace: NSNull()]) }
    }

    public static func drawFigure(in context: CGContext, at time: Double) {
        let art = DemoArt(context: context)
        art.fill(CGRect(x: 0, y: 0, width: 960, height: 720), RGB(hex: 0xF3C9A5), corners: 0)
        art.circle(CGPoint(x: 700, y: 210), radius: 250, RGB(hex: 0xF7DCC0))
        drawPerson(in: context, at: time)
    }

    private static func drawPerson(in context: CGContext, at time: Double, silhouette: RGB? = nil) {
        let art = DemoArt(context: context)
        let sway = sin(time * 1.3) * 14, nod = sin(time * 2.1) * 6
        art.fill(CGRect(x: 230 + sway * 0.4, y: 520, width: 500, height: 420), silhouette ?? RGB(hex: 0x2F62D9), corners: 190)
        art.fill(CGRect(x: 425 + sway * 0.7, y: 420, width: 110, height: 150), silhouette ?? RGB(hex: 0xB9714D), corners: 50)
        art.fill(CGRect(x: 338 + sway, y: 138 + nod, width: 284, height: 330), silhouette ?? RGB(hex: 0xC98560), corners: 140)
        art.fill(CGRect(x: 320 + sway, y: 112 + nod, width: 320, height: 150), silhouette ?? RGB(hex: 0x2B1B22), corners: 75)
        if silhouette != nil { return }
        let blink = time.truncatingRemainder(dividingBy: 3.4) < 0.13 ? 3.0 : 20
        for x in [418.0, 542] { art.fill(CGRect(x: x - 9 + sway * 1.2, y: 322 + nod - blink / 2, width: 18, height: blink), RGB(hex: 0x2B1B22), corners: 9) }
        let talk = 8 + abs(sin(time * 7.3) * sin(time * 1.9)) * 24
        art.fill(CGRect(x: 446 + sway * 1.2, y: 396 + nod, width: 68, height: talk), RGB(hex: 0x7A2E2A), corners: 12)
    }

    /// How loud the pretend microphone is at a moment.
    public static func microphoneLevel(at time: Double) -> Double {
        AudioSamples.level((0..<960).map { sample(.microphone, at: time + Double($0) / audioRate) })
    }

    /// A quiet arpeggio for the system, and a hum with the rhythm of speech for the microphone.
    static func sample(_ track: SoundTrack, at time: Double) -> Float {
        switch track {
        case .system:
            let notes = [220.0, 277.18, 329.63, 440, 329.63, 277.18]
            let step = Int(time / 0.4), local = time.truncatingRemainder(dividingBy: 0.4)
            let note = notes[step % notes.count]
            return Float((sin(2 * .pi * note * time) + 0.3 * sin(4 * .pi * note * time)) * exp(-local * 6) * min(1, local * 200) * 0.14)
        case .microphone:
            let phrase = time.truncatingRemainder(dividingBy: 4)
            guard phrase > 0.6, phrase < 2.9 else { return 0 }
            let syllable = pow(abs(sin(time * 9)), 1.5)
            let voice = sin(2 * .pi * 146 * time) + 0.5 * sin(2 * .pi * 292 * time) + 0.25 * sin(2 * .pi * 730 * time)
            return Float(voice * syllable * 0.16)
        }
    }
}
