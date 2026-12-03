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
    var motionPreviewProject: EditProject { motionDraft?.applying(to:project) ?? project }
    var isOverlayMotionDraft: Bool {
        if case .overlay(_)? = motionDraft?.target { return true }
        return false
    }

    func replaceMotionDraft(_ next: VisualMotionDraft, group: String? = nil) {
        if let previous = motionDraft {
            motionDraftHistory.record(previous, next: next, group: group)
        }
        motionDraft = next
    }

    func changeMotionHistory(undo: Bool) {
        guard let draft = motionDraft, !motionPlayAfterBuild, !previewLoading, panZoomSettings == nil else { return }
        guard let next = undo ? motionDraftHistory.undo(draft) : motionDraftHistory.redo(draft) else { return }
        pausePlayback()
        motionDraft = next; motionKeySelection.removeAll(); motionSelectedTime = nil
        motionChannel = nil; motionManageMessage = nil
        updateMotionStill()
    }

    var motionDraftHistoryButtons: some View {
        HStack(spacing: 0) {
            Button { changeMotionHistory(undo: true) } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44).contentShape(Rectangle())
            }.disabled(motionDraftHistory.undoStack.isEmpty || previewLoading || motionPlayAfterBuild)
                .accessibilityLabel("키프레임 실행 취소").keyboardShortcut("z", modifiers: .command)
            Button { changeMotionHistory(undo: false) } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44).contentShape(Rectangle())
            }.disabled(motionDraftHistory.redoStack.isEmpty || previewLoading || motionPlayAfterBuild)
                .accessibilityLabel("키프레임 다시 실행").keyboardShortcut("z", modifiers: [.command, .shift])
        }.buttonStyle(.plain)
    }

    func motionTarget(for track: TrackKind) -> VisualMotionTarget? {
        switch track {
        case .overlay(let id): return .overlay(id)
        case .pip(let id): return .pip(id)
        default: return nil
        }
    }

    var selectedMotionTarget: VisualMotionTarget? {
        if let selectedTrack { return motionTarget(for:selectedTrack) }
        return selectedClip.map { .main($0.id) }
    }

    var contextualMotionDraft: VisualMotionDraft? {
        guard transitionDraft == nil, !canvasMode, !overlayDraftMode, !audioMode, !audioBusy,
              colorDraft == nil, effectDraft == nil, !importing, !trackingOverlay else { return nil }
        if let draft = motionDraft { return draft }
        guard let target = selectedMotionTarget else { return nil }
        return makeMotionDraft(target)
    }

    func makeMotionDraft(_ target: VisualMotionTarget) -> VisualMotionDraft? {
        switch target {
        case .main(let id):
            guard let clip = project.clips.first(where:{$0.id == id}), clip.duration > 0.02 else { return nil }
            let index = project.clips.firstIndex(where:{$0.id == id}) ?? 0
            return VisualMotionDraft(target:target,label:"영상 \(index+1)",timelineStart:clipStart(clip),duration:clip.duration,
                origin:clip.start,rate:min(10, max(0.25, clip.speed)),fallback:VisualMotionValue(colorValues: clip.motionPropertyFallback),tracks:clip.mainMotion ?? VisualMotionTracks(),panRange:clip.mainPanRange,storageEnd:clip.end)
        case .pip(let id):
            guard let layers = project.videoLayers, let index = layers.firstIndex(where:{$0.id == id}) else { return nil }
            let layer = layers[index]
            let duration = min(layer.clip.duration,project.duration-layer.start)
            guard layer.locked != true, layer.hidden != true, duration > 0.02, previewCanvas.width > 0,
                  previewCanvas.height > 0, let source = pipSizes[id] else { return nil }
            let size = layer.fittedSize(in:previewCanvas,source:source)
            let fallback = VisualMotionValue(position:layer.defaultPosition(index:index,in:previewCanvas,size:size),
                scale:layer.safeScale,rotation:layer.rotation ?? 0,opacity:layer.safeOpacity,colorValues:layer.motionPropertyFallback)
            return VisualMotionDraft(target:target,label:"PIP 영상",timelineStart:layer.start,duration:duration,
                origin:0,rate:1,fallback:fallback,tracks:layer.visualTracks,storageEnd:duration)
        case .overlay(let id):
            guard let item = project.canvasOverlays.first(where:{$0.id == id}),item.locked != true,item.hidden != true else { return nil }
            let range = item.interval(duration:project.duration)
            guard range.upperBound-range.lowerBound > 0.02 else { return nil }
            let fallback = VisualMotionValue(position:CGPoint(x:item.x,y:item.y),scale:item.safeScale,
                rotation:item.safeRotation,opacity:item.safeOpacity,colorValues:item.motionPropertyFallback)
            return VisualMotionDraft(target:target,label:item.text == nil ? "스티커" : "텍스트",
                timelineStart:range.lowerBound,duration:range.upperBound-range.lowerBound,origin:range.lowerBound,
                rate:1,fallback:fallback,tracks:item.visualTracks,storageEnd:range.upperBound)
        }
    }

    // 일반 화면의 마름모는 현재 위치의 키 추가/삭제만 수행합니다.
    func toggleGeneralVisualKeyframe() {
        guard !workspaceKeyframeBlocked, motionDraft == nil,
              var draft = contextualMotionDraft, draft.contains(playhead) else { return }
        pausePlayback()
        if draft.key(at: playhead, frameDuration: motionFrameDuration) != nil {
            _ = draft.toggleKey(at: playhead, frameDuration: motionFrameDuration)
        } else {
            guard draft.addKeyIfMissing(at: playhead, frameDuration: motionFrameDuration) else { return }
        }
        guard draft.hasChanges else { return }
        let updated = draft.applying(to: project)
        pushUndo()
        project = updated
        persist()
        refreshPreview()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func contextualMotionButton(_ draft: VisualMotionDraft) -> some View {
        let hasKey = draft.key(at:playhead, frameDuration: motionFrameDuration) != nil
        let active = motionDraft != nil
        let enabled = draft.contains(playhead) && !motionPlayAfterBuild &&
            !previewLoading && previewError == nil && trimDragClipID == nil && trackDrag == nil &&
            clipDragID == nil && previewObjectDraft == nil
        let title = active ? (hasKey ? "키 삭제" : "키 추가") : "키프레임"
        return Button {
            guard enabled else { return }
            if active { toggleContextualMotionKey() }
            else { beginMotionEditor() }
        } label: {
            VStack(spacing:2) {
                Image(systemName:hasKey ? "diamond.fill" : "diamond")
                    .font(.system(size:20,weight:.semibold))
                Text(!draft.contains(playhead) ? "범위 밖" : title)
                    .font(.system(size:9,weight:.semibold)).lineLimit(1)
            }
            .foregroundStyle(active || hasKey ? AppTheme.accent : AppTheme.primaryText)
            .frame(width:54,height:44)
            .background(active ? AppTheme.accent.opacity(0.18) : AppTheme.elevated,in:RoundedRectangle(cornerRadius:10))
            .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(active ? AppTheme.accent : AppTheme.line,lineWidth:active ? 1.5 : 1) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.4)
        .disabled(!enabled)
        .accessibilityLabel(active ? title : "키프레임 편집 열기")
        .accessibilityValue(active && motionAutoKeyEnabled ? "자동 추가 켜짐" : "자동 추가 꺼짐")
        .accessibilityHint(enabled ? (active ? "현재 시각의 키를 추가하거나 삭제합니다." : "기존 키를 변경하지 않고 키프레임 편집 화면을 엽니다.") : "선택한 클립 안으로 재생 헤드를 이동하세요.")
        .accessibilityIdentifier("editor.contextualKeyframe")
    }

    func toggleContextualMotionKey() {
        guard motionDraft != nil else { return }
        if wantsPlayback {
            let stoppedAt = player.currentTime().seconds
            pausePlayback()
            if stoppedAt.isFinite && !isSeeking { playhead = min(project.duration, max(0, stoppedAt)) }
        }
        if motionCurrentKey != nil { removeMotionKey() }
        else { addMotionKey() }
    }

    // 일반 도구/헤더를 바꾸지 않고 선택된 대상만 자동 키 편집 상태로 진입합니다.
    func beginMotionEditor(target explicit: VisualMotionTarget? = nil, selectKeyAt markerTime: Double? = nil) {
        guard motionDraft == nil, transitionDraft == nil, !canvasMode, !overlayDraftMode,
              !audioMode, !audioBusy, colorDraft == nil, effectDraft == nil, !importing, !trackingOverlay,
              let target = explicit ?? selectedMotionTarget, let draft = makeMotionDraft(target) else { return }
        if explicit == nil {
            guard draft.contains(playhead), !previewLoading, previewError == nil else { return }
        }
        let markerKey = markerTime.flatMap { draft.existingMarkerKey(at: $0) }
        if markerTime != nil && markerKey == nil { return }
        if wantsPlayback && markerTime == nil {
            let stoppedAt = player.currentTime().seconds
            if stoppedAt.isFinite && draft.contains(stoppedAt) && !isSeeking { playhead = stoppedAt }
        }
        pausePlayback()
        switch target {
        case .main(let id):
            selectedClipID = id; selectedTrack = nil; overlaySelection = nil; pipSelection = nil
        case .pip(let id):
            selectedTrack = .pip(id); pipSelection = id; overlaySelection = nil; activeTool = "영상 레이어"
        case .overlay(let id):
            selectedTrack = .overlay(id); overlaySelection = id; pipSelection = nil; activeTool = draft.label
        }
        audioTimelineTool = nil; audioSpeedDraft = nil; audioFadeDraft = nil
        motionSelectedTime = nil; motionCopiedValue = nil; motionCopyMessage = nil; motionEditingBezier = false; motionTab = "속성 조절"
        motionChannel = nil; motionKeySelection.removeAll(); motionMultiSelect = false; motionAutoKeyEnabled = true; motionPathVisible = false; motionManageMessage = nil
        motionLoopSelection = false; motionTimeScale = 1
        motionPresetConfirm = false; motionPendingPreset = nil
        panZoomSettings = nil; panZoomEndSelected = false; panZoomReturnPosition = nil
        motionPlayAfterBuild = false
        if explicit != nil {
            playhead = min(draft.timelineRange.upperBound,max(draft.timelineRange.lowerBound,playhead))
            timelineViewportOffset = 0
        }
        if let markerKey {
            // 타임라인 마름모 탭은 선택만 합니다. 기존 키 추가/삭제 로직은 실행하지 않습니다.
            playhead = draft.globalTime(markerKey)
            motionSelectedTime = markerKey
        } else if let key = draft.key(at:playhead, frameDuration: motionFrameDuration) {
            motionSelectedTime = key
        }
        motionDraftHistory = .init(); motionBuiltDraft = nil
        motionDraft = draft
        // 텍스트/스티커는 별도의 오버레이 렌더러로 합성합니다. 기존 영상 항목을 재사용합니다.
        if isOverlayMotionDraft, player.currentItem?.status == .readyToPlay, !previewLoading, previewError == nil {
            let current = player.currentTime().seconds
            if isSeeking || !current.isFinite || abs(current - playhead) > motionFrameDuration / 2 { seekPreview(immediateStill: true) }
        } else { refreshPreview() }
    }

    func finishMotionEditor(save: Bool, rebuild: Bool = true) {
        guard let draft = motionDraft else { return }
        let wasOverlay = isOverlayMotionDraft
        let returnPosition = panZoomReturnPosition
        if scrubStart != nil { stopTimelineScrub() }
        pausePlayback(); motionPlayAfterBuild = false
        if save, draft.hasChanges {
            let updated = draft.applying(to:project)
            pushUndo()
            switch draft.target {
            case .main(_): project.clips = updated.clips
            case .pip(_): project.videoLayers = updated.videoLayers
            case .overlay(_): project.overlays = updated.overlays
            }
            persist()
        }
        cancelMotionFastFrame()
        cancelMotionWarmup()
        motionDraft = nil; motionDraftHistory = .init(); motionBuiltDraft = nil
        motionSelectedTime = nil; motionPresetConfirm = false; motionPendingPreset = nil
        panZoomSettings = nil; panZoomEndSelected = false; panZoomReturnPosition = nil
        motionDragOrigin = nil; motionPinchBase = nil; motionSnap = .init()
        if let position = returnPosition {
            // Pan & Zoom A/B 탐색은 임시 탐색입니다. 저장·취소 모두 원래
            // 프로젝트 시각과 타임라인 위치를 먼저 복원하고 새 합성을 준비합니다.
            playhead = ProjectLibrary.boundedEditorCursor(position.time, duration: project.duration)
            timelineViewportOffset = position.offset
            trimPausedBoundary = nil
            checkpointEditorCursor(force: true)
        } else {
            playhead = min(project.duration,max(0,playhead))
        }
        if rebuild && !wasOverlay { refreshPreview() }
    }

    var motionFrameDuration: Double {
        let value = player.currentItem?.videoComposition?.frameDuration.seconds ?? 1.0/30
        return value.isFinite && value > 0 ? value : 1.0/30
    }

    var motionAllowedChannels: [VisualMotionChannel] {
        guard let draft = motionDraft else { return VisualMotionChannel.transformChannels }
        var channels: [VisualMotionChannel] = draft.tracks.hasIndependentPosition
            ? [.positionX,.positionY,.scale,.rotation,.opacity] : VisualMotionChannel.transformChannels
        channels += VisualMotionChannel.extraTransformChannels
        let clip: EditClip?
        switch draft.target {
        case .main(let id): clip = project.clips.first { $0.id == id }
        case .pip(let id): clip = project.videoLayers?.first(where: { $0.id == id })?.clip
        case .overlay(let id):
            if project.canvasOverlays.first(where: { $0.id == id })?.text != nil { channels += VisualMotionChannel.textPropertyChannels }
            return channels
        }
        channels += VisualMotionChannel.colorChannels.filter { $0 != .filterIntensity || clip?.tintFilter != nil }
        if clip?.allEffects.isEmpty == false { channels.append(.effectIntensity) }
        var mask = clip?.advancedMask?.shape != nil && clip?.advancedMask?.shape != "none"
        var chroma = clip?.advancedChroma != nil
        if case .pip(let id) = draft.target, let layer = project.videoLayers?.first(where: { $0.id == id }) {
            mask = mask || layer.circleMask == true || (layer.maskShape != nil && layer.maskShape != "none")
            chroma = chroma || layer.greenScreen == true
        }
        if mask { channels += VisualMotionChannel.maskChannels }
        if chroma { channels.append(.chromaStrength) }
        return channels
    }

    var motionValue: VisualMotionValue { motionDraft?.value(at:playhead) ?? VisualMotionValue() }
    var motionScaleRange: ClosedRange<Double> {
        switch motionDraft?.target {
        case .main(_)?: return 0.25...4
        case .pip(_)?: return 0.4...3
        default: return 0.35...2
        }
    }
    var motionPositionRange: ClosedRange<Double> {
        EditorPositionCoordinates.storageRange
    }
    var motionCursorInRange: Bool {
        guard let draft = motionDraft else { return false }
        return draft.contains(playhead)
    }
    var motionCanEdit: Bool {
        motionCursorInRange && !wantsPlayback && !motionPlayAfterBuild && !previewLoading && previewError == nil
    }
    var motionCurrentKey: Double? {
        guard let draft = motionDraft, motionCursorInRange else { return nil }
        let raw = draft.storageTime(playhead)
        if let key = motionSelectedTime, draft.times.contains(where:{abs($0-key)<0.000001}),
           abs(key-raw)<0.000001 { return key }
        return draft.key(at:playhead, frameDuration: motionFrameDuration)
    }
    var motionCanvasOverrides: [UUID: EditClip] {
        if advancedVisualUsesFastPreview, let draft = advancedVisualDraft, draft.layer == nil {
            return [draft.clip.id: draft.clip]
        }
        guard let draft = motionDraft, case .main(let id) = draft.target,
              let clip = motionPreviewProject.clips.first(where:{$0.id == id}) else { return [:] }
        return [id:clip]
    }
    var motionPIPOverrides: [UUID: VideoLayer] {
        if let layer = previewObjectDraft?.pip { return [layer.id:layer] }
        if advancedVisualUsesFastPreview { return advancedVisualPIPOverrides }
        guard let draft = motionDraft, case .pip(let id) = draft.target,
              let layer = motionPreviewProject.videoLayers?.first(where:{$0.id == id}) else { return [:] }
        return [id:layer]
    }

    // 스크럽과 슬라이더는 합성 트랙을 반복 생성하지 않고 기존 디코더/프레임 캐시를 이용합니다.
    func cancelMotionFastFrame() {
        motionFastGeneration = UUID()
        motionFastTask?.cancel(); motionFastTask = nil
    }

    func motionDecodeTime(_ logical: Double,item: AVPlayerItem) -> Double {
        var target = previewDecodeTime(logical,item:item)
        if let draft = motionDraft, abs(logical-draft.timelineRange.upperBound)<0.000001 {
            let last = max(draft.timelineStart,draft.timelineRange.upperBound-motionFrameDuration)
            target = min(target,last)
        }
        return target
    }

    // 마지막 편집 뒤 잠깐 쉬는 동안 메인/PIP 합성을 준비합니다. 변경 중에는
    // 현재 정지 프레임 경로를 유지하며, 정확히 같은 revision의 결과만 재생에 사용합니다.
    func cancelMotionWarmup() {
        motionWarmTask?.cancel()
        motionWarmTask = nil; motionWarmDraft = nil; motionWarmProject = nil; motionWarmStarted = false
    }

    func scheduleMotionWarmup() {
        guard let draft = motionDraft, !isOverlayMotionDraft, draft != motionBuiltDraft,
              !previewLoading, !wantsPlayback, !motionPlayAfterBuild, !showExport, scenePhase == .active else { return }
        if motionWarmDraft == draft, motionWarmProject == editorProject, motionWarmTask != nil { return }
        cancelMotionWarmup()
        let revision = editorProject
        let snapshot = draft.applying(to: project)
        motionWarmDraft = draft; motionWarmProject = revision
        motionWarmTask = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(400))
            try Task.checkCancellation()
            guard motionWarmDraft == draft, motionWarmProject == revision,
                  motionDraft == draft, editorProject == revision, !wantsPlayback,
                  !previewLoading, !showExport, scenePhase == .active else { throw CancellationError() }
            motionWarmStarted = true
            return try await CompositionBuilder.make(project: snapshot, library: library, quality: .p720,
                                                        forceCustomVideoComposition: true)
        }
    }

    func takeMotionWarmup() -> Task<CompositionResult, Error>? {
        guard motionPlayAfterBuild, motionWarmStarted, motionDraft != nil, motionWarmDraft == motionDraft,
              motionWarmProject == editorProject, let task = motionWarmTask else {
            cancelMotionWarmup()
            return nil
        }
        motionWarmTask = nil; motionWarmDraft = nil; motionWarmProject = nil; motionWarmStarted = false
        return task
    }

    func updateMotionStill() {
        pausePlayback(); motionPlayAfterBuild = false
        motionFastRevision = UUID()
        guard !previewLoading, previewError == nil else { return }
        if isOverlayMotionDraft {
            // 오버레이 초안은 SwiftUI에서 즉시 반영됩니다. 영상 프레임은 시간 변경 때만 탐색합니다.
            let current = player.currentTime().seconds
            if isSeeking || !current.isFinite || abs(current - playhead) > motionFrameDuration / 2 { seekPreview() }
            return
        }
        cancelPreviewStill(clear:false)
        requestMotionFastFrame()
        scheduleMotionWarmup()
    }

    func requestMotionFastFrame() {
        guard motionFastTask == nil, (motionDraft != nil || advancedVisualUsesFastPreview || previewObjectDraft?.pip != nil), !wantsPlayback,
              let item = player.currentItem,let composition = item.videoComposition else { return }
        let token = motionFastGeneration
        motionFastTask = Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(24))
            guard !Task.isCancelled,motionFastGeneration == token else { return }
            let revision = motionFastRevision
            defer {
                if motionFastGeneration == token {
                    motionFastTask = nil
                    if motionFastRevision != revision { requestMotionFastFrame() }
                }
            }
            let logical = playhead, time = motionDecodeTime(playhead,item:item)
            let canvas = motionCanvasOverrides, pip = motionPIPOverrides
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset:item.asset,
                    videoComposition:composition,time:time,canvasOverrides:canvas,pipOverrides:pip,motionPreviewTime:logical)
                guard !Task.isCancelled,motionFastGeneration == token,player.currentItem === item,
                      !wantsPlayback, (motionFastRevision == revision || advancedVisualUsesFastPreview || previewObjectDraft?.pip != nil),
                      abs(playhead-logical)<0.000001 else { return }
                let image = UIImage(cgImage:frame)
                previewStillImage = image; previewStillTime = logical; previewStillError = nil
            } catch {
                guard !Task.isCancelled,motionFastGeneration == token,motionFastRevision == revision else { return }
                if previewObjectDraft == nil { previewStillError = error.localizedDescription }
            }
        }
    }
    func motionSeek(_ global: Double, select key: Double? = nil) {
        guard let draft = motionDraft, !motionPlayAfterBuild else { return }
        cancelMotionFastFrame()
        seek(to:min(draft.timelineRange.upperBound,max(draft.timelineRange.lowerBound,global)))
        motionSelectedTime = key
    }
    func selectMainMotionMarker(clipID: UUID, globalTime: Double) {
        selectVisualMotionMarker(target: .main(clipID), globalTime: globalTime)
    }

    func selectVisualMotionMarker(target: VisualMotionTarget, globalTime: Double) {
        guard canSelectTimelineClipByTap, !previewLoading, previewError == nil,
              !audioBusy, !importing, !motionPlayAfterBuild,
              trimDragClipID == nil, trackDrag == nil, clipDragID == nil, scrubStart == nil else { return }
        if let draft = motionDraft {
            guard draft.target == target, let key = draft.existingMarkerKey(at: globalTime) else { return }
            motionSelectKey(key)
        } else {
            guard let draft = makeMotionDraft(target), draft.existingMarkerKey(at: globalTime) != nil,
                  audioTimelineTool == nil, mainClipSpeedDraft == nil, mainClipRotationDraft == nil else { return }
            switch target {
            case .main(let id):
                guard let clip = project.clips.first(where: { $0.id == id }) else { return }
                selectMainTimelineClip(clip)
            case .overlay(let id):
                guard let row = studioTracks.first(where: { $0.id == .overlay(id) }) else { return }
                selectTrack(row)
            case .pip(let id):
                guard let row = studioTracks.first(where: { $0.id == .pip(id) }) else { return }
                selectTrack(row)
            }
            beginMotionEditor(target: target, selectKeyAt: globalTime)
        }
    }

    func scrubMotionDetail(to global: Double) {
        guard let draft = motionDraft, !motionPlayAfterBuild, global.isFinite else { return }
        if scrubStart == nil { beginTimelineScrub() }
        updateSeekPosition(min(draft.timelineRange.upperBound,max(draft.timelineRange.lowerBound,global)))
        requestScrubPreview()
    }

    func finishMotionDetailScrub(at global: Double) {
        guard let draft = motionDraft, !motionPlayAfterBuild else {
            if scrubStart != nil { stopTimelineScrub() }
            return
        }
        let target = min(draft.timelineRange.upperBound,max(draft.timelineRange.lowerBound,global.isFinite ? global : playhead))
        if scrubStart != nil { finishTimelineScrub(at: target) }
        else { motionSeek(target) }
    }

    func motionSelectKey(_ time: Double) {
        guard let draft = motionDraft else { return }
        motionSeek(draft.globalTime(time),select:time)
    }
    func separateMainMotionAxes() {
        guard motionCanEdit, var draft = motionDraft else { return }
        guard draft.tracks.separatePositionAxes(at: draft.storageRange.lowerBound, fallback: draft.fallback.position) else {
            motionManageMessage = "공간 곡률이 있는 기존 경로는 X/Y 독립 변환 시 결과가 달라질 수 있어 유지합니다."
            return
        }
        draft.panRange = nil; replaceMotionDraft(draft)
        motionChannel = .positionX; motionKeySelection.removeAll()
        motionManageMessage = nil; updateMotionStill()
    }

    func changeMotion(_ channel: VisualMotionChannel, point: CGPoint) {
        guard motionCanEdit,var draft = motionDraft else { return }
        if var settings = panZoomSettings {
            var pose = panZoomEndSelected ? settings.last : settings.first
            if channel == .position { pose.position = point }
            else if channel == .scale { pose.scale = point.x }
            else { return }
            if panZoomEndSelected { settings.last = pose } else { settings.first = pose }
            updatePanZoom(settings)
            return
        }
        if channel == .position, draft.tracks.hasIndependentPosition {
            let x = draft.key(at: playhead, frameDuration: motionFrameDuration, channel: .positionX)
            let y = draft.key(at: playhead, frameDuration: motionFrameDuration, channel: .positionY)
            let sameKey = x.flatMap { first in y.map { abs(first - $0) < 0.000001 } } ?? false
            guard motionAutoKeyEnabled || sameKey else {
                motionManageMessage = "자동 키가 꺼져 있습니다. 같은 시점에 X/Y 키를 추가하세요."
                return
            }
            let time = (sameKey ? x : nil) ?? draft.snappedStorageTime(playhead, frameDuration: motionFrameDuration)
            let initial = draft.tracks.value(at: draft.storageRange.lowerBound, fallback: draft.fallback)
            draft.tracks.set(.position, time: time, point: point, anchor: draft.storageRange.lowerBound, initial: initial.position)
            draft.panRange = nil
            replaceMotionDraft(draft, group: "property:\(channel.rawValue):\(time)"); motionSelectedTime = time; playhead = draft.globalTime(time)
            motionManageMessage = nil; updateMotionStill()
            return
        }
        guard motionAllowedChannels.contains(channel) else { return }
        let existing = draft.key(at: playhead, frameDuration: motionFrameDuration, channel: channel)
        guard motionAutoKeyEnabled || existing != nil else {
            motionManageMessage = "자동 키가 꺼져 있습니다. 먼저 해당 속성의 키를 추가하세요."
            return
        }
        let time = existing ?? draft.snappedStorageTime(playhead, frameDuration: motionFrameDuration)
        let initial = draft.tracks.value(at:draft.storageRange.lowerBound,fallback:draft.fallback)
        draft.tracks.set(channel,time:time,point:point,anchor:draft.storageRange.lowerBound,initial:channel.point(initial))
        if ([.position, .positionX, .positionY, .scale] + VisualMotionChannel.extraTransformChannels).contains(channel) { draft.panRange = nil }
        replaceMotionDraft(draft, group: "property:\(channel.rawValue):\(time)"); motionSelectedTime = time; playhead = draft.globalTime(time)
        motionManageMessage = nil
        updateMotionStill()
    }
    func addMotionKey(value: VisualMotionValue? = nil) {
        guard motionCanEdit,var draft = motionDraft else { return }
        let time = motionCurrentKey ?? draft.snappedStorageTime(playhead, frameDuration: motionFrameDuration)
        let current = draft.value(at:draft.globalTime(time))
        draft.tracks.add(at:time,value:value ?? current,anchor:time,fallback:current); draft.panRange = nil
        replaceMotionDraft(draft); motionSelectedTime = time; playhead = draft.globalTime(time)
        updateMotionStill(); UISelectionFeedbackGenerator().selectionChanged()
    }
    func removeMotionKey() {
        guard motionCanEdit,var draft = motionDraft, let key = motionCurrentKey else { return }
        draft.tracks.remove(at:key); draft.panRange = nil
        motionKeySelection.removeAll()
        replaceMotionDraft(draft); motionSelectedTime = nil; updateMotionStill()
        UISelectionFeedbackGenerator().selectionChanged()
    }
    func moveMotionKey(_ global: Double) {
        guard motionCanEdit,var draft = motionDraft,let key = motionCurrentKey else { return }
        let time = draft.snappedStorageTime(global, frameDuration: motionFrameDuration)
        guard draft.tracks.move(from:key,to:time,in:draft.storageRange) else { return }
        motionKeySelection.removeAll()
        draft.panRange = nil
        replaceMotionDraft(draft); motionSeek(draft.globalTime(time),select:time)
    }
    func setMotionEasing(_ id: String) {
        guard motionCanEdit,var draft = motionDraft, !motionCurveSegments.isEmpty else { return }
        for segment in motionCurveSegments {
            draft.tracks.setSegment(segment.0, at: segment.1.time, temporal: id)
        }
        draft.panRange = nil; replaceMotionDraft(draft); updateMotionStill()
        motionBezier = MotionInterpolation.editableBezier(id) ?? [1.0/3,1.0/3,2.0/3,2.0/3]
        motionEditingBezier = false
    }

    func copyCurrentMotionValues() {
        guard motionCursorInRange, !wantsPlayback, !motionPlayAfterBuild else { return }
        motionCopiedValue = motionValue
        motionCopyMessage = "현재 값을 복사했습니다. 다른 시간에서 붙여넣으세요."
        showEditorSnackbar("현재 값을 복사했습니다.", icon: "doc.on.doc")
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func pasteCurrentMotionValues() {
        guard motionCanEdit, var draft = motionDraft, let value = motionCopiedValue else { return }
        let time = motionCurrentKey ?? draft.snappedStorageTime(playhead, frameDuration: motionFrameDuration)
        draft.tracks.pasteValues(value, at: time, origin: draft.storageRange.lowerBound,
                                 fallback: draft.fallback, allowed: motionAllowedChannels)
        draft.panRange = nil
        replaceMotionDraft(draft); motionSelectedTime = time; playhead = draft.globalTime(time)
        motionCopyMessage = "현재 시점에 값을 붙여넣었습니다."
        showEditorSnackbar("현재 시점에 값을 붙여넣었습니다.", icon: "doc.on.clipboard")
        updateMotionStill(); UISelectionFeedbackGenerator().selectionChanged()
    }
    func resetMotion() {
        guard var draft = motionDraft else { return }
        draft.panRange = nil
        // 트림으로 숨겨진 키는 보존합니다.
        for channel in VisualMotionChannel.allCases {
            draft.tracks[channel] = draft.tracks[channel]?.filter { !draft.storageRange.contains($0.time) }
        }
        motionKeySelection.removeAll()
        replaceMotionDraft(draft); motionSelectedTime = nil; updateMotionStill()
    }

    var motionPresetAvailable: Bool {
        guard let draft = motionDraft, case .main = draft.target else { return false }
        return true
    }

    func requestMotionPreset(_ preset: VisualMotionPreset) {
        guard motionCanEdit, let draft = motionDraft, motionPresetAvailable else { return }
        if draft.hasPositionScaleKeys {
            motionPendingPreset = preset
            motionPresetConfirm = true
        } else { applyMotionPreset(preset) }
    }

    func applyMotionPreset(_ preset: VisualMotionPreset) {
        guard motionCanEdit, var draft = motionDraft else { return }
        guard draft.applyPreset(preset) else { return }
        replaceMotionDraft(draft)
        motionSeek(draft.timelineRange.lowerBound,select:draft.storageRange.lowerBound)
        updateMotionStill()
    }

    func toggleMotionPlayback() {
        if wantsPlayback {
            let stoppedAt = player.currentTime().seconds
            pausePlayback()
            if stoppedAt.isFinite && !isSeeking {
                playhead = min(project.duration,max(0,stoppedAt))
            }
            if !isOverlayMotionDraft { updateMotionStill() }
            else if isSeeking { seekPreview(immediateStill: true) }
            return
        }
        guard motionDraft != nil,!previewLoading,previewError == nil,!motionPlayAfterBuild else { return }
        do { try configurePlaybackAudio() } catch { importError = error.localizedDescription; return }
        if let range = motionLoopRange ?? detailPlaybackRange {
            if !range.contains(playhead) || playhead >= range.upperBound - 0.025 { playhead = range.lowerBound }
        } else if playhead >= project.duration-0.02 { playhead = 0 }
        timelineViewportOffset = 0; motionSelectedTime = nil
        trimPausedBoundary = nil
        if (isOverlayMotionDraft || motionBuiltDraft == motionDraft), player.currentItem?.status == .readyToPlay {
            cancelMotionFastFrame()
            startPreparedPlayback()
            return
        }
        motionPlayAfterBuild = true
        // 재생 시에만 초안의 모든 프레임을 반영한 플레이어 합성을 준비합니다.
        refreshPreview()
    }

    var motionPreviewGestureSurface: some View {
        GeometryReader { geo in
            if previewCanvas.width > 0,previewCanvas.height > 0 {
                let scale = min(geo.size.width/previewCanvas.width,geo.size.height/previewCanvas.height)
                let size = CGSize(width:previewCanvas.width*scale,height:previewCanvas.height*scale)
                ZStack {
                    Color.clear.contentShape(Rectangle())
                    if !wantsPlayback, let draft = motionDraft {
                        if case .main = draft.target { PreviewSelectionCorners() }
                        motionTargetOutline(draft,size:size).allowsHitTesting(false)
                        if motionPathVisible { motionPathOverlay(draft, size: size).allowsHitTesting(false) }
                        if motionTab == "속성 조절", panZoomSettings == nil, motionCursorInRange {
                            motionAnchorOverlay(draft, size: size).allowsHitTesting(false)
                        }
                    }
                    if motionSnap.x { Rectangle().fill(.red).frame(width:1.5).allowsHitTesting(false) }
                    if motionSnap.y { Rectangle().fill(.red).frame(height:1.5).allowsHitTesting(false) }
                }.frame(width:size.width,height:size.height)
                .gesture(DragGesture(minimumDistance:3).onChanged { event in
                    guard motionCanEdit, panZoomSettings == nil || panZoomCursorAtEndpoint else { return }
                    if motionDragOrigin == nil {
                        motionDragOrigin = motionValue.position
                    }
                    guard let initial = motionDragOrigin else { return }
                    let limit = motionPositionRange
                    let raw = CGPoint(x:min(limit.upperBound,max(limit.lowerBound,initial.x+event.translation.width/size.width)),
                                      y:min(limit.upperBound,max(limit.lowerBound,initial.y+event.translation.height/size.height)))
                    let xThreshold: CGFloat = motionSnap.x ? 15 : 8
                    let yThreshold: CGFloat = motionSnap.y ? 15 : 8
                    motionSnap = CanvasCenterSnap.Axes(x:abs(raw.x-0.5)*size.width <= xThreshold,
                                                       y:abs(raw.y-0.5)*size.height <= yThreshold)
                    let point = CGPoint(x:motionSnap.x ? 0.5 : raw.x,y:motionSnap.y ? 0.5 : raw.y)
                    changeMotion(.position,point:point)
                }.onEnded { _ in motionDragOrigin = nil; motionSnap = .init() })
                .simultaneousGesture(MagnificationGesture().onChanged { factor in
                    guard motionCanEdit, panZoomSettings == nil || panZoomCursorAtEndpoint else { return }
                    if motionPinchBase == nil { motionPinchBase = motionValue.scale }
                    guard let base = motionPinchBase else { return }
                    let value = min(motionScaleRange.upperBound,max(motionScaleRange.lowerBound,base*factor))
                    changeMotion(.scale,point:CGPoint(x:value,y:0))
                }.onEnded { _ in motionPinchBase = nil })
                .overlay {
                    if motionPathVisible, !wantsPlayback, let draft = motionDraft {
                        motionSpatialHandleOverlay(draft,size:size)
                    }
                }
                .position(x:geo.size.width/2,y:geo.size.height/2)
            }
        }
    }

    @ViewBuilder
    func motionSpatialHandleOverlay(_ draft: VisualMotionDraft,size: CGSize) -> some View {
        if !draft.tracks.hasIndependentPosition,
           let key = draft.key(at:playhead,frameDuration:motionFrameDuration,channel:.position),
           let points = draft.tracks.position,
           let index = points.firstIndex(where:{abs($0.time-key)<0.000001}),index+1<points.count {
            let a=points[index],b=points[index+1]
            let controls=MotionInterpolation.spatialControls(from:a,to:b)
            let pixels = controls.map { CGPoint(x:$0.x*size.width,y:$0.y*size.height) }
            ZStack(alignment:.topLeading) {
                Path { path in
                    path.move(to:CGPoint(x:a.x*size.width,y:a.y*size.height)); path.addLine(to:pixels[0])
                    path.move(to:CGPoint(x:b.x*size.width,y:b.y*size.height)); path.addLine(to:pixels[1])
                }.stroke(AppTheme.accent,style:StrokeStyle(lineWidth:1,dash:[3,3])).allowsHitTesting(false)
                ForEach(0..<2,id:\.self) { i in
                    Circle().fill(AppTheme.accent).frame(width:14,height:14)
                        .padding(12).contentShape(Rectangle()).position(pixels[i])
                        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("motionSpatialPath")).onChanged { event in
                            guard motionCanEdit,var updated=motionDraft,
                                  let pair=MotionInterpolation.spatialCoefficients(CGPoint(x:event.location.x/size.width,y:event.location.y/size.height),from:a,to:b) else { return }
                            let previous=updated.tracks.position?.first(where:{abs($0.time-key)<0.000001}) ?? a
                            let bend=MotionInterpolation.parts(previous.easing).spatial
                            var h=MotionInterpolation.handles(previous.easing) ?? [1.0/3,2*bend/3,2.0/3,2*bend/3]
                            h[i*2]=pair.0; h[i*2+1]=pair.1
                            updated.tracks.setSpatialHandles(at:key,handles:h); updated.panRange=nil
                            motionDraft=updated; updateMotionStill()
                        })
                        .accessibilityLabel(i == 0 ? "이동 경로 첫 핸들" : "이동 경로 두 번째 핸들")
                }
            }.coordinateSpace(name:"motionSpatialPath").frame(width:size.width,height:size.height)
        }
    }

    @ViewBuilder
    func motionTargetOutline(_ draft: VisualMotionDraft,size: CGSize) -> some View {
        let value = motionValue
        switch draft.target {
        case .main(_):
            EmptyView()
        case .pip(let id):
            if let layer = motionPreviewProject.videoLayers?.first(where:{$0.id == id}),let source = pipSizes[id] {
                let fitted = layer.fittedSize(in:size,source:source)
                PreviewSelectionCorners()
                    .frame(width:fitted.width, height:fitted.height)
                    .scaleEffect(x:value.scale/layer.safeScale*value.axisScale.width, y:value.scale/layer.safeScale*value.axisScale.height,
                                 anchor: UnitPoint(x:value.anchor.x,y:value.anchor.y))
                    .rotationEffect(.degrees(value.rotation), anchor: UnitPoint(x:value.anchor.x,y:value.anchor.y)).position(x:value.position.x*size.width,y:value.position.y*size.height)
            }
        case .overlay(let id):
            if let item = motionPreviewProject.canvasOverlays.first(where:{$0.id == id}) {
                let layout = OverlayArtwork.layout(for:item,in:size)
                PreviewSelectionCorners()
                    .frame(width:layout.size.width, height:layout.size.height)
                    .scaleEffect(x:value.scale/item.safeScale*value.axisScale.width, y:value.scale/item.safeScale*value.axisScale.height,
                                 anchor: UnitPoint(x:value.anchor.x,y:value.anchor.y))
                    .rotationEffect(.degrees(value.rotation), anchor: UnitPoint(x:value.anchor.x,y:value.anchor.y)).position(x:value.position.x*size.width,y:value.position.y*size.height)
            }
        }
    }

    @ViewBuilder
    func motionAnchorOverlay(_ draft: VisualMotionDraft, size: CGSize) -> some View {
        let value = motionValue
        let objectSize: CGSize? = {
            switch draft.target {
            case .main: return size
            case .pip(let id):
                guard let layer = motionPreviewProject.videoLayers?.first(where: { $0.id == id }),
                      let source = pipSizes[id] else { return nil }
                return layer.fittedSize(in: size, source: source)
            case .overlay(let id):
                guard let item = motionPreviewProject.canvasOverlays.first(where: { $0.id == id }) else { return nil }
                return OverlayArtwork.layout(for: item, in: size).size
            }
        }()
        if let objectSize, size.width > 0, size.height > 0 {
            let point = MainVisualMotion.previewAnchor(value, canvas: size, objectSize: objectSize)
            let visible = CGPoint(x: min(max(9,point.x),max(9,size.width-9)),
                                  y: min(max(9,point.y),max(9,size.height-9)))
            let outside = point.x < 0 || point.y < 0 || point.x > size.width || point.y > size.height
            ZStack {
                Circle().fill(Color.black.opacity(0.85)).frame(width: 24, height: 24)
                Circle().strokeBorder(Color.white, lineWidth: 2).frame(width: 21, height: 21)
                Image(systemName: outside ? "arrow.up.left.and.arrow.down.right" : "plus")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(AppTheme.accent)
                Text(outside ? "앵커 · 화면 밖" : "앵커")
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    .padding(3).background(.black.opacity(0.8), in: Capsule())
                    .offset(y: visible.y < 28 ? 23 : -23)
            }.position(visible)
            .accessibilityLabel(outside ? "앵커가 화면 밖에 있습니다" : "현재 앵커 기준점")
        }
    }

    // 전용 모션 기능: 일반 키프레임에 직접 의존하지 않고 A/B 구도를 지정합니다.
    func beginPanZoomEditor(_ clip: EditClip) {
        guard motionDraft == nil else { return }
        // beginMotionEditor가 선택 클립 범위로 커서를 제한하기 전에 원래 위치를 기억합니다.
        let returnPosition = (time: playhead, offset: timelineViewportOffset)
        beginMotionEditor(target:.main(clip.id))
        guard let draft = motionDraft else { return }
        panZoomReturnPosition = returnPosition
        let settings = PanZoomSettings(draft:draft)
        panZoomSettings = settings; panZoomEndSelected = false; panZoomPrecisionExpanded = false
        // 키가 없는 새 클립은 기본 확대를 제안합니다. 기존 키는 실제 수정 전까지 유지합니다.
        if !draft.hasPositionScaleKeys {
            motionDraft = settings.applying(to:draft)
            // beginMotionEditor already queued a build for the unmodified draft.
            // Rebuild using the actual proposed A/B motion, not that stale snapshot.
            refreshPreview()
        }
        selectPanZoomEndpoint(end:false)
    }

    var panZoomCursorAtEndpoint: Bool {
        guard let settings = panZoomSettings,let draft = motionDraft else { return false }
        let storage = settings.storageTime(end:panZoomEndSelected,draft:draft)
        return abs(draft.globalTime(storage)-playhead) <= max(0.000001,motionFrameDuration*0.51)
    }

    func selectPanZoomEndpoint(end: Bool) {
        guard let settings = panZoomSettings,let draft = motionDraft else { return }
        pausePlayback()
        panZoomEndSelected = end
        let time = settings.storageTime(end:end,draft:draft)
        motionSeek(draft.globalTime(time),select:time)
        updateMotionStill()
    }

    func updatePanZoom(_ settings: PanZoomSettings) {
        guard let draft = motionDraft else { return }
        panZoomSettings = settings
        let updated = settings.applying(to:draft)
        motionDraft = updated
        let storage = settings.storageTime(end:panZoomEndSelected,draft:updated)
        let target = updated.globalTime(storage)
        if playhead != target { motionSeek(target,select:storage) }
        else { motionSelectedTime = storage }
        updateMotionStill()
    }

    var panZoomPanel: some View {
        VStack(spacing:0) {
            EditorWorkspaceHeader(title:"Pan & Zoom",subtitle:"시작 구도와 종료 구도") {
                EditorHeaderActionButton(.cancel,label:"변경 취소") { finishMotionEditor(save:false) }
            } trailing: {
                EditorHeaderActionButton(.confirm,label:"변경 확정") { finishMotionEditor(save:true) }
            }
            if let settings = panZoomSettings,let draft = motionDraft {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        Text("A 시작과 B 종료의 위치·크기를 정하면 중간 움직임을 자동으로 만듭니다. 슬라이더는 A/B 지점을 이동합니다. 일반 키는 키프레임 편집에서 확인할 수 있습니다.").font(.footnote).foregroundStyle(AppTheme.secondaryText)
                        if draft.originalPan == nil && draft.original.times(in:draft.storageRange).isEmpty == false {
                            Text("조절하면 적용 시작~종료 사이의 위치·크기 키만 교체합니다. 구간 밖 수동 키와 다른 속성은 유지됩니다.")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        ScrollView(.horizontal,showsIndicators:false) {
                            HStack(spacing:8) {
                                ForEach(VisualMotionPreset.allCases,id:\.self) { preset in
                                    Button {
                                        var next = settings; next.choose(preset); updatePanZoom(next)
                                    } label: {
                                        VStack(spacing:4) {
                                            Image(systemName:preset.icon).font(.title3)
                                            Text(preset.title).font(.caption2)
                                        }.frame(width:76,height:54)
                                            .background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
                                    }.buttonStyle(.plain)
                                }
                                Button("A ↔ B") {
                                    var next = settings; let a = next.first; next.first = next.last; next.last = a
                                    updatePanZoom(next)
                                }.buttonStyle(.bordered)
                            }
                        }.disabled(!motionCanEdit)
                        HStack(spacing:6) {
                            fxTabButton("A 시작",icon:"1.circle",active:!panZoomEndSelected) { selectPanZoomEndpoint(end:false) }
                            fxTabButton("B 종료",icon:"2.circle",active:panZoomEndSelected) { selectPanZoomEndpoint(end:true) }
                        }
                        Text("미리보기에서 드래그하여 위치 이동 · 두 손가락으로 확대")
                            .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        if !panZoomCursorAtEndpoint {
                            Button("선택한 A/B 구도로 돌아가기") { selectPanZoomEndpoint(end:panZoomEndSelected) }
                                .buttonStyle(.bordered)
                        }
                        DisclosureGroup("정밀 위치·확대 설정",isExpanded:$panZoomPrecisionExpanded) {
                        let pose = panZoomEndSelected ? settings.last : settings.first
                        motionPositionSlider("가로 위치", value: pose.position.x, channel: nil) { value in
                            var next = settings
                            if panZoomEndSelected { next.last.position.x = value } else { next.first.position.x = value }
                            updatePanZoom(next)
                        }
                        motionPositionSlider("세로 위치", value: pose.position.y, channel: nil) { value in
                            var next = settings
                            if panZoomEndSelected { next.last.position.y = value } else { next.first.position.y = value }
                            updatePanZoom(next)
                        }
                        motionSlider("확대",value:pose.scale,range:motionScaleRange,format:"%.0f%%",multiplier:100,channel:nil,resetValue:1) { value in
                            var next = settings
                            if panZoomEndSelected { next.last.scale = value } else { next.first.scale = value }
                            updatePanZoom(next)
                        }
                        }
                        Divider()
                        Text("움직임 적용 구간").font(.subheadline.weight(.semibold))
                        motionSlider("시작",value:settings.startFraction*draft.duration,range:0...draft.duration,format:"%.2f초",multiplier:1,channel:nil) { value in
                            var next = settings
                            next.setFraction(value/draft.duration,end:false,duration:draft.duration)
                            panZoomEndSelected = false; updatePanZoom(next)
                        }
                        motionSlider("종료",value:settings.endFraction*draft.duration,range:0...draft.duration,format:"%.2f초",multiplier:1,channel:nil,resetValue:draft.duration) { value in
                            var next = settings
                            next.setFraction(value/draft.duration,end:true,duration:draft.duration)
                            panZoomEndSelected = true; updatePanZoom(next)
                        }
                        Text("기존 키가 없는 구간 앞뒤에서는 A/B 구도를 유지합니다.").font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }.padding(12)
                }
            }
        }.background(AppTheme.surface).accessibilityIdentifier("editor.panZoom")
    }

    var motionEditorHeader: some View {
        EditorWorkspaceHeader(title: "키프레임 편집",
            subtitle: (motionDraft?.label ?? "") + (motionAutoKeyEnabled ? " · 자동 추가 켜짐" : " · 자동 추가 꺼짐")) {
            EditorHeaderActionButton(.cancel, label: "키프레임 변경 취소") { finishMotionEditor(save: false) }
        } trailing: {
            EditorHeaderActionButton(.confirm, label: "키프레임 변경 확정") { finishMotionEditor(save: true) }
        }
    }

    var motionQuickControls: some View {
        HStack(spacing: 4) {
            Button { navigateMotionKey(previous: true) } label: {
                Image(systemName: "backward.end.fill").frame(width: 34,height: 44)
            }.disabled(!hasMotionKey(previous: true) || motionPlayAfterBuild).accessibilityLabel("이전 키프레임")
            Button { navigateMotionKey(previous: false) } label: {
                Image(systemName: "forward.end.fill").frame(width: 34,height: 44)
            }.disabled(!hasMotionKey(previous: false) || motionPlayAfterBuild).accessibilityLabel("다음 키프레임")
            Spacer(minLength: 0)
            motionDraftHistoryButtons

        }.buttonStyle(.plain).padding(.horizontal, 8)
    }

    func motionDetailLayout(size: CGSize) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        return EditorResizableSplit(size: size,
            storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: "키프레임 상세 편집 영역",
            save: { saveSharedDetailFraction($0, landscape: landscape) }, preview: AnyView(motionDetailPreview), panel: panZoomSettings == nil ? AnyView(motionDetailPanel) : AnyView(panZoomPanel))
            .modifier(MotionTemplateConfirmation(show: $motionPresetConfirm,
                cancel: { motionPendingPreset = nil },
                apply: {
                    guard let preset = motionPendingPreset else { return }
                    motionPendingPreset = nil; applyMotionPreset(preset)
                }))
    }

    func motionDetailTimelineKeyTimes(_ draft: VisualMotionDraft) -> [Double] {
        if let settings = panZoomSettings { return settings.endpointTimelineTimes(in:draft) }
        return draft.times.map { draft.globalTime($0) }
    }

    var motionDetailPreview: some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity,maxHeight: .infinity)
            if let draft = motionDraft {
                EditorSelectionTimeStrip(range: draft.timelineRange, time: playhead,
                    keys: motionDetailTimelineKeyTimes(draft), snapEnabled: keyframeSnapEnabled, snapStrength: keyframeSnapStrength,
                    onScrub: { scrubMotionDetail(to: $0) },
                    onScrubCancelled: {
                        if scrubStart != nil { finishMotionDetailScrub(at: playhead) }
                    },
                    onSeek: { finishMotionDetailScrub(at: $0) })
                    .disabled(motionPlayAfterBuild)
            }
            motionDetailTransport
        }.background(AppTheme.background)
    }

    var motionDetailTransport: some View {
        HStack(spacing: 5) {
            Text(playhead.timeLabel).font(.system(size: 11,weight: .medium,design: .monospaced))
            Spacer(minLength: 0)
            Button { motionSeek(playhead-motionFrameDuration) } label: {
                Image(systemName: "backward.frame.fill").frame(width: 36,height: 40)
            }.disabled(motionPlayAfterBuild || wantsPlayback)
            Button { toggleMotionPlayback() } label: {
                Image(systemName: wantsPlayback ? "pause.fill" : "play.fill")
                    .frame(width: 44,height: 40).foregroundStyle(AppTheme.accent)
            }.disabled(previewLoading || previewError != nil || motionPlayAfterBuild)
            Button { motionSeek(playhead+motionFrameDuration) } label: {
                Image(systemName: "forward.frame.fill").frame(width: 36,height: 40)
            }.disabled(motionPlayAfterBuild || wantsPlayback)
            if panZoomSettings == nil, let draft = motionDraft { contextualMotionButton(draft) }
        }.padding(.horizontal,8).padding(.top, 8).buttonStyle(.plain).background(AppTheme.surface)
    }

    var motionDetailPanel: some View {
        VStack(spacing: 0) {
            motionEditorHeader
            motionQuickControls
            HStack(spacing: 4) {
                fxTabButton("속성 조절",icon:"slider.horizontal.3",active:motionTab == "속성 조절") { motionTab = "속성 조절" }
                fxTabButton("키프레임",icon:"diamond",active:motionTab == "키프레임") { motionTab = "키프레임" }
                fxTabButton("곡선",icon:"chart.line.uptrend.xyaxis",active:motionTab == "곡선") { motionTab = "곡선" }
            }.padding(.horizontal, 8).padding(.bottom, 5)
            Divider()
            ScrollView(.vertical) {
                VStack(alignment: .leading,spacing: 12) {
                    if motionTab == "속성 조절" { motionTransformControls }
                    else if motionTab == "곡선" { motionCurveControls }
                    else { motionPropertyWorkspace }
                }.padding(12).frame(maxWidth: .infinity,alignment: .leading)
            }.scrollIndicators(.visible).frame(maxHeight: .infinity)
                .id(motionTab)
        }.background(AppTheme.surface)
            .onChange(of: motionTab) { _, _ in motionEditingBezier = false }
            .onChange(of: motionCurrentKey) { _, _ in motionEditingBezier = false }
            .onChange(of: motionChannel) { _, _ in motionEditingBezier = false }
            .onChange(of: motionSelectedSegmentEasing) { _, _ in motionEditingBezier = false }
    }

    func hasMotionKey(previous: Bool) -> Bool {
        guard let draft = motionDraft else { return false }
        let time = motionCurrentKey ?? (draft.origin+(playhead-draft.timelineStart)*draft.rate)
        return draft.times.contains { previous ? $0 < time-0.000001 : $0 > time+0.000001 }
    }
    func navigateMotionKey(previous: Bool) {
        guard let draft = motionDraft else { return }
        let time = motionCurrentKey ?? (draft.origin+(playhead-draft.timelineStart)*draft.rate)
        let target = previous ? draft.times.last(where:{$0 < time-0.000001}) : draft.times.first(where:{$0 > time+0.000001})
        if let target { motionSelectKey(target) }
    }

    var motionTransformControls: some View {
        let value = motionValue
        return VStack(spacing:10) {
            Toggle("키프레임 자동 추가",isOn: $motionAutoKeyEnabled)
                .font(.system(size: 14, weight: .medium)).tint(AppTheme.accent)
            Text(motionAutoKeyEnabled
                 ? "위치나 크기 등 속성을 변경하면 현재 시간에 키프레임이 자동으로 추가됩니다."
                 : "새 키는 자동으로 추가되지 않습니다. 마름모를 눌러 키를 만든 후 값을 조절하세요.")
                .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let message = motionManageMessage { Text(message).font(.caption2).foregroundStyle(AppTheme.secondaryText) }
            HStack {
                Button(motionCopiedValue == nil ? "현재 값 복사" : "다시 복사", systemImage: "doc.on.doc") { copyCurrentMotionValues() }
                    .disabled(!motionCursorInRange || wantsPlayback || motionPlayAfterBuild)
                Button("현재 값 붙여넣기", systemImage: "doc.on.clipboard") { pasteCurrentMotionValues() }
                    .disabled(motionCopiedValue == nil || !motionCanEdit)
            }.font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered)
            if let message = motionCopyMessage {
                Text(message).font(.caption).foregroundStyle(AppTheme.secondaryText)
                    .accessibilityIdentifier("editor.motion.copyFeedback")
            }
            Text("위치: 화면 중앙 0% · 화면 너비/높이 기준 ±150%")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            if let draft = motionDraft, case .main = draft.target, !draft.tracks.hasIndependentPosition {
                DisclosureGroup("고급 위치 설정") {
                    Button("가로·세로 위치 개별 제어", systemImage: "arrow.left.and.right") {
                        separateMainMotionAxes()
                    }.buttonStyle(.bordered).disabled(!motionCanEdit)
                    Text("X와 Y의 키 시간과 보간을 각각 지정할 때만 사용합니다. 일반 위치 이동에는 필요 없습니다.").font(.caption2).foregroundStyle(AppTheme.secondaryText)
                }
            }
            if motionDraft?.tracks.hasIndependentPosition == true {
                Text("가로·세로 독립 제어 중").font(.caption2).foregroundStyle(AppTheme.accent)
                motionPositionSlider("가로 위치", value: value.position.x, channel: .positionX) {
                    changeMotion(.positionX,point:CGPoint(x:$0,y:0))
                }
                motionPositionSlider("세로 위치", value: value.position.y, channel: .positionY) {
                    changeMotion(.positionY,point:CGPoint(x:$0,y:0))
                }
            } else {
                motionPositionSlider("가로 위치", value: value.position.x, channel: .position) {
                    changeMotion(.position,point:CGPoint(x:$0,y:motionValue.position.y))
                }
                motionPositionSlider("세로 위치", value: value.position.y, channel: .position) {
                    changeMotion(.position,point:CGPoint(x:motionValue.position.x,y:$0))
                }
            }
            HStack {
                Spacer()
                Button("화면 중앙으로 이동") { changeMotion(.position,point:CGPoint(x:0.5,y:0.5)) }
                    .font(.system(size: 12, weight: .semibold)).disabled(!motionCanEdit)
                    .foregroundStyle(AppTheme.accent)
            }
            motionSlider("크기",value:value.scale,range:motionScaleRange,format:"%.0f%%",multiplier:100,channel:.scale) {
                changeMotion(.scale,point:CGPoint(x:$0,y:0))
            }
            motionSlider("회전",value:value.rotation,range:-360...360,format:"%.0f°",channel:.rotation) {
                changeMotion(.rotation,point:CGPoint(x:$0,y:0))
            }
            motionSlider("불투명도",value:value.opacity,range:0...1,format:"%.0f%%",multiplier:100,channel:.opacity) {
                changeMotion(.opacity,point:CGPoint(x:$0,y:0))
            }
            Divider()
            Text("가로·세로 배율 및 앵커").font(.system(size:13,weight:.bold))
            Text("앵커 X/Y는 확대·회전의 기준점입니다. 미리보기의 십자(기본 50%, 50%)로 확인하세요.")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            ForEach(VisualMotionChannel.extraTransformChannels, id: \.self) { channel in
                motionSlider(channel.title,value:value.scalar(channel),range:channel.scalarRange,format:"%.0f%%",multiplier:100,channel:channel) {
                    changeMotion(channel,point:CGPoint(x:$0,y:0))
                }
            }
            if motionAllowedChannels.contains(where: { VisualMotionChannel.clipPropertyChannels.contains($0) || VisualMotionChannel.textPropertyChannels.contains($0) }) {
                Divider()
                Text("세부 속성").font(.system(size:13,weight:.bold))
                ForEach(motionAllowedChannels.filter { VisualMotionChannel.clipPropertyChannels.contains($0) || VisualMotionChannel.textPropertyChannels.contains($0) }, id: \.self) { channel in
                    motionSlider(channel.title,value:value.scalar(channel),range:channel.scalarRange,format:"%.2f",channel:channel) {
                        changeMotion(channel,point:CGPoint(x:$0,y:0))
                    }
                }
            }
            if motionAllowedChannels.contains(where: { $0.isColor }) {
                Divider()
                Text("색상 보정").font(.system(size:13,weight:.bold))
                ForEach(motionAllowedChannels.filter { $0.isColor }, id: \.self) { channel in
                    motionSlider(channel.title, value: motionValue.colorValues[channel.rawValue] ?? channel.defaultScalar,
                        range: channel.scalarRange, format: "%.2f", channel: channel) {
                        changeMotion(channel, point: CGPoint(x: $0, y: 0))
                    }
                }
            }
        }
    }

    func motionPositionSlider(_ label: String, value: Double, channel: VisualMotionChannel?,
                              change: @escaping (Double) -> Void) -> some View {
        motionSlider(label, value: EditorPositionCoordinates.offset(value), range: EditorPositionCoordinates.offsetRange,
                     format: "%.0f%%", multiplier: 100, channel: channel, resetValue: 0) {
            change(EditorPositionCoordinates.stored($0))
        }
    }

    func motionSlider(_ label: String,value: Double,range: ClosedRange<Double>,format: String,multiplier: Double = 1,
                              channel: VisualMotionChannel? = nil, resetValue: Double? = nil, change: @escaping (Double)->Void) -> some View {
        VStack(spacing:2) {
            HStack {
                if let channel {
                    motionChannelKeyButton(channel)
                }
                Text(label).font(.system(size:14,weight:.medium))
                Spacer()
                EditorNumericValueButton(label: label, value: value, range: range, format: format,
                    multiplier: multiplier,resetValue: resetValue ?? channel?.keyframeResetValue ?? 0,onChange: change).disabled(!motionCanEdit)
            }
            Slider(value:Binding(get:{ min(range.upperBound,max(range.lowerBound,value)) },set:change),in:range)
                .tint(AppTheme.accent).disabled(!motionCanEdit).frame(minHeight: 36).accessibilityLabel(label)
        }
    }

    var motionCurveSegments: [(VisualMotionChannel, MotionPoint)] {
        guard let draft = motionDraft, let key = motionCurrentKey else { return [] }
        return (motionChannel.map { [$0] } ?? motionAllowedChannels).compactMap { channel in
            guard let points = draft.tracks[channel],
                  let index = points.firstIndex(where: { abs($0.time-key) < 0.000001 }),
                  index+1 < points.count else { return nil }
            return (channel, points[index])
        }
    }

    var motionSelectedSegmentEasing: String? {
        let ids = Set(motionCurveSegments.map { MotionInterpolation.parts($0.1.easing).temporal })
        return ids.count == 1 ? ids.first : nil
    }

    var motionCurveControls: some View {
        let choices = [("linear","선형"),("easeIn","가속"),("easeOut","감속"),("easeInOut","부드럽게"),("hold","유지"),("bounce","바운스"),("elastic","탄성"),("overshoot","오버슈트")]
        return VStack(alignment:.leading,spacing:9) {
            Text(motionCurrentKey == nil ? "마름모를 선택해 주세요" : "선택한 키 → 다음 키").font(.system(size:13,weight:.bold))
            Text("이 키에서 다음 키로 이동하는 방식을 정합니다.").font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:90))],spacing:6) {
                ForEach(choices,id:\.0) { id,title in
                    let active = motionSelectedSegmentEasing == id
                    Button { setMotionEasing(id) } label: {
                        VStack(spacing:4) {
                            GeometryReader { geo in
                                Path { path in
                                    let w = geo.size.width,h = geo.size.height
                                    path.move(to:CGPoint(x:3,y:h-3))
                                    for step in 1...24 {
                                        let t = Double(step)/24
                                        let y = MotionInterpolation.progress(id, at: t)
                                        path.addLine(to:CGPoint(x:3+(w-6)*t,y:h-3-(h-6)*y))
                                    }
                                }.stroke(active ? AppTheme.accent : AppTheme.secondaryText,style:StrokeStyle(lineWidth:2,lineCap:.round))
                            }.frame(height:35)
                            Text(title).font(.system(size:11,weight:.semibold))
                        }.padding(8).background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
                            .overlay { RoundedRectangle(cornerRadius:8).strokeBorder(active ? AppTheme.accent : AppTheme.line,lineWidth:active ? 2 : 1) }
                    }.buttonStyle(.plain).disabled(!motionCanEdit || motionCurveSegments.isEmpty)
                }
            }
            motionCustomCurveControls
        }
    }

    // MARK: - 화면 전환 스튜디오
}


extension EditorView {
    func motionChannelKeyButton(_ channel: VisualMotionChannel) -> some View {
        let key = motionDraft?.key(at: playhead, frameDuration: motionFrameDuration, channel: channel)
        return Button {
            guard motionCanEdit, var draft = motionDraft else { return }
            motionChannel = channel
            if let key {
                draft.tracks.remove(channel, at: key)
                motionKeySelection.remove(MotionKeyReference(channel: channel, time: key))
            } else {
                let time = draft.snappedStorageTime(playhead, frameDuration: motionFrameDuration)
                let point = channel.point(draft.value(at: draft.globalTime(time)))
                draft.tracks.set(channel, time: time, point: point, anchor: time, initial: point)
                motionKeySelection = [MotionKeyReference(channel: channel, time: time)]
                playhead = draft.globalTime(time)
            }
            if [.position, .positionX, .positionY, .scale].contains(channel) { draft.panRange = nil }
            replaceMotionDraft(draft); updateMotionStill()
        } label: {
            Image(systemName: key == nil ? "diamond" : "diamond.fill")
                .foregroundStyle(key == nil ? AppTheme.secondaryText : AppTheme.accent)
                .frame(width: 30, height: 30)
        }.buttonStyle(.plain).disabled(!motionCanEdit)
            .accessibilityLabel(channel.title + (key == nil ? " 키 추가" : " 키 삭제"))
    }

    var motionPropertyWorkspace: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("속성별 키프레임").font(.system(size: 13, weight: .bold))
                Spacer()
                Button(motionMultiSelect ? "다중 선택 중" : "다중 선택") {
                    motionMultiSelect.toggle()
                    if !motionMultiSelect { motionKeySelection.removeAll() }
                }.font(.caption).foregroundStyle(AppTheme.accent)
                Button("전체 선택") {
                    guard let draft = motionDraft else { return }
                    motionKeySelection = Set(motionAllowedChannels.flatMap { channel in
                        draft.tracks.times(for: channel, in: draft.storageRange).map { MotionKeyReference(channel: channel, time: $0) }
                    })
                    motionMultiSelect = true
                }.font(.caption)
            }
            if let draft = motionDraft {
                ForEach(motionAllowedChannels, id: \.self) { channel in
                    motionPropertyLane(channel, draft: draft)
                }
            }
            Text("마름모를 탭해 선택하고 좌우로 드래그해 시간을 조절합니다. 다중 선택 중에는 선택된 키 전체가 이동합니다.")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            motionBatchControls
            Button("클립의 키프레임 전체 초기화",systemImage:"arrow.counterclockwise") { motionResetConfirm = true }
                .font(.caption).foregroundStyle(.red).disabled(!motionCanEdit)
                .confirmationDialog("이 클립의 키프레임을 초기화할까요?",isPresented:$motionResetConfirm,titleVisibility:.visible) {
                    Button("초기화",role:.destructive) { resetMotion() }
                    Button("취소",role:.cancel) {}
                }
        }
    }

    func motionPropertyLane(_ channel: VisualMotionChannel, draft: VisualMotionDraft) -> some View {
        let keys = draft.tracks.times(for: channel, in: draft.storageRange)
        return HStack(spacing: 5) {
            motionChannelKeyButton(channel)
            Button {
                motionChannel = channel
            } label: {
                Text(channel.title).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(motionChannel == channel ? AppTheme.accent : AppTheme.primaryText)
                    .lineLimit(1).frame(width: 58, alignment: .leading)
            }.buttonStyle(.plain)
            GeometryReader { geo in
                let span = max(0.000001, draft.storageRange.upperBound-draft.storageRange.lowerBound)
                let width = max(1, geo.size.width-16)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5).fill(AppTheme.elevated)
                    Rectangle().fill(AppTheme.line).frame(height: 1)
                    let fraction = min(1,max(0,(draft.storageTime(playhead)-draft.storageRange.lowerBound)/span))
                    Rectangle().fill(AppTheme.accent.opacity(0.65)).frame(width: 1)
                        .position(x: 8+width*fraction,y: geo.size.height/2).allowsHitTesting(false)
                    ForEach(keys,id: \.self) { time in
                        let key = MotionKeyReference(channel: channel, time: time)
                        let selected = motionKeySelection.contains(key)
                        Image(systemName: selected ? "diamond.fill" : "diamond")
                            .font(.system(size: 12,weight: .bold))
                            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                            .frame(width: 28,height: 40).contentShape(Rectangle())
                            .position(x: 8+width*(time-draft.storageRange.lowerBound)/span,y: geo.size.height/2)
                            .onTapGesture {
                                motionChannel = channel
                                if motionMultiSelect {
                                    if selected { motionKeySelection.remove(key) } else { motionKeySelection.insert(key) }
                                } else { motionKeySelection = [key] }
                                motionSelectKey(time)
                            }
                            .gesture(DragGesture(minimumDistance: 10).onEnded { event in
                                guard abs(event.translation.width) > abs(event.translation.height) else { return }
                                motionChannel = channel
                                if !motionKeySelection.contains(key) { motionKeySelection = [key] }
                                moveSelectedMotionKeys(by: Double(event.translation.width/width)*span/draft.rate)
                            })
                            .accessibilityLabel(channel.title + String(format: " %.2f초",draft.globalTime(time)))
                    }
                }.clipped()
            }.frame(height: 44)
        }
    }

    var motionActiveSelection: Set<MotionKeyReference> {
        if !motionKeySelection.isEmpty { return motionKeySelection }
        guard let draft = motionDraft else { return [] }
        let channels = motionChannel.map { [$0] } ?? motionAllowedChannels
        return Set(channels.compactMap { channel in
            draft.key(at: playhead, frameDuration: motionFrameDuration, channel: channel).map {
                MotionKeyReference(channel: channel, time: $0)
            }
        })
    }

    func moveSelectedMotionKeys(by seconds: Double) {
        guard motionCanEdit, var draft = motionDraft, seconds.isFinite else { return }
        let keys = motionActiveSelection
        let delta = (seconds/motionFrameDuration).rounded()*motionFrameDuration*draft.rate
        guard abs(delta) > 0.000001 else { return }
        guard draft.tracks.moveSelection(keys, delta: delta, in: draft.storageRange) else {
            motionManageMessage = "클립 범위 밖이거나 같은 속성의 키와 겹칩니다."; return
        }
        draft.panRange = nil
        motionKeySelection = Set(keys.map { MotionKeyReference(channel: $0.channel,time: $0.time+delta) })
        replaceMotionDraft(draft)
        if let first = motionKeySelection.map(\.time).min() { motionSeek(draft.globalTime(first),select:first) }
        motionManageMessage = nil; updateMotionStill()
    }

    func copySelectedMotionKeys() {
        guard let draft = motionDraft,
              let copy = MotionKeyClipboard(tracks: draft.tracks, selection: motionActiveSelection, rate: draft.rate) else { return }
        motionClipboard = copy
        motionManageMessage = "선택한 키프레임을 복사했습니다."
    }

    func pasteMotionKeys(_ clipboard: MotionKeyClipboard, replace: Bool = false, scale: Double = 1, reverse: Bool = false) {
        guard motionCanEdit, var draft = motionDraft else { return }
        let selection = replace ? motionActiveSelection : []
        let start = replace ? (selection.map(\.time).min() ?? draft.storageTime(playhead)) :
            draft.snappedStorageTime(playhead, frameDuration: motionFrameDuration)
        let copy = reverse ? clipboard.reversed() : clipboard
        guard let inserted = draft.tracks.paste(copy, at: start, rate: draft.rate, in: draft.storageRange,
                                               allowed: motionAllowedChannels, scale: scale, replacing: selection) else {
            motionManageMessage = "범위, 속성 호환성 또는 기존 키 충돌을 확인하세요."; return
        }
        draft.panRange = nil; replaceMotionDraft(draft); motionKeySelection = inserted
        motionMultiSelect = true
        motionManageMessage = nil; updateMotionStill()
    }

    func transformSelectedMotionKeys(scale: Double = 1, reverse: Bool = false) {
        guard let draft = motionDraft, let copy = MotionKeyClipboard(tracks: draft.tracks,
            selection: motionActiveSelection, rate: draft.rate) else { return }
        pasteMotionKeys(copy, replace: true, scale: scale, reverse: reverse)
    }

    func repeatSelectedMotionKeys(pingPong: Bool) {
        guard let draft = motionDraft, let copy = MotionKeyClipboard(tracks: draft.tracks,
            selection: motionActiveSelection, rate: draft.rate), copy.duration > 0,
              let last = motionActiveSelection.map(\.time).max() else { return }
        // 같은 프레임 중복을 피하기 위해 다음 합성 프레임부터 반복 구간을 추가합니다.
        let start = last+motionFrameDuration*draft.rate
        guard start <= draft.storageRange.upperBound else { motionManageMessage = "반복할 공간이 없습니다."; return }
        var updated = draft
        guard let inserted = updated.tracks.paste(pingPong ? copy.reversed() : copy, at: start, rate: draft.rate,
            in: draft.storageRange, allowed: motionAllowedChannels) else {
            motionManageMessage = "반복할 공간이 부족하거나 기존 키와 겹칩니다."; return
        }
        updated.panRange = nil; replaceMotionDraft(updated); motionKeySelection = inserted
        motionMultiSelect = true; motionManageMessage = nil; updateMotionStill()
    }

    var motionUserPresets: [MotionUserPreset] {
        (try? JSONDecoder().decode([MotionUserPreset].self,from: motionPresetData)) ?? []
    }

    func saveMotionUserPreset() {
        guard let draft = motionDraft, let copy = MotionKeyClipboard(tracks: draft.tracks,
            selection: motionActiveSelection, rate: draft.rate) else { return }
        let name = motionPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var presets = motionUserPresets
        presets.append(MotionUserPreset(name: String(name.prefix(50)), clipboard: copy))
        if let data = try? JSONEncoder().encode(Array(presets.suffix(50))) { motionPresetData = data; motionPresetName = "" }
    }

    var motionBatchControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("선택된 키 \(motionActiveSelection.count)개").font(.caption).foregroundStyle(AppTheme.secondaryText)
            HStack {
                Button("−1 프레임") { moveSelectedMotionKeys(by: -motionFrameDuration) }
                Button("+1 프레임") { moveSelectedMotionKeys(by: motionFrameDuration) }
                Button("삭제",role: .destructive) {
                    guard motionCanEdit, var draft = motionDraft else { return }
                    draft.tracks.deleteSelection(motionActiveSelection)
                    draft.panRange = nil; replaceMotionDraft(draft); motionKeySelection.removeAll(); updateMotionStill()
                }
            }.buttonStyle(.bordered).disabled(motionActiveSelection.isEmpty || !motionCanEdit)
            HStack {
                Button("키 복사") { copySelectedMotionKeys() }.disabled(motionActiveSelection.isEmpty)
                Button("키 붙여넣기") { if let copy = motionClipboard { pasteMotionKeys(copy) } }
                    .disabled(motionClipboard == nil)
            }.buttonStyle(.bordered)
            HStack {
                Button("시간 반전") { transformSelectedMotionKeys(reverse: true) }
                Button("0.5배 길이") { transformSelectedMotionKeys(scale: 0.5) }
                Button("2배 길이") { transformSelectedMotionKeys(scale: 2) }
            }.buttonStyle(.bordered).disabled(motionActiveSelection.count < 2)
            HStack {
                Text(String(format: "길이 %.2f배", motionTimeScale)).monospacedDigit()
                Slider(value: $motionTimeScale, in: 0.1...4, step: 0.05)
                Button("적용") { transformSelectedMotionKeys(scale: motionTimeScale) }
                    .buttonStyle(.bordered)
            }.disabled(motionActiveSelection.count < 2)
            Toggle("선택 키 구간 반복 재생", isOn: $motionLoopSelection)
                .disabled(motionActiveSelection.map(\.time).min() == motionActiveSelection.map(\.time).max())
            HStack {
                Button("반복 추가") { repeatSelectedMotionKeys(pingPong: false) }
                Button("왕복 추가") { repeatSelectedMotionKeys(pingPong: true) }
            }.buttonStyle(.bordered).disabled(motionActiveSelection.count < 2)
            HStack {
                TextField("프리셋 이름",text: $motionPresetName).textFieldStyle(.roundedBorder)
                Button("저장") { saveMotionUserPreset() }
                    .disabled(motionPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || motionActiveSelection.isEmpty)
            }
            Menu("내 애니메이션 프리셋") {
                ForEach(motionUserPresets) { preset in
                    Button(preset.name) { pasteMotionKeys(preset.clipboard) }
                }
                if !motionUserPresets.isEmpty {
                    Menu("프리셋 삭제") {
                        ForEach(motionUserPresets) { preset in
                            Button(preset.name,role: .destructive) {
                                if let data = try? JSONEncoder().encode(motionUserPresets.filter { $0.id != preset.id }) { motionPresetData = data }
                            }
                        }
                    }
                }
            }.disabled(motionUserPresets.isEmpty)
            if let message = motionManageMessage { Text(message).font(.caption).foregroundStyle(AppTheme.secondaryText) }
        }.font(.system(size: 11,weight: .medium)).tint(AppTheme.accent).disabled(!motionCanEdit)
    }

    var motionCustomCurveControls: some View {
        VStack(alignment: .leading,spacing: 8) {
            Picker("속성",selection: $motionChannel) {
                Text("전체").tag(Optional<VisualMotionChannel>.none)
                ForEach(motionAllowedChannels,id: \.self) { channel in Text(channel.title).tag(Optional(channel)) }
            }
            Picker("그래프",selection: $motionGraphSpeed) {
                Text("값").tag(false); Text("변화율").tag(true)
            }.pickerStyle(.segmented)
            motionSegmentGraph
            Text("현재 보간 곡선 · 사용자 지정 베지어").font(.system(size: 13,weight: .bold))
            if let easing = motionSelectedSegmentEasing {
                if let handles = MotionInterpolation.editableBezier(easing), !motionEditingBezier {
                    motionBezierHandleGraph(handles, editable: false)
                } else {
                    motionActualCurveGraph(easing)
                }
            } else {
                Text(motionCurveSegments.isEmpty ? "다음 키가 있는 시작 키를 선택하세요." : "속성마다 다른 곡선이 적용되어 있습니다. 개별 속성을 선택하세요.")
                    .foregroundStyle(AppTheme.secondaryText)
            }
            if motionEditingBezier {
                Text("사용자 지정 베지어").font(.system(size: 13,weight: .bold))
                motionBezierHandleGraph(motionBezier, editable: true)
                ForEach(0..<4,id: \.self) { index in
                    HStack {
                        Text(["X1","Y1","X2","Y2"][index]).font(.caption)
                        Slider(value: Binding(get: { motionBezier[index] }, set: { motionBezier[index] = $0 }),
                            in: index % 2 == 0 ? 0...1 : -1...2,step: 0.01)
                        Text(String(format: "%.2f",motionBezier[index])).font(.caption.monospacedDigit())
                    }
                }
                HStack {
                    Button("취소") { motionEditingBezier = false }.buttonStyle(.bordered)
                    Button("베지어 적용") {
                        setMotionEasing(MotionInterpolation.bezier(motionBezier[0],motionBezier[1],motionBezier[2],motionBezier[3]))
                    }.buttonStyle(.borderedProminent).disabled(motionCurveSegments.isEmpty || !motionCanEdit)
                }
            } else {
                Button("사용자 지정 베지어 편집") {
                    motionBezier = MotionInterpolation.editableBezier(motionSelectedSegmentEasing) ?? [1.0/3,1.0/3,2.0/3,2.0/3]
                    motionEditingBezier = true
                }.buttonStyle(.bordered).disabled(motionCurveSegments.isEmpty || !motionCanEdit)
                if let easing = motionSelectedSegmentEasing, MotionInterpolation.editableBezier(easing) == nil {
                    Text("이 프리셋은 단일 베지어로 표현할 수 없습니다. 사용자 지정 편집은 선형에서 시작합니다.")
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
            Toggle("미리보기에 이동 경로 표시",isOn: $motionPathVisible)
            if let draft = motionDraft, let key = draft.key(at: playhead,frameDuration: motionFrameDuration,channel:.position),
               let point = draft.tracks.position?.first(where: { abs($0.time-key)<0.000001 }) {
                HStack {
                    Text("공간 곡률").font(.caption)
                    Slider(value: Binding(get: { MotionInterpolation.parts(point.easing).spatial },set: { value in
                        guard motionCanEdit,var updated = motionDraft else { return }
                        updated.tracks.setSegment(.position,at:key,spatial:value)
                        updated.panRange = nil; replaceMotionDraft(updated, group: "spatial:\(key)"); updateMotionStill()
                    }),in:-1...1,step:0.05)
                }
            }
        }.font(.caption).tint(AppTheme.accent)
    }

    func motionActualCurveGraph(_ easing: String) -> some View {
        GeometryReader { geo in
            let samples = (0...120).map { MotionInterpolation.progress(easing, at: Double($0)/120) }
            let lo = min(0,samples.min() ?? 0), hi = max(1,samples.max() ?? 1)
            Path { path in
                for (i,v) in samples.enumerated() {
                    let point = CGPoint(x: 8 + max(1,geo.size.width-16)*Double(i)/120,
                                        y: 8 + max(1,geo.size.height-16)*(hi-v)/max(0.000001,hi-lo))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }.stroke(AppTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }.frame(height: 132).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("선택한 구간의 실제 시간 보간 곡선")
    }

    func motionBezierHandleGraph(_ handles: [Double], editable: Bool) -> some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - 32), h = max(1, geo.size.height - 24)
            let point: (Double, Double) -> CGPoint = { x, y in
                CGPoint(x: 16 + w * x, y: 12 + h * (2 - y) / 3)
            }
            let a = point(0, 0), b = point(1, 1)
            let p1 = point(handles[0], handles[1])
            let p2 = point(handles[2], handles[3])
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: a); path.addLine(to: b)
                    path.move(to: a); path.addLine(to: p1)
                    path.move(to: b); path.addLine(to: p2)
                }.stroke(AppTheme.secondaryText.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                Path { path in
                    path.move(to: a); path.addCurve(to: b, control1: p1, control2: p2)
                }.stroke(AppTheme.accent, lineWidth: 2)
                ForEach(0..<2, id: \.self) { i in
                    Circle().fill(AppTheme.accent).frame(width: 16, height: 16)
                        .padding(10).contentShape(Rectangle())
                        .position(i == 0 ? p1 : p2)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("motionBezierHandles")).onChanged { event in
                            guard editable else { return }
                            motionBezier[i * 2] = min(1, max(0, Double((event.location.x - 16) / w)))
                            motionBezier[i * 2 + 1] = min(2, max(-1, Double(2 - (event.location.y - 12) / h * 3)))
                        })
                        .accessibilityLabel(i == 0 ? "첫 번째 베지어 핸들" : "두 번째 베지어 핸들")
                }
            }.coordinateSpace(name: "motionBezierHandles")
        }.frame(height: 132).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 6))
            .allowsHitTesting(editable)
            .accessibilityHint(editable ? "핸들을 드래그하고 베지어 적용을 누르세요. 아래 슬라이더에서도 조절할 수 있습니다." : "선택한 곡선의 실제 베지어 핸들")
    }

    var motionLoopRange: ClosedRange<Double>? {
        guard motionLoopSelection, let draft = motionDraft,
              let first = motionKeySelection.map(\.time).min(),
              let last = motionKeySelection.map(\.time).max(),
              last - first > 0.08 * draft.rate,
              draft.storageRange.contains(first), draft.storageRange.contains(last) else { return nil }
        return draft.globalTime(first)...draft.globalTime(last)
    }

    var motionSegmentGraph: some View {
        let channel = motionChannel ?? motionCurveSegments.first?.0 ?? .scale
        let points = motionDraft?.tracks[channel] ?? []
        let key = motionDraft?.key(at:playhead,frameDuration:motionFrameDuration,channel:channel)
        let index = points.firstIndex(where: { p in key.map { abs(p.time-$0)<0.000001 } ?? false })
        let values: [Double] = {
            guard let i = index,i+1 < points.count else { return [] }
            let a = points[i],b = points[i+1]
            let samples = (0...60).map { j -> Double in
                let p = MotionInterpolation.sample(from:a,to:b,progress:Double(j)/60)
                return Double(p.x)
            }
            if !motionGraphSpeed { return samples }
            let interval = (b.time-a.time)/max(0.000001,motionDraft?.rate ?? 1)/60
            guard interval > 0 else { return [] }
            return zip(samples.dropFirst(),samples).map { ($0.0-$0.1)/interval }
        }()
        return VStack(alignment:.leading,spacing:3) {
            Text(channel.title + (motionGraphSpeed ? " · 초당 변화율" : " · 속성값")).font(.caption)
            if values.count > 1 {
                Canvas { ctx,size in
                    let lo = values.min() ?? 0, hi = values.max() ?? 1
                    let range = max(0.000001,hi-lo)
                    var path = Path()
                    for (i,v) in values.enumerated() {
                        let p = CGPoint(x: 5+(size.width-10)*Double(i)/Double(values.count-1),
                                        y: size.height-5-(size.height-10)*(v-lo)/range)
                        if i == 0 { path.move(to:p) } else { path.addLine(to:p) }
                    }
                    ctx.stroke(path,with:.color(AppTheme.accent),lineWidth:2)
                }.frame(height:150).background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:6))
                HStack {
                    Text(String(format:"최소 %.2f",values.min() ?? 0)); Spacer()
                    Text(String(format:"최대 %.2f",values.max() ?? 0))
                }.font(.caption2)
            } else { Text("다음 키가 있는 속성의 시작 키를 선택하세요.").font(.caption2).foregroundStyle(AppTheme.secondaryText) }
        }
    }

    func motionPathOverlay(_ draft: VisualMotionDraft,size: CGSize) -> some View {
        let points: [MotionPoint]
        if draft.tracks.hasIndependentPosition {
            let times = Array(Set((draft.tracks.times(for: .positionX, in: draft.storageRange) +
                draft.tracks.times(for: .positionY, in: draft.storageRange)))).sorted()
            points = times.map { time in
                let p = draft.value(at: draft.globalTime(time)).position
                return MotionPoint(time: time, x: p.x, y: p.y)
            }
        } else {
            points = (draft.tracks.position ?? []).filter { draft.storageRange.contains($0.time) }
        }
        return Canvas { ctx,_ in
            guard points.count > 1 else { return }
            var path = Path()
            func pixel(_ point: CGPoint) -> CGPoint { CGPoint(x:point.x*size.width,y:point.y*size.height) }
            path.move(to:pixel(CGPoint(x:points[0].x,y:points[0].y)))
            for (a,b) in zip(points,points.dropFirst()) {
                for i in 1...24 {
                    let fraction = Double(i)/24
                    let point = draft.tracks.hasIndependentPosition
                        ? draft.value(at: draft.globalTime(a.time + (b.time-a.time)*fraction)).position
                        : MotionInterpolation.sample(from:a,to:b,progress:fraction)
                    path.addLine(to: pixel(point))
                }
            }
            ctx.stroke(path,with:.color(AppTheme.accent),style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
            for p in points {
                let center = pixel(CGPoint(x:p.x,y:p.y))
                ctx.fill(Path(ellipseIn:CGRect(x:center.x-4,y:center.y-4,width:8,height:8)),with:.color(AppTheme.accent))
            }
        }.frame(width:size.width,height:size.height)
    }
}


private struct MotionTemplateConfirmation: ViewModifier {
    @Binding var show: Bool
    let cancel: () -> Void
    let apply: () -> Void
    func body(content: Content) -> some View {
        content.alert("기존 위치·크기 키프레임을 바꿀까요?",isPresented: $show) {
            Button("취소",role: .cancel,action: cancel)
            Button("템플릿 적용",role: .destructive,action: apply)
        } message: {
            Text("선택한 영상 전체의 위치와 크기만 바꿉니다. 회전·불투명도와 다른 클립은 유지됩니다.")
        }
    }
}
