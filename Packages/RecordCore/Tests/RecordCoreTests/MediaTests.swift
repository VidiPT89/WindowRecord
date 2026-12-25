@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
@testable import RecordCore

struct ProjectTests {
    @Test func readsWhatItWrites() throws {
        var project = Sample.project()
        project.name = "Olá"
        project.tags = ["aula"]
        project.edits.timeline.split(at: 3)
        project.edits.zooms = [ZoomBlock(start: 1, end: 3, scale: 2, focus: CGPoint(x: 0.1, y: 0.2))]
        project.edits.redactions = [Redaction(start: 0, end: 1, rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), style: .blur)]
        #expect(try Project.decode(project.encoded()) == project)
    }

    @Test func readsAnOlderProjectWithFewerFields() throws {
        let old = #"{"formatVersion": 1, "id": "7E2D3F0A-0C5B-4B8E-9B3C-0D6D1B7F4A11", "name": "Old", "duration": 4, "edits": {"cursor": {"size": 2}}}"#
        let project = try Project.decode(Data(old.utf8))
        #expect(project.name == "Old")
        #expect(project.edits.cursor.size == 2)
        #expect(project.edits.cursor.smoothing == CursorSettings().smoothing)
        #expect(project.edits.look == Look())
    }

    @Test func refusesDamagedAndNewerProjects() {
        #expect(throws: (any Error).self) { try Project.decode(Data("{\"name\": ".utf8)) }
        #expect(throws: RecordError.damagedProject) { try Project.decode(Data("{\"name\": \"x\"}".utf8)) }
        #expect(throws: RecordError.newerProject) { try Project.decode(Data("{\"formatVersion\": 99}".utf8)) }
    }

    @Test func eventsSurviveALineCutShort() throws {
        let encoder = JSONEncoder()
        var data = Data()
        for event in [RecordedEvent(t: 0, kind: .move, point: CGPoint(x: 0.1, y: 0.1)), RecordedEvent(t: 1, kind: .down, point: CGPoint(x: 0.2, y: 0.2)), RecordedEvent(t: 2, kind: .marker)] {
            data.append(try encoder.encode(event))
            data.append(0x0A)
        }
        let track = EventTrack.parse(data + Data("{\"t\":3,\"kind\":\"mo".utf8))
        #expect(track.moves.count == 2 && track.clicks.count == 1 && track.markers == [2])
    }

    @Test func namesAreSafeAndUnique() throws {
        let folder = TempFolder()
        #expect(RecordingPackage.cleanName("a/b:c") == "a-b-c")
        #expect(RecordingPackage.cleanName("  ..") == "WindowRecord")
        let first = try RecordingPackage.create(named: "Same", in: folder.url), second = try RecordingPackage.create(named: "Same", in: folder.url)
        #expect(first.url != second.url)
    }
}

/// One at a time: every Mac shares a single video encoding service, and it stops answering when a
/// dozen recordings are written at once.
@Suite(.serialized) struct MediaTests {}

extension MediaTests { @Suite(.serialized) struct RecordingTests {
    private func length(_ url: URL) async throws -> Double { try await AVURLAsset(url: url).load(.duration).seconds }

    @Test func everyTrackLastsTheSame() async throws {
        let folder = TempFolder()
        let (package, project) = try await Sample.recording(in: folder.url)
        #expect(project.isFinished)
        #expect(abs(project.duration - 2) < 0.01)
        for name in ["screen.mov", "system.mov", "microphone.mov"] {
            #expect(abs(try await length(package.url.appendingPathComponent(name)) - 2) < 0.03, "\(name)")
        }
        #expect(FileManager.default.fileExists(atPath: package.thumbnailURL.path))
        #expect(package.loadEvents().clicks.count == 1)
    }

    @Test func whatChangesDuringAPauseCountsWhenItGoesOn() async throws {
        let folder = TempFolder()
        let package = try RecordingPackage.create(named: "Pause", in: folder.url)
        let writer = try RecordingWriter(package: package, project: Sample.project(), isOffline: true)
        let size = Sample.project().pixelSize
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let frame = try #require(made)
        writer.event(RecordedEvent(t: 0, kind: .move, point: CGPoint(x: 0.1, y: 0.1)), at: 99)
        writer.screen(frame, at: 100)
        writer.event(RecordedEvent(t: 0, kind: .stroke, stroke: Stroke(tool: .pen, color: RGB(1, 0, 0), width: 0.01, points: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)], times: [100.2, 100.4])), at: 100.2)
        writer.pause(at: 101)
        writer.event(RecordedEvent(t: 0, kind: .clear), at: 102)
        writer.event(RecordedEvent(t: 0, kind: .down, point: CGPoint(x: 0.5, y: 0.5)), at: 102)
        writer.event(RecordedEvent(t: 0, kind: .move, point: CGPoint(x: 0.5, y: 0.5)), at: 102)
        writer.event(RecordedEvent(t: 0, kind: .move, point: CGPoint(x: 0.9, y: 0.9)), at: 103)
        writer.resume(at: 105)
        writer.screen(frame, at: 105.5)
        _ = try await writer.finish(at: 106)
        let track = package.loadEvents()
        #expect(track.moves.map(\.p.x) == [0.1, 0.9])
        #expect(track.moves.last?.t == 1)
        #expect(track.clicks.isEmpty)
        #expect(track.drawings.first?.end == 1)
    }

    /// A screen that never changes sends one frame. The picture still has to last as long as the sound.
    @Test func aStillScreenAndAPause() async throws {
        let folder = TempFolder()
        let package = try RecordingPackage.create(named: "Still", in: folder.url)
        var project = Sample.project(duration: 0, size: Sample.size)
        project.frameRate = 30
        let writer = try RecordingWriter(package: package, project: project, isOffline: true)
        let frame = try #require(DemoSource.screen(.poster, at: 0, size: Sample.size))
        writer.event(RecordedEvent(t: 0, kind: .move, point: CGPoint(x: 0.5, y: 0.5)), at: 49)
        writer.screen(frame, at: 50)
        writer.event(RecordedEvent(t: 0, kind: .marker), at: 51)
        writer.pause(at: 51.5)
        writer.event(RecordedEvent(t: 0, kind: .marker), at: 53)
        writer.resume(at: 54.5)
        writer.event(RecordedEvent(t: 0, kind: .marker), at: 55)
        let done = try await writer.finish(at: 56)
        #expect(abs(done.duration - 3) < 0.001)
        #expect(abs(try await length(package.url.appendingPathComponent("screen.mov")) - 3) < 0.05)
        let events = package.loadEvents()
        #expect(events.moves.first == Sample.click(0, 0.5, 0.5))
        #expect(events.markers.count == 2 && abs(events.markers[1] - 2) < 0.001)
    }

    @Test func theFirstTwoChannelsAreKept() {
        #expect(AudioSamples.stereo([1, 2, 3, 4, 5, 6, 7, 8], channels: 4) == [1, 2, 5, 6])
        #expect(AudioSamples.stereo([1, 2, 3, 4, 5, 6], channels: 3) == [1, 2, 4, 5])
        #expect(AudioSamples.stereo([1, 2, 3], channels: 1) == [1, 2, 3])
    }

    @Test func mutingTheMicrophoneWritesSilenceAndKeepsThePlace() async throws {
        let folder = TempFolder()
        let package = try RecordingPackage.create(named: "Mute", in: folder.url)
        var project = Sample.project(duration: 0, size: .zero)
        project.kind = .audio
        let writer = try RecordingWriter(package: package, project: project)
        let tone = (0..<4800).map { Float(sin(Double($0) * 2 * .pi * 440 / 48_000)) * 0.5 }
        for index in 0..<30 {
            let time = 100 + Double(index) / 10
            // Turned on again half way through a buffer: that one is still silent.
            if index == 10 { writer.setMicrophoneMuted(true, at: time) }
            if index == 20 { writer.setMicrophoneMuted(false, at: time + 0.05) }
            writer.sound(.microphone, try #require(AudioSamples.make(tone, rate: 48_000, channels: 1, startFrame: Int((time * 48_000).rounded()))))
        }
        let done = try await writer.finish(at: 103)
        #expect(abs(done.duration - 3) < 0.01)
        let wave = try #require(await Waveform.load(package.url.appendingPathComponent("microphone.mov")))
        func loudest(_ from: Double, _ to: Double) -> Float {
            let count = Double(wave.peaks.count)
            return wave.peaks[Int(from / 3 * count)..<Int(to / 3 * count)].max() ?? 0
        }
        #expect(loudest(0.2, 0.9) > 0.3)
        #expect(loudest(1.05, 2.05) < 0.01)
        #expect(loudest(2.2, 2.9) > 0.3)
    }

    @Test func nothingRecordedIsAnError() async throws {
        let folder = TempFolder()
        let writer = try RecordingWriter(package: RecordingPackage.create(named: "Empty", in: folder.url), project: Sample.project(duration: 0, size: Sample.size))
        await #expect(throws: RecordError.noFrames) { _ = try await writer.finish(at: 10) }
    }

    /// Copies the files while they are being written, which is what a crash leaves behind.
    @Test func recoversAnInterruptedRecording() async throws {
        let folder = TempFolder()
        let package = try RecordingPackage.create(named: "Crash", in: folder.url)
        var project = Sample.project(duration: 0, size: Sample.size)
        project.frameRate = 15
        let writer = try RecordingWriter(package: package, project: project, isOffline: true)
        for index in 0..<120 {
            let time = Double(index) / 15
            writer.screen(try #require(DemoSource.screen(.poster, at: time, size: Sample.size)), at: 10 + time)
        }
        try await Task.sleep(for: .milliseconds(400))
        let crashed = RecordingPackage(url: folder.url.appendingPathComponent("Copy.windowrecord"))
        try FileManager.default.copyItem(at: package.url, to: crashed.url)
        writer.cancel()

        #expect(try crashed.load().isFinished == false)
        let recovered = try await crashed.recover()
        #expect(recovered.isFinished)
        #expect(recovered.duration >= 4, "only \(recovered.duration) s of 8 were saved")
        #expect(await crashed.frame(recovered, at: recovered.duration - 0.5) != nil)
    }

    @Test func importsAVideo() async throws {
        let folder = TempFolder()
        let (package, _) = try await Sample.recording(in: folder.url)
        let (copy, project) = try await RecordingPackage.importVideo(package.url.appendingPathComponent("screen.mov"), name: "Imported", into: folder.url, edits: Edits())
        #expect(project.kind == .imported && abs(project.duration - 2) < 0.05 && project.pixelSize == Sample.size)
        #expect(try copy.load() == project)
        let text = folder.url.appendingPathComponent("notes.mov")
        try Data("not a video".utf8).write(to: text)
        await #expect(throws: RecordError.unsupportedFile) { try await RecordingPackage.importVideo(text, name: "Bad", into: folder.url, edits: Edits()) }
    }

    @Test func speechIsFound() async throws {
        let folder = TempFolder()
        let (package, _) = try await Sample.recording(in: folder.url, duration: 4, camera: false)
        let wave = try #require(await Waveform.load(package.url.appendingPathComponent("microphone.mov")))
        #expect(abs(Double(wave.peaks.count) / Waveform.rate - 4) < 0.1)
        let speech = wave.speech
        #expect(speech.count == 1)
        #expect(abs((speech.first?.lowerBound ?? 0) - 0.65) < 0.2 && abs((speech.first?.upperBound ?? 0) - 2.85) < 0.2)
    }
}}

extension MediaTests { @Suite(.serialized) struct ExportTests {
    @Test(arguments: ExportSettings.Format.allCases)
    func everyFormatOpens(format: ExportSettings.Format) async throws {
        let folder = TempFolder()
        var (package, project) = try await Sample.recording(in: folder.url)
        project.edits.timeline.trim(end: 1.5)
        project.edits.timeline.split(at: 0.5)
        project.edits.timeline.setSpeed(2, for: project.edits.timeline.segments[1].id)
        project.edits.cursor.clickSound = true
        let before = try contents(package)
        let settings = ExportSettings(format: format, resolution: .original, frameRate: 30)
        let url = folder.url.appendingPathComponent("out").appendingPathExtension(format.fileExtension)
        try await Exporter.export(project, package: package, settings: settings, to: url, renderer: testRenderer) { _ in }
        // 0.5 s as recorded, and 1 s at twice the speed.
        if format == .gif {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            #expect(abs(CGImageSourceGetCount(source) - 15) <= 1)
            #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 480)
        } else {
            let asset = AVURLAsset(url: url)
            // AAC on its own is rounded up to whole packets.
            #expect(abs(try await asset.load(.duration).seconds - 1) < (format.hasPicture ? 0.06 : 0.12))
            #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
            let video = try await asset.loadTracks(withMediaType: .video)
            #expect(video.count == (format.hasPicture ? 1 : 0))
            if let track = video.first { #expect(try await track.load(.naturalSize) == settings.size(for: project)) }
        }
        #expect(try contents(package) == before, "the original recording changed")
    }

    @Test func cancellingLeavesNothingBehind() async throws {
        let folder = TempFolder()
        let (package, project) = try await Sample.recording(in: folder.url, duration: 3)
        let url = folder.url.appendingPathComponent("cancelled.mp4")
        let task = Task { try await Exporter.export(project, package: package, settings: ExportSettings(resolution: .p1080), to: url, renderer: testRenderer) { _ in } }
        try await Task.sleep(for: .milliseconds(120))
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// The file has to look like what the preview draws.
    @Test func theFileMatchesThePreview() async throws {
        let folder = TempFolder()
        let (package, project) = try await Sample.recording(in: folder.url)
        let settings = ExportSettings(format: .movProRes, resolution: .original, frameRate: 30)
        let url = folder.url.appendingPathComponent("out.mov")
        try await Exporter.export(project, package: package, settings: settings, to: url, renderer: testRenderer) { _ in }

        let media = await RecordingMedia.open(project, in: package.url)
        let plan = ScenePlan(project: project, events: package.loadEvents(), packageURL: package.url)
        let scene = try SceneBuilder.build(plan: plan, media: media, size: settings.size(for: project), frameRate: 30, renderer: testRenderer)
        let preview = AVAssetImageGenerator(asset: scene.composition), file = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        preview.videoComposition = scene.videoComposition
        for generator in [preview, file] { generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero }
        for time in [0.2, 1.0, 1.7] {
            let a = Pixels(try await preview.image(at: SceneBuilder.time(time)).image), b = Pixels(try await file.image(at: SceneBuilder.time(time)).image)
            #expect(a.difference(from: b) < 3, "at \(time) s they differ by \(a.difference(from: b))")
        }
    }

    @Test func aLongGIFIsRefused() async throws {
        let folder = TempFolder()
        let package = try RecordingPackage.create(named: "Long", in: folder.url)
        await #expect(throws: RecordError.gifTooLong) {
            try await Exporter.export(Sample.project(duration: 90), package: package, settings: ExportPreset.gif.settings, to: folder.url.appendingPathComponent("a.gif")) { _ in }
        }
    }

    @Test func sizesAndWarnings() {
        let project = Sample.project(size: CGSize(width: 1920, height: 1200))
        #expect(ExportSettings(resolution: .p720).size(for: project) == CGSize(width: 1152, height: 720))
        #expect(!ExportSettings(resolution: .p1080).enlarges(project))
        #expect(ExportSettings(resolution: .p1440).enlarges(project))
        #expect(ExportPreset.small.settings.estimatedSize(for: project) < ExportPreset.best.settings.estimatedSize(for: project))
        let vertical = ExportPreset.vertical.apply(to: project)
        #expect(ExportPreset.vertical.settings.size(for: vertical) == CGSize(width: 1080, height: 1920))
    }

    private func contents(_ package: RecordingPackage) throws -> [String: Int] {
        try FileManager.default.contentsOfDirectory(at: package.url, includingPropertiesForKeys: nil).filter { ["mov", "jsonl"].contains($0.pathExtension) }
            .reduce(into: [:]) { $0[$1.lastPathComponent] = try Data(contentsOf: $1).hashValue }
    }
}}
