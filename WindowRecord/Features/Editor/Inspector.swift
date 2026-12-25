import RecordCore
import SwiftUI

struct Inspector: View {
    let editor: EditorModel
    @State var tab = AppEnvironment.initialInspectorTab.flatMap(Tab.init(rawValue:)) ?? .style

    enum Tab: String, CaseIterable {
        case style, zoom, cursor, camera, captions, sound, notes, cover, brand, chapters
        @MainActor var title: String {
            switch self {
            case .style: L("Style")
            case .zoom: L("Zoom")
            case .cursor: L("Cursor")
            case .camera: L("Camera")
            case .captions: L("Captions")
            case .sound: L("Sound")
            case .notes: L("Text")
            case .cover: L("Hide")
            case .brand: L("Brand")
            case .chapters: L("Chapters")
            }
        }
        var symbol: String { [.style: "paintpalette.fill", .zoom: "plus.magnifyingglass", .cursor: "cursorarrow", .camera: "video.fill", .captions: "captions.bubble.fill", .sound: "speaker.wave.2.fill", .notes: "textformat", .cover: "eye.slash.fill", .brand: "signature", .chapters: "list.bullet"][self]! }
    }

    private var tabs: [Tab] {
        Tab.allCases.filter { tab in
            switch tab {
            case .style, .cover, .notes, .brand: editor.hasPicture
            case .captions, .chapters: !editor.isStill
            case .zoom: editor.hasPicture && !editor.isStill
            case .cursor: editor.hasPointer || !editor.events.keys.isEmpty || !editor.events.drawings.isEmpty
            case .camera: editor.project.media.camera != nil || editor.project.kind == .camera
            case .sound: !editor.isStill
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.Space.xxs), count: tabs.count > 6 ? (tabs.count + 1) / 2 : max(1, tabs.count)), spacing: Tokens.Space.xxs) {
                ForEach(tabs, id: \.self) { item in
                    Button { tab = item } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.symbol).font(.system(size: 14, weight: .semibold))
                            Text(item.title).font(Tokens.Typography.caption).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(tab == item ? Tokens.Palette.lens : Tokens.Palette.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, Tokens.Space.s)
                        .background(tab == item ? Tokens.Palette.lens.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.medium))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(item.title).accessibilityAddTraits(tab == item ? .isSelected : []).accessibilityIdentifier("tab.\(item.rawValue)")
                }
            }
            .padding(Tokens.Space.s)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.l) {
                    if case .segment(let id) = editor.selection, let segment = editor.timeline.segments.first(where: { $0.id == id }) {
                        SegmentPanel(editor: editor, segment: segment)
                        Divider()
                    }
                    switch tab {
                    case .style: StylePanel(editor: editor)
                    case .zoom: ZoomPanel(editor: editor)
                    case .cursor: CursorPanel(editor: editor)
                    case .camera: CameraPanel(editor: editor)
                    case .captions: CaptionPanel(editor: editor)
                    case .sound: SoundPanel(editor: editor)
                    case .notes: AnnotationPanel(editor: editor)
                    case .cover: CoverPanel(editor: editor)
                    case .brand: BrandPanel(editor: editor)
                    case .chapters: ChapterPanel(editor: editor)
                    }
                }
                .padding(Tokens.Space.l)
            }
        }
        .background(Tokens.Palette.surface)
        .onAppear { if !tabs.contains(tab), let first = tabs.first { tab = first } }
        .onChange(of: editor.selection) { _, new in
            switch new {
            case .zoom: tab = .zoom
            case .camera: tab = .camera
            case .redaction: tab = .cover
            case .caption: tab = .captions
            case .annotation: tab = .notes
            case .narration: tab = .sound
            default: break
            }
        }
        .onChange(of: tab) { editor.endCropping() }
    }
}

extension EditorModel {
    /// A binding to one edit. Moving a slider is one step to undo.
    func binding<Value: Equatable>(_ path: WritableKeyPath<Edits, Value>) -> Binding<Value> {
        Binding { self.project.edits[keyPath: path] } set: { new in self.change("\(path.hashValue)") { $0[keyPath: path] = new } }
    }
}

struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Tokens.Typography.headline).accessibilityAddTraits(.isHeader) }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct SegmentPanel: View {
    let editor: EditorModel
    let segment: RecordCore.Timeline.Segment

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            Heading(L("Chosen piece"))
            if segment.isRemoved {
                Note(L("This piece is not in the video. Nothing was deleted from the recording."))
                Button(L("Bring it back")) { editor.deleteSelection() }.buttonStyle(PrimaryButtonStyle())
            } else {
                Text(L("Speed")).font(Tokens.Typography.body)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.Space.xs), count: 4), spacing: Tokens.Space.xs) {
                    ForEach(RecordCore.Timeline.speeds, id: \.self) { speed in
                        Button("\(Fmt.number(speed, digits: 2))×") { editor.change { $0.timeline.setSpeed(speed, for: segment.id) } }
                            .buttonStyle(SoftButtonStyle(isSelected: segment.speed == speed)).monospacedDigit()
                    }
                }
                Button(L("Remove this piece")) { editor.deleteSelection() }.buttonStyle(SoftButtonStyle())
                if editor.timeline.segments.filter({ !$0.isRemoved }).count == 1 { Note(L("Split the video first (S) to remove only a part.")) }
            }
        }
    }
}

// MARK: - Style

struct LookGrid: View {
    let current: Look
    let choose: (Look) -> Void
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: Tokens.Space.s)], spacing: Tokens.Space.s) {
            ForEach(LookPreset.allCases, id: \.self) { preset in tile(preset.look, preset.title, identifier: "look.\(preset.rawValue)") }
            ForEach(settings.values.savedLooks) { saved in
                tile(saved.look, saved.name, identifier: "look.saved")
                    .contextMenu { Button(L("Delete this style"), role: .destructive) { settings.values.savedLooks.removeAll { $0.id == saved.id } } }
            }
        }
    }

    private func tile(_ look: Look, _ name: String, identifier: String) -> some View {
        let isSelected = current == look
        return Button { choose(look) } label: {
            VStack(spacing: Tokens.Space.xs) {
                LookSwatch(look: look).frame(height: 52).clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.small + 2))
                    .overlay { RoundedRectangle(cornerRadius: Tokens.Radius.small + 2).strokeBorder(isSelected ? Tokens.Palette.lens : Tokens.Palette.stroke, lineWidth: isSelected ? 2.5 : 1) }
                Text(name).font(Tokens.Typography.caption).lineLimit(1)
            }
        }
        .buttonStyle(CardPress())
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

private struct StylePanel: View {
    let editor: EditorModel
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        let look = editor.edits.look
        Heading(L("Styles"))
        LookGrid(current: look) { new in editor.change { $0.look = new } }
        if isNaming {
            HStack {
                TextField(L("Name"), text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
                Button(L("Save"), action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else {
            Button(L("Save as my style")) { name = ""; isNaming = true }.buttonStyle(SoftButtonStyle()).disabled(look.background.kind == .image)
                .help(look.background.kind == .image ? L("A style with an image belongs only to this recording") : L("It appears here and in Settings"))
        }
        Divider()
        Heading(L("Background"))
        ChoiceBar(label: L("Background"), options: Background.Kind.allCases.map { .init(value: $0, title: $0.title) }, selection: Binding { look.background.kind } set: { kind in
            if kind == .image, look.background.image == nil { return editor.chooseBackgroundImage() }
            editor.change { edits in
                edits.look.background.kind = kind
                if kind != .image, edits.look.background.colors.isEmpty { edits.look.background.colors = Background().colors }
            }
        })
        switch look.background.kind {
        case .none: Note(L("The part with no picture is black in the video."))
        case .color: color(0, L("Colour"))
        case .gradient:
            HStack { ForEach(look.background.colors.indices, id: \.self) { color($0, L("Colour %lld", $0 + 1)).labelsHidden() } }
            ValueSlider(title: L("Angle"), value: editor.binding(\.look.background.angle), range: 0...360) { "\(Int($0))°" }
        case .image:
            Button(L("Choose another image…")) { editor.chooseBackgroundImage() }.buttonStyle(SoftButtonStyle())
            ValueSlider(title: L("Blur"), value: editor.binding(\.look.background.blur), range: 0...1, text: Fmt.percent)
        }
        ValueSlider(title: L("Margin"), value: editor.binding(\.look.padding), range: 0...0.2) { Fmt.percent($0 / 0.2) }
        ValueSlider(title: L("Corners"), value: editor.binding(\.look.cornerRadius), range: 0...0.08) { Fmt.percent($0 / 0.08) }
        ValueSlider(title: L("Shadow"), value: editor.binding(\.look.shadow), range: 0...1, text: Fmt.percent)
        Divider()
        Heading(L("Format"))
        ChoiceBar(label: L("Format"), options: CanvasSettings.Aspect.allCases.map { .init(value: $0, title: $0.title) }, selection: editor.binding(\.canvas.aspect))
        if editor.edits.canvas.aspect != .original {
            ChoiceBar(label: L("Framing"), options: [.init(value: .fit, title: L("Show everything")), .init(value: .follow, title: editor.hasPointer ? L("Follow the action") : L("Fill"))], selection: editor.binding(\.canvas.framing))
        }
        HStack {
            Button(editor.cropPicture == nil ? L("Crop the picture") : L("Done")) {
                withAnimation(Tokens.Motion.ease) { editor.cropPicture == nil ? editor.startCropping() : editor.endCropping() }
            }
            .buttonStyle(SoftButtonStyle(isSelected: editor.cropPicture != nil)).accessibilityIdentifier("crop")
            if editor.edits.canvas.crop != nil { Button(L("Use all of it")) { editor.crop(nil) }.buttonStyle(SoftButtonStyle()) }
        }
        if editor.cropPicture != nil { Note(L("Drag the edges to leave out what is not needed. The recording itself is not changed.")) }
    }

    private func save() {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        AppSettings.shared.values.savedLooks.append(SavedLook(name: name, look: editor.edits.look))
        isNaming = false
    }

    private func color(_ index: Int, _ title: String) -> some View {
        ColorPicker(title, selection: Binding {
            let colors = editor.edits.look.background.colors
            return Color(cgColor: (colors.indices.contains(index) ? colors[index] : RGB(0, 0, 0)).cgColor)
        } set: { color in
            guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return }
            editor.change("color\(index)") { edits in
                let new = RGB(converted.redComponent, converted.greenComponent, converted.blueComponent)
                if edits.look.background.colors.indices.contains(index) { edits.look.background.colors[index] = new } else { edits.look.background.colors.append(new) }
            }
        }, supportsOpacity: false)
        .accessibilityLabel(title)
    }
}

// MARK: - Zoom

private struct ZoomPanel: View {
    let editor: EditorModel

    var body: some View {
        if case .zoom(let id) = editor.selection, let index = editor.edits.zooms.firstIndex(where: { $0.id == id }) {
            let block = editor.edits.zooms[index]
            Heading(L("Chosen zoom"))
            ValueSlider(title: L("Magnification"), value: value(id, \.scale), range: ZoomDefaults.scaleRange) { "\(Fmt.number($0))×" }
            if editor.hasPointer { SwitchRow(title: L("Follow the pointer"), detail: L("Only when it leaves the middle of the picture"), isOn: value(id, \.followsPointer)) }
            Note(L("Click the preview to choose where it aims."))
            if !block.isManual { Note(L("Made from your clicks. Once you change it, it stays when zooms are made again.")) }
            Button(L("Remove this zoom")) { editor.deleteSelection() }.buttonStyle(SoftButtonStyle())
            Divider()
        }
        Heading(L("Zooms"))
        Text(editor.edits.zooms.count == 1 ? L("1 zoom") : L("%lld zooms", editor.edits.zooms.count)).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.secondary)
        Button { withAnimation(Tokens.Motion.elastic) { editor.addZoom() } } label: { Label(L("Add a zoom here"), systemImage: "plus") }.buttonStyle(SoftButtonStyle())
        if !editor.events.clicks.isEmpty {
            Button { withAnimation(Tokens.Motion.spring) { editor.regenerateZooms(scale: AppSettings.shared.values.zoomScale) } } label: { Label(L("Make them again from the clicks"), systemImage: "wand.and.rays") }
                .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("regenerate")
            Note(L("The ones you made or changed are kept."))
        } else {
            Note(L("There are no clicks in this recording, so zooms are added by hand."))
        }
        if !editor.edits.zooms.isEmpty { Button(L("Remove every zoom")) { editor.change { $0.zooms = [] } }.buttonStyle(SoftButtonStyle()) }
    }

    private func value<Value: Equatable>(_ id: UUID, _ path: WritableKeyPath<ZoomBlock, Value>) -> Binding<Value> {
        Binding { (editor.edits.zooms.first { $0.id == id } ?? ZoomBlock(start: 0, end: 1, scale: 1.8, focus: .zero))[keyPath: path] } set: { new in
            editor.change("zoom\(id)\(path.hashValue)") { edits in
                guard let index = edits.zooms.firstIndex(where: { $0.id == id }) else { return }
                edits.zooms[index][keyPath: path] = new
                edits.zooms[index].isManual = true
            }
        }
    }
}

// MARK: - Cursor

/// Shared with Settings, where it changes what new recordings start with.
struct CursorControls: View {
    @Binding var cursor: CursorSettings

    var body: some View {
        SwitchRow(title: L("Show the cursor"), isOn: $cursor.visible)
        if cursor.visible {
            ValueSlider(title: L("Size"), value: $cursor.size, range: 0.5...4) { "\(Fmt.number($0))×" }
            ValueSlider(title: L("Smoothing"), value: $cursor.smoothing, range: 0...1, text: Fmt.percent)
            SwitchRow(title: L("Hide it when it is still"), isOn: $cursor.hideWhenIdle)
        }
        Text(L("Clicks")).font(Tokens.Typography.body)
        ChoiceBar(label: L("Clicks"), options: CursorSettings.ClickEffect.allCases.map { .init(value: $0, title: $0.title) }, selection: $cursor.clickEffect)
        SwitchRow(title: L("Click sound"), isOn: $cursor.clickSound)
    }
}

private struct CursorPanel: View {
    let editor: EditorModel

    var body: some View {
        if editor.hasPointer {
            Heading(L("Cursor"))
            CursorControls(cursor: editor.binding(\.cursor))
        }
        if !editor.events.keys.isEmpty {
            Divider()
            SwitchRow(title: L("Shortcuts on the video"), detail: L("Such as ⌘ S. What you type is never kept."), isOn: editor.binding(\.showsKeys))
        }
        if !editor.events.drawings.isEmpty {
            Divider()
            SwitchRow(title: L("Drawings"), detail: L("Click one on the timeline to remove only that one"), isOn: editor.binding(\.showsDrawings))
        }
    }
}

// MARK: - Camera

struct CameraControls: View {
    @Binding var camera: CameraSettings

    var body: some View {
        ChoiceBar(label: L("Shape"), options: CameraSettings.Shape.allCases.map { .init(value: $0, title: $0.title, symbol: $0.symbol) }, selection: $camera.shape)
        ValueSlider(title: L("Size"), value: $camera.size, range: 0.12...0.6, text: Fmt.percent)
        SwitchRow(title: L("Mirror"), isOn: $camera.mirrored)
        BackdropRow(backdrop: $camera.backdrop)
    }
}

/// What happens to the room behind the person.
struct BackdropRow: View {
    @Binding var backdrop: CameraSettings.Backdrop

    var body: some View {
        Text(L("Background")).font(Tokens.Typography.body)
        ChoiceBar(label: L("Background"), options: CameraSettings.Backdrop.allCases.map { .init(value: $0, title: $0.title) }, selection: $backdrop)
            .accessibilityIdentifier("backdrop")
        if backdrop != .keep { Note(L("Done on this Mac, in the finished video. The recorded camera still shows the room.")) }
    }
}

private struct CameraPanel: View {
    let editor: EditorModel

    var body: some View {
        if editor.project.kind == .camera {
            Heading(L("Camera"))
            BackdropRow(backdrop: editor.binding(\.camera.backdrop))
        } else {
            bubble
        }
    }

    @ViewBuilder private var bubble: some View {
        if case .camera(let id) = editor.selection, let block = editor.edits.cameraBlocks.first(where: { $0.id == id }) {
            Heading(L("Chosen stretch"))
            ChoiceBar(label: L("Camera"), options: [.init(value: .featured, title: L("Featured")), .init(value: .hidden, title: L("Hidden"))], selection: Binding { block.mode } set: { mode in
                editor.change { edits in if let index = edits.cameraBlocks.firstIndex(where: { $0.id == id }) { edits.cameraBlocks[index].mode = mode } }
            })
            Button(L("Remove this stretch")) { editor.deleteSelection() }.buttonStyle(SoftButtonStyle())
            Divider()
        }
        Heading(L("Camera"))
        SwitchRow(title: L("Show the camera"), isOn: editor.binding(\.camera.visible))
        if editor.edits.camera.visible {
            CameraControls(camera: editor.binding(\.camera))
            Text(L("Place")).font(Tokens.Typography.body)
            corners
            Note(L("Or drag the camera on the preview."))
            Divider()
            Heading(L("Change it for a while"))
            HStack {
                Button(L("Feature it here")) { editor.addCameraBlock(.featured) }.buttonStyle(SoftButtonStyle())
                Button(L("Hide it here")) { editor.addCameraBlock(.hidden) }.buttonStyle(SoftButtonStyle())
            }
        }
    }

    private var corners: some View {
        let places = [("arrow.up.left", 0.0, 0.0, L("Top left")), ("arrow.up.right", 1, 0, L("Top right")), ("arrow.down.left", 0, 1, L("Bottom left")), ("arrow.down.right", 1, 1, L("Bottom right"))]
        return HStack(spacing: Tokens.Space.xs) {
            ForEach(places, id: \.0) { symbol, x, y, title in
                IconButton(symbol: symbol, title: title) {
                    let full = editor.edits.canvas.size(source: editor.project.pixelSize), camera = editor.edits.camera
                    let side = camera.size * min(full.width, full.height), gap = 0.04 * min(full.width, full.height)
                    let halfX = ((camera.shape == .rectangle ? side * 4 / 3 : side) / 2 + gap) / full.width, halfY = (side / 2 + gap) / full.height
                    editor.change { $0.camera.center = CGPoint(x: x == 0 ? halfX : 1 - halfX, y: y == 0 ? halfY : 1 - halfY) }
                }
            }
        }
    }
}

// MARK: - Sound

private struct SoundPanel: View {
    let editor: EditorModel

    var body: some View {
        if editor.project.media.microphone != nil {
            Heading(L("Microphone"))
            SwitchRow(title: L("Mute"), isOn: editor.binding(\.audio.microphoneMuted))
            ValueSlider(title: L("Volume"), value: editor.binding(\.audio.microphoneVolume), range: 0...1, text: Fmt.percent).disabled(editor.edits.audio.microphoneMuted)
            CleanVoiceRow(editor: editor)
            Divider()
        }
        if editor.project.media.system != nil {
            Heading(L("System sound"))
            SwitchRow(title: L("Mute"), isOn: editor.binding(\.audio.systemMuted))
            ValueSlider(title: L("Volume"), value: editor.binding(\.audio.systemVolume), range: 0...1, text: Fmt.percent).disabled(editor.edits.audio.systemMuted)
            if editor.project.media.microphone != nil || !editor.edits.narrations.isEmpty { SwitchRow(title: L("Lower it while someone speaks"), isOn: editor.binding(\.audio.ducking)) }
            Divider()
        }
        NarrationPanel(editor: editor)
        Divider()
        MusicPanel(editor: editor)
        Divider()
        if editor.project.spokenTrack != nil {
            SilencePanel(editor: editor)
            Divider()
        }
        ValueSlider(title: L("Fade in"), value: editor.binding(\.audio.fadeIn), range: 0...5) { L("%@ s", Fmt.number($0)) }
        ValueSlider(title: L("Fade out"), value: editor.binding(\.audio.fadeOut), range: 0...5) { L("%@ s", Fmt.number($0)) }
    }
}

// MARK: - Hide

private struct CoverPanel: View {
    let editor: EditorModel

    var body: some View {
        Heading(L("Hide information"))
        Note(L("Covers a part of the picture, and moves with it during a zoom."))
        Button { editor.addRedaction() } label: { Label(L("Cover a part"), systemImage: "plus.rectangle") }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("cover")
        if case .redaction(let id) = editor.selection, let block = editor.edits.redactions.first(where: { $0.id == id }) {
            Divider()
            ChoiceBar(label: L("How to cover"), options: [.init(value: .solid, title: L("Solid colour")), .init(value: .blur, title: L("Blur"))], selection: Binding { block.style } set: { style in update(id) { $0.style = style } })
            if block.style == .solid {
                ColorPicker(L("Colour"), selection: Binding { Color(cgColor: block.color.cgColor) } set: { color in
                    guard let new = NSColor(color).usingColorSpace(.sRGB) else { return }
                    update(id) { $0.color = RGB(new.redComponent, new.greenComponent, new.blueComponent) }
                }, supportsOpacity: false)
            } else {
                Label(L("A blur can leave clues about what is under it. For passwords and personal data, use a solid colour."), systemImage: "exclamationmark.triangle.fill")
                    .font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.amber).fixedSize(horizontal: false, vertical: true)
            }
            Note(editor.isStill ? L("Drag it on the preview to place it.") : L("Drag it on the preview to place it, and its ends on the timeline to choose when."))
            Button(L("Remove this cover")) { editor.deleteSelection() }.buttonStyle(SoftButtonStyle())
        } else if editor.isStill {
            ForEach(Array(editor.edits.redactions.enumerated()), id: \.element.id) { index, block in
                Button(L("Cover %lld", index + 1)) { editor.selection = .redaction(block.id) }.buttonStyle(SoftButtonStyle())
            }
        }
    }

    private func update(_ id: UUID, _ body: (inout Redaction) -> Void) {
        editor.change("redaction\(id)") { edits in if let index = edits.redactions.firstIndex(where: { $0.id == id }) { body(&edits.redactions[index]) } }
    }
}
