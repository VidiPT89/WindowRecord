import RecordCore
import SwiftUI

/// What the app is doing with the voice, with a way out.
private struct VoiceProgress: View {
    let editor: EditorModel
    let work: VoiceWork

    var body: some View {
        let (text, value): (String, Double) = switch work {
        case .language(let value): (L("macOS is downloading the language…"), value)
        case .listening(let value): (L("Listening to the recording…"), value)
        case .cleaning(let value): (L("Cleaning the voice…"), value)
        }
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            ProgressView(value: min(max(value, 0), 1)) { Text(text).font(Tokens.Typography.body) }
            Button(L("Cancel")) { editor.cancelVoiceWork() }.buttonStyle(SoftButtonStyle())
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Captions

struct CaptionPanel: View {
    let editor: EditorModel
    @Bindable private var settings = AppSettings.shared
    @State private var needsDownload = false
    @State private var isReplacing = false
    @FocusState private var focused: UUID?

    private var language: String { settings.values.captionLanguage ?? Self.spoken(for: LanguageManager.shared.language) }

    var body: some View {
        Heading(L("Captions"))
        if let work = editor.voiceWork, work != .cleaning(0) {
            VoiceProgress(editor: editor, work: work)
        } else if !editor.canListen {
            Note(L("This recording has no sound. Captions can be written by hand."))
        } else if editor.project.isDemo || Transcriber.isAvailable {
            Picker(L("Language spoken"), selection: Binding { language } set: { settings.values.captionLanguage = $0 }) {
                ForEach(Self.languages, id: \.self) { Text(Self.name(of: $0)).tag($0) }
            }
            .font(Tokens.Typography.body)
            Button { if editor.edits.captions.isEmpty { make() } else { isReplacing = true } } label: { Label(L("Make captions"), systemImage: "captions.bubble") }
                .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("makeCaptions")
                .confirmationDialog(L("Replace the captions?"), isPresented: $isReplacing) {
                    Button(L("Replace")) { make() }
                } message: { Text(L("The ones that are there now give way to new ones. You can undo it.")) }
            Note(needsDownload ? L("The first time, macOS downloads this language from Apple. Your recording stays on this Mac.") : L("Made on this Mac. The sound is not sent anywhere."))
                .task(id: language) {
                    let isInstalled = await Transcriber.isInstalled(language)
                    needsDownload = !editor.project.isDemo && !isInstalled
                }
        } else {
            Note(L("Automatic captions need macOS 26 or later. On this Mac, captions can be written by hand."))
        }
        Button { editor.addCaption() } label: { Label(L("Add a caption here"), systemImage: "plus") }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("addCaption")

        if !editor.edits.captions.isEmpty {
            Divider()
            if editor.hasPicture {
                SwitchRow(title: L("Show them on the video"), isOn: editor.binding(\.captionStyle.visible))
                if editor.edits.captionStyle.visible {
                    ChoiceBar(label: L("Place"), options: [.init(value: .bottom, title: L("Below")), .init(value: .top, title: L("Above"))], selection: editor.binding(\.captionStyle.place))
                    ValueSlider(title: L("Size"), value: editor.binding(\.captionStyle.size), range: 0.6...1.8, text: Fmt.percent)
                }
            }
            Button { editor.saveCaptionFile() } label: { Label(L("Save as a subtitle file…"), systemImage: "square.and.arrow.down") }.buttonStyle(SoftButtonStyle())
            Divider()
            LazyVStack(alignment: .leading, spacing: Tokens.Space.s) {
                ForEach(editor.edits.captions) { row($0) }
            }
            Button(L("Remove every caption")) { editor.change { $0.captions = [] } }.buttonStyle(SoftButtonStyle())
        }
    }

    private func make() { editor.makeCaptions(language: language) }

    private func row(_ caption: Caption) -> some View {
        let isSelected = editor.selection == .caption(caption.id)
        return VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
            HStack {
                Button(Fmt.clock(caption.start, tenths: true)) {
                    editor.selection = .caption(caption.id)
                    editor.pause()
                    editor.seek(to: caption.start + 0.01)
                }
                .buttonStyle(.plain).font(Tokens.Typography.captionStrong).monospacedDigit().foregroundStyle(Tokens.Palette.lens)
                .accessibilityLabel(L("Go to this caption"))
                if !editor.timeline.isKept((caption.start + caption.end) / 2) { Text(L("Removed")).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary) }
                Spacer()
                Button { editor.change { $0.captions.removeAll { $0.id == caption.id } } } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(Tokens.Palette.secondary).help(L("Remove this caption")).accessibilityLabel(L("Remove this caption"))
            }
            TextField(L("Caption"), text: Binding { editor.edits.captions.first { $0.id == caption.id }?.text ?? "" } set: { new in
                editor.change("caption\(caption.id)") { edits in if let index = edits.captions.firstIndex(where: { $0.id == caption.id }) { edits.captions[index].text = new } }
            }, axis: .vertical)
            .textFieldStyle(.plain).font(Tokens.Typography.body).focused($focused, equals: caption.id)
            .onSubmit { focused = nil }
        }
        .padding(Tokens.Space.s)
        .background(isSelected ? Tokens.Palette.lens.opacity(0.14) : Tokens.Palette.text.opacity(0.05), in: RoundedRectangle(cornerRadius: Tokens.Radius.medium))
    }

    /// The app speaks "en", and the list has regions.
    static func spoken(for language: AppLanguage) -> String { languages.first { $0.hasPrefix(language.rawValue) } ?? languages[0] }

    static let languages = ["pt-PT", "pt-BR", "en-US", "en-GB", "es-ES", "fr-FR", "de-DE", "it-IT"]

    private static func name(of language: String) -> String {
        let name = LanguageManager.shared.locale.localizedString(forIdentifier: language) ?? language
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

// MARK: - Pauses

struct SilencePanel: View {
    let editor: EditorModel
    @State private var minimum = 0.8
    @State private var keepsClicks = true

    var body: some View {
        Heading(L("Pauses"))
        if let silences = editor.silences {
            ValueSlider(title: L("Shortest pause to cut"), value: $minimum, range: 0.4...3) { L("%@ s", Fmt.number($0)) }
            if !editor.events.clicks.isEmpty { SwitchRow(title: L("Keep the moments with clicks"), isOn: $keepsClicks) }
            if silences.isEmpty {
                Note(L("There are no pauses this long."))
            } else {
                let count = silences.filter(\.isAccepted).count
                Text(count == 1 ? L("1 pause, %@ less", Fmt.clock(editor.silenceSaving, tenths: true)) : L("%1$lld pauses, %2$@ less", count, Fmt.clock(editor.silenceSaving, tenths: true)))
                    .font(Tokens.Typography.strong).monospacedDigit().accessibilityIdentifier("silenceSummary")
                Note(L("They are marked on the timeline. Click one there to keep it."))
            }
            HStack {
                Button(L("Cut them")) { withAnimation(Tokens.Motion.spring) { editor.removeSilences() } }
                    .buttonStyle(PrimaryButtonStyle()).disabled(!silences.contains(where: \.isAccepted)).accessibilityIdentifier("cutSilences")
                Button(L("Cancel")) { editor.silences = nil }.buttonStyle(SoftButtonStyle())
            }
            .onChange(of: minimum) { find() }
            .onChange(of: keepsClicks) { find() }
        } else {
            Button { find() } label: { Label(L("Find pauses"), systemImage: "waveform.badge.magnifyingglass") }
                .buttonStyle(SoftButtonStyle()).disabled(editor.microphoneWave == nil && editor.systemWave == nil).accessibilityIdentifier("findSilences")
            Note(L("Finds where nobody speaks. You choose what is cut, and it can always come back."))
        }
    }

    private func find() { editor.findSilences(minimum: minimum, keepsClicks: keepsClicks) }
}

struct CleanVoiceRow: View {
    let editor: EditorModel

    var body: some View {
        if case .cleaning = editor.voiceWork, let work = editor.voiceWork {
            VoiceProgress(editor: editor, work: work)
        } else {
            SwitchRow(title: L("Clean the voice"), detail: L("Takes out the noise of the room. The recorded sound is kept."), isOn: Binding { editor.edits.audio.cleanVoice } set: { editor.setCleanVoice($0) })
                .disabled(editor.voiceWork != nil).accessibilityIdentifier("cleanVoice")
        }
    }
}

// MARK: - Text, arrows and frames

struct AnnotationPanel: View {
    let editor: EditorModel

    var body: some View {
        Heading(L("Text and arrows"))
        HStack(spacing: Tokens.Space.xs) {
            ForEach(Annotation.Kind.allCases, id: \.self) { kind in
                Button { withAnimation(Tokens.Motion.elastic) { editor.addAnnotation(kind) } } label: { Label(kind.title, systemImage: kind.symbol).lineLimit(1).minimumScaleFactor(0.8) }
                    .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("add.\(kind.rawValue)")
            }
        }
        if case .annotation(let id) = editor.selection, let item = editor.edits.annotations.first(where: { $0.id == id }) {
            Divider()
            if item.kind == .text {
                TextField(L("Text"), text: value(id, \.text, ""), axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4).accessibilityIdentifier("annotationText")
            }
            ColorPicker(L("Colour"), selection: Binding { Color(cgColor: item.color.cgColor) } set: { color in
                guard let new = NSColor(color).usingColorSpace(.sRGB) else { return }
                value(id, \.color, item.color).wrappedValue = RGB(new.redComponent, new.greenComponent, new.blueComponent)
            }, supportsOpacity: false)
            ValueSlider(title: L("Size"), value: value(id, \.size, 1), range: 0.5...3, text: Fmt.percent)
            Note(editor.isStill ? L("Drag it on the preview to place it.") : L("Drag it on the preview to place it, and its ends on the timeline to choose when."))
            Button(L("Remove it")) { editor.deleteSelection() }.buttonStyle(SoftButtonStyle())
        } else {
            Note(L("They belong to the picture, and move with it during a zoom."))
        }
        if editor.edits.annotations.count > 1 || editor.isStill {
            ForEach(editor.edits.annotations) { item in
                Button {
                    editor.selection = .annotation(item.id)
                    if !editor.isStill, editor.playhead < item.start || editor.playhead > item.end { editor.seek(to: (item.start + item.end) / 2) }
                } label: { Label(item.kind == .text ? item.text : item.kind.title, systemImage: item.kind.symbol).lineLimit(1) }
                    .buttonStyle(SoftButtonStyle(isSelected: editor.selection == .annotation(item.id)))
            }
        }
    }

    private func value<Value: Equatable>(_ id: UUID, _ path: WritableKeyPath<Annotation, Value>, _ missing: Value) -> Binding<Value> {
        Binding { editor.edits.annotations.first { $0.id == id }?[keyPath: path] ?? missing } set: { new in
            editor.change("annotation\(id)\(path.hashValue)") { edits in
                if let index = edits.annotations.firstIndex(where: { $0.id == id }) { edits.annotations[index][keyPath: path] = new }
            }
        }
    }
}

@MainActor
extension Annotation.Kind {
    var title: String {
        switch self {
        case .text: L("Text")
        case .arrow: L("Arrow")
        case .frame: L("Frame")
        }
    }
    var symbol: String { [.text: "textformat", .arrow: "arrow.up.right", .frame: "rectangle"][self]! }
}
