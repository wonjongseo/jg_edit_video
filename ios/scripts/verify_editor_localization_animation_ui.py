"""QA-42: dynamic localization, preview/save transactions, tracking and shared UI wiring."""
from pathlib import Path
import re

base = Path(__file__).resolve().parents[1]
app = base / "VideoEditApp"

def read(path):
    return (app / path).read_text()

views = {p.stem:p.read_text() for p in (app / "Views").glob("*.swift")}
# 리소스 등록만으로는 문자열 변수/연결/조건식의 런타임 현지화가 보장되지 않습니다.
for name, source in views.items():
    for number, line in enumerate(source.splitlines(), 1):
        assert not re.search(r'String\(format:\s*format\b', line), (name, number, line)
        assert not re.search(r'(?:Text|Label|Button|accessibilityLabel|navigationTitle|alert)\(\s*"[^"]*[가-힣][^"]*"\s*\+', line), (name, number, line)
        if 'FrameLocalization.' not in line and 'LocalizedStringKey' not in line:
            assert not re.search(r'(?:Text|Label|Button|alert)\([^"\n]*\?\s*"[^"]*[가-힣]', line), (name, number, line)
assert 'AppString.processingValue.format(' in views["EditorVideoEditing"]
assert 'request.action.titleKey.localized' in views["EditorVideoEditing"]
assert 'AppString.allClipsValue.format(' in views["EditorCanvas"]
assert 'FrameLocalization.format(format, value * multiplier)' in views["EditorAudioComponents"]
assert 'group.titleKey.localized' in views["EditorTimeline"]

overlay = read("Models/OverlayModels.swift")
animation = read("Models/StickerCatalogModels.swift")
timeline = read("Models/TimelineModels.swift")
assert "var animationKeyframeCache: OverlayAnimationKeyframeCache?" in overlay
assert "cache.source == animationKeyframeSource(duration: duration)" in animation
assert "computeConvertedAnimationTracks(duration: duration)" in animation
assert "refreshAnimationKeyframes(duration: project.duration)" in views["EditorText"]
assert "convertedAnimationTracks(duration: projectDuration) ?? item.visualTracks" in timeline
assert 'Button(AppString.keyframeEditor.localized, systemImage: "diamond")' in views["EditorStickers"]
assert 'Button(AppString.editKeyframesAfterSaving.localized' not in views["EditorStickers"]
assert 'Button("저장 후 키프레임 편집"' not in views["EditorStickers"]
assert "overlayMotionFromSticker = sticker" in views["EditorStickers"]
assert "overlayMotionFromSticker == true" in views["EditorPersistence"]
assert "overlayMotionFromSticker == false" in views["EditorPersistence"]
assert "if handoff == nil {" in views["EditorMotion"]
assert "guard commitEditorChange(updated) else { return }" in views["EditorMotion"]
assert "pushUndo()" in views["EditorPersistence"]
assert "draft.generatedOverlayBaseline.map" in views["EditorMotion"]
assert "standardSelectionTimeStrip(range: range, keys: overlayAnimationPreviewKeys)" in views["EditorEffects"]
assert "if overlayAnimationScrubbing" in views["EditorPreview"]
assert "applied: item.hasAppliedOverlayAnimation" in views["EditorLayerTools"]

assert "AVSpeechSynthesizer()" in views["EditorSubtitleViews"]
assert "utterance.voice = voice" in views["EditorSubtitleViews"]
assert "audition.play(text: item.text" in views["EditorSubtitleViews"]
assert "audition.stop()" in views["EditorSubtitleViews"]
assert "subjectTracking?.removing(from: visualTracks)" in overlay
assert "generatedByTime[point.time]?.contains(point)" in overlay
assert "applied: item.subjectTrackingApplied" in views["EditorLayerTools"]
assert 'mainClipAction(.removeTracking' in views["EditorLayerTools"]

home = views["HomeView"]
assert "coverLocalTime(for: request.clip)" in home
assert "time: plane.start + localTime" in home
assert "workingSize: renderSize, outputSize: outputSize, localTime: localTime" in home
assert "time: time ?? plane.start" in read("Media/FrameRenderPipeline.swift")
assert 'item.command == .extra(.selectedVideoDelete), selectedTrack == nil, let clip' in views["EditorVideoEditing"]
assert "video.filter { $0.command != .video(.delete) && $0.command != .video(.volume) }" in views["EditorToolOrder"]
assert ".pipVideo: [photoDuration] + video" in views["EditorToolOrder"]
assert "toolOrder.items(layer == nil ? .mainVideo : .pipVideo)" in views["EditorVideoEditing"]
for name in ("EditorSpeedPanel", "EditorAudioSpeedView", "AdvancedEditorPanels"):
    assert "EditorRateControls(" in views[name]
for name in ("EditorText", "AdvancedEditorPanels"):
    assert "EditorAnimationChoiceTile(" in views[name]
for name in ("EditorVideoComponents", "EditorTransitions", "EditorEffects", "EditorColor", "EditorText"):
    assert "EditorLayerValueSlider(" in views[name]
tests = (base / "VideoEditAppTests/ProjectModelTests.swift").read_text()
for name in ("testSavedOverlayAnimationKeyframesRoundTrip", "testTrackingRemovalPreservesManualKeys", "testAnimatedCoverUsesVisibleTime"):
    assert f"func {name}(" in tests
print("QA-42 dynamic UI localization, shared controls, speech audition, animation transactions, tracking, cover routing passed; XCTest/device separate.")
