import Foundation

/// How the app was started. Only the tests and the screenshot script pass arguments.
enum AppEnvironment {
    private static let arguments = ProcessInfo.processInfo.arguments

    private static func value(_ name: String) -> String? {
        guard let index = arguments.firstIndex(of: "-" + name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private static func flag(_ name: String) -> Bool { value(name) == "YES" }

    /// Sample sources, a clean store in English, and no opening presentation.
    static let isTesting = flag("uiTesting") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    static let startsInDemo = isTesting || flag("demo")
    /// Settings and recordings live in a temporary place and are forgotten on the next launch.
    static let isScratch = isTesting || flag("scratch")
    static let forcesSplash = flag("showSplash")
    static let showsGuide = flag("showGuide")
    static let forcedLanguage = value("language")
    static let forcedAppearance = value("appearance")
    static let initialScreen = value("screen")
    static let initialSettingsTab = value("settingsTab")
    static let initialInspectorTab = value("inspector")

    nonisolated(unsafe) static let defaults: UserDefaults = {
        guard isScratch else { return .standard }
        let name = "dev.ividi.WindowRecord.scratch"
        UserDefaults().removePersistentDomain(forName: name)
        return UserDefaults(suiteName: name) ?? .standard
    }()

    /// Demo recordings never touch the Movies folder.
    static let scratchFolder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowRecord-demo-\(ProcessInfo.processInfo.processIdentifier)")

    static func removeScratchFolder() {
        try? FileManager.default.removeItem(at: scratchFolder)
    }

    /// Folders left behind by a run that did not get to clean up.
    static func removeStaleFolders() {
        let files = FileManager.default
        let items = (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for item in items where item.lastPathComponent.hasPrefix("WindowRecord-") && item != scratchFolder {
            guard let id = item.deletingPathExtension().lastPathComponent.split(separator: "-").last.flatMap({ Int32($0) }), kill(id, 0) != 0, errno == ESRCH else { continue }
            try? files.removeItem(at: item)
        }
    }
}

enum Links {
    static let author = "Developed by David Arsénio Martins"
    static let website = "https://ividi.dev/"
    static let github = "https://github.com/VidiPT89/"
    static let repository = URL(string: "https://github.com/VidiPT89/WindowRecord")!
    static let privacy = URL(string: "https://github.com/VidiPT89/WindowRecord/blob/main/PRIVACY.md")!
    static var websiteURL: URL { URL(string: website)! }
    static var githubURL: URL { URL(string: github)! }
}
