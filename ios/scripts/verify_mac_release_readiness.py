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
# QA-MAC-LAYOUT: both entry points use one persisted preference; only workspace routing changes.
import json
theme = (views / "Theme.swift").read_text()
home = (views / "HomeView.swift").read_text()
assert 'static let key = "editor.mac.workspaceLayout"' in theme
assert 'static let defaultValue: Self = .automatic' in theme
assert 'self != .horizontal && size.width >= 1040 && size.height >= 500 && !textMode && !tutorial' in theme
assert 'var allowsWideInspector: Bool { self == .automatic }' in theme
assert 'if macWorkspaceLayout.usesDesktop(size: size, textMode: textMode, tutorial: isTutorialPractice)' in layout
assert 'if allowsWideInspector, !landscape, EditorAdaptiveLayout.usesWideInspector' in layout
assert 'macWorkspaceLayout == .horizontal && size.height >= 500 ? false : requestedLandscape' in layout
assert '#else\n        let landscape = requestedLandscape\n        let allowsWideInspector = true' in layout
for source in (view, home):
    assert '@AppStorage(MacWorkspaceLayoutPreference.key)' in source
assert 'Picker(AppString.macWorkspaceLayout.localized, selection: $macWorkspaceLayout)' in home
assert 'macWorkspaceLayout = MacWorkspaceLayoutPreference.defaultValue' in home
menu = view.split('private func macWorkspaceLayoutMenu()', 1)[1].split('var textPalette', 1)[0]
assert 'withTransaction(transaction) { macWorkspaceLayout = option }' in menu
assert 'guard macCanEditTimeline, !compoundSelecting, !tutorialInteractionActive else { return }' in menu
assert all(term not in menu for term in ('seek(', 'pausePlayback(', 'pushUndo(', 'refreshPreview(', 'persist(', 'timelineZoom =', 'editorProject ='))
assert 'macWorkspaceLayout' not in timeline, 'Keyboard and wheel must not depend on layout preference'
app_dir = views.parent
manifest = json.loads((app_dir / "LocalizationKeys.json").read_text())
layout_keys = {entry["key"] for entry in manifest.values() if entry["key"].startswith("editor.mac.layout.")}
assert len(layout_keys) == 5
for locale in ("ko", "en", "ja", "de", "es", "fr", "zh-Hans"):
    strings = (app_dir / f"{locale}.lproj/Localizable.strings").read_text()
    assert all(strings.count(f'"{key}" =') == 1 for key in layout_keys), locale
print("Mac release readiness and layout preference source contracts passed; SDK and device tests are separate")
