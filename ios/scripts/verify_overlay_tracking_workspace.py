#!/usr/bin/env python3
"""QA-84 source/CI contract; actual Apple decoder, Vision and UI require SDK/device."""
from pathlib import Path
ios=Path(__file__).resolve().parents[1]
views=ios/"VideoEditApp/Views"
layers=(views/"EditorLayerTools.swift").read_text()
media=(views/"EditorMediaServices.swift").read_text()
preview=(views/"EditorPreview.swift").read_text()
editor=(views/"EditorView.swift").read_text()
video=(views/"EditorVideoEditing.swift").read_text()
playback=(views/"EditorPlayback.swift").read_text()
state=(views/"EditorSessionState.swift").read_text()
tests=(ios/"VideoEditAppTests/ProjectModelTests.swift").read_text()
ci=(ios.parent/".github/workflows/apple-localization.yml").read_text()
runner=layers.split("private func startSubjectTracking(",1)[1].split("func generateSpeech",1)[0]
panel=layers.split("func contextualOptionsPanel(",1)[1].split("func overlayMoreGrid(",1)[0]
tracker=media.split("enum ObjectTracker {",1)[1].split("enum AudioPitchError",1)[0]
assert "contextualOption = nil; trackOverlay" not in panel
assert "contextualOption = nil; trackVideoLayer" not in panel
assert runner.index("let candidate = try apply(positions, snapshot)") < runner.index("subjectTrackingReview = SubjectTrackingReview") < runner.index("guard commitEditorChange(review.result)") < runner.index("contextualOption = nil")
assert "project == review.base" in runner
assert "subjectTrackingError = error.localizedDescription" in runner and "catch is CancellationError" in runner
assert "subjectTrackingTask?.cancel()" in panel and editor.count("subjectTrackingTask?.cancel()") >= 3
assert "ProgressView(value: subjectTrackingProgress)" in panel and "option == .tracking && trackingOverlay" in panel
assert "target == selectedTrack &&" in preview and "target.allowsSubjectTrackingOperation(operation)" in preview
assert "guard operation == .move else { return false }" in state
assert "!trackingOverlay && !previewLoading" in preview and "guard scenePhase == .active, !trackingOverlay" in preview
assert "strip.disabled(contextualOption == .tracking && trackingOverlay)" in video
assert "guard !trackingOverlay else { return }" in playback
assert "AVAssetReaderVideoCompositionOutput" in tracker and "copyNextSampleBuffer()" in tracker
assert "CMSampleBufferGetPresentationTimeStamp" in tracker and "AVAssetImageGenerator" not in tracker
assert "analysisComposition.frameDuration = CMTime" in tracker and "videoComposition.mutableCopy()" in tracker
assert "workerGate.acquire()" in tracker and "workerGate.release()" in tracker
assert "last.time = to" in tracker
assert "job.performVision" in tracker and "job.cancel()" in tracker and "stallSeconds" in tracker
assert "checkpointTarget" in tracker and "readChunk(" in tracker
assert "prior: prior, cpuVision: cpuVision" in tracker and "for attempt in 0..<2" in tracker
assert "next.usesCPUOnly = cpuVision" in tracker and ".useSoftwareRenderer: cpuVision" in tracker
assert "analysisComposition.customVideoCompositorClass == nil" in tracker
assert "guard job.snapshot().0 != nil else { throw failure }" in tracker
assert "isCheckpointFrame(time, expected: prior.time)" in tracker and "descriptor.distance(to: prior.frameDescriptor)" in tracker
assert "hasMissing: firstMissing != nil, hasPending: pendingRecovery != nil" in tracker
assert "completed.points.filter" in tracker and "checkpoint = next" in tracker and "reported = max(reported" in tracker
assert "checkpointInterval = 20.0" in media and "checkpointPTSTolerance = 0.002" in media
assert "MosaicPatchFrame(frame)" in tracker and "patch.reacquire" in tracker
assert "pendingRecovery = (box, time)" in tracker and "if let recovered = pendingRecovery" in tracker
assert "firstMissing == nil, pendingRecovery == nil" in tracker and "reader.status == .completed" in tracker
for test,count in [("testQA84ObjectTrackingRecoveryPolicyAndOverlayTransform",2),("testQA84ThreeMinuteSubjectTrackingSequentialMedia",1)]:
    assert "func "+test in tests and ci.count(test)==count
assert ci.count("fix/overlay-tracking-mosaic-recovery")==3
print("QA-84 tracking workspace/size lock, sequential PTS decoder, 20s confirmed checkpoints, isolated alternate retry, bounded recovery, cancellation/error/progress, 3-minute SDK test registration: static OK; Apple runtime separate.")

assert "trackingSizeControl()" in panel
assert "Slider(value: $trackingBoxSize, in: 0.05...0.8, step: 0.01)" in layers
assert "canResize:item.locked != true && contextualOption != .tracking" in preview
assert "mainClipAction(.smallSubject" not in panel
