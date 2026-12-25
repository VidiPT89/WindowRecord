@preconcurrency import AVFoundation
import RecordCore

struct DeviceItem: Identifiable, Hashable {
    var id: String
    var name: String

    static var cameras: [DeviceItem] { list([.builtInWideAngleCamera, .external, .continuityCamera], .video) }
    static var microphones: [DeviceItem] { list([.microphone, .external], .audio) }

    private static func list(_ types: [AVCaptureDevice.DeviceType], _ media: AVMediaType) -> [DeviceItem] {
        AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: media, position: .unspecified).devices.map { DeviceItem(id: $0.uniqueID, name: $0.localizedName) }
    }
}

/// A camera or a microphone. The session runs while it is shown or recorded, and only then.
final class DeviceFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Kind { case camera, microphone }

    let kind: Kind
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dev.ividi.WindowRecord.device", qos: .userInitiated)
    private let lock = NSLock()
    private var sink: (any CaptureSink)?
    private var becomesScreen = false
    private var lastLevel = 0.0
    private var currentID: String?

    init(_ kind: Kind) { self.kind = kind }

    /// The device in use, even after it is unplugged.
    var deviceID: String? { lock.withLock { currentID } }

    /// How loud the microphone is right now, 0...1.
    var level: Double { lock.withLock { lastLevel } }

    /// Starts, or moves to another device. Returns the size of the picture for a camera.
    @discardableResult
    func start(deviceID: String?) async -> CGSize? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: configure(deviceID)) }
        }
    }

    func stop() {
        queue.async { [self] in
            session.stopRunning()
            lock.withLock { lastLevel = 0 }
        }
    }

    /// - Parameter asScreen: the camera is the whole recording.
    func send(to sink: (any CaptureSink)?, asScreen: Bool = false) {
        lock.withLock {
            self.sink = sink
            becomesScreen = asScreen
        }
    }

    private func configure(_ deviceID: String?) -> CGSize? {
        let media: AVMediaType = kind == .camera ? .video : .audio
        guard let device = deviceID.flatMap(AVCaptureDevice.init(uniqueID:)) ?? AVCaptureDevice.default(for: media),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        lock.withLock { currentID = device.uniqueID }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        if session.canAddInput(input) { session.addInput(input) }
        if session.outputs.isEmpty {
            if kind == .camera {
                session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: queue)
                if session.canAddOutput(output) { session.addOutput(output) }
            } else {
                let output = AVCaptureAudioDataOutput()
                output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
                                        AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
                output.setSampleBufferDelegate(self, queue: queue)
                if session.canAddOutput(output) { session.addOutput(output) }
            }
        }
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        guard kind == .camera, let output = session.outputs.first as? AVCaptureVideoDataOutput else { return nil }
        let settings = output.videoSettings ?? [:]
        if let width = settings[kCVPixelBufferWidthKey as String] as? Int, let height = settings[kCVPixelBufferHeightKey as String] as? Int { return CGSize(width: width, height: height) }
        let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return CGSize(width: Int(size.width), height: Int(size.height))
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let (sink, asScreen) = lock.withLock { (self.sink, becomesScreen) }
        // Every source is brought to the same clock.
        let clock = session.synchronizationClock ?? CMClockGetHostTimeClock()
        let time = CMSyncConvertTime(buffer.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock())
        if kind == .camera {
            guard let sink, let frame = buffer.imageBuffer else { return }
            if asScreen { sink.screen(frame, at: time.seconds) } else { sink.camera(frame, at: time.seconds) }
        } else {
            let level = SoundLevel.read(buffer)
            lock.withLock { lastLevel = level }
            guard let sink, let moved = try? CMSampleBuffer(copying: buffer, withNewTiming: [
                CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
            ]) else { return }
            sink.sound(.microphone, moved)
        }
    }
}
