import RecordCore
import SwiftUI

/// The picture of a recording, or a symbol when it has none.
struct Thumbnail: View {
    let image: NSImage?
    let kind: RecordingKind

    var body: some View {
        ZStack {
            Tokens.Palette.well
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: kind == .audio ? "waveform" : "film").font(.system(size: 22, weight: .light)).foregroundStyle(Tokens.Palette.secondary)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Moves through the recording as the pointer crosses it.
private struct ScrubThumbnail: View {
    let item: LibraryItem
    @State private var frames: [Int: CGImage] = [:]
    @State private var place: Double?
    @State private var loading: Task<Void, Never>?
    private static let count = 12

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                let frame = place.flatMap { place in nearest(Int(place * Double(Self.count))) }
                if let frame {
                    Color.black
                    Image(decorative: frame, scale: 1).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                } else {
                    Thumbnail(image: item.thumbnail, kind: item.project.kind).frame(width: geometry.size.width, height: geometry.size.height)
                }
                if let place, item.project.kind != .image {
                    Rectangle().fill(Tokens.Palette.record).frame(width: 2).offset(x: place * geometry.size.width)
                }
            }
            .clipped()
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    place = min(max(point.x / geometry.size.width, 0), 0.999)
                    load()
                case .ended:
                    place = nil
                    loading?.cancel()
                    loading = nil
                }
            }
        }
    }

    private func nearest(_ index: Int) -> CGImage? {
        frames.min { abs($0.key - index) < abs($1.key - index) }?.value
    }

    private func load() {
        guard loading == nil, frames.count < Self.count, item.project.hasPicture, item.project.kind != .image else { return }
        let item = item, missing = (0..<Self.count).filter { frames[$0] == nil }
        loading = Task {
            for index in missing {
                let time = item.project.edits.timeline.sourceTime(output: item.project.edits.timeline.outputDuration * (Double(index) + 0.5) / Double(Self.count))
                guard !Task.isCancelled, let frame = await item.package.frame(item.project, at: time, maximumSize: CGSize(width: 480, height: 480)) else { return }
                frames[index] = frame
            }
        }
    }
}

struct RecordingCard: View {
    let item: LibraryItem
    let isSelected: Bool
    var isSelecting = false
    var onSelect: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = CGRect.zero
    @State private var isHovered = false
    @State private var hasLanded = true

    var body: some View {
        Button { if isSelecting { onSelect() } else { model.edit(item, from: frame) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                ScrubThumbnail(item: item)
                    .aspectRatio(16.0 / 10, contentMode: .fit)
                    .overlay(alignment: .bottomTrailing) {
                        if item.project.kind != .image {
                            Text(Fmt.clock(item.project.edits.timeline.outputDuration)).font(Tokens.Typography.captionStrong).monospacedDigit().foregroundStyle(Tokens.Palette.paper)
                                .padding(.horizontal, Tokens.Space.s).padding(.vertical, 3).background(Tokens.Palette.night.opacity(0.8), in: Capsule()).padding(Tokens.Space.s)
                        }
                    }
                    .overlay(alignment: .topLeading) { if item.project.isDemo { DemoBadge().background(Tokens.Palette.surface, in: Capsule()).padding(Tokens.Space.s) } }
                    .overlay(alignment: .topTrailing) {
                        if isSelecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.system(size: 18)).foregroundStyle(isSelected ? Tokens.Palette.lens : .white).padding(Tokens.Space.s)
                        } else if item.project.isFavourite {
                            Image(systemName: "heart.fill").foregroundStyle(Tokens.Palette.nightAmber).padding(Tokens.Space.s).accessibilityLabel(L("Favourite"))
                        }
                    }
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    Text(item.project.name).font(Tokens.Typography.strong).lineLimit(1)
                    Text("\(Fmt.dateTime(item.project.createdAt)) · \(Fmt.bytes(item.bytes))").font(Tokens.Typography.caption).monospacedDigit().foregroundStyle(Tokens.Palette.secondary).lineLimit(1)
                }
                .padding(Tokens.Space.m)
            }
            .card()
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.large, style: .continuous))
            .overlay { if isSelected { RoundedRectangle(cornerRadius: Tokens.Radius.large, style: .continuous).strokeBorder(Tokens.Palette.lens, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPress())
        .scaleEffect(hasLanded ? (isHovered && !reduceMotion ? 1.012 : 1) : 0.9)
        .animation(Tokens.Motion.spring, value: isHovered)
        .onHover { isHovered = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { frame = $0 }
        .onAppear {
            guard model.landed == item.id, !reduceMotion else { return }
            hasLanded = false
            withAnimation(Tokens.Motion.elastic) { hasLanded = true }
        }
        .contextMenu { RecordingActions(item: item) }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(item.project.name)
        .accessibilityValue("\(Fmt.spoken(item.project.edits.timeline.outputDuration)), \(Fmt.dateTime(item.project.createdAt))")
        .accessibilityIdentifier("recording")
    }
}

struct RecordingActions: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(L("Open in the editor")) { model.edit(item) }
        Button(L("Quick export")) { model.quickExport(item) }.disabled(item.project.kind == .image)
        Divider()
        Button(L("Rename…")) { model.editingName = item }
        Button(L("Tags…")) { model.editingTags = item }
        Button(item.project.isFavourite ? L("Remove from favourites") : L("Add to favourites")) { model.library.update(item) { $0.isFavourite.toggle() } }
        Button(L("Duplicate")) { model.library.duplicate(item) }
        Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([item.package.url]) }
        Divider()
        Button(L("Move to Trash"), role: .destructive) { model.trash([item]) }
    }
}

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var isList = false
    @State private var isCleaning = false
    @State private var chosen: Set<UUID> = []

    var body: some View {
        @Bindable var library = model.library
        @Bindable var model = model
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("Library")).font(Tokens.Typography.display)
                Text("\(Fmt.recordings(library.items.count)) · \(Fmt.bytes(library.totalBytes))").font(Tokens.Typography.body).monospacedDigit().foregroundStyle(Tokens.Palette.secondary)
                if model.isDemo { DemoBadge() }
                Spacer()
                Button { model.chooseImport() } label: { Label(L("Import"), systemImage: "plus") }.buttonStyle(SoftButtonStyle()).help(L("Edit an MP4 or MOV you already have"))
                Button { startCleaning() } label: { Label(L("Free up space"), systemImage: "externaldrive.badge.minus") }.buttonStyle(SoftButtonStyle(isSelected: isCleaning)).disabled(library.items.isEmpty)
            }
            HStack(spacing: Tokens.Space.s) {
                TextField(L("Search"), text: $library.search).textFieldStyle(.roundedBorder).frame(maxWidth: 240).accessibilityIdentifier("librarySearch")
                IconButton(symbol: library.onlyFavourites ? "heart.fill" : "heart", title: L("Only favourites"), isSelected: library.onlyFavourites) { library.onlyFavourites.toggle() }
                if !library.tags.isEmpty {
                    Picker(L("Tag"), selection: $library.tag) {
                        Text(L("Every tag")).tag(String?.none)
                        ForEach(library.tags, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
                Spacer()
                Picker(L("Sort"), selection: $library.sort) { ForEach(LibrarySort.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                IconButton(symbol: "square.grid.2x2", title: L("Grid"), isSelected: !isList) { isList = false }
                IconButton(symbol: "list.bullet", title: L("List"), isSelected: isList) { isList = true }
            }
            if !library.interrupted.isEmpty { RecoveryBanner() }
            content(library.visible)
            if isCleaning { cleaningBar }
        }
        .padding([.horizontal, .top], Tokens.Space.xl)
        .sheet(item: $model.editingName) { NameSheet(item: $0).environment(LanguageManager.shared).environment(model) }
        .sheet(item: $model.editingTags) { TagSheet(item: $0).environment(LanguageManager.shared).environment(model) }
    }

    @ViewBuilder private func content(_ items: [LibraryItem]) -> some View {
        if items.isEmpty {
            if model.library.items.isEmpty {
                EmptyState(symbol: "film.stack", title: L("Your recordings will be here"), message: L("Record something, or import a video you already have. A video can also be dropped on this window."), actionTitle: L("Record")) { model.section = .home }
            } else {
                EmptyState(symbol: "magnifyingglass", title: L("Nothing found"), message: L("No recording matches the search and the filters."), actionTitle: L("Show everything")) {
                    model.library.search = ""
                    model.library.onlyFavourites = false
                    model.library.tag = nil
                }
            }
        } else if isList {
            List(items) { item in
                HStack(spacing: Tokens.Space.m) {
                    if isCleaning { Image(systemName: chosen.contains(item.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen.contains(item.id) ? Tokens.Palette.lens : Tokens.Palette.secondary) }
                    Thumbnail(image: item.thumbnail, kind: item.project.kind).frame(width: 72, height: 45).clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.small))
                    VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                        HStack {
                            Text(item.project.name).font(Tokens.Typography.strong).lineLimit(1)
                            if item.project.isFavourite { Image(systemName: "heart.fill").font(.system(size: 10)).foregroundStyle(Tokens.Palette.amber).accessibilityLabel(L("Favourite")) }
                            if item.project.isDemo { DemoBadge() }
                        }
                        Text(([Fmt.dateTime(item.project.createdAt)] + item.project.tags).joined(separator: " · ")).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(Fmt.clock(item.project.edits.timeline.outputDuration)).monospacedDigit()
                    Text(Fmt.bytes(item.bytes)).monospacedDigit().foregroundStyle(Tokens.Palette.secondary).frame(width: 80, alignment: .trailing)
                    Menu { RecordingActions(item: item) } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L("Actions"))
                }
                .font(Tokens.Typography.body)
                .padding(.vertical, Tokens.Space.xxs)
                .contentShape(Rectangle())
                .onTapGesture { if isCleaning { toggle(item) } else { model.edit(item) } }
                .contextMenu { RecordingActions(item: item) }
                .accessibilityElement(children: .combine)
                .accessibilityAction { if isCleaning { toggle(item) } else { model.edit(item) } }
            }
            .scrollContentBackground(.hidden)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Tokens.Size.thumbnail.width, maximum: 380), spacing: Tokens.Space.l)], spacing: Tokens.Space.l) {
                    ForEach(items) { item in
                        RecordingCard(item: item, isSelected: chosen.contains(item.id), isSelecting: isCleaning) { toggle(item) }
                    }
                }
                .padding(Tokens.Space.xxs)
                .padding(.bottom, Tokens.Space.xl)
                .animation(Tokens.Motion.spring, value: items.map(\.id))
            }
            .scrollIndicators(.never)
        }
    }

    // MARK: Free up space

    private func startCleaning() {
        isCleaning.toggle()
        chosen = []
        if isCleaning { model.library.sort = .largest }
    }

    private func toggle(_ item: LibraryItem) {
        if chosen.remove(item.id) == nil { chosen.insert(item.id) }
    }

    private var cleaningBar: some View {
        let picked = model.library.items.filter { chosen.contains($0.id) }
        return HStack(spacing: Tokens.Space.m) {
            Text(picked.isEmpty ? L("Choose what you no longer need. The largest come first.") : L("%@ chosen, %@", Fmt.recordings(picked.count), Fmt.bytes(picked.reduce(0) { $0 + $1.bytes })))
                .font(Tokens.Typography.body).monospacedDigit()
            Spacer()
            Button(L("Cancel")) { startCleaning() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
            Button(L("Move to Trash")) {
                model.trash(picked)
                isCleaning = false
                chosen = []
            }
            .buttonStyle(PrimaryButtonStyle()).disabled(picked.isEmpty)
        }
        .padding(Tokens.Space.m)
        .card()
        .padding(.bottom, Tokens.Space.l)
    }
}

private struct NameSheet: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.l) {
            Text(L("Rename")).font(Tokens.Typography.title)
            TextField(L("Name"), text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Rename"), action: save).keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Tokens.Space.xl).frame(width: 380)
        .onAppear { name = item.project.name }
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.library.rename(item, to: name)
        dismiss()
    }
}

private struct TagSheet: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.l) {
            Text(L("Tags")).font(Tokens.Typography.title)
            TextField(L("Separated by commas"), text: $text).textFieldStyle(.roundedBorder).onSubmit(save)
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save"), action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(Tokens.Space.xl).frame(width: 380)
        .onAppear { text = item.project.tags.joined(separator: ", ") }
    }

    private func save() {
        var seen: Set<String> = []
        let tags = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        model.library.update(item) { $0.tags = tags }
        dismiss()
    }
}
