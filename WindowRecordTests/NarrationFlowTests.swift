import AVFoundation
import Foundation
import RecordCore
import Testing
@testable import WindowRecord

extension AppFlowTests {
    /// A copy of a demo recording, open in the editor.
    private func copyInEditor() async throws -> EditorModel {
        try await ready()
        let item = try #require(model.library.items.first { $0.project.media.camera != nil && $0.project.media.microphone != nil && $0.project.duration > 3 })
        let known = Set(model.library.items.map(\.id))
        model.library.duplicate(item)
        model.edit(try #require(model.library.items.first { !known.contains($0.id) }))
        let editor = try #require(model.editor)
        await wait { editor.isReady && editor.microphoneWave != nil }
        // It can be a copy left by another test, with its cuts, voices and songs.
        editor.change { edits in
            edits = Edits()
            edits.timeline = Timeline(duration: editor.duration)
        }
        return editor
    }

    @Test func aVoiceIsRecordedOverTheVideo() async throws {
        let editor = try await copyInEditor()
        defer { model.closeEditor() }
        editor.change { edits in
            edits.opening.visible = true
            edits.opening.title = "Title"
        }
        editor.seek(to: 2)
        editor.startNarration()
        await wait { editor.take?.phase == .recording }
        let take = try #require(editor.take), before = editor.edits
        // Nothing can change under a voice that is being recorded.
        editor.change { $0.look.padding = 0.2 }
        editor.undo()
        #expect(editor.edits == before)
        await wait { editor.position - take.origin > 1.2 }
        editor.finishNarration()
        #expect(editor.take == nil && !editor.isPlaying && !editor.player.isMuted)
        let voice = try #require(editor.edits.narrations.first)
        #expect(abs(voice.start - 2) < 0.1, "it starts at \(voice.start)")
        #expect(abs(voice.length - 1.2) < 0.4, "it lasts \(voice.length)")
        // The countdown was heard too, and is left out.
        #expect(voice.offset > 0.1)
        #expect(editor.selection == .narration(voice.id))
        let file = editor.package.url.appendingPathComponent(voice.file)
        #expect(try await AVURLAsset(url: file).load(.duration).seconds >= voice.offset + voice.length - 0.05)

        editor.undo()
        #expect(editor.edits.narrations.isEmpty)
        editor.redo()
        #expect(editor.edits.narrations == [voice])
        editor.deleteSelection()
        #expect(editor.edits.narrations.isEmpty || editor.selection == nil)
    }

    @Test func aCancelledVoiceLeavesNothing() async throws {
        let editor = try await copyInEditor()
        defer { model.closeEditor() }
        func voices() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: editor.package.url.path).filter { $0.hasPrefix("voice-") } }
        let edits = editor.edits, files = try voices()
        editor.startNarration()
        await wait { editor.take?.phase == .recording && editor.position > 0.5 }
        editor.cancelNarration()
        try await Task.sleep(for: .milliseconds(200))
        #expect(editor.take == nil && editor.edits == edits)
        #expect(try voices() == files)
        // Also during the countdown.
        editor.startNarration()
        editor.cancelNarration()
        try await Task.sleep(for: .milliseconds(600))
        #expect(editor.take == nil && !editor.isPlaying && editor.edits == edits)
        #expect(try voices() == files)
    }

    @Test func aVoiceEndsWithTheVideo() async throws {
        let editor = try await copyInEditor()
        defer { model.closeEditor() }
        editor.seek(to: editor.duration - 1)
        editor.startNarration()
        await wait { editor.take?.phase == .recording }
        await wait { editor.take == nil }
        let voice = try #require(editor.edits.narrations.first)
        #expect(abs(voice.start + voice.length - editor.duration) < 0.15)
    }

    @Test func aSongIsCopiedAndPlaysInTheExport() async throws {
        let editor = try await copyInEditor()
        defer { model.closeEditor() }
        let song = editor.package.url.appendingPathComponent("microphone.mov")
        await editor.addMusic(song)
        #expect(editor.problem == nil && editor.edits.music.name == "microphone")
        let copy = editor.package.url.appendingPathComponent(try #require(editor.edits.music.file))
        #expect(FileManager.default.contentsEqual(atPath: song.path, andPath: copy.path))
        editor.change { $0.audio.microphoneMuted = true; $0.audio.systemMuted = true; $0.camera.backdrop = .remove }
        let job = try model.exports.add(editor.project, package: editor.package, settings: ExportSettings(format: .mp4, resolution: .p720, frameRate: 30, quality: 0.4))
        await wait(60) { job.isOver }
        #expect(job.state == .done)
        #expect((await Waveform.load(job.url)?.peaks.max() ?? 0) > 0.02)

        await editor.addMusic(editor.package.projectURL)
        #expect(editor.problem != nil && editor.edits.music.name == "microphone")
    }
}
