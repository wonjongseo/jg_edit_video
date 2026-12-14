#!/usr/bin/env python3
"""Preview color policy wiring, not HDR device colorimetry."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
media = root / "VideoEditApp/Media"
builder = (media / "CompositionBuilder.swift").read_text()
compositor = (media / "FrameCompositor.swift").read_text()
paused = (media / "EditorPausedFrameRenderer.swift").read_text()
models = (media / "FrameCompositionModels.swift").read_text()
tests = (root / "VideoEditAppTests/ProjectModelTests.swift").read_text()
assert "let previewSDR = exportColor == nil && !includeOverlays" in builder
assert "previewSDR: previewSDR" in builder and "let previewSDR: Bool" in models
for tag in ("AVVideoColorPrimaries_ITU_R_709_2", "AVVideoTransferFunction_ITU_R_709_2", "AVVideoYCbCrMatrix_ITU_R_709_2"):
    assert tag in builder
assert "sourceIsHDR: source.hdr" in builder and "sourceIsHDR: video.hdr" in builder
assert "else if scene.previewSDR" in compositor and "CGColorSpace.itur_709" in compositor
assert "if usesHDR" in compositor and "CGColorSpace.itur_2100_PQ" in compositor
assert "toneMappedHDRImage(image)" in compositor and "FrameCompositor.toneMappedHDRImage(image)" in paused
assert "toneMappedPreview && !hasOverrides && quality != .photoDetail" in paused
assert "preserveHDR ? .matchSource : .forceSDR" in paused
assert "plane.sourceIsHDR && source.preservedHDR && Self.isHDRImage(source.frame)" in paused
assert "CGColorSpaceUsesExtendedRange(colorSpace)" in paused
assert "colorSpace.usesExtendedRange" not in paused
assert "fallback.dynamicRangePolicy = .forceSDR" in paused
assert "preserveHDR == preservedHDR" in paused
assert "sourceHDR|" in paused and "CGColorSpace.extendedLinearSRGB" in paused
assert "func testMixedOrientationPreviewColorParity()" in tests
print("Preview color parity routing static contract passed; actual HDR pixels and playback require Apple SDK/device.")
