import RecordCore
import SwiftUI

/// The recording from start to end, with everything added to it.
struct TimelinePanel: View {
    let editor: EditorModel
    @State private var zoom = 1.0
    @State private var pinchStart: Double?
    @State private var width: CGFloat = 800
    static let ruler: CGFloat = 22

    private var laneWidth: CGFloat { max(200, (width - Tokens.Size.trackLabel - Tokens.Space.l * 2 - Tokens.Space.xs - Tokens.Space.s * 2) * zoom) }
    private var perSecond: CGFloat { laneWidth / max(editor.duration, 0.1) }

    private var hasDrawings: Bool { !editor.events.drawings.isEmpty }
    private var tracksHeight: CGFloat {
        let edits = editor.edits
        let extra = [editor.hasPicture, hasCamera, hasDrawings, !edits.captions.isEmpty].filter { $0 }.count + textRows.count + coverRows.count + voiceRows.count
        return Self.ruler + Tokens.Space.xs + Tokens.Size.clipTrack + CGFloat(extra) * (Tokens.Size.track + Tokens.Space.xs)
    }
    private var textRows: Rows { Rows(editor.edits.annotations.map { ($0.start, $0.end) }) }
    private var coverRows: Rows { Rows(editor.edits.redactions.map { ($0.start, $0.end) }) }
    private var voices: [BlockItem] {
        editor.edits.narrations.enumerated().map { index, voice in
            let reach = editor.timeline.reach(of: voice)
            return BlockItem(id: voice.id, start: reach.lowerBound, end: reach.upperBound, title: editor.timeline.span(of: voice) == nil ? L("Not heard") : L("Voice %lld", index + 1), selection: .narration(voice.id))
        }
    }
    private var voiceRows: Rows { Rows(voices.map { ($0.start, $0.end) }) }
    private var hasCamera: Bool { editor.project.media.camera != nil }

    var body: some View {
        VStack(spacing: Tokens.Space.xs) {
            ScrollView(.vertical) { HStack(alignment: .top, spacing: Tokens.Space.xs) {
                VStack(spacing: Tokens.Space.xs) {
                    Color.clear.frame(height: Self.ruler)
                    label("film", L("Video")).frame(height: Tokens.Size.clipTrack)
                    if editor.hasPicture { label("plus.magnifyingglass", L("Zoom")).frame(height: Tokens.Size.track) }
                    if hasCamera { label("video", L("Camera")).frame(height: Tokens.Size.track) }
                    if hasDrawings { label("scribble", L("Drawings")).frame(height: Tokens.Size.track) }
                    if !editor.edits.narrations.isEmpty { label("mic", L("Voice-over")).frame(height: voiceRows.height) }
                    if !editor.edits.captions.isEmpty { label("captions.bubble", L("Captions")).frame(height: Tokens.Size.track) }
                    if !editor.edits.annotations.isEmpty { label("textformat", L("Text and arrows")).frame(height: textRows.height) }
                    if !editor.edits.redactions.isEmpty { label("eye.slash", L("Hidden parts")).frame(height: coverRows.height) }
                }
                .frame(width: Tokens.Size.trackLabel)
                ScrollView(.horizontal) {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: Tokens.Space.xs) {
                            Ruler(editor: editor, perSecond: perSecond).frame(height: Self.ruler)
                            ClipTrack(editor: editor, perSecond: perSecond).frame(height: Tokens.Size.clipTrack)
                            if editor.hasPicture {
                                BlockTrack(editor: editor, perSecond: perSecond, items: editor.edits.zooms.map { .init(id: $0.id, start: $0.start, end: $0.end, title: "\(Fmt.number($0.scale))×", selection: .zoom($0.id)) },
                                           tint: Tokens.Palette.lens, name: L("Zoom")) { id, start, end, edits in
                                    guard let index = edits.zooms.firstIndex(where: { $0.id == id }) else { return }
                                    edits.zooms[index].start = start
                                    edits.zooms[index].end = end
                                    edits.zooms[index].isManual = true
                                } create: { editor.addZoom(at: $0) }
                                .frame(height: Tokens.Size.track)
                            }
                            if hasCamera {
                                BlockTrack(editor: editor, perSecond: perSecond, items: editor.edits.cameraBlocks.map { .init(id: $0.id, start: $0.start, end: $0.end, title: $0.mode == .featured ? L("Featured") : L("Hidden"), selection: .camera($0.id)) },
                                           tint: Tokens.Palette.success, name: L("Camera")) { id, start, end, edits in
                                    guard let index = edits.cameraBlocks.firstIndex(where: { $0.id == id }) else { return }
                                    edits.cameraBlocks[index].start = start
                                    edits.cameraBlocks[index].end = end
                                }
                                .frame(height: Tokens.Size.track)
                            }
                            if hasDrawings { DrawingTrack(editor: editor, perSecond: perSecond).frame(height: Tokens.Size.track) }
                            if !editor.edits.narrations.isEmpty {
                                BlockTrack(editor: editor, perSecond: perSecond, items: voices, tint: Tokens.Palette.success, name: L("Voice-over"), rows: voiceRows, stretches: false) { id, start, _, edits in
                                    guard let index = edits.narrations.firstIndex(where: { $0.id == id }) else { return }
                                    edits.narrations[index].start = start
                                }
                                .frame(height: voiceRows.height)
                            }
                            if !editor.edits.captions.isEmpty {
                                BlockTrack(editor: editor, perSecond: perSecond, items: editor.edits.captions.map { .init(id: $0.id, start: $0.start, end: $0.end, title: $0.text, selection: .caption($0.id)) },
                                           tint: Tokens.Palette.lens, name: L("Caption")) { id, start, end, edits in
                                    guard let index = edits.captions.firstIndex(where: { $0.id == id }) else { return }
                                    edits.captions[index].start = start
                                    edits.captions[index].end = end
                                } create: { editor.addCaption(at: $0) }
                                .frame(height: Tokens.Size.track)
                            }
                            if !editor.edits.annotations.isEmpty {
                                BlockTrack(editor: editor, perSecond: perSecond, items: editor.edits.annotations.map { .init(id: $0.id, start: $0.start, end: $0.end, title: $0.kind == .text ? $0.text : $0.kind.title, selection: .annotation($0.id)) },
                                           tint: Tokens.Palette.record, name: L("Text and arrows"), rows: textRows) { id, start, end, edits in
                                    guard let index = edits.annotations.firstIndex(where: { $0.id == id }) else { return }
                                    edits.annotations[index].start = start
                                    edits.annotations[index].end = end
                                } create: { editor.addAnnotation(.text, at: $0) }
                                .frame(height: textRows.height)
                            }
                            if !editor.edits.redactions.isEmpty {
                                BlockTrack(editor: editor, perSecond: perSecond, items: editor.edits.redactions.map { .init(id: $0.id, start: $0.start, end: $0.end, title: $0.style == .solid ? L("Solid") : L("Blur"), selection: .redaction($0.id)) },
                                           tint: Tokens.Palette.amber, name: L("Hidden part"), rows: coverRows) { id, start, end, edits in
                                    guard let index = edits.redactions.firstIndex(where: { $0.id == id }) else { return }
                                    edits.redactions[index].start = start
                                    edits.redactions[index].end = end
                                }
                                .frame(height: coverRows.height)
                            }
                        }
                        Playhead(editor: editor, perSecond: perSecond)
                    }
                    .frame(width: laneWidth)
                    .padding(.horizontal, Tokens.Space.s)
                    .coordinateSpace(name: "lane")
                }
                .fixedSize(horizontal: false, vertical: true)
                .gesture(MagnifyGesture().onChanged { value in
                    let from = pinchStart ?? zoom
                    pinchStart = from
                    zoom = min(max(from * value.magnification, 1), max(1, editor.duration / 3))
                }.onEnded { _ in pinchStart = nil })
            } }
            // With many tracks the picture keeps its room, and the tracks scroll.
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(tracksHeight, 236))
            HStack {
                Text(L("Drag the ends to trim. Double-click the zoom track to add a zoom.")).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).lineLimit(1)
                Spacer()
                Image(systemName: "minus.magnifyingglass").foregroundStyle(Tokens.Palette.secondary).accessibilityHidden(true)
                Slider(value: $zoom, in: 1...max(1.01, editor.duration / 3)).controlSize(.mini).frame(width: 110).accessibilityLabel(L("Timeline scale"))
                Image(systemName: "plus.magnifyingglass").foregroundStyle(Tokens.Palette.secondary).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Tokens.Space.l)
        .padding(.bottom, Tokens.Space.m)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Timeline"))
        .accessibilityIdentifier("timeline")
    }

    private func label(_ symbol: String, _ title: String) -> some View {
        Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Tokens.Palette.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).help(title).accessibilityLabel(title)
    }

    /// Edges that attract what is being dragged.
    @MainActor
    static func snap(_ time: Double, editor: EditorModel, perSecond: CGFloat, ignoring id: UUID? = nil) -> Double {
        let edits = editor.edits
        var edges = [0, editor.duration, editor.playhead, edits.timeline.trimStart, edits.timeline.trimEnd] + editor.flags + edits.timeline.segments.map(\.start)
        for (blockID, start, end) in edits.zooms.map({ ($0.id, $0.start, $0.end) }) + edits.cameraBlocks.map({ ($0.id, $0.start, $0.end) }) + edits.redactions.map({ ($0.id, $0.start, $0.end) }) + edits.captions.map({ ($0.id, $0.start, $0.end) }) + edits.annotations.map({ ($0.id, $0.start, $0.end) }) + edits.narrations.map({ ($0.id, $0.start, edits.timeline.reach(of: $0).upperBound) }) where blockID != id {
            edges += [start, end]
        }
        let reach = 7 / Double(perSecond)
        return edges.filter { abs($0 - time) < reach }.min { abs($0 - time) < abs($1 - time) } ?? time
    }
}

private struct Playhead: View {
    let editor: EditorModel
    let perSecond: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 11)).foregroundStyle(Tokens.Palette.record)
            Rectangle().fill(Tokens.Palette.record).frame(width: 1.5)
        }
        .frame(width: 12)
        .offset(x: CGFloat(editor.playhead) * perSecond - 6, y: 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Seconds, markers, and the place to drag the position.
private struct Ruler: View {
    let editor: EditorModel
    let perSecond: CGFloat

    var body: some View {
        Canvas { context, size in
            let step = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600].first { CGFloat($0) * perSecond >= 56 } ?? 1200
            var time = 0.0
            while time <= editor.duration {
                let x = CGFloat(time) * perSecond
                context.fill(Path(CGRect(x: x, y: size.height - 5, width: 1, height: 5)), with: .color(Tokens.Palette.secondary.opacity(0.5)))
                context.draw(Text(Fmt.clock(time, tenths: step < 1)).font(Tokens.Typography.caption).monospacedDigit().foregroundStyle(Tokens.Palette.secondary), at: CGPoint(x: x + 3, y: 7), anchor: .leading)
                time += step
            }
            for marker in editor.flags {
                let x = CGFloat(marker) * perSecond
                let tint = editor.edits.chapters.contains { $0.time == marker } ? Tokens.Palette.lens : Tokens.Palette.amber
                context.fill(Path { $0.addLines([CGPoint(x: x, y: 8), CGPoint(x: x + 9, y: 12), CGPoint(x: x, y: 16)]) }, with: .color(tint))
                context.fill(Path(CGRect(x: x - 1, y: 8, width: 1.5, height: 14)), with: .color(tint))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("lane")).onChanged { value in
            editor.pause()
            editor.seek(to: TimelinePanel.snapToMarkers(Double(value.location.x / perSecond), editor: editor, perSecond: perSecond))
        })
        .accessibilityElement()
        .accessibilityLabel(L("Position"))
        .accessibilityValue(Fmt.spoken(editor.playhead))
        .accessibilityAdjustableAction { editor.step($0 == .increment ? 1 : -1) }
    }
}

extension TimelinePanel {
    @MainActor
    static func snapToMarkers(_ time: Double, editor: EditorModel, perSecond: CGFloat) -> Double {
        editor.flags.first { abs($0 - time) < 5 / Double(perSecond) } ?? time
    }
}

private struct ClipTrack: View {
    let editor: EditorModel
    let perSecond: CGFloat

    var body: some View {
        let timeline = editor.timeline
        ZStack(alignment: .topLeading) {
            Film(editor: editor).clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.small + 2))
            ForEach(timeline.segments) { segment in piece(segment) }
            ForEach(editor.silences ?? []) { silence($0) }
            shade(from: 0, to: timeline.trimStart)
            shade(from: timeline.trimEnd, to: editor.duration)
            TrimHandle(editor: editor, perSecond: perSecond, isStart: true)
            TrimHandle(editor: editor, perSecond: perSecond, isStart: false)
        }
    }

    private func piece(_ segment: RecordCore.Timeline.Segment) -> some View {
        let isSelected = editor.selection == .segment(segment.id), index = (editor.timeline.segments.firstIndex { $0.id == segment.id } ?? 0) + 1
        return ZStack(alignment: .topTrailing) {
            if segment.isRemoved { Hatch().clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.small)) }
            RoundedRectangle(cornerRadius: Tokens.Radius.small).strokeBorder(isSelected ? Tokens.Palette.lens : Tokens.Palette.stroke, lineWidth: isSelected ? 2.5 : 1)
            if segment.speed != 1, !segment.isRemoved {
                Text("\(Fmt.number(segment.speed, digits: 2))×").font(Tokens.Typography.captionStrong).foregroundStyle(Tokens.Palette.paper).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Tokens.Palette.veil(0.75), in: Capsule()).padding(4)
            }
        }
        .frame(width: max(2, CGFloat(segment.length) * perSecond - 1), height: Tokens.Size.clipTrack)
        .contentShape(Rectangle())
        .offset(x: CGFloat(segment.start) * perSecond)
        .gesture(SpatialTapGesture(coordinateSpace: .named("lane")).onEnded { value in
            editor.selection = .segment(segment.id)
            editor.pause()
            editor.seek(to: Double(value.location.x / perSecond))
        })
        .accessibilityElement()
        .accessibilityLabel(L("Piece %lld", index))
        .accessibilityValue([Fmt.spoken(segment.length), segment.isRemoved ? L("Removed") : "\(Fmt.number(segment.speed, digits: 2))×"].joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { editor.selection = .segment(segment.id) }
    }

    /// A pause that is about to be cut. A click keeps it, another gives it back.
    private func silence(_ cut: SilenceCut) -> some View {
        Button {
            guard let index = editor.silences?.firstIndex(where: { $0.id == cut.id }) else { return }
            editor.silences?[index].isAccepted.toggle()
        } label: {
            RoundedRectangle(cornerRadius: Tokens.Radius.small).fill(Tokens.Palette.amber.opacity(cut.isAccepted ? 0.5 : 0.08))
                .overlay { RoundedRectangle(cornerRadius: Tokens.Radius.small).strokeBorder(Tokens.Palette.amber, style: StrokeStyle(lineWidth: 1.5, dash: cut.isAccepted ? [] : [4, 3])) }
                .overlay { Image(systemName: cut.isAccepted ? "scissors" : "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Tokens.Palette.paper) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: max(4, CGFloat(cut.range.upperBound - cut.range.lowerBound) * perSecond), height: Tokens.Size.clipTrack)
        .offset(x: CGFloat(cut.range.lowerBound) * perSecond)
        .help(cut.isAccepted ? L("Keep this pause") : L("Cut this pause"))
        .accessibilityLabel(cut.isAccepted ? L("Keep this pause") : L("Cut this pause"))
        .accessibilityValue(Fmt.spoken(cut.range.lowerBound))
    }

    @ViewBuilder private func shade(from start: Double, to end: Double) -> some View {
        if end > start {
            Rectangle().fill(Tokens.Palette.background.opacity(0.78)).frame(width: CGFloat(end - start) * perSecond, height: Tokens.Size.clipTrack).offset(x: CGFloat(start) * perSecond).allowsHitTesting(false)
        }
    }

    /// Frames along the top and the sound along the bottom.
    private struct Film: View {
        let editor: EditorModel
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Tokens.Palette.well))
                if let first = editor.filmstrip.first {
                    let width = size.height * CGFloat(first.width) / CGFloat(max(1, first.height))
                    var x: CGFloat = 0
                    while x < size.width {
                        let index = min(editor.filmstrip.count - 1, Int((x + width / 2) / size.width * 24))
                        context.draw(Image(decorative: editor.filmstrip[max(0, index)], scale: 1), in: CGRect(x: x, y: 0, width: width, height: size.height))
                        x += width
                    }
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.28)))
                }
                for (wave, tint) in [(editor.systemWave, Tokens.Palette.paperSoft), (editor.microphoneWave, Tokens.Palette.nightSuccess)] {
                    guard let wave, !wave.peaks.isEmpty else { continue }
                    var path = Path()
                    let rate = Double(size.width) / max(editor.duration, 0.1)
                    for x in stride(from: 0, to: size.width, by: 3) {
                        let from = Int(Double(x) / rate * Waveform.rate), to = max(from + 1, Int(Double(x + 3) / rate * Waveform.rate))
                        guard from < wave.peaks.count else { break }
                        let height = max(1, CGFloat(wave.peaks[from..<min(to, wave.peaks.count)].max() ?? 0) * size.height * 0.55)
                        path.addRect(CGRect(x: x, y: size.height - height, width: 2, height: height))
                    }
                    context.fill(path, with: .color(tint.opacity(0.85)))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private struct Hatch: View {
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Tokens.Palette.background.opacity(0.72)))
                var path = Path()
                for x in stride(from: -size.height, to: size.width, by: 9) {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                }
                context.stroke(path, with: .color(Tokens.Palette.secondary.opacity(0.5)), lineWidth: 1.5)
            }
        }
    }
}

private struct TrimHandle: View {
    let editor: EditorModel
    let perSecond: CGFloat
    let isStart: Bool

    var body: some View {
        let time = isStart ? editor.timeline.trimStart : editor.timeline.trimEnd
        Capsule().fill(Tokens.Palette.lens).frame(width: 7, height: Tokens.Size.clipTrack)
            .overlay { Capsule().fill(Tokens.Palette.onAccent).frame(width: 2, height: 18) }
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .offset(x: CGFloat(time) * perSecond - (isStart ? 6 : 13))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("lane")).onChanged { value in move(TimelinePanel.snap(Double(value.location.x / perSecond), editor: editor, perSecond: perSecond)) })
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .accessibilityElement()
            .accessibilityLabel(isStart ? L("Start of the video") : L("End of the video"))
            .accessibilityValue(Fmt.spoken(time))
            .accessibilityAdjustableAction { move(time + ($0 == .increment ? 0.5 : -0.5)) }
    }

    private func move(_ time: Double) {
        editor.change(isStart ? "trimStart" : "trimEnd") { if isStart { $0.timeline.trim(start: time) } else { $0.timeline.trim(end: time) } }
    }
}

private struct BlockItem: Identifiable, Equatable {
    var id: UUID
    var start: Double
    var end: Double
    var title: String
    var selection: EditorModel.Selection
}

/// Blocks that share the same moment go one under the other, in as few rows as possible.
struct Rows {
    /// The row of each block, in the order they were given.
    let places: [Int]
    var count: Int { (places.max() ?? -1) + 1 }
    @MainActor var height: CGFloat { CGFloat(count) * Tokens.Size.track + CGFloat(max(0, count - 1)) * Tokens.Space.xs }

    init(_ blocks: [(start: Double, end: Double)]) {
        var ends: [Double] = [], places = Array(repeating: 0, count: blocks.count)
        for index in blocks.indices.sorted(by: { blocks[$0].start < blocks[$1].start }) {
            let row = ends.firstIndex { $0 <= blocks[index].start } ?? ends.count
            if row == ends.count { ends.append(0) }
            ends[row] = blocks[index].end
            places[index] = row
        }
        self.places = places
    }
}

/// Blocks that move, stretch and hold on to nearby edges.
private struct BlockTrack: View {
    let editor: EditorModel
    let perSecond: CGFloat
    let items: [BlockItem]
    let tint: Color
    let name: String
    /// Only for blocks that can share the same moment.
    let rows: Rows?
    /// A voice has the length it was said in.
    let stretches: Bool
    let update: (UUID, Double, Double, inout Edits) -> Void
    var create: ((Double) -> Void)?
    @State private var origin: BlockItem?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(editor: EditorModel, perSecond: CGFloat, items: [BlockItem], tint: Color, name: String, rows: Rows? = nil, stretches: Bool = true,
         update: @escaping (UUID, Double, Double, inout Edits) -> Void, create: ((Double) -> Void)? = nil) {
        self.editor = editor
        self.perSecond = perSecond
        self.items = items
        self.tint = tint
        self.name = name
        self.rows = rows
        self.stretches = stretches
        self.update = update
        self.create = create
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Tokens.Radius.small).fill(Tokens.Palette.text.opacity(0.04))
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2, coordinateSpace: .named("lane")).onEnded { value in
                    withAnimation(Tokens.Motion.adaptive(Tokens.Motion.elastic, reduceMotion)) { create?(Double(value.location.x / perSecond)) }
                })
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in block(item, row: rows?.places[index] ?? 0).transition(.scale(scale: 0.6).combined(with: .opacity)) }
        }
    }

    private func block(_ item: BlockItem, row: Int) -> some View {
        let isSelected = editor.selection == item.selection
        let width = max(10, CGFloat(item.end - item.start) * perSecond)
        return ZStack {
            RoundedRectangle(cornerRadius: Tokens.Radius.small, style: .continuous).fill(tint.opacity(isSelected ? 0.9 : 0.34))
            RoundedRectangle(cornerRadius: Tokens.Radius.small, style: .continuous).strokeBorder(tint, lineWidth: isSelected ? 2 : 1)
            Text(item.title).font(Tokens.Typography.captionStrong).foregroundStyle(isSelected ? Tokens.Palette.onAccent : Tokens.Palette.text).lineLimit(1).padding(.horizontal, 8)
        }
        .frame(width: width, height: Tokens.Size.track)
        .contentShape(Rectangle())
        .gesture(drag(item, start: true, end: true))
        .overlay(alignment: .leading) { if stretches { edge(item, isStart: true) } }
        .overlay(alignment: .trailing) { if stretches { edge(item, isStart: false) } }
        .offset(x: CGFloat(item.start) * perSecond, y: CGFloat(row) * (Tokens.Size.track + Tokens.Space.xs))
        .onTapGesture { select(item) }
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(L("%1$@, from %2$@ to %3$@", item.title, Fmt.spoken(item.start), Fmt.spoken(item.end)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select(item) }
        .accessibilityAdjustableAction { direction in
            let by = direction == .increment ? 0.25 : -0.25
            place(item, item.start + by, item.end + by, moves: true)
        }
    }

    private func select(_ item: BlockItem) {
        editor.selection = item.selection
        editor.pause()
        if editor.playhead < item.start || editor.playhead > item.end { editor.seek(to: (item.start + item.end) / 2) }
    }

    private func edge(_ item: BlockItem, isStart: Bool) -> some View {
        Color.clear.frame(width: 9).contentShape(Rectangle()).gesture(drag(item, start: isStart, end: !isStart)).onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }.accessibilityHidden(true)
    }

    private func drag(_ item: BlockItem, start movesStart: Bool, end movesEnd: Bool) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("lane")).onChanged { value in
            let from = origin?.id == item.id ? origin! : item
            origin = from
            if editor.selection != item.selection { editor.selection = item.selection }
            let by = Double(value.translation.width / perSecond)
            @MainActor func snap(_ time: Double) -> Double { TimelinePanel.snap(time, editor: editor, perSecond: perSecond, ignoring: item.id) }
            if movesStart, movesEnd {
                let start = from.start + by, end = from.end + by
                let first = snap(start), last = snap(end)
                let shift = first != start ? first - start : last - end
                place(item, start + shift, end + shift, moves: true)
            } else if movesStart {
                place(item, snap(from.start + by), from.end, moves: false)
            } else {
                place(item, from.start, snap(from.end + by), moves: false)
            }
        }.onEnded { _ in origin = nil }
    }

    /// Keeps the block inside the recording and away from its neighbours.
    private func place(_ item: BlockItem, _ start: Double, _ end: Double, moves: Bool) {
        let minimum = rows != nil ? 0.2 : ZoomDefaults.minimumLength
        var low = 0.0, high = editor.duration
        if rows == nil {
            low = items.filter { $0.id != item.id && $0.start < item.start }.map(\.end).max() ?? 0
            high = items.filter { $0.id != item.id && $0.start > item.start }.map(\.start).min() ?? editor.duration
        }
        var first = start, last = end
        if moves {
            let length = min(end - start, high - low)
            first = min(max(start, low), high - length)
            last = first + length
        } else if start != item.start {
            first = min(max(start, low), max(low, end - minimum))
        } else {
            last = max(min(end, high), min(high, start + minimum))
        }
        withAnimation(Tokens.Motion.adaptive(.interactiveSpring(response: 0.18, dampingFraction: 0.72), reduceMotion)) {
            editor.change("block\(item.id)") { update(item.id, first, last, &$0) }
        }
    }
}

/// When each drawing was made. A click hides it, another brings it back.
private struct DrawingTrack: View {
    let editor: EditorModel
    let perSecond: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Tokens.Radius.small).fill(Tokens.Palette.text.opacity(0.04))
            ForEach(editor.events.drawings) { drawing in
                let start = drawing.stroke.start, end = min(drawing.end ?? editor.duration, editor.duration)
                let isRemoved = editor.edits.removedDrawings.contains(drawing.id)
                Button { toggle(drawing.id) } label: {
                    RoundedRectangle(cornerRadius: Tokens.Radius.small).fill(Color(cgColor: drawing.stroke.color.cgColor).opacity(isRemoved ? 0.1 : 0.4))
                        .overlay { RoundedRectangle(cornerRadius: Tokens.Radius.small).strokeBorder(Tokens.Palette.stroke) }
                        .overlay(alignment: .leading) { Image(systemName: isRemoved ? "eye.slash" : drawing.stroke.tool.symbol).font(.system(size: 11)).padding(.leading, 6) }
                }
                .buttonStyle(.plain)
                .frame(width: max(18, CGFloat(end - start) * perSecond), height: Tokens.Size.track)
                .offset(x: CGFloat(start) * perSecond)
                .help(isRemoved ? L("Show this drawing") : L("Remove this drawing"))
                .accessibilityLabel(drawing.stroke.tool.title)
                .accessibilityValue(isRemoved ? L("Removed") : L("Visible"))
            }
        }
    }

    private func toggle(_ id: UUID) {
        editor.change { edits in
            if edits.removedDrawings.contains(id) { edits.removedDrawings.removeAll { $0 == id } } else { edits.removedDrawings.append(id) }
        }
    }
}
