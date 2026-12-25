import AppKit
import RecordCore
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, recording, sources, cursor, shortcuts, export, privacy, about
    var id: String { rawValue }

    @MainActor var title: String {
        switch self {
        case .general: L("General")
        case .recording: L("Recording")
        case .sources: L("Camera and sound")
        case .cursor: L("Cursor and zoom")
        case .shortcuts: L("Shortcuts")
        case .export: L("Export")
        case .privacy: L("Privacy")
        case .about: L("About")
        }
    }

    var symbol: String {
        [.general: "gearshape", .recording: "record.circle", .sources: "video", .cursor: "cursorarrow.motionlines", .shortcuts: "command", .export: "square.and.arrow.up", .privacy: "hand.raised", .about: "info.circle"][self]!
    }
}

struct SettingsView: View {
    @Bindable private var router = SettingsRouter.shared
    @Environment(LanguageManager.self) private var language

    var body: some View {
        TabView(selection: $router.tab) {
            ForEach(SettingsTab.allCases) { tab in
                page(tab).tabItem { Label(tab.title, systemImage: tab.symbol) }.tag(tab)
            }
        }
        .frame(width: Tokens.Size.settings.width, height: Tokens.Size.settings.height)
        .tint(Tokens.Palette.lens)
        .accessibilityIdentifier("settings")
    }

    @ViewBuilder private func page(_ tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralSettings()
        case .recording: RecordingSettings()
        case .sources: SourceSettings()
        case .cursor: CursorZoomSettings()
        case .shortcuts: ShortcutSettings()
        case .export: ExportSettingsPage()
        case .privacy: PrivacySettings()
        case .about: AboutPage()
        }
    }
}

private struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { Form { content }.formStyle(.grouped).scrollContentBackground(.hidden).background(Tokens.Palette.background) }
}

// MARK: - General

private struct GeneralSettings: View {
    @Bindable private var settings = AppSettings.shared
    @Bindable private var language = LanguageManager.shared

    var body: some View {
        Page {
            SwiftUI.Section(L("Language")) {
                ChoiceBar(label: "language", options: AppLanguage.allCases.map { .init(value: $0, title: $0.displayName) }, selection: $language.language, isLarge: true)
            }
            SwiftUI.Section(L("Appearance")) {
                ChoiceBar(label: "appearance", options: AppAppearance.allCases.map { .init(value: $0, title: $0.title, symbol: $0.symbol) }, selection: $settings.values.appearance, isLarge: true)
            }
            SwiftUI.Section {
                Toggle(L("Opening presentation"), isOn: $settings.values.showsSplash)
                Toggle(L("Open at login"), isOn: Binding { settings.opensAtLogin } set: { settings.setOpensAtLogin($0) })
                Toggle(L("Icon in the menu bar"), isOn: $settings.values.showsMenuBarIcon)
                Toggle(L("Sounds when a recording starts and ends"), isOn: $settings.values.playsSounds)
            }
        }
    }
}

// MARK: - Recording

private struct FolderRow: View {
    let title: String
    let url: URL
    let path: WritableKeyPath<Preferences, Data?>
    private var settings: AppSettings { .shared }

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(url.path)
                Button(L("Choose…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    settings.setFolder(url, for: path)
                    Task { await AppModel.shared.library.reload(ignoring: AppModel.shared.recorder.currentPackage) }
                }
                if settings.values[keyPath: path] != nil {
                    Button(L("Default")) {
                        settings.values[keyPath: path] = nil
                        Task { await AppModel.shared.library.reload(ignoring: AppModel.shared.recorder.currentPackage) }
                    }
                }
            }
        }
    }
}

private struct RecordingSettings: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Page {
            SwiftUI.Section {
                Picker(L("Frames per second"), selection: $settings.values.frameRate) { ForEach([30, 60], id: \.self) { Text("\($0)").tag($0) } }
                Picker(L("Quality"), selection: $settings.values.quality) { ForEach(RecordingQuality.allCases) { Text($0.title).tag($0) } }
                Picker(L("Countdown"), selection: $settings.values.countdown) { ForEach([0, 3, 5, 10], id: \.self) { Text($0 == 0 ? L("No countdown") : L("%lld seconds", $0)).tag($0) } }
                Picker(L("Finish automatically"), selection: $settings.values.autoStopMinutes) { ForEach([0, 1, 5, 10, 30, 60, 120], id: \.self) { Text($0 == 0 ? L("Never") : ($0 == 1 ? L("After 1 minute") : L("After %lld minutes", $0))).tag($0) } }
                Toggle(L("Hide desktop icons"), isOn: $settings.values.hidesDesktopIcons)
            }
            SwiftUI.Section {
                FolderRow(title: L("Folder"), url: settings.recordingsFolder, path: \.folderBookmark)
                Picker(L("Name of the recordings"), selection: $settings.values.namePattern) { ForEach(NamePattern.allCases) { Text($0.title).tag($0) } }
                Picker(L("When a recording ends"), selection: $settings.values.afterRecording) { ForEach(AfterRecording.allCases) { Text($0.title).tag($0) } }
            }
        }
    }
}

// MARK: - Camera and sound

private struct SourceSettings: View {
    @Bindable private var settings = AppSettings.shared
    @Environment(AppModel.self) private var model
    @State private var camera = DeviceFeed(.camera)
    @State private var microphone = DeviceFeed(.microphone)
    @State private var cameras: [DeviceItem] = []
    @State private var microphones: [DeviceItem] = []
    @State private var isTesting = false
    @State private var level = 0.0

    var body: some View {
        Page {
            SwiftUI.Section(L("Camera")) {
                Picker(L("Device"), selection: $settings.values.cameraID) {
                    Text(L("System default")).tag(String?.none)
                    ForEach(cameras) { Text($0.name).tag(String?.some($0.id)) }
                }
                CameraControls(camera: $settings.values.bubble)
            }
            SwiftUI.Section(L("Microphone")) {
                Picker(L("Device"), selection: $settings.values.microphoneID) {
                    Text(L("System default")).tag(String?.none)
                    ForEach(microphones) { Text($0.name).tag(String?.some($0.id)) }
                }
            }
            SwiftUI.Section {
                if isTesting {
                    HStack(spacing: Tokens.Space.l) {
                        CameraPicture(feed: model.isDemo ? nil : camera, mirrored: settings.values.bubble.mirrored).frame(width: 160, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: settings.values.bubble.shape == .circle ? 60 : 16))
                        LevelMeter(level: level, bars: 24)
                    }
                    Button(L("Stop the test")) { stop() }
                } else {
                    Button(L("Test the camera and the microphone")) { Task { await test() } }
                }
            } footer: { Text(L("The camera and the microphone are only on during the test.")) }
        }
        .onAppear {
            guard !model.isDemo else { return }
            cameras = DeviceItem.cameras
            microphones = DeviceItem.microphones
        }
        .onDisappear { stop() }
        .onChange(of: settings.values.cameraID) { if isTesting, !model.isDemo { Task { await camera.start(deviceID: settings.values.cameraID) } } }
        .onChange(of: settings.values.microphoneID) { if isTesting, !model.isDemo { Task { await microphone.start(deviceID: settings.values.microphoneID) } } }
        .task(id: isTesting) {
            let start = Date()
            while isTesting, !Task.isCancelled {
                level = model.isDemo ? DemoSource.microphoneLevel(at: Date().timeIntervalSince(start)) : microphone.level
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
    }

    private func test() async {
        isTesting = true
        guard !model.isDemo else { return }
        if await Permissions.shared.request(.camera), isTesting { await camera.start(deviceID: settings.values.cameraID) }
        if await Permissions.shared.request(.microphone), isTesting { await microphone.start(deviceID: settings.values.microphoneID) }
    }

    private func stop() {
        isTesting = false
        level = 0
        camera.stop()
        microphone.stop()
    }
}

// MARK: - Cursor and zoom

private struct CursorZoomSettings: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Page {
            SwiftUI.Section(L("Zoom")) {
                Toggle(L("Zoom in where I click"), isOn: $settings.values.autoZoom)
                ValueSlider(title: L("Magnification"), value: $settings.values.zoomScale, range: ZoomDefaults.scaleRange) { "\(Fmt.number($0))×" }.disabled(!settings.values.autoZoom)
            }
            SwiftUI.Section(L("Cursor")) { CursorControls(cursor: $settings.values.cursor) }
            SwiftUI.Section {
                Toggle(L("Shortcuts on the video"), isOn: Binding { settings.values.recordsKeys } set: { on in
                    settings.values.recordsKeys = on
                    if on { Task { await Permissions.shared.request(.keys) } }
                })
                if settings.values.recordsKeys, !Permissions.shared.isGranted(.keys) {
                    HStack {
                        Label(L("macOS has not allowed Input Monitoring yet."), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Palette.amber)
                        Spacer()
                        Button(L("Allow")) { Task { await Permissions.shared.request(.keys) } }
                    }
                }
            } footer: { Text(L("Shows combinations such as ⌘ S and keys such as Esc. Letters and numbers typed on their own are dropped before they reach the recording.")) }
            SwiftUI.Section { Text(L("These apply to new recordings. Each one can be changed in the editor.")).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary) }
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutSettings: View {
    @Bindable private var settings = AppSettings.shared
    @State private var editing: HotKeyAction?
    @State private var message: String?
    @State private var monitor: Any?

    var body: some View {
        Page {
            SwiftUI.Section {
                ForEach(HotKeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        Button(editing == action ? L("Type the shortcut…") : action.current.display) { editing == action ? stop() : listen(action) }
                            .monospaced().accessibilityLabel(L("Shortcut for %@", action.title)).accessibilityValue(action.current.display)
                    }
                    if HotKeyCenter.shared.refused.contains(action) {
                        Label(L("Another app is using this shortcut."), systemImage: "exclamationmark.triangle.fill").font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.amber)
                    }
                }
                if let message { Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Palette.amber) }
            } footer: { Text(L("They work in any app, and all but the first only while recording. Each one needs ⌘ or ⌃. Escape cancels.")) }
            SwiftUI.Section { Button(L("Restore the original shortcuts")) { stop(); message = nil; settings.values.hotKeys = [:] }.disabled(settings.values.hotKeys.isEmpty) }
        }
        .onDisappear { stop() }
    }

    private func listen(_ action: HotKeyAction) {
        stop()
        editing = action
        message = nil
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }
            guard let key = HotKey(event: event) else {
                message = L("Use ⌘ or ⌃ with another key.")
                return nil
            }
            if let other = HotKeyAction.allCases.first(where: { $0 != action && $0.current == key }) {
                message = L("%1$@ is already used for “%2$@”.", key.display, other.title)
                return nil
            }
            settings.values.hotKeys[action.rawValue] = key == action.standard ? nil : key
            message = nil
            stop()
            return nil
        }
    }

    private func stop() {
        guard editing != nil else { return }
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        editing = nil
        HotKeyCenter.shared.reload()
    }
}

// MARK: - Export

private struct ExportSettingsPage: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Page {
            SwiftUI.Section(L("Start with")) {
                Picker(L("Preset"), selection: Binding<ExportPreset?> { ExportPreset.allCases.first { $0 != .vertical && $0.settings == settings.values.export } } set: { if let new = $0 { settings.values.export = new.settings } }) {
                    ForEach(ExportPreset.allCases.filter { $0 != .vertical }, id: \.self) { Text($0.title).tag(ExportPreset?.some($0)) }
                    Divider()
                    Text(L("My own")).tag(ExportPreset?.none)
                }
                ExportFields(settings: $settings.values.export)
            }
            SwiftUI.Section { FolderRow(title: L("Folder"), url: settings.exportFolder, path: \.exportBookmark) }
            SwiftUI.Section(L("Style of new recordings")) { LookGrid(current: settings.values.look) { settings.values.look = $0 } }
        }
    }
}

// MARK: - Privacy

private struct PrivacySettings: View {
    @Environment(\.openURL) private var openURL
    @State private var isErasing = false
    @State private var hasCopied = false
    private var permissions: Permissions { .shared }

    var body: some View {
        Page {
            SwiftUI.Section(L("Permissions")) {
                ForEach(Permission.allCases) { permission in
                    HStack(spacing: Tokens.Space.m) {
                        Image(systemName: permission.symbol).frame(width: 22).foregroundStyle(Tokens.Palette.secondary)
                        VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                            Text(permission.title)
                            Text(permission.reason).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if permissions.isGranted(permission) {
                            Label(L("Allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(Tokens.Palette.success).labelStyle(.titleAndIcon)
                        } else if permission == .screen, permissions.needsRelaunch {
                            Button(L("Reopen now")) { Permissions.relaunch() }
                        } else {
                            Button(permissions.states[permission] == .denied ? L("Open System Settings") : L("Allow")) { Task { await permissions.request(permission) } }
                        }
                    }
                }
            }
            SwiftUI.Section {
                Text(L("Everything stays on this Mac. No accounts, no ads, no analytics, and the app makes no network connections."))
                Button(L("Read the privacy policy")) { openURL(Links.privacy) }
            }
            SwiftUI.Section {
                HStack {
                    Button(hasCopied ? L("Copied") : L("Copy diagnostics")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Diagnostics.report(), forType: .string)
                        hasCopied = true
                    }
                    Spacer()
                    Button(L("Erase preferences…"), role: .destructive) { isErasing = true }
                }
            } footer: { Text(L("The diagnostics have no names of windows, files or people.")) }
        }
        .onAppear { permissions.refresh() }
        .confirmationDialog(L("Erase every preference?"), isPresented: $isErasing) {
            Button(L("Erase preferences"), role: .destructive) { AppSettings.shared.reset() }
            Button(L("Cancel"), role: .cancel) {}.keyboardShortcut(.defaultAction)
        } message: { Text(L("The recordings, their folder and the language stay as they are.")) }
    }
}

/// What helps to understand a problem, and nothing that says who has it.
@MainActor
enum Diagnostics {
    static func report() -> String {
        let info = Bundle.main.infoDictionary ?? [:], values = AppSettings.shared.values, model = AppModel.shared
        var lines = ["WindowRecord \(info["CFBundleShortVersionString"] ?? "") (\(info["CFBundleVersion"] ?? ""))", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        #if arch(arm64)
        lines.append("Apple silicon, \(ProcessInfo.processInfo.activeProcessorCount) cores")
        #else
        lines.append("Intel, \(ProcessInfo.processInfo.activeProcessorCount) cores")
        #endif
        lines += ScreenCatalog.currentDisplays.enumerated().map { "Display \($0 + 1): \(Int($1.frame.width)) x \(Int($1.frame.height)) at \($1.scale)x" }
        lines += Permission.allCases.map { "Permission \($0.rawValue): \(Permissions.shared.isGranted($0) ? "granted" : "not granted")" }
        lines.append("Recording: \(values.frameRate) fps, \(values.quality.rawValue), mode \(values.mode.rawValue)")
        lines.append("Last recording: \(model.recorder.status.droppedFrames) frames dropped")
        lines.append("Library: \(model.library.items.count) recordings, \(model.library.interrupted.count) interrupted")
        if let free = RecordingController.freeSpace() { lines.append("Free space: \(free / 1_000_000_000) GB") }
        return lines.joined(separator: "\n")
    }
}

// MARK: - About

private struct AboutPage: View {
    var body: some View {
        VStack(spacing: Tokens.Space.l) {
            Image("Logo").resizable().frame(width: 128, height: 128).accessibilityHidden(true)
            Text("WindowRecord").font(Tokens.Typography.display)
            Text(L("Version %@", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.secondary)
            VStack(spacing: Tokens.Space.s) {
                Text(Links.author).font(Tokens.Typography.strong)
                Link(Links.website, destination: Links.websiteURL).pointingHand()
                Link(Links.github, destination: Links.githubURL).pointingHand()
            }
            .foregroundStyle(Tokens.Palette.lens)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.Palette.background)
        .foregroundStyle(Tokens.Palette.text)
    }
}
