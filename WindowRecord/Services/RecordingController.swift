import AppKit
import AVFoundation
import CoreMedia
import Observation
import RecordCore

/// Runs a recording from the countdown to the saved file.
@MainActor @Observable
final class RecordingController {
    enum Phase: Equatable { case idle, countdown(Int), starting, recording, paused, finishing }

    enum Outcome {
        case saved(RecordingPackage, Project, CaptureEnd?)
        case discarded
        case failed(String)
    }

    private(set) var phase = Phase.idle { didSet { HotKeyCenter.shared.isRecording = isRecording } }
    private(set) var status = RecordingStatus()
    private(set) var markers = 0
    private(set) var target: CaptureTarget?
    private(set) var warning: String?
    private(set) var isDemo = false
    private(set) var hasMicrophone = false
    private(set) var hasCamera = false
    private(set) var isMuted = false
    var showsCamera = true { didSet { bubble?.setVisible(showsCamera) } }
    var isDrawing = false { didSet { if isDrawing != oldValue { board?.setActive(isDrawing) } } }
    var tool = DrawingTool.pen
    var inkIndex = 0

    static let inks = [RGB(hex: 0xFF5A47), RGB(hex: 0xFFB04A), RGB(hex: 0x45D6A5), RGB(hex: 0x7FA2FF), RGB(hex: 0xFFFFFF)]

    var onFinish: (Outcome) -> Void = { _ in }
    /// The main window makes room for the recording, and comes back.
    var setMainWindowVisible: (Bool) -> Void = { _ in }

    let camera = DeviceFeed(.camera)
    let microphone = DeviceFeed(.microphone)

    private var writer: RecordingWriter?
    private var source: (any CaptureSource)?
    private var pointer: PointerMonitor?
    private var keys: KeyMonitor?
    private var bar: OverlayPanel?
    private var countdown: OverlayPanel?
    private var bubble: CameraBubble?
    /// In demo mode, the made-up screen being recorded.
    private var stage: OverlayPanel?
    private var board: DrawingBoard?
    private var statusTimer: Timer?
    private var countdownTask: Task<Void, Never>?
    private var silence = 0.0
    private var hasLostMicrophone = false
    private var hasLostCamera = false
    private var ticks = 0
    private var observers: [any NSObjectProtocol] = []

    var isActive: Bool { phase != .idle }
    var isRecording: Bool { phase == .recording || phase == .paused }
    private var settings: Preferences { AppSettings.shared.values }
    private static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    /// A recording that is being written must not be mistaken for an interrupted one.
    var currentPackage: RecordingPackage? { writer?.package }

    // MARK: Start

    func start(_ target: CaptureTarget, demo: Bool) {
        guard phase == .idle else { return }
        if let free = Self.freeSpace(), free < 1_500_000_000, !demo {
            return onFinish(.failed(L("There is not enough free space to record. Free at least 1.5 GB and try again.")))
        }
        self.target = target
        isDemo = demo
        markers = 0
        warning = nil
        silence = 0
        hasLostMicrophone = false
        hasLostCamera = false
        isMuted = false
        status = RecordingStatus()
        isDrawing = false
        showsCamera = true
        hasMicrophone = settings.microphone || (target == .audio && !settings.systemAudio)
        hasCamera = settings.camera && target != .camera && target != .audio
        phase = .starting

        setMainWindowVisible(false)
        let screen = screen(for: target)
        if demo, target != .audio, target != .camera {
            let scene = Self.demoScene(target)
            stage = OverlayPanel(frame: Self.stageFrame, level: .floating, ignoresMouse: true) { DemoStage(controller: self, scene: scene) }
            stage?.title = "WindowRecord demo"
            stage?.orderFrontRegardless()
        }
        if hasCamera { bubble = CameraBubble(controller: self, screen: screen, area: overlayArea(target)) }
        countdownTask = Task {
            if settings.countdown > 0 {
                let panel = OverlayPanel(frame: screen.frame, level: .screenSaver, ignoresMouse: false) { CountdownView(controller: self) }
                countdown = panel
                panel.orderFrontRegardless()
                for number in stride(from: settings.countdown, to: 0, by: -1) {
                    phase = .countdown(number)
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { break }
                }
                countdown?.close()
                countdown = nil
            }
            // Cancelled by hand: nothing has been written yet. Skipped: carries on at once.
            guard phase != .idle else { return }
            phase = .starting
            await begin(target, screen: screen)
        }
    }

    func skipCountdown() { countdownTask?.cancel() }

    func cancelCountdown() {
        guard case .countdown = phase else { return }
        phase = .idle
        countdownTask?.cancel()
        closeOverlays()
        setMainWindowVisible(true)
        onFinish(.discarded)
    }

    private func begin(_ target: CaptureTarget, screen: NSScreen) async {
        var package: RecordingPackage?
        do {
            Sounds.start.play()
            // The sound ends before anything is recorded, so the microphone does not hear it.
            if settings.playsSounds, !isDemo { try? await Task.sleep(for: .seconds(Sounds.length)) }

            var project = Project()
            project.kind = target.kind
            project.isDemo = isDemo
            project.createdAt = .wholeSecond
            project.frameRate = isDemo ? 30 : settings.frameRate
            project.name = Self.name(for: target)

            var screenSource: ScreenSource?
            if isDemo {
                project.pixelWidth = target == .camera ? DemoSource.cameraSize.width : DemoSource.pixelSize.width
                project.pixelHeight = target == .camera ? DemoSource.cameraSize.height : DemoSource.pixelSize.height
                project.scale = project.pixelHeight / DemoScene.size.height
                var options = DemoSource.Options(scene: Self.demoScene(target), camera: hasCamera, microphone: hasMicrophone, system: settings.systemAudio)
                options.picture = target == .camera ? .camera : (target == .audio ? .none : .screen)
                source = DemoSource(options: options)
            } else {
                if hasMicrophone { await microphone.start(deviceID: settings.microphoneID) }
                let picture = target == .camera || hasCamera ? await camera.start(deviceID: settings.cameraID) : nil
                if target == .camera {
                    guard let picture else { throw RecordError.noFrames }
                    project.pixelWidth = picture.width
                    project.pixelHeight = picture.height
                    project.scale = 1
                    project.frameRate = 30
                }
                if let subject = subject(target) {
                    let made = ScreenSource(subject, options: ScreenSource.Options(frameRate: settings.frameRate, systemAudio: settings.systemAudio,
                                                                                    hidesDesktopIcons: settings.hidesDesktopIcons, excludedApps: Set(settings.excludedApps)))
                    let (pixels, scale) = try await withTimeLimit(8) { try await made.prepare() }
                    if target != .camera, target != .audio {
                        project.pixelWidth = pixels.width
                        project.pixelHeight = pixels.height
                        project.scale = scale
                    }
                    screenSource = made
                    source = made
                }
            }

            let created = try RecordingPackage.create(named: project.name, in: AppSettings.shared.recordingsFolder)
            package = created
            project.name = created.url.deletingPathExtension().lastPathComponent
            let writer = try RecordingWriter(package: created, project: project, bitsPerPixel: settings.quality.bitsPerPixel)
            writer.onEnd = { [weak self] reason in Task { @MainActor in self?.finish(because: reason) } }
            self.writer = writer

            if !isDemo {
                if hasMicrophone { microphone.send(to: writer) }
                if target == .camera { camera.send(to: writer, asScreen: true) } else if hasCamera { camera.send(to: writer) }
            }
            if let source { try await withTimeLimit(8) { try await source.start(into: writer) } }
            if !isDemo, target.screenRect != nil {
                let monitor = PointerMonitor(sink: writer, locate: Self.locator(target, source: screenSource))
                monitor.start()
                pointer = monitor
                if settings.recordsKeys, Permissions.shared.isGranted(.keys) {
                    keys = KeyMonitor(sink: writer)
                    keys?.start()
                }
            }
            if target != .camera, target != .audio { board = DrawingBoard(controller: self, area: overlayArea(target)) }
            showBar(on: screen)
            phase = .recording
            observe()
            statusTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        } catch {
            writer?.cancel()
            await tearDown()
            if let package { try? FileManager.default.removeItem(at: package.url) }
            let message = isDemo || Permissions.shared.isGranted(.screen) || target == .camera ? describe(error)
                : L("WindowRecord cannot see the screen. Allow it in System Settings › Privacy & Security › Screen Recording.")
            onFinish(.failed(message))
        }
    }

    private func subject(_ target: CaptureTarget) -> ScreenSource.Subject? {
        switch target {
        case .display(let display): .display(display.id)
        case .window(let window): .window(window.id)
        case .area(let area, let display): .area(display.id, area.rect)
        case .app(let app, let display): .app(app.id, display.id)
        case .camera, .audio: settings.systemAudio && Permissions.shared.isGranted(.screen) ? .sound : nil
        }
    }

    private static func demoScene(_ target: CaptureTarget) -> DemoScene {
        switch target {
        case .window(let window): DemoScene(rawValue: Int(window.id) - 9100) ?? .poster
        case .app(let app, _): DemoScene(rawValue: Int(app.id) - 9200) ?? .poster
        case .display(let display): display.id == 9002 ? .code : .journeys
        default: .poster
        }
    }

    /// Where the content is on screen. A window can move, change shape or disappear at any moment.
    private static func locator(_ target: CaptureTarget, source: ScreenSource?) -> PointerMonitor.Locator {
        guard case .window(let window) = target else {
            let geometry = target.screenRect.map { CaptureGeometry(screenRect: $0) }
            return { geometry }
        }
        let id = window.id
        return { [weak source] in
            guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]], let info = list.first,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return CaptureGeometry(screenRect: rect, frameRect: source?.frameRect ?? CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }

    // MARK: While recording

    func togglePause() {
        guard let writer else { return }
        if phase == .recording {
            writer.pause(at: Self.now)
            phase = .paused
        } else if phase == .paused {
            writer.resume(at: Self.now)
            phase = .recording
        }
    }

    /// The microphone stays on, but what it hears is not recorded.
    func toggleMute() {
        guard isRecording, hasMicrophone, let writer else { return }
        isMuted.toggle()
        writer.setMicrophoneMuted(isMuted, at: Self.now)
    }

    func addMarker() {
        guard phase == .recording else { return }
        writer?.event(RecordedEvent(t: 0, kind: .marker), at: Self.now)
        markers += 1
    }

    func toggleDrawing() {
        guard isRecording, board != nil else { return }
        isDrawing.toggle()
    }

    func clearDrawings() {
        board?.clear()
        writer?.event(RecordedEvent(t: 0, kind: .clear), at: Self.now)
    }

    /// - Parameter times: host clock seconds for each point.
    func addStroke(_ stroke: Stroke) {
        writer?.event(RecordedEvent(t: 0, kind: .stroke, stroke: stroke), at: stroke.times.first ?? Self.now)
    }

    private func tick() {
        guard let writer, isRecording else { return }
        var new = writer.currentStatus
        // Rounded so that the interface only redraws when something visible changed.
        new.elapsed = (new.elapsed * 10).rounded(.down) / 10
        new.microphoneLevel = (new.microphoneLevel * 14).rounded() / 14
        if hasLostMicrophone { new.microphoneLevel = 0 }
        if new != status { status = new }
        ticks += 1

        if hasMicrophone, phase == .recording {
            silence = isMuted ? 0 : new.microphoneLevel < 0.05 ? silence + 0.1 : 0
        }
        guard ticks % 20 == 0 else { return }
        let free = Self.freeSpace()
        if let free, free < 1_000_000_000, !isDemo { return finish(because: .failed("space")) }
        let message: String? = if let free, free < 5_000_000_000, !isDemo {
            L("Little free space: %@", Fmt.bytes(free))
        } else if hasLostMicrophone || hasLostCamera {
            // The picture goes on: only the missing device is lost.
            L("A device was disconnected. The recording goes on.")
        } else if silence > 5, !isDemo {
            L("The microphone is silent")
        } else {
            nil
        }
        if message != warning { warning = message }
        if settings.autoStopMinutes > 0, status.elapsed >= Double(settings.autoStopMinutes * 60) { finish() }
        if case .window(let window) = target, !isDemo, (CGWindowListCopyWindowInfo([.optionIncludingWindow], window.id) as? [Any])?.isEmpty != false {
            finish(because: .sourceGone)
        }
        if case .app(let app, _) = target, !isDemo, NSRunningApplication(processIdentifier: app.id)?.isTerminated != false { finish(because: .sourceGone) }
    }

    /// The space macOS can really make available, which is more than what is empty.
    static func freeSpace() -> Int64? {
        var folder = AppSettings.shared.recordingsFolder
        while !FileManager.default.fileExists(atPath: folder.path), folder.pathComponents.count > 1 { folder.deleteLastPathComponent() }
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // Zero is also the answer for disks that cannot tell, such as some external and network ones.
        if let space = values?.volumeAvailableCapacityForImportantUsage, space > 0 { return space }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    private func observe() {
        observers = [
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish(because: .sourceGone) }
            },
            NotificationCenter.default.addObserver(forName: .AVCaptureDeviceWasDisconnected, object: nil, queue: .main) { [weak self] note in
                let id = (note.object as? AVCaptureDevice)?.uniqueID
                MainActor.assumeIsolated {
                    guard let self, let id else { return }
                    if self.hasMicrophone, id == self.microphone.deviceID { self.hasLostMicrophone = true }
                    if self.hasCamera, id == self.camera.deviceID { self.hasLostCamera = true }
                }
            }
        ]
    }

    // MARK: End

    func finish(because reason: CaptureEnd? = nil) {
        guard isRecording, let writer else { return }
        phase = .finishing
        let end = Self.now
        let area = overlayArea(target ?? .audio), place = bubble?.frame
        Task {
            await tearDown(keepingPhase: true)
            do {
                var project = try await writer.finish(at: end)
                project.edits = Self.edits(for: project, package: writer.package, settings: settings)
                if let place, place.width > 0 {
                    // The camera starts where it was on screen.
                    project.edits.camera.center = CGPoint(x: min(max((place.midX - area.minX) / area.width, 0), 1), y: min(max((area.maxY - place.midY) / area.height, 0), 1))
                }
                try writer.package.save(project)
                await writer.package.writeThumbnail(project)
                Sounds.end.play()
                phase = .idle
                self.writer = nil
                setMainWindowVisible(true)
                onFinish(.saved(writer.package, project, reason))
            } catch {
                phase = .idle
                self.writer = nil
                if error as? RecordError == .noFrames { try? FileManager.default.removeItem(at: writer.package.url) }
                setMainWindowVisible(true)
                onFinish(.failed(describe(error)))
            }
        }
    }

    /// Ends at once and moves what was recorded to the Trash.
    func discard(startAgain: Bool = false) {
        guard isRecording, let writer, let target else { return }
        phase = .finishing
        let demo = isDemo
        Task {
            await tearDown(keepingPhase: true)
            writer.cancel()
            if demo { try? FileManager.default.removeItem(at: writer.package.url) } else { try? FileManager.default.trashItem(at: writer.package.url, resultingItemURL: nil) }
            self.writer = nil
            phase = .idle
            if startAgain {
                start(target, demo: demo)
            } else {
                setMainWindowVisible(true)
                onFinish(.discarded)
            }
        }
    }

    private func tearDown(keepingPhase: Bool = false) async {
        statusTimer?.invalidate()
        statusTimer = nil
        observers.forEach {
            NSWorkspace.shared.notificationCenter.removeObserver($0)
            NotificationCenter.default.removeObserver($0)
        }
        observers = []
        pointer?.stop()
        pointer = nil
        keys?.stop()
        keys = nil
        camera.send(to: nil)
        microphone.send(to: nil)
        if let source { try? await withTimeLimit(4) { await source.stop() } }
        source = nil
        camera.stop()
        microphone.stop()
        closeOverlays()
        isDrawing = false
        if !keepingPhase {
            writer = nil
            phase = .idle
            setMainWindowVisible(true)
        }
    }

    /// The first version of the video: zooms on the clicks and the look chosen in Settings.
    static func edits(for project: Project, package: RecordingPackage, settings: Preferences) -> Edits {
        var edits = Edits()
        edits.timeline = Timeline(duration: project.duration)
        edits.look = settings.look
        edits.cursor = settings.cursor
        edits.camera = settings.bubble
        if project.kind != .audio { BrandStore.apply(settings.brand, to: &edits, in: package) }
        if project.kind == .image { return edits }
        let events = package.loadEvents()
        edits.chapters = EditorModel.chapters(from: events.markers)
        if project.kind == .camera || project.kind == .audio { return edits }
        if settings.autoZoom {
            edits.zooms = AutoZoom.blocks(clicks: events.clicks, duration: project.duration, scale: settings.zoomScale)
        }
        return edits
    }

    private static func name(for target: CaptureTarget) -> String {
        let date = Date().formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(LanguageManager.shared.locale)).replacingOccurrences(of: ":", with: ".")
        return switch AppSettings.shared.values.namePattern {
        case .date: date
        case .source: target.name
        case .sourceAndDate: "\(target.name), \(date)"
        }
    }

    // MARK: Overlays

    private func screen(for target: CaptureTarget) -> NSScreen {
        let main = NSScreen.main ?? NSScreen.screens[0]
        guard let rect = target.screenRect, !isDemo else { return main }
        let flipped = ScreenCoordinates.flip(rect, mainDisplayHeight: ScreenCatalog.mainHeight)
        return NSScreen.screens.max { a, b in
            func area(_ screen: NSScreen) -> CGFloat { let part = screen.frame.intersection(flipped); return part.isNull ? 0 : part.width * part.height }
            return area(a) < area(b)
        } ?? main
    }

    /// The recorded part of the screen, the way AppKit counts it.
    private func overlayArea(_ target: CaptureTarget) -> CGRect {
        guard let rect = target.screenRect, !isDemo else { return Self.stageFrame }
        return ScreenCoordinates.flip(rect, mainDisplayHeight: ScreenCatalog.mainHeight)
    }

    private static var stageFrame: CGRect {
        let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let width = min(area.width * 0.72, (area.height - 150) * 1.6)
        return CGRect(x: area.midX - width / 2, y: area.maxY - width / 1.6 - 24, width: width, height: width / 1.6).integral
    }

    private func showBar(on screen: NSScreen) {
        let size = CGSize(width: Tokens.Size.bar.width + 80, height: Tokens.Size.bar.height + 90)
        let frame = CGRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + Tokens.Space.m, width: size.width, height: size.height)
        let panel = OverlayPanel(frame: frame, level: .statusBar, ignoresMouse: false) { FloatingBar(controller: self) }
        panel.isMovableByWindowBackground = true
        panel.title = "WindowRecord"
        panel.orderFrontRegardless()
        bar = panel
    }

    private func closeOverlays() {
        [bar, countdown, stage].forEach { $0?.close() }
        bar = nil
        stage = nil
        countdown = nil
        bubble?.close()
        bubble = nil
        board?.close()
        board = nil
    }
}
