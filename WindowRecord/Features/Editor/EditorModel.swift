@preconcurrency import AVFoundation
import AppKit
import CoreImage
import Observation
import RecordCore
import UniformTypeIdentifiers

/// One recording open for editing. Times on the timeline are always times of the recording, cut or not.
@MainActor @Observable
final class EditorModel {
    enum Selection: Hashable { case segment(UUID), zoom(UUID), camera(UUID), redaction(UUID), caption(UUID), annotation(UUID), narration(UUID) }

    let package: RecordingPackage
    private(set) var project: Project
    private(set) var events: EventTrack
    private(set) var plan: ScenePlan
    private(set) var systemWave: Waveform?
    private(set) var microphoneWave: Waveform?
    private(set) var filmstrip: [CGImage] = []
    /// The picture, when the recording is a still image.
    private(set) var still: CGImage?
    private(set) var isReady = false
    private(set) var isPlaying = false
    var problem: String?
    /// Seconds of the recording.
    private(set) var playhead = 0.0
    /// Seconds of the finished video, titles included.
    private(set) var position = 0.0
    enum CardPlace { case opening, closing }
    /// The title that is being seen, if any.
    private(set) var cardPlace: CardPlace?
    var selection: Selection? {
        didSet {
            guard selection != nil else { return }
            endCropping()
            // A title covers what was chosen.
            if cardPlace != nil, !isPlaying { seek(to: playhead) }
        }
    }
    var isExporting = false
    /// The whole recorded picture, while the crop is being chosen.
    private(set) var cropPicture: CGImage?
    @ObservationIgnored private var cropping: Task<Void, Never>?
    /// Pauses waiting for a decision. Nil when nobody is looking for them.
    var silences: [SilenceCut]?
    var voiceWork: VoiceWork?
    @ObservationIgnored var voiceTask: Task<Void, Never>?
    /// Cancelled, and maybe still stopping. The next one waits for it.
    @ObservationIgnored var lastVoiceTask: Task<Void, Never>?
    /// Tells the current work from one that was cancelled and has not stopped yet.
    @ObservationIgnored var voiceRun: UUID?
    /// A voice being recorded over the video.
    var take: NarrationTake?
    var onSave: () -> Void = {}

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var media: RecordingMedia?
    @ObservationIgnored private var scene: BuiltScene?
    /// The edits of what is playing, which are the old ones for a moment after a change.
    @ObservationIgnored private var played: Project?
    @ObservationIgnored private var source: CIImage?
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var rebuilding: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var fading: Task<Void, Never>?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var nextSeek: Double?
    @ObservationIgnored private var isPictureStale = false

    private(set) var undoStack: [Edits] = []
    private(set) var redoStack: [Edits] = []
    @ObservationIgnored private var lastChange: (key: String, date: Date)?

    var edits: Edits { project.edits }
    var timeline: RecordCore.Timeline { project.edits.timeline }
    var duration: Double { project.duration }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasPicture: Bool { project.hasPicture }
    var isStill: Bool { project.kind == .image }
    /// Zoom, pointer and clicks only make sense when the screen was recorded.
    var hasPointer: Bool { events.hasPointer }
    /// Markers made while recording, and chapters.
    var flags: [Double] { events.markers + edits.chapters.map(\.time) }

    init(package: RecordingPackage, project: Project) {
        self.package = package
        self.project = project
        let events = project.kind == .image ? EventTrack() : package.loadEvents()
        self.events = events
        plan = ScenePlan(project: project, events: events, packageURL: package.url)
        playhead = project.edits.timeline.pieces.first?.sourceStart ?? 0
        position = project.lead
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying, !self.isSeeking else { return }
                self.place(at: time.seconds, in: self.played ?? self.project)
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.player.currentItem else { return }
                self.isPlaying = false
            }
        }
        Task { await open() }
    }

    private func open() async {
        if isStill {
            source = await package.frame(project, at: 0).map(CIImage.init(cgImage:))
            isReady = true
            return refreshStill()
        }
        let media = await RecordingMedia.open(project, in: package.url)
        self.media = media
        plan = ScenePlan(project: project, events: events, packageURL: package.url, rotation: media.rotation, reusing: plan)
        rebuild()
        isReady = true
        // The rest arrives while the video can already be watched.
        async let system = wave(project.media.system)
        async let voice = wave(project.media.microphone)
        Task { await loadFilmstrip() }
        systemWave = await system
        microphoneWave = await voice
        if (edits.audio.ducking && systemWave != nil && microphoneWave?.speech.isEmpty == false) || edits.music.file != nil { rebuild() }
    }

    /// A new file is in the package.
    func reopenMedia() async { media = await RecordingMedia.open(project, in: package.url) }

    /// Plays from the current place, without going back to the title, and says when it is there.
    func playFromHere() async {
        rebuildNow()
        while isSeeking, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        guard !Task.isCancelled else { return }
        isPlaying = true
        player.play()
    }

    /// Changes that were waiting to be heard.
    private func rebuildNow() {
        guard let media, media.covers(edits), let played, played.edits != edits else { return }
        rebuilding?.cancel()
        rebuild()
    }

    private func wave(_ name: String?) async -> Waveform? {
        guard let name else { return nil }
        return await Waveform.load(package.url.appendingPathComponent(name))
    }

    private func loadFilmstrip() async {
        guard hasPicture else { return }
        let count = 24
        for index in 0..<count {
            guard let frame = await package.frame(project, at: duration * (Double(index) + 0.5) / Double(count), maximumSize: CGSize(width: 160, height: 160)) else { return }
            filmstrip.append(frame)
        }
    }

    func close() {
        finishNarration()
        pause()
        cancelVoiceWork()
        saveNow()
        rebuilding?.cancel()
        fading?.cancel()
        if let observer { player.removeTimeObserver(observer) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        observer = nil
        endObserver = nil
        player.replaceCurrentItem(with: nil)
        let package = package, project = project
        Task {
            await package.writeThumbnail(project)
            onSave()
        }
    }

    // MARK: Changing

    /// Changes with the same key, close in time, are undone together: a slider is one step.
    func change(_ key: String = UUID().uuidString, _ body: (inout Edits) -> Void) {
        guard take == nil else { return }
        var new = project.edits
        body(&new)
        guard new != project.edits else { return }
        if let last = lastChange, last.key == key, Date().timeIntervalSince(last.date) < 1 {} else {
            undoStack.append(project.edits)
            if undoStack.count > 1000 { undoStack.removeFirst() }
        }
        redoStack = []
        lastChange = (key, Date())
        apply(new)
    }

    func undo() {
        guard take == nil, let old = undoStack.popLast() else { return }
        redoStack.append(project.edits)
        lastChange = nil
        apply(old)
    }

    func redo() {
        guard take == nil, let new = redoStack.popLast() else { return }
        undoStack.append(project.edits)
        lastChange = nil
        apply(new)
    }

    private func apply(_ new: Edits) {
        let old = project.edits, oldTitles = [project.lead, project.tail]
        project.edits = new
        dropMissingSelection()
        let tracksChanged = old.timeline != new.timeline || old.audio != new.audio || old.cursor.clickSound != new.cursor.clickSound || old.narrations != new.narrations || old.music != new.music || oldTitles != [project.lead, project.tail]
        fading?.cancel()
        if old.look != new.look, old.look.background.kind != .image, new.look.background.kind != .image, !tracksChanged,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, old.look.background != new.look.background {
            fade(from: old.look, to: new.look)
        } else {
            updatePlan()
            if tracksChanged { scheduleRebuild() } else { refreshPicture() }
        }
        scheduleSave()
    }

    private func dropMissingSelection() {
        switch selection {
        case .segment(let id): if !timeline.segments.contains(where: { $0.id == id }) { selection = nil }
        case .zoom(let id): if !edits.zooms.contains(where: { $0.id == id }) { selection = nil }
        case .camera(let id): if !edits.cameraBlocks.contains(where: { $0.id == id }) { selection = nil }
        case .redaction(let id): if !edits.redactions.contains(where: { $0.id == id }) { selection = nil }
        case .caption(let id): if !edits.captions.contains(where: { $0.id == id }) { selection = nil }
        case .annotation(let id): if !edits.annotations.contains(where: { $0.id == id }) { selection = nil }
        case .narration(let id): if !edits.narrations.contains(where: { $0.id == id }) { selection = nil }
        case nil: break
        }
    }

    private func updatePlan(look: Look? = nil) {
        var shown = project
        if let look { shown.edits.look = look }
        plan = ScenePlan(project: shown, events: events, packageURL: package.url, rotation: media?.rotation ?? 1, reusing: plan)
    }

    /// The background moves from one style to the next instead of jumping.
    private func fade(from old: Look, to new: Look) {
        fading = Task {
            let start = Date(), length = 0.28
            while !Task.isCancelled {
                let amount = min(1, Date().timeIntervalSince(start) / length)
                updatePlan(look: amount < 1 ? old.blended(with: new, amount: amount * amount * (3 - 2 * amount)) : nil)
                refreshPicture()
                if amount >= 1 { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    // MARK: Picture

    /// The preview is drawn at the size it is seen, never larger than the video.
    private var previewSize: CGSize {
        let full = edits.canvas.size(source: project.pixelSize)
        let scale = min(1, 1920 / max(full.width, full.height))
        return CGSize(width: ScreenCoordinates.even(full.width * scale), height: ScreenCoordinates.even(full.height * scale))
    }

    private func refreshPicture() {
        if isStill { return refreshStill() }
        guard let scene, let item = player.currentItem, hasPicture else { return }
        // Several changes in the same frame are drawn once.
        guard !isPictureStale else { return }
        isPictureStale = true
        Task {
            isPictureStale = false
            guard item === player.currentItem else { return }
            item.videoComposition = SceneBuilder.videoComposition(for: scene, plan: plan, size: previewSize, frameRate: 60)
        }
    }

    private func refreshStill() {
        guard let source, !isPictureStale else { return }
        isPictureStale = true
        Task {
            isPictureStale = false
            let plan = plan, size = previewSize
            still = await SceneRenderer.shared.picture(plan, at: 0, screen: source, size: size)
        }
    }

    /// The still, or the moment of the video that is being seen, at full size and ready to be saved.
    func finishedImage() async -> CGImage? {
        let plan = plan, size = edits.canvas.size(source: project.pixelSize)
        guard isStill else {
            guard let scene, hasPicture else { return nil }
            let generator = AVAssetImageGenerator(asset: scene.composition)
            generator.videoComposition = SceneBuilder.videoComposition(for: scene, plan: plan, size: size, frameRate: 60)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            return try? await generator.image(at: CMTime(seconds: min(position, max(0, scene.duration - 0.02)), preferredTimescale: 60_000)).image
        }
        guard let source else { return nil }
        return await SceneRenderer.shared.picture(plan, at: 0, screen: source, size: size)
    }

    /// Saves what is being seen in the folder of the exports.
    func saveImage(_ type: UTType) async throws -> URL {
        let name = isStill ? project.name : "\(project.name) \(Fmt.clock(position).replacingOccurrences(of: ":", with: "."))"
        guard let image = await finishedImage() else { throw RecordError.exportFailed("image") }
        let folder = AppSettings.shared.exportFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = RecordingPackage.freeURL(name: name, extension: type == .png ? "png" : "jpg", in: folder)
        try RecordingPackage.write(image, to: url, type: type)
        return url
    }

    // MARK: Crop

    func startCropping() {
        pause()
        selection = nil
        cropping?.cancel()
        cropping = Task {
            let picture = await package.frame(project, at: playhead, maximumSize: CGSize(width: 1920, height: 1920))
            if !Task.isCancelled { cropPicture = picture }
        }
    }

    func endCropping() {
        cropping?.cancel()
        cropPicture = nil
    }

    func crop(_ area: CGRect?) {
        change("crop") { $0.canvas.crop = area.flatMap { $0.width > 0.999 && $0.height > 0.999 ? nil : $0 } }
    }

    private func scheduleRebuild() {
        rebuilding?.cancel()
        rebuilding = Task {
            try? await Task.sleep(for: .milliseconds(120))
            // A voice or a song that was not there when the recording was opened.
            if !Task.isCancelled, let media, !media.covers(edits) { await reopenMedia() }
            if !Task.isCancelled { rebuild() }
        }
    }

    private func rebuild() {
        guard let media else { return }
        do {
            let scene = try SceneBuilder.build(plan: plan, media: media, size: previewSize, frameRate: 60, speech: (microphoneWave ?? systemWave)?.speech ?? [])
            self.scene = scene
            let old = played ?? project
            played = project
            let item = AVPlayerItem(asset: scene.composition)
            item.videoComposition = scene.videoComposition
            item.audioMix = scene.audioMix
            item.audioTimePitchAlgorithm = .spectral
            let wasPlaying = isPlaying
            isSeeking = false
            nextSeek = nil
            player.replaceCurrentItem(with: item)
            returnToPlace(from: old)
            if wasPlaying { player.play() }
            problem = nil
        } catch { problem = describe(error) }
    }

    /// Where it was before the video was put together again, also in the middle of a title.
    private func returnToPlace(from old: Project) {
        guard let cardPlace else { return seek(to: playhead) }
        let isOpening = cardPlace == .opening, length = isOpening ? project.lead : project.tail
        guard length > 0 else { return seek(to: playhead) }
        if !isPlaying, length != (isOpening ? old.lead : old.tail) { return show(cardPlace) }
        let elapsed = min(max(isOpening ? position : position - old.outputDuration + old.tail, 0.02), length - 0.02)
        seek(output: isOpening ? elapsed : project.outputDuration - length + elapsed)
    }

    // MARK: Playing

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard !isStill, player.currentItem != nil else { return }
        // The start of the recording, or the end of everything: from the very beginning, with the title.
        if position >= project.outputDuration - 0.05 || abs(position - project.lead) < 0.02 { seek(output: 0) }
        isPlaying = true
        player.play()
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to source: Double) {
        let source = min(max(source, 0), duration)
        go(to: project.outputTime(source: source))
        // Also where the recording was cut, which has no place of its own in the video.
        playhead = source
        cardPlace = nil
    }

    /// - Parameter output: seconds of the finished video.
    private func seek(output: Double) {
        let output = min(max(output, 0), project.outputDuration)
        place(at: output, in: project)
        go(to: output)
    }

    private func place(at output: Double, in project: Project) {
        position = output
        playhead = project.sourceTime(output: output)
        let end = project.outputDuration - project.tail
        cardPlace = output < project.lead ? .opening : (project.tail > 0 && output > end ? .closing : nil)
    }

    /// Stops on a title, with all of its text in.
    func show(_ card: CardPlace) {
        pause()
        let length = card == .opening ? project.lead : project.tail
        guard length > 0 else { return seek(to: playhead) }
        seek(output: card == .opening ? length - 0.5 : project.outputDuration - 0.1)
    }

    private func go(to output: Double) {
        position = output
        // Only one at a time: the last place asked for wins.
        guard !isSeeking else { return nextSeek = output }
        run(output)
    }

    private func run(_ output: Double) {
        guard let item = player.currentItem else { return }
        isSeeking = true
        item.seek(to: CMTime(seconds: min(output, max(0, (scene?.duration ?? project.outputDuration) - 0.01)), preferredTimescale: 60_000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                if let next = self.nextSeek {
                    self.nextSeek = nil
                    self.run(next)
                }
            }
        }
    }

    /// Moves in the edited video, so that cuts are jumped over.
    func step(_ seconds: Double) {
        let wasPlaying = isPlaying
        if abs(seconds) < 0.5 { pause() }
        seek(output: position + seconds)
        if wasPlaying, abs(seconds) >= 0.5 { player.play() }
    }

    // MARK: Tools

    func split() { change { $0.timeline.split(at: playhead) } }
    // On a title there is no place of the recording to cut at: it would take almost everything out.
    func trimStart() { if cardPlace == nil { change { $0.timeline.trim(start: playhead) } } }
    func trimEnd() { if cardPlace == nil { change { $0.timeline.trim(end: playhead) } } }

    func addZoom(at time: Double? = nil) {
        let time = time ?? playhead
        guard let range = room(around: time, wanted: 2.5, taken: edits.zooms.map { ($0.start, $0.end) }) else { return }
        let focus = plan.pointer.map { _ in events.clicks.min { abs($0.t - time) < abs($1.t - time) }?.p ?? CGPoint(x: 0.5, y: 0.5) } ?? CGPoint(x: 0.5, y: 0.5)
        let block = ZoomBlock(start: range.0, end: range.1, scale: ZoomDefaults.scale, focus: focus, followsPointer: hasPointer, isManual: true)
        change { $0.zooms = ($0.zooms + [block]).sorted { $0.start < $1.start } }
        selection = .zoom(block.id)
    }

    func regenerateZooms(scale: Double) {
        change { edits in
            edits.zooms = AutoZoom.blocks(clicks: events.clicks, duration: duration, scale: scale, keeping: edits.zooms.filter(\.isManual))
        }
    }

    func addCameraBlock(_ mode: CameraBlock.Mode) {
        guard let range = room(around: playhead, wanted: 3, taken: edits.cameraBlocks.map { ($0.start, $0.end) }) else { return }
        let block = CameraBlock(start: range.0, end: range.1, mode: mode)
        change { $0.cameraBlocks = ($0.cameraBlocks + [block]).sorted { $0.start < $1.start } }
        selection = .camera(block.id)
    }

    /// Covers from here to the end: forgetting to end it is safer than forgetting to start it.
    func addRedaction() {
        let start = isStill ? 0 : min(playhead, max(0, duration - 0.5)), view = plan.viewport.viewport(at: start)
        let block = Redaction(start: start, end: duration, rect: CGRect(x: view.minX + view.width * 0.35, y: view.minY + view.height * 0.4, width: view.width * 0.3, height: view.height * 0.14))
        pause()
        change { $0.redactions.append(block) }
        selection = .redaction(block.id)
        if start != playhead { seek(to: start) }
    }

    /// The free space around a time where a new block fits.
    func room(around time: Double, wanted: Double, taken: [(Double, Double)]) -> (Double, Double)? {
        guard !taken.contains(where: { time >= $0.0 && time < $0.1 }) else { return nil }
        let start = max(0, taken.map(\.1).filter { $0 <= time }.max() ?? 0), end = min(duration, taken.map(\.0).filter { $0 > time }.min() ?? duration)
        let length = min(wanted, end - start)
        guard length >= ZoomDefaults.minimumLength else { return nil }
        let first = min(max(time, start), end - length)
        return (first, first + length)
    }

    func deleteSelection() {
        guard let selection else { return }
        change { edits in
            switch selection {
            case .segment(let id):
                if edits.timeline.segments.first(where: { $0.id == id })?.isRemoved == true { edits.timeline.restore(id) } else { edits.timeline.remove(id) }
            case .zoom(let id): edits.zooms.removeAll { $0.id == id }
            case .camera(let id): edits.cameraBlocks.removeAll { $0.id == id }
            case .redaction(let id): edits.redactions.removeAll { $0.id == id }
            case .caption(let id): edits.captions.removeAll { $0.id == id }
            case .annotation(let id): edits.annotations.removeAll { $0.id == id }
            case .narration(let id): edits.narrations.removeAll { $0.id == id }
            }
        }
    }

    func chooseBackgroundImage() {
        guard let name = chooseImage(named: "background") else { return }
        change {
            $0.look.background.kind = .image
            $0.look.background.image = name
        }
    }

    /// Asks for a picture and copies it into the recording. Returns the name of the copy.
    func chooseImage(named prefix: String) -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let name = "\(prefix)-\(UUID().uuidString.prefix(8)).\(url.pathExtension.lowercased())"
        do {
            try FileManager.default.copyItem(at: url, to: package.url.appendingPathComponent(name))
            return name
        } catch {
            problem = describe(error)
            return nil
        }
    }

    // MARK: Saving

    private func scheduleSave() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { saveNow() }
        }
    }

    func saveNow() {
        saving?.cancel()
        // The name, the tags and the heart can have changed in the library.
        guard var stored = try? package.load(), stored.edits != project.edits else { return }
        stored.edits = project.edits
        do { try package.save(stored) } catch { problem = L("The changes could not be saved: %@. Check the free space.", error.localizedDescription) }
    }
}

extension Look {
    /// Half way between two looks.
    func blended(with other: Look, amount: Double) -> Look {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * amount }
        func colors(_ look: Look) -> [RGB] {
            let list = look.background.kind == .none ? [RGB(0, 0, 0)] : look.background.colors
            let first = list.first ?? RGB(0, 0, 0)
            switch list.count {
            case 0, 1: return [first, first, first]
            case 2: return [first, RGB((first.r + list[1].r) / 2, (first.g + list[1].g) / 2, (first.b + list[1].b) / 2), list[1]]
            default: return Array(list.prefix(3))
            }
        }
        var result = other
        result.background = Background(kind: .gradient, colors: zip(colors(self), colors(other)).map { RGB(mix($0.r, $1.r), mix($0.g, $1.g), mix($0.b, $1.b)) },
                                       angle: mix(background.angle, other.background.angle))
        result.padding = mix(padding, other.padding)
        result.cornerRadius = mix(cornerRadius, other.cornerRadius)
        result.shadow = mix(shadow, other.shadow)
        return result
    }
}
