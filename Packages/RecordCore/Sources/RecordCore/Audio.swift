@preconcurrency import AVFoundation
import Accelerate

/// Keeps a sound track continuous and in step with the host clock.
///
/// Sound cards do not run at exactly their nominal rate, and buffers go missing around a pause. The
/// encoder only counts samples, so gaps are filled with silence and excess is dropped before it sees them.
struct AudioAligner {
    static let tolerance = 0.015
    let sampleRate: Double
    let channels: Int
    /// Frames written so far.
    private(set) var frames = 0

    init(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    /// The samples to write next, after placing `samples` (interleaved) at `time`.
    mutating func align(_ samples: [Float], at time: Double) -> [Float] {
        let expected = Double(frames) / sampleRate
        let difference = Int(((time - expected) * sampleRate).rounded())
        var output = samples
        if abs(time - expected) > Self.tolerance {
            if difference > 0 {
                output = [Float](repeating: 0, count: difference * channels) + samples
            } else {
                output = Array(samples.dropFirst(-difference * channels))
            }
        }
        frames += output.count / channels
        return output
    }

    /// Silence up to `time`, for a source that stopped before the end.
    mutating func pad(to time: Double) -> [Float] {
        let missing = max(0, Int(time * sampleRate) - frames)
        frames += missing
        return [Float](repeating: 0, count: missing * channels)
    }
}

enum AudioSamples {
    /// The first two channels, for interfaces with many inputs.
    static func stereo(_ samples: [Float], channels: Int) -> [Float] {
        guard channels > 2 else { return samples }
        var kept: [Float] = []
        for start in stride(from: 0, to: samples.count - 1, by: channels) { kept += samples[start...start + 1] }
        return kept
    }

    /// Every channel in one.
    static func mono(_ samples: [Float], channels: Int) -> [Float] {
        guard channels > 1 else { return samples }
        return stride(from: 0, to: samples.count - channels + 1, by: channels).map { start in
            samples[start..<start + channels].reduce(0, +) / Float(channels)
        }
    }

    /// Reads any linear PCM buffer as interleaved floats.
    static func read(_ buffer: CMSampleBuffer) -> (samples: [Float], rate: Double, channels: Int)? {
        guard let description = CMSampleBufferGetFormatDescription(buffer),
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mFormatID == kAudioFormatLinearPCM else { return nil }
        let count = CMSampleBufferGetNumSamples(buffer), channels = Int(format.mChannelsPerFrame)
        guard count > 0, channels > 0 else { return nil }
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let isSplit = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        var output = [Float](repeating: 0, count: count * channels)
        let read: Bool? = try? buffer.withAudioBufferList { list, _ in
            for (index, part) in list.enumerated() {
                guard let data = part.mData else { return false }
                let stride = isSplit ? 1 : channels
                for channel in 0..<(isSplit ? 1 : channels) {
                    let target = isSplit ? index : channel
                    guard target < channels else { continue }
                    if isFloat, format.mBitsPerChannel == 32 {
                        let values = data.assumingMemoryBound(to: Float.self)
                        for frame in 0..<count { output[frame * channels + target] = values[frame * stride + channel] }
                    } else if format.mBitsPerChannel == 16 {
                        let values = data.assumingMemoryBound(to: Int16.self)
                        for frame in 0..<count { output[frame * channels + target] = Float(values[frame * stride + channel]) / 32768 }
                    } else {
                        return false
                    }
                }
            }
            return true
        }
        return read == true ? (output, format.mSampleRate, channels) : nil
    }

    static func make(_ samples: [Float], rate: Double, channels: Int, startFrame: Int) -> CMSampleBuffer? {
        guard !samples.isEmpty else { return nil }
        var format = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
                                                 mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &description)
        let bytes = samples.count * 4
        var block: CMBlockBuffer?
        guard let description,
              CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block,
              samples.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }) == noErr
        else { return nil }
        var result: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: description,
                                                             sampleCount: samples.count / channels,
                                                             presentationTimeStamp: CMTime(value: CMTimeValue(startFrame), timescale: CMTimeScale(rate)),
                                                             packetDescriptions: nil, sampleBufferOut: &result)
        return result
    }

    /// Loudness, 0...1, on a scale that matches how it sounds.
    static func level(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        guard rms > 0.00001 else { return 0 }
        return clamp((20 * log10(Double(rms)) + 60) / 60, 0, 1)
    }
}

public enum SoundLevel {
    public static func read(_ buffer: CMSampleBuffer) -> Double {
        AudioSamples.read(buffer).map { AudioSamples.level($0.samples) } ?? 0
    }
}

/// The shape of a sound track: one peak for each slice of time.
public struct Waveform: Equatable, Sendable {
    public static let rate = 50.0
    public var peaks: [Float]

    public init(peaks: [Float]) { self.peaks = peaks }

    public static func load(_ url: URL) async -> Waveform? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        nonisolated(unsafe) let sound = track
        return try? await runBlocking { read(sound, of: asset, isCancelled: $0) }
    }

    private static func read(_ track: AVAssetTrack, of asset: AVAsset, isCancelled: () -> Bool) -> Waveform? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let rate = 8000.0
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: rate
        ])
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        let slice = Int(rate / Self.rate)
        var peaks: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard !isCancelled() else { return nil }
            guard let (samples, _, _) = AudioSamples.read(buffer) else { continue }
            // Buffers say when they play, which matters after a gap.
            let first = Int((CMSampleBufferGetPresentationTimeStamp(buffer).seconds * rate).rounded())
            for (offset, sample) in samples.enumerated() {
                let index = max(0, first + offset) / slice
                while peaks.count <= index { peaks.append(0) }
                peaks[index] = max(peaks[index], abs(sample))
            }
        }
        return Waveform(peaks: peaks)
    }

    /// Louder than this is someone speaking, and not the room.
    var speechThreshold: Float {
        guard !peaks.isEmpty else { return 1 }
        return max(0.03, peaks.sorted()[peaks.count / 5] * 3)
    }

    /// When someone is speaking: louder than the room, for long enough, with short breaths included.
    public var speech: [ClosedRange<Double>] {
        guard peaks.count > 10 else { return [] }
        let threshold = speechThreshold
        var ranges: [ClosedRange<Double>] = []
        var start: Int?
        for index in 0...peaks.count {
            let loud = index < peaks.count && peaks[index] > threshold
            if loud, start == nil { start = index }
            if !loud, let from = start {
                let range = Double(from) / Self.rate...Double(index) / Self.rate
                if let last = ranges.last, range.lowerBound - last.upperBound < 0.6 {
                    ranges[ranges.count - 1] = last.lowerBound...range.upperBound
                } else {
                    ranges.append(range)
                }
                start = nil
            }
        }
        return ranges.filter { $0.upperBound - $0.lowerBound > 0.2 }
    }
}

/// Short sounds made by the app itself.
enum ToneFile {
    private static let lock = NSLock()

    /// A soft click, written once per launch.
    static func click() throws -> URL {
        try lock.withLock {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("WindowRecord-click-\(ProcessInfo.processInfo.processIdentifier).caf")
            if FileManager.default.fileExists(atPath: url.path) { return url }
            let rate = 48_000.0
            let samples = (0..<Int(rate * 0.045)).map { index -> Float in
                let t = Double(index) / rate
                let low: Double = sin(2 * .pi * 1900 * t) * 0.5
                let high: Double = sin(2 * .pi * 3300 * t) * 0.25
                return Float((low + high) * exp(-t * 160))
            }
            try write(samples, rate: rate, to: url)
            return url
        }
    }

    static func write(_ samples: [Float], rate: Double, to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}
