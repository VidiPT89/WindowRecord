@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import RecordCore

struct BrandingTests {
    private let size = CGSize(width: 800, height: 500)

    private func card(_ title: String, seconds: Double = 2) -> TitleCard {
        var card = TitleCard()
        card.visible = true
        card.title = title
        card.seconds = seconds
        return card
    }

    private func render(_ project: Project, folder: URL? = nil, card: CardMoment? = nil) throws -> Pixels {
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))
        let image = testRenderer.image(ScenePlan(project: project, events: EventTrack(), packageURL: folder), at: 1, screen: red, camera: nil, card: card, size: size)
        return Pixels(try #require(testRenderer.context.createCGImage(image, from: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)))
    }

    /// The pixels that are not the red of the recording.
    private func marked(_ pixels: Pixels) -> [CGPoint] {
        stride(from: 0, to: 800, by: 4).flatMap { x in stride(from: 0, to: 500, by: 4).compactMap { y in
            let pixel = pixels[x, y]
            return pixel.g > 60 && pixel.b > 60 ? CGPoint(x: x, y: y) : nil
        } }
    }

    @Test func aWatermarkStaysInItsCorner() throws {
        let folder = TempFolder()
        let logo = try #require(CGContext(data: nil, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        logo.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        logo.fill(CGRect(x: 0, y: 0, width: 300, height: 100))
        try RecordingPackage.write(try #require(logo.makeImage()), to: folder.url.appendingPathComponent("logo.png"), type: .png)
        var project = Sample.project()
        project.edits.look = LookPreset.plain.look
        project.edits.watermark.opacity = 1
        #expect(try marked(render(project, folder: folder.url)).isEmpty)
        for text in [false, true] {
            project.edits.watermark.visible = true
            project.edits.watermark.image = text ? nil : "logo.png"
            project.edits.watermark.text = text ? "ividi.dev" : ""
            for place in Watermark.Place.allCases {
                project.edits.watermark.place = place
                let points = try marked(render(project, folder: folder.url))
                #expect(!points.isEmpty)
                #expect(points.allSatisfy { ($0.x < 400) == (place == .topLeft || place == .bottomLeft) && ($0.y < 250) == (place == .topLeft || place == .topRight) }, "\(place)")
            }
        }
        // A logo that is gone is not a reason to fail.
        project.edits.watermark.image = "missing.png"
        #expect(try marked(render(project, folder: folder.url)).isEmpty)
    }

    @Test func titlesFadeIntoTheRecording() throws {
        var project = Sample.project()
        project.edits.look = LookPreset.plain.look
        project.edits.opening = card("Hello", seconds: 3)
        func at(_ elapsed: Double, opening: Bool = true) throws -> Pixels {
            try render(project, card: CardMoment(card: project.edits.opening, elapsed: elapsed, isOpening: opening))
        }
        #expect(try at(1.5)[5, 5].r < 60)
        #expect(try !marked(at(1.5)).isEmpty, "there is no text")
        #expect(try at(2.99)[5, 5].r > 230)
        #expect(try at(0, opening: false)[5, 5].r > 230)
        #expect(try at(1, opening: false)[5, 5].r < 60)
    }

    @Test func titleTextCanBeRead() {
        #expect(SceneRenderer.cardInk(LookPreset.paper.look.background).ink != RGB(1, 1, 1))
        #expect(SceneRenderer.cardInk(LookPreset.dusk.look.background).ink == RGB(1, 1, 1))
        #expect(SceneRenderer.cardInk(Background(kind: .none)).ink == RGB(1, 1, 1))
    }

    @Test func titlesAddTimeOnlyWhenThereIsSomethingToRead() {
        var project = Sample.project()
        project.edits.opening = card("  ")
        #expect(project.outputDuration == 10)
        project.edits.opening = card("Title", seconds: 99)
        project.edits.closing = card("End", seconds: 2)
        #expect(project.lead == TitleCard.range.upperBound && project.outputDuration == 20)
        #expect(project.outputTime(source: 4) == 12 && project.sourceTime(output: 12) == 4 && project.sourceTime(output: 1) == 0)
        #expect(ExportSettings(format: .m4a).prepared(project).outputDuration == 10)
        project.kind = .image
        #expect(project.outputDuration == 10)
        #expect(Captions.srt([Caption(start: 1, end: 2, text: "Hi")], on: project.edits.timeline, delay: 2.5).contains("00:00:03,500 --> 00:00:04,500"))
    }

    @Test func chaptersFollowTheCutsAndStartAtZero() {
        var project = Sample.project(duration: 100)
        project.edits.chapters = [Chapter(time: 60, title: "End"), Chapter(time: 30, title: "Middle\npart"), Chapter(time: 45, title: "Gone"), Chapter(time: 61, title: " ")]
        #expect(Chapters.text(Chapters.entries(of: project, opening: "Start")) == "0:00 Start\n0:30 Middle part\n0:45 Gone\n1:00 End\n")
        project.edits.timeline.split(at: 40)
        project.edits.timeline.split(at: 50)
        project.edits.timeline.remove(project.edits.timeline.segments[1].id)
        project.edits.opening = card("Title", seconds: 5)
        let entries = Chapters.entries(of: project, opening: "Start")
        #expect(entries.map(\.second) == [0, 35, 55])
        #expect(Chapters.areReady(entries, duration: project.outputDuration))
        #expect(!Chapters.areReady(entries, duration: 60))
        #expect(!Chapters.areReady(Array(entries.prefix(2)), duration: 95))
        // A chapter right after the title takes the title in.
        project.edits.chapters = [Chapter(time: 1, title: "First"), Chapter(time: 60, title: "Second")]
        #expect(Chapters.entries(of: project, opening: "Start") == [.init(second: 0, title: "First"), .init(second: 55, title: "Second")])
        // A chapter at the very beginning needs no other before it.
        project.edits.opening.visible = false
        project.edits.chapters = [Chapter(time: 0, title: "First")]
        #expect(Chapters.text(Chapters.entries(of: project, opening: "Start")) == "0:00 First\n")
        #expect(Chapters.text([.init(second: 0, title: "a"), .init(second: 3725, title: "b")]) == "0:00:00 a\n1:02:05 b\n")
        project.edits.chapters = []
        #expect(Chapters.entries(of: project, opening: "Start").isEmpty)
    }
}

extension MediaTests { @Suite(.serialized) struct TitleTests {
    @Test func aThinStripCanBeExported() async throws {
        let folder = TempFolder()
        var (package, project) = try await Sample.recording(in: folder.url, duration: 1)
        project.edits.look = LookPreset.plain.look
        project.edits.canvas.crop = CGRect(x: 0, y: 0, width: 1, height: 0.03)
        for format in [ExportSettings.Format.mp4, .mp4HEVC] {
            let settings = ExportSettings(format: format, resolution: .p1080, frameRate: 30), size = settings.size(for: project)
            #expect(max(size.width, size.height) <= 8192)
            let url = folder.url.appendingPathComponent("strip-\(format.rawValue).mp4")
            try await Exporter.export(project, package: package, settings: settings, to: url, renderer: testRenderer) { _ in }
            #expect(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first?.load(.naturalSize) == size)
        }
    }

    @Test func titlesAreAddedToTheVideoAndTheSoundWaits() async throws {
        let folder = TempFolder()
        var (package, project) = try await Sample.recording(in: folder.url, duration: 3)
        project.edits.look = LookPreset.plain.look
        project.edits.audio.systemMuted = true
        project.edits.opening.visible = true
        project.edits.opening.title = "Before"
        project.edits.opening.seconds = 2
        project.edits.closing = project.edits.opening
        project.edits.closing.title = "After"
        let url = folder.url.appendingPathComponent("titles.mp4")
        try await Exporter.export(project, package: package, settings: ExportSettings(format: .mp4, resolution: .original, frameRate: 30), to: url, renderer: testRenderer) { _ in }
        let asset = AVURLAsset(url: url)
        #expect(abs(try await asset.load(.duration).seconds - 7) < 0.05)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        func corner(_ time: Double) async throws -> Int {
            let pixels = Pixels(try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image)
            return pixels[4, 4].r + pixels[4, 4].g + pixels[4, 4].b
        }
        let title = try await corner(1), recording = try await corner(3.5), end = try await corner(6.5)
        #expect(abs(title - end) < 12)
        #expect(abs(title - recording) > 30, "the title covers the recording, or never shows")

        // The voice starts with the recording: silence before, and the same sound after the same delay.
        let wave = try #require(await Waveform.load(url)), original = try #require(await Waveform.load(package.url.appendingPathComponent("microphone.mov")))
        let rate = Waveform.rate
        #expect((wave.peaks[..<Int(1.9 * rate)].max() ?? 0) < 0.01)
        #expect((wave.peaks.dropFirst(Int(5.2 * rate)).max() ?? 0) < 0.01)
        let threshold: Float = 0.05
        let first = try #require(wave.peaks.firstIndex { $0 > threshold }), source = try #require(original.peaks.firstIndex { $0 > threshold })
        #expect(abs(Double(first) / rate - 2 - Double(source) / rate) < 0.05)
    }
} }
