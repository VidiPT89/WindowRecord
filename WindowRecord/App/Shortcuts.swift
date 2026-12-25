import AppIntents

/// Actions for the Shortcuts app, Spotlight and Siri.
struct StartRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Start recording"
    static let description = IntentDescription("Starts recording with the sources chosen in WindowRecord.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        await AppModel.shared.start()
        if !AppModel.shared.recorder.isActive { AppModel.shared.perform(.record) }
        return .result()
    }
}

struct FinishRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Finish recording"
    static let description = IntentDescription("Finishes the recording in progress and saves it.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        if AppModel.shared.recorder.isRecording { AppModel.shared.recorder.finish() }
        return .result()
    }
}

struct PauseRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or resume"
    static let description = IntentDescription("Pauses the recording in progress, or carries on with it.")

    @MainActor func perform() async throws -> some IntentResult {
        if AppModel.shared.recorder.isRecording { AppModel.shared.perform(.pause) }
        return .result()
    }
}

struct WindowRecordShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRecordingIntent(), phrases: ["Start recording with \(.applicationName)"], shortTitle: "Start recording", systemImageName: "record.circle")
        AppShortcut(intent: FinishRecordingIntent(), phrases: ["Finish recording with \(.applicationName)"], shortTitle: "Finish recording", systemImageName: "stop.circle")
        AppShortcut(intent: PauseRecordingIntent(), phrases: ["Pause \(.applicationName)"], shortTitle: "Pause or resume", systemImageName: "pause.circle")
    }
}
