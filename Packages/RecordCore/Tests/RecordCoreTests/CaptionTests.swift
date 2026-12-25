import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import RecordCore

struct CaptionTests {
    private func words(_ text: String, from start: Double = 0, each: Double = 0.3) -> [TimedText] {
        text.split(separator: " ").enumerated().map { TimedText(($0 == 0 ? "" : " ") + $1, start: start + Double($0) * each, end: start + Double($0 + 1) * each) }
    }

    @Test func captionsBreakAtPausesAndSentences() {
        let list = Captions.group(words("Welcome to this short tour. Here is the library") + words("and the editor", from: 6), duration: 20)
        #expect(list.map(\.text) == ["Welcome to this short tour.", "Here is the library", "and the editor"])
        #expect(list[2].start == 6)
    }

    @Test func captionsAreShortAndNeverOverlap() {
        let list = Captions.group(words(Array(repeating: "palavra", count: 200).joined(separator: " "), each: 0.25), duration: 50)
        #expect(list.count > 5)
        for caption in list { #expect(caption.text.count <= Captions.maximumLength && caption.end - caption.start <= Captions.maximumTime + 0.01) }
        for (a, b) in zip(list, list.dropFirst()) { #expect(a.end <= b.start + 0.0001) }
        #expect(list.map(\.text).joined(separator: " ").split(separator: " ").count == 200)
    }

    @Test func pausesAreNotPartOfACaption() {
        let list = Captions.fit([Caption(start: 0, end: 4.8, text: "a"), Caption(start: 4.8, end: 9, text: "b"), Caption(start: 20, end: 21, text: "c")], to: [0.1...4.2, 6.3...8.9])
        #expect(list[0].start == 0.05 && abs(list[0].end - 4.6) < 0.001)
        #expect(list[1].start == 6.25 && list[1].end == 9)
        #expect(list[2].start == 20 && list[2].end == 21)
    }

    @Test func nothingSaidIsNoCaptions() {
        #expect(Captions.group([], duration: 5).isEmpty)
        #expect(Captions.group([TimedText("  ", start: 0, end: 1)], duration: 5).isEmpty)
    }

    @Test func subtitlesFollowTheCutAndTheSpeed() {
        var timeline = Timeline(duration: 20)
        timeline.remove([2...6])
        timeline.split(at: 10)
        timeline.setSpeed(2, for: timeline.segment(at: 15)!.id)
        let captions = [Caption(start: 12, end: 14, text: "Third"), Caption(start: 0.5, end: 1.5, text: "First\n\nline"), Caption(start: 3, end: 5, text: "Cut"), Caption(start: 7, end: 8, text: " ")]
        #expect(Captions.srt(captions, on: timeline) == "1\n00:00:00,500 --> 00:00:01,500\nFirst\nline\n\n2\n00:00:07,000 --> 00:00:08,000\nThird\n")
        #expect(Captions.stamp(3661.0405) == "01:01:01,041")
    }

    @Test func olderProjectsOpenWithoutCaptions() throws {
        let data = Data(#"{"formatVersion":1,"id":"6F1F6C1E-5C3A-4F44-9D9E-1B8E2B4B0A11","name":"Old","edits":{"audio":{"ducking":false}}}"#.utf8)
        let project = try Project.decode(data)
        #expect(project.edits.captions.isEmpty && project.edits.annotations.isEmpty && project.edits.captionStyle.visible)
        #expect(!project.edits.audio.ducking && !project.edits.audio.cleanVoice)
        var new = project
        new.edits.captions = [Caption(start: 1, end: 2, text: "Olá")]
        new.edits.annotations = [Annotation(kind: .arrow, start: 0, end: 1, from: .zero, to: CGPoint(x: 0.5, y: 0.5))]
        #expect(try Project.decode(new.encoded()) == new)
    }
}

struct SilenceTests {
    /// Speech at 2...4 and 7...9 of 12 seconds, over a quiet room.
    private let wave = Waveform(peaks: (0..<600).map { (100..<200).contains($0) || (350..<450).contains($0) ? 0.4 : 0.004 })

    @Test func findsPausesAndLeavesAMargin() {
        let ranges = Silence.ranges(in: wave, duration: 12, minimum: 0.7)
        #expect(ranges.count == 3)
        #expect(ranges[0].lowerBound == 0 && abs(ranges[0].upperBound - 1.85) < 0.03)
        #expect(abs(ranges[1].lowerBound - 4.15) < 0.03 && abs(ranges[1].upperBound - 6.85) < 0.03)
        #expect(ranges[2].upperBound == 12)
        #expect(Silence.ranges(in: wave, duration: 12, minimum: 2.75).count == 1)
    }

    @Test func clicksKeepTheirMoment() {
        let ranges = Silence.ranges(in: wave, duration: 12, minimum: 0.4, busy: [5.5])
        #expect(!ranges.contains { $0.contains(5.5) || $0.contains(6.3) })
        #expect(ranges.count == 3 || ranges.count == 4)
    }

    @Test func aMutedMicrophoneIsNotCut() {
        #expect(Silence.ranges(in: Waveform(peaks: Array(repeating: 0.001, count: 500)), duration: 10, minimum: 0.5).isEmpty)
        #expect(Silence.ranges(in: Waveform(peaks: []), duration: 10, minimum: 0.5).isEmpty)
    }

    @Test func removingKeepsEverythingElse() {
        var timeline = Timeline(duration: 12)
        timeline.split(at: 5)
        timeline.setSpeed(2, for: timeline.segments[1].id)
        let changed = timeline.remove([0...1.85, 4.15...6.85, 9.15...12])
        #expect(changed)
        #expect(abs(timeline.pieces.reduce(0) { $0 + $1.sourceEnd - $1.sourceStart } - 4.6) < 0.001)
        #expect(!timeline.isKept(5) && timeline.isKept(3) && timeline.isKept(8))
        #expect(timeline.segment(at: 8)?.speed == 2 && timeline.segment(at: 3)?.speed == 1)
        #expect(timeline.segments.first?.start == 0 && timeline.segments.last?.end == 12)
        for (a, b) in zip(timeline.segments, timeline.segments.dropFirst()) { #expect(a.end == b.start) }
    }

    @Test func neverRemovesEverything() {
        var timeline = Timeline(duration: 5)
        let before = timeline
        let all = timeline.remove([0...5]), none = timeline.remove([])
        #expect(!all && !none && timeline == before)
    }
}

struct OverlayTests {
    private let size = CGSize(width: 800, height: 500)
    private let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))

    private func render(_ change: (inout Project) -> Void, at time: Double = 1) throws -> Pixels {
        var project = Sample.project()
        project.edits.look = LookPreset.plain.look
        change(&project)
        return Pixels(try #require(testRenderer.cgImage(ScenePlan(project: project, events: EventTrack()), at: time, screen: blue, size: size)))
    }

    private func isBlue(_ p: (r: Int, g: Int, b: Int)) -> Bool { p.b > 235 && p.r < 20 }

    @Test func captionsAreDrawnOnlyInTheirTime() throws {
        let set: (inout Project) -> Void = { $0.edits.captions = [Caption(start: 0.5, end: 2, text: "Olá a todos, bem-vindos à aplicação")] }
        #expect(!isBlue(try render(set)[400, 462]))
        #expect(isBlue(try render(set, at: 3)[400, 462]))
        #expect(isBlue(try render(set)[400, 30]))
        let top = try render { set(&$0); $0.edits.captionStyle.place = .top }
        #expect(!isBlue(top[400, 38]) && isBlue(top[400, 462]))
        let hidden = try render { set(&$0); $0.edits.captionStyle.visible = false }
        #expect(isBlue(hidden[400, 462]))
    }

    @Test func longCaptionsStayInsideThePicture() throws {
        let pixels = try render { $0.edits.captions = [Caption(start: 0, end: 5, text: String(repeating: "uma legenda muito comprida ", count: 5))] ; $0.edits.captionStyle.size = 1.8 }
        for y in stride(from: 0, to: 500, by: 5) { #expect(isBlue(pixels[8, y]) && isBlue(pixels[791, y])) }
    }

    @Test func arrowsFramesAndTextLandWhereTheyShould() throws {
        let frame = Annotation(kind: .frame, start: 0, end: 5, from: CGPoint(x: 0.25, y: 0.2), to: CGPoint(x: 0.75, y: 0.6))
        let pixels = try render { $0.edits.annotations = [frame] }
        #expect(pixels[200, 200].r > 200 && pixels[600, 200].r > 200 && pixels[400, 100].r > 200 && pixels[400, 300].r > 200)
        #expect(isBlue(pixels[400, 200]))

        let arrow = Annotation(kind: .arrow, start: 0, end: 5, from: CGPoint(x: 0.2, y: 0.5), to: CGPoint(x: 0.8, y: 0.5))
        #expect(try render { $0.edits.annotations = [arrow] }[300, 250].r > 200)
        #expect(isBlue(try render({ $0.edits.annotations = [arrow] }, at: 7)[300, 250]))

        let text = Annotation(kind: .text, start: 0, end: 5, from: CGPoint(x: 0.5, y: 0.25), to: .zero, text: "Aqui")
        let label = try render { $0.edits.annotations = [text] }
        #expect((380..<420).contains { label[$0, 117].r > 200 } && isBlue(label[400, 300]))
    }

    @Test func overlaysMoveWithTheZoom() throws {
        let frame = Annotation(kind: .frame, start: 0, end: 10, from: CGPoint(x: 0.4, y: 0.4), to: CGPoint(x: 0.6, y: 0.6))
        let pixels = try render({
            $0.edits.annotations = [frame]
            $0.edits.zooms = [ZoomBlock(start: 0, end: 10, scale: 2, focus: CGPoint(x: 0.5, y: 0.5), followsPointer: false)]
        }, at: 5)
        // Twice as large around the middle: 0.4 becomes 0.3.
        #expect(pixels[240, 250].r > 200 && pixels[560, 250].r > 200 && isBlue(pixels[400, 250]))
    }
}

/// The voice file must stay in step with the picture.
@Suite(.serialized) struct VoiceTests {
    @Test func cleaningKeepsLengthAndTiming() async throws {
        let folder = TempFolder()
        let source = folder.url.appendingPathComponent("microphone.caf"), clean = folder.url.appendingPathComponent(VoiceCleaner.fileName)
        let rate = 48_000.0
        // Bursts of a voice-like hum over noise.
        var seed: UInt64 = 7
        let samples = (0..<Int(rate * 4)).map { index -> Float in
            let t = Double(index) / rate
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = (Double(seed >> 40) / Double(1 << 24) - 0.5) * 0.02
            return Float(noise) + DemoSource.sample(.microphone, at: t)
        }
        try ToneFile.write(samples, rate: rate, to: source)
        do { try await VoiceCleaner.clean(source, to: clean) { _ in } } catch {
            // Machines without the effect, such as some servers, cannot run this one.
            withKnownIssue("sound isolation is not available here", isIntermittent: true) { throw error }
            return
        }
        let file = try AVAudioFile(forReading: clean)
        #expect(file.length == AVAudioFramePosition(samples.count))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).count == 2)
    }

    @Test func cancellingLeavesNothing() async throws {
        let folder = TempFolder()
        let source = folder.url.appendingPathComponent("microphone.caf"), clean = folder.url.appendingPathComponent(VoiceCleaner.fileName)
        try ToneFile.write([Float](repeating: 0.1, count: 48_000 * 60), rate: 48_000, to: source)
        let task = Task { try await VoiceCleaner.clean(source, to: clean) { _ in } }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["microphone.caf"])
    }
}
