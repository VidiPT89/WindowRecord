import AppKit
import AVFoundation
import RecordCore
import SwiftUI

/// A window that floats over everything without taking the keyboard from other apps.
final class OverlayPanel: NSPanel {
    var takesKeys = false

    init(frame: CGRect, level: NSWindow.Level, ignoresMouse: Bool, @ViewBuilder content: () -> some View) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = ignoresMouse
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
        let host = FirstClickHost(rootView: AnyView(content().environment(LanguageManager.shared).environment(\.locale, LanguageManager.shared.locale)))
        host.sizingOptions = []
        contentView = host
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { takesKeys }
}

/// Buttons in a floating panel answer to the first click.
private final class FirstClickHost: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Countdown

struct CountdownView: View {
    let controller: RecordingController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var number: Int { if case .countdown(let value) = controller.phase { value } else { 0 } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.42)
            VStack(spacing: Tokens.Space.xl) {
                ZStack {
                    FrameCorners(arm: 0.16, radius: 26)
                        .stroke(Tokens.Palette.paper.opacity(0.9), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .frame(width: 300, height: 300)
                    Circle().stroke(Tokens.Palette.nightRecord.opacity(0.3), lineWidth: 4).frame(width: 240, height: 240)
                    if number > 0 {
                        Text("\(number)")
                            .font(Tokens.Typography.countdown)
                            .foregroundStyle(Tokens.Palette.paper)
                            .id(number)
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .modifier(active: Focus(amount: 1), identity: Focus(amount: 0)), removal: .opacity.combined(with: .scale(scale: 0.7))))
                    }
                }
                .animation(Tokens.Motion.adaptive(.spring(response: 0.4, dampingFraction: 0.8), reduceMotion), value: number)
                HStack(spacing: Tokens.Space.m) {
                    Button(L("Start now")) { controller.skipCountdown() }.keyboardShortcut(.defaultAction)
                    Button(L("Cancel")) { controller.cancelCountdown() }.keyboardShortcut(.cancelAction)
                }
                .buttonStyle(SoftButtonStyle())
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Recording starts in %lld", number))
    }

    /// Comes into focus like a lens.
    private struct Focus: ViewModifier {
        let amount: Double
        func body(content: Content) -> some View { content.blur(radius: amount * 24).scaleEffect(1 + amount * 0.7).opacity(1 - amount) }
    }
}

/// What a demo recording records, so there is something to look at. Always labelled.
struct DemoStage: View {
    let controller: RecordingController
    let scene: DemoScene
    @State private var start = Date()

    var body: some View {
        let isPaused = controller.phase != .recording
        TimelineView(.animation(minimumInterval: 1 / 30, paused: isPaused)) { timeline in
            Canvas { context, size in
                // Paused, it waits where the recording is.
                let time = isPaused ? controller.status.elapsed : timeline.date.timeIntervalSince(start)
                context.withCGContext { DemoSource.drawScene(scene, in: $0, size: size, at: max(0, time)) }
            }
        }
        .overlay(alignment: .topTrailing) { DemoBadge().background(Tokens.Palette.night, in: Capsule()).padding(Tokens.Space.xl) }
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.large, style: .continuous))
        .onChange(of: isPaused) { if !isPaused { start = Date().addingTimeInterval(-controller.status.elapsed) } }
        .accessibilityHidden(true)
    }
}

// MARK: - Floating bar

/// Quiet on purpose: only the point, the time and the meter move.
struct FloatingBar: View {
    let controller: RecordingController
    private enum Question { case discard, restart }
    @State private var isExpanded = true
    private let staysOpen = NSWorkspace.shared.isVoiceOverEnabled || AppEnvironment.isTesting || AppEnvironment.initialScreen == "recording"
    @State private var question: Question?
    @State private var shrink: Task<Void, Never>?
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPaused: Bool { controller.phase == .paused }
    private var stays: Bool { isExpanded || controller.isDrawing || question != nil || controller.warning != nil }

    var body: some View {
        VStack(spacing: Tokens.Space.s) {
            Spacer(minLength: 0)
            if controller.isDrawing { palette.transition(.opacity.combined(with: .move(edge: .bottom))) }
            if let warning = controller.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(Tokens.Typography.captionStrong).foregroundStyle(Tokens.Palette.nightAmber)
                    .padding(.horizontal, Tokens.Space.m).padding(.vertical, Tokens.Space.s)
                    .background(Tokens.Palette.night.opacity(0.94), in: Capsule())
            }
            HStack(spacing: Tokens.Space.xs) {
                if let question { confirmation(question) } else { controls }
            }
            .padding(.horizontal, Tokens.Space.m)
            .frame(height: stays ? 48 : Tokens.Size.pill.height)
            .background(Tokens.Palette.night.opacity(0.94), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.12)) }
            .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
            .saturation(isPaused ? 0.35 : 1)
        }
        .padding(.bottom, Tokens.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .foregroundStyle(Tokens.Palette.paper)
        .environment(\.colorScheme, .dark)
        .animation(Tokens.Motion.adaptive(Tokens.Motion.spring, reduceMotion), value: stays)
        .animation(Tokens.Motion.adaptive(Tokens.Motion.spring, reduceMotion), value: controller.isDrawing)
        .animation(Tokens.Motion.ease, value: isPaused)
        .animation(Tokens.Motion.ease, value: controller.isMuted)
        .onHover { hover($0) }
        .onAppear { hover(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Recording controls"))
    }

    private func hover(_ inside: Bool) {
        shrink?.cancel()
        if inside { return isExpanded = true }
        // VoiceOver needs every control to stay where it is.
        guard !staysOpen else { return }
        shrink = Task {
            try? await Task.sleep(for: .seconds(Tokens.Motion.pillDelay))
            if !Task.isCancelled { isExpanded = false }
        }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: Tokens.Space.s) {
            Image(systemName: isPaused ? "pause.fill" : "circle.fill")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(Tokens.Palette.nightRecord)
                .contentTransition(.symbolEffect(.replace)).frame(width: 14)
            Text(Fmt.clock(controller.status.elapsed)).font(Tokens.Typography.clock)
                .accessibilityLabel(L("Recorded time")).accessibilityValue(Fmt.spoken(controller.status.elapsed))
                .accessibilityIdentifier("bar.time")
        }
        .padding(.horizontal, Tokens.Space.xs)
        // Seen even when the bar is small: a muted microphone is easy to forget.
        if controller.isMuted, !stays {
            Image(systemName: "mic.slash.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Tokens.Palette.nightAmber).accessibilityLabel(L("Microphone muted"))
        }
        if stays {
            if controller.hasMicrophone {
                button(controller.isMuted ? "mic.slash.fill" : "mic.fill", controller.isMuted ? L("Unmute the microphone") : L("Mute the microphone"),
                       tint: controller.isMuted ? Tokens.Palette.nightAmber : Tokens.Palette.paper) { controller.toggleMute() }.accessibilityIdentifier("bar.mute")
                LevelMeter(level: controller.status.microphoneLevel, bars: 8, tint: Tokens.Palette.nightSuccess).padding(.trailing, Tokens.Space.xs)
            }
            divider
            button("stop.fill", L("Finish"), tint: Tokens.Palette.nightRecord) { controller.finish() }.accessibilityIdentifier("bar.finish")
            button(isPaused ? "play.fill" : "pause.fill", isPaused ? L("Resume") : L("Pause")) { controller.togglePause() }.accessibilityIdentifier("bar.pause")
            divider
            button("flag.fill", L("Add a marker")) { controller.addMarker() }.disabled(isPaused)
            button("pencil.tip.crop.circle", L("Draw on screen"), selected: controller.isDrawing) { controller.toggleDrawing() }
            if controller.hasCamera {
                button(controller.showsCamera ? "video.fill" : "video.slash.fill", controller.showsCamera ? L("Hide the camera bubble") : L("Show the camera bubble")) { controller.showsCamera.toggle() }
            }
            divider
            button("arrow.counterclockwise", L("Start again")) { question = .restart }
            button("trash.fill", L("Discard")) { question = .discard }
        }
    }

    private var divider: some View { Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 20).padding(.horizontal, Tokens.Space.xxs) }

    private func button(_ symbol: String, _ title: String, tint: Color = Tokens.Palette.paper, selected: Bool = false, action: @escaping () -> Void) -> some View {
        IconButton(symbol: symbol, title: title, isSelected: selected, tint: tint, action: action)
    }

    @ViewBuilder private func confirmation(_ question: Question) -> some View {
        Text(question == .discard ? L("Discard this recording?") : L("Discard it and start again?")).font(Tokens.Typography.strong).padding(.horizontal, Tokens.Space.xs)
        Button(L("Keep recording")) { self.question = nil }.buttonStyle(SoftButtonStyle())
        Button(question == .discard ? L("Discard") : L("Start again")) { controller.discard(startAgain: question == .restart) }
            .buttonStyle(.plain).font(Tokens.Typography.strong).foregroundStyle(Tokens.Palette.nightAmber).padding(.horizontal, Tokens.Space.s)
    }

    private var palette: some View {
        HStack(spacing: Tokens.Space.xs) {
            ForEach(DrawingTool.allCases, id: \.self) { tool in
                button(tool.symbol, tool.title, selected: controller.tool == tool) { controller.tool = tool }
            }
            divider
            ForEach(RecordingController.inks.indices, id: \.self) { index in
                Button { controller.inkIndex = index } label: {
                    Circle().fill(Color(cgColor: RecordingController.inks[index].cgColor)).frame(width: 16, height: 16)
                        .padding(3).overlay { if controller.inkIndex == index { Circle().strokeBorder(Tokens.Palette.paper, lineWidth: 1.5) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Colour %lld", index + 1))
                .accessibilityAddTraits(controller.inkIndex == index ? .isSelected : [])
            }
            divider
            button("eraser.fill", L("Clear drawings")) { controller.clearDrawings() }
            button("checkmark", L("Done")) { controller.isDrawing = false }
        }
        .padding(.horizontal, Tokens.Space.m)
        .frame(height: 42)
        .background(Tokens.Palette.night.opacity(0.94), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.12)) }
    }
}

// MARK: - Camera bubble

/// The camera while recording. It is recorded on its own: this is only what you see of it.
@MainActor
final class CameraBubble {
    private let panel: OverlayPanel

    init(controller: RecordingController, screen: NSScreen, area: CGRect) {
        let settings = AppSettings.shared.values.bubble
        let side = max(120, min(area.width, area.height) * settings.size)
        let size = CGSize(width: settings.shape == .rectangle ? side * 4 / 3 : side, height: side)
        var frame = CGRect(x: area.minX + settings.center.x * area.width - size.width / 2, y: area.maxY - settings.center.y * area.height - size.height / 2, width: size.width, height: size.height)
        frame.origin.x = min(max(frame.minX, area.minX + 12), area.maxX - size.width - 12)
        frame.origin.y = min(max(frame.minY, area.minY + 12), area.maxY - size.height - 12)
        panel = OverlayPanel(frame: frame, level: .statusBar, ignoresMouse: false) { BubbleView(feed: controller.isDemo ? nil : controller.camera) }
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.orderFrontRegardless()
    }

    var frame: CGRect { panel.frame }
    func setVisible(_ visible: Bool) { visible ? panel.orderFrontRegardless() : panel.orderOut(nil) }
    func close() { panel.close() }
}

private struct BubbleView: View {
    let feed: DeviceFeed?
    private var settings: AppSettings { .shared }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            CameraPicture(feed: feed, mirrored: settings.values.bubble.mirrored)
                .clipShape(RoundedRectangle(cornerRadius: settings.values.bubble.shape == .circle ? side / 2 : side * 0.16, style: .continuous))
        }
        .accessibilityLabel(L("Camera"))
    }
}

/// The live camera, or the drawn figure in demo mode.
struct CameraPicture: View {
    let feed: DeviceFeed?
    var mirrored: Bool

    var body: some View {
        if let feed {
            PreviewLayer(session: feed.session, mirrored: mirrored)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 20)) { timeline in
                Canvas { context, size in
                    let scale = max(size.width / 960, size.height / 720)
                    context.translateBy(x: (size.width - 960 * scale) / 2, y: (size.height - 720 * scale) / 2)
                    context.scaleBy(x: scale, y: scale)
                    context.withCGContext { DemoSource.drawFigure(in: $0, at: timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 600)) }
                }
            }
        }
    }
}

private struct PreviewLayer: NSViewRepresentable {
    let session: AVCaptureSession
    let mirrored: Bool

    final class LayerView: NSView {
        let preview: AVCaptureVideoPreviewLayer
        init(_ session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: .zero)
            preview.videoGravity = .resizeAspectFill
            layer = preview
            wantsLayer = true
        }
        required init?(coder: NSCoder) { nil }
        override var mouseDownCanMoveWindow: Bool { true }
    }

    func makeNSView(context: Context) -> LayerView { LayerView(session) }

    func updateNSView(_ view: LayerView, context: Context) {
        guard let connection = view.preview.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = mirrored
    }
}

// MARK: - Drawing

/// A clear sheet over the recorded part of the screen. What is drawn on it is kept as data.
@MainActor
final class DrawingBoard {
    private let panel: OverlayPanel
    private let view: BoardView

    init(controller: RecordingController, area: CGRect) {
        panel = OverlayPanel(frame: area, level: .floating, ignoresMouse: true) { EmptyView() }
        view = BoardView(controller: controller)
        panel.contentView = view
    }

    func setActive(_ active: Bool) {
        panel.ignoresMouseEvents = !active
        panel.takesKeys = active
        if active {
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
        } else if view.isEmpty {
            panel.orderOut(nil)
        }
    }

    func clear() { view.clear() }
    func close() { panel.close() }

    private final class BoardView: NSView {
        private weak var controller: RecordingController?
        private var strokes: [Stroke] = []
        private var current: Stroke?

        init(controller: RecordingController) {
            self.controller = controller
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        var isEmpty: Bool { strokes.isEmpty }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

        func clear() {
            strokes = []
            current = nil
            needsDisplay = true
        }

        private func place(_ event: NSEvent) -> CGPoint {
            let point = convert(event.locationInWindow, from: nil)
            return CGPoint(x: min(max(point.x / bounds.width, 0), 1), y: min(max(point.y / bounds.height, 0), 1))
        }

        override func mouseDown(with event: NSEvent) {
            guard let controller else { return }
            let width = 5 / Double(max(200, bounds.height))
            current = Stroke(tool: controller.tool, color: RecordingController.inks[controller.inkIndex], width: width, points: [place(event)], times: [event.timestamp])
        }

        override func mouseDragged(with event: NSEvent) {
            current?.points.append(place(event))
            current?.times.append(event.timestamp)
            needsDisplay = true
        }

        override func mouseUp(with event: NSEvent) {
            guard let stroke = current else { return }
            current = nil
            // A click without moving is not a drawing.
            guard stroke.points.count > 1 else { return needsDisplay = true }
            strokes.append(stroke)
            controller?.addStroke(stroke)
            needsDisplay = true
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { controller?.isDrawing = false } else { super.keyDown(with: event) }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            // Almost invisible, but enough for macOS to send the clicks here.
            context.setFillColor(CGColor(gray: 0, alpha: 0.004))
            context.fill(bounds)
            let size = bounds.size
            StrokeArt.draw((strokes + [current].compactMap { $0 }).map { stroke in
                StrokeArt.Item(tool: stroke.tool, color: stroke.color, width: stroke.width * size.height,
                               points: stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
            }, in: context, bounds: bounds)
        }
    }
}

// MARK: - Flight

/// A picture that travels across the screen: the window folding into the bar, the last frame landing in the library.
@MainActor
enum Flight {
    static func run(_ image: NSImage, from start: CGRect, to end: CGRect) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !AppEnvironment.isTesting else { return }
        let panel = OverlayPanel(frame: start, level: .floating, ignoresMouse: true) {
            Image(nsImage: image).resizable().clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.medium, style: .continuous))
        }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.34
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { panel.close() }
        }
    }

    static func snapshot(_ window: NSWindow) -> NSImage? {
        guard let view = window.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: picture)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(picture)
        return image
    }
}
