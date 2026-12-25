import AVFoundation
import RecordCore
import SwiftUI

/// The video as it will be exported, with handles for what is selected.
struct PreviewStage: View {
    let editor: EditorModel

    var body: some View {
        GeometryReader { geometry in
            let full = editor.cropPicture == nil ? editor.edits.canvas.size(source: editor.project.pixelSize) : editor.project.pixelSize
            let room = CGSize(width: max(1, geometry.size.width - Tokens.Space.xl * 2), height: max(1, geometry.size.height - Tokens.Space.l * 2))
            let scale = full.width > 0 ? min(room.width / full.width, room.height / full.height) : 1
            let size = CGSize(width: full.width * scale, height: full.height * scale)
            ZStack {
                if let picture = editor.cropPicture {
                    CropStage(editor: editor, picture: picture, size: size).transition(.opacity)
                } else if editor.hasPicture {
                    ZStack {
                        if let still = editor.still {
                            Image(decorative: still, scale: 1).resizable()
                        } else {
                            PlayerView(player: editor.player)
                        }
                        StageOverlay(editor: editor, size: size)
                    }
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.small, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(L("Preview"))
                } else {
                    VStack(spacing: Tokens.Space.l) {
                        WaveArt(wave: editor.microphoneWave ?? editor.systemWave).frame(height: 120)
                        Text(L("Audio recording")).font(Tokens.Typography.headline).foregroundStyle(Tokens.Palette.secondary)
                    }
                    .padding(Tokens.Space.xxl)
                }
                if !editor.isReady { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Tokens.Palette.well)
    }
}

/// The whole recording, with the part that stays in the light.
private struct CropStage: View {
    let editor: EditorModel
    let picture: CGImage
    let size: CGSize
    @State private var start: CGRect?

    private struct Handle: Identifiable {
        let x: Int, y: Int
        var id: Int { x * 3 + y }
        @MainActor var title: String {
            switch (x, y) {
            case (-1, _): L("Left edge")
            case (1, _): L("Right edge")
            case (_, -1): L("Top edge")
            default: L("Bottom edge")
            }
        }
    }

    private static let handles = [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)].map { Handle(x: $0.0, y: $0.1) }

    var body: some View {
        let area = editor.project.usedArea
        let rect = CGRect(x: area.minX * size.width, y: area.minY * size.height, width: area.width * size.width, height: area.height * size.height)
        let pixels = editor.project.pixelSize
        ZStack(alignment: .topLeading) {
            Image(decorative: picture, scale: 1).resizable()
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }
            .fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
            Path { path in
                for part in [1.0 / 3, 2.0 / 3] {
                    path.move(to: CGPoint(x: rect.minX + rect.width * part, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.minX + rect.width * part, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * part))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * part))
                }
            }
            .stroke(.white.opacity(start == nil ? 0.18 : 0.45), lineWidth: 1)
            Rectangle().strokeBorder(Tokens.Palette.nightLens, lineWidth: 2).contentShape(Rectangle())
                .frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
                .gesture(drag { from, by in from.offsetBy(dx: by.width, dy: by.height).kept(in: CanvasSettings.whole) })
                .accessibilityHidden(true)
            Text(verbatim: "\(Int((area.width * pixels.width).rounded())) × \(Int((area.height * pixels.height).rounded()))")
                .font(Tokens.Typography.captionStrong).monospacedDigit().foregroundStyle(Tokens.Palette.paper)
                .padding(.horizontal, Tokens.Space.m).padding(.vertical, Tokens.Space.xs)
                .background(Tokens.Palette.night.opacity(0.85), in: Capsule())
                .position(x: rect.midX, y: rect.midY).allowsHitTesting(false)
            ForEach(Self.handles) { handle in
                let isCorner = handle.x != 0 && handle.y != 0
                Capsule().fill(.white).shadow(radius: 2)
                    .frame(width: handle.y == 0 ? 6 : (isCorner ? 13 : 26), height: handle.x == 0 ? 6 : (isCorner ? 13 : 26))
                    .padding(8).contentShape(Rectangle())
                    .position(x: rect.midX + CGFloat(handle.x) * rect.width / 2, y: rect.midY + CGFloat(handle.y) * rect.height / 2)
                    .gesture(drag { from, by in resized(from, by, handle) })
                    .accessibilityElement()
                    .accessibilityLabel(handle.title)
                    .accessibilityValue(Fmt.percent(handle.x != 0 ? (handle.x < 0 ? area.minX : area.maxX) : (handle.y < 0 ? area.minY : area.maxY)))
                    .accessibilityAdjustableAction { direction in
                        let step = direction == .increment ? 0.02 : -0.02
                        editor.crop(resized(area, CGSize(width: step, height: step), handle))
                    }
                    .accessibilityHidden(isCorner)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.small, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Crop"))
    }

    private func resized(_ from: CGRect, _ by: CGSize, _ handle: Handle) -> CGRect {
        let least = CanvasSettings.smallest(source: editor.project.pixelSize)
        var minX = from.minX, maxX = from.maxX, minY = from.minY, maxY = from.maxY
        if handle.x < 0 { minX = min(max(minX + by.width, 0), maxX - least.width) }
        if handle.x > 0 { maxX = max(min(maxX + by.width, 1), minX + least.width) }
        if handle.y < 0 { minY = min(max(minY + by.height, 0), maxY - least.height) }
        if handle.y > 0 { maxY = max(min(maxY + by.height, 1), minY + least.height) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func drag(_ make: @escaping (CGRect, CGSize) -> CGRect) -> some Gesture {
        // Measured on the window: the handle moves with the pointer.
        DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { value in
            let from = start ?? editor.project.usedArea
            start = from
            editor.crop(make(from, CGSize(width: value.translation.width / size.width, height: value.translation.height / size.height)))
        }.onEnded { _ in start = nil }
    }
}

struct WaveArt: View {
    let wave: Waveform?

    var body: some View {
        Canvas { context, size in
            guard let peaks = wave?.peaks, !peaks.isEmpty else { return }
            let count = Int(size.width / 5)
            for index in 0..<count {
                let from = index * peaks.count / count, to = max(from + 1, (index + 1) * peaks.count / count)
                let height = max(3, CGFloat(peaks[from..<min(to, peaks.count)].max() ?? 0) * size.height)
                context.fill(Path(roundedRect: CGRect(x: CGFloat(index) * 5, y: (size.height - height) / 2, width: 3, height: height), cornerRadius: 1.5), with: .color(Tokens.Palette.lens))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    final class LayerView: NSView {
        init(_ player: AVPlayer) {
            super.init(frame: .zero)
            let layer = AVPlayerLayer(player: player)
            layer.videoGravity = .resize
            self.layer = layer
            wantsLayer = true
        }
        required init?(coder: NSCoder) { nil }
    }

    func makeNSView(context: Context) -> LayerView { LayerView(player) }
    func updateNSView(_ view: LayerView, context: Context) {}
}

/// Turns places on the preview into places on the recorded content, through the zoom of the moment.
private struct StageMap {
    var frame: CGRect
    var viewport: CGRect

    @MainActor init(_ editor: EditorModel, size: CGSize) {
        frame = editor.plan.contentFrame(in: size)
        viewport = editor.plan.viewport.viewport(at: editor.playhead)
    }

    func content(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(viewport.minX + (point.x - frame.minX) / frame.width * viewport.width, 0), 1), y: min(max(viewport.minY + (point.y - frame.minY) / frame.height * viewport.height, 0), 1))
    }

    func stage(_ point: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + (point.x - viewport.minX) / viewport.width * frame.width, y: frame.minY + (point.y - viewport.minY) / viewport.height * frame.height)
    }

    func stage(_ rect: CGRect) -> CGRect {
        let a = stage(rect.origin), b = stage(CGPoint(x: rect.maxX, y: rect.maxY))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }
}

private struct StageOverlay: View {
    let editor: EditorModel
    let size: CGSize
    /// The view as it was when the drag began, so that it does not move under the hand.
    @State private var held: StageMap?
    @State private var start: CGRect?
    @State private var cameraStart: CGPoint?
    @State private var itemStart: Annotation?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture { if editor.selection == nil { editor.togglePlay() } else { editor.selection = nil } }
            if !editor.isPlaying, editor.cardPlace == nil {
                switch editor.selection {
                case .zoom(let id): if let block = editor.edits.zooms.first(where: { $0.id == id }) { aim(block) }
                case .redaction(let id): if let block = editor.edits.redactions.first(where: { $0.id == id }) { cover(block) }
                case .annotation(let id): if let item = editor.edits.annotations.first(where: { $0.id == id }) { annotation(item) }
                default: if showsCameraHandle { cameraHandle }
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: Zoom

    private func aim(_ block: ZoomBlock) -> some View {
        let map = held ?? StageMap(editor, size: size)
        let point = map.stage(block.focus)
        return ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if held == nil { held = StageMap(editor, size: size) }
                let place = (held ?? map).content(value.location)
                editor.change("aim\(block.id)") { edits in
                    guard let index = edits.zooms.firstIndex(where: { $0.id == block.id }) else { return }
                    edits.zooms[index].focus = place
                    edits.zooms[index].isManual = true
                }
            }.onEnded { _ in held = nil })
            ZStack {
                FrameCorners(arm: 0.22, radius: 10).stroke(Tokens.Palette.nightLens, style: StrokeStyle(lineWidth: 3, lineCap: .round)).frame(width: 74, height: 54)
                Circle().fill(Tokens.Palette.nightRecord).frame(width: 9, height: 9)
            }
            .shadow(color: .black.opacity(0.5), radius: 3)
            .position(point)
            .allowsHitTesting(false)
            hint(L("Click where the zoom should aim"))
        }
        .accessibilityElement()
        .accessibilityLabel(L("Aim of the zoom"))
        .accessibilityValue(L("%@ across, %@ down", Fmt.percent(block.focus.x), Fmt.percent(block.focus.y)))
        .accessibilityAdjustableAction { direction in
            editor.change("aim\(block.id)") { edits in
                guard let index = edits.zooms.firstIndex(where: { $0.id == block.id }) else { return }
                edits.zooms[index].focus.x = min(max(edits.zooms[index].focus.x + (direction == .increment ? 0.05 : -0.05), 0), 1)
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(Tokens.Typography.captionStrong).foregroundStyle(Tokens.Palette.paper)
            .padding(.horizontal, Tokens.Space.m).padding(.vertical, Tokens.Space.xs)
            .background(Tokens.Palette.night.opacity(0.8), in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, Tokens.Space.s).allowsHitTesting(false)
    }

    // MARK: Hidden parts

    private func cover(_ block: Redaction) -> some View {
        let map = StageMap(editor, size: size), rect = map.stage(block.rect)
        func update(_ new: CGRect) {
            editor.change("cover\(block.id)") { edits in
                guard let index = edits.redactions.firstIndex(where: { $0.id == block.id }) else { return }
                edits.redactions[index].rect = new
            }
        }
        func moved(_ value: DragGesture.Value) -> CGSize {
            CGSize(width: value.translation.width / map.frame.width * map.viewport.width, height: value.translation.height / map.frame.height * map.viewport.height)
        }
        return ZStack(alignment: .topLeading) {
            Rectangle().strokeBorder(Tokens.Palette.nightLens, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).background(Color.white.opacity(0.001))
                .frame(width: max(8, rect.width), height: max(8, rect.height))
                .position(x: rect.midX, y: rect.midY)
                .gesture(DragGesture().onChanged { value in
                    let from = start ?? block.rect, by = moved(value)
                    start = from
                    update(from.offsetBy(dx: by.width, dy: by.height).kept(in: CGRect(x: 0, y: 0, width: 1, height: 1)))
                }.onEnded { _ in start = nil })
            ForEach([0, 1], id: \.self) { corner in
                Circle().fill(.white).frame(width: 13, height: 13).shadow(radius: 2)
                    .position(x: corner == 0 ? rect.minX : rect.maxX, y: corner == 0 ? rect.minY : rect.maxY)
                    .gesture(DragGesture().onChanged { value in
                        let from = start ?? block.rect, by = moved(value)
                        start = from
                        var new = from
                        if corner == 0 {
                            new.origin.x = min(max(from.minX + by.width, 0), from.maxX - 0.02)
                            new.origin.y = min(max(from.minY + by.height, 0), from.maxY - 0.02)
                            new.size = CGSize(width: from.maxX - new.minX, height: from.maxY - new.minY)
                        } else {
                            new.size = CGSize(width: min(max(from.width + by.width, 0.02), 1 - from.minX), height: min(max(from.height + by.height, 0.02), 1 - from.minY))
                        }
                        update(new)
                    }.onEnded { _ in start = nil })
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Text, arrows and frames

    private func annotation(_ item: Annotation) -> some View {
        let map = StageMap(editor, size: size), from = map.stage(item.from), to = map.stage(item.to)
        func drag(_ value: DragGesture.Value, movesFrom: Bool, movesTo: Bool) {
            let first = itemStart ?? item
            itemStart = first
            var by = CGSize(width: value.translation.width / map.frame.width * map.viewport.width, height: value.translation.height / map.frame.height * map.viewport.height)
            // Both ends stop together at the edge, so the shape does not change.
            let points = (movesFrom ? [first.from] : []) + (movesTo ? [first.to] : [])
            by.width = min(max(by.width, -(points.map(\.x).min() ?? 0)), 1 - (points.map(\.x).max() ?? 0))
            by.height = min(max(by.height, -(points.map(\.y).min() ?? 0)), 1 - (points.map(\.y).max() ?? 0))
            editor.change("place\(item.id)") { edits in
                guard let index = edits.annotations.firstIndex(where: { $0.id == item.id }) else { return }
                if movesFrom { edits.annotations[index].from = CGPoint(x: first.from.x + by.width, y: first.from.y + by.height) }
                if movesTo { edits.annotations[index].to = CGPoint(x: first.to.x + by.width, y: first.to.y + by.height) }
            }
        }
        let isText = item.kind == .text
        let box = isText ? CGRect(x: from.x - 90, y: from.y - 24, width: 180, height: 48)
            : CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y)).insetBy(dx: -10, dy: -10)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).strokeBorder(Tokens.Palette.nightLens, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])).background(Color.white.opacity(0.001))
                .frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
                .gesture(DragGesture(minimumDistance: 1).onChanged { drag($0, movesFrom: true, movesTo: true) }.onEnded { _ in itemStart = nil })
                .accessibilityLabel(item.kind.title)
            if !isText {
                ForEach([true, false], id: \.self) { isFrom in
                    Circle().fill(.white).frame(width: 13, height: 13).shadow(radius: 2).position(isFrom ? from : to)
                        .gesture(DragGesture(minimumDistance: 1).onChanged { drag($0, movesFrom: isFrom, movesTo: !isFrom) }.onEnded { _ in itemStart = nil })
                        .accessibilityHidden(true)
                }
            }
        }
    }

    // MARK: Camera

    private var showsCameraHandle: Bool {
        editor.project.media.camera != nil && editor.edits.camera.visible && !editor.edits.cameraBlocks.contains { editor.playhead >= $0.start && editor.playhead < $0.end }
    }

    /// The bubble itself is dragged.
    private var cameraHandle: some View {
        let camera = editor.edits.camera
        let side = camera.size * min(size.width, size.height)
        let box = CGSize(width: camera.shape == .rectangle ? side * 4 / 3 : side, height: side)
        return Color.white.opacity(0.001)
            .frame(width: box.width, height: box.height)
            .contentShape(Rectangle())
            .position(x: camera.center.x * size.width, y: camera.center.y * size.height)
            .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                let from = cameraStart ?? camera.center
                cameraStart = from
                let halfX = box.width / 2 / size.width, halfY = box.height / 2 / size.height
                let center = CGPoint(x: min(max(from.x + value.translation.width / size.width, halfX), 1 - halfX), y: min(max(from.y + value.translation.height / size.height, halfY), 1 - halfY))
                editor.change("cameraPlace") { $0.camera.center = center }
            }.onEnded { _ in cameraStart = nil })
            .help(L("Drag to move the camera"))
            .accessibilityLabel(L("Camera"))
    }
}
