#!/usr/bin/env python3
"""Regression contract for photo-only idle preview upgrade."""
from pathlib import Path

app = Path(__file__).resolve().parents[1] / "VideoEditApp"
renderer = (app / "Media/EditorPausedFrameRenderer.swift").read_text()
playback = (app / "Views/EditorPlayback.swift").read_text()
motion = (app / "Views/EditorMotion.swift").read_text()
editor = (app / "Views/EditorView.swift").read_text()
assert "case .scrub: return 640" in renderer
assert "case .precise: return 1280" in renderer
assert "case .photoDetail: return 3840" in renderer
assert "self == .photoDetail ? 1920 : sourceMaxDimension" in renderer
assert "scene.mainPlane?.clip.isStillImage == true, scene.transition == nil" in renderer
assert "let detailPrefix = decodeQuality == .photoDetail" in renderer
assert "quality: decodeQuality" in renderer
assert "quality: .photoDetail" in playback
assert "Task.sleep(for: .milliseconds(250))" in playback
assert playback.count("wantsPhotoDetailPreview(item: item, logicalTime: logicalTime)") >= 3
assert "previewStillGeneration == token" in playback
assert "quality: .p720" in playback
assert "detailOnly: true" in motion
assert "!thumbnailMemoryConstrained && !thumbnailResourceLimited" in editor
print("Photo-only adaptive detail preview static contract: OK; runtime timing and pixels require Apple SDK.")
