#!/usr/bin/env python3
"""QA-95 source contracts; SDK, actual UI and playback require Apple runtime."""
from pathlib import Path

views = Path(__file__).resolve().parents[1] / "VideoEditApp/Views"
def read(name): return (views / (name + ".swift")).read_text()
def between(s, a, b): return s.split(a, 1)[1].split(b, 1)[0]
timeline, layout, editor = map(read, ("EditorTimeline", "EditorTimelineLayout", "EditorView"))
for source in (timeline, layout, editor):
    assert "timelineFocused" not in source
assert "toggleTimelineFocus" not in timeline + layout
assert "if !waveformDisplayEnabled" in layout and "return selected ? max(44, configured) : 44" in layout
assert "TimelineAudioAnnotationsView" in timeline
order = read("EditorToolOrder")
main = between(order, ".mainVideo: [photoDuration", ".pipVideo: [photoDuration]")
assert "$0.command != .video(.volume)" in main
creation = between(order, ".textCreation: [addText", ".text: Array")
assert "extra(.importSrt" in creation and "extra(.exportSrt" in creation and ", more]" not in creation
tools = between(read("EditorLayerTools"), "private func textCreationAction", "func splitContextualText")
assert "case .extra(.importSrt)" in tools and "case .extra(.exportSrt)" in tools and "case .extra(.more)" not in tools
assert "showSubtitleImporter = true" in tools and "saveTextSRT()" in tools
playback = read("EditorPlayback")
selection = between(playback, "func followCursorMainSelection()", "func seek(to")
assert "forgetToolOffset" in selection and "rememberToolOffset" not in selection
assert "forgetToolOffset" in between(timeline, "func selectMainTimelineClip", "func selectTrack")
motion = read("EditorMotion")
assert "panZoomPreviewRange" in motion and "playhead = range.lowerBound" in between(motion, "func previewPanZoomMotion()", "var panZoomPanel")
assert "toggleMotionPlayback()" in between(motion, "func previewPanZoomMotion()", "var panZoomPanel")
assert 'accessibilityIdentifier("editor.panZoom.preview")' in motion
assert "if wantsPlayback || motionPlayAfterBuild, let range = panZoomPreviewRange" in playback
assert "inputHeight" in read("EditorText") and "keyboard.chevron.compact.down" in read("EditorText")
assert "padding(.vertical, 3)" in between(read("EditorStickers"), "func stickerCollectionHeader", "ScrollViewReader")
assert "colorModeHeader\n            colorScopeFooter" in read("EditorColor")
assert "canvasModeHeader\n            canvasScopeFooter" in read("EditorCanvas")
assert "header\n                scopeFooter" in read("EditorVideoComponents")
assert "header\n            footer\n            reset" in read("EditorVideoEditing")
assert "Toggle(AppString.applyToAll.localized" not in read("EditorAudio")
# QA-95 follow-up: every existing scope row has the same vertical gap.
for name, count in (("EditorVideoEditing", 4), ("EditorAudio", 1), ("EditorCanvas", 1), ("EditorColor", 1), ("EditorEffects", 1), ("EditorVideoComponents", 1)):
    assert read(name).count(".editorApplyScopeRow()") == count, name
scope_row = between(read("Theme"), "func editorApplyScopeRow()", "struct AllClipsScopeButton")
assert ".frame(minHeight: 44)" in scope_row and ".padding(.vertical, 8)" in scope_row
pan = between(motion, "var panZoomPanel:", "func motionDetailLayout")
assert "AppString.pause_4f51c0 : AppString.preview" in pan and "AppString.previewBeforeApplying" not in pan
print("QA-95 source contracts: OK; runtime and visual confirmation separate.")
