#!/bin/bash
# Builds the Release app, signed to run on this Mac, and leaves it in build/WindowRecord.app.
# Sharing it with other Macs needs a Developer ID signature and notarization, which this does not do.
set -euo pipefail
cd "$(dirname "$0")/.."

DERIVED="build/release"
xcodebuild -project WindowRecord.xcodeproj -scheme WindowRecord -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$DERIVED" build -quiet

rm -rf build/WindowRecord.app
cp -R "$DERIVED/Build/Products/Release/WindowRecord.app" build/WindowRecord.app
codesign --verify --deep --strict build/WindowRecord.app
echo "build/WindowRecord.app"
