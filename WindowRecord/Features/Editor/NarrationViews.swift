import RecordCore
import SwiftUI

// MARK: - Voice

struct NarrationPanel: View {
    let editor: EditorModel
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Heading(L("Voice-over"))
        Button { withAnimation(Tokens.Motion.ease) { editor.startNarration() } } label: { Label(L("Record from here"), systemImage: "mic.fill") }
            .buttonStyle(PrimaryButtonStyle(tint: Tokens.Palette.record)).disabled(!editor.isReady).accessibilityIdentifier("recordNarration")
        Note(L("Speak while the video plays. Recording again over a sentence replaces only that sentence."))
        SwitchRow(title: L("Hear the video while you speak"), detail: L("Use headphones, or the microphone records it too."), isOn: $settings.values.hearsVideoInNarration)
        if !editor.edits.narrations.isEmpty {
            ValueSlider(title: L("Volume"), value: editor.binding(\.audio.narrationVolume), range: 0...1, text: Fmt.percent)
            if editor.project.media.microphone != nil {
                SwitchRow(title: L("Silence the recorded voice under it"), isOn: editor.binding(\.audio.narrationReplacesVoice))
            }
            if case .narration = editor.selection {
                Button(L("Remove this voice")) { editor.deleteSelection() }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("removeNarration")
            } else {
                Note(L("Click one on the timeline to move it or remove it."))
            }
        }
    }
}

/// Over the preview while a voice is recorded: the countdown, and then the way to stop.
struct NarrationStage: View {
    let editor: EditorModel
    let take: NarrationTake
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Above, where it hides neither the captions nor the camera.
        ZStack(alignment: .top) {
            if case .counting(let number) = take.phase {
                Tokens.Palette.veil(0.45)
                Text(verbatim: "\(number)").font(.system(size: 110, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Tokens.Palette.paper)
                    .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                    .animation(Tokens.Motion.adaptive(Tokens.Motion.elastic, reduceMotion), value: number)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(L("Starts in %lld", number))
            }
            HStack(spacing: Tokens.Space.m) {
                Circle().fill(Tokens.Palette.record).frame(width: 10, height: 10).opacity(take.phase == .recording ? 1 : 0.35).accessibilityHidden(true)
                Text(Fmt.clock(take.phase == .recording ? max(0, editor.position - take.origin) : 0, tenths: true)).font(Tokens.Typography.clock).foregroundStyle(Tokens.Palette.paper)
                    .accessibilityLabel(L("Recording your voice"))
                LevelMeter(level: take.level)
                Button(L("Stop")) { editor.finishNarration() }.buttonStyle(PrimaryButtonStyle(tint: Tokens.Palette.record))
                    .disabled(take.phase != .recording).accessibilityIdentifier("stopNarration")
                Button(L("Cancel")) { editor.cancelNarration() }.buttonStyle(.plain).font(Tokens.Typography.strong).foregroundStyle(Tokens.Palette.paper)
            }
            .padding(.horizontal, Tokens.Space.l).padding(.vertical, Tokens.Space.s)
            .background(Tokens.Palette.veil(0.85), in: Capsule())
            .fixedSize()
            .padding(.top, Tokens.Space.s)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("narrationStage")
    }
}

// MARK: - Music

struct MusicPanel: View {
    let editor: EditorModel

    var body: some View {
        let music = editor.edits.music
        Heading(L("Music"))
        if music.file == nil {
            Button { editor.chooseMusic() } label: { Label(L("Choose a song…"), systemImage: "music.note") }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("chooseMusic")
            Note(L("It plays under the whole video, and starts over if the video is longer. Use only music you have the right to use."))
        } else {
            Label(music.name, systemImage: "music.note").font(Tokens.Typography.body).lineLimit(1).truncationMode(.middle)
            HStack {
                Button(L("Change…")) { editor.chooseMusic() }.buttonStyle(SoftButtonStyle())
                Button(L("Remove the music")) { editor.change { $0.music = Music() } }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("removeMusic")
            }
            ValueSlider(title: L("Volume"), value: editor.binding(\.music.volume), range: 0...1, text: Fmt.percent)
            SwitchRow(title: L("Lower the music while someone speaks"), isOn: editor.binding(\.music.ducking))
            SwitchRow(title: L("Start and end gently"), isOn: editor.binding(\.music.fades))
        }
    }
}
