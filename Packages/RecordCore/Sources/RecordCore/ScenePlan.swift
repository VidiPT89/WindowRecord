import CoreGraphics
import Foundation

/// Everything the renderer needs to know about a recording, prepared once and then only read.
/// The picture depends on this and on the time, and on nothing else.
public final class ScenePlan: Sendable {
    public let project: Project
    public let events: EventTrack
    /// Location of the package, to find the background picture.
    public let packageURL: URL?
    public let pointer: PointerPath?
    public let viewport: ViewportPath
    /// EXIF orientation an imported video needs to stand upright.
    let rotation: Int
    let removedDrawings: Set<UUID>

    /// - Parameter reusing: a previous plan of the same recording, so the pointer is not worked out again.
    public init(project: Project, events: EventTrack, packageURL: URL? = nil, rotation: Int = 1, reusing: ScenePlan? = nil) {
        self.project = project
        self.events = events
        self.packageURL = packageURL
        self.rotation = rotation
        removedDrawings = Set(project.edits.removedDrawings)
        let smoothing = project.edits.cursor.smoothing
        if let reusing, reusing.project.id == project.id, reusing.project.edits.cursor.smoothing == smoothing,
           reusing.project.duration == project.duration {
            pointer = reusing.pointer
        } else {
            pointer = PointerPath(events: events, duration: project.duration, smoothing: smoothing)
        }
        viewport = ViewportPath(blocks: project.edits.zooms, base: Self.baseViewport(project), area: project.usedArea,
                                duration: project.duration, pointer: pointer)
    }

    /// Where the content goes in a video of `size`, from the top left.
    public func contentFrame(in size: CGSize) -> CGRect {
        let edits = project.edits
        let inset = edits.look.padding * min(size.width, size.height)
        let area = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
        guard edits.canvas.framing == .fit || edits.canvas.aspect == .original else { return area }
        return area.fitting(aspect: project.usedAspect)
    }

    private static func baseViewport(_ project: Project) -> CGSize {
        let canvas = project.edits.canvas
        guard canvas.framing == .follow, let ratio = canvas.aspect.ratio, project.pixelHeight > 0 else { return CGSize(width: 1, height: 1) }
        let inset = project.edits.look.padding * 2
        let wide = ratio >= 1
        // The same padding on every side changes the shape of what is left.
        let width = wide ? ratio - inset : ratio - inset * ratio, height = wide ? 1 - inset : 1 - inset * ratio
        let target = width / height, source = project.usedAspect
        return source > target ? CGSize(width: target / source, height: 1) : CGSize(width: 1, height: source / target)
    }

    // MARK: Camera

    struct CameraState: Equatable {
        /// From the top left, in the units of the video.
        var rect: CGRect
        var radius: Double
        var opacity: Double
    }

    /// Where the camera is at a source time, moving smoothly between its layouts.
    func cameraState(at time: Double, size: CGSize) -> CameraState? {
        let camera = project.edits.camera
        guard project.media.camera != nil else { return nil }
        let normal = bubble(camera, size: size)
        let hidden = CameraState(rect: normal.rect.insetBy(dx: normal.rect.width * 0.2, dy: normal.rect.height * 0.2),
                                 radius: normal.radius * 0.6, opacity: 0)
        let resting = camera.visible ? normal : hidden
        var state = resting
        for block in project.edits.cameraBlocks where time >= block.start && time <= block.end {
            let target = block.mode == .hidden ? hidden : featured(size: size)
            let ramp = min(0.45, (block.end - block.start) / 2)
            let amount = smoothstep(min(time - block.start, block.end - time) / max(ramp, 0.001))
            state = CameraState(rect: CGRect(x: lerp(resting.rect.minX, target.rect.minX, amount),
                                             y: lerp(resting.rect.minY, target.rect.minY, amount),
                                             width: lerp(resting.rect.width, target.rect.width, amount),
                                             height: lerp(resting.rect.height, target.rect.height, amount)),
                                radius: lerp(resting.radius, target.radius, amount),
                                opacity: lerp(resting.opacity, target.opacity, amount))
        }
        return state.opacity > 0.001 ? state : nil
    }

    private func bubble(_ camera: CameraSettings, size: CGSize) -> CameraState {
        let side = camera.size * min(size.width, size.height)
        let box = CGSize(width: camera.shape == .rectangle ? side * 4 / 3 : side, height: side)
        // Without the room there is no bubble either, and the person can stand on the edge of the video.
        let isCutOut = camera.backdrop == .remove
        let margin = isCutOut ? 0 : min(size.width, size.height) * 0.02
        let center = CGPoint(x: clamp(camera.center.x * size.width, box.width / 2 + margin, size.width - box.width / 2 - margin),
                             y: clamp(camera.center.y * size.height, box.height / 2 + margin, size.height - box.height / 2 - margin))
        return CameraState(rect: CGRect(x: center.x - box.width / 2, y: center.y - box.height / 2, width: box.width, height: box.height),
                           radius: isCutOut ? 0 : (camera.shape == .circle ? side / 2 : side * 0.16), opacity: 1)
    }

    private func featured(size: CGSize) -> CameraState {
        let frame = contentFrame(in: size)
        return CameraState(rect: frame, radius: project.edits.camera.backdrop == .remove ? 0 : project.edits.look.cornerRadius * min(frame.width, frame.height), opacity: 1)
    }

    // MARK: Pointer and keys

    struct Click { var point: CGPoint; var age: Double }

    static let clickEffectTime = 0.55

    func clicks(at time: Double) -> [Click] {
        events.clicks.filter { time >= $0.t && time - $0.t < Self.clickEffectTime }.map { Click(point: $0.p, age: time - $0.t) }
    }

    /// How visible the pointer is: it fades away after a while without moving, when asked to.
    func pointerOpacity(at time: Double) -> Double {
        guard project.edits.cursor.visible, let pointer else { return 0 }
        guard project.edits.cursor.hideWhenIdle else { return 1 }
        return 1 - smoothstep((pointer.idleTime(at: time) - 1.5) / 0.3)
    }

    static let keyTime = 1.4

    func key(at time: Double) -> (text: String, opacity: Double)? {
        guard project.edits.showsKeys, let key = events.keys.last(where: { $0.t <= time }), time - key.t < Self.keyTime else { return nil }
        let age = time - key.t
        return (key.keys, min(1, age / 0.08) * min(1, (Self.keyTime - age) / 0.25))
    }

    func caption(at time: Double) -> String? {
        let edits = project.edits
        guard edits.captionStyle.visible else { return nil }
        let text = edits.captions.last { time >= $0.start && time < $0.end }?.text.trimmed
        return text?.isEmpty == false ? text : nil
    }

    func annotations(at time: Double) -> [(item: Annotation, opacity: Double)] {
        project.edits.annotations.compactMap { item in
            let opacity = item.opacity(at: time, isStill: project.kind == .image)
            return opacity > 0.001 ? (item, opacity) : nil
        }
    }

    func drawings(at time: Double) -> [(stroke: Stroke, opacity: Double)] {
        guard project.edits.showsDrawings else { return [] }
        return events.drawings.compactMap { drawing in
            guard !removedDrawings.contains(drawing.id), time >= drawing.stroke.start else { return nil }
            let opacity = drawing.end.map { 1 - clamp((time - $0) / 0.25, 0, 1) } ?? 1
            return opacity > 0 ? (drawing.stroke, opacity) : nil
        }
    }
}
