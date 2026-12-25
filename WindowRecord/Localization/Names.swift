import RecordCore

/// Names shown to people for the choices defined elsewhere.
@MainActor
extension CaptureMode {
    var title: String {
        switch self {
        case .display: L("Full Screen")
        case .window: L("Window")
        case .area: L("Area")
        case .app: L("App")
        case .camera: L("Camera only")
        case .audio: L("Audio only")
        }
    }

    var explanation: String {
        switch self {
        case .display: L("Everything on one display")
        case .window: L("One window, whatever is over it")
        case .area: L("The part you draw")
        case .app: L("Every window of one app")
        case .camera: L("Just you")
        case .audio: L("Just the sound")
        }
    }

    var symbol: String {
        switch self {
        case .display: "display"
        case .window: "macwindow"
        case .area: "viewfinder"
        case .app: "square.stack"
        case .camera: "video.fill"
        case .audio: "waveform"
        }
    }
}

@MainActor
extension AppAppearance {
    var title: String {
        switch self {
        case .dark: L("Dark")
        case .light: L("Light")
        case .system: L("System")
        }
    }
    var symbol: String { [.dark: "moon.fill", .light: "sun.max.fill", .system: "circle.lefthalf.filled"][self]! }
}

@MainActor
extension RecordingQuality {
    var title: String {
        switch self {
        case .standard: L("Standard")
        case .high: L("High")
        case .best: L("Best")
        }
    }
}

@MainActor
extension AfterRecording {
    var title: String {
        switch self {
        case .editor: L("Open the editor")
        case .library: L("Show the library")
        case .export: L("Export straight away")
        }
    }
}

@MainActor
extension NamePattern {
    var title: String {
        switch self {
        case .date: L("Date and time")
        case .source: L("What was recorded")
        case .sourceAndDate: L("What was recorded and date")
        }
    }
}

@MainActor
extension LookPreset {
    var title: String {
        switch self {
        case .ember: L("Ember")
        case .lagoon: L("Lagoon")
        case .paper: L("Paper")
        case .dusk: L("Dusk")
        case .meadow: L("Meadow")
        case .plain: L("Plain")
        }
    }
}

@MainActor
extension Background.Kind {
    var title: String {
        switch self {
        case .none: L("None")
        case .color: L("Colour")
        case .gradient: L("Gradient")
        case .image: L("Image")
        }
    }
}

@MainActor
extension CanvasSettings.Aspect {
    var title: String {
        switch self {
        case .original: L("Original")
        case .wide: "16:9"
        case .vertical: "9:16"
        case .square: "1:1"
        case .classic: "4:3"
        }
    }
}

@MainActor
extension CursorSettings.ClickEffect {
    var title: String {
        switch self {
        case .wave: L("Wave")
        case .ring: L("Ring")
        case .none: L("None")
        }
    }
}

@MainActor
extension CameraSettings.Shape {
    var title: String {
        switch self {
        case .circle: L("Circle")
        case .square: L("Rounded square")
        case .rectangle: L("Rectangle")
        }
    }
    var symbol: String { [.circle: "circle", .square: "square", .rectangle: "rectangle"][self]! }
}

@MainActor
extension CameraSettings.Backdrop {
    var title: String {
        switch self {
        case .keep: L("As it is")
        case .blur: L("Blurred")
        case .remove: L("Removed")
        }
    }
}

@MainActor
extension DrawingTool {
    var title: String {
        switch self {
        case .pen: L("Pen")
        case .arrow: L("Arrow")
        case .rectangle: L("Rectangle")
        case .spotlight: L("Spotlight")
        }
    }
    var symbol: String { [.pen: "scribble", .arrow: "arrow.up.right", .rectangle: "rectangle", .spotlight: "flashlight.on.fill"][self]! }
}

@MainActor
extension ExportPreset {
    var title: String {
        switch self {
        case .share: L("Share")
        case .best: L("Best quality")
        case .small: L("Small file")
        case .vertical: L("Vertical")
        case .gif: "GIF"
        }
    }
    var explanation: String {
        switch self {
        case .share: L("MP4 in 1080p. Opens anywhere.")
        case .best: L("Every pixel you recorded.")
        case .small: L("For email and messages.")
        case .vertical: L("9:16, following the pointer.")
        case .gif: L("Silent and looping, up to a minute.")
        }
    }
    var symbol: String { [.share: "paperplane.fill", .best: "sparkles.tv.fill", .small: "leaf.fill", .vertical: "iphone", .gif: "repeat"][self]! }
}

@MainActor
extension ExportSettings.Format {
    var title: String {
        switch self {
        case .mp4: "MP4 (H.264)"
        case .mp4HEVC: "MP4 (HEVC)"
        case .movHEVC: "MOV (HEVC)"
        case .movProRes: "MOV (ProRes 422)"
        case .gif: "GIF"
        case .m4a: L("Audio only (M4A)")
        }
    }
}

@MainActor
extension ExportSettings.Resolution {
    var title: String {
        switch self {
        case .original: L("Original")
        case .p2160: "4K"
        case .p1440: "1440p"
        case .p1080: "1080p"
        case .p720: "720p"
        }
    }
}

@MainActor
func describe(_ error: any Error) -> String {
    switch error as? RecordError {
    case .damagedProject: L("This recording is damaged and cannot be opened. Its files are still in the folder.")
    case .newerProject: L("This recording was made by a newer version. Update WindowRecord to open it.")
    case .noFrames: L("Nothing was recorded. Check the screen recording permission in Settings and try again.")
    case .writerFailed(let detail): L("The recording could not be saved: %@. Check the free space and the folder in Settings.", detail)
    case .exportFailed(let detail): L("The export stopped: %@. Check the free space and try again.", detail)
    case .unsupportedFile: L("This file is not a video WindowRecord can open. Try an MP4 or a MOV.")
    case .nothingToExport: L("There is nothing to export in this format. Choose another one.")
    case .gifTooLong: L("A GIF can last up to a minute. Trim the video or choose another format.")
    case .noAnswer: L("macOS did not answer when the recording was starting. Try again.")
    case .speechUnavailable: L("This language cannot be turned into captions on this Mac.")
    case .cancelled: L("Cancelled")
    case nil: error.localizedDescription
    }
}
