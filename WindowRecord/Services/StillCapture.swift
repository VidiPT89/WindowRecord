import AppKit
import RecordCore
@preconcurrency import ScreenCaptureKit

enum StillCapture {
    @MainActor
    static func take(_ target: CaptureTarget, demo: Bool, settings: Preferences) async throws -> (CGImage, Double)? {
        if demo {
            var scene = DemoScene.journeys
            if case .window(let window) = target { scene = DemoScene(rawValue: Int(window.id) - 9100) ?? .journeys }
            return DemoSource.still(scene, at: 9, width: 1920).map { ($0, 1920 / DemoScene.size.width) }
        }
        let subject: ScreenSource.Subject? = switch target {
        case .display(let display): .display(display.id)
        case .window(let window): .window(window.id)
        case .area(let area, let display): .area(display.id, area.rect)
        case .app(let app, let display): .app(app.id, display.id)
        case .camera, .audio: nil
        }
        guard let subject else { return nil }
        let source = ScreenSource(subject, options: .init(frameRate: 60, systemAudio: false, hidesDesktopIcons: settings.hidesDesktopIcons, excludedApps: Set(settings.excludedApps)))
        return try await withTimeLimit(8) { try await source.still() }
    }
}
