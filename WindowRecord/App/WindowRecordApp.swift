import AppKit
import RecordCore
import SwiftUI

enum WindowID { static let main = "main" }

@main
struct WindowRecordApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @State private var language = LanguageManager.shared

    var body: some Scene {
        Window("WindowRecord", id: WindowID.main) {
            RootView()
                .environment(model)
                .environment(language)
                .environment(\.locale, language.locale)
                .frame(minWidth: Tokens.Size.windowMin.width, minHeight: Tokens.Size.windowMin.height)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(Tokens.Size.windowIdeal)
        .windowStyle(.hiddenTitleBar)
        .commands { AppCommands(model: model, language: language) }

        Settings {
            SettingsView()
                .environment(model)
                .environment(language)
                .environment(\.locale, language.locale)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        AppSettings.shared.applyAppearance()
        AppEnvironment.removeStaleFolders()
        statusItem = StatusItem(model: .shared)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            // macOS can remember the window as closed. Opening the app by hand always shows it.
            if !RootView.launchedAtLogin, !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { AppModel.shared.openMainWindow() }
            Self.keepWindowsOnScreen()
        }
    }

    /// A window larger than a small display could otherwise open partly outside it.
    private static func keepWindowsOnScreen() {
        for window in NSApp.windows where window.isVisible && window.styleMask.contains(.titled) {
            guard let area = (window.screen ?? NSScreen.main)?.visibleFrame, !area.contains(window.frame) else { continue }
            var frame = window.frame
            frame.size = CGSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
            frame.origin = CGPoint(x: min(max(frame.minX, area.minX), area.maxX - frame.width), y: min(max(frame.minY, area.minY), area.maxY - frame.height))
            window.setFrame(frame, display: true)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { Permissions.shared.refresh() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // While recording, the main window stays out of the way.
        if AppModel.shared.recorder.isActive { return false }
        if !hasVisibleWindows { AppModel.shared.showMainWindow(true) }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) { AppModel.shared.open(urls) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // With the menu bar icon on, the app keeps running there. Never while recording.
        let model = AppModel.shared
        return !model.isAside && !model.recorder.isActive && model.exports.pending == 0 && (!AppSettings.shared.values.showsMenuBarIcon || AppEnvironment.isScratch)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        model.editor?.finishNarration()
        model.editor?.saveNow()
        if case .countdown = model.recorder.phase { model.recorder.cancelCountdown() }
        if model.recorder.isRecording {
            guard Self.confirm(L("A recording is in progress"), L("WindowRecord will finish and save it before closing."), L("Finish and quit")) else { return .terminateCancel }
        }
        if model.exports.pending > 0 {
            guard Self.confirm(L("An export is in progress"), L("Closing now cancels it. The recording is not affected."), L("Cancel it and quit")) else { return .terminateCancel }
        }
        guard model.recorder.isActive || model.exports.pending > 0 else { return .terminateNow }
        // Looked at again and again, because either can end by itself while the question is on screen.
        model.recorder.onFinish = { _ in }
        model.exports.cancelAll()
        Task {
            while model.recorder.isActive || model.exports.pending > 0 {
                model.recorder.finish()
                try? await Task.sleep(for: .milliseconds(50))
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { AppEnvironment.removeScratchFolder() }

    private static func confirm(_ title: String, _ text: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: L("Go back"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// Which tab to show when Settings is opened from somewhere specific.
@MainActor @Observable
final class SettingsRouter {
    static let shared = SettingsRouter()
    var tab = AppEnvironment.initialSettingsTab.flatMap(SettingsTab.init(rawValue:)) ?? .general
}

struct AppCommands: Commands {
    let model: AppModel
    let language: LanguageManager
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = model.openMainWindow = { openWindow(id: WindowID.main) }
        CommandGroup(replacing: .appInfo) {
            Button(L("About WindowRecord")) {
                SettingsRouter.shared.tab = .about
                openSettings()
            }
        }
        CommandGroup(replacing: .newItem) {
            Button(L("Open a video…")) { model.chooseImport() }.keyboardShortcut("o")
            Button(L("Export…")) { model.editor?.isExporting = true }.keyboardShortcut("e").disabled(model.editor == nil)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(L("Undo")) { model.editor?.undo() }.keyboardShortcut("z").disabled(model.editor?.canUndo != true)
            Button(L("Redo")) { model.editor?.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(model.editor?.canRedo != true)
        }
        CommandMenu(L("Record")) {
            Button(model.recorder.isRecording ? L("Finish recording") : L("Start recording")) { model.perform(.record) }.keyboardShortcut("r")
            Button(model.recorder.phase == .paused ? L("Resume") : L("Pause")) { model.perform(.pause) }.disabled(!model.recorder.isRecording)
            Button(L("Add a marker")) { model.perform(.marker) }.disabled(model.recorder.phase != .recording)
            Button(L("Draw on screen")) { model.perform(.draw) }.disabled(!model.recorder.isRecording)
            Button(model.recorder.isMuted ? L("Unmute the microphone") : L("Mute the microphone")) { model.perform(.mute) }.disabled(!model.recorder.isRecording || !model.recorder.hasMicrophone)
            Divider()
            Button(L("Take a screenshot")) { model.takeScreenshot() }.keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandMenu(L("Go")) {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) {
                    model.closeEditor()
                    model.section = section
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
        }
        CommandGroup(replacing: .help) {
            Button(L("Show the welcome guide")) { model.showGuide() }.disabled(model.recorder.isActive)
            Divider()
            Button(L("WindowRecord website")) { openURL(Links.websiteURL) }
            Button(L("WindowRecord on GitHub")) { openURL(Links.repository) }
            Button(L("Privacy policy")) { openURL(Links.privacy) }
        }
    }
}
