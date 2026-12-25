import AppKit
import AVFoundation
import Observation
import RecordCore
import SwiftUI
import UniformTypeIdentifiers

enum AppSection: String, CaseIterable, Identifiable {
    case home, library, exports
    var id: String { rawValue }

    @MainActor var title: String {
        switch self {
        case .home: L("Record")
        case .library: L("Library")
        case .exports: L("Exports")
        }
    }

    var symbol: String { [.home: "record.circle", .library: "square.grid.2x2.fill", .exports: "square.and.arrow.up.fill"][self]! }
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let settings = AppSettings.shared
    let catalog = ScreenCatalog()
    let recorder = RecordingController()
    let library = LibraryStore()
    let exports = ExportQueue()

    var section = AppSection.home
    private(set) var editor: EditorModel?
    /// Where the editor grows from.
    private(set) var heroFrame: CGRect?
    var toast: Toast?
    /// The window or app to record, chosen from the grid.
    var chosenWindow: WindowItem?
    var chosenApp: AppItem?
    var chosenDisplay: CGDirectDisplayID?
    var isPicking = false
    var editingName: LibraryItem?
    var editingTags: LibraryItem?
    var isDemo = AppEnvironment.startsInDemo
    private(set) var isPreparingDemo = false
    /// Opened with a file: goes straight to it, without the presentation.
    private(set) var openedWithFile = false
    /// Lands on the library, so its card arrives with a small bounce.
    private(set) var landed: UUID?

    /// Given by SwiftUI, for when the window was closed.
    @ObservationIgnored var openMainWindow: () -> Void = {}

    /// The window went out of the way and will come back: the app must not quit because of it.
    private(set) var isAside = false

    private var hasStarted = false
    /// Ends the first try after five seconds. Any other recording cancels it.
    private var trial: Task<Void, Never>?
    private var mainWindow: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true } }

    private init() {
        recorder.onFinish = { [weak self] in self?.finished($0) }
        recorder.setMainWindowVisible = { [weak self] in self?.showMainWindow($0) }
        exports.onFinish = { [weak self] in self?.exported($0) }
        HotKeyCenter.shared.perform = { [weak self] in self?.perform($0) }
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        HotKeyCenter.shared.reload()
        if isDemo { await prepareDemo() }
        await library.reload(ignoring: recorder.currentPackage)
        updateSources()
        await catalog.refresh(demo: isDemo)
        switch AppEnvironment.initialScreen {
        case "home" where isDemo:
            settings.values.microphone = true
            settings.values.save(setupNamed: L("Tutorial"))
            settings.values.setups.append(SavedSetup(name: L("Meeting"), mode: .window, systemAudio: true, microphone: true, camera: true, frameRate: 30, quality: .standard, countdown: 0, autoStopMinutes: 60, hidesDesktopIcons: false, excludedApps: []))
        case "crop":
            if let item = library.visible.first { edit(item) }
            editor?.change { $0.canvas.crop = CGRect(x: 0.12, y: 0.1, width: 0.7, height: 0.72) }
            editor?.startCropping()
        case "titles":
            if let item = library.visible.first { edit(item) }
            while let editor, !editor.isReady { try? await Task.sleep(for: .milliseconds(100)) }
            editor?.change { edits in
                edits.watermark.visible = true
                edits.watermark.text = "ividi.dev"
                edits.opening.visible = true
                edits.opening.title = L("Poster in three colours")
                edits.opening.subtitle = L("Tutorial")
                edits.chapters = [Chapter(time: 0, title: L("Introduction")), Chapter(time: 4, title: L("Colour")), Chapter(time: 8, title: L("Export"))]
            }
            try? await Task.sleep(for: .milliseconds(300))
            editor?.show(.opening)
        case "library": section = .library
        case "editor":
            if let item = library.visible.first { edit(item) }
            while let editor, !editor.isReady { try? await Task.sleep(for: .milliseconds(100)) }
            // Where a zoom can be seen.
            editor?.seek(to: 5)
        case "exports": library.visible.prefix(2).forEach(quickExport)
        case "exportSheet":
            if let item = library.visible.first { edit(item) }
            editor?.isExporting = true
        case "pauses":
            if let item = library.visible.first { edit(item) }
            while let editor, editor.microphoneWave == nil { try? await Task.sleep(for: .milliseconds(100)) }
            editor?.addAnnotation(.text)
            editor?.addAnnotation(.arrow)
            editor?.findSilences(minimum: 0.8, keepsClicks: false)
        case "narration" where isDemo, "speaking" where isDemo:
            if let item = library.visible.first { edit(item) }
            while let editor, !editor.isReady { try? await Task.sleep(for: .milliseconds(100)) }
            editor?.change { $0.camera.backdrop = .remove }
            editor?.seek(to: 4)
            editor?.startNarration()
            guard AppEnvironment.initialScreen == "narration" else { return }
            while let editor, let take = editor.take, take.phase != .recording || editor.position < 7 { try? await Task.sleep(for: .milliseconds(50)) }
            editor?.finishNarration()
            // The sound of the sample, as if it were a song.
            if let editor, let name = editor.project.media.system { await editor.addMusic(editor.package.url.appendingPathComponent(name)) }
        case "picker":
            settings.values.mode = .window
            isPicking = true
        case "recording" where isDemo:
            settings.values.camera = true
            settings.values.microphone = true
            record()
        default: break
        }
    }

    // MARK: Demo

    func enterDemo() async {
        guard !isDemo else { return }
        settings.values.finishedGuide = true
        isDemo = true
        chosenWindow = nil
        chosenApp = nil
        chosenDisplay = nil
        await catalog.refresh(demo: true)
        await prepareDemo()
        await library.reload(ignoring: nil)
    }

    func leaveDemo() async {
        isDemo = false
        chosenWindow = nil
        chosenApp = nil
        chosenDisplay = nil
        await library.reload(ignoring: nil)
        await catalog.refresh(demo: false)
        updateSources()
    }

    /// The samples are drawn by the app, next to the real recordings but always labelled.
    private func prepareDemo() async {
        let folder = settings.recordingsFolder
        let existing = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == RecordingPackage.fileExtension }.compactMap { try? RecordingPackage(url: $0).load() }
        guard !existing.contains(where: \.isDemo) else { return }
        isPreparingDemo = true
        defer { isPreparingDemo = false }
        let samples: [(DemoScene, String, LookPreset, [String])] = [(.poster, L("Poster in three colours"), .ember, [L("design")]), (.journeys, L("A week of journeys"), .lagoon, [L("tutorial")]),
                                                                     (.code, L("High tide in Swift"), .dusk, [L("tutorial"), L("code")])]
        let small = AppEnvironment.isTesting
        await withTaskGroup(of: (Int, RecordingPackage, Project)?.self) { group in
            for (index, sample) in samples.enumerated() where !small || index == 0 {
                var edits = Edits()
                edits.look = sample.2.look
                if index == 0 { edits.captions = EditorModel.demoCaptions(duration: small ? 6 : DemoScene.duration, poster: true) }
                group.addTask {
                    guard let made = try? await DemoSource.make(sample.0, name: sample.1, in: folder, size: small ? CGSize(width: 960, height: 600) : DemoSource.pixelSize,
                                                                duration: small ? 6 : DemoScene.duration, frameRate: small ? 15 : 30, edits: edits) else { return nil }
                    return (index, made.0, made.1)
                }
            }
            for await made in group {
                guard let (index, package, project) = made else { continue }
                var copy = project
                copy.tags = samples[index].3
                copy.isFavourite = index == 0
                copy.createdAt = Date(timeIntervalSince1970: project.createdAt.timeIntervalSince1970 - Double(index) * 86_400)
                try? package.save(copy)
            }
        }
    }

    // MARK: Recording

    var target: CaptureTarget? {
        let displays = catalog.displays.isEmpty ? ScreenCatalog.currentDisplays : catalog.displays
        let display = displays.first { $0.id == chosenDisplay } ?? displays.first
        switch settings.values.mode {
        case .display: return display.map { .display($0) }
        case .window: return chosenWindow.map { .window($0) }
        case .app: return chosenApp.flatMap { app in (displays.first { $0.id == app.displayID } ?? display).map { .app(app, $0) } }
        case .area:
            guard let area = settings.values.lastArea, let display = displays.first(where: { $0.id == area.displayID }),
                  CGRect(origin: .zero, size: display.frame.size).contains(area.rect) else { return nil }
            return .area(area, display)
        case .camera: return .camera
        case .audio: return .audio
        }
    }

    /// Records what is chosen, or asks for what is missing.
    func record() {
        guard !recorder.isActive else { return }
        trial?.cancel()
        settings.values.finishedGuide = true
        let mode = settings.values.mode
        if CaptureMode.main.contains(mode), !isDemo, !Permissions.shared.isGranted(.screen) {
            Permissions.shared.refresh()
            guard Permissions.shared.isGranted(.screen) else { return missingScreenPermission() }
        }
        if mode == .area, !isDemo { return chooseArea(thenRecord: true) }
        guard let target else {
            if mode == .area { return chooseArea(thenRecord: true) }
            section = .home
            isPicking = true
            showMainWindow(true)
            return
        }
        begin(target)
    }

    private func begin(_ target: CaptureTarget) {
        let mode = settings.values.mode
        Task {
            if !isDemo {
                if mode == .camera || (settings.values.camera && mode != .audio), await !Permissions.shared.request(.camera) {
                    if mode == .camera { return show(L("The camera is not allowed. Turn it on in System Settings.")) }
                    settings.values.camera = false
                }
                if settings.values.microphone, await !Permissions.shared.request(.microphone) { settings.values.microphone = false }
                if mode == .audio, !settings.values.systemAudio, !settings.values.microphone { return show(L("Turn on the microphone or the system sound first.")) }
            }
            editor?.pause()
            recorder.start(target, demo: isDemo)
        }
    }

    /// Five seconds of the whole screen, for the first try.
    func testRecording() {
        record()
        trial = Task {
            do {
                for _ in 0..<200 where !recorder.isActive { try await Task.sleep(for: .milliseconds(100)) }
                // Leaves if the countdown is cancelled.
                while recorder.isActive, !recorder.isRecording || recorder.status.elapsed < 5 { try await Task.sleep(for: .milliseconds(100)) }
                recorder.finish()
            } catch {}
        }
    }

    private func missingScreenPermission() {
        showMainWindow(true)
        if Permissions.shared.needsRelaunch {
            toast = Toast(symbol: "arrow.clockwise", text: L("After allowing screen recording, open WindowRecord again."), actionTitle: L("Reopen now")) { Permissions.relaunch() }
        } else {
            toast = Toast(symbol: "rectangle.dashed.badge.record", text: L("To record, macOS needs your permission to share the screen with WindowRecord."), actionTitle: L("Allow")) {
                Task { await Permissions.shared.request(.screen) }
            }
        }
    }

    func chooseArea(thenRecord: Bool) {
        showMainWindow(false)
        AreaSelector.shared.begin(last: settings.values.lastArea) { [weak self] area in
            guard let self else { return }
            guard let area else { return showMainWindow(true) }
            settings.values.lastArea = area
            settings.values.mode = .area
            if thenRecord, let target { begin(target) } else { showMainWindow(true) }
        }
    }

    func perform(_ action: HotKeyAction) {
        switch action {
        case .record:
            if recorder.isRecording { recorder.finish() } else if case .countdown = recorder.phase { recorder.cancelCountdown() } else { record() }
        case .pause: recorder.togglePause()
        case .marker: recorder.addMarker()
        case .draw: recorder.toggleDrawing()
        case .mute: recorder.toggleMute()
        }
    }

    func use(_ setup: SavedSetup) {
        settings.values.use(setup)
        updateSources()
    }

    func showGuide() {
        closeEditor()
        section = .home
        settings.values.finishedGuide = false
        showMainWindow(true)
    }

    func imageSaved(_ url: URL) {
        toast = Toast(symbol: "checkmark.circle.fill", text: L("“%@” is ready", url.lastPathComponent), actionTitle: L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    private func finished(_ outcome: RecordingController.Outcome) {
        updateSources()
        switch outcome {
        case .discarded:
            break
        case .failed(let message):
            show(message)
            // What reached the disk may still be put back together.
            Task { await library.reload(ignoring: recorder.currentPackage) }
        case .saved(let package, let project, let reason):
            library.insert(package)
            landed = project.id
            if let reason { show(Self.explain(reason)) }
            guard let item = library.items.first(where: { $0.id == project.id }) else { return }
            switch reason == nil ? settings.values.afterRecording : .library {
            case .editor:
                section = .library
                edit(item)
            case .library:
                closeEditor()
                section = .library
            case .export:
                closeEditor()
                section = .exports
                quickExport(item)
            }
        }
    }

    private static func explain(_ reason: CaptureEnd) -> String {
        switch reason {
        case .permissionRevoked: L("macOS stopped the screen recording. What was recorded is saved.")
        case .failed("space"): L("The disk was almost full. What was recorded is saved.")
        case .sourceGone, .failed: L("What was being recorded went away. What was recorded is saved.")
        }
    }

    /// Runs the camera and the microphone only while Home shows them.
    func updateSources() {
        guard !recorder.isActive else { return }
        let isShown = section == .home && editor == nil && !isDemo && hasStarted
        let values = settings.values
        if isShown, values.microphone, Permissions.shared.isGranted(.microphone) {
            Task { await recorder.microphone.start(deviceID: values.microphoneID) }
        } else {
            recorder.microphone.stop()
        }
        if isShown, values.camera || values.mode == .camera, Permissions.shared.isGranted(.camera) {
            Task { await recorder.camera.start(deviceID: values.cameraID) }
        } else {
            recorder.camera.stop()
        }
    }

    // MARK: Windows

    func showMainWindow(_ visible: Bool) {
        isAside = !visible
        if visible {
            if let window = mainWindow { window.makeKeyAndOrderFront(nil) } else { openMainWindow() }
            NSApp.activate()
        } else if let window = mainWindow, window.isVisible {
            if let image = Flight.snapshot(window), let screen = window.screen {
                Flight.run(image, from: window.frame, to: CGRect(x: screen.visibleFrame.midX - 120, y: screen.visibleFrame.minY + 28, width: 240, height: 48))
            }
            window.orderOut(nil)
        }
    }

    func show(_ message: String, symbol: String = "info.circle.fill") { toast = Toast(symbol: symbol, text: message) }

    // MARK: Library and editor

    func edit(_ item: LibraryItem, from frame: CGRect? = nil) {
        heroFrame = frame
        editor?.close()
        let model = EditorModel(package: item.package, project: item.stored)
        model.onSave = { [weak self] in self?.library.insert(item.package) }
        editor = model
        updateSources()
    }

    func closeEditor() {
        editor?.close()
        editor = nil
        updateSources()
    }

    /// An export reads the recording until the end, so its folder has to stay where it is.
    private func isBeingExported(_ item: LibraryItem) -> Bool {
        guard exports.isUsing(item.package) else { return false }
        show(L("“%@” is being exported. Wait for it to end, or cancel it.", item.project.name))
        return true
    }

    func rename(_ item: LibraryItem, to name: String) {
        if !isBeingExported(item) { library.rename(item, to: name) }
    }

    func retry(_ job: ExportQueue.Job) {
        // It may have another name by now.
        let package = library.items.first { $0.id == job.project.id }?.package ?? job.package
        do { try exports.retry(job, package: package) } catch { show(describe(error)) }
    }

    func trash(_ chosen: [LibraryItem]) {
        let items = chosen.filter { !isBeingExported($0) }
        guard !items.isEmpty else { return }
        let undo = library.trash(items)
        let text = items.count == 1 ? L("“%@” is in the Trash", items[0].project.name) : L("%lld recordings are in the Trash", items.count)
        toast = Toast(symbol: "trash.fill", text: text, actionTitle: L("Undo"), action: undo)
    }

    func open(_ urls: [URL]) {
        openedWithFile = true
        settings.values.finishedGuide = true
        Task {
            for url in urls {
                if url.pathExtension == RecordingPackage.fileExtension {
                    let package = RecordingPackage(url: url)
                    do {
                        let project = try package.load()
                        guard project.isFinished else { continue }
                        library.insert(package)
                        if let item = library.items.first(where: { $0.id == project.id }) { edit(item) }
                    } catch { show(describe(error)) }
                } else {
                    await importVideo(url)
                }
            }
        }
    }

    func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        panel.message = L("Choose a video to edit. The original is copied, never changed.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importVideo(url) }
    }

    func importVideo(_ url: URL) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var edits = Edits()
        edits.look = settings.values.look
        do {
            var (package, project) = try await RecordingPackage.importVideo(url, name: url.deletingPathExtension().lastPathComponent, into: settings.recordingsFolder, edits: edits)
            if settings.values.brand != nil {
                BrandStore.apply(settings.values.brand, to: &project.edits, in: package)
                try package.save(project)
            }
            await package.writeThumbnail(project)
            library.insert(package)
            section = .library
            if let item = library.items.first(where: { $0.id == project.id }) { edit(item) }
        } catch { show(describe(error)) }
    }

    /// The settings chosen for exports, without opening the editor.
    func quickExport(_ item: LibraryItem) {
        var chosen = settings.values.export
        if !item.project.hasPicture { chosen.format = .m4a }
        guard item.project.kind != .image else { return edit(item) }
        do {
            try exports.add(item.stored, package: item.package, settings: chosen)
            section = .exports
        } catch { show(describe(error)) }
    }

    private func exported(_ job: ExportQueue.Job) {
        exports.notify(job)
        guard section != .exports || editor != nil else { return }
        switch job.state {
        case .done:
            toast = Toast(symbol: "checkmark.circle.fill", text: L("“%@” is ready", job.name), actionTitle: L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([job.url]) }
        case .failed(let message): show(message, symbol: "exclamationmark.triangle.fill")
        default: break
        }
    }

    // MARK: Screenshots

    /// A picture of what is chosen, opened in the editor with the same looks as a video.
    func takeScreenshot() {
        guard !recorder.isActive else { return }
        let mode = settings.values.mode
        if !isDemo, !Permissions.shared.isGranted(.screen) { return missingScreenPermission() }
        guard CaptureMode.main.contains(mode) else { return show(L("Choose a display, a window, an area or an app to take a screenshot.")) }
        if mode == .area, !isDemo {
            showMainWindow(false)
            AreaSelector.shared.begin(last: settings.values.lastArea) { [weak self] area in
                guard let self else { return }
                guard let area else { return showMainWindow(true) }
                settings.values.lastArea = area
                if let target { Task { await self.saveScreenshot(target) } }
            }
            return
        }
        guard let target else { return isPicking = true }
        Task { await saveScreenshot(target) }
    }

    private func saveScreenshot(_ target: CaptureTarget) async {
        showMainWindow(false)
        defer { showMainWindow(true) }
        do {
            // Long enough for the window to be gone from the screen.
            if !isDemo { try await Task.sleep(for: .milliseconds(450)) }
            guard let (image, scale) = try await StillCapture.take(target, demo: isDemo, settings: settings.values) else { throw RecordError.noFrames }
            let name = L("Screenshot of %@", target.name)
            let package = try RecordingPackage.create(named: name, in: settings.recordingsFolder)
            try RecordingPackage.write(image, to: package.url.appendingPathComponent("screen.png"), type: .png)
            var project = Project()
            project.name = package.url.deletingPathExtension().lastPathComponent
            project.kind = .image
            project.isDemo = isDemo
            project.createdAt = .wholeSecond
            project.duration = 1
            project.pixelWidth = Double(image.width)
            project.pixelHeight = Double(image.height)
            project.scale = scale
            project.media.screen = "screen.png"
            project.edits = RecordingController.edits(for: project, package: package, settings: settings.values)
            project.isFinished = true
            try package.save(project)
            await package.writeThumbnail(project)
            library.insert(package)
            section = .library
            if let item = library.items.first(where: { $0.id == project.id }) { edit(item) }
        } catch { show(describe(error)) }
    }
}
