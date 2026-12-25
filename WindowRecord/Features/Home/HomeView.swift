import RecordCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.l) {
                HStack {
                    Text(L("What do you want to record?")).font(Tokens.Typography.display)
                    if model.isDemo { DemoBadge() }
                    Spacer()
                    Button { model.takeScreenshot() } label: { Label(L("Screenshot"), systemImage: "camera.viewfinder") }
                        .buttonStyle(SoftButtonStyle())
                        .help(L("A picture of what is chosen, with the same styles as a video"))
                        .accessibilityIdentifier("screenshot")
                }
                if !model.library.interrupted.isEmpty { RecoveryBanner() }
                HStack(spacing: Tokens.Space.m) {
                    ForEach(CaptureMode.main) { mode in
                        ModeCard(mode: mode, isSelected: model.settings.values.mode == mode) { choose(mode) }
                    }
                }
                HStack(spacing: Tokens.Space.s) {
                    ForEach([CaptureMode.camera, .audio]) { mode in
                        Button { choose(mode) } label: { Label(mode.title, systemImage: mode.symbol) }
                            .buttonStyle(SoftButtonStyle(isSelected: model.settings.values.mode == mode))
                            .help(mode.explanation)
                            .accessibilityIdentifier("mode.\(mode.rawValue)")
                    }
                    Spacer()
                    if CaptureMode.main.contains(model.settings.values.mode) { CaptureOptions() }
                }
                TargetStrip()
                VStack(spacing: Tokens.Space.l) {
                    SourceToggles()
                    Divider()
                    RecordRow()
                    if !model.settings.values.setups.isEmpty { SetupStrip().transition(.opacity) }
                }
                .padding(Tokens.Space.l)
                .card()
                RecentStrip()
            }
            .padding(Tokens.Space.xl)
        }
        .scrollIndicators(.never)
        .sheet(isPresented: $model.isPicking) { TargetPicker().environment(model).environment(LanguageManager.shared) }
        .onAppear { model.updateSources() }
        .task {
            await model.catalog.refresh(demo: model.isDemo)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.catalog.refresh(demo: model.isDemo) }
            model.updateSources()
        }
        .onChange(of: model.settings.values.mode) { model.updateSources() }
    }

    private func choose(_ mode: CaptureMode) {
        model.settings.values.mode = mode
        if (mode == .window && model.chosenWindow == nil) || (mode == .app && model.chosenApp == nil) { model.isPicking = true }
    }
}

// MARK: - What is chosen

private struct TargetStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.settings.values.mode {
        case .display:
            let displays = model.catalog.displays
            HStack(spacing: Tokens.Space.m) {
                ForEach(displays) { display in
                    let isChosen = (model.chosenDisplay ?? displays.first?.id) == display.id
                    Button { model.chosenDisplay = display.id } label: {
                        chip(image: display.image, title: display.name, detail: pixels(display.frame.size, scale: display.scale), isChosen: isChosen)
                    }
                    .buttonStyle(CardPress())
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
        case .window:
            chosen(image: model.chosenWindow?.image, icon: model.chosenWindow?.icon, title: model.chosenWindow?.appName ?? L("No window chosen"),
                   detail: model.chosenWindow?.title ?? L("Choose one from the windows that are open"), action: L("Choose a window…")) { model.isPicking = true }
        case .app:
            chosen(image: nil, icon: model.chosenApp?.icon, title: model.chosenApp?.name ?? L("No app chosen"),
                   detail: model.chosenApp.map { $0.windows == 1 ? L("1 window") : L("%lld windows", $0.windows) } ?? L("Choose one from the apps that are open"), action: L("Choose an app…")) { model.isPicking = true }
        case .area:
            let area = model.settings.values.lastArea
            chosen(image: nil, icon: NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil), title: area.map { "\(Int($0.rect.width)) × \(Int($0.rect.height))" } ?? L("No area drawn yet"),
                   detail: L("Drawn on the screen when you press Record"), action: L("Draw the area…")) { model.chooseArea(thenRecord: false) }
        case .camera:
            CameraPreviewCard()
        case .audio:
            EmptyView()
        }
    }

    private func pixels(_ size: CGSize, scale: CGFloat) -> String { "\(Int(size.width * scale)) × \(Int(size.height * scale))" }

    private func chip(image: CGImage?, title: String, detail: String, isChosen: Bool) -> some View {
        HStack(spacing: Tokens.Space.m) {
            ZStack {
                RoundedRectangle(cornerRadius: Tokens.Radius.small).fill(Tokens.Palette.well)
                if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() } else { Image(systemName: "display").foregroundStyle(Tokens.Palette.secondary) }
            }
            .frame(width: 92, height: 56).clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.small))
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(title).font(Tokens.Typography.strong).lineLimit(1)
                Text(detail).font(Tokens.Typography.caption).monospacedDigit().foregroundStyle(Tokens.Palette.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").foregroundStyle(isChosen ? Tokens.Palette.lens : Tokens.Palette.stroke)
        }
        .padding(Tokens.Space.s)
        .frame(maxWidth: 340)
        .card(radius: Tokens.Radius.medium)
        .contentShape(Rectangle())
    }

    private func chosen(image: CGImage?, icon: NSImage?, title: String, detail: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: Tokens.Space.m) {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit().frame(width: 92, height: 56).clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.small))
            }
            if let icon { Image(nsImage: icon).resizable().scaledToFit().frame(width: 28, height: 28).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(title).font(Tokens.Typography.strong).lineLimit(1)
                Text(detail).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).lineLimit(1)
            }
            Spacer()
            Button(action, action: perform).buttonStyle(SoftButtonStyle()).accessibilityIdentifier("chooseTarget")
        }
        .padding(Tokens.Space.m)
        .card(radius: Tokens.Radius.medium)
    }
}

private struct CameraPreviewCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack {
            Spacer()
            Group {
                if model.isDemo || Permissions.shared.isGranted(.camera) {
                    CameraPicture(feed: model.isDemo ? nil : model.recorder.camera, mirrored: model.settings.values.bubble.mirrored)
                } else {
                    VStack(spacing: Tokens.Space.s) {
                        Text(Permission.camera.reason).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary)
                        Button(L("Allow the camera")) { Task { if await Permissions.shared.request(.camera) { model.updateSources() } } }.buttonStyle(SoftButtonStyle())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Tokens.Palette.well)
                }
            }
            .frame(width: 320, height: 200)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.large, style: .continuous))
            Spacer()
        }
    }
}

/// Desktop icons, apps to leave out and the countdown, without going to Settings.
private struct CaptureOptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let mode = settings.values.mode
        Menu {
            Picker(L("Countdown"), selection: $settings.values.countdown) {
                ForEach([0, 3, 5, 10], id: \.self) { Text($0 == 0 ? L("No countdown") : L("%lld seconds", $0)).tag($0) }
            }
            if mode == .display || mode == .area {
                Toggle(L("Hide desktop icons"), isOn: $settings.values.hidesDesktopIcons)
                Menu(L("Leave apps out of the recording")) {
                    ForEach(model.catalog.apps) { app in
                        Toggle(app.name, isOn: Binding { settings.values.excludedApps.contains(app.bundleID) } set: { isOut in
                            settings.values.excludedApps.removeAll { $0 == app.bundleID }
                            if isOut { settings.values.excludedApps.append(app.bundleID) }
                        })
                    }
                    if !settings.values.excludedApps.isEmpty {
                        Divider()
                        Button(L("Include every app")) { settings.values.excludedApps = [] }
                    }
                }
            }
        } label: {
            Label(L("Options"), systemImage: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

// MARK: - Sources

/// Camera, microphone and system sound: on, off and which device, in one place.
struct SourceToggles: View {
    @Environment(AppModel.self) private var model
    @State private var cameras: [DeviceItem] = []
    @State private var microphones: [DeviceItem] = []

    var body: some View {
        @Bindable var settings = model.settings
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Tokens.Space.m) { rows(settings) }
            VStack(spacing: Tokens.Space.s) { rows(settings) }
        }
        .task { load() }
        .onReceive(NotificationCenter.default.publisher(for: .AVCaptureDeviceWasConnected)) { _ in load() }
        .onReceive(NotificationCenter.default.publisher(for: .AVCaptureDeviceWasDisconnected)) { _ in load() }
    }

    private func load() {
        guard !model.isDemo else {
            cameras = [DeviceItem(id: "demo", name: L("Demo camera"))]
            microphones = [DeviceItem(id: "demo", name: L("Demo microphone"))]
            return
        }
        cameras = DeviceItem.cameras
        microphones = DeviceItem.microphones
    }

    @ViewBuilder private func rows(_ settings: AppSettings) -> some View {
        let mode = settings.values.mode
        if mode != .camera, mode != .audio {
            source("video.fill", "video.slash.fill", L("Camera"), isOn: settings.values.camera, devices: cameras, chosen: settings.values.cameraID, identifier: "source.camera") { on in
                toggle(.camera, on) { settings.values.camera = $0 }
            } choose: { settings.values.cameraID = $0; model.updateSources() } meter: { EmptyView() }
        }
        source("mic.fill", "mic.slash.fill", L("Microphone"), isOn: settings.values.microphone, devices: microphones, chosen: settings.values.microphoneID, identifier: "source.microphone") { on in
            toggle(.microphone, on) { settings.values.microphone = $0 }
        } choose: { settings.values.microphoneID = $0; model.updateSources() } meter: {
            if settings.values.microphone { LiveMeter() }
        }
        source("speaker.wave.2.fill", "speaker.slash.fill", L("System sound"), isOn: settings.values.systemAudio, devices: [], chosen: nil, identifier: "source.system") { settings.values.systemAudio = $0 } choose: { _ in } meter: { EmptyView() }
    }

    private func toggle(_ permission: Permission, _ on: Bool, apply: @escaping (Bool) -> Void) {
        guard on, !model.isDemo else {
            apply(on)
            return model.updateSources()
        }
        // Asked for here, at the moment it is turned on, and never before.
        Task {
            apply(await Permissions.shared.request(permission))
            model.updateSources()
        }
    }

    private func source(_ symbol: String, _ off: String, _ title: String, isOn: Bool, devices: [DeviceItem], chosen: String?, identifier: String,
                        toggle: @escaping (Bool) -> Void, choose: @escaping (String?) -> Void, @ViewBuilder meter: () -> some View) -> some View {
        let isCamera = identifier == "source.camera"
        let state = isOn ? (isCamera ? L("Camera on") : L("On")) : (isCamera ? L("Camera off") : L("Off"))
        return HStack(spacing: Tokens.Space.s) {
            Button { toggle(!isOn) } label: {
                Image(systemName: isOn ? symbol : off).font(.system(size: 14, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(isOn ? Tokens.Palette.onAccent : Tokens.Palette.secondary)
                    .frame(width: 34, height: 34)
                    .background(isOn ? Tokens.Palette.lens : Tokens.Palette.well, in: Circle())
            }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityLabel(title)
            .accessibilityValue(state)
            .accessibilityIdentifier(identifier)
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(title).font(Tokens.Typography.strong).lineLimit(1)
                if isOn, !devices.isEmpty {
                    Menu(devices.first { $0.id == chosen }?.name ?? devices[0].name) {
                        ForEach(devices) { device in Button(device.name) { choose(device.id) } }
                    }
                    .menuStyle(.borderlessButton).font(Tokens.Typography.caption).fixedSize(horizontal: false, vertical: true).accessibilityLabel(L("Device"))
                } else {
                    Text(state).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary)
                }
                meter()
            }
            Spacer(minLength: 0)
        }
        .frame(minWidth: 150, maxWidth: .infinity)
        .animation(Tokens.Motion.quick, value: isOn)
    }
}

/// Reads the real level fifteen times a second, only while it is on screen.
struct LiveMeter: View {
    @Environment(AppModel.self) private var model
    @State private var level = 0.0

    var body: some View {
        LevelMeter(level: level).task {
            let start = Date()
            while !Task.isCancelled {
                let new = model.isDemo ? DemoSource.microphoneLevel(at: Date().timeIntervalSince(start)) : model.recorder.microphone.level
                let rounded = (new * 12).rounded() / 12
                if rounded != level { level = rounded }
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
    }
}

// MARK: - Record

private struct RecordRow: View {
    @Environment(AppModel.self) private var model
    @State private var isPressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        HStack(spacing: Tokens.Space.l) {
            Button {
                withAnimation(Tokens.Motion.adaptive(Tokens.Motion.elastic, reduceMotion)) { isPressed = true }
                model.record()
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    isPressed = false
                }
            } label: {
                HStack(spacing: Tokens.Space.s) {
                    ZStack {
                        Circle().strokeBorder(Tokens.Palette.onAccent, lineWidth: 2.5).frame(width: isPressed ? 14 : 22, height: isPressed ? 14 : 22)
                        Circle().fill(Tokens.Palette.onAccent).frame(width: 10, height: 10)
                    }
                    .frame(width: 24, height: 24)
                    Text(L("Record")).font(Tokens.Typography.title)
                }
                .foregroundStyle(Tokens.Palette.onAccent)
                .padding(.horizontal, Tokens.Space.xl)
                .frame(height: Tokens.Size.recordButton)
                .background(Tokens.Palette.record, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(CardPress())
            .background { BreathingRing(isActive: !reduceMotion && activity != .inactive && !model.recorder.isActive) }
            .disabled(model.recorder.isActive)
            .accessibilityLabel(L("Record"))
            .accessibilityHint(summary)
            .accessibilityIdentifier("record")
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(summary).font(Tokens.Typography.strong).lineLimit(2).accessibilityIdentifier("summary")
                Text(L("%@ starts and finishes from anywhere", HotKeyAction.record.current.display)).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary)
            }
            Spacer()
            SaveSetupButton()
        }
    }

    private var summary: String {
        let values = model.settings.values
        var parts = [values.mode.title]
        switch values.mode {
        case .display: if model.catalog.displays.count > 1, let target = model.target { parts.append(target.name) }
        case .window: parts.append(model.chosenWindow?.appName ?? L("to be chosen"))
        case .app: parts.append(model.chosenApp?.name ?? L("to be chosen"))
        case .area: if let area = values.lastArea { parts.append("\(Int(area.rect.width)) × \(Int(area.rect.height))") }
        case .camera, .audio: break
        }
        if CaptureMode.main.contains(values.mode) { parts.append(L("%lld fps", values.frameRate)) }
        if values.camera, CaptureMode.main.contains(values.mode) { parts.append(L("Camera")) }
        if values.microphone { parts.append(L("Microphone")) }
        if values.systemAudio { parts.append(L("System sound")) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Setups

/// Ways of recording that were given a name. One click brings everything back.
private struct SetupStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let setups = model.settings.values.setups
        HStack(spacing: Tokens.Space.m) {
            Text(L("Setups")).font(Tokens.Typography.strong).foregroundStyle(Tokens.Palette.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: Tokens.Space.s) {
                    ForEach(setups) { setup in
                        Button { withAnimation(Tokens.Motion.quick) { model.use(setup) } } label: { Label(setup.name, systemImage: setup.mode.symbol) }
                            .buttonStyle(SoftButtonStyle(isSelected: model.settings.values.isUsing(setup)))
                            .help(setup.explanation)
                            .accessibilityHint(setup.explanation)
                            .contextMenu {
                                Button(L("Replace with what is chosen now")) { model.settings.values.save(setupNamed: setup.name) }
                                Button(L("Delete"), role: .destructive) { withAnimation(Tokens.Motion.spring) { model.settings.values.setups.removeAll { $0.id == setup.id } } }
                            }
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct SaveSetupButton: View {
    @Environment(AppModel.self) private var model
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        Button { name = ""; isNaming = true } label: { Label(L("Save this setup"), systemImage: "bookmark") }
            .buttonStyle(SoftButtonStyle())
            .fixedSize()
            .help(L("Keeps the source, the camera, the sound, the quality and the countdown under a name"))
            .accessibilityIdentifier("saveSetup")
            .popover(isPresented: $isNaming, arrowEdge: .bottom) {
                HStack {
                    TextField(L("Name"), text: $name).textFieldStyle(.roundedBorder).frame(width: 180).onSubmit(save)
                    Button(L("Save"), action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(Tokens.Space.m)
            }
    }

    private func save() {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        withAnimation(Tokens.Motion.spring) { model.settings.values.save(setupNamed: name) }
        isNaming = false
    }
}

extension SavedSetup {
    @MainActor var explanation: String {
        var parts = [mode.title]
        if CaptureMode.main.contains(mode) { parts.append(L("%lld fps", frameRate)) }
        if camera, CaptureMode.main.contains(mode) { parts.append(L("Camera")) }
        if microphone { parts.append(L("Microphone")) }
        if systemAudio { parts.append(L("System sound")) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Recent

private struct RecentStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recent = Array(model.library.items.sorted { $0.project.createdAt > $1.project.createdAt }.prefix(6))
        if !recent.isEmpty || model.isPreparingDemo {
            VStack(alignment: .leading, spacing: Tokens.Space.m) {
                HStack {
                    Text(L("Latest recordings")).font(Tokens.Typography.headline)
                    if model.isPreparingDemo { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(L("See all")) { model.section = .library }.buttonStyle(.plain).font(Tokens.Typography.strong).foregroundStyle(Tokens.Palette.lens).pointingHand()
                }
                ScrollView(.horizontal) {
                    HStack(spacing: Tokens.Space.m) {
                        ForEach(recent) { item in
                            RecordingCard(item: item, isSelected: false).frame(width: 200)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }
}

/// Recordings that were cut short, with what can be done about them.
struct RecoveryBanner: View {
    @Environment(AppModel.self) private var model
    @State private var busy: RecordingPackage?

    var body: some View {
        VStack(spacing: Tokens.Space.s) {
            ForEach(model.library.interrupted, id: \.url) { package in
                HStack(spacing: Tokens.Space.m) {
                    Image(systemName: "bandage.fill").font(.system(size: 18)).foregroundStyle(Tokens.Palette.amber)
                    VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                        Text(L("“%@” was interrupted", package.url.deletingPathExtension().lastPathComponent)).font(Tokens.Typography.strong).lineLimit(1)
                        Text(L("What reached the disk can be put back together.")).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary)
                    }
                    Spacer()
                    if busy == package { ProgressView().controlSize(.small) }
                    Button(L("Move to Trash")) { model.library.discardInterrupted(package) }.buttonStyle(SoftButtonStyle())
                    Button(L("Recover")) {
                        busy = package
                        Task {
                            do {
                                _ = try await model.library.recover(package)
                                model.show(L("The recording is back in the library"), symbol: "checkmark.circle.fill")
                            } catch { model.show(describe(error)) }
                            busy = nil
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("recover")
                }
                .disabled(busy != nil)
            }
        }
        .padding(Tokens.Space.m)
        .background(Tokens.Palette.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: Tokens.Radius.large, style: .continuous))
    }
}
