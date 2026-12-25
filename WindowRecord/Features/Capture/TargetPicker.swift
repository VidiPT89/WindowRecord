import RecordCore
import SwiftUI

/// The windows or the apps that are open, with real pictures.
struct TargetPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var highlighter = WindowHighlighter()

    private var isApps: Bool { model.settings.values.mode == .app }
    private let columns = [GridItem(.adaptive(minimum: 190), spacing: Tokens.Space.m)]

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            HStack {
                Text(isApps ? L("Choose an app") : L("Choose a window")).font(Tokens.Typography.title)
                Spacer()
                TextField(L("Search"), text: $search).textFieldStyle(.roundedBorder).frame(width: 200)
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: Tokens.Space.m) {
                    if isApps {
                        ForEach(model.catalog.apps.filter { matches($0.name) }) { app in
                            Button {
                                model.chosenApp = app
                                dismiss()
                            } label: {
                                tile(image: nil, icon: app.icon, title: app.name, detail: app.windows == 1 ? L("1 window") : L("%lld windows", app.windows))
                            }
                            .buttonStyle(CardPress())
                            .accessibilityIdentifier("target.\(app.name)")
                        }
                    } else {
                        ForEach(model.catalog.windows.filter { matches($0.appName + " " + $0.title) }) { window in
                            Button {
                                model.chosenWindow = window
                                dismiss()
                            } label: {
                                tile(image: window.image, icon: window.icon, title: window.appName, detail: window.title.isEmpty ? " " : window.title)
                            }
                            .buttonStyle(CardPress())
                            .onHover { if !model.isDemo { highlighter.show($0 ? window.frame : nil) } }
                            .accessibilityIdentifier("target.\(window.appName)")
                        }
                    }
                }
                .padding(Tokens.Space.xxs)
                if isApps ? model.catalog.apps.isEmpty : model.catalog.windows.isEmpty {
                    if model.catalog.isLoading { ProgressView().padding(Tokens.Space.xxl) } else {
                        EmptyState(symbol: "macwindow", title: L("Nothing to choose from"), message: L("Open the window you want to record. If it is already open, check the screen recording permission in Settings."))
                    }
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(SoftButtonStyle())
            }
        }
        .padding(Tokens.Space.xl)
        .frame(width: 720, height: 540)
        .background(Tokens.Palette.background)
        .foregroundStyle(Tokens.Palette.text)
        .task {
            // Windows come and go while this is open.
            while !Task.isCancelled {
                await model.catalog.refresh(demo: model.isDemo)
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onDisappear { highlighter.show(nil) }
    }

    private func matches(_ text: String) -> Bool { search.isEmpty || text.localizedStandardContains(search) }

    private func tile(image: CGImage?, icon: NSImage?, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            ZStack {
                RoundedRectangle(cornerRadius: Tokens.Radius.medium).fill(Tokens.Palette.well)
                if let image {
                    Image(decorative: image, scale: 2).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4)).padding(Tokens.Space.s)
                } else if let icon {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 56, height: 56)
                }
            }
            .frame(height: 118)
            HStack(spacing: Tokens.Space.s) {
                if image != nil, let icon { Image(nsImage: icon).resizable().scaledToFit().frame(width: 20, height: 20) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(Tokens.Typography.strong).lineLimit(1)
                    Text(detail).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).lineLimit(1)
                }
            }
        }
        .padding(Tokens.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Frames a window on the screen while its picture is under the pointer.
@MainActor
final class WindowHighlighter {
    private var panel: OverlayPanel?

    func show(_ frame: CGRect?) {
        panel?.close()
        panel = nil
        guard let frame else { return }
        let area = ScreenCoordinates.flip(frame, mainDisplayHeight: ScreenCatalog.mainHeight).insetBy(dx: -10, dy: -10)
        let new = OverlayPanel(frame: area, level: .floating, ignoresMouse: true) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tokens.Palette.nightLens.opacity(0.14)).padding(10)
                FrameCorners(arm: 0.1, radius: 14).stroke(Tokens.Palette.nightLens, style: StrokeStyle(lineWidth: 5, lineCap: .round)).padding(4)
            }
        }
        new.orderFrontRegardless()
        panel = new
    }
}
