#!/usr/bin/env python3
"""QA-59 source contracts; UIKit/AVFoundation/SwiftUI runtime checks need Apple SDK."""
from pathlib import Path
app = Path(__file__).resolve().parents[1] / "VideoEditApp"
def read(name): return (app / name).read_text()
project = read("Models/Project.swift")
assert "if time < cursor - 0.000001 { return index }" in project
assert "if abs(time - cursor) <= 0.000001 { return index + 1 }" in project
order = read("Views/EditorToolOrder.swift").split("static let groups:", 1)[1].split("static func items", 1)[0]
for old in ("extra(.alignAudio", "extra(.bringToFront", "extra(.manageTranslationGroups", "extra(.autoCaptionsAndTranslation", "extra(.importSrt", "extra(.exportSrt"):
    assert old not in order, old
assert ".autoTranslation" in order
tools = read("Views/EditorLayerTools.swift")
assert "if !linkedGroups.isEmpty" in tools
assert "trackingSelectionGuide.localized" in tools and "action(trackingBoxSize)" in tools
assert "moveOverlayOrder(item, front: false)" in tools
assert "contextualOptionButton(.timing" not in tools.split("func overlayMoreGrid", 1)[1].split("func splitContextualPIP", 1)[0]
picker = read("Views/EditorSubtitleViews.swift")
assert "@Binding var translateAfter: Bool" in picker and "isOn: $translateAfter" in picker
preview = read("Views/EditorPreview.swift")
assert "ForEach(entries)" in preview and ".zIndex(entry.hitPriority(selected: selectedTrack))" in preview
assert "layers.indices.contains($0)" in preview
assert "ObjectTracker.normalizedRegion(center: center, boxSize: trackingBoxSize)" in preview
assert "cornersOnly:true" in read("Views/EditorTimeline.swift")
assert "showsOriginalWithGain: false" in read("Views/EditorTimeline.swift") and "showsOriginalWithGain: false" in read("Views/EditorAudio.swift")
assert "AudioWaveformGain" in read("Models/AudioTimelineModels.swift")
media = read("Views/EditorMediaServices.swift")
assert "decodeSource(source, to: decoded)" in media and "CMBlockBufferCopyDataBytes" in media
assert "pcmDiskSettings(format)" in media and "AVLinearPCMIsNonInterleaved: false" in media
assert "try Task.checkCancellation()" in media
audio = read("Views/EditorAudio.swift").split("func applyNeuralSpeech", 1)[1]
assert audio.count("guard commitEditorChange(next) else { return }") == 2
assert "compositionErrorDetails(error)" in audio
assert ".upMirrored" in read("Views/Theme.swift") and ".downMirrored" in read("Views/Theme.swift")
tutorial = read("Views/FrameTutorial.swift")
assert "if practicing || (target.map { !layout.frame.intersects($0) } ?? false)" in tutorial
assert "offerTutorialTip(.timeline)" not in read("Views/EditorPlayback.swift")
motion = read("Views/EditorMotion.swift")
for name in ["motionDetailPreview", "motionDetailPanel", "motionTransformControls", "motionCurveControls", "motionPropertyWorkspace", "motionPreviewGestureSurface"]:
    assert f"var {name}: AnyView" in motion, name
assert "func motionDetailLayout(size: CGSize) -> AnyView" in motion
assert "openOverlayMotionEditor(item, sticker: sticker)" in read("Views/EditorStickers.swift")
print("QA-59 updated menus, clip boundary, applied audio gain, PCM fallback, overlay hit order, tracking, tutorial and keyframe boundaries: static OK; Apple runtime/device separate.")
