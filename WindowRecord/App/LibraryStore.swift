import AppKit
import Observation
import RecordCore

struct LibraryItem: Identifiable, Equatable {
    var package: RecordingPackage
    var project: Project
    var bytes: Int64
    var thumbnail: NSImage?
    var id: UUID { project.id }
    /// The project as it is on the disk, with everything the editor has saved.
    var stored: Project { (try? package.load()) ?? project }

    static func == (a: LibraryItem, b: LibraryItem) -> Bool {
        a.package == b.package && a.project == b.project && a.bytes == b.bytes && a.thumbnail === b.thumbnail
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case newest, name, longest, largest
    var id: String { rawValue }

    @MainActor var title: String {
        switch self {
        case .newest: L("Newest first")
        case .name: L("Name")
        case .longest: L("Longest first")
        case .largest: L("Largest first")
        }
    }
}

@MainActor @Observable
final class LibraryStore {
    private(set) var items: [LibraryItem] = []
    /// Recordings that were cut short and can be put back together.
    private(set) var interrupted: [RecordingPackage] = []
    var search = ""
    var sort = LibrarySort.newest
    var onlyFavourites = false
    var tag: String?

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var tags: [String] { Set(items.flatMap(\.project.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    var visible: [LibraryItem] {
        items.filter { item in
            (!onlyFavourites || item.project.isFavourite) && (tag == nil || item.project.tags.contains(tag!))
                && (search.isEmpty || item.project.name.localizedStandardContains(search) || item.project.tags.contains { $0.localizedStandardContains(search) })
        }
        .sorted { a, b in
            switch sort {
            case .newest: a.project.createdAt > b.project.createdAt
            case .name: a.project.name.localizedStandardCompare(b.project.name) == .orderedAscending
            case .longest: a.project.duration > b.project.duration
            case .largest: a.bytes > b.bytes
            }
        }
    }

    func reload(ignoring current: RecordingPackage?) async {
        let folder = AppSettings.shared.recordingsFolder
        let found = await Task.detached(priority: .userInitiated) { () -> [LibraryItem] in
            let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return urls.filter { $0.pathExtension == RecordingPackage.fileExtension }.compactMap { Self.read(RecordingPackage(url: $0)) }
        }.value
        items = found.filter(\.project.isFinished)
        interrupted = found.filter { !$0.project.isFinished && $0.package != current }.map(\.package)
    }

    nonisolated private static func read(_ package: RecordingPackage) -> LibraryItem? {
        (try? package.load()).map { LibraryItem(package: package, project: $0, bytes: package.size, thumbnail: NSImage(contentsOf: package.thumbnailURL)) }
    }

    func insert(_ package: RecordingPackage) {
        guard let item = Self.read(package), item.project.isFinished else { return }
        items.removeAll { $0.id == item.id || $0.package == package }
        items.append(item)
        interrupted.removeAll { $0 == package }
    }

    func update(_ item: LibraryItem, _ change: (inout Project) -> Void) {
        guard var project = try? item.package.load() else { return }
        change(&project)
        try? item.package.save(project)
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].project = project
    }

    /// The folder follows the name, so it is easy to find in the Finder.
    func rename(_ item: LibraryItem, to name: String) {
        let clean = RecordingPackage.cleanName(name)
        guard clean != item.project.name else { return }
        let folder = item.package.url.deletingLastPathComponent()
        // Most disks see "demo" and "Demo" as the same name: the only one in the way is itself.
        let isSameName = clean.lowercased() == item.package.url.deletingPathExtension().lastPathComponent.lowercased()
        let url = isSameName ? folder.appendingPathComponent(clean).appendingPathExtension(RecordingPackage.fileExtension)
            : RecordingPackage.freeURL(name: clean, extension: RecordingPackage.fileExtension, in: folder)
        guard url.path == item.package.url.path || (try? FileManager.default.moveItem(at: item.package.url, to: url)) != nil else { return }
        let package = RecordingPackage(url: url)
        guard var project = try? package.load() else { return }
        project.name = url.deletingPathExtension().lastPathComponent
        try? package.save(project)
        items.removeAll { $0.id == item.id }
        insert(package)
    }

    func duplicate(_ item: LibraryItem) {
        let url = RecordingPackage.freeURL(name: L("%@ copy", item.project.name), extension: RecordingPackage.fileExtension, in: item.package.url.deletingLastPathComponent())
        guard (try? FileManager.default.copyItem(at: item.package.url, to: url)) != nil else { return }
        let package = RecordingPackage(url: url)
        guard var project = try? package.load() else { return }
        project.id = UUID()
        project.name = url.deletingPathExtension().lastPathComponent
        project.createdAt = .wholeSecond
        try? package.save(project)
        insert(package)
    }

    /// Returns a way to put them back.
    func trash(_ chosen: [LibraryItem]) -> (@MainActor () -> Void) {
        var moved: [(from: URL, to: URL)] = []
        for item in chosen {
            var place: NSURL?
            guard (try? FileManager.default.trashItem(at: item.package.url, resultingItemURL: &place)) != nil, let place else { continue }
            moved.append((item.package.url, place as URL))
            items.removeAll { $0.id == item.id }
        }
        return { [weak self] in
            for (from, to) in moved where (try? FileManager.default.moveItem(at: to, to: from)) != nil { self?.insert(RecordingPackage(url: from)) }
        }
    }

    func recover(_ package: RecordingPackage) async throws -> RecordingPackage {
        var project = try await package.recover()
        project.edits = RecordingController.edits(for: project, package: package, settings: AppSettings.shared.values)
        try package.save(project)
        await package.writeThumbnail(project)
        insert(package)
        return package
    }

    func discardInterrupted(_ package: RecordingPackage) {
        guard (try? FileManager.default.trashItem(at: package.url, resultingItemURL: nil)) != nil else { return }
        interrupted.removeAll { $0 == package }
    }
}
