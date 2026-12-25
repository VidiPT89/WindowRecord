import RecordCore
import SwiftUI

struct EditorView: View {
    @Bindable var editor: EditorModel
    @Environment(AppModel.self) private var model
    @State private var monitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            toolbar.disabled(editor.take != nil)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    PreviewStage(editor: editor).disabled(editor.take != nil)
                        .overlay { if let take = editor.take { NarrationStage(editor: editor, take: take).transition(.opacity) } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !editor.isStill {
                        Transport(editor: editor, saveFrame: saveFrame).disabled(editor.cropPicture != nil || editor.take != nil)
                        TimelinePanel(editor: editor).disabled(editor.take != nil)
                    }
                }
                Divider()
                Inspector(editor: editor).frame(width: Tokens.Size.inspector).disabled(editor.take != nil)
            }
        }
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $editor.isExporting) {
            ExportSheet(editor: editor).environment(model).environment(LanguageManager.shared)
        }
        .onAppear { monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in handle(event) ? nil : event } }
        .onDisappear {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor")
    }

    private var toolbar: some View {
        HStack(spacing: Tokens.Space.s) {
            Button { model.closeEditor() } label: { Label(model.section.title, systemImage: "chevron.left") }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("closeEditor")
            Text(editor.project.name).font(Tokens.Typography.headline).lineLimit(1)
            if editor.project.isDemo { DemoBadge() }
            Spacer()
            if let problem = editor.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.amber).lineLimit(2) }
            IconButton(symbol: "arrow.uturn.backward", title: L("Undo")) { editor.undo() }.disabled(!editor.canUndo).accessibilityIdentifier("undo")
            IconButton(symbol: "arrow.uturn.forward", title: L("Redo")) { editor.redo() }.disabled(!editor.canRedo)
            Button { editor.pause(); editor.isExporting = true } label: { Label(L("Export"), systemImage: "square.and.arrow.up") }
                .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("export")
        }
        .padding(.trailing, Tokens.Space.l)
        // The window buttons are on this row.
        .padding(.leading, 84)
        .frame(height: 52)
    }

    private func saveFrame() {
        guard editor.hasPicture, !editor.isStill else { return }
        editor.pause()
        Task {
            do { model.imageSaved(try await editor.saveImage(.png)) } catch { model.show(describe(error)) }
        }
    }

    /// Plain keys belong to the editor, unless something is being typed.
    private func handle(_ event: NSEvent) -> Bool {
        guard let window = event.window, window.attachedSheet == nil, window.sheetParent == nil, window.identifier?.rawValue.hasPrefix(WindowID.main) == true, !(window.firstResponder is NSText),
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty, !editor.isStill || editor.cropPicture != nil || event.keyCode == 51 else { return false }
        if editor.take != nil {
            // Space and Return keep what was said, Escape forgets it, and nothing else can get in the way.
            if [36, 49, 76].contains(event.keyCode) { editor.finishNarration() } else if event.keyCode == 53 { editor.cancelNarration() }
            return true
        }
        if editor.cropPicture != nil {
            guard [36, 53, 76].contains(event.keyCode) else { return false }
            withAnimation(Tokens.Motion.ease) { editor.endCropping() }
            return true
        }
        switch event.keyCode {
        case 49:
            // With keyboard navigation on, the space bar presses the focused button.
            if NSApp.isFullKeyboardAccessEnabled, window.firstResponder !== window, window.firstResponder !== window.contentView { return false }
            editor.togglePlay()
        case 123: editor.step(-1.0 / Double(max(editor.project.frameRate, 24)))
        case 124: editor.step(1.0 / Double(max(editor.project.frameRate, 24)))
        case 51, 117:
            guard editor.selection != nil else { return false }
            withAnimation(Tokens.Motion.spring) { editor.deleteSelection() }
        case 53:
            guard editor.selection != nil else { return false }
            editor.selection = nil
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "j": editor.step(-5)
            case "k": editor.togglePlay()
            case "l": editor.step(5)
            case "i": editor.trimStart()
            case "o": editor.trimEnd()
            case "s": editor.split()
            case "z": editor.addZoom()
            case "f": saveFrame()
            default: return false
            }
        }
        return true
    }
}

private struct Transport: View {
    let editor: EditorModel
    let saveFrame: () -> Void

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            clock
            Spacer()
            IconButton(symbol: "gobackward.5", title: L("Back 5 seconds (J)")) { editor.step(-5) }
            Button { editor.togglePlay() } label: {
                Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16, weight: .bold)).contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(Tokens.Palette.onAccent).frame(width: 38, height: 38).background(Tokens.Palette.lens, in: Circle())
            }
            .buttonStyle(.plain)
            .help(L("Play or pause (Space)"))
            .accessibilityLabel(editor.isPlaying ? L("Pause") : L("Play"))
            .accessibilityIdentifier("play")
            IconButton(symbol: "goforward.5", title: L("Forward 5 seconds (L)")) { editor.step(5) }
            Spacer()
            IconButton(symbol: "arrow.left.to.line", title: L("Start the video here (I)")) { editor.trimStart() }
            IconButton(symbol: "arrow.right.to.line", title: L("End the video here (O)")) { editor.trimEnd() }
            IconButton(symbol: "scissors", title: L("Split here (S)")) { editor.split() }.accessibilityIdentifier("split")
            if editor.hasPicture { IconButton(symbol: "plus.magnifyingglass", title: L("Add a zoom here (Z)")) { withAnimation(Tokens.Motion.elastic) { editor.addZoom() } }.accessibilityIdentifier("addZoom") }
            if editor.hasPicture { IconButton(symbol: "photo.badge.arrow.down", title: L("Save this moment as an image (F)"), action: saveFrame).accessibilityIdentifier("saveFrame") }
        }
        .padding(.horizontal, Tokens.Space.l)
        .padding(.vertical, Tokens.Space.s)
    }

    private var clock: some View {
        HStack(spacing: Tokens.Space.xs) {
            Text(Fmt.clock(editor.position, tenths: true)).font(Tokens.Typography.clock)
            Text("/ \(Fmt.clock(editor.project.outputDuration, tenths: true))").font(Tokens.Typography.body).monospacedDigit().foregroundStyle(Tokens.Palette.secondary)
        }
        .frame(width: 150, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Position"))
        .accessibilityValue(Fmt.spoken(editor.position))
    }
}
