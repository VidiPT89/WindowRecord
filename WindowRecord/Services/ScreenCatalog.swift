import AppKit
import Observation
import RecordCore
@preconcurrency import ScreenCaptureKit

struct DisplayItem: Identifiable, Equatable {
    var id: CGDirectDisplayID
    var name: String
    /// Points, from the top left of the main display.
    var frame: CGRect
    var scale: CGFloat
    var image: CGImage?
}

struct WindowItem: Identifiable, Equatable {
    var id: CGWindowID
    var title: String
    var appName: String
    var pid: pid_t
    var frame: CGRect
    var icon: NSImage?
    var image: CGImage?
}

struct AppItem: Identifiable, Equatable {
    var id: pid_t
    var name: String
    var bundleID: String
    var icon: NSImage?
    var windows: Int
    var displayID: CGDirectDisplayID
}

enum CaptureTarget: Equatable {
    case display(DisplayItem)
    case window(WindowItem)
    case area(SavedArea, DisplayItem)
    case app(AppItem, DisplayItem)
    case camera
    case audio

    var kind: RecordingKind {
        switch self {
        case .display: .display
        case .window: .window
        case .area: .area
        case .app: .app
        case .camera: .camera
        case .audio: .audio
        }
    }

    @MainActor var name: String {
        switch self {
        case .display(let display): display.name
        case .window(let window): window.appName
        case .area: L("Area")
        case .app(let app, _): app.name
        case .camera: L("Camera")
        case .audio: L("Audio")
        }
    }

    /// What is recorded, in points from the top left of the main display.
    var screenRect: CGRect? {
        switch self {
        case .display(let display), .app(_, let display): display.frame
        case .window(let window): window.frame
        case .area(let area, let display): area.rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        case .camera, .audio: nil
        }
    }
}

/// What can be recorded right now, with live pictures.
@MainActor @Observable
final class ScreenCatalog {
    private(set) var displays: [DisplayItem] = []
    private(set) var windows: [WindowItem] = []
    private(set) var apps: [AppItem] = []
    private(set) var isLoading = false

    static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func screen(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id }
    }

    static func display(_ screen: NSScreen) -> DisplayItem {
        DisplayItem(id: screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID(), name: screen.localizedName,
                    frame: ScreenCoordinates.flip(screen.frame, mainDisplayHeight: mainHeight), scale: screen.backingScaleFactor)
    }

    /// The displays without pictures: enough to record, and needs no permission.
    static var currentDisplays: [DisplayItem] { NSScreen.screens.map(display) }

    func refresh(demo: Bool) async {
        if demo { return loadDemo() }
        guard !isLoading, Permissions.shared.isGranted(.screen) else {
            displays = Self.currentDisplays
            return
        }
        isLoading = true
        defer { isLoading = false }
        guard let content = try? await withTimeLimit(8, { try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) }) else { return }
        let own = ProcessInfo.processInfo.processIdentifier
        let usable = content.windows.filter { window in
            window.windowLayer == 0 && window.frame.width > 80 && window.frame.height > 60 && window.owningApplication != nil
                && window.owningApplication?.processID != own && window.owningApplication?.applicationName.isEmpty == false
        }
        func icon(_ pid: pid_t) -> NSImage? { NSRunningApplication(processIdentifier: pid)?.icon }

        displays = content.displays.map { display in
            let screen = Self.screen(display.displayID)
            return DisplayItem(id: display.displayID, name: screen?.localizedName ?? L("Display"), frame: display.frame, scale: screen?.backingScaleFactor ?? 1,
                               image: displays.first { $0.id == display.displayID }?.image)
        }
        windows = usable.map { window in
            let app = window.owningApplication!
            return WindowItem(id: window.windowID, title: window.title ?? "", appName: app.applicationName, pid: app.processID, frame: window.frame,
                              icon: icon(app.processID), image: windows.first { $0.id == window.windowID }?.image)
        }
        apps = Dictionary(grouping: usable) { $0.owningApplication!.processID }.compactMap { pid, windows in
            let app = windows[0].owningApplication!
            let largest = windows.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }!
            let display = content.displays.first { $0.frame.contains(CGPoint(x: largest.frame.midX, y: largest.frame.midY)) } ?? content.displays.first
            return display.map { AppItem(id: pid, name: app.applicationName, bundleID: app.bundleIdentifier, icon: icon(pid), windows: windows.count, displayID: $0.displayID) }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        // Pictures arrive one by one, so the list is usable straight away.
        for display in content.displays {
            let filter = SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == own }, exceptingWindows: [])
            guard let image = await Self.picture(filter, width: 640) else { continue }
            if let index = displays.firstIndex(where: { $0.id == display.displayID }) { displays[index].image = image }
        }
        for window in usable.prefix(40) {
            guard let image = await Self.picture(SCContentFilter(desktopIndependentWindow: window), width: 420) else { continue }
            if let index = windows.firstIndex(where: { $0.id == window.windowID }) { windows[index].image = image }
        }
    }

    private static func picture(_ filter: SCContentFilter, width: CGFloat) async -> CGImage? {
        let configuration = SCStreamConfiguration()
        let size = filter.contentRect.size
        guard size.width > 0 else { return nil }
        let scale = min(1, width / size.width) * CGFloat(min(2, filter.pointPixelScale))
        configuration.width = max(2, Int(size.width * scale))
        configuration.height = max(2, Int(size.height * scale))
        configuration.showsCursor = false
        return try? await withTimeLimit(4) { try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) }
    }

    private func loadDemo() {
        guard displays.first?.id != 9001 else { return }
        let frame = CGRect(origin: .zero, size: DemoScene.size)
        displays = [DisplayItem(id: 9001, name: L("Studio Display"), frame: frame, scale: 2, image: DemoSource.still(.journeys)),
                    DisplayItem(id: 9002, name: L("Side Display"), frame: frame, scale: 2, image: DemoSource.still(.code, at: 9))]
        let names = ["Atelier", "Journeys", "Workbench"], symbols = ["paintpalette.fill", "tram.fill", "hammer.fill"]
        windows = DemoScene.allCases.map { scene in
            let image = DemoSource.still(scene, at: 9)
            let k = Double(image?.width ?? 960) / DemoScene.size.width
            return WindowItem(id: CGWindowID(9100 + scene.rawValue), title: ["Mar, poster", "Overview", "Tide.swift"][scene.rawValue], appName: names[scene.rawValue], pid: 0,
                              frame: CGRect(x: 170, y: 84, width: 1100, height: 736), icon: NSImage(systemSymbolName: symbols[scene.rawValue], accessibilityDescription: nil),
                              image: image?.cropping(to: CGRect(x: 170 * k, y: 84 * k, width: 1100 * k, height: 736 * k)))
        }
        apps = DemoScene.allCases.map { scene in
            AppItem(id: pid_t(9200 + scene.rawValue), name: names[scene.rawValue], bundleID: "demo.\(scene.rawValue)", icon: windows[scene.rawValue].icon, windows: 1, displayID: 9001)
        }
    }
}
