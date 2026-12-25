@preconcurrency import AVFoundation

/// The tracks of a recording, opened once and used for every preview and export.
public struct RecordingMedia: @unchecked Sendable {
    struct Source {
        var asset: AVURLAsset
        var track: AVAssetTrack
        var range: CMTimeRange
    }

    public let packageURL: URL
    let screen: Source?
    let camera: Source?
    let system: Source?
    let microphone: Source?
    let cleanMicrophone: Source?
    let click: Source?
    /// Voices and music added in the editor, by file name.
    let added: [String: Source]
    /// The added files that were looked for, found or not.
    let looked: Set<String>
    /// EXIF orientation of the picture. 1 unless it is an imported video filmed on its side.
    public let rotation: Int
    public var hasSystemAudio: Bool { system != nil }
    public var hasMicrophone: Bool { microphone != nil }

    /// Whether every sound the edits ask for was opened.
    public func covers(_ edits: Edits) -> Bool { edits.soundFiles.isSubset(of: looked) }

    public static func open(_ project: Project, in packageURL: URL) async -> RecordingMedia {
        func clickSource() async -> Source? {
            guard let url = try? ToneFile.click() else { return nil }
            return await source(at: url, .audio)
        }
        func source(_ name: String?, _ type: AVMediaType) async -> Source? {
            guard let name else { return nil }
            return await source(at: packageURL.appendingPathComponent(name), type)
        }
        func source(at url: URL, _ type: AVMediaType) async -> Source? {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let track = try? await asset.loadTracks(withMediaType: type).first, let range = try? await track.load(.timeRange) else { return nil }
            return Source(asset: asset, track: track, range: range)
        }
        let isStill = project.kind == .image
        let screen = isStill ? nil : await source(project.media.screen, .video)
        var rotation = 1
        if let transform = try? await screen?.track.load(.preferredTransform) {
            rotation = Self.orientation(transform)
        }
        let files = project.edits.soundFiles
        var added: [String: Source] = [:]
        for name in files { added[name] = await source(name, .audio) }
        return RecordingMedia(packageURL: packageURL, screen: screen, camera: await source(project.media.camera, .video),
                              system: await source(project.media.system, .audio), microphone: await source(project.media.microphone, .audio),
                              cleanMicrophone: project.media.microphone == nil ? nil : await source(VoiceCleaner.fileName, .audio),
                              click: await clickSource(), added: added, looked: files,
                              rotation: rotation)
    }

    static func orientation(_ transform: CGAffineTransform) -> Int {
        switch (atan2(transform.b, transform.a) * 180 / .pi).rounded() {
        case 90: 6
        case 180, -180: 3
        case -90: 8
        default: 1
        }
    }
}

/// A recording with its edits applied, ready to play or to export.
public struct BuiltScene: @unchecked Sendable {
    public let composition: AVMutableComposition
    public let videoComposition: AVMutableVideoComposition?
    public let audioMix: AVMutableAudioMix?
    public let duration: Double
    let screenTrack: CMPersistentTrackID?
    let cameraTrack: CMPersistentTrackID?
}

public enum SceneBuilder {
    static let timescale: CMTimeScale = 60_000

    static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: timescale) }

    /// - Parameter speech: when someone speaks, in recording time, to lower what plays under them.
    public static func build(plan: ScenePlan, media: RecordingMedia, size: CGSize, frameRate: Int, speech: [ClosedRange<Double>] = [],
                             renderer: SceneRenderer = .shared) throws -> BuiltScene {
        let project = plan.project, edits = project.edits
        let pieces = edits.timeline.pieces
        guard !pieces.isEmpty else { throw RecordError.nothingToExport }
        let composition = AVMutableComposition()

        let lead = project.lead, tail = project.tail
        /// The first or the last picture, held still under a title.
        func hold(_ source: RecordingMedia.Source, _ track: AVMutableCompositionTrack, at sourceTime: Double, from start: Double, for length: Double) throws {
            let slice = time(1.0 / 30)
            let wanted = CMTimeMaximum(source.range.start, CMTimeMinimum(time(sourceTime), source.range.end - slice))
            let range = CMTimeRange(start: wanted, duration: slice).intersection(source.range)
            guard length > 0, range.duration > .zero else { return }
            try track.insertTimeRange(range, of: source.track, at: time(start))
            track.scaleTimeRange(CMTimeRange(start: time(start), duration: range.duration), toDuration: time(length))
        }

        func add(_ source: RecordingMedia.Source?, _ type: AVMediaType) throws -> AVMutableCompositionTrack? {
            guard let source, let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            if type == .video { try hold(source, track, at: pieces[0].sourceStart, from: 0, for: lead) }
            for piece in pieces {
                let wanted = CMTimeRange(start: time(piece.sourceStart), end: time(piece.sourceEnd))
                let available = wanted.intersection(source.range)
                let start = time(lead + piece.outputStart)
                if available.duration > .zero {
                    let lead = CMTimeMultiplyByFloat64(available.start - wanted.start, multiplier: 1 / piece.speed)
                    try track.insertTimeRange(available, of: source.track, at: start + lead)
                    if piece.speed != 1 {
                        track.scaleTimeRange(CMTimeRange(start: start + lead, duration: available.duration),
                                             toDuration: CMTimeMultiplyByFloat64(available.duration, multiplier: 1 / piece.speed))
                    }
                }
            }
            if type == .video, let last = pieces.last { try hold(source, track, at: last.sourceEnd - 1.0 / 30, from: lead + last.outputEnd, for: tail) }
            return track
        }

        let screen = try add(media.screen, .video)
        let camera = try add(media.camera, .video)
        let duration = edits.timeline.outputDuration
        var parameters: [AVMutableAudioMixInputParameters] = []

        func mix(_ track: AVMutableCompositionTrack?, volume: Double, ducked: [ClosedRange<Double>], to level: Double = GainCurve.duckedLevel) {
            mix(track, GainCurve(volume: volume, duration: duration, fadeIn: edits.audio.fadeIn, fadeOut: edits.audio.fadeOut, ducked: ducked, level: level), from: lead)
        }

        func mix(_ track: AVMutableCompositionTrack?, _ curve: GainCurve, from lead: Double) {
            guard let track else { return }
            let input = AVMutableAudioMixInputParameters(track: track)
            input.audioTimePitchAlgorithm = .spectral
            for ramp in curve.ramps {
                input.setVolumeRamp(fromStartVolume: Float(ramp.from), toEndVolume: Float(ramp.to),
                                    timeRange: CMTimeRange(start: time(lead + ramp.start), end: time(lead + ramp.end)))
            }
            parameters.append(input)
        }

        let audio = edits.audio
        // Without a microphone, whoever speaks is in the system sound, as in an imported video.
        let voice = media.hasMicrophone ? (isMuted: audio.microphoneMuted, volume: audio.microphoneVolume) : (isMuted: audio.systemMuted, volume: audio.systemVolume)
        let spoken = voice.isMuted || voice.volume == 0 ? [] : speech.compactMap { range -> ClosedRange<Double>? in
            let start = edits.timeline.outputTime(source: range.lowerBound), end = edits.timeline.outputTime(source: range.upperBound)
            return end - start > 0.05 ? start...end : nil
        }
        let narrations = edits.narrations.filter { media.added[$0.file] != nil }
        let narrated = audio.narrationVolume > 0 ? narrations.compactMap(edits.timeline.span) : []
        if !audio.systemMuted {
            mix(try add(media.system, .audio), volume: audio.systemVolume, ducked: audio.ducking ? (media.hasMicrophone ? spoken : []) + narrated : [])
        }
        if !audio.microphoneMuted { mix(try add(audio.cleanVoice ? media.cleanMicrophone ?? media.microphone : media.microphone, .audio), volume: audio.microphoneVolume,
                                         ducked: audio.narrationReplacesVoice ? narrated : [], to: 0) }
        if audio.narrationVolume > 0 {
            for track in try addNarrations(narrations, media: media, timeline: edits.timeline, lead: lead, to: composition) { mix(track, volume: audio.narrationVolume, ducked: []) }
        }
        if edits.cursor.clickSound, !plan.events.clicks.isEmpty {
            mix(try addClicks(plan, sound: media.click, to: composition), volume: 0.6, ducked: [])
        }

        let music = edits.music, total = project.outputDuration
        if music.volume > 0, let track = try addMusic(music.file.flatMap { media.added[$0] }, length: total, to: composition) {
            let under = music.ducking ? (spoken + narrated).map { $0.lowerBound + lead...$0.upperBound + lead } : []
            mix(track, GainCurve(volume: music.volume, duration: total, fadeIn: music.fades ? 1 : 0, fadeOut: music.fades ? 2.5 : 0, ducked: under), from: 0)
        }

        var audioMix: AVMutableAudioMix?
        if !parameters.isEmpty {
            audioMix = AVMutableAudioMix()
            audioMix?.inputParameters = parameters
        }
        var built = BuiltScene(composition: composition, videoComposition: nil, audioMix: audioMix, duration: project.outputDuration,
                               screenTrack: screen?.trackID, cameraTrack: camera?.trackID)
        if screen != nil {
            built = BuiltScene(composition: composition, videoComposition: videoComposition(for: built, plan: plan, size: size, frameRate: frameRate, renderer: renderer),
                               audioMix: audioMix, duration: project.outputDuration, screenTrack: screen?.trackID, cameraTrack: camera?.trackID)
        }
        return built
    }

    /// Only the picture changed: the tracks can stay as they are.
    public static func videoComposition(for scene: BuiltScene, plan: ScenePlan, size: CGSize, frameRate: Int,
                                        renderer: SceneRenderer = .shared) -> AVMutableVideoComposition {
        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = SceneCompositor.self
        video.renderSize = size
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(frameRate))
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        let length = CMTimeMaximum(scene.composition.duration, time(scene.duration))
        video.instructions = [SceneInstruction(duration: length, plan: plan, screenTrack: scene.screenTrack, cameraTrack: scene.cameraTrack, renderer: renderer)]
        return video
    }

    /// Voices that a cut brought together play at the same time, so each needs a track.
    private static func addNarrations(_ narrations: [Narration], media: RecordingMedia, timeline: Timeline, lead: Double, to composition: AVMutableComposition) throws -> [AVMutableCompositionTrack] {
        var tracks: [(track: AVMutableCompositionTrack, end: Double)] = []
        for narration in narrations.sorted(by: { $0.start < $1.start }) {
            guard let source = media.added[narration.file], let span = timeline.span(of: narration) else { continue }
            let range = CMTimeRange(start: time(narration.offset), duration: time(span.upperBound - span.lowerBound)).intersection(source.range)
            guard range.duration > .zero else { continue }
            var index = tracks.firstIndex { $0.end <= span.lowerBound }
            if index == nil, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                tracks.append((track, 0))
                index = tracks.count - 1
            }
            guard let index else { continue }
            try tracks[index].track.insertTimeRange(range, of: source.track, at: time(lead + span.lowerBound))
            tracks[index].end = span.upperBound
        }
        return tracks.map(\.track)
    }

    /// From the first moment to the last, starting over as many times as it takes.
    private static func addMusic(_ source: RecordingMedia.Source?, length: Double, to composition: AVMutableComposition) throws -> AVMutableCompositionTrack? {
        guard let source, source.range.duration.seconds > 0.2,
              let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let end = time(length)
        var position = CMTime.zero
        while position < end {
            let part = CMTimeMinimum(source.range.duration, end - position)
            try track.insertTimeRange(CMTimeRange(start: source.range.start, duration: part), of: source.track, at: position)
            position = position + part
        }
        return track
    }

    private static func addClicks(_ plan: ScenePlan, sound: RecordingMedia.Source?, to composition: AVMutableComposition) throws -> AVMutableCompositionTrack? {
        guard let sound, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let timeline = plan.project.edits.timeline
        let length = sound.range.duration
        var end = CMTime.zero
        for click in plan.events.clicks where timeline.isKept(click.t) {
            let start = time(plan.project.outputTime(source: click.t))
            guard start >= end, (start + length).seconds <= plan.project.lead + timeline.outputDuration else { continue }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: sound.track, at: start)
            end = start + length
        }
        return end > .zero ? track : nil
    }
}

/// Volume over the edited video, as ramps that never overlap.
public struct GainCurve: Equatable, Sendable {
    public struct Ramp: Equatable, Sendable { public var start, end, from, to: Double }

    public static let duckedLevel = 0.25
    static let attack = 0.2, release = 0.45

    public let ramps: [Ramp]

    public init(volume: Double, duration: Double, fadeIn: Double, fadeOut: Double, ducked: [ClosedRange<Double>], level: Double = GainCurve.duckedLevel) {
        guard duration > 0 else {
            ramps = []
            return
        }
        let fadeIn = min(fadeIn, duration / 2), fadeOut = min(fadeOut, duration / 2)
        func gain(_ t: Double) -> Double {
            var value = volume
            if fadeIn > 0 { value *= clamp(t / fadeIn, 0, 1) }
            if fadeOut > 0 { value *= clamp((duration - t) / fadeOut, 0, 1) }
            var duck = 1.0
            for range in ducked {
                let amount: Double
                if t < range.lowerBound { amount = 1 - (range.lowerBound - t) / Self.attack }
                else if t > range.upperBound { amount = 1 - (t - range.upperBound) / Self.release }
                else { amount = 1 }
                duck = min(duck, lerp(1, level, clamp(amount, 0, 1)))
            }
            return value * duck
        }
        var points: Set<Double> = [0, duration, fadeIn, duration - fadeOut]
        for range in ducked {
            points.formUnion([range.lowerBound - Self.attack, range.lowerBound, range.upperBound, range.upperBound + Self.release])
        }
        let sorted = points.filter { $0 >= 0 && $0 <= duration }.sorted()
        ramps = zip(sorted, sorted.dropFirst()).filter { $1 - $0 > 0.001 }.map { Ramp(start: $0, end: $1, from: gain($0), to: gain($1)) }
    }
}
