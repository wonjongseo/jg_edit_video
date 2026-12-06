#!/usr/bin/env python3
"""QA-30 static routing guard. Real Swift compilation, XCTest and OS recognition require Apple SDKs."""
from pathlib import Path
app = Path(__file__).resolve().parents[1] / "VideoEditApp"
def read(name):
    return (app / name).read_text()
editor = read("Views/EditorVideoEditing.swift")
run = editor.split("func runSmartClipEdit(", 1)[1].split("func confirmSmartClipEdit(", 1)[0]
assert "options: options" in run and "smartEditBase = revision" in run
assert "pushUndo()" not in run and "project = updated" not in run
commit = editor.split("func confirmSmartClipEdit(", 1)[1].split("func isLegacyPhotoCandidate(", 1)[0]
assert commit.index("base == editorProject") < commit.index("updated.applySmartClipEdit(reviewed") < commit.index("pushUndo()") < commit.index("project = updated")
model = read("Models/Project.swift")
assert "func reviewed(including indices: Set<Int>)" in model and "kept.count <= 120" in model
layer = read("Views/EditorLayerTools.swift")
gen = layer.split("func generateCaptions(", 1)[1].split("func applyCaptionReview(", 1)[0]
assert "range: scope" in gen and "captionReviewBase = revision" in gen and "pushUndo()" not in gen
apply = layer.split("func applyCaptionReview(", 1)[1].split("// MARK:", 1)[0]
assert apply.index("captionReviewBase == editorProject") < apply.index("CaptionReviewRow.approved") < apply.index("commitEditorChange(next)")
assert "project.canvasOverlays + captions" in apply and "Set(captions.map" in apply
service = read("Views/EditorMediaServices.swift")
assert "func recognitionWindows(" in service and "maximumChunkDuration - 2 * overlap" in service and "CaptionRecognitionPolicy.sourceSlice" in service
assert "requiresOnDeviceRecognition = true" in service
for name in ("Views/HomeView.swift", "Views/EditorCommands.swift"):
    assert "EditorPlatformUI.usesFileMediaPicker" in read(name)
layout = read("Views/EditorTimelineLayout.swift")
assert "tablet: EditorPlatformUI.isTablet" in layout and "func steppedTime(" in layout
timeline = read("Views/EditorTimeline.swift")
assert "phases: [.down, .repeat]" in timeline and "TimelineKeyboardPolicy.steppedTime" in timeline
tests = (app.parent / "VideoEditAppTests/ProjectModelTests.swift").read_text()
for test in ("testSmartReviewSelectsOnlyApprovedRemovalOrSplit", "testSmartAnalysisSettingsChangeSilenceCandidates",
             "testCaptionSelectedScopeAndBoundedMixedAudioWindows", "testCaptionReviewEditsExcludesAndClampsBeforeApply",
             "testAdaptiveAppleWorkspaceAndFrameAccurateKeyboard"):
    assert "func " + test in tests
print("QA-30 static analysis/review/range/Apple platform checks passed; XCTest and Apple runtime remain separate.")
