import AppKit
import Observation
import RecordCore
import ServiceManagement

enum AppAppearance: String, CaseIterable, Identifiable, Codable {
    case dark, light, system
    var id: String { rawValue }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum CaptureMode: String, CaseIterable, Identifiable, Codable {
    case display, window, area, app, camera, audio
    var id: String { rawValue }
    static let main: [CaptureMode] = [.display, .window, .area, .app]
}

enum RecordingQuality: String, CaseIterable, Identifiable, Codable {
    case standard, high, best
    var id: String { rawValue }
    var bitsPerPixel: Double { [.standard: 0.06, .high: 0.11, .best: 0.2][self]! }
}

enum AfterRecording: String, CaseIterable, Identifiable, Codable {
    case editor, library, export
    var id: String { rawValue }
}

enum NamePattern: String, CaseIterable, Identifiable, Codable {
    case date, source, sourceAndDate
    var id: String { rawValue }
}

struct SavedLook: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var look: Look
}

/// Everything about how to record, except which window or app, under a name.
/// New properties have to be optional: the saved ones do not have them.
struct SavedSetup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var mode: CaptureMode
    var systemAudio: Bool
    var microphone: Bool
    var camera: Bool
    var microphoneID: String?
    var cameraID: String?
    var area: SavedArea?
    var frameRate: Int
    var quality: RecordingQuality
    var countdown: Int
    var autoStopMinutes: Int
    var hidesDesktopIcons: Bool
    var excludedApps: [String]
}

/// Everything the app remembers. Stored as one piece of JSON, so a new option never needs a migration.
struct Preferences: Codable, Equatable {
    var appearance = AppAppearance.system
    var showsSplash = true
    var showsMenuBarIcon = true
    var playsSounds = true
    var finishedGuide = false

    var mode = CaptureMode.display
    var systemAudio = true
    var microphone = false
    var camera = false
    var microphoneID: String?
    var cameraID: String?
    var lastArea: SavedArea?

    var frameRate = 60
    var quality = RecordingQuality.high
    var countdown = 3
    var autoStopMinutes = 0
    var hidesDesktopIcons = false
    var excludedApps: [String] = []
    var folderBookmark: Data?
    var afterRecording = AfterRecording.editor
    var namePattern = NamePattern.sourceAndDate

    var bubble = CameraSettings()
    var cursor = CursorSettings()
    var autoZoom = true
    var zoomScale = ZoomDefaults.scale
    /// Spoken in the recordings, for captions. The language of the app until another is chosen.
    var captionLanguage: String?
    /// Off by default: without headphones the microphone would record the video too.
    var hearsVideoInNarration = false
    var recordsKeys = false
    var hotKeys: [String: HotKey] = [:]

    var look = Look()
    var savedLooks: [SavedLook] = []
    var setups: [SavedSetup] = []
    var brand: Brand?
    var export = ExportPreset.share.settings
    var exportBookmark: Data?

    /// What is chosen now, as a setup.
    func setup(named name: String, id: UUID = UUID()) -> SavedSetup {
        SavedSetup(id: id, name: name, mode: mode, systemAudio: systemAudio, microphone: microphone, camera: camera, microphoneID: microphoneID, cameraID: cameraID,
                   area: mode == .area ? lastArea : nil, frameRate: frameRate, quality: quality, countdown: countdown, autoStopMinutes: autoStopMinutes,
                   hidesDesktopIcons: hidesDesktopIcons, excludedApps: excludedApps)
    }

    func isUsing(_ setup: SavedSetup) -> Bool { self.setup(named: setup.name, id: setup.id) == setup }

    mutating func use(_ setup: SavedSetup) {
        mode = setup.mode
        systemAudio = setup.systemAudio
        microphone = setup.microphone
        camera = setup.camera
        microphoneID = setup.microphoneID
        cameraID = setup.cameraID
        if let area = setup.area { lastArea = area }
        frameRate = setup.frameRate
        quality = setup.quality
        countdown = setup.countdown
        autoStopMinutes = setup.autoStopMinutes
        hidesDesktopIcons = setup.hidesDesktopIcons
        excludedApps = setup.excludedApps
    }

    /// A name that exists is replaced, not repeated.
    mutating func save(setupNamed name: String) {
        if let index = setups.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            setups[index] = setup(named: name, id: setups[index].id)
        } else {
            setups.append(setup(named: name))
        }
    }
}

struct SavedArea: Codable, Equatable {
    var displayID: UInt32
    /// Points, from the top left of the display.
    var rect: CGRect
}

@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    private static let key = "preferences"

    var values: Preferences {
        didSet {
            guard values != oldValue else { return }
            if let data = try? LenientJSON.encode(values) { AppEnvironment.defaults.set(data, forKey: Self.key) }
            if values.appearance != oldValue.appearance { applyAppearance() }
            if values.hotKeys != oldValue.hotKeys { HotKeyCenter.shared.reload() }
        }
    }

    private(set) var opensAtLogin: Bool

    private init() {
        var stored = AppEnvironment.defaults.data(forKey: Self.key).flatMap { try? LenientJSON.decode($0, over: Preferences()) } ?? Preferences()
        if let forced = AppEnvironment.forcedAppearance.flatMap(AppAppearance.init) { stored.appearance = forced }
        if AppEnvironment.isScratch {
            stored.finishedGuide = !AppEnvironment.showsGuide
            stored.countdown = 0
            stored.playsSounds = false
        }
        values = stored
        opensAtLogin = !AppEnvironment.isScratch && SMAppService.mainApp.status == .enabled
    }

    func applyAppearance() {
        NSApp?.appearance = values.appearance.nsAppearance
    }

    func setOpensAtLogin(_ enabled: Bool) {
        guard !AppEnvironment.isScratch else { return opensAtLogin = enabled }
        // The system can refuse, for example when the app is not in Applications. The real state is shown.
        if enabled { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    func reset() {
        var fresh = Preferences()
        fresh.finishedGuide = true
        fresh.folderBookmark = values.folderBookmark
        BrandStore.forget()
        values = fresh
    }

    // MARK: Folders

    /// Where recordings are kept: `Movies/WindowRecord` unless another folder was chosen.
    var recordingsFolder: URL {
        if AppEnvironment.isScratch { return AppEnvironment.scratchFolder }
        return Self.resolve(values.folderBookmark) ?? Self.moviesFolder
    }

    var exportFolder: URL {
        if AppEnvironment.isScratch { return AppEnvironment.scratchFolder.appendingPathComponent("Exports") }
        return Self.resolve(values.exportBookmark) ?? Self.moviesFolder.appendingPathComponent("Exports")
    }

    func setFolder(_ url: URL, for path: WritableKeyPath<Preferences, Data?>) {
        values[keyPath: path] = try? url.bookmarkData(options: .withSecurityScope)
    }

    private static var moviesFolder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath().appendingPathComponent("WindowRecord")
    }

    private static var opened: [Data: URL] = [:]

    /// Access to a chosen folder stays open until the app quits.
    private static func resolve(_ bookmark: Data?) -> URL? {
        guard let bookmark else { return nil }
        if let url = opened[bookmark] { return url }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale),
              url.startAccessingSecurityScopedResource(), FileManager.default.fileExists(atPath: url.path) else { return nil }
        opened[bookmark] = url
        return url
    }
}
