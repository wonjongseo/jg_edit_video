#!/usr/bin/env python3
"""QA-61: cursor selection and category-based settings regression contracts."""
from pathlib import Path

root = Path(__file__).resolve().parents[2]
app = root / "ios/VideoEditApp"
read = lambda name: (app / name).read_text()
model = read("Models/PreviewTimelineModels.swift")
assert 'static let key = "editor.clip.followsCursor"' in model
assert "static let defaultEnabled = true" in model
assert "cursorSelectionID(at time: Double, preserving current: UUID?)" in model
assert "clip(at: min(time, duration.nextDown))" in model
assert "compoundRepresentatives[group] ?? target.id" in model
assert "if clip(id: current)?.compoundGroupID == group { return current }" in model
playback = read("Views/EditorPlayback.swift")
selection = playback.split("var allowsCursorMainSelection: Bool", 1)[1].split("func prepareMainClipToolTarget()", 1)[0]
for token in ["cursorClipAutoSelection", "allowsCursorMainSelection", "selectedTrack == nil", "activeTool == .trim",
              "mainClipTool == nil || mainClipTool == .actions", "!compoundSelecting", "compoundInternalGroup == nil",
              "motionDraft == nil", "previewObjectDraft == nil", "transitionDraft == nil", "cropEditingClip == nil",
              "!textMode", "!stickerMode", "!canvasMode", "!audioMode", "timelinePanTrim == nil", "clipDragID == nil",
              "next != selectedClipID", "browseMemory.forgetToolOffset", "selectedClipID = next"]:
    assert token in selection, token
assert "browseMemory.rememberToolOffset" not in selection
for forbidden in ("refreshPreview(", "persist(", "pushUndo(", "selectMainTimelineClip(", "seekPreview(", "mainClipTool =", "inspectorOpen ="):
    # equality expressions are not assignments
    assert forbidden not in selection.replace("mainClipTool ==", ""), forbidden
assert "followCursorSelection: Bool = false" in playback
assert "if followCursorSelection { followCursorMainSelection() }" in playback
assert "updateSeekPosition(target)\n        followCursorMainSelection()" in playback
assert "seek(to: target, immediateStill: true, followCursorSelection: true)" in playback
assert "followCursorMainSelection()\n            checkpointEditorCursor" in playback
periodic = playback.split("player.addPeriodicTimeObserver(", 1)[1]
mac_reverse = periodic.split("#if targetEnvironment(macCatalyst)", 1)[1].split("#endif", 1)[0]
assert mac_reverse.count("followCursorMainSelection()") == 1
assert "macReversePlayback && wantsPlayback" in mac_reverse
assert "pausePlayback()" in mac_reverse and "checkpointEditorCursor(force: true)" in mac_reverse
assert periodic.replace(mac_reverse, "").count("followCursorMainSelection()") == 1
assert "if playhead != next { playhead = next }\n                                    followCursorMainSelection()" in periodic
target = playback.split("func prepareMainClipToolTarget()", 1)[1].split("func seek(to", 1)[0]
assert target.index("togglePlayback()") < target.index("let clip = selectedClip")
assert "selectedCompoundScope?.members" in target and "immediateStill: true" in target
video = read("Views/EditorVideoEditing.swift")
route = video.split("func performSharedVideoTool(", 1)[1].split("func sharedVideoMoreControls", 1)[0]
assert route.index("prepareMainClipToolTarget()") < route.index("ClipRotationDraft(clip: clip)")
assert "performCurrentCompoundVideoTool(tool, group: group)" in route
assert "let clip = prepareMainClipToolTarget()" in video
assert "prepareMainClipToolTarget()" in read("Views/EditorMotion.swift")
assert "prepareMainClipToolTarget()" in read("Views/EditorPlaybackBar.swift")
view = read("Views/EditorView.swift")
home = read("Views/HomeView.swift")
timeline = read("Views/EditorTimeline.swift")
assert timeline.count("seek(to: target, followCursorSelection: true)") == 2
assert "guard cursorAutoSelectedClipID != clipID else { return }" in timeline
assert read("Views/EditorPlaybackBar.swift").count("followCursorSelection: true") == 2
for s in (view, home):
    assert "@AppStorage(CursorClipSelectionPreference.key)" in s
assert "FrameEditingPreferencesView(fromEditor: true).toolbar" in view
assert "playhead = end\n        followCursorMainSelection()" in view
settings = home.split("struct FrameSettingsView: View", 1)[1].split("struct FrameSettingsLabel", 1)[0]
assert settings.count("Section(") == 4
for destination in ("FrameEditingPreferencesView()", "FrameTemplatePreferencesView()", "FrameExportPreferencesView()",
                    "ProjectSyncView()", "ProjectBackupView()", "TutorialSettingsView(includeLessonCenter: true)", "FrameAboutPreferencesView()"):
    assert destination in settings, destination
assert "Toggle(" not in settings and "defaultExportQuality" not in settings
prefs = home.split("struct FrameEditingPreferencesView", 1)[1].split("private struct FrameTemplatePreferencesView", 1)[0]
for name in ("AppString.timeline", "AppString.preview", "AppString.settingsEditingTools", "EditorToolOrderSettingsView()", "FramePreferenceResetRow", "if fromEditor"):
    assert name in prefs
assert 'editor.clip.tapOpensTools' in prefs
assert "userData = Data()" not in home.split("FramePreferenceResetRow {\n                    defaultID", 1)[1].split("}\n", 1)[0]
tutorial = read("Views/FrameTutorial.swift")
assert "FramePreferenceResetRow" in tutorial and "TutorialPreferences.resetProgress()" in tutorial
workflow = (root / ".github/workflows/apple-localization.yml").read_text()
tests = (root / "ios/VideoEditAppTests/EditorPerformanceTests.swift").read_text()
for test in ("testCursorSelectionResolvesRightBoundaryEndAndCompound", "testSettingsRoutesRuntimeMount"):
    assert "func " + test in tests and "-only-testing:VideoEditAppTests/EditorPerformanceTests/" + test in workflow
assert "feat/apple-cursor-selection-settings" in workflow
print("QA-61 cursor selection and category route/static contracts passed; Apple host and real gesture verification separate.")
