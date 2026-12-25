import AppKit
import RecordCore
import SwiftUI
import UniformTypeIdentifiers

/// The watermark and the closing title that new recordings start with.
///
/// Like `SavedSetup`, it is not completed with defaults when it is read: a new field in it has to be optional.
struct Brand: Codable, Equatable {
    var watermark: Watermark
    var closing: TitleCard

    /// - Parameter kept: the one there is now. An image has no closing title, so that one stays.
    init(_ project: Project, replacing kept: Brand?) {
        watermark = project.edits.watermark
        closing = project.kind == .image ? kept?.closing ?? TitleCard() : project.edits.closing
    }
}

/// The logo is copied out of the recording, so it stays when that recording goes away.
@MainActor
enum BrandStore {
    static var folder: URL {
        if AppEnvironment.isScratch { return AppEnvironment.scratchFolder.appendingPathComponent("Brand") }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WindowRecord/Brand")
    }

    static func keep(_ project: Project, from package: RecordingPackage) throws {
        let files = FileManager.default
        let old = AppSettings.shared.values.brand, new = project.edits.watermark.image
        // The names are never used twice, so the same name is the same picture.
        if let new, !files.fileExists(atPath: folder.appendingPathComponent(new).path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: package.url.appendingPathComponent(new), to: folder.appendingPathComponent(new))
        }
        AppSettings.shared.values.brand = Brand(project, replacing: old)
        if let old = old?.watermark.image, old != new { try? files.removeItem(at: folder.appendingPathComponent(old)) }
    }

    static func forget() {
        AppSettings.shared.values.brand = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// Puts the brand on a new recording. A logo that cannot be copied is left out.
    static func apply(_ brand: Brand?, to edits: inout Edits, in package: RecordingPackage) {
        guard let brand else { return }
        edits.closing = brand.closing
        var mark = brand.watermark
        if let name = mark.image {
            let place = package.url.appendingPathComponent(name)
            do {
                if !FileManager.default.fileExists(atPath: place.path) { try FileManager.default.copyItem(at: folder.appendingPathComponent(name), to: place) }
            } catch {
                mark.image = nil
                mark.visible = mark.visible && !mark.text.isEmpty
            }
        }
        edits.watermark = mark
    }
}

// MARK: - Watermark and titles

struct BrandPanel: View {
    let editor: EditorModel
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        let mark = editor.edits.watermark
        Heading(L("Watermark"))
        SwitchRow(title: L("Show a watermark"), isOn: editor.binding(\.watermark.visible)).accessibilityIdentifier("watermark")
        if mark.visible {
            HStack {
                Button(mark.image == nil ? L("Choose a logo…") : L("Choose another logo…")) { editor.chooseLogo() }.buttonStyle(SoftButtonStyle())
                if mark.image != nil { Button(L("Use text")) { editor.change { $0.watermark.image = nil } }.buttonStyle(SoftButtonStyle()) }
            }
            if mark.image == nil {
                TextField(L("Your name or website"), text: editor.binding(\.watermark.text)).textFieldStyle(.roundedBorder).accessibilityIdentifier("watermarkText")
            }
            corners(mark.place)
            ValueSlider(title: L("Size"), value: editor.binding(\.watermark.size), range: 0.5...2.5, text: Fmt.percent)
            ValueSlider(title: L("Opacity"), value: editor.binding(\.watermark.opacity), range: 0.2...1, text: Fmt.percent)
        }
        if !editor.isStill {
            Divider()
            Heading(L("Opening title"))
            card(\.opening, .opening, title: editor.project.name)
            Divider()
            Heading(L("Closing title"))
            card(\.closing, .closing, title: L("Thank you for watching"))
        }
        Divider()
        SwitchRow(title: L("Use in new recordings"), detail: editor.isStill ? L("Keeps this watermark for the next ones") : L("Keeps this watermark and this closing title for the next ones"),
                  isOn: Binding { settings.values.brand != nil } set: { $0 ? editor.keepBrand() : BrandStore.forget() })
            .accessibilityIdentifier("keepBrand")
        if let brand = settings.values.brand, brand != Brand(editor.project, replacing: brand) {
            Button(L("Update with this recording")) { editor.keepBrand() }.buttonStyle(SoftButtonStyle())
        }
    }

    private func corners(_ place: Watermark.Place) -> some View {
        let places: [(Watermark.Place, String, String)] = [(.topLeft, "arrow.up.left", L("Top left")), (.topRight, "arrow.up.right", L("Top right")),
                                                           (.bottomLeft, "arrow.down.left", L("Bottom left")), (.bottomRight, "arrow.down.right", L("Bottom right"))]
        return HStack(spacing: Tokens.Space.xs) {
            ForEach(places, id: \.0) { item, symbol, title in
                IconButton(symbol: symbol, title: title, isSelected: item == place) { editor.change { $0.watermark.place = item } }
            }
        }
    }

    @ViewBuilder private func card(_ path: WritableKeyPath<Edits, TitleCard>, _ place: EditorModel.CardPlace, title: String) -> some View {
        SwitchRow(title: place == .opening ? L("Start with a title") : L("End with a title"), isOn: Binding { editor.edits[keyPath: path].visible } set: { isOn in
            editor.change { edits in
                edits[keyPath: path].visible = isOn
                if isOn, edits[keyPath: path].title.isEmpty, edits[keyPath: path].subtitle.isEmpty { edits[keyPath: path].title = title }
            }
            if isOn { editor.show(place) }
        })
        .accessibilityIdentifier(place == .opening ? "openingTitle" : "closingTitle")
        if editor.edits[keyPath: path].visible {
            let field = { (part: WritableKeyPath<TitleCard, String>) in
                Binding { editor.edits[keyPath: path][keyPath: part] } set: { new in
                    editor.change("\(path.hashValue)\(part.hashValue)") { $0[keyPath: path][keyPath: part] = new }
                    editor.show(place)
                }
            }
            TextField(L("Title"), text: field(\.title)).textFieldStyle(.roundedBorder)
            TextField(L("Subtitle"), text: field(\.subtitle)).textFieldStyle(.roundedBorder)
            ValueSlider(title: L("Duration"), value: Binding { editor.edits[keyPath: path].seconds } set: { new in
                editor.change("\(path.hashValue)seconds") { $0[keyPath: path].seconds = (new * 10).rounded() / 10 }
            }, range: TitleCard.range) { L("%@ s", Fmt.number($0)) }
            Button { editor.show(place) } label: { Label(L("See it"), systemImage: "eye") }.buttonStyle(SoftButtonStyle())
        }
    }
}

extension EditorModel {
    func chooseLogo() {
        guard let name = chooseImage(named: "watermark") else { return }
        change { $0.watermark.image = name }
    }

    func keepBrand() {
        do { try BrandStore.keep(project, from: package) } catch { problem = describe(error) }
    }

    // MARK: Chapters

    var chapterEntries: [Chapters.Entry] { Chapters.entries(of: project, opening: L("Introduction")) }

    func addChapter() {
        let time = playhead
        guard !edits.chapters.contains(where: { abs($0.time - time) < 0.5 }) else { return }
        change { $0.chapters = ($0.chapters + [Chapter(time: time, title: L("Chapter %lld", $0.chapters.count + 1))]).sorted { $0.time < $1.time } }
    }

    func chaptersFromMarkers() { change { $0.chapters = Self.chapters(from: events.markers) } }

    static func chapters(from markers: [Double]) -> [Chapter] {
        markers.sorted().enumerated().map { Chapter(time: $1, title: L("Chapter %lld", $0 + 1)) }
    }
}

// MARK: - Chapters

struct ChapterPanel: View {
    let editor: EditorModel
    @Environment(AppModel.self) private var model

    var body: some View {
        let chapters = editor.edits.chapters, entries = editor.chapterEntries
        Heading(L("Chapters"))
        Note(L("Names for the parts of the video, ready to paste in the description on YouTube."))
        Button { withAnimation(Tokens.Motion.spring) { editor.addChapter() } } label: { Label(L("Add a chapter here"), systemImage: "plus") }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("addChapter")
        if chapters.isEmpty, !editor.events.markers.isEmpty {
            Button { withAnimation(Tokens.Motion.spring) { editor.chaptersFromMarkers() } } label: { Label(L("Make them from the markers"), systemImage: "flag") }.buttonStyle(SoftButtonStyle())
        }
        if !chapters.isEmpty {
            ForEach(chapters) { row($0) }
            Divider()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Chapters.text(entries), forType: .string)
                model.show(L("The chapters are on the clipboard"), symbol: "checkmark.circle.fill")
            } label: { Label(L("Copy the list"), systemImage: "doc.on.doc") }
                .buttonStyle(PrimaryButtonStyle()).disabled(entries.isEmpty).accessibilityIdentifier("copyChapters")
            Text(Chapters.text(entries)).font(Tokens.Typography.caption).monospacedDigit().foregroundStyle(Tokens.Palette.secondary).textSelection(.enabled)
            if !Chapters.areReady(entries, duration: editor.project.outputDuration) {
                Note(L("YouTube shows them from 3 chapters on, each at least 10 seconds long."))
            }
            Button(L("Remove every chapter")) { editor.change { $0.chapters = [] } }.buttonStyle(SoftButtonStyle())
        }
    }

    private func row(_ chapter: Chapter) -> some View {
        HStack(spacing: Tokens.Space.s) {
            Button(Fmt.clock(chapter.time)) {
                editor.pause()
                editor.seek(to: chapter.time)
            }
            .buttonStyle(.plain).font(Tokens.Typography.captionStrong).monospacedDigit().foregroundStyle(Tokens.Palette.lens).accessibilityLabel(L("Go to this chapter"))
            TextField(L("Name"), text: Binding { editor.edits.chapters.first { $0.id == chapter.id }?.title ?? "" } set: { new in
                editor.change("chapter\(chapter.id)") { edits in if let index = edits.chapters.firstIndex(where: { $0.id == chapter.id }) { edits.chapters[index].title = new } }
            })
            .textFieldStyle(.plain).font(Tokens.Typography.body)
            if !editor.timeline.isKept(chapter.time) { Text(L("Removed")).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary) }
            Button { withAnimation(Tokens.Motion.spring) { editor.change { $0.chapters.removeAll { $0.id == chapter.id } } } } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(Tokens.Palette.secondary).help(L("Remove this chapter")).accessibilityLabel(L("Remove this chapter"))
        }
        .padding(Tokens.Space.s)
        .background(Tokens.Palette.text.opacity(0.05), in: RoundedRectangle(cornerRadius: Tokens.Radius.medium))
    }
}
