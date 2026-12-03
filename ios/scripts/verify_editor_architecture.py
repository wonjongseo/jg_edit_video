#!/usr/bin/env python3
"""기능별 Swift 소스가 Xcode 앱 타깃에 등록되어 있는지 정적으로 검사한다."""
from pathlib import Path
import re
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
pbx = (root / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
app = root / "VideoEditApp"
group_files = list((app / "Views").glob("Editor*.swift"))
group_files += [app / "Models" / name for name in ("EditClip.swift", "AudioCue.swift", "VideoLayer.swift", "Project.swift", "EditorHistory.swift", "TimelineModels.swift")]
group_files += [app / "Media" / name for name in ("CompositionBuilder.swift", "AudioCompositionBuilder.swift", "FrameRenderPipeline.swift", "FrameCompositor.swift", "EditorPausedFrameRenderer.swift", "TransitionRenderer.swift", "VideoEffectRenderer.swift", "CanvasBackgroundRenderer.swift")]
sources = pbx.split("/* Begin PBXSourcesBuildPhase section */", 1)[1].split("/* End PBXSourcesBuildPhase section */", 1)[0]
for path in group_files:
    assert path.is_file(), path
    assert sources.count("/* " + path.name + " in Sources */") == 1, path
scheme = ET.parse(root / "VideoEditApp.xcodeproj/xcshareddata/xcschemes/VideoEditApp-DevelopmentLite.xcscheme").getroot()
assert scheme.find("LaunchAction").get("buildConfiguration") == "Development Lite"
assert scheme.find("ArchiveAction").get("buildConfiguration") == "Release Lite"
assert scheme.find("TestAction").get("buildConfiguration") == "Debug Lite"
assert re.search(r'SWIFT_OPTIMIZATION_LEVEL = "-O";\s*SWIFT_COMPILATION_MODE = incremental;', pbx)
print("Static architecture check passed; Xcode compilation and runtime tests are separate.")


# QA-17j: 전체 도구/선택 기본 행/더보기의 소유권과 실제 화면 분기를 확인한다.
# 이 검사는 UI 빌드·샘플 재생·터치/스크롤 검증을 대체하지 않는다.
views = app / "Views"
video = (views / "EditorVideoEditing.swift").read_text()
layers = (views / "EditorLayerTools.swift").read_text()
editor = (views / "EditorView.swift").read_text()
workspace = (views / "EditorTimelineLayout.swift").read_text()
models = (app / "Models" / "AdvancedEditing.swift").read_text()
def between(source, start, end):
    return source.split(start, 1)[1].split(end, 1)[0]

basic = between(video, "func sharedVideoActionGrid(", "func canUseSharedVideoTool(")
more = between(video, "var mainClipMoreControls:", "func beginSmartClipEdit(")
more_common = between(video, "func sharedVideoMoreControls(", "func sharedVisualAction(")
pip = between(layers, "func pipMoreGrid(", "// MARK: - 오디오")
overlay = between(layers, "func overlayMoreGrid(", "func splitContextualPIP(")
screen = between(editor, "var editorScreen:", ".onChange(of: selectedTrack)")
dedicated = between(video, "func dedicatedTrackWorkspace(", "func standardToolPanel(")
assert "ForEach(SharedVideoTool.allCases)" in basic
assert "EditorVideoMenuCatalog.moreVisualTabs" in more_common
assert "videoShortcutCount" not in video
assert "timelineContent(" not in screen and "타임라인 · 상세 편집 중" not in screen
assert "timelineContent(" in workspace
assert "if !dedicatedWorkspaceIsMenu" in dedicated and "advancedVisualTab.usesSelectionTimeStrip" in dedicated
assert "case .mask, .chroma, .cutout, .blend, .animation: return false" in models
for block in (basic, more, more_common, pip):
    assert not any('mainClipAction("' + title + '"' in block for title in ("효과", "필터·보정", "캔버스", "키프레임 편집")), block
assert 'mainClipAction("순서"' not in more
assert 'mainClipAction("키프레임 편집"' not in overlay
assert "layerManagementMenu" not in pip and "videoLayoutPresetMenu" not in pip
assert "originalAudioVideoButton" not in video
assert 'mainClipAction("소리 복원"' in more
print("QA-17j static tool ownership and detail layout check passed.")

# QA-17k/l: 영상 애니메이션 선택 → 최신 합성 준비 → 자연 종료까지 실제 재생.
playback = (views / "EditorPlayback.swift").read_text()
animation_panel = (views / "AdvancedEditorPanels.swift").read_text()
animation_update = between(video, "func updateAdvancedVisualDraft(", "func advancedVisualScopeFooter(")
assert "selectAnimation(item)" in animation_panel
assert "advancedVisualPlayAfterBuild = shouldPlay" in animation_update
assert "previewTask?.cancel()" in animation_update and "seekGeneration = UUID()" in animation_update
assert "draft.animationPreviewRange(in: editorProject.mainClipIndex)" in playback
assert "advancedVisualDraft == buildingAdvancedVisualDraft, scenePhase == .active" in playback
assert "advancedVisualBuiltDraft == advancedVisualDraft" in playback
assert "layer == nil && preset.isEntrance" in models and "index.precedingClip(of: original.id)" in models
assert "advancedVisualPlayAfterBuild = false" in between(video, "func finishAdvancedVisual(", "func applyEditingTemplate(")
print("QA-17k static animation preview routing and isolation check passed.")
assert "min(2, index.precedingClip(of: original.id)?.duration" in models
assert "return (start + lower - context)...index.duration" in models
assert "else if !continuousVideoAnimationPreview, let range = detailPlaybackRange" in playback
assert "advancedVisualDraft != nil && advancedVisualTab == .animation" in playback
assert "handleEditorPlaybackEnd(notification)" in editor
assert "저장 후 키프레임 편집" not in animation_panel
print("QA-17l static continuous animation playback and prior context check passed.")

# QA-17m: 세 탐색 경로에 공통 모델이 연결되고, 저장 좌표를 표시에도 사용한다.
timeline = (views / "EditorTimeline.swift").read_text()
time_strip = (views / "EditorAudioComponents.swift").read_text()
snap_model = (app / "Models" / "TimelineModels.swift").read_text()
assert "recognizer.velocity(in: scrollView).x" in workspace
assert "velocity: velocity, sampleTime: sampleTime, isEnding: true" in timeline
assert "sampleTime: value.time.timeIntervalSinceReferenceDate, isEnding: true" in timeline
assert "sampleTime: value.time.timeIntervalSinceReferenceDate, isEnding: true" in time_strip
assert "visibleStudioLanes.flatMap" in playback and "preferredKeys: lists.preferred" in playback
assert "fastVelocity" in snap_model and "resumeVelocity" in snap_model and "if fast { latched = nil; return raw }" in snap_model
assert "TimelineVisualKeyTimes.x(time: time" in timeline and "TimelineVisualKeyTimes.main" in playback
assert "(range.start...range.end).contains(time)" in timeline
assert "storageEnd:clip.end" in (views / "EditorMotion.swift").read_text()
print("QA-17m static keyframe snap routing and marker geometry check passed.")


# QA-17n: 실제 이동 좌표 및 고정 배율 전달, 이전 선택 키 강도와 넓은 화면 보정.
assert "samplePosition: Double(translation)" in playback
assert "samplePosition: Double(x)" in time_strip
assert "CACurrentMediaTime()" in workspace
assert "timelineScrubPPS ?? (60 * zoom)" in timeline
assert "timelineScrubPPS = nil" in playback
assert "otherEnter = ipadInput ? 10 : (wideViewport ? 8 : 4)" in snap_model
assert "otherRelease = ipadInput ? 14 : (wideViewport ? 10 : 6)" in snap_model
assert "correctSparseSamples" in playback and "correctSparseSamples" in time_strip
assert "measured <= Self.resumeVelocity, lastIntervalWasSlow, !isEnding" in snap_model
print("QA-17n static device-consistent keyframe snap routing check passed.")


# QA-17o: 전용 Pan & Zoom 시간축은 실제 키 목록 대신 A/B만 공유한다.
motion_view = (views / "EditorMotion.swift").read_text()
motion_model = (app / "Models" / "VisualMotionModels.swift").read_text()
key_times = between(motion_view, "func motionDetailTimelineKeyTimes(", "var motionDetailPreview:")
assert "settings.endpointTimelineTimes(in:draft)" in key_times
assert "keys: motionDetailTimelineKeyTimes(draft)" in motion_view
assert "return motionDetailTimelineKeyTimes(draft)" in playback
assert "previousPan:draft.originalPan" in motion_model
assert "panZoomSupport: Bool? = nil" in motion_model
assert "!hasBefore, hasHiddenBefore" in motion_model
assert "!hasAfter, hasHiddenAfter" in motion_model
assert "if fraction >= 1 { return range.upperBound }" in motion_model
assert "panZoomEndSelected = false; updatePanZoom(next)" in motion_view
assert "panZoomEndSelected = true; updatePanZoom(next)" in motion_view
print("QA-17o static Pan & Zoom endpoint-only timeline and storage routing check passed.")


# QA-17p: iPad의 좁은 창/빠른 갱신에서만 입력 보정 및 독립적인 감도를 사용한다.
assert "preferredEnter = ipadInput ? 12 : Self.enterDistance" in snap_model
assert "preferredRelease = ipadInput ? 18 : Self.releaseDistance" in snap_model
assert "static let enterDistance = 8.0" in snap_model and "static let releaseDistance = 16.0" in snap_model
assert "if ipadInput, elapsed < 0.006" in snap_model
assert "if travel > 3 { fast = true }" in snap_model
assert "measured > Self.resumeVelocity || (isEnding && !ipadInput)" in snap_model
assert "if !ipadInput || elapsed > 0.12 { lastIntervalWasSlow = false }" in snap_model
assert "return UIDevice.current.userInterfaceIdiom == .pad" in playback
assert "#if targetEnvironment(macCatalyst)" in playback
assert playback.count("ipadInput: TimelineKeyframeSnap.usesIPadInputCalibration") == 2
assert time_strip.count("ipadInput: TimelineKeyframeSnap.usesIPadInputCalibration") == 2
assert "TimelineTimestampedPan(target: self" in workspace
assert "touches.first?.timestamp ?? event.timestamp" in workspace
assert "(recognizer as? TimelineTimestampedPan)?.inputTimestamp ?? CACurrentMediaTime()" in workspace
print("QA-17p static iPad input clock, snap profile and legacy phone routing check passed.")
