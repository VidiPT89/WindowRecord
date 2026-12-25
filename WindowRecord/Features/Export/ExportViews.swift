import AppKit
import RecordCore
import SwiftUI
import UniformTypeIdentifiers

struct ExportSheet: View {
    let editor: EditorModel
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var settings = AppSettings.shared.values.export
    @State private var preset: ExportPreset?
    @State private var error: String?
    @State private var savesCaptions = false

    /// The vertical preset changes the shape only for this export.
    private var project: Project { (preset ?? .share).apply(to: editor.project) }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.l) {
            Text(L("Export")).font(Tokens.Typography.title)
            if editor.isStill { still } else { video }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.amber) }
        }
        .padding(Tokens.Space.xl)
        .frame(width: Tokens.Size.sheet)
        .background(Tokens.Palette.background)
        .foregroundStyle(Tokens.Palette.text)
        .onAppear {
            if !editor.hasPicture { settings.format = .m4a }
            preset = ExportPreset.allCases.first { $0 != .vertical && $0.settings == settings }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportSheet")
    }

    // MARK: Video

    private var formats: [ExportSettings.Format] { editor.hasPicture ? (editor.project.media.system == nil && editor.project.media.microphone == nil ? ExportSettings.Format.allCases.filter { $0 != .m4a } : ExportSettings.Format.allCases) : [.m4a] }

    @ViewBuilder private var video: some View {
        if editor.hasPicture {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.Space.s), count: 5), spacing: Tokens.Space.s) {
                ForEach(ExportPreset.allCases, id: \.self) { item in
                    Button {
                        preset = item
                        settings = item.settings
                    } label: {
                        VStack(spacing: Tokens.Space.s) {
                            Image(systemName: item.symbol).font(.system(size: 20)).foregroundStyle(preset == item ? Tokens.Palette.lens : Tokens.Palette.secondary)
                            Text(item.title).font(Tokens.Typography.captionStrong).lineLimit(2).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).frame(height: 76).card(radius: Tokens.Radius.medium)
                        .overlay { if preset == item { RoundedRectangle(cornerRadius: Tokens.Radius.medium).strokeBorder(Tokens.Palette.lens, lineWidth: 2) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(CardPress())
                    .accessibilityLabel(item.title).accessibilityHint(item.explanation).accessibilityAddTraits(preset == item ? .isSelected : []).accessibilityIdentifier("preset.\(item.rawValue)")
                }
            }
            if let preset { Text(preset.explanation).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.secondary) }
        }
        ExportFields(settings: Binding { settings } set: { new in
            settings = new
            if preset != .vertical || new.format == .gif || new.format == .m4a { preset = ExportPreset.allCases.first { $0 != .vertical && $0.settings == new } }
        }, formats: formats)
        if !project.edits.captions.isEmpty {
            Toggle(L("Also save the captions as a subtitle file (.srt)"), isOn: $savesCaptions).font(Tokens.Typography.body).accessibilityIdentifier("savesCaptions")
        }
        if settings.enlarges(project) {
            Label(L("This is larger than what was recorded. The file grows and the picture does not get sharper."), systemImage: "exclamationmark.triangle.fill")
                .font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.amber).fixedSize(horizontal: false, vertical: true)
        }
        Text(details).font(Tokens.Typography.body).monospacedDigit().foregroundStyle(Tokens.Palette.secondary).accessibilityIdentifier("estimate")
        HStack {
            Spacer()
            Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(SoftButtonStyle())
            Button(L("Export")) { start() }.keyboardShortcut(.defaultAction).buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("startExport")
        }
    }

    private var details: String {
        let size = settings.size(for: project)
        let picture = settings.format.hasPicture ? "\(Int(size.width)) × \(Int(size.height)) · " : ""
        return picture + Fmt.clock(project.edits.timeline.outputDuration) + " · " + L("about %@ (estimate)", Fmt.bytes(settings.estimatedSize(for: project)))
    }

    private func start() {
        editor.saveNow()
        do {
            if settings.format == .gif, project.edits.timeline.outputDuration > ExportSettings.gifLimit { throw RecordError.gifTooLong }
            try model.exports.add(project, package: editor.package, settings: settings, savesCaptions: savesCaptions && !project.edits.captions.isEmpty)
            dismiss()
            model.closeEditor()
            model.section = .exports
        } catch { self.error = describe(error) }
    }

    // MARK: Image

    @ViewBuilder private var still: some View {
        let size = editor.edits.canvas.size(source: editor.project.pixelSize)
        Text(L("An image of %lld × %lld pixels, the way it looks in the editor.", Int(size.width), Int(size.height))).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.secondary)
        HStack {
            Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(SoftButtonStyle())
            Spacer()
            Button(L("Copy")) {
                Task {
                    guard let image = await editor.finishedImage() else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: .zero)])
                    dismiss()
                    model.show(L("The image is on the clipboard"), symbol: "checkmark.circle.fill")
                }
            }
            .buttonStyle(SoftButtonStyle())
            Button(L("Save JPEG")) { save(.jpeg) }.buttonStyle(SoftButtonStyle())
            Button(L("Save PNG")) { save(.png) }.keyboardShortcut(.defaultAction).buttonStyle(PrimaryButtonStyle())
        }
    }

    private func save(_ type: UTType) {
        Task {
            guard let image = await editor.finishedImage() else { return }
            do {
                let folder = AppSettings.shared.exportFolder
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = RecordingPackage.freeURL(name: editor.project.name, extension: type == .png ? "png" : "jpg", in: folder)
                try RecordingPackage.write(image, to: url, type: type)
                dismiss()
                model.toast = Toast(symbol: "checkmark.circle.fill", text: L("“%@” is ready", url.lastPathComponent), actionTitle: L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch { self.error = describe(error) }
        }
    }
}

/// Format, size and quality. Also used in Settings.
struct ExportFields: View {
    @Binding var settings: ExportSettings
    var formats = ExportSettings.Format.allCases

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Tokens.Space.l, verticalSpacing: Tokens.Space.m) {
            GridRow {
                Text(L("Format"))
                Picker(L("Format"), selection: $settings.format) { ForEach(formats, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().accessibilityIdentifier("format")
            }
            if settings.format.hasPicture {
                GridRow {
                    Text(L("Resolution"))
                    Picker(L("Resolution"), selection: $settings.resolution) { ForEach(ExportSettings.Resolution.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden()
                }
                if settings.format != .gif {
                    GridRow {
                        Text(L("Frames per second"))
                        Picker(L("Frames per second"), selection: $settings.frameRate) { ForEach([24, 30, 60], id: \.self) { Text("\($0)").tag($0) } }.labelsHidden().pickerStyle(.segmented)
                    }
                    if settings.format != .movProRes {
                        GridRow {
                            Text(L("Quality"))
                            Slider(value: $settings.quality, in: 0.1...1).accessibilityLabel(L("Quality")).accessibilityValue(Fmt.percent(settings.quality))
                        }
                    }
                }
            }
        }
        .font(Tokens.Typography.body)
    }
}

// MARK: - Queue

struct ExportsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let queue = model.exports
        VStack(alignment: .leading, spacing: Tokens.Space.l) {
            HStack {
                Text(L("Exports")).font(Tokens.Typography.display)
                Spacer()
                if queue.pending > 0 {
                    Button { Task { await queue.toggleNotification() } } label: { Label(queue.notifies ? L("I will be told when it ends") : L("Tell me when it ends"), systemImage: queue.notifies ? "bell.fill" : "bell") }
                        .buttonStyle(SoftButtonStyle(isSelected: queue.notifies))
                }
                if queue.jobs.contains(where: \.isOver) { Button(L("Clear the list")) { withAnimation(Tokens.Motion.spring) { queue.clearFinished() } }.buttonStyle(SoftButtonStyle()) }
            }
            if queue.jobs.isEmpty {
                EmptyState(symbol: "square.and.arrow.up", title: L("Nothing to export yet"), message: L("Open a recording and choose Export, or use Quick export in the library."), actionTitle: L("Open the library")) { model.section = .library }
            } else {
                ScrollView {
                    VStack(spacing: Tokens.Space.m) { ForEach(queue.jobs) { ExportRow(job: $0).transition(.opacity.combined(with: .scale(scale: 0.96))) } }.padding(Tokens.Space.xxs)
                }
                .scrollIndicators(.never)
            }
        }
        .padding(Tokens.Space.xl)
        .animation(Tokens.Motion.spring, value: queue.jobs.map(\.id))
    }
}

private struct ExportRow: View {
    let job: ExportQueue.Job
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var party = 0.0

    var body: some View {
        HStack(spacing: Tokens.Space.l) {
            picture
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(job.name).font(Tokens.Typography.headline).lineLimit(1)
                status
            }
            Spacer()
            actions
        }
        .padding(Tokens.Space.m)
        .card()
        .overlay { Confetti(amount: party).allowsHitTesting(false) }
        .modifier(DragOut(url: job.state == .done ? job.url : nil))
        .onChange(of: job.state) { _, new in
            guard new == .done, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.9)) { party = 1 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportRow")
    }

    /// Fills up with what has really been written.
    private var picture: some View {
        let shown = job.state == .done ? 1 : (job.state == .running ? job.progress : 0)
        return ZStack {
            Thumbnail(image: job.thumbnail, kind: job.project.kind).saturation(0).opacity(0.35)
            Thumbnail(image: job.thumbnail, kind: job.project.kind).mask(alignment: .leading) { GeometryReader { Rectangle().frame(width: $0.size.width * shown) } }
        }
        .frame(width: 128, height: 80)
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.medium))
        .animation(.linear(duration: 0.2), value: shown)
    }

    @ViewBuilder private var status: some View {
        switch job.state {
        case .waiting: Text(L("Waiting")).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.secondary)
        case .running:
            ProgressView(value: job.progress).tint(Tokens.Palette.lens).frame(maxWidth: 320).accessibilityLabel(L("Progress"))
            Text([Fmt.percent(job.progress), job.remaining.map { L("%@ left", Fmt.spoken(max(1, $0))) }].compactMap { $0 }.joined(separator: " · ")).font(Tokens.Typography.caption).monospacedDigit().foregroundStyle(Tokens.Palette.secondary)
        case .done:
            Label("\(Fmt.bytes(job.bytes)) · \(L("done in %@", Fmt.spoken(max(1, job.seconds))))", systemImage: "checkmark.circle.fill").font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.success).accessibilityIdentifier("exportDone")
        case .failed(let message): Label(message, systemImage: "exclamationmark.triangle.fill").font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.amber)
        case .cancelled: Text(L("Cancelled")).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        switch job.state {
        case .waiting, .running: Button(L("Cancel")) { model.exports.cancel(job) }.buttonStyle(SoftButtonStyle())
        case .done:
            IconButton(symbol: "folder", title: L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([job.url]) }
            IconButton(symbol: "doc.on.doc", title: L("Copy the file")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([job.url as NSURL])
                model.show(L("The file is on the clipboard"), symbol: "checkmark.circle.fill")
            }
            ShareLink(item: job.url) { Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(L("Share")).accessibilityLabel(L("Share"))
        case .failed, .cancelled:
            Button(L("Try again")) { model.exports.retry(job) }.buttonStyle(SoftButtonStyle())
            IconButton(symbol: "xmark", title: L("Remove from the list")) { model.exports.remove(job) }
        }
    }

    private struct DragOut: ViewModifier {
        let url: URL?
        func body(content: Content) -> some View {
            if let url { content.onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }.help(L("Drag it to another app")) } else { content }
        }
    }

    /// One short gesture, and then it is gone.
    private struct Confetti: View, @preconcurrency Animatable {
        var amount: Double
        var animatableData: Double {
            get { amount }
            set { amount = newValue }
        }
        var body: some View {
            Canvas { context, size in
                guard amount > 0, amount < 1 else { return }
                let colors = [Tokens.Palette.record, Tokens.Palette.amber, Tokens.Palette.lens, Tokens.Palette.success]
                for index in 0..<26 {
                    let angle = Double(index) * 2.399, reach = 40 + Double(index * 37 % 50)
                    let x = 72 + cos(angle) * reach * amount * 1.6, y = size.height / 2 + sin(angle) * reach * amount + 60 * amount * amount
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 6, height: 6)), with: .color(colors[index % 4].opacity(1 - amount)))
                }
            }
            .accessibilityHidden(true)
        }
    }
}
