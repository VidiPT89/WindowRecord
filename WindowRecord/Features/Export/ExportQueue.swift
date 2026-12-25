import AppKit
import Observation
import RecordCore
import UserNotifications

/// Exports, one after the other, while the app is used for something else.
@MainActor @Observable
final class ExportQueue {
    @MainActor @Observable
    final class Job: Identifiable {
        enum State: Equatable { case waiting, running, done, failed(String), cancelled }

        let id = UUID()
        let name: String
        let project: Project
        let package: RecordingPackage
        let settings: ExportSettings
        let url: URL
        /// Also writes the captions next to the video.
        let savesCaptions: Bool
        let thumbnail: NSImage?
        fileprivate(set) var state = State.waiting
        fileprivate(set) var progress = 0.0
        fileprivate(set) var started: Date?
        fileprivate(set) var bytes: Int64 = 0
        fileprivate(set) var seconds = 0.0
        fileprivate var task: Task<Void, Never>?

        init(name: String, project: Project, package: RecordingPackage, settings: ExportSettings, url: URL, savesCaptions: Bool, thumbnail: NSImage?) {
            self.name = name
            self.project = project
            self.package = package
            self.settings = settings
            self.url = url
            self.savesCaptions = savesCaptions
            self.thumbnail = thumbnail
        }

        /// From how long the part already done took.
        var remaining: Double? {
            guard state == .running, let started, progress > 0.04 else { return nil }
            return Date().timeIntervalSince(started) * (1 - progress) / progress
        }

        var isOver: Bool { state != .waiting && state != .running }
    }

    private(set) var jobs: [Job] = []
    var onFinish: (Job) -> Void = { _ in }

    var active: Job? { jobs.first { $0.state == .running } }
    var pending: Int { jobs.filter { !$0.isOver }.count }

    @discardableResult
    func add(_ project: Project, package: RecordingPackage, settings: ExportSettings, savesCaptions: Bool = false) throws -> Job {
        let project = settings.prepared(project)
        let folder = AppSettings.shared.exportFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let taken = Set(jobs.filter { !$0.isOver }.map(\.url))
        var name = project.name, number = 2
        var place = RecordingPackage.freeURL(name: name, extension: settings.format.fileExtension, in: folder)
        while taken.contains(place) {
            name = "\(project.name) \(number)"
            number += 1
            place = RecordingPackage.freeURL(name: name, extension: settings.format.fileExtension, in: folder)
        }
        let job = Job(name: place.lastPathComponent, project: project, package: package, settings: settings, url: place, savesCaptions: savesCaptions, thumbnail: NSImage(contentsOf: package.thumbnailURL))
        jobs.insert(job, at: 0)
        next()
        return job
    }

    func cancel(_ job: Job) {
        job.task?.cancel()
        if job.state == .waiting { job.state = .cancelled }
    }

    /// Under a free name: another export may have taken the first one meanwhile.
    func retry(_ job: Job, package: RecordingPackage) throws {
        try add(job.project, package: package, settings: job.settings, savesCaptions: job.savesCaptions)
        remove(job)
    }

    func isUsing(_ package: RecordingPackage) -> Bool { jobs.contains { !$0.isOver && $0.package == package } }

    /// Only forgets it. The exported file stays.
    func remove(_ job: Job) { jobs.removeAll { $0.id == job.id } }

    func clearFinished() { jobs.removeAll(where: \.isOver) }

    func cancelAll() { jobs.forEach(cancel) }

    private func next() {
        guard active == nil, let job = jobs.last(where: { $0.state == .waiting }) else { return }
        job.state = .running
        job.started = Date()
        job.task = Task {
            do {
                try await Exporter.export(job.project, package: job.package, settings: job.settings, to: job.url) { value in
                    Task { @MainActor in if value - job.progress > 0.004 || value == 1 { job.progress = max(job.progress, value) } }
                }
                if job.savesCaptions {
                    let file = RecordingPackage.freeURL(name: job.url.deletingPathExtension().lastPathComponent, extension: "srt", in: job.url.deletingLastPathComponent())
                    try Data(Captions.srt(job.project.edits.captions, on: job.project.edits.timeline, delay: job.project.lead).utf8).write(to: file, options: .atomic)
                }
                job.seconds = Date().timeIntervalSince(job.started ?? Date())
                job.bytes = Int64((try? job.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                job.progress = 1
                job.state = .done
            } catch RecordError.cancelled {
                job.state = .cancelled
            } catch {
                job.state = .failed(describe(error))
            }
            onFinish(job)
            next()
        }
    }

    // MARK: Notification

    private(set) var notifies = false

    /// Asks for permission the first time someone wants to be told.
    func toggleNotification() async {
        if notifies { return notifies = false }
        notifies = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func notify(_ job: Job) {
        guard notifies, !NSApp.isActive, job.state == .done else { return }
        let content = UNMutableNotificationContent()
        content.title = L("Your video is ready")
        content.body = job.name
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: job.id.uuidString, content: content, trigger: nil))
    }
}
