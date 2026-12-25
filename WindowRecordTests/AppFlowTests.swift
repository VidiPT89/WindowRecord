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
        model.recorder.toggleMute()
        #expect(model.recorder.isMuted)
        await wait { model.recorder.status.elapsed > paused + 0.8 }
        #expect(model.recorder.status.microphoneLevel == 0)
        model.recorder.toggleMute()
        #expect(!model.recorder.isMuted)
        model.recorder.finish()
        await wait { model.recorder.phase == .idle }

        #expect(model.library.items.count == before + 1)
        let editor = try #require(model.editor)
        #expect(editor.project.kind == .window)
        #expect(editor.events.markers.count == 1)
        #expect(editor.edits.chapters.map(\.time) == editor.events.markers)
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
        model.rename(renamed, to: renamed.project.name.uppercased())
        #expect(model.library.items.first { $0.id == copy.id }?.project.name == renamed.project.name.uppercased())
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

    /// The library keeps its own copy of every project, which can be older than what the editor saved.
    @Test func openingAgainNeverBringsOldEditsBack() async throws {
        try await ready()
        let item = try #require(model.library.items.first { $0.project.hasPicture })
        model.library.duplicate(item)
        let copy = try #require(model.library.items.first { $0.id != item.id && $0.project.name.hasPrefix(item.project.name) && $0.project.hasPicture })
        model.edit(copy)
        let first = try #require(model.editor)
        first.change { $0.look = LookPreset.meadow.look }
        let edits = first.edits
        first.saveNow()
        // The same old item, before the library knows about the change.
        model.edit(copy)
        #expect(model.editor?.edits == edits)
        model.closeEditor()
        #expect(try copy.package.load().edits == edits)
    }

    @Test func tryingAgainKeepsAnotherExport() async throws {
        try await ready()
        let item = try #require(model.library.items.first { $0.project.hasPicture })
        let settings = ExportSettings(format: .mp4, resolution: .p720, frameRate: 24, quality: 0.2)
        let first = try model.exports.add(item.project, package: item.package, settings: settings)
        let count = model.library.items.count
        model.trash([item])
        model.rename(item, to: "Moved")
        #expect(model.library.items.count == count && FileManager.default.fileExists(atPath: item.package.url.path))
        model.exports.cancel(first)
        await wait { first.isOver }
        #expect(first.state == .cancelled)
        let second = try model.exports.add(item.project, package: item.package, settings: settings)
        await wait(60) { second.isOver }
        #expect(second.state == .done && second.url == first.url)
        model.retry(first)
        let third = try #require(model.exports.jobs.first)
        #expect(third.url != second.url)
        model.exports.cancel(third)
        await wait { third.isOver }
        #expect(FileManager.default.fileExists(atPath: second.url.path))
    }

    @Test func theFirstTryDoesNotEndAnotherRecording() async throws {
        try await ready()
        let countdown = model.settings.values.countdown
        model.settings.values.mode = .display
        model.settings.values.countdown = 3
        model.testRecording()
        await wait { if case .countdown = model.recorder.phase { true } else { false } }
        model.recorder.cancelCountdown()
        #expect(model.recorder.phase == .idle)
        model.settings.values.countdown = 0
        model.record()
        await wait { model.recorder.status.elapsed > 6 || (model.recorder.phase == .idle && model.editor != nil) }
        #expect(model.recorder.phase == .recording)
        model.recorder.discard()
        await wait { model.recorder.phase == .idle }
        model.settings.values.countdown = countdown
    }

    /// The position must not jump while the old cuts are still playing.
    @Test func trimmingWhilePlayingKeepsThePlace() async throws {
        try await ready()
        let item = try #require(model.library.items.filter { $0.project.hasPicture && $0.project.kind != .image }.max { $0.project.duration < $1.project.duration })
        model.library.duplicate(item)
        let copy = try #require(model.library.items.first { $0.id != item.id && $0.project.duration == item.project.duration && $0.project.name.hasPrefix(item.project.name) })
        model.edit(copy)
        let editor = try #require(model.editor)
        await wait { editor.isReady }
        editor.seek(to: 3)
        try await Task.sleep(for: .milliseconds(400))
        editor.play()
        try await Task.sleep(for: .milliseconds(500))
        let before = editor.playhead
        editor.trimStart()
        try await Task.sleep(for: .milliseconds(500))
        #expect(editor.playhead >= before - 0.1 && editor.playhead < before + 1.5)
        model.closeEditor()
    }

    @Test func aSetupBringsEverythingBack() {
        let before = model.settings.values
        defer { model.settings.values = before }
        model.settings.values.mode = .area
        model.settings.values.lastArea = SavedArea(displayID: 1, rect: CGRect(x: 1, y: 2, width: 300, height: 200))
        model.settings.values.microphone = true
        model.settings.values.countdown = 10
        model.settings.values.save(setupNamed: "Lesson")
        let setup = model.settings.values.setups[0]
        #expect(model.settings.values.isUsing(setup))
        model.settings.values.mode = .display
        model.settings.values.countdown = 0
        model.settings.values.microphone = false
        model.settings.values.lastArea = nil
        #expect(!model.settings.values.isUsing(setup))
        model.use(setup)
        #expect(model.settings.values.isUsing(setup) && model.settings.values.lastArea == setup.area)
        // The same name replaces, whatever the capitals.
        model.settings.values.countdown = 5
        model.settings.values.save(setupNamed: "lesson")
        #expect(model.settings.values.setups.map(\.countdown) == [5] && model.settings.values.setups[0].id == setup.id)
    }

    @Test func titlesWatermarkAndChapters() async throws {
        try await ready()
        defer { BrandStore.forget() }
        model.edit(try #require(model.library.items.first { $0.project.kind != .image && $0.project.hasPicture }))
        let editor = try #require(model.editor)
        await wait { editor.isReady }
        let before = editor.project.outputDuration
        editor.change { edits in
            edits.opening.visible = true
            edits.opening.title = "Hello"
            edits.opening.seconds = 2
            edits.closing = edits.opening
        }
        #expect(editor.project.outputDuration == before + 4)
        // Past the delay before the video is put together again.
        try await Task.sleep(for: .milliseconds(400))
        editor.show(.opening)
        #expect(editor.cardPlace == .opening && editor.position < 2)
        editor.show(.closing)
        #expect(editor.cardPlace == .closing && editor.position > before + 2)
        editor.seek(to: 1)
        #expect(editor.cardPlace == nil && abs(editor.position - 3) < 0.001 && editor.playhead == 1)
        editor.step(-2)
        #expect(editor.cardPlace == .opening)

        // On a title nothing is trimmed, a cover lands in the picture and lasts, and choosing it shows the recording.
        editor.show(.closing)
        let timeline = editor.edits.timeline
        editor.trimStart()
        #expect(editor.edits.timeline == timeline)
        editor.crop(CGRect(x: 0, y: 0, width: 0.3, height: 1))
        editor.addRedaction()
        let cover = try #require(editor.edits.redactions.last)
        #expect(cover.rect.maxX <= 0.3 && cover.end - cover.start >= 0.5 && editor.cardPlace == nil)
        editor.deleteSelection()
        editor.crop(nil)
        editor.startCropping()
        editor.endCropping()

        // A change of sound in the middle of a title goes on from the same place.
        editor.show(.opening)
        editor.step(-1)
        let place = editor.position
        editor.change { $0.audio.systemVolume = 0.5 }
        try await Task.sleep(for: .milliseconds(400))
        #expect(editor.position == place && editor.cardPlace == .opening && editor.cropPicture == nil)

        // From the start of the recording, playing begins with the title and then moves on.
        editor.seek(to: 0)
        editor.play()
        await wait(3) { editor.position > 0 && editor.position < 1 }
        #expect(editor.isPlaying && editor.cardPlace == .opening)
        await wait(6) { editor.cardPlace == nil && editor.playhead > 0.2 }
        #expect(editor.playhead > 0.2 && editor.position > 2)
        editor.pause()

        editor.change { $0.chapters = [] }
        editor.seek(to: 1)
        editor.addChapter()
        editor.addChapter()
        #expect(editor.edits.chapters.map(\.time) == [1])
        #expect(editor.chapterEntries.map(\.second) == [0])

        // The brand goes with its logo to another recording, and survives this one.
        let logo = editor.package.url.appendingPathComponent("watermark-test.png")
        try RecordingPackage.write(try #require(await editor.finishedImage()), to: logo, type: .png)
        editor.change { $0.watermark.visible = true; $0.watermark.image = "watermark-test.png" }
        editor.keepBrand()
        #expect(editor.problem == nil && model.settings.values.brand?.closing == editor.edits.closing && model.settings.values.brand?.watermark == editor.edits.watermark)
        var still = editor.project
        still.kind = .image
        still.edits.closing = TitleCard()
        #expect(Brand(still, replacing: model.settings.values.brand).closing == editor.edits.closing)
        let package = try RecordingPackage.create(named: "Brand", in: model.settings.recordingsFolder)
        defer { try? FileManager.default.removeItem(at: package.url) }
        var edits = Edits()
        BrandStore.apply(model.settings.values.brand, to: &edits, in: package)
        #expect(edits.watermark == editor.edits.watermark && edits.closing == editor.edits.closing && !edits.opening.visible)
        #expect(FileManager.default.fileExists(atPath: package.url.appendingPathComponent("watermark-test.png").path))
        BrandStore.forget()
        #expect(model.settings.values.brand == nil && !FileManager.default.fileExists(atPath: BrandStore.folder.path))
        try? FileManager.default.removeItem(at: logo)
        editor.undo()
        model.closeEditor()
    }

    @Test func croppingAndSavingAMoment() async throws {
        try await ready()
        model.edit(try #require(model.library.items.first { $0.project.kind != .image && $0.project.hasPicture }))
        let editor = try #require(model.editor)
        await wait { editor.isReady }
        editor.startCropping()
        await wait { editor.cropPicture != nil }
        #expect(editor.cropPicture != nil)
        editor.crop(CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        editor.endCropping()
        editor.seek(to: editor.duration / 2)
        let url = try await editor.saveImage(.png)
        defer { try? FileManager.default.removeItem(at: url) }
        let image = try #require(NSImage(contentsOf: url)?.representations.first)
        #expect(image.pixelsWide == Int(editor.project.pixelWidth / 2) && image.pixelsHigh == Int(editor.project.pixelHeight))
        editor.crop(CanvasSettings.whole)
        #expect(editor.edits.canvas.crop == nil)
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
    @Test func captionsStartInTheLanguageOfTheApp() {
        for language in AppLanguage.allCases {
            let spoken = CaptionPanel.spoken(for: language)
            #expect(CaptionPanel.languages.contains(spoken) && spoken.hasPrefix(language.rawValue))
        }
    }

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

    @Test func blocksAtTheSameTimeGetTheirOwnRow() {
        #expect(Rows([(0, 3), (1, 4), (3, 5), (3.5, 6)]).places == [0, 1, 0, 2])
        #expect(Rows([]).count == 0)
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
