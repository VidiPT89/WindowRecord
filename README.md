<p align="center"><img src="docs/icon.png" width="160" alt="WindowRecord app icon"></p>

# 🎬 WindowRecord

> Record your screen and get a video worth sharing. A native screen recorder for macOS that zooms in where you click, smooths the cursor and never touches the original recording.

[![Report Bug](https://img.shields.io/badge/Report-Bug-red)](https://github.com/VidiPT89/WindowRecord/issues) [![Request Feature](https://img.shields.io/badge/Request-Feature-blue)](https://github.com/VidiPT89/WindowRecord/issues) [![macOS](https://github.com/VidiPT89/WindowRecord/actions/workflows/macos.yml/badge.svg)](https://github.com/VidiPT89/WindowRecord/actions/workflows/macos.yml)

<p align="center">
  <img src="docs/screenshots/home.png" width="49%" alt="Home with the capture modes and the sources">
  <img src="docs/screenshots/recording.png" width="49%" alt="Floating bar and camera bubble while recording">
  <img src="docs/screenshots/editor.png" width="49%" alt="Editor with the preview and the timeline">
  <img src="docs/screenshots/titles.png" width="49%" alt="Opening title and chapters in the editor">
  <img src="docs/screenshots/crop.png" width="49%" alt="Cropping the picture">
  <img src="docs/screenshots/library.png" width="49%" alt="Library with every recording">
  <img src="docs/screenshots/voice.png" width="49%" alt="Recording a voice-over while the video plays">
  <img src="docs/screenshots/sound.png" width="49%" alt="A voice-over on the timeline, and the camera without its background">
</p>

## ✨ Features

- ✅ Record the full screen, a window, an area or every window of one app
- ✅ Camera only and audio only recordings
- ✅ System audio and microphone on separate tracks, with a live level meter
- ✅ Camera bubble recorded on its own, so its place, shape and size can change later
- ✅ Area selector with a magnifier, exact size in pixels, fixed ratios and snapping to windows
- ✅ Floating bar with pause, mute, restart, markers and drawing, which never shows up in the video
- ✅ Mute the microphone halfway through: silence is written and everything stays in sync
- ✅ Setups: keep the source, the sound, the quality and the countdown under a name, and go back to them in one click
- ✅ Draw on the screen while recording: pen, arrow, rectangle and spotlight, all removable afterwards
- ✅ Automatic zoom where you click, plus manual zooms you aim on the picture
- ✅ Smooth cursor with adjustable size and click effects
- ✅ Backgrounds, padding, rounded corners and shadows, with ready-made styles and your own
- ✅ Timeline to trim, split, remove and speed up, with undo and automatic saving
- ✅ Captions made on the Mac from what you say, editable, drawn on the video or saved as `.srt` (automatic ones need macOS 26)
- ✅ Finds the pauses where nobody speaks and cuts the ones you choose, all at once
- ✅ Clean voice that takes out the noise of the room, without touching the recorded sound
- ✅ Voice-over recorded in the editor while the video plays; saying a sentence again replaces only that sentence
- ✅ Background music from your own files, which goes down by itself while someone speaks
- ✅ Camera background blurred or removed, on the Mac
- ✅ Text, arrows and frames added after recording, which follow the zoom
- ✅ Cover sensitive details with a solid colour or a blur
- ✅ Optional on-screen shortcuts: only key combinations and special keys, never typed text
- ✅ Original, 16:9, 9:16, 1:1 and 4:3 formats
- ✅ Crop the picture after recording, and save any moment as an image
- ✅ Watermark with your logo or your name, in the corner you choose
- ✅ Opening and closing titles, added before and after the recording instead of over it
- ✅ Chapters, made from the markers of the recording or by hand, and copied as a list for YouTube
- ✅ Keep your watermark and closing title for every new recording
- ✅ Export to MP4, MOV, GIF and M4A, up to 4K at 60 fps, in a background queue
- ✅ The original recording is never changed
- ✅ Recovery of a recording that was interrupted
- ✅ Library with search, favourites, tags and previews that play under the pointer
- ✅ Screenshots with the same backgrounds and styles
- ✅ Menu bar companion, global shortcuts you can change and actions for the Shortcuts app
- ✅ Guided setup, and a demo mode with sample recordings, clearly labelled
- ✅ A short opening presentation, then straight into the app
- ✅ Language in Settings: Português (PT-PT) and English, independent of the system language
- ✅ Dark mode, Light mode and System mode, in Settings
- ✅ Motion throughout, and a quiet interface while you record
- ✅ VoiceOver labels, keyboard shortcuts, and support for Reduce Motion, Increase Contrast and Reduce Transparency
- ✅ Everything stays on the Mac: no accounts, no ads, no analytics, and the app makes no network connections

## 🛠️ Tech Stack

| Category     | Technology                                          |
| ------------ | --------------------------------------------------- |
| Language     | Swift 6, with strict concurrency                    |
| UI           | SwiftUI and AppKit                                  |
| Capture      | ScreenCaptureKit and AVFoundation                   |
| Rendering    | Metal and Core Image                                |
| Captions     | Speech, on device                                   |
| Camera       | Vision, on device                                   |
| Architecture | Observation, with a UI-free recording engine        |
| Engine       | Local Swift package                                 |
| Storage      | Recording packages in the Movies folder, on device  |
| Project      | XcodeGen                                            |
| Min. macOS   | 14.0 (Sonoma), Apple silicon and Intel              |

## 🚀 Quick Start

### Prerequisites

- Xcode 26+ (the app itself runs on macOS 14+)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) only if you change `project.yml` (`brew install xcodegen`)

### Installation

```bash
git clone https://github.com/VidiPT89/WindowRecord.git
cd WindowRecord
open WindowRecord.xcodeproj
```

Set your own team in `DEVELOPMENT_TEAM` in `project.yml` (then `xcodegen generate`) or under Signing & Capabilities; a free personal team is enough. Without one, macOS may ask for the screen recording permission again after each build. Select the `WindowRecord` scheme and run with `⌘R`.

## 📖 Usage

On first launch, the setup guide explains what the app does and asks for **Screen Recording** in System Settings, or lets you look around in **Demo mode** first. The microphone and the camera are asked for only when you turn them on.

Pick **Full Screen**, **Window**, **Area** or **App**, choose the sources and press **Record**. The floating bar pauses, adds markers, draws and finishes. When you stop, the recording opens in the editor with its zooms already in place.

In the **Editor**, trim the timeline, move or add zooms, and change the background, the cursor and the camera. **Captions** turns what you said into text you can correct, and **Sound** finds the pauses worth cutting, cleans the voice, and adds a voice-over or music. **Camera** can blur or remove what is behind you; the recorded camera itself is kept as it was. **Brand** adds your watermark and the titles, and **Chapters** names the parts of the video. **Export** saves the video in the format you choose. Everything you recorded is in the **Library**, and the original always stays as it was.

| Shortcut | Action            |
| -------- | ----------------- |
| `⌥⌘R`    | Start or finish   |
| `⌥⌘P`    | Pause or resume   |
| `⌥⌘M`    | Add a marker      |
| `⌥⌘D`    | Draw on screen    |
| `⌥⌘U`    | Mute the microphone |

All but the first work only while recording, so other apps keep them the rest of the time.

**Settings** is where you choose Português (PT-PT) or English, Dark, Light or System appearance, the recording quality, the shortcuts and the export defaults, and open the [privacy policy](PRIVACY.md): the app collects no data.

## 🧪 Testing

Run the engine checks:

```bash
./scripts/test.sh
```

They use generated media in temporary folders, never your screen, and cover coordinates, timing and pauses, automatic zoom, the cursor, the timeline, titles and chapters, captions, pauses, voice-over, music, the camera background, rendering, every export format, recovery, and that every user-facing string exists in both languages.

The app tests also check that every control on every screen has a name for VoiceOver. Every push runs both on the newest macOS and on macOS 15; on an Intel Mac it runs the engine checks and builds the app.

Run the Xcode unit and UI tests:

```bash
xcodebuild test -project WindowRecord.xcodeproj -scheme WindowRecord \
  -destination 'platform=macOS'
```

The UI tests start the app with `-uiTesting`, which uses the demo source, a clean store in English, and skips the opening presentation. They drive the real pointer, so leave the Mac alone while they run.

Build the app:

```bash
xcodebuild -project WindowRecord.xcodeproj -scheme WindowRecord \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

`./scripts/build-app.sh` builds the Release app into `build/WindowRecord.app`, signed to run on your own Mac. Sharing it with other Macs needs a Developer ID signature and notarization, which this repository does not set up.

The screenshots above come from the app itself, in demo mode: `./scripts/screenshots.sh` builds it and takes them again.

## 📄 License

Distributed under the MIT License. See [LICENSE](LICENSE) for details.

## 👨‍💻 Author

**David Arsénio Martins**

🌐 Website: [ividi.dev](https://ividi.dev/)
🐙 GitHub: [@VidiPT89](https://github.com/VidiPT89/)

## 🤝 Contributing

Issues and feature requests are welcome on the [issues page](https://github.com/VidiPT89/WindowRecord/issues).

---

<p align="center">Developed by <a href="https://ividi.dev/">David Arsénio Martins</a></p>
<p align="center">If you like this project, consider giving it a ⭐</p>
