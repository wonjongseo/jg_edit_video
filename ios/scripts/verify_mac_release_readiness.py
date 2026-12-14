#!/usr/bin/env python3
"""Source contracts only; SDK/runtime and signing are separate release gates."""
from pathlib import Path
import plistlib
ROOT = Path(__file__).resolve().parents[2]
views = ROOT / "ios/VideoEditApp/Views"
layout = (views / "EditorTimelineLayout.swift").read_text()
video = (views / "EditorVideoEditing.swift").read_text()
timeline = (views / "EditorTimeline.swift").read_text()
commands = (views / "EditorCommands.swift").read_text()
view = (views / "EditorView.swift").read_text()
workflow = (ROOT / ".github/workflows/apple-localization.yml").read_text()
for item in ("macDesktopWorkspace(size: size)", "MacEditorWorkspace", "editor.mac.resizeSidebar", "editor.mac.resizeInspector", "editor.mac.resizeTimeline"):
    assert item in layout, item
for item in ("macToolSidebar", "macToolInspector", ".contextMenu", ".dropDestination(for: URL.self)", "vertical: true"):
    assert item in video, item
for item in ("handleMacTimelineKey", "macCanEditTimeline", "macPerformMediaRow", "macImportDroppedMedia", "prepareMainMediaInsertion", "appendFileMedia(urls)", "item.canPlayReverse"):
    assert item in timeline, item
for item in ("func prepareMainMediaInsertion", "func mainMediaInsertionBeforeIDAtPlayhead", "guard editorProject == revision"):
    assert item in commands, item
for item in ("editor.mac.sidebarFraction", "editor.mac.inspectorFraction", "editor.mac.timelineFraction", "phase != .active && (macReversePlayback || player.rate < 0)"):
    assert item in view, item
for item in ("mac-release-readiness:", "VideoEditApp-Release", "variant=Mac Catalyst"):
    assert item in workflow, item
entitlements = plistlib.loads((ROOT / "ios/VideoEditApp/MacCatalyst.entitlements").read_bytes())
assert entitlements["com.apple.security.app-sandbox"] is True
assert entitlements["com.apple.security.files.user-selected.read-write"] is True
assert entitlements["com.apple.security.device.audio-input"] is True

assert "allowedScrollTypesMask = .all" in layout and "recognizer.allowedTouchTypes = []" in layout
assert "macBeginWheel" in timeline and "macFinishWheel" in timeline
assert "groupDurations[group, default: 0] += clip.duration" in video
assert ".focusedSceneValue" in view
app = (ROOT / "ios/VideoEditApp/VideoEditAppApp.swift").read_text()
assert "FrameMacEditorCommands" in app and "MacEditorShortcutGuide" in app
assert "let enabled: Bool" in app and "context?.enabled != true" in app
print("Mac release readiness source contracts passed; SDK and device tests are separate")
