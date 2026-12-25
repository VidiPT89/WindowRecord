@preconcurrency import AVFoundation
import Foundation

/// Voice recorded in the editor, over a recording that was already made.
///
/// It starts with its moment of the recording and then plays at its own pace, whatever the speed of the picture under it.
public struct Narration: Codable, Equatable, Sendable, Identifiable {
    /// Shorter than this is a slip of the finger.
    public static let minimumLength = 0.3

    public var id = UUID()
    /// File name inside the package.
    public var file: String
    /// The moment of the recording where it begins.
    public var start: Double
    /// Where to begin in the file.
    public var offset: Double
    public var length: Double

    public init(file: String, start: Double, offset: Double = 0, length: Double) {
        self.file = file
        self.start = start
        self.offset = offset
        self.length = length
    }
}

/// A song under the whole video, titles included. It starts over when the video is longer.
public struct Music: Codable, Equatable, Sendable {
    /// File name inside the package.
    public var file: String?
    /// What the file was called.
    public var name = ""
    public var volume = 0.4
    /// Goes down while someone speaks.
    public var ducking = true
    /// Comes in and goes out gently.
    public var fades = true

    public init() {}
}

public extension Timeline {
    /// When a voice plays in the edited video. Nil when its moment was cut.
    func span(of narration: Narration) -> ClosedRange<Double>? {
        guard isKept(narration.start) else { return nil }
        let start = outputTime(source: narration.start), end = min(start + narration.length, outputDuration)
        return end - start > 0.05 ? start...end : nil
    }

    /// The stretch of the recording that is seen while a voice plays.
    func reach(of narration: Narration) -> ClosedRange<Double> {
        guard let span = span(of: narration) else { return narration.start...min(max(duration, narration.start), narration.start + narration.length) }
        return narration.start...max(narration.start, sourceTime(output: span.upperBound))
    }
}

public extension Edits {
    /// Adds a new voice. It takes the place of whatever was said there before, and only there.
    mutating func add(_ new: Narration) {
        guard let taken = timeline.span(of: new) else { return }
        var result: [Narration] = []
        for old in narrations {
            guard let span = timeline.span(of: old), span.upperBound > taken.lowerBound, span.lowerBound < taken.upperBound else {
                result.append(old)
                continue
            }
            if taken.lowerBound - span.lowerBound >= Narration.minimumLength {
                var before = old
                before.length = taken.lowerBound - span.lowerBound
                result.append(before)
            }
            if span.upperBound - taken.upperBound >= Narration.minimumLength {
                let skipped = taken.upperBound - span.lowerBound
                result.append(Narration(file: old.file, start: timeline.sourceTime(output: taken.upperBound), offset: old.offset + skipped, length: old.length - skipped))
            }
        }
        narrations = (result + [new]).sorted { $0.start < $1.start }
    }

    /// The files of the package that the edits play.
    var soundFiles: Set<String> { Set(narrations.map(\.file) + [music.file].compactMap { $0 }) }

    /// Captions of a voice, moved from the time of its file to the time of the recording.
    func place(_ captions: [Caption], of narration: Narration) -> [Caption] {
        guard let span = timeline.span(of: narration) else { return [] }
        return captions.compactMap { caption in
            let start = max(span.lowerBound, span.lowerBound + caption.start - narration.offset)
            let end = min(span.upperBound, span.lowerBound + caption.end - narration.offset)
            guard end - start > 0.1 else { return nil }
            let from = timeline.sourceTime(output: start), to = timeline.sourceTime(output: end)
            return to > from ? Caption(start: from, end: to, text: caption.text) : nil
        }
    }
}

/// Writes what the microphone hears while the video plays.
public final class NarrationRecorder: CaptureSink, @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var aligner: AudioAligner?
    private var first: Double?
    private var isOver = false
    private var failure: (any Error)?

    public init(url: URL) { self.url = url }

    public func sound(_ track: SoundTrack, _ buffer: CMSampleBuffer) {
        guard track == .microphone, let (samples, rate, channels) = AudioSamples.read(buffer) else { return }
        let time = buffer.presentationTimeStamp.seconds
        lock.withLock {
            guard !isOver, failure == nil else { return }
            do {
                let start = first ?? time
                first = start
                if file == nil {
                    guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
                    file = try AVAudioFile(forWriting: url, settings: [
                        AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitDepthHintKey: 24
                    ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
                    aligner = AudioAligner(sampleRate: rate, channels: 1)
                }
                guard let file, let ready = aligner?.align(AudioSamples.mono(samples, channels: channels), at: time - start), !ready.isEmpty,
                      let output = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(ready.count)) else { return }
                output.frameLength = AVAudioFrameCount(ready.count)
                ready.withUnsafeBufferPointer { output.floatChannelData![0].update(from: $0.baseAddress!, count: ready.count) }
                try file.write(from: output)
            } catch { failure = error }
        }
    }

    /// Closes the file.
    /// - Returns: when it began, on the clock of the Mac, and how long it is. Nil when nothing was heard.
    public func finish() throws -> (start: Double, length: Double)? {
        try lock.withLock {
            isOver = true
            // Letting go of it is what closes it.
            file = nil
            if let failure { throw failure }
            guard let first, let aligner, aligner.frames > 0 else { return nil }
            return (first, Double(aligner.frames) / aligner.sampleRate)
        }
    }

    public func screen(_ frame: CVPixelBuffer, at host: Double) {}
    public func camera(_ frame: CVPixelBuffer, at host: Double) {}
    public func event(_ event: RecordedEvent, at host: Double) {}
    public func sourceEnded(_ reason: CaptureEnd) {}
}
