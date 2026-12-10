#!/usr/bin/env bash
# Run on macOS with Xcode and an available iOS simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodebuild >/dev/null || { echo "Xcode is required." >&2; exit 1; }
command -v xcrun >/dev/null || { echo "Xcode command line tools are required." >&2; exit 1; }
if [[ -z "${FRAME_SIMULATOR_UDID:-}" ]]; then
  FRAME_SIMULATOR_UDID="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=json.load(sys.stdin)["devices"]; print(next((d["udid"] for runtime,items in reversed(list(devices.items())) if "iOS" in runtime for d in items if d.get("isAvailable") and d["name"].startswith("iPhone")), ""))')"
fi
[[ -n "$FRAME_SIMULATOR_UDID" ]] || { echo "No iPhone simulator available; set FRAME_SIMULATOR_UDID." >&2; exit 1; }
project=VideoEditApp.xcodeproj
destination="platform=iOS Simulator,id=$FRAME_SIMULATOR_UDID"
# All shared Full/Lite configurations, plus Catalyst.
for scheme in VideoEditApp VideoEditApp-DebugLite VideoEditApp-DevelopmentLite VideoEditApp-DevelopmentLite-NoAds VideoEditApp-Release VideoEditApp-ReleaseLite; do
  xcodebuild -project "$project" -scheme "$scheme" -destination "$destination" CODE_SIGNING_ALLOWED=NO build
  xcodebuild -project "$project" -scheme "$scheme" -destination 'generic/platform=macOS,variant=Mac Catalyst' CODE_SIGNING_ALLOWED=NO build
done
# XCTest suites include actual media, model/editor operations and localization.
for scheme in VideoEditApp VideoEditApp-DebugLite; do
  xcodebuild -project "$project" -scheme "$scheme" -destination "$destination" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
done
