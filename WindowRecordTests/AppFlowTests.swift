import AppKit
import AVFoundation
import CryptoKit
import RecordCore
import Testing
@testable import WindowRecord

/// The app itself, in demo mode, without touching the interface.
@Suite(.serialized) @MainActor
struct AppFlowTests {
    let model = AppModel.shared

    private func wait(_ seconds: Double = 20, until condition: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func ready() async throws {
        await model.start()
        await wait { !model.library.items.isEmpty && !model.catalog.displays.isEmpty }
        try #require(!model.library.items.isEmpty)
        #expect(model.isDemo)
    }

    private func hash(_ url: URL) throws -> SHA256Digest { SHA256.hash(data: try Data(contentsOf: url)) }

    @Test func recordPauseFinishEditExport() async throws {
        try await ready()
        let before = model.library.items.count
        model.settings.values.mode = .window
        model.chosenWindow = model.catalog.windows.first
        model.settings.values.camera = true
        model.settings.values.microphone = true
        model.record()
        await wait { model.recorder.phase == .recording && model.recorder.status.elapsed > 0.8 }
        #expect(model.recorder.phase == .recording)
        model.recorder.addMarker()

        model.recorder.togglePause()
        try await Task.sleep(for: .milliseconds(300))
        let paused = model.recorder.status.elapsed
        try await Task.sleep(for: .milliseconds(700))
        #expect(model.recorder.status.elapsed == paused)
        model.recorder.togglePause()
        await wait { model.recorder.status.elapsed > paused + 0.8 }
        model.recorder.finish()
        await wait { model.recorder.phase == .idle }

        #expect(model.library.items.count == before + 1)
        let editor = try #require(model.editor)
        #expect(editor.project.kind == .window)
        #expect(editor.events.markers.count == 1)
        #expect(editor.project.media.camera != nil && editor.project.media.microphone != nil && editor.project.media.system != nil)
        #expect(abs(editor.duration - paused) < 3)
        await wait { editor.isReady }

        let screen = editor.package.url.appendingPathComponent("screen.mov"), original = try hash(screen)
        let edits = editor.edits
        editor.seek(to: editor.duration / 2)
        editor.split()
        #expect(editor.timeline.segments.count == 2)
        editor.selection = .segment(editor.timeline.segments[1].id)
        editor.deleteSelection()
        #expect(editor.timeline.outputDuration < editor.duration * 0.6)
        editor.undo()
        editor.undo()
        #expect(editor.edits == edits)
        editor.redo()
        #expect(editor.timeline.segments.count == 2)
        editor.change { $0.look = LookPreset.lagoon.look }
        editor.addZoom(at: 0.4)
        editor.saveNow()
        #expect(try editor.package.load().edits == editor.edits)

        let job = try model.exports.add(editor.project, package: editor.package, settings: ExportSettings(format: .mp4, resolution: .p720, frameRate: 30, quality: 0.4))
        await wait(60) { job.isOver }
        #expect(job.state == .done)
        let length = try await AVURLAsset(url: job.url).load(.duration).seconds
        #expect(abs(length - editor.timeline.outputDuration) < 0.1)
        #expect(try hash(screen) == original)
        model.closeEditor()
    }

    @Test func discardLeavesNothing() async throws {
        try await ready()
        let before = model.library.items.count
        model.settings.values.mode = .display
        model.record()
        await wait { model.recorder.phase == .recording }
        let package = try #require(model.recorder.currentPackage)
        model.recorder.discard()
        await wait { model.recorder.phase == .idle }
        #expect(!FileManager.default.fileExists(atPath: package.url.path))
        #expect(model.library.items.count == before)
    }

    @Test func screenshotOpensInTheEditor() async throws {
        try await ready()
        model.settings.values.mode = .display
        model.takeScreenshot()
        await wait { model.editor?.isStill == true && model.editor?.still != nil }
        let editor = try #require(model.editor)
        let image = try #require(await editor.finishedImage())
        #expect(image.width == 1920 && image.height == 1200)
        model.closeEditor()
    }

    @Test func libraryRenamesDuplicatesAndRemembers() async throws {
        try await ready()
        let item = try #require(model.library.items.first)
        model.library.duplicate(item)
        let copy = try #require(model.library.items.first { $0.project.name == "\(item.project.name) copy" })
        #expect(copy.id != item.id)
        model.library.rename(copy, to: "Second: take/one")
        let renamed = try #require(model.library.items.first { $0.id == copy.id })
        #expect(renamed.package.url.deletingPathExtension().lastPathComponent == renamed.project.name)
        #expect(!renamed.project.name.contains("/"))
        model.library.update(renamed) { $0.tags = ["demo"]; $0.isFavourite = true }
        model.library.tag = "demo"
        #expect(model.library.visible.map(\.id) == [copy.id])
        model.library.tag = nil
        await model.library.reload(ignoring: nil)
        #expect(model.library.items.first { $0.id == copy.id }?.project.isFavourite == true)
    }

    @Test func captionsPausesTextAndCleanVoice() async throws {
        try await ready()
        let item = try #require(model.library.items.first { $0.project.media.microphone != nil })
        model.library.duplicate(item)
        let copy = try #require(model.library.items.first { $0.id != item.id && $0.project.name.hasPrefix(item.project.name) && $0.project.media.microphone != nil })
        model.edit(copy)
        let editor = try #require(model.editor)
        await wait { editor.isReady && editor.microphoneWave != nil }
        let voice = editor.package.url.appendingPathComponent("microphone.mov"), original = try hash(voice)

        editor.change { $0.captions = [] }
        editor.makeCaptions(language: "en-US")
        await wait { editor.voiceWork == nil }
        #expect(!editor.edits.captions.isEmpty && editor.problem == nil)
        let count = editor.edits.captions.count
        editor.undo()
        #expect(editor.edits.captions.isEmpty)
        editor.redo()
        #expect(editor.edits.captions.count == count)

        // The voice of the demo rests between phrases.
        editor.findSilences(minimum: 0.4, keepsClicks: false)
        let found = try #require(editor.silences)
        #expect(!found.isEmpty)
        let saving = editor.silenceSaving, before = editor.timeline.outputDuration
        #expect(saving > 0.3)
        editor.removeSilences()
        #expect(editor.silences == nil && abs(before - editor.timeline.outputDuration - saving) < 0.001)
        editor.undo()
        #expect(editor.timeline.outputDuration == before)
        editor.redo()

        editor.addAnnotation(.text)
        guard case .annotation(let id) = editor.selection else { Issue.record("the text is not selected"); return }
        editor.change { edits in edits.annotations[edits.annotations.firstIndex { $0.id == id }!].text = "Olá" }
        editor.addAnnotation(.arrow)
        editor.deleteSelection()
        #expect(editor.edits.annotations.map(\.text) == ["Olá"])

        editor.setCleanVoice(true)
        await wait { editor.voiceWork == nil }
        #expect(editor.edits.audio.cleanVoice || editor.problem != nil)
        #expect(try hash(voice) == original)
        editor.saveNow()
        #expect(try editor.package.load().edits == editor.edits)

        let job = try model.exports.add(editor.project, package: editor.package, settings: ExportSettings(format: .mp4, resolution: .p720, frameRate: 30, quality: 0.4), savesCaptions: true)
        await wait(60) { job.isOver }
        #expect(job.state == .done)
        let text = try String(contentsOf: job.url.deletingPathExtension().appendingPathExtension("srt"), encoding: .utf8)
        #expect(text.hasPrefix("1\n00:00:") && text.contains(" --> "))
        #expect(abs(try await AVURLAsset(url: job.url).load(.duration).seconds - editor.timeline.outputDuration) < 0.1)
        model.closeEditor()
    }

    @Test func interruptedRecordingIsOffered() async throws {
        try await ready()
        let item = try #require(model.library.items.first)
        model.library.duplicate(item)
        let copy = try #require(model.library.items.first { $0.id != item.id && $0.project.name.hasPrefix(item.project.name) })
        var project = try copy.package.load()
        project.isFinished = false
        project.duration = 0
        try copy.package.save(project)
        await model.library.reload(ignoring: nil)
        #expect(model.library.interrupted == [copy.package])
        _ = try await model.library.recover(copy.package)
        #expect(model.library.interrupted.isEmpty)
        let back = try #require(model.library.items.first { $0.package == copy.package })
        #expect(abs(back.project.duration - item.project.duration) < 0.2)
    }
}

@Suite(.serialized) @MainActor
struct SettingsTests {
    @Test func languageChangesAtOnce() {
        let language = LanguageManager.shared, before = language.language
        language.language = .portuguese
        #expect(L("Settings") == "Definições")
        #expect(Fmt.recordings(1) == "1 gravação" && Fmt.recordings(4) == "4 gravações")
        #expect(L("%1$@, from %2$@ to %3$@", "a", "b", "c") == "a, de b a c")
        language.language = .english
        #expect(L("Settings") == "Settings")
        language.language = before
    }

    @Test func appearanceChangesAtOnce() {
        let settings = AppSettings.shared, before = settings.values.appearance
        settings.values.appearance = .dark
        #expect(NSApp.appearance?.name == .darkAqua)
        settings.values.appearance = .light
        #expect(NSApp.appearance?.name == .aqua)
        settings.values.appearance = .system
        #expect(NSApp.appearance == nil)
        settings.values.appearance = before
    }

    @Test func shortcutsNeedAModifierAndHaveNames() {
        #expect(HotKeyAction.record.standard.display == "⌥⌘R")
        #expect(Set(HotKeyAction.allCases.map(\.standard)).count == HotKeyAction.allCases.count)
    }

    @Test func creditsAreExact() {
        #expect(Links.author == "Developed by David Arsénio Martins")
        #expect(Links.website == "https://ividi.dev/" && Links.github == "https://github.com/VidiPT89/")
    }

    @Test func diagnosticsHaveNoNames() {
        let report = Diagnostics.report()
        #expect(!report.contains(NSUserName()) && !report.contains(NSFullUserName()))
        for item in AppModel.shared.library.items { #expect(!report.contains(item.project.name)) }
    }

    @Test func areaStaysInside() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 80)
        #expect(CGRect(x: 90, y: -20, width: 30, height: 30).kept(in: bounds) == CGRect(x: 70, y: 0, width: 30, height: 30))
    }

    @Test func looksBlendFromOneToTheOther() {
        let a = LookPreset.ember.look, b = LookPreset.paper.look
        #expect(abs(a.blended(with: b, amount: 0).padding - a.padding) < 0.0001)
        #expect(abs(a.blended(with: b, amount: 1).padding - b.padding) < 0.0001)
        #expect(a.blended(with: b, amount: 0.5).background.colors.count == 3)
    }
}
