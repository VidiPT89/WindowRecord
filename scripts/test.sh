#!/bin/bash
# Runs the engine checks. They use generated media in temporary folders, never your screen.
set -euo pipefail
cd "$(dirname "$0")/../Packages/RecordCore"
swift test "$@"
