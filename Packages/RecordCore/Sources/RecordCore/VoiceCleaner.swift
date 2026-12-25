@preconcurrency import AVFoundation
import Foundation

/// Takes the noise of the room out of a voice, with the sound isolation that comes with macOS.
/// The result is a new file: the recorded one is never touched.
public enum VoiceCleaner {
    public static let fileName = "voice-clean.caf"

    /// - Parameter progress: 0...1
    public static func clean(_ source: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let work = Task.detached(priority: .userInitiated) { try render(source, to: destination, progress: progress) }
        try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static func render(_ source: URL, to destination: URL, progress: (Double) -> Void) throws {
        let input = try AVAudioFile(forReading: source)
        let rate = input.processingFormat.sampleRate
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        let isolation = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        engine.attach(player)
        engine.attach(isolation)
        engine.connect(player, to: isolation, format: input.processingFormat)
        engine.connect(isolation, to: engine.mainMixerNode, format: input.processingFormat)
        let block: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: input.processingFormat, maximumFrameCount: block)
        AudioUnitSetParameter(isolation.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
        try engine.start()
        defer { engine.stop() }
        player.scheduleFile(input, at: nil)
        player.play()

        let partial = destination.deletingLastPathComponent().appendingPathComponent("." + destination.lastPathComponent)
        try? FileManager.default.removeItem(at: partial)
        defer { try? FileManager.default.removeItem(at: partial) }
        do {
            let output = try AVAudioFile(forWriting: partial, settings: [
                AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate, AVNumberOfChannelsKey: input.processingFormat.channelCount,
                AVEncoderBitDepthHintKey: 24
            ], commonFormat: input.processingFormat.commonFormat, interleaved: input.processingFormat.isInterleaved)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: block) else { throw RecordError.exportFailed("sound") }
            // The effect answers a little late. Leaving that much out of the start keeps the voice in step with the picture.
            var late = Int64((isolation.auAudioUnit.latency * rate).rounded())
            var written: Int64 = 0, misses = 0
            while written < input.length {
                try Task.checkCancellation()
                let status = try engine.renderOffline(block, to: buffer)
                guard status == .success else {
                    misses += 1
                    if status == .error || misses > 1000 { throw RecordError.exportFailed("sound") }
                    continue
                }
                misses = 0
                let frames = Int64(buffer.frameLength), skipped = min(late, frames)
                late -= skipped
                let count = min(frames - skipped, input.length - written)
                guard count > 0 else { continue }
                if skipped > 0, let channels = buffer.floatChannelData {
                    for channel in 0..<Int(buffer.format.channelCount) { memmove(channels[channel], channels[channel] + Int(skipped), Int(count) * 4) }
                }
                buffer.frameLength = AVAudioFrameCount(count)
                try output.write(from: buffer)
                written += count
                progress(Double(written) / Double(input.length))
            }
        }
        // Only a finished file gets the real name.
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: partial, to: destination)
    }
}
