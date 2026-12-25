@preconcurrency import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import RecordCore

struct NarrationTests {
    @Test func aNewVoiceTakesThePlaceOfTheOldOneOnlyWhereItSpeaks() {
        var edits = Sample.project(duration: 20).edits
        edits.add(Narration(file: "a", start: 2, length: 10))
        edits.add(Narration(file: "b", start: 5, offset: 1, length: 2))
        #expect(edits.narrations.map(\.file) == ["a", "b", "a"])
        #expect(edits.narrations.map(\.start) == [2, 5, 7])
        #expect(edits.narrations.map(\.offset) == [0, 1, 5])
        #expect(edits.narrations.map(\.length) == [3, 2, 5])
        // All of it, and nothing is left behind.
        edits.add(Narration(file: "c", start: 1.9, length: 15))
        #expect(edits.narrations.map(\.file) == ["c"])
        #expect(edits.soundFiles == ["c"])
    }

    @Test func aVoiceKeepsItsPaceOverAFasterPicture() {
        var timeline = Timeline(duration: 20)
        timeline.split(at: 10)
        timeline.setSpeed(2, for: timeline.segments[1].id)
        let voice = Narration(file: "a", start: 10, length: 3)
        #expect(timeline.span(of: voice) == 10...13)
        #expect(timeline.reach(of: voice) == 10...16)
        // It ends with the video, and goes with its moment when that is cut.
        #expect(timeline.span(of: Narration(file: "a", start: 18, length: 9)) == 14...15)
        timeline.remove(timeline.segments[1].id)
        #expect(timeline.span(of: Narration(file: "a", start: 12, length: 2)) == nil)
    }

    @Test func captionsOfAVoiceGoWhereItPlays() {
        var edits = Sample.project(duration: 20).edits
        edits.timeline.split(at: 10)
        edits.timeline.setSpeed(2, for: edits.timeline.segments[1].id)
        let voice = Narration(file: "a", start: 10, offset: 1, length: 4)
        let placed = edits.place([Caption(start: 0, end: 0.8, text: "before"), Caption(start: 2, end: 3, text: "in"), Caption(start: 4.5, end: 9, text: "cut")], of: voice)
        #expect(placed.map(\.text) == ["in", "cut"])
        #expect(placed.map(\.start) == [12, 17] && placed.map(\.end) == [14, 18])
    }

    @Test func survivesBeingSaved() throws {
        var project = Sample.project()
        project.edits.add(Narration(file: "voice.caf", start: 1, length: 2))
        project.edits.music.file = "music.mp3"
        project.edits.camera.backdrop = .blur
        #expect(try Project.decode(project.encoded()) == project)
        #expect(project.hasSound && project.spokenTrack == nil)
    }

    @Test func theRecorderKeepsTimeAcrossAGap() throws {
        let folder = TempFolder(), url = folder.url.appendingPathComponent("voice.caf")
        let recorder = NarrationRecorder(url: url)
        func send(_ value: Float, at time: Double) throws {
            let made = try #require(AudioSamples.make([Float](repeating: value, count: 9600), rate: 48_000, channels: 2, startFrame: 0))
            let moved = try CMSampleBuffer(copying: made, withNewTiming: [CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 1_000_000), decodeTimeStamp: .invalid)])
            recorder.sound(.microphone, moved)
        }
        try send(0.5, at: 100)
        try send(0.25, at: 100.5)
        let result = try #require(try recorder.finish())
        try send(1, at: 101)
        #expect(result.start == 100 && abs(result.length - 0.6) < 0.001)
        let file = try AVAudioFile(forReading: url)
        #expect(file.processingFormat.channelCount == 1 && abs(Double(file.length) - 28_800) < 10)
        #expect(try NarrationRecorder(url: folder.url.appendingPathComponent("none.caf")).finish() == nil)
    }
}

/// A camera with a white room and a black person on the left, told apart without looking.
struct BackdropTests {
    private let size = CGSize(width: 400, height: 300)

    private func render(_ backdrop: CameraSettings.Backdrop, kind: RecordingKind = .display, finds: Bool = true) throws -> Pixels {
        var project = Sample.project(size: size)
        project.kind = kind
        project.media.camera = "camera.mov"
        project.edits.look = LookPreset.plain.look
        project.edits.look.background = Background(kind: .color, colors: [RGB(0, 0, 1)])
        project.edits.camera.shape = .rectangle
        project.edits.camera.size = 0.5
        project.edits.camera.mirrored = false
        project.edits.camera.center = CGPoint(x: 0.5, y: 0.5)
        project.edits.camera.backdrop = backdrop
        let whole = CGRect(x: 0, y: 0, width: 400, height: 300), left = CGRect(x: 0, y: 0, width: 200, height: 300)
        let camera = CIImage(color: .black).cropped(to: left).composited(over: CIImage(color: .white).cropped(to: whole))
        let renderer = SceneRenderer(software: true) { image, _ in
            finds ? CIImage(color: .white).cropped(to: left).composited(over: CIImage(color: .black).cropped(to: image.extent)) : nil
        }
        let screen = kind == .camera ? camera : CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: whole)
        return Pixels(try #require(renderer.cgImage(ScenePlan(project: project, events: EventTrack()), at: 1, screen: screen, camera: kind == .camera ? nil : camera, size: size)))
    }

    @Test func theRoomGoesAndThePersonStays() throws {
        let kept = try render(.keep), removed = try render(.remove)
        #expect(kept[260, 150] == (255, 255, 255))
        #expect(removed[160, 150].r < 10)
        // What was behind the bubble is seen again.
        #expect(removed[260, 150].r > 240 && removed[260, 150].g < 10)
    }

    @Test func theRoomIsBlurredAndThePersonIsNot() throws {
        let kept = try render(.keep), blurred = try render(.blur)
        #expect(kept[203, 150].r > 250)
        #expect(blurred[203, 150].r < 230, "the room is as sharp as before")
        #expect(blurred[190, 150].r < 10)
    }

    /// Without a mask nothing of the room can be told from the person, so nothing sharp is shown.
    @Test func theRoomIsNeverShownByMistake() throws {
        let removed = try render(.remove, finds: false), blurred = try render(.blur, finds: false)
        #expect(removed[160, 150].r > 240 && removed[260, 150].g < 10)
        #expect(blurred[199, 150].r > 40 && blurred[202, 150].r < 230)
    }

    /// Nobody finds a person in a drawing, so the demo brings its own outline.
    @Test func theDemoFigureCanBeCutOut() throws {
        var project = Sample.project(size: DemoSource.cameraSize)
        project.kind = .camera
        project.isDemo = true
        project.edits.look = LookPreset.plain.look
        project.edits.look.background = Background(kind: .color, colors: [RGB(0, 0, 1)])
        project.edits.look.padding = 0
        project.edits.look.cornerRadius = 0
        project.edits.camera.backdrop = .remove
        let renderer = SceneRenderer(software: true) { _, _ in nil }
        let frame = CIImage(cvPixelBuffer: try #require(DemoSource.camera(at: 1)))
        let picture = Pixels(try #require(renderer.cgImage(ScenePlan(project: project, events: EventTrack()), at: 1, screen: frame, size: DemoSource.cameraSize)))
        #expect(picture[60, 60].b > 240 && picture[60, 60].r < 10)
        #expect(picture[480, 350].r > 150 && picture[480, 350].b < 140)
    }

    @Test func worksWhenTheCameraIsTheWholeRecording() throws {
        let removed = try render(.remove, kind: .camera)
        let there = removed[300, 150], person = removed[100, 150]
        #expect(there.b > 200 && there.r < 60)
        #expect(person.b < 30)
    }
}

extension MediaTests { @Suite(.serialized) struct AddedSoundTests {
    private func tone(_ seconds: Double, _ level: Float, to url: URL) throws {
        let samples = (0..<Int(seconds * 48_000)).map { index -> Float in
            let angle: Double = 2 * Double.pi * 440 * Double(index) / 48_000
            return Float(sin(angle)) * level
        }
        try ToneFile.write(samples, rate: 48_000, to: url)
    }

    private func loudness(_ project: Project, _ package: RecordingPackage, _ name: String) async throws -> (Double, Double) -> Float {
        let url = package.url.deletingLastPathComponent().appendingPathComponent(name)
        try await Exporter.export(project, package: package, settings: ExportSettings(format: .m4a), to: url, renderer: testRenderer) { _ in }
        let wave = try #require(await Waveform.load(url))
        return { from, to in
            let first = Int(from * Waveform.rate), count = Int((to - from) * Waveform.rate)
            return wave.peaks.dropFirst(first).prefix(count).max() ?? 0
        }
    }

    @Test func theVoicePlaysAtItsMomentInPlaceOfTheOldOne() async throws {
        let folder = TempFolder()
        var (package, project) = try await Sample.recording(in: folder.url, duration: 3)
        try tone(2, 0.6, to: package.url.appendingPathComponent("voice.caf"))
        project.edits.audio.systemMuted = true
        project.edits.add(Narration(file: "voice.caf", start: 1.5, offset: 0.5, length: 0.6))
        let both = try await loudness(project, package, "voice.m4a")
        let together: Float = both(1.6, 2.0)
        #expect(together > 0.8 && together < 0.88, "the old voice is still there")
        project.edits.audio.narrationVolume = 0
        let muted = try await loudness(project, package, "muted.m4a")
        #expect(muted(1.6, 2.0) < 0.5)
        #expect(muted(2.5, 2.9) > 0.05, "a silent voice must not silence the other")
        project.edits.audio.narrationVolume = 1
        project.edits.audio.microphoneMuted = true
        let alone = try await loudness(project, package, "alone.m4a")
        #expect(alone(0, 1.4) < 0.01)
        #expect(alone(2.2, 3) < 0.01)
        #expect(alone(1.6, 2.0) > 0.5)
    }

    @Test func theMusicFillsTheVideoAndGoesDownUnderAVoice() async throws {
        let folder = TempFolder()
        var (package, project) = try await Sample.recording(in: folder.url, duration: 4)
        try tone(0.7, 0.5, to: package.url.appendingPathComponent("music.caf"))
        try tone(1, 0.001, to: package.url.appendingPathComponent("voice.caf"))
        project.edits.audio.systemMuted = true
        project.edits.audio.microphoneMuted = true
        project.edits.music.file = "music.caf"
        project.edits.music.volume = 1
        project.edits.music.fades = false
        project.edits.add(Narration(file: "voice.caf", start: 1.5, length: 1))
        let ducked = try await loudness(project, package, "ducked.m4a")
        #expect(ducked(0.2, 1.1) > 0.4)
        #expect(ducked(3.2, 3.9) > 0.4, "the song has to start over")
        let under = ducked(1.7, 2.3)
        #expect(under < 0.2 && under > 0.05)
        project.edits.music.fades = true
        project.edits.music.ducking = false
        let faded = try await loudness(project, package, "faded.m4a")
        #expect(faded(0, 0.1) < 0.1)
        #expect(faded(1.7, 1.95) > 0.4)
        #expect(faded(3.9, 4) < 0.1)
    }
} }
