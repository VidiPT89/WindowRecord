@preconcurrency import AVFoundation
import AppKit
import RecordCore
import UniformTypeIdentifiers

/// A voice being recorded in the editor.
@MainActor @Observable
final class NarrationTake {
    enum Phase: Equatable { case preparing, counting(Int), recording }

    fileprivate(set) var phase = Phase.preparing
    /// 0...1
    fileprivate(set) var level = 0.0
    /// Where it began, in seconds of the finished video.
    fileprivate(set) var origin = 0.0

    @ObservationIgnored fileprivate let recorder: NarrationRecorder
    @ObservationIgnored fileprivate var feed: DeviceFeed?
    @ObservationIgnored fileprivate var pretend: DemoSource?
    @ObservationIgnored fileprivate var work: Task<Void, Never>?
    /// Seconds between the clock of the Mac and the place in the video, while it plays.
    @ObservationIgnored fileprivate var shift: Double?

    fileprivate init(url: URL) { recorder = NarrationRecorder(url: url) }

    fileprivate func stopListening() {
        work?.cancel()
        feed?.send(to: nil)
        feed?.stop()
        if let pretend { Task { await pretend.stop() } }
    }
}

/// Voice and music added after recording.
extension EditorModel {
    // MARK: Voice

    /// Counts down, plays the video from here and writes what is said.
    func startNarration() {
        guard take == nil, isReady, !isStill else { return }
        pause()
        endCropping()
        problem = nil
        // In a cut there is nothing to speak over, and at the very end there is no time.
        var place = timeline.outputTime(source: playhead)
        if timeline.outputDuration - place < Narration.minimumLength * 2 { place = 0 }
        seek(to: timeline.sourceTime(output: place))
        let take = NarrationTake(url: package.url.appendingPathComponent("voice-\(UUID().uuidString.prefix(8)).caf"))
        self.take = take
        take.work = Task { await run(take) }
    }

    private func run(_ take: NarrationTake) async {
        let isDemo = project.isDemo || AppEnvironment.isTesting
        if !isDemo, await !Permissions.shared.request(.microphone) {
            if self.take === take { self.take = nil }
            return problem = L("The microphone is not allowed. Turn it on in System Settings.")
        }
        guard !Task.isCancelled else { return }
        // It listens from the countdown on, so that the first word is never late.
        if isDemo {
            var options = DemoSource.Options(microphone: true, system: false)
            options.picture = .none
            let pretend = DemoSource(options: options)
            take.pretend = pretend
            try? await pretend.start(into: take.recorder)
        } else {
            let feed = DeviceFeed(.microphone)
            take.feed = feed
            feed.send(to: take.recorder)
            await feed.start(deviceID: AppSettings.shared.values.microphoneID)
        }
        for number in stride(from: 3, to: 0, by: -1) {
            guard !Task.isCancelled else { return }
            take.phase = .counting(number)
            try? await Task.sleep(for: .milliseconds(AppEnvironment.isTesting ? 100 : 900))
        }
        guard !Task.isCancelled else { return }
        player.isMuted = !AppSettings.shared.values.hearsVideoInNarration
        take.origin = position
        await playFromHere()
        guard !Task.isCancelled else { return }
        take.phase = .recording
        let began = Date()
        while !Task.isCancelled {
            guard isPlaying, cardPlace != .closing else { return finishNarration() }
            if let clock = player.currentItem?.timebase, CMTimebaseGetRate(clock) > 0 {
                take.shift = CMTimebaseGetTime(clock).seconds - CMClockGetTime(CMClockGetHostTimeClock()).seconds
            }
            take.level = isDemo ? DemoSource.microphoneLevel(at: Date().timeIntervalSince(began)) : take.feed?.level ?? 0
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Keeps what was said so far.
    func finishNarration() {
        guard let take else { return }
        stop(take)
        do {
            guard let shift = take.shift else { return discard(take) }
            guard let heard = try take.recorder.finish() else {
                discard(take)
                return problem = L("The microphone gave no sound. Check that it is connected.")
            }
            // What came before the video started is left out.
            let first = heard.start + shift, begin = max(first, take.origin)
            let end = min(first + heard.length, project.lead + timeline.outputDuration)
            guard end - begin >= Narration.minimumLength else { return discard(take) }
            let new = Narration(file: take.recorder.url.lastPathComponent, start: timeline.sourceTime(output: begin - project.lead), offset: begin - first, length: end - begin)
            change { $0.add(new) }
            selection = .narration(new.id)
            seek(to: new.start)
        } catch {
            discard(take)
            problem = describe(error)
        }
    }

    func cancelNarration() {
        guard let take else { return }
        stop(take)
        discard(take)
        seek(to: project.sourceTime(output: take.origin))
    }

    private func stop(_ take: NarrationTake) {
        take.stopListening()
        pause()
        player.isMuted = false
        self.take = nil
    }

    private func discard(_ take: NarrationTake) {
        _ = try? take.recorder.finish()
        try? FileManager.default.removeItem(at: take.recorder.url)
    }

    // MARK: Music

    func chooseMusic() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await addMusic(url) }
    }

    /// Copies a song into the recording, so that it never goes missing.
    func addMusic(_ url: URL) async {
        problem = nil
        let asset = AVURLAsset(url: url)
        let tracks = try? await asset.loadTracks(withMediaType: .audio), isProtected = try? await asset.load(.hasProtectedContent)
        guard tracks?.isEmpty == false, isProtected != true else { return problem = L("This song cannot be used. It may be protected or damaged.") }
        let name = "music-\(UUID().uuidString.prefix(8)).\(url.pathExtension.lowercased())", target = package.url.appendingPathComponent(name)
        do {
            try await Task.detached { try FileManager.default.copyItem(at: url, to: target) }.value
            change {
                $0.music.file = name
                $0.music.name = url.deletingPathExtension().lastPathComponent
            }
        } catch { problem = describe(error) }
    }
}
