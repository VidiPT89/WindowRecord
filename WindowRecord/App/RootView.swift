import RecordCore
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings
    /// Kept outside the view: reopening the window must not play it again.
    @MainActor private static var hasShownSplash = false
    @State private var showsSplash = !hasShownSplash && (AppEnvironment.forcesSplash || (!AppEnvironment.isScratch && AppSettings.shared.values.showsSplash && !RootView.launchedAtLogin))

    /// Opened by macOS at login, not by a person.
    static let launchedAtLogin: Bool = {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }()

    private var hidesContent: Bool { showsSplash && !model.openedWithFile }

    var body: some View {
        ZStack {
            MainView()
                .opacity(hidesContent ? 0 : 1)
                .scaleEffect(hidesContent && !reduceMotion ? 0.97 : 1)
                .allowsHitTesting(!hidesContent)
                .accessibilityHidden(hidesContent)

            if let editor = model.editor {
                EditorView(editor: editor)
                    .id(editor.project.id)
                    .background(Tokens.Palette.background)
                    .transition(reduceMotion ? .opacity : .modifier(active: Hero(frame: model.heroFrame, amount: 1), identity: Hero(frame: model.heroFrame, amount: 0)))
                    .zIndex(1)
            }
            if !model.settings.values.finishedGuide, !hidesContent {
                GuideView().transition(.opacity).zIndex(2)
            }
            if hidesContent {
                SplashView {
                    withAnimation(.easeInOut(duration: 0.3)) { showsSplash = false }
                }
                .transition(.opacity)
                .zIndex(3)
            }
        }
        .coordinateSpace(name: "root")
        .background(Tokens.Palette.background.ignoresSafeArea())
        .foregroundStyle(Tokens.Palette.text)
        .tint(Tokens.Palette.lens)
        .overlay(alignment: .bottom) { toast }
        .animation(Tokens.Motion.adaptive(Tokens.Motion.hero, reduceMotion), value: model.editor?.project.id)
        .animation(Tokens.Motion.ease, value: model.settings.values.finishedGuide)
        .animation(Tokens.Motion.adaptive(Tokens.Motion.spring, reduceMotion), value: model.toast)
        .task {
            Self.hasShownSplash = true
            await model.start()
            if AppEnvironment.initialSettingsTab != nil { openSettings() }
        }
        .onChange(of: model.section) { model.updateSources() }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, ["mp4", "mov", "m4v", RecordingPackage.fileExtension].contains(url.pathExtension.lowercased()) else { return }
                    Task { @MainActor in AppModel.shared.open([url]) }
                }
            }
            return true
        }
    }

    @ViewBuilder private var toast: some View {
        if let toast = model.toast, !hidesContent {
            ToastView(toast: toast) { model.toast = nil }
                .padding(.bottom, Tokens.Space.xl)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
                .task(id: toast.id) {
                    try? await Task.sleep(for: .seconds(toast.actionTitle == nil ? 5 : 9))
                    if !Task.isCancelled, model.toast == toast { model.toast = nil }
                }
        }
    }
}

/// Grows from the thumbnail that was clicked.
private struct Hero: ViewModifier, @preconcurrency Animatable {
    let frame: CGRect?
    var amount: Double
    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        GeometryReader { geometry in
            let whole = CGRect(origin: .zero, size: geometry.size)
            let start = frame ?? whole.insetBy(dx: whole.width * 0.06, dy: whole.height * 0.06)
            let grown = CGFloat(amount)
            let scaleX: CGFloat = 1 + (start.width / max(whole.width, 1) - 1) * grown
            let scaleY: CGFloat = 1 + (start.height / max(whole.height, 1) - 1) * grown
            content
                .frame(width: whole.width, height: whole.height)
                .clipShape(RoundedRectangle(cornerRadius: 40 * amount, style: .continuous))
                .scaleEffect(x: scaleX, y: scaleY)
                .offset(x: (start.midX - whole.midX) * amount, y: (start.midY - whole.midY) * amount)
                .opacity(1 - amount * amount)
        }
        .ignoresSafeArea()
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: Tokens.Size.sidebar)
                .background { SidebarMaterial().ignoresSafeArea() }
            Divider().ignoresSafeArea()
            Group {
                switch model.section {
                case .home: HomeView()
                case .library: LibraryView()
                case .exports: ExportsView()
                }
            }
            .id(model.section)
            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: Tokens.Space.m)), removal: .opacity))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Tokens.Motion.adaptive(Tokens.Motion.spring, reduceMotion), value: model.section)
        }
    }
}

/// The translucent background macOS gives to sidebars. It turns solid with Reduce Transparency.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            HStack(spacing: Tokens.Space.s) {
                Image("Logo").resizable().frame(width: 30, height: 30)
                Text("WindowRecord").font(Tokens.Typography.headline)
            }
            .padding(.horizontal, Tokens.Space.s)
            .padding(.bottom, Tokens.Space.m)
            .accessibilityElement(children: .combine)

            ForEach(AppSection.allCases) { section in row(section) }
            Spacer()
            if model.isDemo {
                VStack(alignment: .leading, spacing: Tokens.Space.s) {
                    HStack { DemoBadge(); if model.isPreparingDemo { ProgressView().controlSize(.small) } }
                    Text(L("Everything here is a sample made by the app.")).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).fixedSize(horizontal: false, vertical: true)
                    if !AppEnvironment.isScratch {
                        Button(L("Leave demo mode")) { Task { await model.leaveDemo() } }.buttonStyle(SoftButtonStyle())
                    }
                }
                .padding(Tokens.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tokens.Palette.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: Tokens.Radius.medium, style: .continuous))
            }
            Button { openSettings() } label: {
                label(symbol: "gearshape.fill", title: L("Settings"), isSelected: false) {
                    Text("⌘,").font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .help(L("Language, appearance and everything else"))
            .accessibilityLabel(L("Settings"))
            .accessibilityIdentifier("openSettings")
        }
        .padding(Tokens.Space.m)
        .animation(Tokens.Motion.adaptive(Tokens.Motion.spring, reduceMotion), value: model.section)
    }

    private func row(_ section: AppSection) -> some View {
        Button { model.section = section } label: {
            label(symbol: section.symbol, title: section.title, isSelected: model.section == section) {
                let count = section == .library ? model.library.items.count : (section == .exports ? model.exports.pending : 0)
                if count > 0 {
                    Text("\(count)").font(Tokens.Typography.captionStrong).monospacedDigit().foregroundStyle(Tokens.Palette.secondary).contentTransition(.numericText())
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(model.section == section ? .isSelected : [])
        .accessibilityIdentifier("sidebar.\(section.rawValue)")
    }

    private func label(symbol: String, title: String, isSelected: Bool, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: Tokens.Space.s) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(isSelected ? Tokens.Palette.lens : Tokens.Palette.secondary).frame(width: 20)
            Text(title).font(isSelected ? Tokens.Typography.strong : Tokens.Typography.body).lineLimit(1)
            Spacer(minLength: Tokens.Space.xs)
            trailing()
        }
        .padding(.horizontal, Tokens.Space.s)
        .padding(.vertical, Tokens.Space.s)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Tokens.Radius.medium, style: .continuous).fill(Tokens.Palette.lens.opacity(0.14)).matchedGeometryEffect(id: "row", in: namespace)
            }
        }
        .contentShape(Rectangle())
    }
}
