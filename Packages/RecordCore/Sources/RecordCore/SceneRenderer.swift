import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import ImageIO
import Metal

/// Draws one frame of the finished video. The preview, the export and the thumbnails all come from here.
public final class SceneRenderer: @unchecked Sendable {
    public static let shared = SceneRenderer()
    public static let colorSpace = CGColorSpace(name: CGColorSpace.itur_709)!

    public let context: CIContext
    private let lock = NSLock()
    private var cache: [String: CIImage] = [:]
    private var cacheOrder: [String] = []
    private let findPerson: (CIImage, CIContext) -> CIImage?

    /// - Parameter software: draws with the processor, for machines without a usable GPU.
    public convenience init(software: Bool = false) {
        let person = PersonMask()
        self.init(software: software, findPerson: person.mask)
    }

    init(software: Bool, findPerson: @escaping (CIImage, CIContext) -> CIImage?) {
        self.findPerson = findPerson
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .useSoftwareRenderer: software]
        if !software, let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: options)
        } else {
            context = CIContext(options: options)
        }
    }

    // MARK: Frame

    /// - Parameters:
    ///   - time: in the recording, not in the edited video.
    ///   - size: of the video, in pixels.
    public func image(_ plan: ScenePlan, at time: Double, screen: CIImage?, camera: CIImage?, size: CGSize) -> CIImage {
        image(plan, at: time, screen: screen, camera: camera, card: nil, size: size)
    }

    func image(_ plan: ScenePlan, at time: Double, screen: CIImage?, camera: CIImage?, card: CardMoment?, size: CGSize) -> CIImage {
        let canvas = CGRect(origin: .zero, size: size)
        if let card, card.opacity > 0.999 { return cardLayer(card, plan: plan, size: size).cropped(to: canvas) }
        var result = backdrop(plan, size: size)
        let frame = plan.contentFrame(in: size)

        if let screen {
            let content = content(plan, at: time, screen: screen, frame: frame, size: size)
            result = content.composited(over: result)
        }
        if let camera, let state = plan.cameraState(at: time, size: size) {
            result = cameraLayer(camera, state: state, settings: plan.project.edits.camera, figure: figure(plan, at: time), size: size).composited(over: result)
        }
        var raised = 0.0
        if let text = plan.caption(at: time) {
            let layer = captionLayer(text, style: plan.project.edits.captionStyle, size: size)
            result = layer.composited(over: result)
            if plan.project.edits.captionStyle.place == .bottom { raised = layer.extent.maxY - size.height * 0.03 }
        }
        if let key = plan.key(at: time) {
            result = keyBadge(key.text, opacity: key.opacity, size: size, raised: max(0, raised)).composited(over: result)
        }
        if let mark = watermarkLayer(plan, size: size) { result = mark.composited(over: result) }
        if let card, card.opacity > 0.001 { result = cardLayer(card, plan: plan, size: size).faded(card.opacity).composited(over: result) }
        return result.cropped(to: canvas)
    }

    /// The same picture, drawn away from the threads that tasks share: drawing makes its thread wait.
    public func picture(_ plan: ScenePlan, at time: Double, screen: CIImage?, size: CGSize) async -> CGImage? {
        try? await runBlocking { _ in self.cgImage(plan, at: time, screen: screen, size: size) }
    }

    public func cgImage(_ plan: ScenePlan, at time: Double, screen: CIImage?, camera: CIImage? = nil, size: CGSize) -> CGImage? {
        context.createCGImage(image(plan, at: time, screen: screen, camera: camera, size: size), from: CGRect(origin: .zero, size: size),
                              format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    // MARK: Content

    private func content(_ plan: ScenePlan, at time: Double, screen: CIImage, frame: CGRect, size: CGSize) -> CIImage {
        var source = screen
        if plan.rotation != 1 {
            source = source.oriented(forExifOrientation: Int32(plan.rotation))
        }
        source = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
        let extent = source.extent
        if plan.project.kind == .camera { source = separated(source, plan.project.edits.camera.backdrop, figure: figure(plan, at: time)) }
        source = redacted(source, plan: plan, time: time)

        let view = plan.viewport.viewport(at: time)
        let crop = CGRect(x: view.minX * extent.width, y: (1 - view.maxY) * extent.height,
                          width: view.width * extent.width, height: view.height * extent.height)
        let target = CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
        let scale = target.width / crop.width

        var picture = source.clampedToExtent().transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        if scale < 0.999 {
            // Lanczos keeps small text readable when the picture shrinks.
            let filter = CIFilter.lanczosScaleTransform()
            filter.inputImage = picture.cropped(to: CGRect(x: 0, y: 0, width: crop.width, height: crop.height).insetBy(dx: -8, dy: -8))
            filter.scale = Float(scale)
            filter.aspectRatio = 1
            picture = filter.outputImage ?? picture
        } else if scale > 1.001 {
            picture = picture.samplingLinear().transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        picture = picture.transformed(by: CGAffineTransform(translationX: target.minX, y: target.minY)).cropped(to: target)

        /// Content coordinates, 0...1 from the top left, to pixels in the video.
        let project = { (point: CGPoint) -> CGPoint in
            CGPoint(x: target.minX + (point.x - view.minX) / view.width * target.width,
                    y: target.maxY - (point.y - view.minY) / view.height * target.height)
        }
        let drawings = plan.drawings(at: time)
        if !drawings.isEmpty, let layer = drawingLayer(drawings, at: time, target: target, size: size, unit: target.height / view.height, project: project) {
            picture = layer.composited(over: picture)
        }
        for (item, opacity) in plan.annotations(at: time) {
            guard let layer = annotationLayer(item, contentSize: CGSize(width: target.width / view.width, height: target.height / view.height), base: target.height, project: project) else { continue }
            picture = layer.faded(opacity).cropped(to: target).composited(over: picture)
        }
        picture = pointerLayer(plan, at: time, over: picture, target: target, zoom: plan.project.usedArea.height / view.height, project: project)

        let radius = plan.project.edits.look.cornerRadius * min(target.width, target.height)
        guard radius > 0.5 else { return picture.cropped(to: target) }
        return masked(picture, rect: target, radius: radius)
    }

    private func redacted(_ image: CIImage, plan: ScenePlan, time: Double) -> CIImage {
        let extent = image.extent
        return plan.project.edits.redactions.filter { time >= $0.start && time <= $0.end }.reduce(image) { result, item in
            let rect = CGRect(x: item.rect.minX * extent.width, y: (1 - item.rect.maxY) * extent.height,
                              width: item.rect.width * extent.width, height: item.rect.height * extent.height)
                .integral.intersection(extent)
            guard !rect.isEmpty else { return result }
            let cover: CIImage
            switch item.style {
            case .solid:
                cover = CIImage(color: CIColor(cgColor: item.color.cgColor)).cropped(to: rect)
            case .blur:
                // Large blocks first, so letters do not survive, and then a blur to soften them.
                let block = max(12, min(rect.width, rect.height) / 5)
                cover = result.cropped(to: rect).clampedToExtent()
                    .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: block, kCIInputCenterKey: CIVector(x: rect.midX, y: rect.midY)])
                    .applyingGaussianBlur(sigma: block * 0.6).cropped(to: rect)
            }
            return cover.composited(over: result)
        }
    }

    private func masked(_ image: CIImage, rect: CGRect, radius: Double) -> CIImage {
        let shape = CIFilter.roundedRectangleGenerator()
        shape.extent = rect
        shape.radius = Float(radius)
        shape.color = .white
        guard let mask = shape.outputImage else { return image }
        return image.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask]).cropped(to: rect)
    }

    // MARK: Pointer

    private func pointerLayer(_ plan: ScenePlan, at time: Double, over picture: CIImage, target: CGRect, zoom: Double,
                              project: (CGPoint) -> CGPoint) -> CIImage {
        let settings = plan.project.edits.cursor
        let opacity = plan.pointerOpacity(at: time)
        guard opacity > 0.001, let pointer = plan.pointer else { return picture }
        var result = picture
        // Pixels in the video per point on the recorded screen, half way between staying the same size and growing with the zoom.
        let pointScale = target.height / (plan.project.pixelHeight * plan.project.usedArea.height / plan.project.scale) * zoom.squareRoot()

        let clicks = plan.clicks(at: time)
        if settings.clickEffect != .none {
            for click in clicks {
                let progress = click.age / ScenePlan.clickEffectTime
                let wave = settings.clickEffect == .wave
                let radius = (wave ? 8 + 26 * (1 - pow(1 - progress, 3)) : 19) * pointScale * settings.size
                let alpha = wave ? pow(1 - progress, 1.5) : 1 - smoothstep((progress - 0.55) / 0.45)
                result = ring(radius: radius, center: project(click.point), opacity: alpha * opacity, filled: wave).composited(over: result)
            }
        }

        let kind = plan.events.cursorKind(at: time)
        let position = project(pointer.position(at: time))
        // A press makes the pointer dip for an instant.
        let press = clicks.map { 1 - 0.16 * sin(.pi * clamp($0.age / 0.22, 0, 1)) }.min() ?? 1
        let side = CursorArt.height * 32 / 23 * pointScale * settings.size
        let pixels = [32, 64, 128, 256, 512].first { Double($0) >= side } ?? 512
        guard let art = cached("cursor-\(kind)-\(pixels)", { CursorArt.make(kind, pixels: pixels).map { CIImage(cgImage: $0) } }) else { return result }
        let scale = side * press / Double(pixels)
        let tip = CursorArt.hotspot(kind)
        let hotspot = CGPoint(x: tip.x * Double(pixels), y: (1 - tip.y) * Double(pixels))
        let image = art.transformed(by: CGAffineTransform(translationX: position.x, y: position.y).scaledBy(x: scale, y: scale)
            .translatedBy(x: -hotspot.x, y: -hotspot.y))
        return image.faded(opacity).composited(over: result)
    }

    private func ring(radius: Double, center: CGPoint, opacity: Double, filled: Bool) -> CIImage {
        let side = 256.0
        let image = cached("ring-\(filled)") {
            draw(width: Int(side), height: Int(side)) { context in
                let circle = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: 14, dy: 14)
                if filled {
                    context.setFillColor(CGColor(srgbRed: 1, green: 0.35, blue: 0.28, alpha: 0.28))
                    context.fillEllipse(in: circle)
                }
                context.setStrokeColor(CGColor(srgbRed: 1, green: 0.35, blue: 0.28, alpha: 0.95))
                context.setLineWidth(filled ? 14 : 22)
                context.strokeEllipse(in: circle)
            }
        }
        let scale = radius * 2 / side
        return (image ?? .empty()).transformed(by: CGAffineTransform(translationX: center.x - radius, y: center.y - radius).scaledBy(x: scale, y: scale))
            .faded(opacity)
    }

    // MARK: Drawings

    private func drawingLayer(_ drawings: [(stroke: Stroke, opacity: Double)], at time: Double, target: CGRect, size: CGSize,
                              unit: Double, project: (CGPoint) -> CGPoint) -> CIImage? {
        let image = draw(width: Int(size.width), height: Int(size.height)) { context in
            context.clip(to: target)
            StrokeArt.draw(drawings.map { item in
                let count = item.stroke.times.prefix { $0 <= time }.count
                return StrokeArt.Item(tool: item.stroke.tool, color: item.stroke.color, width: item.stroke.width * unit,
                                      points: item.stroke.points.prefix(max(1, count)).map(project), opacity: item.opacity)
            }, in: context, bounds: target)
        }
        return image
    }

    /// Drawn once, at twice its size so that a zoom does not blur it, and then only moved.
    private func annotationLayer(_ item: Annotation, contentSize: CGSize, base: Double, project: (CGPoint) -> CGPoint) -> CIImage? {
        let detail = 2.0
        let shape = CGSize(width: base * contentSize.width / contentSize.height * detail, height: base * detail)
        let scale = contentSize.height / base / detail
        let key = "note-\(item.kind)-\(item.text)-\(item.color)-\(item.size)-\(item.from)-\(item.to)-\(Int(shape.width))x\(Int(shape.height))"
        if item.kind == .text {
            guard !item.text.trimmed.isEmpty, let image = cached(key, {
                let layout = TextArt.layout(item.text, font: shape.height * 0.042 * item.size, color: item.color.readable, maximumWidth: shape.width * 0.7)
                return draw(width: Int(layout.size.width), height: Int(layout.size.height)) { TextArt.draw(layout, background: item.color.cgColor, in: $0) }
            }) else { return nil }
            let center = project(item.from)
            return image.transformed(by: CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: scale, y: scale)
                .translatedBy(x: -image.extent.width / 2, y: -image.extent.height / 2))
        }
        let width = shape.height * 0.008 * item.size, room = width * 5
        let left = min(item.from.x, item.to.x) * shape.width - room, top = min(item.from.y, item.to.y) * shape.height - room
        let bounds = CGSize(width: abs(item.from.x - item.to.x) * shape.width + room * 2, height: abs(item.from.y - item.to.y) * shape.height + room * 2)
        guard let image = cached(key, {
            draw(width: Int(bounds.width), height: Int(bounds.height)) { context in
                let points = [item.from, item.to].map { CGPoint(x: $0.x * shape.width - left, y: bounds.height - ($0.y * shape.height - top)) }
                context.setShadow(offset: CGSize(width: 0, height: -width * 0.4), blur: width * 1.6, color: CGColor(gray: 0, alpha: 0.4))
                StrokeArt.draw([.init(tool: item.kind == .arrow ? .arrow : .rectangle, color: item.color, width: width, points: points)], in: context, bounds: CGRect(origin: .zero, size: bounds))
            }
        }) else { return nil }
        let corner = project(CGPoint(x: left / shape.width, y: (top + bounds.height) / shape.height))
        return image.transformed(by: CGAffineTransform(translationX: corner.x, y: corner.y).scaledBy(x: scale, y: scale))
    }

    // MARK: Captions

    private func captionLayer(_ text: String, style: CaptionSettings, size: CGSize) -> CIImage {
        let short = min(size.width, size.height)
        guard let image = cached("caption-\(text)-\(style.size)-\(size)", {
            let layout = TextArt.layout(text, font: short * 0.04 * style.size, color: RGB(1, 1, 1), maximumWidth: size.width * 0.84)
            return draw(width: Int(layout.size.width), height: Int(layout.size.height)) {
                TextArt.draw(layout, background: CGColor(srgbRed: 0.06, green: 0.055, blue: 0.08, alpha: 0.8), in: $0)
            }
        }) else { return .empty() }
        let gap = size.height * 0.045
        return image.transformed(by: CGAffineTransform(translationX: ((size.width - image.extent.width) / 2).rounded(),
                                                       y: (style.place == .bottom ? gap : size.height - gap - image.extent.height).rounded()))
    }

    // MARK: Camera

    private func cameraLayer(_ camera: CIImage, state: ScenePlan.CameraState, settings: CameraSettings, figure: CIImage?, size: CGSize) -> CIImage {
        let camera = separated(camera, settings.backdrop, figure: figure)
        let rect = CGRect(x: state.rect.minX, y: size.height - state.rect.maxY, width: state.rect.width, height: state.rect.height)
        let extent = camera.extent
        let crop = extent.fitting(aspect: rect.width / rect.height)
        let scale = rect.width / crop.width
        var image = camera.cropped(to: crop).clampedToExtent()
        if settings.mirrored {
            image = image.transformed(by: CGAffineTransform(translationX: crop.midX * 2, y: 0).scaledBy(x: -1, y: 1))
        }
        image = image.transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale)
            .translatedBy(x: -crop.minX, y: -crop.minY)).cropped(to: rect)
        // A person without a room has no frame to round, nor one to cast a shadow.
        if settings.backdrop == .remove { return image.cropped(to: CGRect(origin: .zero, size: size)).faded(state.opacity) }
        let face = masked(image, rect: rect, radius: min(state.radius, min(rect.width, rect.height) / 2))

        let shape = CIFilter.roundedRectangleGenerator()
        shape.extent = rect
        shape.radius = Float(min(state.radius, min(rect.width, rect.height) / 2))
        shape.color = CIColor(red: 0, green: 0, blue: 0, alpha: 0.4)
        let blur = min(size.width, size.height) * 0.012
        let shadow = (shape.outputImage ?? .empty()).applyingGaussianBlur(sigma: blur).transformed(by: CGAffineTransform(translationX: 0, y: -blur * 0.7))
        return face.composited(over: shadow).cropped(to: CGRect(origin: .zero, size: size)).faded(state.opacity)
    }

    /// The outline of the drawing that stands for a person in the demo.
    private func figure(_ plan: ScenePlan, at time: Double) -> CIImage? {
        plan.project.isDemo && plan.project.edits.camera.backdrop != .keep ? DemoSource.figureMask(at: time) : nil
    }

    /// The person as they are, and the room behind them blurred or gone.
    private func separated(_ camera: CIImage, _ backdrop: CameraSettings.Backdrop, figure: CIImage?) -> CIImage {
        guard backdrop != .keep else { return camera }
        let mask = figure ?? findPerson(camera, context)
        let room = backdrop == .remove ? CIImage(color: .clear).cropped(to: camera.extent)
            : camera.clampedToExtent().applyingGaussianBlur(sigma: camera.extent.height * 0.03).cropped(to: camera.extent)
        // When nobody can be told apart, the room is the one thing that must not be seen.
        guard let mask else { return room }
        return camera.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: room, kCIInputMaskImageKey: mask])
    }

    // MARK: Keys

    private func keyBadge(_ text: String, opacity: Double, size: CGSize, raised: Double) -> CIImage {
        let height = (min(size.width, size.height) * 0.062).rounded()
        guard let image = cached("key-\(text)-\(Int(height))", { badge(text, height: height) }) else { return .empty() }
        return image.transformed(by: CGAffineTransform(translationX: ((size.width - image.extent.width) / 2).rounded(), y: (size.height * 0.055 + raised).rounded()))
            .faded(opacity)
    }

    private func badge(_ text: String, height: Double) -> CIImage? {
        let font = CTFontCreateUIFontForLanguage(.system, height * 0.5, nil) ?? CTFontCreateWithName("Helvetica" as CFString, height * 0.5, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        ]))
        let bounds = CTLineGetBoundsWithOptions(line, [])
        let width = (bounds.width + height * 0.9).rounded(.up)
        return draw(width: Int(width), height: Int(height)) { context in
            let shape = CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerWidth: height * 0.3, cornerHeight: height * 0.3, transform: nil)
            context.addPath(shape)
            context.setFillColor(CGColor(srgbRed: 0.06, green: 0.055, blue: 0.08, alpha: 0.82))
            context.fillPath()
            context.textPosition = CGPoint(x: (width - bounds.width) / 2 - bounds.minX, y: (height - bounds.height) / 2 - bounds.minY)
            CTLineDraw(line, context)
        }
    }

    // MARK: Watermark and titles

    private func watermarkLayer(_ plan: ScenePlan, size: CGSize) -> CIImage? {
        let mark = plan.project.edits.watermark, short = min(size.width, size.height)
        guard mark.isShown else { return nil }
        let layer: CIImage?
        if let name = mark.image {
            layer = logo(name, plan: plan, inside: CGSize(width: short * 0.3 * mark.size, height: short * 0.11 * mark.size))
        } else {
            layer = textLayer(mark.text.trimmed, font: short * 0.034 * mark.size, color: RGB(1, 1, 1), shadow: true, size: size)
        }
        guard let layer else { return nil }
        let gap = short * 0.035
        let x = mark.place == .topLeft || mark.place == .bottomLeft ? gap : size.width - gap - layer.extent.width
        let y = mark.place == .bottomLeft || mark.place == .bottomRight ? gap : size.height - gap - layer.extent.height
        return layer.transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded())).faded(mark.opacity)
    }

    private func logo(_ name: String, plan: ScenePlan, inside room: CGSize) -> CIImage? {
        guard let folder = plan.packageURL else { return nil }
        return cached("logo-\(plan.project.id)-\(name)-\(room)") {
            guard let source = CIImage(contentsOf: folder.appendingPathComponent(name), options: [.applyOrientationProperty: true]), !source.extent.isEmpty else { return nil }
            let scale = min(room.width / source.extent.width, room.height / source.extent.height)
            let filter = CIFilter.lanczosScaleTransform()
            filter.inputImage = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
            filter.scale = Float(scale)
            filter.aspectRatio = 1
            let bounds = CGRect(x: 0, y: 0, width: max(1, (source.extent.width * scale).rounded()), height: max(1, (source.extent.height * scale).rounded()))
            return filter.outputImage.flatMap { context.createCGImage($0, from: bounds, format: .RGBA8, colorSpace: Self.colorSpace) }.map { CIImage(cgImage: $0) }
        }
    }

    private func textLayer(_ text: String, font: Double, color: RGB, shadow: Bool = false, size: CGSize) -> CIImage? {
        guard !text.isEmpty else { return nil }
        return cached("text-\(text)-\(font)-\(color)-\(size.width)") {
            let layout = TextArt.layout(text, font: font, color: color, maximumWidth: size.width * 0.84)
            return draw(width: Int(layout.size.width), height: Int(layout.size.height)) { context in
                if shadow { context.setShadow(offset: .zero, blur: font * 0.3, color: CGColor(gray: 0, alpha: 0.65)) }
                TextArt.draw(layout, background: CGColor(gray: 0, alpha: 0), in: context)
            }
        }
    }

    /// The background of the video, quieter, with the logo, the title and the subtitle in the middle.
    private func cardLayer(_ moment: CardMoment, plan: ScenePlan, size: CGSize) -> CIImage {
        let short = min(size.width, size.height), bounds = CGRect(origin: .zero, size: size)
        let edits = plan.project.edits, look = edits.look.background
        let (scrim, ink) = Self.cardInk(look)
        let back = cached("card-\(plan.project.id)-\(look.hashValue)-\(size)") {
            let base = look.kind == .none ? CIImage(color: CIColor(cgColor: RGB(hex: 0x17151C).cgColor)).cropped(to: bounds) : background(look, packageURL: plan.packageURL, size: size)
            let veil = CIImage(color: CIColor(cgColor: scrim)).cropped(to: bounds)
            return context.createCGImage(veil.composited(over: base), from: bounds, format: .RGBA8, colorSpace: Self.colorSpace).map { CIImage(cgImage: $0) }
        } ?? CIImage(color: .black).cropped(to: bounds)

        let mark = edits.watermark
        var lines: [(image: CIImage, gap: Double, opacity: Double)] = []
        if mark.visible, let name = mark.image, let image = logo(name, plan: plan, inside: CGSize(width: short * 0.5, height: short * 0.17)) { lines.append((image, short * 0.02, 1)) }
        if let image = textLayer(moment.card.title.trimmed, font: short * 0.088, color: ink, size: size) { lines.append((image, 0, 1)) }
        if let image = textLayer(moment.card.subtitle.trimmed, font: short * 0.042, color: ink, size: size) { lines.append((image, 0, 0.78)) }

        let height = lines.reduce(0) { $0 + $1.image.extent.height + $1.gap }
        var top = (size.height + height) / 2, result = back
        for (index, line) in lines.enumerated() {
            let entrance = moment.entrance(index), extent = line.image.extent
            top -= extent.height
            result = line.image.transformed(by: CGAffineTransform(translationX: ((size.width - extent.width) / 2).rounded(), y: (top - (1 - entrance) * short * 0.03).rounded()))
                .faded(entrance * line.opacity).composited(over: result)
            top -= line.gap
        }
        return result
    }

    /// Something over the background so that text can be read, and the colour of the text.
    static func cardInk(_ background: Background) -> (scrim: CGColor, ink: RGB) {
        let colors = background.kind == .image || background.kind == .none ? [] : background.colors
        let count = Double(max(1, colors.count))
        let mean = RGB(colors.reduce(0) { $0 + $1.r } / count, colors.reduce(0) { $0 + $1.g } / count, colors.reduce(0) { $0 + $1.b } / count)
        let ink = colors.isEmpty ? RGB(1, 1, 1) : mean.readable
        return ink == RGB(1, 1, 1) ? (CGColor(gray: 0, alpha: background.kind == .none ? 0 : 0.42), ink) : (CGColor(gray: 1, alpha: 0.4), ink)
    }

    // MARK: Background

    /// The background with the shadow of the content already on it. It only changes when the look does.
    private func backdrop(_ plan: ScenePlan, size: CGSize) -> CIImage {
        let look = plan.project.edits.look
        let frame = plan.contentFrame(in: size)
        let hasPicture = plan.project.hasPicture
        let key = "backdrop-\(plan.project.id)-\(look.hashValue)-\(size)-\(frame)-\(hasPicture)"
        return cached(key) {
            var base = background(look.background, packageURL: plan.packageURL, size: size)
            if look.shadow > 0, hasPicture, look.background.kind != .none {
                let rect = CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
                let unit = min(size.width, size.height)
                for (alpha, sigma, drop) in [(0.55, 0.028, 0.022), (0.4, 0.006, 0.004)] {
                    let shape = CIFilter.roundedRectangleGenerator()
                    shape.extent = rect
                    shape.radius = Float(look.cornerRadius * min(rect.width, rect.height))
                    shape.color = CIColor(red: 0, green: 0, blue: 0, alpha: alpha * look.shadow)
                    let shadow = (shape.outputImage ?? .empty()).applyingGaussianBlur(sigma: sigma * unit)
                        .transformed(by: CGAffineTransform(translationX: 0, y: -drop * unit))
                    base = shadow.composited(over: base)
                }
            }
            // Drawn once and kept, instead of on every frame.
            let bounds = CGRect(origin: .zero, size: size)
            return context.createCGImage(base.cropped(to: bounds), from: bounds, format: .RGBA8, colorSpace: Self.colorSpace).map { CIImage(cgImage: $0) }
        } ?? CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
    }

    private func background(_ background: Background, packageURL: URL?, size: CGSize) -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        let black = CIImage(color: .black).cropped(to: bounds)
        switch background.kind {
        case .none:
            return black
        case .color:
            return CIImage(color: CIColor(cgColor: (background.colors.first ?? RGB(0, 0, 0)).cgColor)).cropped(to: bounds)
        case .gradient:
            return draw(width: Int(size.width), height: Int(size.height)) { context in
                Self.drawGradient(background, in: context, size: size)
            } ?? black
        case .image:
            guard let name = background.image, let packageURL,
                  let source = CIImage(contentsOf: packageURL.appendingPathComponent(name), options: [.applyOrientationProperty: true]) else { return black }
            let scale = max(size.width / source.extent.width, size.height / source.extent.height)
            var image = source.transformed(by: CGAffineTransform(translationX: -source.extent.midX, y: -source.extent.midY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: bounds.midX, y: bounds.midY)).cropped(to: bounds)
            if background.blur > 0 {
                image = image.clampedToExtent().applyingGaussianBlur(sigma: background.blur * min(size.width, size.height) * 0.05).cropped(to: bounds)
            }
            return image
        }
    }

    /// A gradient with two soft lights on top. Also used by the app to draw its samples.
    public static func drawGradient(_ background: Background, in context: CGContext, size: CGSize) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let colors = background.colors.isEmpty ? [RGB(0, 0, 0)] : background.colors
        let angle = background.angle * .pi / 180
        let direction = CGPoint(x: sin(angle), y: cos(angle))
        let reach = (abs(direction.x) * size.width + abs(direction.y) * size.height) / 2
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        if let gradient = CGGradient(colorsSpace: space, colors: (colors.count == 1 ? colors + colors : colors).map(\.cgColor) as CFArray, locations: nil) {
            context.drawLinearGradient(gradient, start: CGPoint(x: middle.x - direction.x * reach, y: middle.y - direction.y * reach),
                                       end: CGPoint(x: middle.x + direction.x * reach, y: middle.y + direction.y * reach),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        guard colors.count > 1, let last = colors.last, let first = colors.first else { return }
        for (color, center, alpha) in [(last, CGPoint(x: size.width * 0.82, y: size.height * 0.9), 0.5),
                                       (first, CGPoint(x: size.width * 0.12, y: size.height * 0.1), 0.6)] {
            guard let glow = CGGradient(colorsSpace: space, colors: [color.cgColor.copy(alpha: alpha)!, color.cgColor.copy(alpha: 0)!] as CFArray, locations: nil) else { continue }
            context.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: max(size.width, size.height) * 0.5, options: [])
        }
    }

    // MARK: Helpers

    private func cached(_ key: String, _ make: () -> CIImage?) -> CIImage? {
        lock.lock()
        if let image = cache[key] {
            lock.unlock()
            return image
        }
        lock.unlock()
        guard let image = make() else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = image
        while cacheOrder.count > 40 { cache[cacheOrder.removeFirst()] = nil }
        return image
    }

    private func draw(width: Int, height: Int, _ body: (CGContext) -> Void) -> CIImage? {
        guard let context = CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        body(context)
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}

private extension CIImage {
    func faded(_ opacity: Double) -> CIImage {
        guard opacity < 0.999 else { return self }
        let value = max(0, opacity)
        return applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: value)])
    }
}
