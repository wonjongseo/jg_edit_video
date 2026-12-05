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

// 설정이 필요한 컨텍스트 도구는 공통 상세 패널로 이동합니다.
enum ContextualLayerOption: String {
    case transform = "변형", rotation = "회전", opacity = "불투명도", spacing = "자간·행간"
    case speech = "음성 생성", tracking = "피사체 추적", timing = "표시 시간"
}

// 편집 상태는 EditorView가 단일 소유하며 기능별 메서드만 분리합니다.
extension EditorView {
    func chooseTool(_ title: String) {
        if title == "경계선" { showCanvasBoundary.toggle(); return }
        let previousRoute = captureToolReturnRoute()
        discardMainClipRotationDraft()
        finishMotionEditor(save:true)
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        contextualMoreTrack = nil
        // 선택과 편집은 독립적입니다. 전체 '영상 레이어'는 계속 추가/레이아웃/관리 진입점입니다.
        if title == "자르기", let id = pipSelection, selectedTrack == .pip(id),
           project.videoLayers?.contains(where: { $0.id == id }) == true {
            activeTool = "영상 레이어"; inspectorOpen = true
            return
        }
        if title == "텍스트" {
            audioTimelineTool = nil; audioSpeedDraft = nil; audioFadeDraft = nil
            audioRevealTrackID = nil
            selectedClipID = nil; selectedTrack = nil; overlaySelection = nil; pipSelection = nil
            activeTool = "텍스트"; inspectorOpen = true
            return
        }
        if title == "스티커" { beginStickerMode(nil); return }
        if title == "오디오" { beginAudioMode(); return }
        if ["캔버스", "효과", "필터"].contains(title) {
            globalToolReturn = previousRoute
            if title == "캔버스" { beginCanvasMode() }
            else if title == "효과" { beginEffectMode() }
            else { beginColorMode() }
            if !canvasMode && effectDraft == nil && colorDraft == nil { returnFromMainClipGlobalTool() }
            return
        }
        audioFadeDraft = nil
        audioTimelineTool = nil; audioSpeedDraft = nil
        if title == "영상 레이어" {
            // 전체 도구는 항상 추가/레이아웃/관리의 진입점입니다.
            // PIP 자체는 타임라인에서 선택할 때만 컨텍스트 편집 메뉴를 엽니다.
            pipSelection = nil; selectedTrack = nil; overlaySelection = nil
            selectedClipID = nil
        }
        activeTool = title
        inspectorOpen = true
        if ["자르기", "캔버스", "효과", "필터"].contains(title) {
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            if selectedClip == nil {
                selectedClipID = editorProject.mainClipIndex.clip(at: playhead)?.id ?? project.clips.last?.id
            }
            if title == "자르기", selectedClip != nil { mainClipTool = .actions }
        } else if title == "텍스트" || title == "스티커" {
            if let item = project.canvasOverlays.last(where: { ($0.text != nil) == (title == "텍스트") && $0.interval(duration: project.duration).contains(playhead) }) {
                overlaySelection = item.id; selectedTrack = .overlay(item.id); pipSelection = nil
            } else { overlaySelection = nil }
        }
    }

    func trackOverlay(_ item: CanvasOverlay, boxSize: Double) {
        guard !trackingOverlay, item.locked != true else { return }
        let interval = item.interval(duration: project.duration)
        let start = max(interval.lowerBound, playhead)
        guard interval.upperBound > start + 0.05 else { return }
        let snapshot = project
        let initial = MotionPoint.position(item.motion, at: start, fallback: CGPoint(x: item.x, y: item.y))
        pausePlayback(); trackingOverlay = true
        Task {
            defer { trackingOverlay = false }
            do {
                var scene = snapshot
                scene.videoLayers = scene.videoLayers?.map { layer in var copy = layer; copy.hidden = true; return copy }
                let composition = try await CompositionBuilder.make(project: scene, library: library, quality: .p480)
                let positions = try await Task.detached(priority: .userInitiated) {
                    try ObjectTracker.positions(asset: composition.composition, videoComposition: composition.videoComposition,
                                                from: start, to: interval.upperBound, center: initial, boxSize: boxSize)
                }.value
                guard project.id == snapshot.id, project.clips == snapshot.clips, project.canvas == snapshot.canvas,
                      let index = project.overlays?.firstIndex(where: { $0.id == item.id }), project.overlays?[index] == item else { throw ObjectTrackingError.changed }
                pushUndo()
                let old = (item.motion ?? []).filter { $0.time < start || $0.time > interval.upperBound }
                if item.visualTracks.hasIndependentPosition {
                    var tracks = item.visualTracks
                    for channel in [VisualMotionChannel.positionX, .positionY] {
                        tracks[channel] = (tracks[channel] ?? []).filter { $0.time < start || $0.time > interval.upperBound } + positions.map {
                            MotionPoint(time: $0.time, x: channel == .positionX ? $0.x : $0.y, y: 0, easing: $0.easing)
                        }
                    }
                    project.overlays?[index].visualTracks = tracks
                } else { project.overlays?[index].motion = (old + positions).sorted { $0.time < $1.time } }
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
        }
    }

    func trackVideoLayer(_ layer: VideoLayer, boxSize: Double) {
        guard !trackingOverlay, layer.locked != true, previewCanvas.width > 0, previewCanvas.height > 0 else { return }
        let start = max(layer.start, playhead)
        let end = min(project.duration, layer.start + layer.clip.duration)
        guard end > start + 0.05 else { return }
        let snapshot = project
        let index = (project.videoLayers ?? []).firstIndex(where: { $0.id == layer.id }) ?? 0
        let size = layer.fittedSize(in: previewCanvas, source: pipSizes[layer.id] ?? CGSize(width: 1, height: 1))
        let initial = layer.position(index: index, in: previewCanvas, size: size, at: start)
        pausePlayback(); trackingOverlay = true
        Task {
            defer { trackingOverlay = false }
            do {
                var scene = snapshot
                scene.videoLayers = scene.videoLayers?.map { item in var copy = item; copy.hidden = true; return copy }
                let composition = try await CompositionBuilder.make(project: scene, library: library, quality: .p480)
                let positions = try await Task.detached(priority: .userInitiated) {
                    try ObjectTracker.positions(asset: composition.composition, videoComposition: composition.videoComposition, from: start, to: end, center: initial, boxSize: boxSize)
                }.value
                guard project.id == snapshot.id, project.clips == snapshot.clips, project.canvas == snapshot.canvas,
                      let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }), project.videoLayers?[index] == layer else { throw ObjectTrackingError.changed }
                pushUndo()
                let old = (layer.motion ?? []).filter { $0.time < start - layer.start || $0.time > end - layer.start }
                let relative = positions.map { MotionPoint(time: $0.time - layer.start, x: $0.x, y: $0.y, easing: $0.easing) }
                if layer.visualTracks.hasIndependentPosition {
                    var tracks = layer.visualTracks
                    for channel in [VisualMotionChannel.positionX, .positionY] {
                        tracks[channel] = (tracks[channel] ?? []).filter { $0.time < start - layer.start || $0.time > end - layer.start } + relative.map {
                            MotionPoint(time: $0.time, x: channel == .positionX ? $0.x : $0.y, y: 0, easing: $0.easing)
                        }
                    }
                    project.videoLayers?[index].visualTracks = tracks
                } else { project.videoLayers?[index].motion = (old + relative).sorted { $0.time < $1.time } }
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
        }
    }

    func generateSpeech(for item: CanvasOverlay, language: String) {
        guard !generatingSpeech, let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let projectID = project.id
        let start = min(max(0, item.visibleFrom ?? playhead), project.duration)
        guard start < project.duration else { return }
        let name = "speech_\(UUID().uuidString).caf"
        let destination = library.projectFile(name, projectID: projectID)
        pausePlayback(); generatingSpeech = true
        Task {
            defer { generatingSpeech = false }
            do {
                let writer = SpeechFileWriter()
                try await writer.render(text: text, language: language, destination: destination)
                guard project.id == projectID else { try? FileManager.default.removeItem(at: destination); return }
                addCue(AudioCue(file: name, label: "음성 내레이션", start: start, kind: "voice"))
            } catch {
                try? FileManager.default.removeItem(at: destination)
                importError = error.localizedDescription
            }
        }
    }

    func openSubtitleTranslation(selection: Set<UUID> = [], replacementGroup: SubtitleTranslationGroup? = nil) {
        guard !generatingCaptions, !overlayDraftMode else { return }
        guard SubtitleTranslationSupport.isAvailable else {
            showEditorSnackbar(SubtitleTranslationSupport.unavailableReason, icon: "info.circle")
            return
        }
        pausePlayback()
        subtitleReplacementGroup = replacementGroup
        subtitleTranslationSelection = selection
        showSubtitleTranslation = true
    }

    // 언어 선택만으로 편집 이력이나 미리보기 합성을 변경하지 않습니다.
    func rememberSubtitleTranslationLanguages(_ settings: SubtitleTranslationLanguageSettings) {
        guard project.subtitleTranslationLanguages != settings else { return }
        project.subtitleTranslationLanguages = settings
        persist()
    }

    func applyTranslatedCaptions(original: [CanvasOverlay], translated: [String], options: SubtitleTranslationOptions) -> Bool {
        let updated: [CanvasOverlay]?
        if let group = subtitleReplacementGroup {
            updated = SubtitleGroupPolicy.replacing(group: group, original: original, translated: translated,
                language: options.language, in: project.canvasOverlays, duration: project.duration)
        } else {
            updated = SubtitleTranslationPolicy.applying(original: original, translated: translated,
                to: project.canvasOverlays, options: options, rows: project.textTimelineRows)
        }
        guard let overlays = updated else { return false }
        guard overlays != project.canvasOverlays else { return true }
        let existingIDs = Set(project.canvasOverlays.map(\.id))
        let next = overlays.map { item in
            guard !existingIDs.contains(item.id), item.textBoxWidth == nil || item.textBoxHeight == nil else { return item }
            return initializeTextBox(item)
        }
        guard commitSubtitleOverlays(next) else { return false }
        if !library.historySaveFailed {
            showEditorSnackbar(FrameLocalization.format("자막 %lld개 번역 적용", translated.count), icon: "character.bubble")
        }
        return true
    }

    // 프로젝트 인덱스 실패 시 새 자막과 Undo/Redo를 모두 되돌립니다.
    // 기록 파일만 실패한 경우 인덱스는 이미 저장되므로 편집 결과를 보존하고 재시도를 안내합니다.
    private func commitSubtitleOverlays(_ next: [CanvasOverlay]) -> Bool {
        guard next != project.canvasOverlays else { return true }
        let before = project, beforeUndo = history, beforeRedo = redoHistory
        pausePlayback(); pushUndo()
        project.overlays = next
        let saved = persist()
        if !saved && library.indexSaveFailed {
            project = before; history = beforeUndo; redoHistory = beforeRedo
            refreshPreview()
            return false
        }
        if !saved { showEditorSnackbar("저장 실패 · 재시도", icon: "exclamationmark.triangle") }
        refreshPreview()
        return true
    }

    func openSubtitleGroups(groupID: UUID? = nil) {
        guard !generatingCaptions, !overlayDraftMode, motionDraft == nil, advancedTask == nil, !showExport else { return }
        pausePlayback()
        initialSubtitleGroupID = groupID
        showSubtitleGroups = true
    }

    func applySubtitleGroupAction(_ group: SubtitleTranslationGroup, _ action: SubtitleGroupAction) -> Bool {
        guard let next = SubtitleGroupPolicy.applying(action, group: group, to: project.canvasOverlays,
                                                       duration: project.duration) else { return false }
        guard commitSubtitleOverlays(next) else { return false }
        // 삭제/숨김으로 선택 대상이 사라졌을 때만 기존 선택을 정리합니다.
        if let selected = overlaySelection,
           !next.contains(where: { $0.id == selected && $0.hidden != true }) { clearTimelineSelection() }
        return true
    }

    func requestSubtitleGroupRetranslation(_ group: SubtitleTranslationGroup) -> Bool {
        guard SubtitleTranslationSupport.isAvailable,
              SubtitleTranslationGroup.groups(project.canvasOverlays, duration: project.duration)
                    .first(where: { $0.id == group.id }) == group,
              group.retranslationSources(in: project.canvasOverlays, duration: project.duration) != nil else { return false }
        pendingSubtitleRetranslationGroup = group
        showSubtitleGroups = false
        return true
    }

    func requestSubtitleGroupExport(_ group: SubtitleTranslationGroup) -> Bool {
        guard SubtitleTranslationGroup.groups(project.canvasOverlays, duration: project.duration)
                .first(where: { $0.id == group.id }) == group else { return false }
        let cues = group.exportCues(duration: project.duration)
        guard !cues.isEmpty else { return false }
        subtitleDocument = SubtitleDocument(text: SubtitleCodec.encode(cues))
        pendingSubtitleGroupExport = true
        showSubtitleGroups = false
        return true
    }

    func generateCaptions(locale: String, translateAfter: Bool = false, range: Range<Double>? = nil) {
        guard !generatingCaptions, captionReview == nil, !textDictation.isBusy, !overlayDraftMode,
              recorder == nil, !preparingRecording, advancedTask == nil, !showExport,
              let scope = CaptionRecognitionPolicy.scope(range, duration: project.duration) else { return }
        pausePlayback(); generatingCaptions = true; captionError = nil; captionProgress = nil
        let revision = editorProject
        let snapshot = revision.project
        let mixed = captionUseMixedAudio, short = captionShortSegments
        captionRecognitionTask = Task {
            defer { generatingCaptions = false; captionRecognitionTask = nil; captionProgress = nil }
            do {
                let progress: (Double, Double) -> Void = { processed, total in
                    guard total.isFinite, total > 0, processed.isFinite else { return }
                    captionProgress = min(1, max(0, processed / total))
                }
                let cues: [SubtitleCue]
                if mixed {
                    cues = try await OnDeviceCaptions.transcribeMix(project: snapshot, library: library, locale: locale, shortSegments: short, range: scope, progress: progress)
                } else {
                    cues = try await OnDeviceCaptions.transcribe(clips: snapshot.clips, projectID: snapshot.id, library: library, locale: locale, shortSegments: short, range: scope, progress: progress)
                }
                try Task.checkCancellation()
                // EditProject의 == 는 UUID만 비교하므로 변경된 영상의 자막을 잘못 적용할 수 있습니다.
                guard editorProject == revision, !overlayDraftMode, !showExport else { throw CaptionRecognitionError.projectChanged }
                guard !cues.isEmpty else { throw CaptionRecognitionError.noSpeech }
                captionReviewBase = revision
                captionReview = CaptionGenerationReview(cues: cues, locale: locale, shortSegments: short,
                                                         translateAfter: translateAfter, scope: scope)
            } catch is CancellationError {
                // 취소는 오류 경고를 표시하지 않습니다.
            } catch {
                if let error = error as? CaptionRecognitionError {
                    captionError = error.localizedDescription
                } else {
                    let detail = error as NSError
                    captionError = FrameLocalization.text("자동 자막 처리에 실패했습니다.") + "\n" + detail.localizedDescription
                        + "\n(" + detail.domain + " " + String(detail.code) + ")"
                }
            }
        }
    }

    func applyCaptionReview(_ review: CaptionGenerationReview, rows: [CaptionReviewRow]) {
        guard captionReview?.id == review.id, captionReviewBase == editorProject,
              !overlayDraftMode, !showExport, scenePhase != .background else {
            captionReview = nil; captionReviewBase = nil
            captionError = FrameLocalization.text(CaptionRecognitionError.projectChanged.localizedDescription)
            return
        }
        let approved = CaptionReviewRow.approved(rows, scope: review.scope)
        guard !approved.isEmpty else { return }
        pausePlayback(); pushUndo()
        let lane = UUID()
        let captions = approved.map { cue -> CanvasOverlay in
            var item = CanvasOverlay(text: cue.text, x: 0.5, y: 0.85, visibleFrom: cue.start, visibleUntil: cue.end,
                                     subtitleRole: "caption", subtitleLanguage: review.locale)
            item.textTrackID = lane
            if review.shortSegments { item.textColor = "FFDF5D" }
            return initializeTextBox(item)
        }
        project.overlays = project.canvasOverlays + captions
        persist(); refreshPreview()
        rememberRecent(CaptionLanguageCatalog.canonicalIdentifier(review.locale), scope: .caption)
        showEditorSnackbar(FrameLocalization.format("자동 자막 %lld개를 추가했습니다.", captions.count), icon: "captions.bubble")
        if review.translateAfter && SubtitleTranslationSupport.isAvailable {
            captionPendingTranslationIDs = Set(captions.map(\.id))
        }
        captionReview = nil; captionReviewBase = nil
    }

    // MARK: - 선택 항목 전용 메뉴

    @ViewBuilder
    func contextualPanelHeader(_ title: String, detail: String, more: Bool, back: @escaping () -> Void) -> some View {
        if more {
            EditorWorkspaceHeader(title: title, subtitle: detail) {
                EditorBackButton(label: "뒤로", action: back)
            } trailing: {
                EmptyView()
            }
        } else {
            EditorTrackPanelHeader(title: title, subtitle: detail, back: back) {
                EmptyView()
            }
        }
    }

    func contextualMenuLabel(_ title: String, icon: String) -> some View {
        EditorActionTile(title: title, icon: icon)
    }

    func leaveContextualTools() {
        contextualMoreTrack = nil
        clearTimelineSelection()
    }

    func saveTextSRT() {
        let cues = project.canvasOverlays.compactMap { item -> SubtitleCue? in
            guard item.hidden != true, let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let interval = item.interval(duration: project.duration)
            guard interval.upperBound > interval.lowerBound else { return nil }
            return SubtitleCue(start: interval.lowerBound, end: interval.upperBound, text: text)
        }.sorted { $0.start < $1.start }
        subtitleDocument = SubtitleDocument(text: SubtitleCodec.encode(cues))
        showSubtitleExporter = true
    }

    var textCreationPanel: some View {
        EditorSingleRowActions(back: { leaveContextualTools() }, memory: browseMemory, scope: "track.text.create") {
                mainClipAction("텍스트 추가", icon: "text.badge.plus", emphasized: true) { beginTextMode(nil) }
                    .disabled(project.duration <= 0)
                mainClipAction(generatingCaptions ? "생성 중…" : "자동 자막", icon: "captions.bubble") {
                    pendingCaptionLocale = nil; pendingCaptionRange = nil
                    captionLanguageTranslateAfter = false
                    showCaptionLanguagePicker = true
                }.disabled(generatingCaptions || project.duration <= 0)
                if SubtitleTranslationSupport.isAvailable {
                    mainClipAction("자막 번역", icon: "character.bubble") { openSubtitleTranslation() }
                        .disabled(!project.canvasOverlays.contains { $0.text != nil && $0.hidden != true && $0.locked != true })
                } else {
                    #if targetEnvironment(macCatalyst)
                    mainClipAction("자막 번역", icon: "character.bubble") { openSubtitleTranslation() }
                        .accessibilityHint(SubtitleTranslationSupport.unavailableReason)
                    #else
                    mainClipAction("자막 번역", icon: "character.bubble") {}
                        .disabled(true).accessibilityHint(SubtitleTranslationSupport.unavailableReason)
                    #endif
                }
                mainClipAction("번역 그룹 관리", icon: "rectangle.stack") { openSubtitleGroups() }
                mainClipAction("SRT 가져오기", icon: "square.and.arrow.down") { showSubtitleImporter = true }
                    .disabled(project.duration <= 0)
                mainClipAction("SRT 내보내기", icon: "square.and.arrow.up") { saveTextSRT() }
                    .disabled(!project.canvasOverlays.contains { $0.text != nil })
                if SubtitleTranslationSupport.isAvailable {
                    mainClipAction("자동 자막 및 번역", icon: "captions.bubble.fill") {
                        pendingCaptionLocale = nil; pendingCaptionRange = nil
                        captionLanguageTranslateAfter = true
                        showCaptionLanguagePicker = true
                    }.disabled(generatingCaptions || project.duration <= 0)
                }
        }.accessibilityIdentifier("editor.textCreationPanel")
    }

    func splitContextualText(_ item: CanvasOverlay) {
        guard !overlayDraftMode, !trackingOverlay, !generatingCaptions,
              !timelineScrubActive, scrubStart == nil, trackDrag == nil,
              timelineHeldClip == nil, timelinePanTrim == nil else { return }
        var updated = project
        guard let right = updated.splitTextOverlay(id: item.id, at: playhead) else { return }
        pausePlayback()
        trimPausedBoundary = nil
        pushUndo(); project = updated
        overlaySelection = right.id; selectedTrack = .overlay(right.id)
        activeTool = "텍스트"; contextualMoreTrack = nil
        persist(); refreshPreview()
    }

    func duplicateContextualOverlay(_ item: CanvasOverlay) {
        guard let current = project.canvasOverlays.first(where: { $0.id == item.id }), current.locked != true else { return }
        var updated = project
        let copy: CanvasOverlay
        if current.text != nil {
            guard let result = updated.duplicateTextOverlay(id: current.id) else { return }
            copy = result
        } else {
            var result = current
            result.id = UUID()
            updated.overlays = updated.canvasOverlays + [result]
            copy = result
        }
        pausePlayback()
        pushUndo(); project = updated
        overlaySelection = copy.id; selectedTrack = .overlay(copy.id)
        activeTool = copy.text == nil ? "스티커" : "텍스트"
        contextualMoreTrack = nil
        let range = copy.interval(duration: project.duration)
        if !range.contains(playhead) || playhead >= range.upperBound { seek(to: range.lowerBound) }
        persist(); refreshPreview()
    }

    func deleteContextualOverlay(_ item: CanvasOverlay) {
        guard project.canvasOverlays.contains(where: { $0.id == item.id && $0.locked != true }) else { return }
        pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id }
        overlaySelection = nil; selectedTrack = nil; contextualMoreTrack = nil
        activeTool = "자르기"; mainClipTool = nil; selectedClipID = nil; inspectorOpen = false
        persist()
    }

    func contextualOverlayPanel(_ item: CanvasOverlay, expanded: Bool = false) -> some View {
        let isText = item.text != nil
        let more = contextualMoreTrack == .overlay(item.id)
        let editable = item.locked != true && item.hidden != true
        let length = item.interval(duration: project.duration)
        let detail = (isText ? (item.text ?? "") : "스티커") + " · " + (length.upperBound - length.lowerBound).timeLabel
        return Group {
            if more {
                VStack(spacing: 2) {
                    contextualPanelHeader((isText ? "텍스트" : "스티커") + " 편집 · 더보기", detail: detail, more: true) {
                        contextualMoreTrack = nil
                    }
                    overlayMoreGrid(item)
                }.padding(.horizontal, 10).padding(.vertical, 2)
            } else {
                EditorSingleRowActions(back: { returnToGeneralToolsKeepingSelection() }, memory: browseMemory, scope: EditorBrowseMemory.trackToolScope(isText ? "text" : "sticker",id:item.id)) {
                    if isText {
                    mainClipAction("텍스트 추가", icon: "text.badge.plus", emphasized: true) { beginTextMode(nil) }
                        .disabled(project.duration <= 0)
                    mainClipAction("분할", icon: "scissors") { splitContextualText(item) }
                        .disabled(!editable || !item.canSplitText(at: playhead, duration: project.duration) ||
                                  overlayDraftMode || trackingOverlay || generatingCaptions || timelineScrubActive ||
                                  scrubStart != nil || trackDrag != nil || timelineHeldClip != nil || timelinePanTrim != nil)
                    ForEach(SharedTextTool.allCases) { tool in
                        mainClipAction(tool.displayTitle(editingExisting: true), icon: tool.displayIcon(editingExisting: true)) { beginTextMode(item, tab: tool.rawValue) }
                            .disabled(!editable)
                    }
                    mainClipAction("복제", icon: "plus.square.on.square") { duplicateContextualOverlay(item) }.disabled(item.locked == true)
                    mainClipAction("삭제", icon: "trash", destructive: true) { deleteContextualOverlay(item) }.disabled(item.locked == true)
                    mainClipAction("더보기", icon: "ellipsis") { contextualMoreTrack = .overlay(item.id) }
                    } else {
                    mainClipAction("변경", icon: "face.smiling", emphasized: true) { beginStickerMode(item, tab: "컬렉션") }.disabled(!editable)
                    mainClipAction("크기", icon: "arrow.up.left.and.arrow.down.right") { beginStickerMode(item, tab: "조절") }.disabled(!editable)
                    overlayRotationMenu(item)
                    mainClipAction("애니메이션", icon: "sparkles") { beginStickerMode(item, tab: "애니메이션") }.disabled(!editable)
                    mainClipAction("복제", icon: "plus.square.on.square") { duplicateContextualOverlay(item) }.disabled(item.locked == true)
                    overlayOrderButton(item)
                    mainClipAction("삭제", icon: "trash", destructive: true) { deleteContextualOverlay(item) }.disabled(item.locked == true)
                    mainClipAction("더보기", icon: "ellipsis") { contextualMoreTrack = .overlay(item.id) }
                    }
                }
            }
        }.background(AppTheme.background)
            .accessibilityIdentifier(isText ? "editor.textContextPanel" : "editor.stickerContextPanel")
    }

    func overlayTransformMenu(_ item: CanvasOverlay) -> some View {
        contextualOptionButton(.transform, icon: "arrow.up.left.and.arrow.down.right")
            .disabled(item.locked == true || item.hidden == true)
    }

    func overlayRotationMenu(_ item: CanvasOverlay) -> some View {
        contextualOptionButton(.rotation, icon: "rotate.right")
            .disabled(item.locked == true || item.hidden == true)
    }

    func overlayOrderButton(_ item: CanvasOverlay) -> some View {
        mainClipAction("맨 앞으로", icon: "square.3.layers.3d.top.filled") {
            guard let current = project.canvasOverlays.first(where: { $0.id == item.id }), current.locked != true else { return }
            pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id } + [current]; persist()
        }.disabled(item.locked == true)
    }

    func contextualOptionButton(_ option: ContextualLayerOption, icon: String, title: String? = nil) -> some View {
        mainClipAction(title ?? option.rawValue, icon: icon) {
            pausePlayback(); contextualOption = option
        }
    }

    func contextualOptionsPanel(_ option: ContextualLayerOption, item: CanvasOverlay? = nil, layer: VideoLayer? = nil) -> some View {
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: option.rawValue) {
                EditorBackButton(label: "뒤로") { contextualOption = nil }
            } trailing: { EmptyView() }
            if option == .transform, let item {
                EditorResetRow(title: "변형·키프레임 초기화") { editOverlay(item) { $0.scale = nil; $0.rotation = nil; $0.opacity = nil; $0.axisScaleX = nil; $0.axisScaleY = nil; var tracks = $0.visualTracks; tracks[.scaleX] = nil; tracks[.scaleY] = nil; $0.visualTracks = tracks; $0.scaleMotion = nil; $0.rotationMotion = nil; $0.opacityMotion = nil } }
            }
            ScrollView {
                EditorActionGrid {
                    if let item {
                        switch option {
                        case .transform, .rotation:
                            if option == .transform {
                                mainClipAction("크게 +", icon: "plus.magnifyingglass") { editOverlay(item) { $0.setScale(min(2, $0.scale(at: playhead) + 0.15), at: playhead) } }
                                mainClipAction("작게 −", icon: "minus.magnifyingglass") { editOverlay(item) { $0.setScale(max(0.35, $0.scale(at: playhead) - 0.15), at: playhead) } }
                            }
                            mainClipAction("왼쪽 15°", icon: "rotate.left") { editOverlay(item) { $0.setRotation($0.rotation(at: playhead) - 15, at: playhead) } }
                            mainClipAction("오른쪽 15°", icon: "rotate.right") { editOverlay(item) { $0.setRotation($0.rotation(at: playhead) + 15, at: playhead) } }

                        case .opacity:
                            ForEach([25, 50, 75, 100], id: \.self) { value in
                                mainClipAction("\(value)%", icon: "circle.lefthalf.filled") { editOverlay(item) { $0.setOpacity(Double(value) / 100, at: playhead) } }
                            }
                        case .spacing:
                            mainClipAction("자간 넓게", icon: "arrow.left.and.right") { editOverlay(item) { $0.letterSpacing = min(10, ($0.letterSpacing ?? 0) + 1) } }
                            mainClipAction("자간 좁게", icon: "textformat") { editOverlay(item) { $0.letterSpacing = max(-2, ($0.letterSpacing ?? 0) - 1) } }
                            mainClipAction("행간 넓게", icon: "arrow.up.and.down") { editOverlay(item) { $0.lineSpacing = min(12, ($0.lineSpacing ?? 0) + 1) } }
                            mainClipAction("행간 좁게", icon: "text.alignleft") { editOverlay(item) { $0.lineSpacing = max(0, ($0.lineSpacing ?? 0) - 1) } }
                        case .speech:
                            ForEach(["한국어", "English", "日本語"], id: \.self) { title in
                                mainClipAction(title, icon: "waveform") {
                                    contextualOption = nil
                                    generateSpeech(for: item, language: title == "한국어" ? "ko-KR" : title == "English" ? "en-US" : "ja-JP")
                                }.disabled(generatingSpeech)
                            }
                        case .tracking:
                            trackingChoices { size in contextualOption = nil; trackOverlay(item, boxSize: size) }
                                .disabled(trackingOverlay || playhead < (item.visibleFrom ?? 0) || playhead >= (item.visibleUntil ?? project.duration))
                        case .timing:
                            mainClipAction("재생 헤드부터 표시", icon: "arrow.right.to.line") { editOverlay(item) { $0.visibleFrom = playhead; $0.animationReference = nil } }
                                .disabled(playhead >= (item.visibleUntil ?? project.duration))
                            mainClipAction("재생 헤드까지 표시", icon: "arrow.left.to.line") { editOverlay(item) { $0.visibleUntil = playhead; $0.animationReference = nil } }
                                .disabled(playhead <= (item.visibleFrom ?? 0))
                        }
                    } else if let layer, option == .tracking {
                        trackingChoices { size in contextualOption = nil; trackVideoLayer(layer, boxSize: size) }
                            .disabled(trackingOverlay || playhead < layer.start || playhead >= layer.start + layer.clip.duration)
                    }
                }.disabled(item?.locked == true || layer?.locked == true)
                    .padding(10)
            }.scrollIndicators(.visible).id(option)
        }.background(AppTheme.background)
    }

    @ViewBuilder
    func trackingChoices(_ action: @escaping (Double) -> Void) -> some View {
        mainClipAction("작은 피사체", icon: "viewfinder") { action(0.1) }
        mainClipAction("중간 피사체", icon: "viewfinder") { action(0.2) }
        mainClipAction("큰 피사체", icon: "viewfinder") { action(0.4) }
    }

    func overlayMoreGrid(_ item: CanvasOverlay) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if item.text != nil {
                EditorActionSection(title: "텍스트 및 자막") {
            if item.text != nil {
                if SubtitleTranslationSupport.isAvailable {
                    mainClipAction("선택 번역", icon: "character.bubble") {
                        openSubtitleTranslation(selection: [item.id])
                    }.disabled(item.locked == true || item.hidden == true || generatingCaptions)
                }
                let linkedGroups = Set(project.canvasOverlays.compactMap { overlay -> UUID? in
                    guard overlay.text != nil, overlay.subtitleRole != "source", overlay.subtitleRole != "caption",
                          overlay.id == item.id || overlay.subtitleTranslationSourceID == item.id else { return nil }
                    return overlay.subtitleTranslationGroup
                })
                if !linkedGroups.isEmpty {
                    mainClipAction("번역 그룹 관리", icon: "rectangle.stack") {
                        openSubtitleGroups(groupID: linkedGroups.count == 1 ? linkedGroups.first : nil)
                    }
                }
                contextualOptionButton(.speech, icon: "waveform", title: generatingSpeech ? "생성 중…" : "음성 생성")
                    .disabled(item.locked == true || generatingSpeech || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
                }.id("text")
            }
            EditorActionSection(title: "움직임 및 조절") {
            contextualOptionButton(.tracking, icon: "viewfinder", title: trackingOverlay ? "추적 중…" : "피사체 추적")
                .disabled(item.locked == true || trackingOverlay || playhead < (item.visibleFrom ?? 0) || playhead >= (item.visibleUntil ?? project.duration))
            if item.text != nil {
                overlayTransformMenu(item)
                contextualOptionButton(.opacity, icon: "circle.lefthalf.filled").disabled(item.locked == true)
            }
            }.id("motion")
            EditorActionSection(title: "배치") {
                contextualOptionButton(.timing, icon: "clock").disabled(item.locked == true)
                if item.text != nil { overlayOrderButton(item) }
            }.id("placement")
        }.scrollTargetLayout().padding(.bottom, 2)
    }

    func splitContextualPIP(_ layer: VideoLayer) {
        guard var layers = project.videoLayers, let index = layers.firstIndex(of: layer),
              let parts = layer.split(at: playhead, projectDuration: project.duration, layoutIndex: index) else { return }
        // Inserting a clip must not change the implicit placement of unrelated layers.
        for i in layers.indices where layers[i].layoutIndex == nil { layers[i].layoutIndex = i }
        layers.replaceSubrange(index...index, with: [parts.0, parts.1])
        pushUndo(); project.videoLayers = layers
        pipSelection = parts.1.id; selectedTrack = .pip(parts.1.id); contextualMoreTrack = nil
        persist(); refreshPreview()
    }

    func duplicateContextualPIP(_ layer: VideoLayer) {
        guard let current = project.videoLayers?.first(where: { $0.id == layer.id }), current.locked != true else { return }
        pushUndo(); var copy = current; copy.clip.id = UUID()
        project.videoLayers = (project.videoLayers ?? []) + [copy]
        pipSelection = copy.id; selectedTrack = .pip(copy.id); contextualMoreTrack = nil
        persist(); refreshPreview()
    }

    func deleteContextualPIP(_ layer: VideoLayer) {
        guard project.videoLayers?.contains(where: { $0.id == layer.id && $0.locked != true }) == true else { return }
        pushUndo(); project.videoLayers?.removeAll { $0.id == layer.id }
        pipSelection = nil; selectedTrack = nil; contextualMoreTrack = nil
        activeTool = "자르기"; mainClipTool = nil; selectedClipID = nil; inspectorOpen = false
        persist(); refreshPreview()
    }

    func contextualPIPPanel(_ layer: VideoLayer, expanded: Bool = false) -> some View {
        let more = contextualMoreTrack == .pip(layer.id)
        return Group {
            if more {
                VStack(spacing: 2) {
                    sharedVideoMenuHeader(title: "영상 레이어 편집", detail: selectedItemDescription ?? layer.clip.duration.timeLabel, more: true) {
                        contextualMoreTrack = nil
                    }
                    pipMoreGrid(layer)
                }.padding(.horizontal, 10).padding(.vertical, 2)
            } else {
                EditorSingleRowActions(back: { returnToGeneralToolsKeepingSelection() }, memory: browseMemory, scope: EditorBrowseMemory.trackToolScope("pip",id:layer.id)) {
                    sharedVideoActionGrid(layer.clip, layer: layer)
                }.frame(height: EditorToolbarMetrics.rowHeight)
            }
        }.background(AppTheme.background).accessibilityIdentifier("editor.pipContextPanel")
    }

    func pipMoreGrid(_ layer: VideoLayer) -> some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.groupSpacing) {
            sharedVideoMoreControls(layer: layer).id("visual")
            EditorActionSection(title: "레이어 전용") {
                sharedVisualAction(.blend, icon: "square.on.square", layer: layer)
                contextualOptionButton(.tracking, icon: "viewfinder", title: trackingOverlay ? "추적 중…" : "피사체 추적")
                    .disabled(layer.locked == true || layer.hidden == true || trackingOverlay || playhead < layer.start || playhead >= layer.start + layer.clip.duration)
            }.id("layer")
            EditorActionSection(title: "합성 순서") {
                mainClipAction("맨 앞으로", icon: "square.3.layers.3d.top.filled") {
                    pushUndo(); project.videoLayers = (project.videoLayers ?? []).filter { $0.id != layer.id } + [layer]; persist(); refreshPreview()
                }.disabled(layer.locked == true)
            }.id("stack")
        }.scrollTargetLayout().padding(.bottom, 2)
    }

    // MARK: - 오디오 전용 편집 화면
}


extension EditorView {
    func contextualDetailLayout(size: CGSize, range: ClosedRange<Double>, panel: AnyView) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        return EditorResizableSplit(size: size,
            storedFraction: landscape ? layerDetailLandscapePanelFraction : layerDetailPortraitPanelFraction,
            defaultFraction: landscape ? 0.55 : 0.65,label: "레이어 상세 편집 영역",
            save: { fraction in
                if landscape { layerDetailLandscapePanelFraction = Double(fraction) }
                else { layerDetailPortraitPanelFraction = Double(fraction) }
            }, preview: AnyView(VStack(spacing: 0) {
                AnyView(preview).frame(maxWidth: .infinity,maxHeight: .infinity)
                playbackBar
                standardSelectionTimeStrip(range: range)
            }),panel: panel)
    }
}


extension EditorView {
    // 기존 프레임 큐를 공통 상세 시간축에서도 사용합니다.
    func standardSelectionTimeStrip(range: ClosedRange<Double>, keys: [Double]? = nil) -> some View {
        EditorSelectionTimeStrip(range: range,time: playhead,keys: keys ?? selectedTimelineKeyframeTimes.filter { range.contains($0) }, snapEnabled: keyframeSnapEnabled, snapStrength: keyframeSnapStrength,
            onScrub: { target in
                if scrubStart == nil { beginTimelineScrub() }
                updateSeekPosition(target)
                requestScrubPreview()
            },
            onScrubCancelled: {
                if scrubStart != nil { finishTimelineScrub(at: playhead) }
            },
            onSeek: { finishTimelineScrub(at: $0) })
    }
}
