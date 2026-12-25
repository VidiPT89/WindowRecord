import AppKit
import AVFoundation
import Observation

enum Permission: String, CaseIterable, Identifiable {
    case screen, microphone, camera, keys
    var id: String { rawValue }

    @MainActor var title: String {
        switch self {
        case .screen: L("Screen Recording")
        case .microphone: L("Microphone")
        case .camera: L("Camera")
        case .keys: L("Input Monitoring")
        }
    }

    @MainActor var reason: String {
        switch self {
        case .screen: L("To see what you choose to record. macOS may ask you to confirm it again from time to time.")
        case .microphone: L("To add your voice. Used only while the microphone is on.")
        case .camera: L("To add you to the video. Used only while the camera is on.")
        case .keys: L("To show shortcuts such as ⌘ S on the video. What you type is never kept.")
        }
    }

    var symbol: String { [.screen: "rectangle.dashed.badge.record", .microphone: "mic.fill", .camera: "video.fill", .keys: "keyboard.fill"][self]! }

    var settingsURL: URL {
        let pane = [.screen: "Privacy_ScreenCapture", .microphone: "Privacy_Microphone", .camera: "Privacy_Camera", .keys: "Privacy_ListenEvent"][self]!
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
}

@MainActor @Observable
final class Permissions {
    static let shared = Permissions()
    enum State { case granted, denied, notAsked }

    private(set) var states: [Permission: State] = [:]
    /// Screen recording was asked for in this run. macOS only applies it once the app opens again.
    private(set) var needsRelaunch = false

    private init() { refresh() }

    func refresh() {
        guard !AppEnvironment.isTesting else {
            states = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, .granted) })
            return
        }
        func capture(_ type: AVMediaType) -> State {
            switch AVCaptureDevice.authorizationStatus(for: type) {
            case .authorized: .granted
            case .notDetermined: .notAsked
            default: .denied
            }
        }
        let new: [Permission: State] = [.screen: CGPreflightScreenCaptureAccess() ? .granted : .notAsked, .microphone: capture(.audio), .camera: capture(.video),
                                        .keys: CGPreflightListenEventAccess() ? .granted : .notAsked]
        if new != states { states = new }
        if new[.screen] == .granted { needsRelaunch = false }
    }

    func isGranted(_ permission: Permission) -> Bool { states[permission] == .granted }

    /// Asks, or opens System Settings when macOS will not ask again.
    @discardableResult
    func request(_ permission: Permission) async -> Bool {
        guard !AppEnvironment.isTesting else { return true }
        switch permission {
        case .screen:
            if !CGPreflightScreenCaptureAccess(), !CGRequestScreenCaptureAccess() {
                needsRelaunch = true
                NSWorkspace.shared.open(permission.settingsURL)
            }
        case .keys:
            if !CGPreflightListenEventAccess(), !CGRequestListenEventAccess() { NSWorkspace.shared.open(permission.settingsURL) }
        case .microphone, .camera:
            if states[permission] == .denied {
                NSWorkspace.shared.open(permission.settingsURL)
            } else {
                _ = await AVCaptureDevice.requestAccess(for: permission == .microphone ? .audio : .video)
            }
        }
        refresh()
        return isGranted(permission)
    }

    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            // From the run loop and not from a task, which would hold back the work that has to end first.
            Task { @MainActor in NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0) }
        }
    }
}
