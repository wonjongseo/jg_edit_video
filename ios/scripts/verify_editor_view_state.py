"""QA-39 source wiring and reference timing checks, not Swift runtime verification."""
from pathlib import Path
import math

base = Path(__file__).resolve().parents[1]
root = base / "VideoEditApp"
def source(path):
    return (root / path).read_text()

library = source("Models/ProjectLibrary.swift")
editor = source("Views/EditorView.swift")
timeline = source("Views/EditorTimeline.swift")
persistence = source("Views/EditorPersistence.swift")
home = source("Views/HomeView.swift")
speed = source("Views/EditorVideoEditing.swift")
mapping = source("Models/MainClipSpeedDraft.swift")
geometry = source("Media/CompositionBuilder.swift")
render = source("Media/FrameRenderPipeline.swift")
assert "frame.editor.timelineZoom." in library
assert "removeObject(forKey: timelineZoomKey(project.id))" in library
assert "initialTimelineZoom: library.editorTimelineZoom(for: project)" in home
assert "_timelineZoom = State(initialValue: CGFloat(preference.zoom))" in editor
assert "_lastScale = State(initialValue: CGFloat(preference.zoom))" in editor
assert "_timelineFitActive = State(initialValue: preference.fitActive)" in editor
assert "timelineZoomDirty = true" in timeline
assert timeline.count("checkpointTimelineZoom()") >= 3
assert editor.count("checkpointTimelineZoom()") >= 3
assert "guard timelineZoomDirty else { return }" in persistence
assert "library.saveEditorTimelineZoom" in persistence
assert "local / oldDuration * newDuration" in mapping
assert "cursor + newDuration - oldDuration" in mapping
assert speed.count("VideoSpeedCursorMapping.time(") == 4
assert "SpeedCurve.outputTime(sourceTime, segments: segments)" in speed
assert "old.clip.speed != new.clip.speed" in speed and "ripple: false" in speed
assert "playhead = mapped" in speed and "checkpointEditorCursor(force: true)" in speed
assert "SHA256.hash(data: data)" in home and "request.visualKey" in home
assert "canvas: project.canvas" in home
assert "generator.appliesPreferredTrackTransform = false" in home
assert "CompositionBuilder.mainFrameGeometry" in home and "try mainFrameGeometry(" in geometry
assert "FrameRenderPipeline.coverImage" in home and "renderContext.createCGImage" in home
assert "maskImage: clip.advancedMask" in home
assert "mainImage(source, plane: plane, time: time ?? plane.start" in render
assert "guard !Task.isCancelled" in home
assert "struct EditorResetRow" in source("Views/Theme.swift")
assert "struct EditorResetLabel" in source("Views/Theme.swift")
for filename, marker in [
    ("EditorVideoEditing", "mainClipResetRow(tool)"),
    ("EditorVideoEditing", "advancedVisualControls(draft, resetOnly: true)"),
    ("EditorCanvas", 'if canvasTab == .scaleAndPosition { EditorResetRow'),
    ("EditorVideoComponents", "EditorResetRow { draft.reset(); if compound { groupReset = true } }"),
    ("EditorAudio", "audioDetailResetRow(cue, tool: tool)"),
    ("EditorText", "textDesignResetRow"),
    ("EditorColor", "colorPersonalResetMenu"),
    ("EditorStickers", "EditorResetRow {"),
    ("EditorLayerTools", 'beginTextMode(item, tab: .transform)'),
    ("EditorMotion", "motionResetConfirm = true"),
]:
    assert marker in source("Views/" + filename + ".swift"), filename
assert "confirmationDialog(" in source("Views/EditorMotion.swift")

def remap(cursor, start, old, new, total, ripple):
    if cursor < start:
        target = cursor
    elif cursor < start + old:
        target = start + (cursor - start) / old * new
    else:
        target = cursor + new - old if ripple else cursor
    return max(0, min(total, target))

count = 0
for start in [0, 1.25, 60, 1800]:
    for old in [0.1, 1, 9, 600]:
        for rate in [0.25, 0.5, 1, 1.5, 2, 4, 10]:
            new = old / rate
            total = start + new + 20
            for fraction in [0, 0.01, 0.25, 0.5, 0.99]:
                cursor = start + fraction * old
                for ripple in [True, False]:
                    t = remap(cursor, start, old, new, total, ripple)
                    assert math.isclose((t - start) / new, fraction, abs_tol=1e-9)
                    count += 1
            assert math.isclose(remap(start + old, start, old, new, total, True), start + new, abs_tol=1e-9)
            assert math.isclose(remap(start + old + 10, start, old, new, total, True), start + new + 10, abs_tol=1e-9)
            assert remap(start + old + 1, start, old, new, start + old + 20, False) == start + old + 1
test = (base / "VideoEditAppTests" / "ProjectModelTests.swift").read_text()
for name in ["testEditorTimelineZoomPreferenceIsProjectLocalAndSurvivesReopen",
             "testVideoSpeedCursorMappingPreservesOriginalFrameAndRipple",
             "testProjectThumbnailIdentityTracksVisualEdits",
             "testProjectThumbnailDecodesTrimmedVideoAndStillCarrier"]:
    assert "func " + name in test
assert "pixel(mask, x: 0.05, y: 0.05)" in test and "pixel(crop, x: 0.05, y: 0.5)" in test
print(f"QA-39 static zoom, retime, rendered cover, reset routing and {count} timing model cases passed; Apple SDK/XCTest/device remain separate.")
