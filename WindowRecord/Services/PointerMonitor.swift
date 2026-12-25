import AppKit
import CoreMedia
import RecordCore

/// Follows the pointer, its clicks and its shape while recording. Mouse events need no permission.
@MainActor
final class PointerMonitor {
    /// Works out where the recorded content is on screen. Used from a background queue.
    typealias Locator = @Sendable () -> CaptureGeometry?

    private let sink: any CaptureSink
    private let tracker: Tracker
    private var monitor: Any?
    private var shapeTimer: Timer?
    private var lastShape: CursorKind?
    private lazy var shapes: [(CursorKind, Data)] = [
        (CursorKind.hand, NSCursor.pointingHand), (.hand, .openHand), (.hand, .closedHand), (.text, .iBeam), (.cross, .crosshair)
    ].compactMap { kind, cursor in cursor.image.tiffRepresentation.map { (kind, $0) } }

    init(sink: any CaptureSink, locate: @escaping Locator) {
        self.sink = sink
        tracker = Tracker(sink: sink, locate: locate)
    }

    func start() {
        tracker.start()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]) { [tracker, sink] event in
            guard let location = event.cgEvent?.location, let geometry = tracker.geometry else { return }
            let isDown = event.type == .leftMouseDown || event.type == .rightMouseDown
            // The time of the event and the host clock count from the same moment.
            sink.event(RecordedEvent(t: 0, kind: isDown ? .down : .up, point: geometry.normalize(location)), at: event.timestamp)
        }
        shapeTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readShape() }
        }
    }

    func stop() {
        tracker.stop()
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        shapeTimer?.invalidate()
    }

    private func readShape() {
        // Not always available. The arrow is a safe answer.
        let image = NSCursor.currentSystem?.image.tiffRepresentation
        let shape = shapes.first { $0.1 == image }?.0 ?? .arrow
        guard shape != lastShape else { return }
        lastShape = shape
        sink.event(RecordedEvent(t: 0, kind: .cursor, cursor: shape), at: CMClockGetTime(CMClockGetHostTimeClock()).seconds)
    }

    /// Reads the position up to 120 times a second, away from the main thread.
    private final class Tracker: @unchecked Sendable {
        private let sink: any CaptureSink
        private let locate: Locator
        private let queue = DispatchQueue(label: "dev.ividi.WindowRecord.pointer", qos: .userInteractive)
        private let lock = NSLock()
        private var timer: (any DispatchSourceTimer)?
        private var current: CaptureGeometry?
        private var last: CGPoint?
        private var tick = 0

        init(sink: any CaptureSink, locate: @escaping Locator) {
            self.sink = sink
            self.locate = locate
        }

        var geometry: CaptureGeometry? { lock.withLock { current } }

        func start() {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / 120, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.read() }
            self.timer = timer
            timer.resume()
        }

        func stop() { queue.sync { timer?.cancel(); timer = nil } }

        private func read() {
            let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            // Windows are looked up thirty times a second.
            if tick % 4 == 0, let geometry = locate(), geometry != self.geometry {
                lock.withLock { current = geometry }
                sink.event(RecordedEvent(t: 0, kind: .geometry, geometry: geometry), at: now)
            }
            tick += 1
            guard let geometry, let location = CGEvent(source: nil)?.location else { return }
            let point = geometry.normalize(location)
            guard point != last else { return }
            last = point
            sink.event(RecordedEvent(t: 0, kind: .move, point: point), at: now)
        }
    }
}

/// Watches for shortcuts to show on the video. Only runs when that option is on and allowed.
@MainActor
final class KeyMonitor {
    private let sink: any CaptureSink
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init(sink: any CaptureSink) { self.sink = sink }

    func start() {
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard type == .keyDown, let info else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<KeyMonitor>.fromOpaque(info).takeUnretainedValue()
            nonisolated(unsafe) let event = event
            MainActor.assumeIsolated { monitor.read(event) }
            return Unmanaged.passUnretained(event)
        }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
                                callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func read(_ event: CGEvent) {
        let flags = event.flags
        var modifiers: KeyFilter.Modifiers = []
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        // Everything that could be typed text is dropped here, before it goes anywhere.
        guard let text = KeyFilter.display(keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
                                           character: NSEvent(cgEvent: event)?.charactersIgnoringModifiers, modifiers: modifiers) else { return }
        sink.event(RecordedEvent(t: 0, kind: .key, keys: text), at: CMClockGetTime(CMClockGetHostTimeClock()).seconds)
    }
}
