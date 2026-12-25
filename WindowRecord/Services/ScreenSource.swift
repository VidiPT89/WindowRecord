import AppKit
import RecordCore
@preconcurrency import ScreenCaptureKit

/// Records a display, a window, an area or an app, and the sound of the system.
final class ScreenSource: NSObject, CaptureSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Options: Sendable {
        var frameRate: Int
        var systemAudio: Bool
        var hidesDesktopIcons: Bool
        var excludedApps: Set<String>
    }

    enum Subject: Sendable {
        case display(CGDirectDisplayID)
        case window(CGWindowID)
        /// Points, from the top left of the display.
        case area(CGDirectDisplayID, CGRect)
        case app(pid_t, CGDirectDisplayID)
        /// Only the sound of the system.
        case sound
    }

    private let subject: Subject
    private let options: Options
    private let queue = DispatchQueue(label: "dev.ividi.WindowRecord.capture", qos: .userInteractive)
    private let lock = NSLock()
    private var stream: SCStream?
    private var sink: (any CaptureSink)?
    private var filled = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var refresh: Task<Void, Never>?

    init(_ subject: Subject, options: Options) {
        self.subject = subject
        self.options = options
    }

    /// The part of the frame the content fills. Changes when a window changes shape.
    var frameRect: CGRect { lock.withLock { filled } }

    /// Looks the subject up and works out how large the video will be.
    func prepare() async throws -> (pixels: CGSize, scale: Double) {
        let filter = try await makeFilter()
        let scale = CGFloat(filter.pointPixelScale)
        let points: CGSize = if case .area(_, let rect) = subject { rect.size } else { filter.contentRect.size }
        let pixels = ScreenCoordinates.pixelSize(points: points, scale: scale)

        let configuration = SCStreamConfiguration()
        configuration.width = Int(pixels.width)
        configuration.height = Int(pixels.height)
        if case .area(_, let rect) = subject { configuration.sourceRect = rect }
        if case .sound = subject {
            configuration.width = 2
            configuration.height = 2
        }
        configuration.scalesToFit = true
        // The pointer is recorded as data and drawn later.
        configuration.showsCursor = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.frameRate))
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorSpaceName = CGColorSpace.itur_709
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.queueDepth = 8
        if case .window = subject { configuration.ignoreShadowsSingleWindow = true }
        configuration.capturesAudio = options.systemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        if case .sound = subject {} else { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) }
        if options.systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        self.stream = stream
        return (pixels, Double(scale))
    }

    /// One picture instead of a recording.
    func still() async throws -> (CGImage, Double) {
        let filter = try await makeFilter()
        let points: CGSize = if case .area(_, let rect) = subject { rect.size } else { filter.contentRect.size }
        let pixels = ScreenCoordinates.pixelSize(points: points, scale: CGFloat(filter.pointPixelScale))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(pixels.width)
        configuration.height = Int(pixels.height)
        if case .area(_, let rect) = subject { configuration.sourceRect = rect }
        if case .window = subject { configuration.ignoreShadowsSingleWindow = true }
        configuration.showsCursor = false
        return (try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration), Double(filter.pointPixelScale))
    }

    func start(into sink: any CaptureSink) async throws {
        self.sink = sink
        try await stream?.startCapture()
        guard options.hidesDesktopIcons else { return }
        // Finder windows opened later have to be let back in.
        refresh = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, let filter = try? await makeFilter() else { continue }
                try? await stream?.updateContentFilter(filter)
            }
        }
    }

    func stop() async {
        refresh?.cancel()
        try? await stream?.stopCapture()
        stream = nil
        sink = nil
    }

    private func makeFilter() async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        func display(_ id: CGDirectDisplayID) throws -> SCDisplay {
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw RecordError.noFrames }
            return display
        }
        switch subject {
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else { throw RecordError.noFrames }
            return SCContentFilter(desktopIndependentWindow: window)
        case .app(let pid, let id):
            guard let app = content.applications.first(where: { $0.processID == pid }) else { throw RecordError.noFrames }
            return SCContentFilter(display: try display(id), including: [app], exceptingWindows: [])
        case .sound:
            guard let first = content.displays.first else { throw RecordError.noFrames }
            return SCContentFilter(display: first, excludingApplications: [], exceptingWindows: [])
        case .display(let id), .area(let id, _):
            // This app is never part of the recording: the floating bar and the drawings belong to it.
            let own = ProcessInfo.processInfo.processIdentifier
            var excluded = content.applications.filter { $0.processID == own || options.excludedApps.contains($0.bundleIdentifier) }
            var kept: [SCWindow] = []
            if options.hidesDesktopIcons, let finder = content.applications.first(where: { $0.bundleIdentifier == "com.apple.finder" }), !excluded.contains(finder) {
                excluded.append(finder)
                kept = content.windows.filter { $0.owningApplication?.processID == finder.processID && $0.windowLayer >= 0 }
            }
            return SCContentFilter(display: try display(id), excludingApplications: excluded, exceptingWindows: kept)
        }
    }

    // MARK: Stream

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let sink, buffer.isValid else { return }
        guard type == .screen else {
            if type == .audio { sink.sound(.system, buffer) }
            return
        }
        guard let list = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]], let info = list.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete, let frame = buffer.imageBuffer else { return }
        if case .window = subject, let dictionary = info[.contentRect] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: dictionary),
           let scale = info[.scaleFactor] as? Double, rect.width > 0 {
            let width = Double(CVPixelBufferGetWidth(frame)), height = Double(CVPixelBufferGetHeight(frame))
            lock.withLock {
                filled = CGRect(x: rect.minX * scale / width, y: rect.minY * scale / height, width: min(1, rect.width * scale / width), height: min(1, rect.height * scale / height))
            }
        }
        sink.screen(frame, at: buffer.presentationTimeStamp.seconds)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let code = (error as? SCStreamError)?.code
        sink?.sourceEnded(code == .userDeclined ? .permissionRevoked : .sourceGone)
    }
}
