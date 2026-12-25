#!/bin/bash
# Takes the README screenshots from the real app: demo mode, dark theme, English.
# Needs Screen Recording permission for the terminal it runs in.
#   ./scripts/screenshots.sh [path to a WindowRecord.app that is already built]
#   ONLY=home ./scripts/screenshots.sh   takes just that one
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="docs/screenshots"
mkdir -p "$OUT"
APP="${1:-}"
if [ -z "$APP" ]; then
  ./scripts/build-app.sh
  APP="build/WindowRecord.app"
fi
APP="$(cd "$APP" && pwd)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The largest window of a process, or everything it shows while it records.
cat > "$WORK/shoot.swift" <<'SWIFT'
import AppKit
@preconcurrency import ScreenCaptureKit

_ = NSApplication.shared
// The configuration does not keep its colour alive, so this does.
let backdrop = CGColor(red: 0.09, green: 0.09, blue: 0.12, alpha: 1)
let pid = Int32(CommandLine.arguments[1])!, everything = CommandLine.arguments[2] == "all"
let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: everything)
let windows = content.windows.filter { $0.owningApplication?.processID == pid && $0.frame.height > 40 }
guard let largest = windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
    print("No window found"); exit(1)
}
let configuration = SCStreamConfiguration()
configuration.showsCursor = false
let filter: SCContentFilter
if everything {
    // The stage is the only opaque window; the bar and the bubble float over and below it.
    let stage = windows.filter { $0.title == "WindowRecord demo" }.first ?? largest
    let display = content.displays.first { $0.frame.intersects(stage.frame) } ?? content.displays[0]
    filter = SCContentFilter(display: display, including: windows)
    // From just above the stage down to the bar, which sits near the bottom of the display.
    let top = max(display.frame.minY, stage.frame.minY - 30)
    let area = CGRect(x: stage.frame.minX - 60, y: top, width: stage.frame.width + 120, height: display.frame.maxY - top).intersection(display.frame)
    configuration.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
    configuration.width = Int(area.width * 2)
    configuration.height = Int(area.height * 2)
    configuration.backgroundColor = backdrop
} else {
    filter = SCContentFilter(desktopIndependentWindow: largest)
    configuration.width = Int(largest.frame.width * 2)
    configuration.height = Int(largest.frame.height * 2)
}
let image: CGImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
SWIFT
swiftc -suppress-warnings "$WORK/shoot.swift" -o "$WORK/shoot"

shoot() { # shoot <file name> <screen> <seconds> <window|all> [more arguments]
  if [ -n "${ONLY:-}" ] && [ "$ONLY" != "$1" ]; then return; fi
  local tag="shot-$1-$$" pid name="$1" screen="$2" seconds="$3" what="$4"
  shift 4
  open -n -g "$APP" --args -demo YES -scratch YES -language en -appearance dark -screen "$screen" "$@" -tag "$tag"
  sleep "$seconds"
  pid="$(pgrep -f "tag $tag\$")"
  "$WORK/shoot" "$pid" "$what" "$OUT/$name.png" || { kill "$pid"; exit 1; }
  kill "$pid"
  echo "$OUT/$name.png"
}

# One at a time: several copies would compete for the video encoders.
shoot home home 10 window
shoot recording recording 12 all
shoot editor editor 12 window
shoot titles titles 13 window -inspector chapters
shoot crop crop 13 window
shoot library library 10 window
shoot voice speaking 13 window -inspector sound
shoot sound narration 17 window -inspector sound
