import SwiftUI
import UIKit
import AVKit
import PhotosUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import Speech
import Translation
import AudioToolbox
import Vision

// 편집 상태는 EditorView가 단일 소유하며 기능별 메서드만 분리합니다.
extension EditorView {
    @discardableResult
    func pausePlayback(keepAdvancedVisualRequest: Bool = false) -> Double? {
        #if targetEnvironment(macCatalyst)
        macReversePlayback = false
        #endif
        let hadIntent = wantsPlayback
        let wasPlaying = hadIntent || player.timeControlStatus != .paused
        let wasSeeking = isSeeking
        // 먼저 재생 의도와 지연된 seek의 자동 재생을 철회합니다. 새 합성이나 디코딩을 기다리지 않습니다.
        if wasPlaying {
            let started = ProcessInfo.processInfo.systemUptime
            interactionMetrics.beginPause(at: started, observesState: hadIntent)
            wantsPlayback = false
            playAfterPreviewSeek = false
            let pauseStarted = ProcessInfo.processInfo.systemUptime
            player.pause()
            interactionMetrics.pauseCall.record(seconds: ProcessInfo.processInfo.systemUptime - pauseStarted)
        } else {
            playAfterPreviewSeek = false
        }
        let stoppedAt = wasPlaying && !wasSeeking ? player.currentTime().seconds : nil
        if !keepAdvancedVisualRequest { advancedVisualPlayAfterBuild = false }
        transitionPlaybackRange = nil
        fadeAuditionRange = nil
        // 재생 전에 보관했던 정지 이미지가 정지 직후 새 이미지가 준비될 때까지
        // 플레이어의 마지막 프레임을 덮어쓰지 않도록 폐기합니다.
        if wasPlaying { cancelPreviewStill(clear:true) }
        return stoppedAt.flatMap { $0.isFinite ? $0 : nil }
    }

    func seek(by delta: Double) { seek(to: playhead + delta, followCursorSelection: true) }

    // 커서는 디코딩 완료를 기다리지 않고 손가락 위치를 즉시 반영합니다.
    func updateSeekPosition(_ value: Double) {
        if previewObjectDraft != nil { cancelDirectPreviewTransform(restoreFrame:false) }
        trimPausedBoundary = nil
        if audioMode && auditionEntry != nil { stopAudioAudition() }
        timelineViewportOffset = 0
        let scope = detailPlaybackRange ?? (0...editorDuration)
        let target = min(scope.upperBound, max(scope.lowerBound, value.isFinite ? value : playhead))
        if detailPlaybackRange != nil, target == scope.upperBound {
            trimPausedBoundary = (logical: target, lower: scope.lowerBound)
        }
        if playhead != target { playhead = target }
        if advancedVisualUsesFastPreview { cancelMotionFastFrame() }
        if motionDraft != nil {
            cancelMotionFastFrame()
            motionSelectedTime = nil; motionPlayAfterBuild = false
            motionDragOrigin = nil; motionPinchBase = nil; motionSnap = .init()
        }
    }

    // 일반 메인 영상만 추종하고 명시적 상세 편집 대상은 보호합니다.
    var allowsCursorMainSelection: Bool {
        guard selectedTrack == nil,
              overlaySelection == nil, pipSelection == nil, activeTool == .trim,
              mainClipTool == nil || mainClipTool == .actions || mainClipTool == .more,
              !compoundSelecting, compoundInternalGroup == nil,
              !textMode, !stickerMode, !canvasMode, !audioMode,
              (!usesDedicatedTrackWorkspace || (mainClipTool == .more && dedicatedWorkspaceIsMenu)),
              !showLayerManagementPanel, contextualOption == nil, contextualMoreTrack == nil,
              motionDraft == nil, advancedVisualDraft == nil, effectDraft == nil, colorDraft == nil,
              transitionDraft == nil, cropEditingClip == nil, canvasDraft == nil,
              mainClipSpeedDraft == nil, mainClipRotationDraft == nil, compoundAdjustment == nil,
              previewObjectDraft == nil, !previewObjectMoveActive, !previewObjectTransformActive,
              !importing, !audioBusy, !generatingCaptions, advancedProcessing == nil,
              recorder == nil, !preparingRecording, !showExport, !showFullPreview,
              p1Options == nil, p1PendingAction == nil, mosaicWorkspace == nil,
              smartEditRequest == nil, smartEditPlan == nil, !showPhotoDuration,
              !confirmStyledUngroup, !trackingOverlay,
              !showEditorPreferences, scenePhase == .active,
              timelineHeldClip == nil, timelinePanTrim == nil, trackDrag == nil,
              trackRowDrag == nil, trimDragClipID == nil, clipDragID == nil else { return false }
        return true
    }

    // 재생 위치가 반영되는 tick에서도 ID가 바뀔 때만 선택을 갱신합니다.
    func followCursorMainSelection() {
        guard cursorClipAutoSelection, allowsCursorMainSelection,
              let next = editorProject.mainClipIndex.cursorSelectionID(at: playhead, preserving: selectedClipID),
              next != selectedClipID else { return }
        // 새 영상에 이전 영상의 도구 행 위치를 이어받지 않습니다.
        browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: next))
        if let group = project.clips.first(where: { $0.id == next })?.compoundGroupID {
            browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: group))
        }
        if !isTutorialPractice { tutorialTip = nil }
        cursorAutoSelectedClipID = next
        selectedClipID = next
    }

    // 이전 행의 clip 캡처 대신 실제 정지 위치와 최신 선택을 사용합니다.
    // 수동 선택은 유지하되 대상 밖의 미리보기는 선택 범위로 이동합니다.
    @discardableResult
    func prepareMainClipToolTarget() -> EditClip? {
        guard allowsCursorMainSelection || (compoundInternalGroup != nil && selectedTrack == nil &&
            (mainClipTool == .actions || mainClipTool == .more) && motionDraft == nil) else { return selectedClip }
        if wantsPlayback || player.timeControlStatus != .paused { togglePlayback() }
        guard let clip = selectedClip else { return nil }
        let members = selectedCompoundScope?.members ?? [clip]
        guard let first = members.first else { return nil }
        let start = clipStart(first)
        let end = start + members.reduce(0.0) { $0 + $1.duration }
        if playhead < start || (playhead >= end && !(playhead == editorDuration && end >= editorDuration)) {
            seek(to: start + min(0.03, max(0, end - start) / 2), immediateStill: true)
        }
        return clip
    }

    func seek(to value: Double, immediateStill: Bool = false, followCursorSelection: Bool = false) {
        guard !trackingOverlay else { return }
        if scrubStart != nil { stopTimelineScrub() }
        pausePlayback()
        updateSeekPosition(value)
        if followCursorSelection { followCursorMainSelection() }
        guard !previewLoading, previewError == nil else { return }
        seekPreview(immediateStill: immediateStill)
    }

    var selectedTimelineKeyframeTimes: [Double] {
        if let draft = motionDraft { return motionDetailTimelineKeyTimes(draft) }
        return timelineSnapKeyLists(includeOtherTracks: false).preferred
    }

    // 전체 타임라인은 펼쳐진 행의 저장 키를 사용합니다. PIP 렌더링 메타데이터를 기다리지 않습니다.
    // 후보는 제스처 시작 때 한 번 수집하고 매 이동에서는 이진 검색만 수행합니다.
    func timelineSnapKeyLists(includeOtherTracks: Bool) -> (preferred: [Double], others: [Double]) {
        var preferred: [Double] = [], others: [Double] = []
        let segments = timelineMainSegments
        let projectDuration = timelineReadCache.duration
        if includeOtherTracks && detailPlaybackRange == nil {
            preferred += segments.filter { compoundInternalGroup == nil || $0.clip.compoundGroupID == compoundInternalGroup }.flatMap { [$0.start, $0.start + $0.clip.duration] }
        }
        let candidateSegments = includeOtherTracks ? segments :
            (selectedTrack == nil ? segments.first(where: { $0.clip.id == selectedClipID }).map { [$0] } ?? [] : [])
        var seenGroups = Set<UUID>()
        for segment in candidateSegments {
            if let workspace = compoundInternalGroup, segment.clip.compoundGroupID != workspace { continue }
            if let group = segment.clip.compoundGroupID, compoundInternalGroup == nil {
                guard seenGroups.insert(group).inserted, let draft = makeMotionDraft(.main(segment.clip.id)) else { continue }
                let active = motionDraft?.compoundGroup == group ? motionDraft ?? draft : draft
                let keys = active.times.map { active.globalTime($0) }
                if selectedCompoundGroup == group { preferred += keys } else { others += keys }
                continue
            }
            let selected = selectedTrack == nil && selectedClipID == segment.clip.id
            guard selected || includeOtherTracks else { continue }
            let times = motionDraft?.target == .main(segment.clip.id) ?
                (motionDraft.map { draft in draft.times.map { draft.globalTime($0) } } ?? []) :
                TimelineVisualKeyTimes.main(segment.clip, start: segment.start)
            if selected { preferred += times } else { others += times }
        }
        let rows = includeOtherTracks ? visibleStudioLanes.flatMap(\.clips) :
            (selectedTrack.flatMap { timelineReadCache.rowByID[$0] }.map { [$0] } ?? [])
        // 전체 탐색에서만 사전을 만들어 다수의 레이어를 선형 시간에 수집합니다.
        let overlays = includeOtherTracks ?
            Dictionary(project.canvasOverlays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) : [:]
        let layers = includeOtherTracks ?
            Dictionary((project.videoLayers ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) : [:]
        for row in rows {
            let selected = selectedTrack == row.id
            let times: [Double]
            if let draft = activeMotionDraft(for: row) {
                times = draft.times.map { draft.globalTime($0) }
            } else {
                switch row.id {
                case .overlay(let id):
                    if let item = overlays[id] ?? project.canvasOverlays.first(where: { $0.id == id }) {
                        times = TimelineVisualKeyTimes.overlay(overlayForTimelinePreview(item), projectDuration: projectDuration)
                    } else { times = [] }
                case .pip(let id):
                    if let layer = layers[id] ?? project.videoLayers?.first(where: { $0.id == id }) {
                        times = TimelineVisualKeyTimes.pip(layer, projectDuration: projectDuration)
                    } else { times = [] }
                case .cue:
                    if let media = timelineAudioMedia(row, display: displayRange(row)), let cue = media.cue {
                        let displayCue = audioTimelineTool == .keyframe && audioKeyframeDraft?.id == cue.id ?
                            (audioKeyframeDraft ?? cue) : cue
                        if includeOtherTracks {
                            // 표식과 동일한 변환 및 경계 허용 오차를 사용합니다.
                            times = TimelineAudioAnnotations(cue: displayCue, range: media.range).keyframes.map {
                                media.range.time(at: $0.fraction)
                            }
                        } else if let range = audioRange(cue) {
                            times = range.keyframeTimes(for: displayCue)
                        } else { times = [] }
                    } else { times = [] }
                case .music: times = []
                }
            }
            if selected { preferred += times } else { others += times }
            if includeOtherTracks && detailPlaybackRange == nil { others += [row.start, row.end] }
        }
        let scope = detailPlaybackRange ?? (0...projectDuration)
        return (preferred.filter { scope.contains($0) }, others.filter { scope.contains($0) })
    }

    func makeTimelineKeyframeSnap(includeOtherTracks: Bool, width: CGFloat? = nil) -> TimelineKeyframeSnap {
        guard keyframeSnapEnabled else { return TimelineKeyframeSnap() }
        if !includeOtherTracks {
            return TimelineKeyframeSnap.editor(keys: selectedTimelineKeyframeTimes, strength: keyframeSnapStrength)
        }
        let lists = timelineSnapKeyLists(includeOtherTracks: true)
        return TimelineKeyframeSnap.editor(keys: lists.others, preferredKeys: lists.preferred,
                                           viewportWidth: Double(width ?? timelineViewportFrame.width),
                                           strength: keyframeSnapStrength)
    }

    // 드래그 중의 배율을 고정하고 실제 손가락 이동 좌표를 속도 판정에 전달합니다.
    func snappedTimelineDrag(start: Double, translation: CGFloat, pps: CGFloat, velocity: CGFloat? = nil,
                             sampleTime: Double, isEnding: Bool = false) -> Double {
        let scale = timelineScrubPPS ?? pps
        guard scale.isFinite, scale > 0 else { return playhead }
        let raw = start - Double(translation / scale)
        let previous = timelineKeyframeSnap.latched
        var snap = timelineKeyframeSnap
        let result = snap.resolve(raw, pixelsPerSecond: Double(scale), enabled: timelineSnapIsEnabled,
                                  velocity: velocity.map { Double($0) }, sampleTime: sampleTime,
                                  samplePosition: Double(translation), isEnding: isEnding)
        timelineKeyframeSnap = snap
        if snap.latched != nil, snap.latched != previous { UISelectionFeedbackGenerator().selectionChanged() }
        return result
    }

    func beginTimelineScrub(width: CGFloat? = nil, pps: CGFloat? = nil, includeOtherTracks: Bool = false) {
        if !isTutorialPractice { tutorialTip = nil }
        timelineKeyframeSnap = makeTimelineKeyframeSnap(includeOtherTracks: includeOtherTracks, width: width)
        timelineScrubPPS = pps
        timelineScrubInitialCenter = nil
        if let width, let pps {
            let center = timelineRenderCenter(width: width, pps: pps)
            if TimelineZoomLayout.fits(duration: timelineScopeDuration, width: width, zoom: pps / 60) {
                scrubStart = playhead
                timelineScrubInitialCenter = center
                timelineViewportOffset = center - playhead
                timelineOverviewPinned = false
            } else {
                scrubStart = center
            }
        } else {
            scrubStart = TimelineZoomLayout.fits(duration: timelineScopeDuration, width: timelineViewportFrame.width, zoom: timelineZoom) ? playhead : timelineCenterTime
        }
        pausePlayback()
        cancelMotionFastFrame()
        cancelPreviewStill(clear: false)
        // 앞서 진행하던 정밀 seek와 콜백이 드래그 중 커서를 덮어쓰지 않게 합니다.
        seekGeneration = UUID()
        pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false; previewSeekInFlight = nil
        player.currentItem?.cancelPendingSeeks()
        resetScrubFrameRequests()
    }

    func resetScrubFrameRequests() {
        let previous = scrubFrameState.generation
        let usedDecoder = scrubFrameState.usedDecoder
        scrubFrameState.generation = UUID()
        scrubFrameState.task?.cancel(); scrubFrameState.task = nil
        scrubFrameState.queue = PreviewScrubQueue()
        scrubFrameState.usedDecoder = false
        if usedDecoder {
            Task { await EditorPausedFrameRenderer.shared.endScrubSession(previous) }
        }
    }

    func stopTimelineScrub() {
        resetScrubFrameRequests()
        timelineKeyframeSnap = TimelineKeyframeSnap()
        timelineScrubPPS = nil
        timelineScrubInitialCenter = nil
        scrubStart = nil
    }

    func updateTimelineContentScrub(_ target: Double, translation: CGFloat, pps: CGFloat) {
        updateSeekPosition(target)
        followCursorMainSelection()
        if let initialCenter = timelineScrubInitialCenter, let start = scrubStart {
            let center = TimelineZoomLayout.fittedDragCenter(initialCenter: initialCenter - timelineScopeStart, initialPlayhead: start - timelineScopeStart,
                target: playhead - timelineScopeStart, translation: translation, pps: timelineScrubPPS ?? pps, duration: timelineScopeDuration)
            timelineViewportOffset = center + timelineScopeStart - playhead
        }
    }

    func finishTimelineScrub(at target: Double) {
        let fittedOffset = timelineScrubInitialCenter != nil ? timelineViewportOffset : nil
        stopTimelineScrub()
        // 손을 뗄 때는 원래의 정밀 seek/합성 렌더러로 최종 프레임을 요청합니다.
        seek(to: target, immediateStill: true, followCursorSelection: true)
        advanceTutorialAfterScrub(target)
        if let fittedOffset { timelineViewportOffset = fittedOffset }
    }

    func requestScrubPreview() {
        guard scrubStart != nil, !wantsPlayback, !previewLoading, previewError == nil,
              let item = player.currentItem, let composition = item.videoComposition else { return }
        scrubFrameState.queue.request(playhead)
        guard scrubFrameState.queue.pending != nil, scrubFrameState.task == nil else { return }
        let token = scrubFrameState.generation
        scrubFrameState.task = Task { @MainActor in
            defer {
                if scrubFrameState.generation == token {
                    scrubFrameState.task = nil
                }
            }
            // 매 이벤트마다 취소하지 않습니다. 현재 작업을 완료하고 최신 대기 위치로 이동합니다.
            while !Task.isCancelled, scrubFrameState.generation == token, scrubStart != nil,
                  player.currentItem === item, !wantsPlayback, !previewLoading {
                guard let logical = scrubFrameState.queue.takeNext() else { return }
                let time = motionDecodeTime(logical, item: item)
                let canvasOverrides = motionCanvasOverrides, pipOverrides = motionPIPOverrides
                let motionTime = (motionDraft != nil || advancedVisualUsesFastPreview) ? logical : nil
                do {
                    scrubFrameState.usedDecoder = true
                    let started = ProcessInfo.processInfo.systemUptime
                    let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                        videoComposition: composition, time: time, canvasOverrides: canvasOverrides,
                        pipOverrides: pipOverrides, motionPreviewTime: motionTime, quality: .scrub, scrubSession: token)
                    guard !Task.isCancelled, scrubFrameState.generation == token, scrubStart != nil,
                          player.currentItem === item, !wantsPlayback, !previewLoading else { return }
                    // 이동 중에 완료된 프레임도 즉시 표시합니다. 최신 요청과 일치할 때까지 기다리면
                    // 계속 움직이는 동안 미리보기가 멈추므로 직전에 완성된 화면을 유지합니다.
                    interactionMetrics.scrub.record(seconds: ProcessInfo.processInfo.systemUptime - started)
                    previewStillImage = UIImage(cgImage: frame)
                    previewStillTime = logical
                    previewStillError = nil
                    scrubFrameState.queue.finish(rendered: true)
                } catch {
                    guard !Task.isCancelled, scrubFrameState.generation == token, scrubStart != nil,
                          player.currentItem === item else { return }
                    // 일시적인 빠른 프레임 디코드 실패는 기존 정상 화면을 유지합니다.
                    // 최종 정밀 탐색 실패만 원래 오류·재시도 UI로 전달합니다.
                    scrubFrameState.queue.finish(rendered: false)
                }
            }
        }
    }

    func seekPreview(playAfter: Bool = false, immediateStill: Bool = false) {
        if playAfter { playbackPreviewClock.time = playhead }
        if scrubStart != nil {
            if playAfter { stopTimelineScrub() }
            else { requestScrubPreview(); return }
        }
        guard player.currentItem != nil else {
            pendingPreviewSeek = nil; isSeeking = false; previewSeekInFlight = nil; playAfterPreviewSeek = false
            return
        }
        if playAfter { cancelPreviewStill(clear: false) }
        else if let item = player.currentItem {
            // 합성 정지 프레임은 seek 완료 콜백보다 먼저 독립적으로 요청합니다.
            schedulePreviewStill(item: item, logicalTime: playhead, immediate: immediateStill)
        }
        // 동일한 정밀 seek가 이미 진행 중이면 같은 위치를 다시 디코딩하지 않습니다.
        if isSeeking, let inFlight = previewSeekInFlight,
           let item = player.currentItem, abs(inFlight - previewDecodeTime(playhead, item: item)) < 0.000001 {
            pendingPreviewSeek = nil
            playAfterPreviewSeek = playAfter
            return
        }
        pendingPreviewSeek = playhead
        playAfterPreviewSeek = playAfter
        if !isSeeking { performPendingPreviewSeek() }
    }

    // 정밀 탐색 요청도 한 번에 하나씩 처리합니다. 스크럽은 별도 디코더를 사용합니다.
    func performPendingPreviewSeek() {
        guard let target = pendingPreviewSeek, let item = player.currentItem else {
            pendingPreviewSeek = nil; isSeeking = false; previewSeekInFlight = nil; return
        }
        pendingPreviewSeek = nil
        let token = UUID()
        seekGeneration = token
        isSeeking = true
        let decodeTime = previewDecodeTime(target, item: item)
        previewSeekInFlight = decodeTime
        let started = ProcessInfo.processInfo.systemUptime
        player.seek(to: CMTime(seconds: decodeTime, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                guard seekGeneration == token, item === player.currentItem else { return }
                if finished { interactionMetrics.seek.record(seconds: ProcessInfo.processInfo.systemUptime - started) }
                if pendingPreviewSeek != nil {
                    performPendingPreviewSeek()
                    return
                }
                isSeeking = false; previewSeekInFlight = nil
                if playAfterPreviewSeek && wantsPlayback {
                    if finished {
                        cancelPreviewStill(clear:true)
                        player.play()
                    } else { pausePlayback() }
                } else if !wantsPlayback {
                    // 이미 직접 렌더를 요청했습니다. 동일한 시점의 중복 디코딩은 피합니다.
                    schedulePreviewStill(item: item, logicalTime: target)
                }
                if item.status == .failed {
                    previewError = item.error.map { compositionErrorDetails($0) } ?? AppString.couldNotPrepareVideoPlayback.rawValue
                }
                playAfterPreviewSeek = false
            }
        }
    }

    var continuousVideoAnimationPreview: Bool {
        advancedVisualDraft != nil && advancedVisualTab == .animation
    }

    // 영상 애니메이션만 프리셋별 시작점부터 프로젝트 끝까지 이어서 재생합니다.
    // 나머지 상세 도구의 선택 구간 및 페이드 미리 듣기 제한은 유지합니다.
    var detailPlaybackRange: ClosedRange<Double>? {
        if let range = fadeAuditionRange { return range }
        if wantsPlayback || motionPlayAfterBuild, let range = panZoomPreviewRange { return range }
        if let draft = compoundAdjustment, let first = draft.original.first {
            let start = clipStart(first)
            return start...(start + draft.original.reduce(0.0) { $0+$1.duration })
        }
        if let draft = advancedVisualDraft {
            if advancedVisualTab == .animation {
                return draft.animationPreviewRange(in: editorProject.mainClipIndex)
            }
            let start = min(editorDuration, max(0, draft.layer?.start ?? clipStart(draft.original)))
            let duration = min(max(0, editorDuration-start), max(0, draft.clip.duration))
            return start...(start + duration)
        }
        if let draft = effectDraft {
            let start = clipStart(draft.original)
            return start...min(editorDuration, start + draft.duration)
        }
        if let draft = colorDraft {
            let start = clipStart(draft.original)
            return start...min(editorDuration, start + draft.original.duration)
        }
        if audioTimelineTool == .fade, let cue = selectedAudioCue, let range = audioRange(cue),
           range.end > range.start { return range.start...range.end }
        if animationDraftPreview, let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
            return item.interval(duration: editorDuration)
        }
        if let draft = motionDraft, draft.compoundGroup != nil { return draft.timelineRange }
        if let draft = motionDraft, case .overlay = draft.target { return draft.timelineRange }
        return compoundWorkspaceRange
    }

    func togglePlayback() {
        guard !trackingOverlay, !textDictation.isBusy, !audioSpeechDictation.isBusy, previewObjectDraft == nil else { return }
        trimPausedBoundary = nil
        if motionDraft != nil { toggleMotionPlayback(); return }
        if transitionDraft != nil { playTransitionPreview(); return }
        if wantsPlayback || player.timeControlStatus != .paused {
            let wasSeeking = isSeeking
            let range = detailPlaybackRange ?? (0...editorDuration)
            let stoppedAt = pausePlayback()
            if !wasSeeking, let stoppedAt {
                playhead = min(range.upperBound, max(range.lowerBound, stoppedAt))
                // 정상적인 정지는 AVPlayerLayer의 마지막 실제 화면을 그대로 유지합니다.
                // 다른 디코더로 다시 그리면 키/전환/반올림 시 이전 프레임이 잠깐 노출될 수 있습니다.
            } else {
                seekGeneration = UUID()
                pendingPreviewSeek = nil; isSeeking = false; previewSeekInFlight = nil; playAfterPreviewSeek = false
                player.currentItem?.cancelPendingSeeks()
                seekPreview(immediateStill: true)
            }
            followCursorMainSelection()
            checkpointEditorCursor(force: true)
        } else {
            guard player.currentItem != nil, !previewLoading, previewError == nil, recorder == nil, !preparingRecording,
                  !audioMode || !audioBusy else { return }
            stopAudioAudition()
            do { try configurePlaybackAudio() }
            catch { importError = AppString.couldNotStartAudioPlaybackValue.format( String(describing: error.localizedDescription)); return }
            timelineViewportOffset = 0
            if let range = detailPlaybackRange {
                if (advancedVisualDraft != nil && advancedVisualTab == .animation) ||
                    !range.contains(playhead) || playhead >= range.upperBound - 0.02 { playhead = range.lowerBound }
            } else if playhead >= editorDuration - 0.02 { playhead = 0 }
            if canvasDraft != nil, canvasBuiltRevision != canvasRevision {
                // Never play the previous canvas composition after a slider change.
                canvasPlayAfterBuild = true
                refreshPreview()
                return
            }
            if advancedVisualDraft != nil {
                advancedVisualRefresh?.cancel(); advancedVisualRefresh = nil
                if advancedVisualBuiltDraft == advancedVisualDraft {
                    startPreparedPlayback()
                } else {
                    advancedVisualPlayAfterBuild = true
                    refreshPreview()
                }
                return
            }
            startPreparedPlayback()
        }
    }

    // 현재 위치의 플레이어 준비 상태를 재사용합니다. 진행 중 정밀 탐색은
    // 중복 제출하지 않고 완료 콜백에서 재생하도록 전환합니다.
    func startPreparedPlayback() {
        guard !textDictation.isBusy, !audioSpeechDictation.isBusy, !audioSpeechAudition.playing else { return }
        guard let item = player.currentItem, item.status == .readyToPlay else { return }
        playbackPreviewClock.time = playhead
        wantsPlayback = true
        let target = previewDecodeTime(playhead, item: item)
        let current = player.currentTime().seconds
        let frame = item.videoComposition?.frameDuration.seconds ?? 1.0 / 30.0
        if !isSeeking, pendingPreviewSeek == nil, current.isFinite,
           abs(current - target) < max(0.001, frame / 2) {
            cancelPreviewStill(clear: true)
            player.play()
        } else {
            seekPreview(playAfter: true)
        }
    }

    // 프로젝트 끝은 유효한 프레임의 뒤쪽 경계입니다. 커서 표시는 그대로 두고 실제 디코드만 마지막 프레임으로 맞춥니다.
    func previewDecodeTime(_ time: Double, item: AVPlayerItem) -> Double {
        let mediaDuration = item.duration.seconds
        let duration = mediaDuration.isFinite && mediaDuration > 0 ? min(mediaDuration, editorDuration) : editorDuration
        let frame = item.videoComposition?.frameDuration.seconds ?? 1.0 / 30.0
        if !wantsPlayback, let edge = trimPausedBoundary, abs(time - edge.logical) < 0.000001 {
            let safeFrame = frame.isFinite && frame > 0 ? frame : 1.0 / 30.0
            return PreviewFrameTime.decodable(max(edge.lower, edge.logical - safeFrame), duration: duration, frameDuration: safeFrame)
        }
        let target = editorProject.mainClipIndex.decodeBoundary(time, frameDuration: frame)
        return PreviewFrameTime.decodable(target, duration: duration, frameDuration: frame)
    }

    func cancelPreviewStill(clear: Bool) {
        previewStillGeneration = UUID()
        previewStillTask?.cancel()
        previewStillTask = nil
        previewStillItem = nil
        previewStillRequestedTime = nil
        previewStillError = nil
        if clear { previewStillImage = nil; previewStillTime = nil }
    }

    func wantsPhotoDetailPreview(item: AVPlayerItem, logicalTime: Double) -> Bool {
        allowsPhotoDetailPreview && item.videoComposition?.customVideoCompositorClass != nil &&
        editorProject.mainClipIndex.clip(at: logicalTime)?.isStillImage == true &&
        previewObjectDraft == nil && trimDragClipID == nil && pipTrimID == nil
    }

    func schedulePreviewStill(item: AVPlayerItem, logicalTime: Double, immediate: Bool = false, detailOnly: Bool = false) {
        guard scrubStart == nil, !wantsPlayback, motionFastTask == nil,
              let videoComposition = item.videoComposition else { return }
        let upgradePhoto = wantsPhotoDetailPreview(item: item, logicalTime: logicalTime)
        guard !detailOnly || upgradePhoto else { return }
        if previewStillItem === item, let requested = previewStillRequestedTime,
           abs(requested - logicalTime) < 0.0001,
           previewStillTask != nil || (previewStillSuccessfulGeneration == previewStillGeneration && previewStillTime == logicalTime && previewStillImage != nil) {
            return
        }
        cancelPreviewStill(clear: false)
        let token = previewStillGeneration
        let target = motionDecodeTime(logicalTime,item:item)
        let canvasOverrides = canvasDraft.map { draft in
            Dictionary(uniqueKeysWithValues: draft.applying(to: project.clips).filter { draft.affects($0) }.map { ($0.id, $0) })
        } ?? motionCanvasOverrides
        let pipOverrides = motionPIPOverrides
        let canvasStillRevision = canvasDraft != nil ? canvasRevision : nil
        let motionPreviewTime = (canvasDraft != nil || motionDraft != nil || advancedVisualUsesFastPreview) ? logicalTime : nil
        previewStillItem = item
        previewStillRequestedTime = logicalTime
        previewStillTask = Task { @MainActor in
            defer { if previewStillGeneration == token { previewStillTask = nil } }
            if !immediate && !detailOnly { try? await Task.sleep(for: .milliseconds(60)) }
            guard !Task.isCancelled, previewStillGeneration == token,
                  player.currentItem === item, !wantsPlayback else { return }
            if !detailOnly {
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                    videoComposition: videoComposition, time: target, canvasOverrides:canvasOverrides,pipOverrides:pipOverrides,
                    motionPreviewTime:motionPreviewTime)
                guard !Task.isCancelled, previewStillGeneration == token, player.currentItem === item,
                      !wantsPlayback, abs(playhead - logicalTime) < 0.025 else { return }
                let image = UIImage(cgImage: frame)
                if let canvasStillRevision, canvasStillRevision != canvasRevision {
                    requestCanvasFastFrame()
                    return
                }
                previewStillImage = image
                previewStillTime = logicalTime
                if let canvasStillRevision { canvasRenderedRevision = canvasStillRevision }
                previewStillSuccessfulGeneration = token
                previewStillError = nil
            } catch {
                guard !Task.isCancelled, previewStillGeneration == token, player.currentItem === item else { return }
                // 기존 정상 프레임은 지우지 않습니다. 실패를 검정 화면으로 숨기지 않고 재시도를 제공합니다.
                previewStillError = AppString.stillPreviewFailedValue.format( error.localizedDescription)
                return
            }
            }
            // Do not delay the first frame or change the AVPlayer's 720p composition.
            // A new gesture/seek cancels this task through cancelPreviewStill.
            guard upgradePhoto else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, previewStillGeneration == token, player.currentItem === item,
                  !wantsPlayback, scrubStart == nil, motionFastTask == nil,
                  abs(playhead - logicalTime) < 0.025,
                  wantsPhotoDetailPreview(item: item, logicalTime: logicalTime) else { return }
            // Best effort: keep the last valid interactive frame if detail decoding fails.
            guard let detail = try? await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                videoComposition: videoComposition, time: target, canvasOverrides: canvasOverrides,
                pipOverrides: pipOverrides, motionPreviewTime: motionPreviewTime, quality: .photoDetail),
                !Task.isCancelled, previewStillGeneration == token, player.currentItem === item,
                !wantsPlayback, scrubStart == nil, motionFastTask == nil,
                abs(playhead - logicalTime) < 0.025,
                wantsPhotoDetailPreview(item: item, logicalTime: logicalTime),
                canvasStillRevision == nil || canvasStillRevision == canvasRevision else { return }
            previewStillImage = UIImage(cgImage: detail)
            previewStillTime = logicalTime
            previewStillSuccessfulGeneration = token
            previewStillError = nil
        }
    }

    func awaitPreviewItemReady(_ item: AVPlayerItem) async throws {
        // replaceCurrentItem 직후 status가 unknown이면 정확한 seek가 취소되거나 프레임이 비어 있을 수 있습니다.
        for _ in 0..<160 {
            try Task.checkCancellation()
            if item.status == .readyToPlay { return }
            if item.status == .failed {
                if let error = item.error { throw error }
                throw PreviewPreparationError.itemFailed
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw PreviewPreparationError.timedOut
    }

    func preparePreviewProxies() {
        guard advancedTask == nil, previewProxiesEnabled, !showExport else { return }
        pausePlayback()
        previewTask?.cancel()
        cancelPreviewStill(clear: true)
        player.replaceCurrentItem(with: nil)
        var candidates: [(URL, Double)] = []
        var cursor = 0.0
        for clip in project.clips {
            let end = cursor + clip.duration
            candidates.append((library.mediaURL(for: clip, projectID: project.id), max(0, max(cursor - playhead, playhead - end))))
            cursor = end
        }
        for layer in project.videoLayers ?? [] {
            let end = layer.start + layer.clip.duration
            candidates.append((library.mediaURL(for: layer.clip, projectID: project.id), max(0, max(layer.start - playhead, playhead - end))))
        }
        let urls = ProxyPreparationOrder.prioritized(candidates)
        advancedProcessing = AppString.proxyPreview.localized
        advancedProgress = 0
        advancedTask = Task { @MainActor in
            var prepared = Set<URL>()
            defer { advancedTask = nil; advancedProcessing = nil; advancedProgress = nil }
            for (index, url) in urls.enumerated() {
                if Task.isCancelled { break }
                if (try? await PreviewProxyCache.prepare(url, preserving: prepared)) == true { prepared.insert(url) }
                advancedProgress = Double(index + 1) / Double(max(1, urls.count))
            }
            // 취소해도 사용 가능한 원본/완성 프록시로 재생할 수 있습니다.
            if !Task.isCancelled {
                showEditorSnackbar(AppString.valueValueProxiesReadyOriginalsUsedForTheRest.format( prepared.count, urls.count), icon: "film")
            }
            refreshPreview()
        }
    }

    // 내보내기 중 미리보기 인코더/디코더와 4K 합성이 경쟁하지 않도록 자원을 해제합니다.
    func suspendPreviewForExport() {
        pausePlayback()
        resetScrubFrameRequests()
        previewTask?.cancel(); previewTask = nil
        cancelMotionFastFrame()
        cancelMotionWarmup()
        cancelPreviewStill(clear: true)
        seekGeneration = UUID()
        pendingPreviewSeek = nil; isSeeking = false; previewSeekInFlight = nil; playAfterPreviewSeek = false
        player.currentItem?.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
        previewLoading = false
        motionBuiltDraft = nil
        advancedVisualBuiltDraft = nil
        TimelineThumbnailCache.clearMemory()
        TimelineWaveformCache.values.removeAllObjects()
        OverlayArtwork.clearLayoutCache()
        GIFPreviewSource.clearMemory()
        LazyGIFArtwork.clearMemory()
        FrameRasterStore.clearMemory()
        FrameRenderPipeline.clearCaches()
        Task { await EditorPausedFrameRenderer.shared.releaseCaches() }
    }

    func refreshPreview() {
        guard !showExport else { return }
        let warmup = takeMotionWarmup()
        if previewObjectDraft != nil { cancelDirectPreviewTransform(restoreFrame:false) }
        // 새 AVPlayerItem에 이전 합성 결과가 덮이지 않도록 세대를 폐기합니다.
        resetScrubFrameRequests()
        cancelMotionFastFrame()
        if colorDraft != nil { cancelColorFastPreview() }
        if canvasDraft != nil { cancelCanvasPreviewTasks() }
        previewTask?.cancel()
        cancelPreviewStill(clear: false)
        pausePlayback(keepAdvancedVisualRequest: true)
        advancedVisualBuiltDraft = nil
        seekGeneration = UUID()
        pendingPreviewSeek = nil
        playAfterPreviewSeek = false
        isSeeking = false; previewSeekInFlight = nil
        player.currentItem?.cancelPendingSeeks()
        playhead = min(playhead, editorDuration)
        if selectedClip == nil && selectedTrack == nil {
            selectedClipID = editorProject.mainClipIndex.clip(at: playhead)?.id ?? project.clips.last?.id
        }
        previewError = nil
        guard !project.clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            cancelPreviewStill(clear: true)
            previewCanvas = .zero
            previewLoading = false
            return
        }
        previewLoading = true
        let buildingCanvasRevision = canvasDraft == nil ? nil : canvasRevision
        let soloID = audioTimelineTool == .fade ? audioSoloPreviewCueID : nil
        var snapshot = project
        if let draft = compoundAdjustment, !draft.isSpeed {
            _ = snapshot.setCompoundGain(draft.group, gain: draft.value)
        }
        if compoundInternalGroup != nil {
            snapshot.overlays = []; snapshot.videoLayers = []; snapshot.cues = []
            snapshot.titleOverlay = nil; snapshot.sparkleOverlay = nil; snapshot.musicFile = nil
        }
        // 편집 경계는 유지하되 연속된 원본 구간은 디코더에서 하나로 읽습니다.
        if let draft = effectDraft { snapshot.clips = draft.applying(to: snapshot.clips) }
        if let draft = colorDraft {
            snapshot.clips = draft.applying(to: snapshot.clips)
        }
        if let draft = canvasDraft {
            snapshot.clips = draft.applying(to: snapshot.clips)
            snapshot.canvas = draft.ratio
        }
        if let draft = transitionDraft { snapshot.clips = draft.applying(to: snapshot.clips) }
        if let draft = motionDraft { snapshot = draft.applying(to:snapshot) }
        if audioTimelineTool == .keyframe, let draft = audioKeyframeDraft, draft.id == selectedAudioCue?.id {
            snapshot.storeAudioCueSettings(draft)
        }
        if let draft = advancedVisualDraft { snapshot = draft.applying(to:snapshot) }
        if let group = compoundInternalGroup {
            for index in snapshot.clips.indices {
                if snapshot.clips[index].compoundGroupID == group {
                    snapshot.clips[index].compoundAppearance = nil
                    snapshot.clips[index].compoundAudioGain = nil
                    snapshot.clips[index].compoundAudioMuted = nil
                }
                if index + 1 < snapshot.clips.count,
                   (snapshot.clips[index].compoundGroupID == group) != (snapshot.clips[index + 1].compoundGroupID == group) {
                    snapshot.clips[index].transitionOut = nil; snapshot.clips[index].transitionTarget = nil
                    snapshot.clips[index].transitionDuration = nil; snapshot.clips[index].transitionBefore = nil; snapshot.clips[index].transitionAfter = nil
                }
            }
        }
        if mainClipTool == .rotation, selectedTrack == nil, let draft = mainClipRotationDraft {
            snapshot.clips = draft.applying(to: snapshot.clips)
        }
        let buildingMotionDraft = motionDraft
        let buildingAdvancedVisualDraft = advancedVisualDraft
        let directEditing = colorDraft != nil || canvasDraft != nil || transitionDraft != nil || (motionDraft != nil && !isOverlayMotionDraft) || advancedVisualDraft != nil
        if !directEditing { snapshot.clips = PreviewClipOptimizer.coalesced(snapshot.clips) }
        previewTask = Task { @MainActor in
            do {
                let result: CompositionResult
                if let warmup {
                    do {
                        result = try await withTaskCancellationHandler(operation: { try await warmup.value }, onCancel: { warmup.cancel() })
                    } catch {
                        try Task.checkCancellation()
                        result = try await CompositionBuilder.make(project: snapshot, library: library, quality: .p720, forceCustomVideoComposition: true, soloAudioCueID: soloID)
                    }
                } else if previewProxiesEnabled && !directEditing {
                    do {
                        result = try await CompositionBuilder.make(project: snapshot, library: library, quality: .p720, usePreviewProxies: true, soloAudioCueID: soloID)
                    } catch {
                        try Task.checkCancellation()
                        result = try await CompositionBuilder.make(project: snapshot, library: library, quality: .p720, soloAudioCueID: soloID)
                    }
                } else {
                    result = try await CompositionBuilder.make(project: snapshot, library: library, quality: .p720, forceCustomVideoComposition: directEditing, soloAudioCueID: soloID)
                }
                try Task.checkCancellation()
                let item = AVPlayerItem(asset: result.composition)
                previewCanvas = result.videoComposition.renderSize
                if canvasDraft != nil {
                    canvasPreviewRatio = snapshot.canvas
                    canvasBuiltRevision = buildingCanvasRevision
                    canvasRenderedRevision = nil
                }
                // 로컬 파일 미리보기의 디코딩 대기를 짧게 유지합니다.
                item.preferredForwardBufferDuration = 2
                item.audioMix = result.audioMix.inputParameters.isEmpty ? nil : result.audioMix
                item.videoComposition = result.videoComposition
                // 새 합성의 준비 프레임을 먼저 렌더합니다. 기존 플레이어/오버레이를 가리지 않고 교체합니다.
                if player.currentItem != nil, previewStillImage == nil {
                    let logical = playhead
                    let target = previewDecodeTime(logical, item: item)
                    if let frame = try? await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                        videoComposition: result.videoComposition, time: target) {
                        try Task.checkCancellation()
                        if abs(playhead - logical) < 0.025 {
                            previewStillImage = UIImage(cgImage: frame); previewStillTime = logical
                            // 일반 편집의 동일 합성/시각은 교체 직후 정지 요청에서도 준비된 결과를 사용합니다.
                            // 직접 조절 초안은 추가 override가 필요할 수 있어 기존 경로를 유지합니다.
                            if !directEditing && !wantsPhotoDetailPreview(item: item, logicalTime: logical) {
                                previewStillItem = item
                                previewStillRequestedTime = logical
                                previewStillSuccessfulGeneration = previewStillGeneration
                            }
                        }
                    }
                    try Task.checkCancellation()
                }
                player.replaceCurrentItem(with: item)
                player.actionAtItemEnd = .pause
                // player status/seek가 지연되더라도 새 효과의 정지 프레임은 바로 준비합니다.
                if !motionPlayAfterBuild && !advancedVisualPlayAfterBuild && !canvasPlayAfterBuild {
                    schedulePreviewStill(item: item, logicalTime: playhead, immediate: true)
                }
                try await awaitPreviewItemReady(item)
                try Task.checkCancellation()
                guard player.currentItem === item else { return }
                motionBuiltDraft = buildingMotionDraft
                advancedVisualBuiltDraft = buildingAdvancedVisualDraft
                previewLoading = false
                if motionDraft != nil && motionPlayAfterBuild {
                    motionPlayAfterBuild = false
                    wantsPlayback = true
                    seekPreview(playAfter:true)
                } else if advancedVisualDraft != nil && advancedVisualPlayAfterBuild {
                    advancedVisualPlayAfterBuild = false
                    // 최신 초안이 준비됐을 때만 재생합니다. 백그라운드에서는 멈춘 상태로 둡니다.
                    if advancedVisualDraft == buildingAdvancedVisualDraft, scenePhase == .active {
                        do {
                            try configurePlaybackAudio()
                            startPreparedPlayback()
                        } catch {
                            importError = AppString.couldNotStartAudioPlaybackValue.format( String(describing: error.localizedDescription))
                            seekPreview()
                        }
                    } else { seekPreview() }
                } else if advancedVisualUsesFastPreview {
                    // Include input that arrived while the composition was being prepared.
                    cancelPreviewStill(clear: false)
                    seekPreview()
                    updateMotionStill()
                } else if canvasDraft != nil {
                    if canvasPlayAfterBuild && canvasBuiltRevision == canvasRevision {
                        canvasPlayAfterBuild = false; wantsPlayback = true; seekPreview(playAfter: true)
                    } else {
                        seekPreview()
                        requestCanvasFastFrame()
                    }
                    if canvasBuiltRevision != canvasRevision {
                        // Changes during a rebuild must also become the final playback composition.
                        canvasSettleTask?.cancel()
                        canvasSettleTask = Task { @MainActor in
                            do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
                            guard canvasDraft != nil, !previewLoading, canvasBuiltRevision != canvasRevision else { return }
                            canvasSettleTask = nil; refreshPreview()
                        }
                    }
                } else { seekPreview() }
                if playerTimeObserver == nil {
                    playerTimeObserver = player.addPeriodicTimeObserver(
                        forInterval: CMTime(value: 1, timescale: 30), queue: .main
                    ) { time in
                        MainActor.assumeIsolated {
                            guard !previewLoading, !isSeeking, time.seconds.isFinite else {
                                interactionMetrics.resetPlaybackClock()
                                return
                            }
                            #if targetEnvironment(macCatalyst)
                            if macReversePlayback && wantsPlayback &&
                                (time.seconds <= 0.025 || player.timeControlStatus == .paused) {
                                let stoppedAt = pausePlayback() ?? time.seconds
                                playhead = max(0, min(editorDuration, stoppedAt))
                                followCursorMainSelection()
                                checkpointEditorCursor(force: true)
                                return
                            }
                            #endif
                            if wantsPlayback && player.timeControlStatus == .playing {
                                let next = min(editorDuration, max(0, time.seconds))
                                if playbackPreviewClock.time != next { playbackPreviewClock.time = next }
                                let largeProject = editorDuration >= 300 || project.clips.count >= 50 ||
                                    (project.videoLayers?.count ?? 0) + project.canvasOverlays.count + (project.cues?.count ?? 0) >= 12
                                let publishPosition = interactionMetrics.observePlaybackTick(at: ProcessInfo.processInfo.systemUptime,
                                                                                              largeProject: largeProject)
                                if let range = motionLoopRange ?? transitionPlaybackRange, time.seconds >= range.upperBound - 0.025 {
                                    playhead = range.lowerBound
                                    seekPreview(playAfter: true)
                                } else if !continuousVideoAnimationPreview, let range = detailPlaybackRange, time.seconds >= range.upperBound - 0.012 {
                                    let end = range.upperBound
                                    pausePlayback()
                                    playhead = end
                                    trimPausedBoundary = (logical: end, lower: range.lowerBound)
                                    seekPreview(immediateStill: true)
                                } else if publishPosition {
                                    // AVPlayer의 실제 재생/경계 검사는 그대로 수행하고,
                                    // 편집기 전역 상태는 한 번에 최신 샘플만 반영합니다.
                                    if timelineViewportOffset != 0 { timelineViewportOffset = 0 }
                                    if playhead != next { playhead = next }
                                    followCursorMainSelection()
                                }
                            } else { interactionMetrics.resetPlaybackClock() }
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                // 플레이어 준비 실패 시에도 이미 렌더한 정지 화면 또는 이전 프레임을 유지합니다.
                motionPlayAfterBuild = false
                advancedVisualPlayAfterBuild = false; canvasPlayAfterBuild = false
                previewError = compositionErrorDetails(error)
                previewLoading = false
            }
        }
    }
}
