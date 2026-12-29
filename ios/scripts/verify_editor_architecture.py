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
screen = between(editor, "private func editorScreenContent(", ".onChange(of: selectedTrack)")
dedicated = between(video, "func dedicatedTrackWorkspace(", "func standardToolPanel(")
assert "ForEach(toolOrder.items(layer == nil ? .mainVideo : .pipVideo))" in basic
assert 'item.command == .extra(.selectedVideoDelete), selectedTrack == nil' in video
assert '.id("selectedVideoDelete")' in video and "canUseSharedVideoTool(.delete, clip: clip, layer: nil)" in video
assert "EditorVideoMenuCatalog.moreVisualTabs" in more_common
assert "videoShortcutCount" not in video
assert "timelineContent(" not in screen and "타임라인 · 상세 편집 중" not in screen
assert "timelineContent(" in workspace
assert "if !dedicatedWorkspaceIsMenu" in dedicated and "advancedVisualTab.usesSelectionTimeStrip" in dedicated
assert "case .mask, .chroma, .cutout, .blend, .animation: return false" in models
for block in (basic, more, more_common, pip):
    assert not any("mainClipAction(." + title in block for title in ('effects', 'filterAndColorCorrection', 'filtersAndAdjustments', 'canvas', 'keyframeEditor')), block
assert 'mainClipAction(.arrangement' not in more
assert 'mainClipAction(.keyframeEditor' not in overlay
assert "layerManagementMenu" not in pip and "videoLayoutPresetMenu" not in pip
assert "originalAudioVideoButton" not in video
assert 'mainClipAction(.restoreAudio' in more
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
assert 'AppString.editKeyframesAfterSaving' not in animation_panel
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
assert "otherEnter = (wideViewport ? 8 : 4) * strength.factor" in snap_model
assert "otherRelease = (wideViewport ? 10 : 6) * strength.factor" in snap_model
assert "TimelineKeyframeSnap.editor(" in playback and "TimelineKeyframeSnap.editor(" in time_strip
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


# QA-17q: 사용자 확인 원인(기기별 OFF). 실제 iPhone/iPad는 같은 프로필/기본 ON.
home = (views / "HomeView.swift").read_text()
persistence = (views / "EditorPersistence.swift").read_text()
assert 'static let preferenceKey = "editor.timeline.keyframeSnap"' in snap_model
assert "static let defaultEnabled = true" in snap_model
assert "@AppStorage(TimelineKeyframeSnap.preferenceKey) var keyframeSnapEnabled = TimelineKeyframeSnap.defaultEnabled" in editor
assert "@AppStorage(TimelineKeyframeSnap.preferenceKey) private var keyframeSnap = TimelineKeyframeSnap.defaultEnabled" in home
assert "wideViewport: desktopInput && (viewportWidth ?? 0) >= 680" in snap_model
assert "correctSparseSamples: desktopInput" in snap_model
assert "#if targetEnvironment(macCatalyst)" in snap_model
assert "ipadInput" not in snap_model and "usesIPadInputCalibration" not in playback + workspace + time_strip
assert playback.count("TimelineKeyframeSnap.editor(") == 2
assert time_strip.count("TimelineKeyframeSnap.editor(") == 2
assert "guard keyframeSnapEnabled else" in playback and "guard enabled, raw.isFinite" in snap_model
print("QA-17q static shared iPhone/iPad snap default and input profile check passed.")

# QA-17r: Pan & Zoom은 임시 탐색 위치를 프로젝트 커서로 남기지 않는다.
begin_pan = between(motion_view, "func beginPanZoomEditor(", "var panZoomCursorAtEndpoint:")
finish_motion = between(motion_view, "func finishMotionEditor(", "var motionFrameDuration:")
assert begin_pan.index("let returnPosition = (time: playhead, offset: timelineViewportOffset)") < begin_pan.index("beginMotionEditor(target:")
assert begin_pan.index("guard let draft = motionDraft else { return }") < begin_pan.index("panZoomReturnPosition = returnPosition")
assert "let returnPosition = panZoomReturnPosition" in finish_motion
assert finish_motion.index("motionDraft = nil") < finish_motion.index("if let position = returnPosition") < finish_motion.index("if rebuild && !wasOverlay { refreshPreview() }")
assert "playhead = ProjectLibrary.boundedEditorCursor(position.time, duration: editorDuration)" in finish_motion
assert "timelineViewportOffset = position.offset" in finish_motion
assert "checkpointEditorCursor(force: true)" in finish_motion
assert "panZoomReturnPosition?.time ??" in persistence
assert "panZoomReturnPosition = nil" in finish_motion
print("QA-17r static Pan & Zoom entry cursor snapshot, exit restore and persistence check passed.")


# QA-17s/74: 홈·편집기 편집 환경에서 설정하고 모든 스냅 경로에 같은 강도를 전달한다.
assert 'static let preferenceKey = "editor.timeline.keyframeSnapStrength"' in snap_model
assert "static let defaultValue: Self = .weak" in snap_model
assert "trimBoundarySnap" in timeline and "snappedTrimTranslation" in timeline
assert "preferredEnter = Self.enterDistance * strength.factor" in snap_model
assert "preferredRelease = Self.releaseDistance * strength.factor" in snap_model
assert "@AppStorage(TimelineKeyframeSnapStrength.preferenceKey)" in home and "@AppStorage(TimelineKeyframeSnapStrength.preferenceKey)" in editor
assert 'Picker(AppString.keyframeSnapStrength.localized, selection: $keyframeSnapStrength)' in home and 'Picker(AppString.keyframeSnapStrength.localized, selection: $keyframeSnapStrength)' not in timeline
assert playback.count("strength: keyframeSnapStrength") == 2
assert time_strip.count("strength: snapStrength") == 2
assert "snapStrength: keyframeSnapStrength" in layers and "snapStrength: keyframeSnapStrength" in motion_view
assert "static let fastVelocity = 600.0" in snap_model and "static let resumeVelocity = 350.0" in snap_model
print("QA-17s static shared snap strength setting and all scrub routes check passed.")

# QA-17t: 같은 오디오 트랙에서 원본 직후 삽입, 충돌하는 후속 클립만 이동, 한 트랜잭션.
audio = (views / "EditorAudio.swift").read_text()
audio_model = (app / "Models" / "AudioTimelineModels.swift").read_text()
duplicate = between(audio, "func duplicateAudioCue(", "func deleteAudioCue(")
assert "AudioLaneLayout.duplicate(cue, range: range" in duplicate
assert "firstFreeStart" not in duplicate and "addCue(copy)" not in duplicate
assert "case .failure(let error):" in duplicate and "audioEditMessage = error.message" in duplicate
assert duplicate.count("pushUndo()") == 1 and "project.cues = insertion.cues" in duplicate
assert "selectAddedAudio(insertion.copy)" in duplicate and "persist(); refreshPreview()" in duplicate
assert "copy.start = range.end" in audio_model and "updated.insert(copy, at: sourceIndex + 1)" in audio_model
assert "if next.start >= occupiedUntil - tolerance { break }" in audio_model
assert "updated[index].locked != true" in audio_model and "guard end <= duration + tolerance" in audio_model
assert "updated[index].start += shift" in audio_model and "spans.filter { $0.laneID == cue.laneID }" in audio_model
assert "showTimelineManager && audioEditMessage != nil" in workspace and "audioEditMessage != nil && !showTimelineManager" in audio
print("QA-17t static audio adjacent duplication, collision-only movement and atomic commit check passed.")

# QA-17u: 일반 오버레이만 모서리 드래그로 전환하며 기존 정밀 상자/PIP의 손잡이를 보존합니다.
preview = (views / "EditorPreview.swift").read_text()
preview_components = (views / "EditorPreviewComponents.swift").read_text()
assert 'cornersOnly:editingTab != .textBox' in preview
assert "cornersOnly: Bool = false" in preview
assert "directPreviewResizeHandles(target:target,geometry:geometry,pose:pose,canvas:canvas,cornersOnly:true)" in timeline
assert "cornersOnly ? PreviewResizeEdge.corners : PreviewResizeEdge.sides" in preview_components
assert "edge.isCorner ? geometry.cornerTouchSize : geometry.handleTouchSize" in preview_components
assert ".position(geometry.guidePoint(edge))" in preview_components and "selectionInset(size:" in preview_components
assert "if edge.isCorner {" in preview_components and "cornerAxisFactors" in preview_components
assert "applyTransform(factor:factor,degrees:0)" in preview_components
print("QA-17u static corner resize, precision box/PIP preservation and gesture routing check passed.")

# QA-17y / QA-23d: read-only guides and diagnostic routing.
motion_v169 = (views / "EditorMotion.swift").read_text()
preview_v169 = (views / "EditorPreview.swift").read_text()
assert 'DisclosureGroup(AppString.advancedValueAndRateGraphs.localized' in motion_v169
assert "MotionGraphSeries.samples" in motion_v169
assert "if motionPathVisible, !showFullPreview, let draft = motionDraft" in preview_v169
assert "if motionDraft != nil && !showFullPreview && !wantsPlayback" in preview_v169
assert "MotionPathGuide(draft: draft, canvas: previewCanvas)" in preview_v169
assert "editorDuration: Double { editorProject.mainClipIndex.duration }" in editor
assert "editorProject == revision" in video
assert "base == editorProject" in video
print("QA-17y/23d static guide, revision, and indexed-duration routing check passed.")

# QA-26b: some View 분리만으로 깊은 ModifiedContent 런타임 타입이 다시 연결되지 않도록
# 독립 task 호스트 및 실제 타입 소거 경계를 검사합니다. 실제 기기 크래시 재현은 별도입니다.
stages = ("editorPlayerLifecycleContent", "editorTextLifecycleContent", "editorToolLifecycleContent",
          "editorLifecycleContent", "editorAssetPickerContent", "editorDocumentContent",
          "editorAudioLinkContent", "editorMediaImportContent", "editorMediaPickerContent",
          "editorMediaContent", "editorCaptionPresentationContent", "editorSubtitlePresentationContent",
          "editorSettingsPresentationContent", "editorKeyboardLifecycleContent",
          "editorFullPreviewPresentationContent")
# QA-38: AnyView 반환 getter의 중첩 호출도 스택을 소진할 수 있으므로
# 실제 자식 View의 생성과 각 modifier 묶음의 적용을 순차 호출로 분리한다.
for stage in stages:
    signature = f"@inline(never)\n    private func {stage}(_ content: AnyView) -> AnyView"
    assert signature + " {\n        AnyView(content" in editor or (stage == "editorAudioLinkContent" and signature + " {\n        var content = AnyView(content" in editor), stage
    assert f"var {stage}:" not in editor, stage
    assert editor.count(f"{stage}(content)") == 1, stage
composition = between(editor, "private func makeEditorContent() -> AnyView {", "\n    }")
expected = ["var content = editorScreen()"] + [f"content = {stage}(content)" for stage in stages[:-1]] + [f"return {stages[-1]}(content)"]
assert composition.strip().splitlines() == [expected[0]] + ["        " + line for line in expected[1:]]
assert "@inline(never)\n    private func makeEditorContent()" in editor
assert "@inline(never)\n    private func editorScreen() -> AnyView" in editor
assert "@inline(never)\n    private func editorScreenContent(size modeSize: CGSize) -> AnyView" in editor
assert "editorScreenContent(size: geometry.size)" in editor
player_stage = between(editor, "private func editorPlayerLifecycleContent(", "private func editorTextLifecycleContent(")
assert "AnyView(content" in player_stage and "AnyView(AnyView(editorScreen)" not in player_stage
print("QA-38 static sequential non-inlined editor composition and screen boundary check passed.")
assert "EditorTrackMetadataHost(requestID: editorMetadataRequestID)" in player_stage
assert ".task(id:" not in player_stage
host_stage = between(editor, "private struct EditorTrackMetadataHost: View", "extension EditorView")
assert ".task(id: requestID)" in host_stage and "guard requestID != nil, !Task.isCancelled" in host_stage
assert "guard !showExport, scenePhase != .background else { return nil }" in editor
assert "testEditorRuntimeMountAndReopenWithMedia" in (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
print("QA-26b static runtime type boundaries, metadata task isolation and smoke-test registration check passed.")

# QA-26c: 플랫폼별 AudioBufferList 포인터 도우미 대신 공통 PCM 채널 API를 사용합니다.
dictation_media = (views / "EditorMediaServices.swift").read_text()
assert "UnsafeMutableAudioBufferListPointer" not in dictation_media
pcm_copy = between(dictation_media, "enum TextDictationPCMBufferCopy", "enum TextDictationPolicy")
for channel_data in ("floatChannelData", "int16ChannelData", "int32ChannelData"):
    assert f"source.{channel_data}, destination.{channel_data}" in pcm_copy
assert "source.frameLength <= destination.frameCapacity" in pcm_copy
assert "source.stride == stride, destination.stride == stride" in pcm_copy
assert "let buffers = interleaved ? 1 : channels" in pcm_copy
assert "TextDictationPCMBufferCopy.copy(buffer, to: converted)" in dictation_media
assert "AVAudioConverter(from: source, to: format)" in dictation_media
pcm_tests = (root / "VideoEditAppTests/ProjectModelTests.swift").read_text()
for name in ("Float32", "Int16", "Int32", "RejectsIncompatibleDestination"):
    assert f"func testDictationPCMBufferCopy{name}(" in pcm_tests
print("QA-26c static Catalyst-compatible PCM copy and regression test registration check passed.")

# QA-29: 사진의 표시 시간 및 입력 장치에 따른 공통 UI 정책. 정적 검사만 수행.
clip = (app / "Models" / "EditClip.swift").read_text()
project = (app / "Models" / "Project.swift").read_text()
importer = (app / "Models" / "ProjectLibrary.swift").read_text()
theme = (views / "Theme.swift").read_text()
text_ui = (views / "EditorText.swift").read_text()
timeline = (views / "EditorTimeline.swift").read_text()
components = (views / "EditorAudioComponents.swift").read_text()
samples = (views / "EditorSampleComponents.swift").read_text()
test_src = (root / "VideoEditAppTests" / "ProjectModelTests.swift").read_text()
assert "func settingPhotoDuration" in clip and "edited.setTrimEnd(endpoint" in clip
assert "func setPhotoDuration(id:" in project and "confirmedLegacyPhoto && original.stillImage == nil" in project
assert "shiftLayers(startingAt: boundary, by: edited.duration - original.duration)" in project
assert importer.count("EditClip.photo(") == 3
assert importer.count("stillImage: false") == 3
assert 'if clip.isStillImage || isLegacyPhotoCandidate(clip)' in video
assert 'mainClipAction(clip.isStillImage ? AppString.photoDuration.rawValue : AppString.legacyPhotoDuration.rawValue' in video
assert "updated.setPhotoDuration(" in video and "photoDurationClip(id)" in editor
assert "let shortClip = tileWidth < 48" in timeline
assert "TimelineWorkspaceMath.trimHandleOffset(width: tileWidth" in timeline
assert "TimelineWorkspaceMath.trimHandleHit(x: x, start: start, width: tileWidth)" in timeline
assert "focused && keyboardVisible && !isDesktop" in theme
assert "textUsesSoftwareKeyboardLayout" in text_ui and "keyboardWillShowNotification" in editor
assert "EditorPlatformUI.control(64, 80)" in components and "EditorPlatformUI.control(44, 52)" in components
assert "EditorToolbarMetrics.rowHeight" in workspace and "EditorToolbarMetrics.rowHeight" in video and "EditorToolbarMetrics.rowHeight" in layers
# Transition keeps its two fixed preview frames; effect catalog rows use the
# available width, while the standalone thumbnail retains the platform metrics.
assert samples.count("EditorPlatformUI.sample(112)") == 2
assert samples.count("EditorPlatformUI.sample(63)") == 2
assert ".frame(width: catalogTile ? nil : EditorPlatformUI.sample(124), height: catalogTile ? nil : EditorPlatformUI.sample(70))" in samples
assert ".aspectRatio(16.0 / 9, contentMode: .fit)" in samples
effect_catalog = (views / "EditorEffects.swift").read_text()
assert "catalogTile: true" in effect_catalog and ".frame(width: previewWidth)" in effect_catalog
assert "let previewWidth = min(240, max(1, rowWidth * 0.44))" in effect_catalog
assert "testPhotoDurationMainAndPIPHaveIndependentLogicalLengths" in test_src
assert "testImportedPhotoExtendedCompositionAndReopen" in test_src
assert "testDesktopControlsAndPhysicalKeyboardPolicy" in test_src
print("QA-29 static still-photo, desktop presentation and keyboard policy checks passed; Apple runtime verification remains required.")

# QA-31: 동일 화면 속도·손잡이 연속 스크롤·누적 변위 제한·짧은 막대.
session = (views / "EditorSessionState.swift").read_text()
layout = (views / "EditorTimelineLayout.swift").read_text()
model = (root / "VideoEditApp" / "Models" / "TimelineModels.swift").read_text()
assert "TimelineWorkspaceMath.edgeScrollSeconds(direction: timelineEdgeDirection, pps: move.pps" in timeline
assert "TimelineWorkspaceMath.edgeScrollSeconds(direction: timelineEdgeDirection, pps: pps" in timeline
assert "timelineEdgeDirection * 0.06" not in timeline
assert "TimelineWorkspaceMath.edgeScrollSeconds(direction: direction, pps: pps" in session
assert ".task(id: timelineTrimScroll?.id)" in timeline
assert "session.effectiveTranslation + step" in timeline and "session.accept(step: step, actual:" in timeline
assert "translation + session.scrollTranslation" in timeline
assert "timelineTrimScroll = nil" in timeline and editor.count("timelineTrimScroll = nil") >= 2
assert "if widthChanged, timelinePanTrim != nil" in layout and "cancelActiveTimelineTrim()" in layout
assert "configuration.onPanChange(translation, velocity, sampleTime, viewportX)" in layout
assert "scrollTranslation += accepted" in session and "blockedDirection" in session
assert "func trimHandleHit(" in model and "func trimHandleOffset(" in model
for test in ("testTimelineTrimEdgeScrollUsesSamePixelSpeedAtEveryZoom",
             "testTimelineTrimEdgeScrollStopsAtLimitsWithoutAccumulatingOvershoot",
             "testTimelineTrimEdgeScrollChangesOnlySelectedBoundary",
             "testShortTimelineTrimHandlesHaveSeparateHitTargetsWithoutChangingTimeWidth"):
    assert "func " + test in test_src
print("QA-31 static common edge scroll, trim/cancellation routing and short-handle regression registration passed.")

# QA-32: 입력 의도/실제 재생과 표시 부하 분리, 메인 클립의 뷰포트 한정 렌더.
pause = between(playback, "func pausePlayback(", "func seek(by")
assert pause.index("wantsPlayback = false") < pause.index("player.pause()")
assert pause.index("playAfterPreviewSeek = false") < pause.index("player.pause()")
assert pause.index("player.pause()") < pause.index("player.currentTime().seconds")
assert "if wasPlaying { cancelPreviewStill(clear:true) }" in pause
assert "player.seek(" not in pause and "refreshPreview()" not in pause
observer = playback.split("player.addPeriodicTimeObserver(", 1)[1]
assert "timescale: 30" in observer and "if publishPosition" in observer
assert observer.index("playbackPreviewClock.time = next") < observer.index("if publishPosition")
assert "gap > 0.09" in session and "constrainedUIInterval = 1.0 / 15.0" in session
assert "normalUIInterval = 1.0 / 30.0" in session
preview_views = (views / "EditorPreview.swift").read_text()
media_views = (views / "EditorPreviewComponents.swift").read_text()
assert "content(playing ? clock.time : fallback)" in preview_views
assert "previewOverlayObject(item, canvas: canvas, time: time)" in preview_views
assert "TimelineMainClipSlice.make(" in timeline and ".frame(width: slice.width)" in timeline
assert "viewportStart: Double(slice.localOffset)" in timeline and "fullClipWidth: slice.fullWidth" in timeline
clip_tile = between(timeline, "func clipTile(_ clip:", "private func clipTileThumbnails(")
assert "let showTrim: Bool = !compoundSelecting && motionDraft == nil && (selected || trimDragClipID == clip.id)" in clip_tile
assert "visible: slice.showsStart && showLeadingTrim, offset: -handleOffset" in clip_tile
assert "visible: slice.showsEnd && showTrailingTrim, offset: handleOffset" in clip_tile
assert "viewportRange: viewportRange" in timeline
# QA-46: 메인 클립의 SwiftUI 타입 검사 경계와 이전 표시/제스처 계약.
assert "let handleInset: CGFloat = max(0, (44 - slice.fullWidth) / 2)" in clip_tile
assert "let handleOffset: CGFloat = 22 + handleInset" in clip_tile
assert "accessibleClipTileFace(clip," in clip_tile and "clipTileMotionOverlay(clip," in clip_tile
assert clip_tile.count("clipTileTrimHandle(clip,") == 2
tile_thumbnails = between(timeline, "private func clipTileThumbnails(", "private func clipTileDurationLabel(")
assert "trimUndoSnapshot?.clips.first(where: { $0.id == clip.id })" in tile_thumbnails
assert "let start: Double = still ? 0 : (original?.start ?? clip.start)" in tile_thumbnails
assert "let end: Double = still ? 0.05 : (original?.end ?? clip.end)" in tile_thumbnails
assert "viewportStart: Double(slice.localOffset)" in tile_thumbnails and "fullClipWidth: slice.fullWidth" in tile_thumbnails
tile_face = between(timeline, "private func clipTileFace(", "private func accessibleClipTileFace(")
assert "if slice.showsStart" in tile_face and "if slice.showsEnd && hasOriginalAudio" in tile_face
assert "selected || paired ? 2 : 1" in tile_face
tile_accessible = between(timeline, "private func accessibleClipTileFace(", "private func clipTileTrimHandle(")
assert "guard canSelectTimelineClipByTap" in tile_accessible and "selectMainTimelineClip(clip)" in tile_accessible
assert "AppString.videoClipDurationValue.format(" in tile_accessible
assert "AppString.transitionFromPreviousClip.localized" in tile_accessible and "AppString.transitionToNextClip.localized" in tile_accessible
tile_trim = between(timeline, "private func clipTileTrimHandle(", "private func clipTileMotionOverlay(")
assert "if visible" in tile_trim and "trimHandle(clip: clip, leading: leading, timelineWidth: timelineWidth)" in tile_trim
assert ".frame(width: 44, height: mainTimelineLaneHeight)" in tile_trim and ".offset(x: offset)" in tile_trim
tile_motion = between(timeline, "private func clipTileMotionOverlay(", "func trimFrameImage(")
assert "draft.target == .main(clip.id)" in tile_motion and "editorProject.mainKeyTimes[clip.id]" in tile_motion
assert "slice.visibleTime(start: segmentStart, duration: clip.duration)" in tile_motion
assert tile_motion.count("viewportRange: viewportRange") == 2
assert "AnyView" not in clip_tile
print("QA-46 static clip tile type-check boundaries and interaction contract passed; Xcode build remains required.")
assert "width - viewportStart" in media_views
assert "TimelineDecodeGate(limit:1)" in media_views
assert "TimelineWaveformCache.cached" in media_views and "TimelineThumbnailCache.cached" in media_views
assert ".environment(\\.timelineMediaPlaybackActive, wantsPlayback)" in editor
assert "EditorMainQueueProbe" in session and "!pending" in session and "mainQueue.stop()" in editor
perf_tests = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
for test in ("testPlaybackCadenceKeepsLatestSamplesWithoutCatchUp",
             "testLongMainClipPaintWidthAndSourceCoordinatesAreBounded",
             "testSlicedThumbnailGridUsesStableOriginalSourceGrid",
             "testPauseMetricsMeasureStateObservationNotPhysicalInput"):
    assert "func " + test in perf_tests
# 수치 좌표 독립 모델: 긴 클립에서도 시간/원본 좌표를 바꾸지 않고 픽셀 폭만 제한.
import math
cases = 0
for duration in (900, 177 * 60):
    for pps in (0.15, 1, 15, 60, 240, 1920):
        for viewport in (320, 768, 1200, 2560):
            for fraction in (0, .01, .2, .5, .8, .99, 1):
                center = duration * fraction
                origin = viewport / 2 - center * pps
                full = max(1, duration * pps)
                left, right = max(-44, origin), min(viewport + 44, origin + full)
                assert 0 < right - left <= viewport + 88
                local_offset = left - origin
                logical = local_offset / full * duration
                assert math.isclose(left + (center - logical) * pps, viewport / 2, abs_tol=1e-6)
                cases += 1
print(f"QA-32 static routing and {cases} viewport coordinate cases passed; Apple latency/FPS and XCTest remain unmeasured.")

# QA-33: 원본 크기/해상도/FPS/길이, 기기 상태, 가시 범위에 따른 썸네일 밀도와 캐시.
assert "struct TimelineThumbnailPolicy" in media_views
for marker in ("spacing: 100", "spacing: 125", "spacing: 150", "duration >= 3600", "duration >= 1800",
               "bytes >= gigabyte", "fps >= 50", "longEdge >= 3840", "policy.spacing / 100",
               "densityViewportWidth ?? viewportWidth", "sourcePolicy ?? .unknown", "adjusted(limited: limited)",
               "AVAssetImageGenerator(asset: AVURLAsset(url: url))",
               "TimelineThumbnailDiskCache.shared.read(diskID)",
               "TimelineThumbnailDiskCache.shared.store(image, key: diskID)", "SHA256.hash(data:",
               "64 * 1024 * 1024", "countLimit: Int = 3000", "prune(reservingBytes:",
               "systemFileNumber", "modificationDate", 'still ? "still" : cell.id'):
    assert marker in media_views, marker
assert "static let thumbnails = TimelineDecodeGate(limit:1)" in media_views
assert "let still: Bool = clip.isStillImage" in tile_thumbnails and "still: still" in tile_thumbnails
assert "timelineThumbnailWorkBusy" in editor and "timelineZoomGestureActive" in timeline
assert "thumbnailMemoryConstrained" in editor and "thumbnailMemoryWarning" in editor
assert "TimelineThumbnailCache.clearMemory()" in editor and "TimelineThumbnailCache.clearMemory()" in playback
for test in ("testThumbnailDensityAdaptsToResolutionFrameRateDurationBytesAndPressure",
             "testThumbnailDiskCacheReopensEvictsAndRecoversCorruption"):
    assert "func " + test in perf_tests
# 수치 모델만 검증: 같은 확대와 뷰포트에서 더 높은 부하일수록 시간 셀이 넓어짐.
adaptive_cases = 0
for pps in (5, 30, 120, 600):
    for viewport in (320, 768, 1200, 2560, 5000):
        for spacing in (100, 125, 150, 180):
            desired = max(100, viewport / 32)
            step = 2 ** round(math.log2(desired / pps)) * (spacing / 100)
            base = 2 ** round(math.log2(desired / pps))
            assert math.isclose(step / base, spacing / 100)
            assert viewport / (step * pps) <= 32 * 2**.5
            adaptive_cases += 1
print(f"QA-33 static adaptive thumbnail/cache routing and {adaptive_cases} density model cases passed; runtime decode/cache performance requires Apple SDK/device.")

# QA-33a: 재생/탐색 중 정지하지 않는 가시 썸네일 채우기, 시간 범위 내 캐시 재사용.
strip = between(media_views, "struct ClipThumbnailStrip: View", "// AVPlayerLayer")
assert "guard !deferred" not in strip and "guard source == nil, !deferred" not in strip
assert '.task(id: url.path + "|" + String(mediaSuspended))' in strip
assert '.task(id: key + "|" + String(mediaSuspended))' in strip
assert "TimelineThumbnailWorkPolicy(busy: busy, limited: limited)" in strip
assert "TimelineDecodeGate.thumbnailMetadata.run" in media_views
assert "TimelineDecodeGate.thumbnails.run(minimumRest: work.minimumRest)" in media_views
assert "if began { lastCompletion" in media_views
assert "TimelineThumbnailWorkPolicy.retryDelays[attempt]" in strip
assert "TimelineThumbnailCache.cachedRepresentative" in strip
assert "cached.sample - cached.tolerance >= start" in media_views and "cached.sample + cached.tolerance <= end" in media_views
assert "url.path as NSString" in media_views and "index.samples.count > 64" in media_views
assert "representativeKey == key" in strip and "loadedKey == key ? image" in strip
assert "generator.cancelAllCGImageGeneration()" in media_views
for test in ("testThumbnailWorkPolicyPacesWithoutBlockingAndPreservesTimeRange",
             "testBusyTimelineThumbnailCacheFillsAndReusesValidRepresentative"):
    assert "func " + test in perf_tests
print("QA-33a static continuous fill, pacing, key stability, bounded retry and representative reuse checks passed; actual Apple decoding requires XCTest/device.")

# QA-33b: 메타데이터/공유 디코더에 종속되지 않는 실제 장면 표시.
assert "if !mediaSuspended {" in strip and "if let source, source.url == url" not in strip
assert "TimelineThumbnailCell(url: url" in strip and ".equatable()" not in strip
assert "TimelineThumbnailGrid.pixelSpan(cell: cell" in strip
assert "size: CGSize(width: CGFloat(span.upperBound-span.lowerBound), height: geometry.size.height)" in strip
assert ".frame(width: slice.width, height: mainTimelineLaneHeight)" in timeline
assert "TimelineThumbnailCache.thumbnail(url: url, cell: cell" in strip
frame_request = between(media_views, "static func thumbnail(url: URL", "private static func release(")
assert "AVAssetImageGenerator(asset: AVURLAsset(url: url))" in frame_request
assert "source(" not in frame_request and "source.decoder" not in frame_request
assert "TimelineThumbnailSource.diskIdentity(url)" in frame_request
assert "Task { await TimelineThumbnailDiskCache.shared.store(image, key: diskID) }" in frame_request
assert "Image(uiImage: image).resizable().scaledToFill()" in strip
for test in ("testClipThumbnailStripRendersRealVideoPixels", "testBusyTimelineThumbnailCacheFillsAndReusesValidRepresentative"):
    assert "func " + test in perf_tests
assert "drawHierarchy(in: bounds" in perf_tests and "XCTAssertTrue(allBlue" in perf_tests
print("QA-33b static metadata-independent rendering and direct URL decoding checks passed; actual displayed pixels require Apple XCTest/device.")

# QA-34: 전체 맞춤은 배율과 최초 중심만 결정하고 가로 탐색을 막지 않습니다.
assert "overviewPinned && fits(duration: duration, width: width, zoom: zoom)" in layout
assert "overviewPinned: timelineOverviewPinned" in timeline and "overviewPinned: timelineOverviewPinned" in editor
assert "timelineScrubInitialCenter = center" in playback and "timelineOverviewPinned = false" in playback
assert "timelineViewportOffset = center - playhead" in playback
assert "if let fittedOffset { timelineViewportOffset = fittedOffset }" in playback
# 기존 네 터치 변경/종료 경로와 Catalyst 휠 경로를 각각 확인합니다.
scrub_call = "updateTimelineContentScrub(target, translation:"
mac_wheel = between(timeline, "private func macChangeWheel(", "private func macFinishWheel(")
assert mac_wheel.count(scrub_call) == 1
assert "updateTimelineContentScrub(target, translation: delta, pps: scale)" in mac_wheel
assert "macWheelScrubActive, let start = scrubStart" in mac_wheel
assert timeline.replace(mac_wheel, "", 1).count(scrub_call) == 4
assert "timelineOverviewPinned = true" in between(timeline, "func zoomTimeline(", "func laneLabel(")
assert "(!timelineOverviewPinned || !TimelineZoomLayout.fits(" in timeline
fitted_cases = 0
for duration in (.2, 1, 18, 900, 10620):
    for width in (180, 360, 780, 1440):
        pps = min(32 * 60, width * .92 / duration)
        initial = duration / 2
        for cursor in (0, duration / 3, duration):
            for shift in (-2, -1, -.3, 0, .2, 1, 2):
                raw = cursor + shift * duration
                target = min(duration, max(0, raw))
                position = raw if raw < 0 or raw > duration else target
                center = min(duration, max(0, initial + position - cursor))
                x = width / 2 + (target - center) * pps
                assert -1e-6 <= x <= width + 1e-6
                assert 0 <= center <= duration
                if shift == 0:
                    assert math.isclose(center, initial)
                if shift == -2:
                    assert center == target == 0
                if shift == 2:
                    assert center == target == duration
                if 0 < raw < duration:
                    assert math.isclose(center, min(duration, max(0, initial + shift * duration)))
                fitted_cases += 1

# 선택한 텍스트/자막만 좌우 두 구간으로 분할하고 기존 Undo 및 합성 규약을 사용합니다.
overlay_models = (app / "Models/OverlayModels.swift").read_text()
project_models = (app / "Models/Project.swift").read_text()
animation_models = (app / "Models/StickerCatalogModels.swift").read_text()
text_panel = between(layers, "func contextualOverlayPanel(", "func overlayTransformMenu(")
split_action = between(layers, "func splitContextualText(", "func duplicateContextualOverlay(")
split_model = between(project_models, "mutating func splitTextOverlay(", "mutating func moveTextOverlay(")
assert 'mainClipAction(.split, icon: "scissors") { splitContextualText(item) }' in text_panel
assert "item.canSplitText(at: playhead" in text_panel and "guard !overlayDraftMode" in split_action
assert split_action.count("pushUndo()") == 1 and "selectedTrack = .overlay(right.id)" in split_action
assert "persist(); refreshPreview()" in split_action and "let row = textTimelineRows[id]" in split_model
assert "items.replaceSubrange(index...index, with: [parts.0, parts.1])" in split_model
assert "left.visibleUntil = time" in overlay_models and "right.visibleFrom = time" in overlay_models
assert "left.textTrackID = row; right.textTrackID = row" in overlay_models
assert "left.animationReference = reference; right.animationReference = reference" in overlay_models
assert "let interval = item.animationInterval(duration: duration)" in animation_models
assert "$0.isVisible(at: time, duration: editorDuration)" in preview_views
assert "edge.logical.nextDown" in preview_views
for test in ("testFittedTimelineCanScrollToBothProjectEdgesWithoutChangingZoom",
             "testFittedTimelineKeepsGestureAndSnappedTimeAligned",
             "testTextSplitPreservesRowOrderContentMotionAndAnimation",
             "testTextSplitRejectsLockedHiddenStickerAndInvalidTimesWithoutMutation"):
    assert "func " + test in test_src
print(f"QA-34 static fitted scroll/text split routing and {fitted_cases} coordinate model cases passed; XCTest and runtime remain separate.")

# QA-35: 긴 영상과 대규모 레이어의 실제 표시/조회/프레임 요청을 제한합니다.
history = (app / "Models/EditorHistory.swift").read_text()
timeline_models = (app / "Models/TimelineModels.swift").read_text()
paused = (app / "Media/EditorPausedFrameRenderer.swift").read_text()
composition = (app / "Media/CompositionBuilder.swift").read_text()
audio_composition = (app / "Media/AudioCompositionBuilder.swift").read_text()
standard = between(timeline, "func standardTimelineClip(", "func textClipHitFrame(")
assert "TimelineMainClipSlice.standard(" in standard and ".frame(width: slice.width, height:" in standard
assert "slice.showsStart" in standard and "slice.showsEnd" in standard and ".offset(x: slice.x)" in standard
assert "slice.visibleMarkerTime(" in standard and "viewportRange: viewportRange" in standard
assert "let expectedX = labelWidth + slice.x" in timeline and "let expectedWidth = slice.width" in timeline
assert "timelineReadCache.mainIndex.at(time).first" in timeline and "laneIndexes[lane.id]?.at(time).first" in timeline
assert "editorProject.overlays(at: time)" in preview_views and "editorProject.pipIndex.at(time)" in preview_views
assert "duration.nextDown" in history and "overlayIndex.at(sample)" in history
assert "editorProject.mainKeyTimes" in timeline and "editorProject.overlayKeyTimes" in timeline and "editorProject.pipKeyTimes" in timeline
assert "TimelineVisualKeyTimes.markers(in: times" in timeline
assert "mediaMetadataKey: String { editorProject.mediaMetadataKey }" in timeline
assert "lanePositions" in timeline
wave_view = between(media_views, "struct AudioWaveformView:", "struct ClipThumbnailStrip:")
task_id = wave_view.split(".task(id:", 1)[1].split(") {", 1)[0]
assert "String(mediaSuspended)" in task_id and "playbackActive" not in task_id
assert "TimelineWaveformDiskCache.shared.read(cacheID)" in media_views and "TimelineWaveformDiskCache.shared.store(value, key: cacheID)" in media_views
assert "TimelineThumbnailSource.diskIdentity(url) == identity" in media_views
assert "64 * 1024 * 1024, countLimit: Int = 512" in media_views and "data.write(to: url, options: .atomic)" in media_views
assert "try await acquireFrame()" in paused and "releaseFrame()" in paused and "cancelWaitingFrame(id)" in paused
assert "preciseSourceGenerators.count >= 2" in paused and "preciseAsset !== asset" in paused
assert "previewStillSuccessfulGeneration = previewStillGeneration" in playback
assert "Task.yield()" in composition and "now - lastYield >= 0.008" in composition
assert composition.count("try await cadence.checkpoint()") >= 8 and audio_composition.count("try await cadence.checkpoint()") >= 3
assert "time - lastProgress >= 0.1" in composition
for test in ("testLongStandardLayerSlicesKeepRealEdgesAndMarkerCoordinates",
             "testIndexedPlaybackOverlaysAndPIPMatchFullScanAndRevision",
             "testDenseMarkerViewportMatchesReferenceFilter",
             "testTimelineWaveformDiskCacheReopensEvictsAndRecovers",
             "testCompositionPreparationProgressCoalescesWithoutLosingEnds",
             "testSerialPausedRendererRecoversAfterCancelledRequest"):
    assert "func " + test in perf_tests
# Numerical model compares the real pixel edges with viewport-only paint bounds, including
# the pre-existing minimum width for ungrouped and 1pt gap for grouped clips.
slice_cases = 0
for length in (.05, 1, 900, 10620):
    for pps in (15, 60, 240, 1920):
        for viewport in (180, 320, 1200, 2400):
            for grouped in (False, True):
                for center in (0, length / 3, length / 2, length):
                    full = max(1, length * pps - 1) if grouped else max(12, length * pps)
                    origin = viewport / 2 - center * pps
                    x, end = max(-44, origin), min(viewport + 44, origin + full)
                    assert 0 < end - x <= viewport + 88 + 1e-8
                    assert math.isclose(x, origin + (x-origin), abs_tol=1e-8)
                    if x != origin:
                        t = min(length, (x - origin) / pps)
                        assert math.isclose(x, viewport / 2 + (t-center)*pps, abs_tol=1e-7)
                    slice_cases += 1
from bisect import bisect_left, bisect_right
keys = [i / 60 for i in range(24000)]
marker_cases = 0
for i in range(-20, 8000, 13):
    a = i * .05
    for length in (0, .01, .33, 5):
        b = a + length
        expected = [key for key in keys if a-1e-6 <= key <= b+1e-6]
        actual = keys[bisect_left(keys, a-1e-6):bisect_right(keys, b+1e-6)]
        assert actual == expected
        marker_cases += 1
print(f"QA-35 static long-layer/decoder/waveform/cadence checks, {slice_cases} slice and {marker_cases} marker range models passed; actual Apple SDK and device measurements remain required.")
