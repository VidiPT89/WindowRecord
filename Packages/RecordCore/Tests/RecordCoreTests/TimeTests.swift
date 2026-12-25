import CoreGraphics
import Foundation
import Testing
@testable import RecordCore

struct GeometryTests {
    @Test func flipsBetweenAppKitAndCapture() {
        // A second display to the left of the main one and higher up, so with negative coordinates on both sides.
        let appKit = CGRect(x: -1920, y: 300, width: 1920, height: 1080)
        let capture = ScreenCoordinates.flip(appKit, mainDisplayHeight: 982)
        #expect(capture == CGRect(x: -1920, y: -398, width: 1920, height: 1080))
        #expect(ScreenCoordinates.flip(capture, mainDisplayHeight: 982) == appKit)
        #expect(ScreenCoordinates.flip(CGPoint(x: 10, y: 972), mainDisplayHeight: 982) == CGPoint(x: 10, y: 10))
    }

    @Test func normalisesOnAnyDisplay() {
        let geometry = CaptureGeometry(screenRect: CGRect(x: -1920, y: -398, width: 1920, height: 1080))
        #expect(geometry.normalize(CGPoint(x: -960, y: 142)) == CGPoint(x: 0.5, y: 0.5))
        #expect(geometry.normalize(CGPoint(x: -1920, y: -398)) == .zero)
    }

    @Test(arguments: [(1.0, 1001.0, 700.0), (2.0, 1512.0, 982.0), (2.0, 333.3, 200.7)])
    func pixelSizesAreEven(scale: Double, width: Double, height: Double) {
        let size = ScreenCoordinates.pixelSize(points: CGSize(width: width, height: height), scale: scale)
        #expect(size.width.truncatingRemainder(dividingBy: 2) == 0 && size.height.truncatingRemainder(dividingBy: 2) == 0)
        #expect(abs(size.width - width * scale) <= 1 && abs(size.height - height * scale) <= 1)
    }

    @Test func aWindowThatMovesOrChangesShape() {
        let before = CaptureGeometry(screenRect: CGRect(x: 100, y: 100, width: 800, height: 600))
        let moved = CaptureGeometry(screenRect: CGRect(x: 400, y: 50, width: 800, height: 600))
        #expect(before.normalize(CGPoint(x: 300, y: 250)) == moved.normalize(CGPoint(x: 600, y: 200)))
        // Twice as wide in the same frame: it is scaled down and leaves the bottom half empty.
        let rect = CGRect(x: 0, y: 0, width: 1, height: 0.5)
        let resized = CaptureGeometry(screenRect: CGRect(x: 0, y: 0, width: 1600, height: 600), frameRect: rect)
        #expect(resized.normalize(CGPoint(x: 1600, y: 600)) == CGPoint(x: 1, y: 0.5))
    }
}

struct ClockTests {
    @Test func removesEveryPause() {
        var clock = RecordingClock()
        #expect(clock.mediaTime(5) == nil)
        clock.start(at: 100)
        #expect(clock.mediaTime(99.9) == nil)
        #expect(clock.mediaTime(103) == 3)
        clock.pause(at: 105)
        #expect(clock.mediaTime(106) == nil)
        #expect(clock.elapsed(109) == 5)
        clock.resume(at: 110)
        #expect(clock.mediaTime(111) == 6)
        clock.pause(at: 112)
        clock.resume(at: 120)
        #expect(clock.mediaTime(121) == 8)
        // A late buffer from before a pause still lands where it belongs.
        #expect(clock.mediaTime(104) == 4)
        #expect(clock.mediaTime(107) == nil)
        #expect(clock.elapsed(121) == 8)
    }

    @Test func aPauseBeforeTheFirstFrame() {
        var clock = RecordingClock()
        clock.pause(at: 95)
        clock.start(at: 98)
        clock.resume(at: 101)
        #expect(clock.mediaTime(103) == 2)
    }

    /// Thirty minutes with a sound card that runs slightly fast and a pause every three minutes.
    @Test func soundStaysInStepForThirtyMinutes() {
        var clock = RecordingClock()
        clock.start(at: 0)
        var aligner = AudioAligner(sampleRate: 1000, channels: 1)
        var host = 0.0, nextPause = 180.0, worst = 0.0
        while clock.elapsed(host) < 1800 {
            if host > nextPause {
                clock.pause(at: host)
                host += 7.3
                clock.resume(at: host)
                nextPause = host + 180
            }
            if let time = clock.mediaTime(host) {
                _ = aligner.align([Float](repeating: 0.1, count: 20), at: time)
                worst = max(worst, abs(Double(aligner.frames) / 1000 - (time + 0.02)))
            }
            host += 0.02 * 0.9997
        }
        #expect(worst < 0.04, "drifted \(worst) s")
    }
}

struct AlignerTests {
    @Test func fillsGapsAndDropsOverlaps() {
        var aligner = AudioAligner(sampleRate: 100, channels: 2)
        let late = aligner.align([1, 1, 1, 1], at: 0.5)
        #expect(late.count == 104)
        let onTime = aligner.align([Float](repeating: 1, count: 20), at: 0.52)
        #expect(onTime.count == 20)
        let early = aligner.align([Float](repeating: 1, count: 20), at: 0.57)
        #expect(early.count == 10)
        let silence = aligner.pad(to: 1)
        #expect(silence.count == (100 - 67) * 2)
        #expect(aligner.frames == 100)
        let nothing = aligner.pad(to: 0.5)
        #expect(nothing.isEmpty)
    }
}

struct BlockingTests {
    /// More waiting work than any Mac has cores, and all of it has to be under way at once.
    @Test func waitingWorkLeavesRoomForTheRest() async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        let started = DispatchSemaphore(value: 0), leave = DispatchSemaphore(value: 0)
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<count {
                group.addTask {
                    try await runBlocking { _ in
                        started.signal()
                        return leave.wait(timeout: .now() + 10) == .success
                    }
                }
            }
            group.addTask {
                try await runBlocking { _ in
                    for _ in 0..<count where started.wait(timeout: .now() + 5) != .success { return false }
                    for _ in 0..<count { leave.signal() }
                    return true
                }
            }
            for try await isRight in group { #expect(isRight) }
        }
    }

    @Test func cancellingReachesTheWork() async {
        let work = Task { try await runBlocking { isCancelled in while !isCancelled() { usleep(1000) } } }
        work.cancel()
        _ = await work.result
        #expect(work.isCancelled)
    }
}

struct TimelineTests {
    @Test func splitsRemovesAndRestores() throws {
        var timeline = Timeline(duration: 10)
        timeline.split(at: 4)
        timeline.split(at: 6)
        let tooClose = timeline.split(at: 6.05)
        #expect(!tooClose)
        #expect(timeline.segments.count == 3)
        let middle = timeline.segments[1].id
        timeline.remove(middle)
        #expect(timeline.outputDuration == 8)
        #expect(timeline.sourceTime(output: 5) == 7)
        #expect(timeline.outputTime(source: 7) == 5)
        #expect(timeline.outputTime(source: 5) == 4)
        #expect(!timeline.isKept(5))
        timeline.restore(middle)
        #expect(timeline.outputDuration == 10)
    }

    @Test func neverEndsUpEmpty() {
        var timeline = Timeline(duration: 3)
        let removed = timeline.remove(timeline.segments[0].id)
        #expect(!removed)
        timeline.trim(start: 50)
        #expect(timeline.outputDuration > 0)
        timeline.trim(end: -1)
        #expect(timeline.outputDuration > 0)
    }

    @Test func speedChangesTheLength() {
        var timeline = Timeline(duration: 10)
        timeline.split(at: 5)
        timeline.setSpeed(2, for: timeline.segments[1].id)
        #expect(timeline.outputDuration == 7.5)
        #expect(timeline.sourceTime(output: 6) == 7)
        #expect(timeline.outputTime(source: 7) == 6)
        timeline.setSpeed(9, for: timeline.segments[1].id)
        #expect(timeline.segments[1].speed == 4)
    }

    @Test func trimsBothEnds() {
        var timeline = Timeline(duration: 10)
        timeline.trim(start: 2)
        timeline.trim(end: 7)
        #expect(timeline.outputDuration == 5)
        #expect(timeline.sourceTime(output: 0) == 2)
        timeline.trim(start: 0)
        #expect(timeline.outputDuration == 7)
    }

    @Test func bothDirectionsAgree() {
        var timeline = Timeline(duration: 20)
        for time in [3.0, 8, 12, 17] { timeline.split(at: time) }
        timeline.remove(timeline.segments[1].id)
        timeline.setSpeed(0.5, for: timeline.segments[2].id)
        timeline.setSpeed(3, for: timeline.segments[3].id)
        for step in 0..<100 {
            let output = timeline.outputDuration * Double(step) / 100
            #expect(abs(timeline.outputTime(source: timeline.sourceTime(output: output)) - output) < 0.0001)
        }
    }
}

struct GainTests {
    @Test func rampsNeverOverlap() {
        let curve = GainCurve(volume: 0.8, duration: 10, fadeIn: 1, fadeOut: 2, ducked: [3...4, 4.3...5, 8.5...9.5])
        for (a, b) in zip(curve.ramps, curve.ramps.dropFirst()) {
            #expect(a.end <= b.start + 0.0011)
            #expect(abs(a.to - b.from) < 0.0001)
        }
        #expect(curve.ramps.first?.from == 0)
        #expect(curve.ramps.last?.to == 0)
        #expect(curve.ramps.contains { abs($0.from - 0.8 * GainCurve.duckedLevel) < 0.001 })
    }
}

struct TimeLimitTests {
    @Test func answersInTime() async throws {
        #expect(try await withTimeLimit(5) { 7 } == 7)
    }

    @Test func givesUpOnSilence() async {
        await #expect(throws: RecordError.noAnswer) {
            try await withTimeLimit(0.1) { try await Task.sleep(for: .seconds(30)) }
        }
    }
}
