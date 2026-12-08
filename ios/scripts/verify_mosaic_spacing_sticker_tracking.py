#!/usr/bin/env python3
"""QA-79: shared overlay tracking contract, sticker ownership and mosaic spacing."""
from pathlib import Path

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
views = app / "Views"
mosaic = (views / "EditorMosaicWorkspace.swift").read_text()
order = (views / "EditorToolOrder.swift").read_text()
layers = (views / "EditorLayerTools.swift").read_text()
preview = (views / "EditorPreview.swift").read_text()
models = (app / "Models/OverlayModels.swift").read_text()
composition = (app / "Media/CompositionBuilder.swift").read_text()

def between(s, start, end):
    return s.split(start, 1)[1].split(end, 1)[0]

transport = between(mosaic, "private func transport()", "private func controls()")
assert transport.index("editor.mosaic.timeSlider") < transport.index("mosaicShowOriginal")
assert "            }.padding(.top,8)" in transport.split("mosaicShowOriginal", 1)[1]
assert "transport().padding(.bottom,12)" in mosaic
sticker = between(order, ".sticker: [", ".audio: [")
assert sticker.count("extra(.trackSticker, .subjectTracking, \"viewfinder\")") == 1
assert ".extra(.trackSticker):\n            overlayTrackingButton(item)" in layers
more = between(layers, "func overlayMoreGrid(", "func splitContextualPIP(")
assert 'if item.text != nil {\n                EditorActionSection(title: AppString.motionAndAdjustments.rawValue) {\n                    overlayTrackingButton(item)' in more
assert more.count("overlayTrackingButton(item)") == 1
assert "overlayOrderButton(item)" in more
button = between(layers, "private func overlayTrackingButton(", "private func removeOverlayTracking(")
assert "applied: item.subjectTrackingApplied" in button and "item.subjectTrackingRange" in button
assert "editor.sticker.subjectTracking" in button
assert 'contextualOptionButton(.tracking, icon: "viewfinder"' in button
panel = between(layers, "func contextualOptionsPanel(", "func trackingChoices(")
assert "trackOverlay(current, boxSize: size)" in panel and "removeOverlayTracking(item)" in panel
assert "item.subjectTrackingRange(at: playhead, duration: project.duration) == nil" in panel
tracking = between(layers, "func trackOverlay(", "func trackVideoLayer(")
assert "item.subjectTrackingRange(at: playhead, duration: project.duration)" in tracking
assert "startSubjectTracking(target: .overlay(item.id)" in tracking and "applySubjectTracking(positions, range: range" in tracking
assert "ObjectTracker.analyze" in layers
assert "project.overlays?[index] == item" in tracking and "return next" in tracking and "commitEditorChange(review.result)" in layers
assert "includeOverlays: Bool = false" in composition
assert "ObjectTracker.normalizedRegion(center: center, boxSize: trackingBoxSize)" in preview
assert "item.motionValue(at: time).position" in preview
assert "locked != true, hidden != true" in models
assert "subjectTracking.removing(from: visualTracks)" in models
remove = between(layers, "private func removeOverlayTracking(", "func contextualOptionsPanel(")
assert "clearSubjectTracking(duration: project.duration)" in remove and "commitEditorChange(next)" in remove
tests = (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()
perf = (ios / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
workflow = (ios.parent / ".github/workflows/apple-localization.yml").read_text()
for name, suite in [("testQA79StickerTrackingUsesSharedPipelineAndRestoresKeys", tests), ("testQA79StickerTrackingOrderMigration", perf)]:
    assert f"func {name}(" in suite and workflow.count(name) >= 2
assert workflow.count("fix/mosaic-spacing-sticker-tracking") == 3
assert workflow.count("fix/integrate-mosaic-spacing-sticker-tracking") == 3
print("QA-79 mosaic transport gap, direct sticker-only tracking, shared range/commit/removal/preview and SDK test registration: OK; Apple SDK and actual media separate.")
