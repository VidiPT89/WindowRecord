import AppKit
import SwiftUI

/// The icon in the menu bar. While recording it shows the time, and one click finishes.
@MainActor
final class StatusItem: NSObject {
    private let model: AppModel
    private var item: NSStatusItem?
    private let popover = NSPopover()

    init(model: AppModel) {
        self.model = model
        super.init()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuBarPanel { [weak self] in self?.popover.close() }.environment(model).environment(LanguageManager.shared))
        update()
    }

    /// Runs again whenever something it reads changes.
    private func update() {
        withObservationTracking {
            let isShown = model.settings.values.showsMenuBarIcon && !AppEnvironment.isTesting
            if isShown, item == nil {
                item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item?.button?.target = self
                item?.button?.action = #selector(click)
            } else if !isShown, let item {
                NSStatusBar.system.removeStatusItem(item)
                self.item = nil
            }
            guard let button = item?.button else { return }
            let recorder = model.recorder
            let symbol = switch recorder.phase {
            case .idle: "record.circle"
            case .paused: "pause.circle.fill"
            default: "stop.circle.fill"
            }
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: recorder.isRecording ? L("Finish recording") : "WindowRecord")
            button.imagePosition = .imageLeading
            button.title = recorder.isRecording ? " " + Fmt.clock(recorder.status.elapsed) : ""
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.toolTip = recorder.isRecording ? L("Finish recording") : "WindowRecord"
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
    }

    @objc private func click() {
        if model.recorder.isRecording { return model.recorder.finish() }
        guard let button = item?.button else { return }
        if popover.isShown { popover.close() } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

private struct MenuBarPanel: View {
    let close: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            HStack {
                Text("WindowRecord").font(Tokens.Typography.headline)
                if model.isDemo { DemoBadge() }
                Spacer()
                IconButton(symbol: "macwindow", title: L("Open WindowRecord")) { close(); model.showMainWindow(true) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.Space.s), count: 4), spacing: Tokens.Space.s) {
                ForEach(CaptureMode.main) { mode in
                    Button { start(mode) } label: {
                        VStack(spacing: Tokens.Space.xs) {
                            Image(systemName: mode.symbol).font(.system(size: 18))
                            Text(mode.title).font(Tokens.Typography.caption).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, Tokens.Space.xs)
                    }
                    .buttonStyle(SoftButtonStyle())
                    .help(mode.explanation)
                }
            }
            SourceToggles()
            let setups = model.settings.values.setups
            if !setups.isEmpty {
                Menu {
                    ForEach(setups) { setup in
                        Button { model.use(setup); start(setup.mode) } label: { Label(setup.name, systemImage: setup.mode.symbol) }
                    }
                } label: { Label(L("Record with a setup"), systemImage: "bookmark") }
            }
            let recent = Array(model.library.items.sorted { $0.project.createdAt > $1.project.createdAt }.prefix(3))
            if !recent.isEmpty {
                Divider()
                ForEach(recent) { item in
                    Button { close(); model.showMainWindow(true); model.edit(item) } label: {
                        HStack(spacing: Tokens.Space.s) {
                            Thumbnail(image: item.thumbnail, kind: item.project.kind).frame(width: 52, height: 32).clipShape(RoundedRectangle(cornerRadius: 5))
                            VStack(alignment: .leading) {
                                Text(item.project.name).font(Tokens.Typography.strong).lineLimit(1)
                                Text(Fmt.clock(item.project.edits.timeline.outputDuration)).font(Tokens.Typography.caption).monospacedDigit().foregroundStyle(Tokens.Palette.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Divider()
            HStack {
                SettingsLink { Text(L("Settings…")) }.simultaneousGesture(TapGesture().onEnded { NSApp.activate() })
                Spacer()
                Button(L("Quit")) { NSApp.terminate(nil) }
            }
            .buttonStyle(.plain)
            .font(Tokens.Typography.body)
        }
        .padding(Tokens.Space.l)
        .frame(width: Tokens.Size.menuPanel)
    }

    private func start(_ mode: CaptureMode) {
        close()
        model.settings.values.mode = mode
        if mode == .window || mode == .app {
            // These need a choice first.
            model.closeEditor()
            model.section = .home
            model.showMainWindow(true)
            model.isPicking = true
        } else {
            model.record()
        }
    }
}
