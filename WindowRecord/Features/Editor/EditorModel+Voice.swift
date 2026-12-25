import AppKit
import RecordCore
import UniformTypeIdentifiers

/// A pause that can be cut. Nothing changes until it is confirmed.
struct SilenceCut: Identifiable, Equatable {
    var range: ClosedRange<Double>
    var isAccepted = true
    var id: Double { range.lowerBound }
}

enum VoiceWork: Equatable {
    case language(Double), listening(Double), cleaning(Double)
}

/// Captions, pauses and the clean voice.
extension EditorModel {
    var canListen: Bool { (project.spokenTrack != nil || !edits.narrations.isEmpty) && !isStill }

    // MARK: Captions

    func makeCaptions(language: String) {
        guard voiceTask == nil, canListen else { return }
        problem = nil
        let run = startVoiceWork(.listening(0)), previous = lastVoiceTask
        let folder = package.url, length = duration, project = project
        voiceTask = Task {
            defer { endVoiceWork(run) }
            await previous?.value
            do {
                let made = project.isDemo ? Self.demoCaptions(duration: length) : try await Self.listen(to: project, in: folder, language: language) { step in
                    Task { @MainActor in self.show(step, of: run) }
                }
                guard !Task.isCancelled else { return }
                if made.isEmpty { problem = L("No speech was found in this recording.") } else { change { $0.captions = made } }
            } catch {
                if !Task.isCancelled { problem = error is RecordError ? describe(error) : L("The captions could not be made: %@", error.localizedDescription) }
            }
        }
    }

    /// What is said in the recording, and in the voices added to it.
    private static func listen(to project: Project, in folder: URL, language: String, step: @escaping @Sendable (Transcriber.Step) -> Void) async throws -> [Caption] {
        let edits = project.edits, files = Set(edits.narrations.map(\.file)).sorted()
        let total = Double(files.count + (project.spokenTrack == nil ? 0 : 1))
        var done = 0.0
        func hear(_ name: String, duration: Double) async throws -> [Caption] {
            let before = done
            defer { done += 1 }
            return try await Transcriber.captions(from: folder.appendingPathComponent(name), language: language, duration: duration) {
                if case .listening(let value) = $0 { step(.listening((before + value) / total)) } else { step($0) }
            }
        }
        var result: [Caption] = []
        if let name = project.spokenTrack {
            // Where another voice takes its place, the first one is not heard.
            let covered = project.media.microphone != nil && edits.audio.narrationReplacesVoice ? edits.narrations.filter { edits.timeline.span(of: $0) != nil }.map(edits.timeline.reach) : []
            result = try await hear(name, duration: project.duration).filter { caption in !covered.contains { $0.contains((caption.start + caption.end) / 2) } }
        }
        for file in files {
            let voices = edits.narrations.filter { $0.file == file }
            let heard = try await hear(file, duration: voices.map { $0.offset + $0.length }.max() ?? 0)
            result += voices.flatMap { edits.place(heard, of: $0) }
        }
        return result.sorted { $0.start < $1.start }
    }

    private func show(_ step: Transcriber.Step, of run: UUID) {
        guard voiceRun == run else { return }
        switch step {
        case .language(let value): voiceWork = .language(value)
        case .listening(let value): voiceWork = .listening(value)
        }
    }

    func cancelVoiceWork() {
        guard let voiceTask else { return }
        voiceTask.cancel()
        lastVoiceTask = voiceTask
        if let voiceRun { endVoiceWork(voiceRun) }
    }

    private func startVoiceWork(_ work: VoiceWork) -> UUID {
        let run = UUID()
        voiceRun = run
        voiceWork = work
        return run
    }

    private func endVoiceWork(_ run: UUID) {
        guard voiceRun == run else { return }
        voiceRun = nil
        voiceTask = nil
        voiceWork = nil
    }

    /// The pretend voice of the demo says nothing, so the app writes what it could have said.
    static func demoCaptions(duration: Double, poster: Bool = false) -> [Caption] {
        let lines = poster ? [L("This is the poster for the summer sessions."), L("One click changes its colour."), L("And it is ready to publish.")]
            : [L("This is a sample caption."), L("In your recordings, what you say appears here."), L("You can change every word.")]
        return stride(from: 0.6, to: max(0.7, duration - 1), by: 4).enumerated().map { index, start in
            Caption(start: start, end: min(duration, start + 2.7), text: lines[index % lines.count])
        }
    }

    func addCaption(at time: Double? = nil) {
        guard let range = room(around: time ?? playhead, wanted: 2.5, taken: edits.captions.map { ($0.start, $0.end) }) else { return }
        let new = Caption(start: range.0, end: range.1, text: L("New caption"))
        pause()
        change { $0.captions = ($0.captions + [new]).sorted { $0.start < $1.start } }
        selection = .caption(new.id)
    }

    func saveCaptionFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        panel.nameFieldStringValue = RecordingPackage.cleanName(project.name) + ".srt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(Captions.srt(edits.captions, on: timeline, delay: project.lead).utf8).write(to: url, options: .atomic) } catch { problem = describe(error) }
    }

    // MARK: Pauses

    func findSilences(minimum: Double, keepsClicks: Bool) {
        guard let wave = microphoneWave ?? systemWave else { return }
        let refused = Set((silences ?? []).filter { !$0.isAccepted }.map(\.id))
        silences = Silence.ranges(in: wave, duration: duration, minimum: minimum, busy: keepsClicks ? events.clicks.map(\.t) : [])
            .filter { timeline.isKept(($0.lowerBound + $0.upperBound) / 2) }
            // Nobody speaks in the recording there, but the voice added later does.
            .filter { range in !edits.narrations.contains { timeline.reach(of: $0).overlaps(range) } }
            .map { SilenceCut(range: $0, isAccepted: !refused.contains($0.lowerBound)) }
    }

    /// How much shorter the video gets.
    var silenceSaving: Double {
        var copy = timeline
        copy.remove((silences ?? []).filter(\.isAccepted).map(\.range))
        return timeline.outputDuration - copy.outputDuration
    }

    func removeSilences() {
        let ranges = (silences ?? []).filter(\.isAccepted).map(\.range)
        silences = nil
        change { $0.timeline.remove(ranges) }
        // The position may be inside something that is gone.
        seek(to: timeline.sourceTime(output: timeline.outputTime(source: playhead)))
    }

    // MARK: Clean voice

    func setCleanVoice(_ isOn: Bool) {
        guard isOn, let name = project.media.microphone else { return change { $0.audio.cleanVoice = false } }
        let clean = package.url.appendingPathComponent(VoiceCleaner.fileName)
        if FileManager.default.fileExists(atPath: clean.path) { return change { $0.audio.cleanVoice = true } }
        guard voiceTask == nil else { return }
        problem = nil
        let run = startVoiceWork(.cleaning(0)), previous = lastVoiceTask
        let source = package.url.appendingPathComponent(name)
        voiceTask = Task {
            defer { endVoiceWork(run) }
            await previous?.value
            do {
                try await VoiceCleaner.clean(source, to: clean) { value in
                    Task { @MainActor in if self.voiceRun == run { self.voiceWork = .cleaning(value) } }
                }
                await reopenMedia()
                guard !Task.isCancelled else { return }
                change { $0.audio.cleanVoice = true }
            } catch {
                if !Task.isCancelled { problem = L("The voice could not be cleaned: %@", error.localizedDescription) }
            }
        }
    }

    // MARK: Text, arrows and frames

    func addAnnotation(_ kind: Annotation.Kind, at time: Double? = nil) {
        let start = isStill ? 0 : min(time ?? playhead, max(0, duration - 0.5)), end = isStill ? duration : min(duration, start + 3)
        // In what is being seen, even during a zoom.
        let view = plan.viewport.viewport(at: start)
        func place(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: view.minX + view.width * x, y: view.minY + view.height * y) }
        let new = switch kind {
        case .text: Annotation(kind: kind, start: start, end: end, from: place(0.5, 0.3), to: place(0.5, 0.3), text: L("Text"))
        case .arrow: Annotation(kind: kind, start: start, end: end, from: place(0.3, 0.65), to: place(0.45, 0.48))
        case .frame: Annotation(kind: kind, start: start, end: end, from: place(0.35, 0.35), to: place(0.65, 0.6))
        }
        pause()
        change { $0.annotations.append(new) }
        selection = .annotation(new.id)
        // Past the fade, so that it can be seen.
        if !isStill { seek(to: min(end, start + 0.4)) }
    }
}
