"""QA-94 wiring and regression contracts; actual pixels are covered by Apple XCTest."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = root / "VideoEditApp"
def read(path):
    return (app / path).read_text()

ui = read("Views/EditorCaptureDrawing.swift")
model = read("Models/DrawingModels.swift")
draw = read("Media/DrawingArtworkRenderer.swift")
builder = read("Media/CompositionBuilder.swift")
preview = read("Views/EditorPreviewComponents.swift")
paused = read("Media/EditorPausedFrameRenderer.swift")
layer = read("Views/EditorLayerTools.swift")
project = (root / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
assert "beginFrameArtwork(drawing:title == .drawing)" in layer
assert "frameArtworkAvailable" in ui and "pausePlayback()" in ui
assert "includeOverlays:true" in draw and "usePreviewProxies:false" in draw
assert "quality:full ? .capture : .precise" in draw
assert "if quality != .capture" in paused
assert "PHPhotoLibrary.requestAuthorization(for:.addOnly)" in ui and "CGImageDestination" in ui
assert "editorProject==request.revision" in ui and "commitEditorChange(next)" in ui
assert "DrawingDocument.maximumStrokes" in ui and "DrawingDocument.maximumPoints" in ui
assert "case pen, brush, highlighter, neon, line, arrow, ellipse, rectangle, eraser, eraseStroke, eyedropper" in model
overlay = read("Models/OverlayModels.swift").split("struct CanvasOverlay:", 1)[1].split("struct OverlaySubjectTracking:", 1)[0]
assert "var drawing: DrawingDocument? = nil" in overlay
assert "var artworkBaseScale: Double { drawing == nil ? safeScale : 1 }" in overlay
assert "func drawingProgress(at time: Double)" in overlay
assert "var artworkBaseScale:" not in model
assert "func drawingProgress(at time: Double)" not in model
for path in ("Views/EditorMotion.swift", "Views/EditorPreview.swift", "Media/FrameRenderPipeline.swift"):
    assert "item.artworkBaseScale" in read(path), path
assert "DrawingArtworkRenderer.image" in builder and "DrawingArtworkRenderer.image" in preview
assert "DrawingArtworkRenderer.image" in read("Media/FrameCompositionModels.swift")
assert "item.artworkBaseScale" in read("Media/FrameRenderPipeline.swift")
assert "context.setBlendMode(.clear)" in draw
assert "cache.totalCostLimit" in draw
assert "splitDrawingOverlay" in ui and "drawingContextualActions" in layer
assert "case video, text, sticker, drawing, audio" in read("Views/EditorTimelineLayout.swift")
for name in ("DrawingModels.swift", "DrawingArtworkRenderer.swift", "EditorCaptureDrawing.swift"):
    assert f"{name} in Sources" in project
tests = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
assert "func testQA94DrawingVectorRoundTripAndRaster" in tests
assert "func testQA94CaptureUsesActualCompositionAndResolution" in tests
print("QA-94 capture/drawing composition, bounded vectors, independent tools and Apple tests: OK")

assert "SharedTextColorControls(" in ui and "SharedTextColorSwatches(" in ui
assert "private let palette=" not in ui and "HStack(spacing:4)" in ui
assert "renderStyleVersion:DrawingStroke.currentRenderStyleVersion" in ui
assert "var renderStyleVersion: Int? = nil" in model
assert "stroke.usesEnhancedStyle" in draw and "private static func drawEnhanced(" in draw
assert "for i in 0..<12" in draw and "pass(0.38,alpha:1,ink:core)" in draw
assert "func testDrawingEnhancedBrushAndNeonRaster" in tests
