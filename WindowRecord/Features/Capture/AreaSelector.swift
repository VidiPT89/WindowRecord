import AppKit
import Observation
import RecordCore
@preconcurrency import ScreenCaptureKit
import SwiftUI

/// Darkens every display and lets an area be drawn on one of them.
@MainActor
final class AreaSelector {
    static let shared = AreaSelector()
    private var panels: [OverlayPanel] = []
    private var views: [AreaView] = []
    private var completion: ((SavedArea?) -> Void)?
    let state = AreaState()

    func begin(last: SavedArea?, completion: @escaping (SavedArea?) -> Void) {
        guard panels.isEmpty else { return }
        self.completion = completion
        state.selector = self
        let windows = Self.windowFrames()
        for screen in NSScreen.screens {
            let display = ScreenCatalog.display(screen)
            let view = AreaView(display: display, state: state, windows: windows.compactMap { frame in
                let part = frame.intersection(display.frame)
                return part.isNull || part.width < 40 || part.height < 40 ? nil : part.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            })
            let panel = OverlayPanel(frame: screen.frame, level: .screenSaver, ignoresMouse: false) { EmptyView() }
            panel.takesKeys = true
            let container = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.frame = container.bounds
            container.addSubview(view)
            let bar = NSHostingView(rootView: AreaBar(state: state, displayID: display.id).environment(LanguageManager.shared).environment(\.colorScheme, .dark))
            bar.frame = CGRect(x: (container.bounds.width - 560) / 2, y: container.bounds.height - 110, width: 560, height: 60)
            container.addSubview(bar)
            panel.contentView = container
            panels.append(panel)
            views.append(view)
            panel.orderFrontRegardless()
            if let last, last.displayID == display.id, CGRect(origin: .zero, size: display.frame.size).contains(last.rect) {
                state.displayID = display.id
                state.rect = last.rect
            }
            Task { [weak view] in view?.picture = await Self.picture(of: display.id) }
        }
        let pointer = NSEvent.mouseLocation
        let first = NSScreen.screens.firstIndex { $0.frame.contains(pointer) } ?? 0
        NSApp.activate()
        panels[first].makeKeyAndOrderFront(nil)
        panels[first].makeFirstResponder(views[first])
        redraw()
    }

    func finish(confirmed: Bool) {
        guard !panels.isEmpty else { return }
        var area: SavedArea?
        if confirmed, let id = state.displayID, let rect = state.rect, rect.width >= AreaState.minimum { area = SavedArea(displayID: id, rect: rect.integral) }
        if confirmed, area == nil { return }
        panels.forEach { $0.close() }
        panels = []
        views = []
        state.rect = nil
        state.displayID = nil
        completion?(area)
        completion = nil
    }

    func redraw() { views.forEach { $0.needsDisplay = true } }

    /// Bounds of the normal windows, from front to back. Needs no permission.
    private static func windowFrames() -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let own = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0, info[kCGWindowOwnerPID as String] as? Int32 != own, let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }

    /// For the magnifier.
    private static func picture(of id: CGDirectDisplayID) async -> CGImage? {
        guard Permissions.shared.isGranted(.screen), let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        let filter = SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == own }, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}

@MainActor @Observable
final class AreaState {
    static let minimum: CGFloat = 32
    static let ratios: [(String, Double?)] = [("", nil), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16), ("1:1", 1), ("4:3", 4.0 / 3)]
    @ObservationIgnored weak var selector: AreaSelector?
    var displayID: CGDirectDisplayID?
    /// Points, from the top left of the display.
    var rect: CGRect?
    var ratioIndex = 0 { didSet { applyRatio() } }
    var ratio: Double? { Self.ratios[ratioIndex].1 }
    fileprivate var bounds = CGRect.zero

    private func applyRatio() {
        guard let ratio, let rect else { return }
        var size = CGSize(width: rect.width, height: rect.width / ratio)
        let scale = min(1, bounds.width / size.width, bounds.height / size.height)
        size = CGSize(width: size.width * scale, height: size.height * scale)
        self.rect = CGRect(origin: rect.origin, size: size).kept(in: bounds)
        selector?.redraw()
    }
}

extension CGRect {
    /// Moved inside, without changing its size.
    func kept(in bounds: CGRect) -> CGRect {
        CGRect(x: min(max(minX, bounds.minX), max(bounds.minX, bounds.maxX - width)), y: min(max(minY, bounds.minY), max(bounds.minY, bounds.maxY - height)), width: width, height: height)
    }
}

private struct AreaBar: View {
    let state: AreaState
    let displayID: CGDirectDisplayID

    var body: some View {
        // Only on the display being used.
        if state.displayID == displayID, state.rect != nil {
            HStack(spacing: Tokens.Space.s) {
                ChoiceBar(label: L("Proportion"), options: AreaState.ratios.indices.map { .init(value: $0, title: $0 == 0 ? L("Free") : AreaState.ratios[$0].0) },
                          selection: Binding { state.ratioIndex } set: { state.ratioIndex = $0 })
                    .frame(width: 270)
                Button(L("Cancel")) { state.selector?.finish(confirmed: false) }.buttonStyle(SoftButtonStyle())
                Button(L("Use this area")) { state.selector?.finish(confirmed: true) }.buttonStyle(PrimaryButtonStyle(tint: Tokens.Palette.nightRecord))
            }
            .padding(Tokens.Space.s)
            .background(Tokens.Palette.night.opacity(0.95), in: RoundedRectangle(cornerRadius: Tokens.Radius.large, style: .continuous))
            .frame(maxWidth: .infinity)
        }
    }
}

private final class AreaView: NSView {
    private enum Drag { case new(CGPoint), move(CGPoint, CGRect), resize(CGRect, x: Int, y: Int) }

    private let display: DisplayItem
    private let state: AreaState
    private let windows: [CGRect]
    var picture: CGImage?
    private var drag: Drag?
    private var pointer: CGPoint?
    private var hovered: CGRect?

    init(display: DisplayItem, state: AreaState, windows: [CGRect]) {
        self.display = display
        self.state = state
        self.windows = windows
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Draw the area to record. The arrow keys move it, Return confirms, Escape cancels."))
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var rect: CGRect? { state.displayID == display.id ? state.rect : nil }

    private func set(_ rect: CGRect?) {
        state.displayID = display.id
        state.bounds = bounds
        state.rect = rect
        state.selector?.redraw()
    }

    // MARK: Pointer

    private func place(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(point.x, 0), bounds.width), y: min(max(point.y, 0), bounds.height))
    }

    /// Edges of windows and of the display attract the pointer. Command lets go of them.
    private func snap(_ point: CGPoint, _ event: NSEvent) -> CGPoint {
        guard !event.modifierFlags.contains(.command) else { return point }
        func nearest(_ value: CGFloat, _ edges: [CGFloat]) -> CGFloat { edges.min { abs($0 - value) < abs($1 - value) }.flatMap { abs($0 - value) < 7 ? $0 : nil } ?? value }
        return CGPoint(x: nearest(point.x, [0, bounds.width] + windows.flatMap { [$0.minX, $0.maxX] }), y: nearest(point.y, [0, bounds.height] + windows.flatMap { [$0.minY, $0.maxY] }))
    }

    private func handle(at point: CGPoint, _ rect: CGRect) -> (Int, Int)? {
        for x in -1...1 {
            for y in -1...1 where x != 0 || y != 0 {
                let handle = CGPoint(x: rect.midX + CGFloat(x) * rect.width / 2, y: rect.midY + CGFloat(y) * rect.height / 2)
                if abs(handle.x - point.x) < 10, abs(handle.y - point.y) < 10 { return (x, y) }
            }
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        pointer = place(event)
        hovered = rect == nil ? windows.first { $0.contains(pointer!) } : nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        let point = place(event)
        if let rect {
            if let (x, y) = handle(at: point, rect) { drag = .resize(rect, x: x, y: y) } else if rect.contains(point) { drag = .move(point, rect) } else { drag = .new(snap(point, event)) }
            if event.clickCount == 2, rect.contains(point) { state.selector?.finish(confirmed: true) }
        } else {
            drag = .new(snap(point, event))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = place(event)
        pointer = point
        hovered = nil
        switch drag {
        case .new(let start):
            set(shaped(from: start, to: snap(point, event)))
        case .move(let start, let rect):
            var moved = rect.offsetBy(dx: point.x - start.x, dy: point.y - start.y)
            let corner = snap(moved.origin, event)
            moved.origin = corner == moved.origin ? { let far = snap(CGPoint(x: moved.maxX, y: moved.maxY), event); return CGPoint(x: far.x - moved.width, y: far.y - moved.height) }() : corner
            set(moved.kept(in: bounds))
        case .resize(let rect, let x, let y):
            let end = snap(point, event)
            var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
            if x < 0 { minX = min(end.x, maxX - AreaState.minimum) }
            if x > 0 { maxX = max(end.x, minX + AreaState.minimum) }
            if y < 0 { minY = min(end.y, maxY - AreaState.minimum) }
            if y > 0 { maxY = max(end.y, minY + AreaState.minimum) }
            if let ratio = state.ratio {
                // The side opposite to the handle stays where it is.
                var width = maxX - minX, height = maxY - minY
                if x == 0 { width = height * ratio } else { height = width / ratio }
                let scale = min(1, (x < 0 ? maxX : bounds.width - minX) / width, (y < 0 ? maxY : bounds.height - minY) / height)
                width *= scale
                height *= scale
                if x < 0 { minX = maxX - width } else { maxX = minX + width }
                if y < 0 { minY = maxY - height } else { maxY = minY + height }
            }
            set(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        if case .new = drag, let current = rect, current.width < AreaState.minimum || current.height < AreaState.minimum { set(nil) }
        // A click on a window takes the whole window.
        if case .new(let start) = drag, rect == nil, let window = windows.first(where: { $0.contains(start) }) {
            set(window)
            if state.ratio != nil { state.ratioIndex = 0 }
        }
        drag = nil
        needsDisplay = true
    }

    private func shaped(from start: CGPoint, to end: CGPoint) -> CGRect {
        var width = end.x - start.x, height = end.y - start.y
        if let ratio = state.ratio {
            let wide = max(abs(width), abs(height) * ratio)
            let room = min(wide, width < 0 ? start.x : bounds.width - start.x, (height < 0 ? start.y : bounds.height - start.y) * ratio)
            width = width < 0 ? -room : room
            height = height < 0 ? -room / ratio : room / ratio
        }
        return CGRect(x: width < 0 ? start.x + width : start.x, y: height < 0 ? start.y + height : start.y, width: abs(width), height: abs(height))
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let resizes = event.modifierFlags.contains(.option)
        func nudge(_ dx: CGFloat, _ dy: CGFloat) {
            guard var rect else { return }
            if resizes {
                rect.size.width = min(max(rect.width + dx, AreaState.minimum), bounds.width - rect.minX)
                rect.size.height = min(max(rect.height + dy, AreaState.minimum), bounds.height - rect.minY)
                if let ratio = state.ratio { if dx != 0 { rect.size.height = rect.width / ratio } else { rect.size.width = rect.height * ratio } }
                if !bounds.contains(rect) { return }
            } else {
                rect = rect.offsetBy(dx: dx, dy: dy).kept(in: bounds)
            }
            set(rect)
        }
        switch event.keyCode {
        case 53: state.selector?.finish(confirmed: false)
        case 36, 76:
            // Without a drawing, Return starts from the middle, so the keyboard is enough.
            if rect == nil { set(CGRect(x: bounds.midX - 480, y: bounds.midY - 270, width: 960, height: 540).intersection(bounds)) } else { state.selector?.finish(confirmed: true) }
        case 123: nudge(-step, 0)
        case 124: nudge(step, 0)
        case 125: nudge(0, step)
        case 126: nudge(0, -step)
        default: super.keyDown(with: event)
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(CGColor(gray: 0, alpha: 0.5))
        context.fill(bounds)
        let blue = NSColor(hex: 0x7FA2FF)
        if let hole = rect ?? hovered {
            context.setBlendMode(.clear)
            context.fill(hole)
            context.setBlendMode(.normal)
            // Enough for macOS to keep sending the clicks here.
            context.setFillColor(CGColor(gray: 0, alpha: 0.004))
            context.fill(hole)
            context.setStrokeColor(blue.withAlphaComponent(0.6).cgColor)
            context.setLineWidth(1)
            context.stroke(hole)
            context.addPath(FrameCorners(arm: 0.08, radius: 4).path(in: hole).cgPath)
            context.setLineWidth(4)
            context.setLineCap(.round)
            context.setStrokeColor(blue.cgColor)
            context.strokePath()
        }
        if let rect {
            for x in -1...1 {
                for y in -1...1 where x != 0 || y != 0 {
                    let point = CGPoint(x: rect.midX + CGFloat(x) * rect.width / 2, y: rect.midY + CGFloat(y) * rect.height / 2)
                    context.setFillColor(CGColor(gray: 1, alpha: 1))
                    context.fillEllipse(in: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
                }
            }
            let text = "\(Int(rect.width * display.scale)) × \(Int(rect.height * display.scale)) px"
            label(text, at: CGPoint(x: rect.midX, y: rect.minY > 40 ? rect.minY - 24 : rect.minY + 24))
        } else if drag == nil {
            label(L("Drag to draw the area, or click a window. Escape cancels."), at: CGPoint(x: bounds.midX, y: 90), size: 15)
        }
        if let pointer { magnifier(context, at: pointer) }
    }

    private func label(_ text: String, at point: CGPoint, size: CGFloat = 12) {
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor.white])
        let box = string.size()
        let frame = CGRect(x: point.x - box.width / 2 - 9, y: point.y - box.height / 2 - 5, width: box.width + 18, height: box.height + 10)
        NSColor(hex: 0x0F0E13, alpha: 0.88).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8).fill()
        string.draw(at: CGPoint(x: frame.minX + 9, y: frame.minY + 5))
    }

    private func magnifier(_ context: CGContext, at point: CGPoint) {
        guard let picture else { return }
        let side: CGFloat = 112, source: CGFloat = 16
        var frame = CGRect(x: point.x + 22, y: point.y + 22, width: side, height: side)
        if frame.maxX > bounds.width { frame.origin.x = point.x - side - 22 }
        if frame.maxY > bounds.height { frame.origin.y = point.y - side - 22 }
        let scale = CGFloat(picture.width) / bounds.width
        let part = CGRect(x: (point.x - source / 2) * scale, y: (point.y - source / 2) * scale, width: source * scale, height: source * scale)
        context.saveGState()
        context.addPath(CGPath(ellipseIn: frame, transform: nil))
        context.clip()
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(frame)
        // The part near an edge can be smaller than what was asked for.
        let visible = part.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        if !visible.isNull, let crop = picture.cropping(to: visible) {
            context.interpolationQuality = .none
            let zoom = side / part.width
            let target = CGRect(x: frame.minX + (visible.minX - part.minX) * zoom, y: frame.minY + (visible.minY - part.minY) * zoom, width: visible.width * zoom, height: visible.height * zoom)
            context.translateBy(x: 0, y: target.midY * 2)
            context.scaleBy(x: 1, y: -1)
            context.draw(crop, in: target)
        }
        context.restoreGState()
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
        context.setLineWidth(2)
        context.strokeEllipse(in: frame)
        context.setLineWidth(1)
        context.setStrokeColor(NSColor(hex: 0xFF5A47).cgColor)
        context.strokeLineSegments(between: [CGPoint(x: frame.midX - 8, y: frame.midY), CGPoint(x: frame.midX + 8, y: frame.midY), CGPoint(x: frame.midX, y: frame.midY - 8), CGPoint(x: frame.midX, y: frame.midY + 8)])
    }
}
