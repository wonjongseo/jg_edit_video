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
    case rotation, spacing
    case tracking, timing
    var titleKey: AppString {
        switch self {
        case .rotation: return .rotate
        case .spacing: return .letterAndLineSpacing
        case .tracking: return .subjectTracking
        case .timing: return .displayTime
        }
    }
    var displayKey: String { titleKey.rawValue }
}

// 편집 상태는 EditorView가 단일 소유하며 기능별 메서드만 분리합니다.
extension EditorView {
    func chooseTool(_ title: EditorPrimaryTool) {
        if title == .capture || title == .drawing { beginFrameArtwork(drawing:title == .drawing); return }
        cancelCompoundSelection()
        if compoundInternalGroup != nil { leaveCompoundWorkspace() }
        if title == .guides { showCanvasBoundary.toggle(); return }
        if !isTutorialPractice { tutorialTip = nil }
        // 실제 화면 전환이 성공한 이후에만 새 화면의 팁을 요청한다.
        defer {
            switch title {
            case .trim: offerTutorialTip(.basic)
            case .text: offerTutorialTip(.text)
            case .audio: offerTutorialTip(.audio)
            case .videoLayer: offerTutorialTip(.layers)
            case .sticker: offerTutorialTip(.stickers)
            case .effects, .filters: offerTutorialTip(.effects)
            case .canvas: offerTutorialTip(.canvas)
            case .guides, .capture, .drawing: break
            }
        }
        if [.trim, .effects, .filters].contains(title), selectedTrack == nil {
            prepareMainClipToolTarget()
        }
        let previousRoute = captureToolReturnRoute()
        discardMainClipRotationDraft()
        finishMotionEditor(save:true)
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        contextualMoreTrack = nil
        // 선택과 편집은 독립적입니다. 전체 '영상 레이어'는 계속 추가/레이아웃/관리 진입점입니다.
        if title == .trim, let id = pipSelection, selectedTrack == .pip(id),
           project.videoLayers?.contains(where: { $0.id == id }) == true {
            activeTool = .videoLayer; inspectorOpen = true
            return
        }
        if title == .text {
            audioTimelineTool = nil; audioSpeedDraft = nil; audioFadeDraft = nil
            audioRevealTrackID = nil
            selectedClipID = nil; selectedTrack = nil; overlaySelection = nil; pipSelection = nil
            activeTool = .text; inspectorOpen = true
            return
        }
        if title == .sticker { beginStickerMode(nil); return }
        if title == .audio { beginAudioMode(); return }
        if [.canvas, .effects, .filters].contains(title) {
            globalToolReturn = previousRoute
            if title == .canvas { beginCanvasMode() }
            else if title == .effects { beginEffectMode() }
            else { beginColorMode() }
            if !canvasMode && effectDraft == nil && colorDraft == nil { returnFromMainClipGlobalTool() }
            return
        }
        audioFadeDraft = nil
        audioTimelineTool = nil; audioSpeedDraft = nil
        if title == .videoLayer {
            // 전체 도구는 항상 추가/레이아웃/관리의 진입점입니다.
            // PIP 자체는 타임라인에서 선택할 때만 컨텍스트 편집 메뉴를 엽니다.
            pipSelection = nil; selectedTrack = nil; overlaySelection = nil
            selectedClipID = nil
        }
        activeTool = title
        inspectorOpen = true
        if [.trim, .canvas, .effects, .filters].contains(title) {
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            if selectedClip == nil {
                selectedClipID = editorProject.mainClipIndex.clip(at: playhead)?.id ?? project.clips.last?.id
            }
            if title == .trim, selectedClip != nil { mainClipTool = .actions }
        } else if title == .text || title == .sticker {
            if let item = project.canvasOverlays.last(where: { ($0.text != nil) == (title == .text) && $0.interval(duration: project.duration).contains(playhead) }) {
                overlaySelection = item.id; selectedTrack = .overlay(item.id); pipSelection = nil
            } else { overlaySelection = nil }
        }
    }

    func trackOverlay(_ item: CanvasOverlay, boxSize: Double) {
        guard let range = item.subjectTrackingRange(at: playhead, duration: project.duration) else { return }
        let initial = item.motionValue(at: range.lowerBound).position
        startSubjectTracking(target: .overlay(item.id), range: range, center: initial, boxSize: boxSize) { positions, snapshot in
            guard let index = project.overlays?.firstIndex(where: { $0.id == item.id }),
                  project.overlays?[index] == item else { throw ObjectTrackingError.changed }
            var next = project
            next.overlays?[index].applySubjectTracking(positions, range: range, duration: snapshot.duration)
            return next
        }
    }

    func trackVideoLayer(_ layer: VideoLayer, boxSize: Double) {
        guard layer.locked != true, layer.hidden != true, previewCanvas.width > 0, previewCanvas.height > 0 else { return }
        let start = playhead
        let end = min(project.duration, layer.start + layer.clip.duration)
        guard start >= layer.start, end > start + 0.05 else { return }
        let index = (project.videoLayers ?? []).firstIndex(where: { $0.id == layer.id }) ?? 0
        let size = layer.fittedSize(in: previewCanvas, source: pipSizes[layer.id] ?? CGSize(width: 1, height: 1))
        let initial = layer.position(index: index, in: previewCanvas, size: size, at: start)
        startSubjectTracking(target: .pip(layer.id), range: start...end, center: initial, boxSize: boxSize) { positions, _ in
            guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }),
                  project.videoLayers?[index] == layer else { throw ObjectTrackingError.changed }
            var next = project
            let old = (layer.motion ?? []).filter { $0.time < start - layer.start || $0.time > end - layer.start }
            let relative = positions.map { MotionPoint(time: $0.time - layer.start, x: $0.x, y: $0.y, easing: $0.easing) }
            if layer.visualTracks.hasIndependentPosition {
                var tracks = layer.visualTracks
                for channel in [VisualMotionChannel.positionX, .positionY] {
                    tracks[channel] = ((tracks[channel] ?? []).filter { $0.time < start - layer.start || $0.time > end - layer.start } + relative.map {
                        MotionPoint(time: $0.time, x: channel == .positionX ? $0.x : $0.y, y: 0, easing: $0.easing)
                    }).sorted { $0.time < $1.time }
                }
                next.videoLayers?[index].visualTracks = tracks
            } else { next.videoLayers?[index].motion = (old + relative).sorted { $0.time < $1.time } }
            return next
        }
    }

    // 분석 결과를 별도 검토 초안으로 보존한 뒤 명시적으로 확정합니다.
    private func startSubjectTracking(target: TrackKind, range: ClosedRange<Double>, center: CGPoint, boxSize: Double,
                                      apply: @escaping ([MotionPoint], EditProject) throws -> EditProject) {
        guard !trackingOverlay, contextualOption == .tracking, selectedTrack == target,
              previewObjectDraft == nil, scrubStart == nil, !wantsPlayback, !previewLoading, previewError == nil else { return }
        let snapshot = project
        pausePlayback()
        subjectTrackingProgress = 0; subjectTrackingError = nil; trackingOverlay = true
        let background = FrameContinuedWork(title: AppString.subjectTracking.localized, gpu: true,
            progress: { subjectTrackingProgress }, cancel: { subjectTrackingTask?.cancel() })
        subjectBackgroundWork = background
        subjectTrackingTask = Task {
            defer { background.finish(); subjectBackgroundWork = nil; trackingOverlay = false; subjectTrackingTask = nil; subjectTrackingProgress = 0 }
            do {
                var scene = snapshot
                scene.videoLayers = scene.videoLayers?.map { layer in var copy = layer; copy.hidden = true; return copy }
                let composition = try await CompositionBuilder.make(project: scene, library: library, quality: .p480)
                try Task.checkCancellation()
                let positions = try await ObjectTracker.analyze(asset: composition.composition, videoComposition: composition.videoComposition,
                    from: range.lowerBound, to: range.upperBound, center: center, boxSize: boxSize) { fraction in
                    subjectTrackingProgress = fraction
                }
                try Task.checkCancellation()
                guard contextualOption == .tracking, selectedTrack == target,
                      project.id == snapshot.id, project.clips == snapshot.clips, project.canvas == snapshot.canvas else { throw ObjectTrackingError.changed }
                guard !positions.isEmpty else { throw ObjectTrackingError.unavailable }
                let base = project
                let candidate = try apply(positions, snapshot)
                subjectTrackingReview = SubjectTrackingReview(target: target, base: base, result: candidate, range: range)
                background.succeed()
            } catch is CancellationError {
                // 취소나 화면 전환 시 기존 프로젝트와 추적 선택을 보존합니다.
            } catch {
                if !Task.isCancelled, contextualOption == .tracking, selectedTrack == target {
                    subjectTrackingError = error.localizedDescription
                }
            }
        }
    }

    func confirmSubjectTracking(_ review: SubjectTrackingReview) -> Bool {
        guard contextualOption == .tracking, selectedTrack == review.target, project == review.base else {
            subjectTrackingError = AppString.projectChangedDuringAnalysisAnalyzeAgain.localized
            subjectTrackingReview = nil
            return false
        }
        guard commitEditorChange(review.result) else { return false }
        subjectTrackingReview = nil
        contextualOption = nil
        refreshPreview()
        showEditorSnackbar(AppString.subjectTrackingApplied.rawValue, icon: "checkmark.circle.fill")
        return true
    }

    func generateSpeech(for item: CanvasOverlay, voiceIdentifier: String) {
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
                try await writer.render(text: text, voiceIdentifier: voiceIdentifier, destination: destination)
                await prepareCueMetadata(name, projectID: projectID)
                guard project.id == projectID else { try? FileManager.default.removeItem(at: destination); return }
                addCue(AudioCue(file: name, label: AppString.voiceNarration.rawValue, start: start, kind: "voice"))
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
            showEditorSnackbar(AppString.appliedTranslationsToValueCaptions.format( translated.count), icon: "character.bubble")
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
        if !saved { showEditorSnackbar(AppString.saveFailedRetry.rawValue, icon: "exclamationmark.triangle") }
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
        pausePlayback(); generatingCaptions = true; captionError = nil; captionProgress = nil; captionStage = .preparingLanguage
        let revision = editorProject
        let snapshot = revision.project
        let mixed = captionUseMixedAudio, short = captionShortSegments
        let background = FrameContinuedWork(title: AppString.autoCaptions.localized,
            progress: { captionProgress }, cancel: { captionRecognitionTask?.cancel() })
        captionBackgroundWork = background
        captionRecognitionTask = Task {
            defer { background.finish(); captionBackgroundWork = nil; generatingCaptions = false; captionRecognitionTask = nil; captionProgress = nil }
            do {
                let progress: (Double, Double) -> Void = { processed, total in
                    guard total.isFinite, total > 0, processed.isFinite else { return }
                    captionProgress = min(1, max(0, processed / total))
                }
                let stage: (CaptionRecognitionStage) -> Void = { captionStage = $0 }
                let result: CaptionRecognitionResult
                if mixed {
                    result = try await OnDeviceCaptions.transcribeMix(project: snapshot, library: library, locale: locale,
                        shortSegments: short, range: scope, stage: stage, progress: progress)
                } else {
                    result = try await OnDeviceCaptions.transcribe(clips: snapshot.clips, projectID: snapshot.id, library: library,
                        locale: locale, shortSegments: short, range: scope, stage: stage, progress: progress)
                }
                try Task.checkCancellation()
                // EditProject의 == 는 UUID만 비교하므로 변경된 영상의 자막을 잘못 적용할 수 있습니다.
                guard editorProject == revision, !overlayDraftMode, !showExport else { throw CaptionRecognitionError.projectChanged }
                guard !result.cues.isEmpty || !result.failures.isEmpty else { throw CaptionRecognitionError.noSpeech }
                captionReviewBase = revision
                captionReview = CaptionGenerationReview(cues: result.cues, locale: locale, shortSegments: short,
                    translateAfter: translateAfter, scope: scope, failures: result.failures, useMixedAudio: mixed)
                background.succeed()
            } catch is CancellationError {
                // 취소는 오류 경고를 표시하지 않습니다.
            } catch {
                if let error = error as? CaptionRecognitionError {
                    captionError = error.localizedDescription
                } else {
                    let detail = error as NSError
                    captionError = AppString.autoCaptionProcessingFailed.localized + "\n" + detail.localizedDescription
                        + "\n(" + detail.domain + " " + String(detail.code) + ")"
                }
            }
        }
    }

    @MainActor
    func retryCaptionReview(_ review: CaptionGenerationReview, ranges: [Range<Double>],
                            feedback: CaptionRetryFeedback) async throws -> CaptionRecognitionResult {
        guard captionReview?.id == review.id, let revision = captionReviewBase,
              revision == editorProject, !showExport, !overlayDraftMode,
              scenePhase != .background else { throw CaptionRecognitionError.projectChanged }
        let snapshot = revision.project
        let stage: (CaptionRecognitionStage) -> Void = { feedback.stage = $0 }
        let progress: (Double, Double) -> Void = { done, total in
            if total.isFinite, total > 0, done.isFinite { feedback.progress = min(1, max(0, done / total)) }
        }
        let result: CaptionRecognitionResult
        if review.useMixedAudio {
            result = try await OnDeviceCaptions.transcribeMix(project: snapshot, library: library,
                locale: review.locale, shortSegments: review.shortSegments, range: review.scope,
                retryRanges: ranges, stage: stage, progress: progress)
        } else {
            result = try await OnDeviceCaptions.transcribe(clips: snapshot.clips, projectID: snapshot.id, library: library,
                locale: review.locale, shortSegments: review.shortSegments, range: review.scope,
                retryRanges: ranges, stage: stage, progress: progress)
        }
        try Task.checkCancellation()
        guard captionReview?.id == review.id, captionReviewBase == editorProject,
              !showExport, !overlayDraftMode else { throw CaptionRecognitionError.projectChanged }
        return result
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
        pausePlayback()
        let lane = UUID()
        let position = project.textPosition(caption: true)
        let captions = approved.map { cue -> CanvasOverlay in
            var item = CanvasOverlay(text: cue.text, x: position.x, y: position.y, visibleFrom: cue.start, visibleUntil: cue.end,
                                     subtitleRole: "caption", subtitleLanguage: review.locale)
            item.textTrackID = lane
            if review.shortSegments { item.textColor = "FFDF5D" }
            return initializeTextBox(item)
        }
        var next = project; next.overlays = project.canvasOverlays + captions
        guard commitEditorChange(next) else { return }
        refreshPreview()
        rememberRecent(CaptionLanguageCatalog.canonicalIdentifier(review.locale), scope: .caption)
        showEditorSnackbar(AppString.addedValueAutoCaptions.format( captions.count), icon: "captions.bubble")
        if review.translateAfter && SubtitleTranslationSupport.isAvailable {
            captionPendingTranslationIDs = Set(captions.map(\.id))
        }
        captionReview = nil; captionReviewBase = nil
    }

    // MARK: - 선택 항목 전용 메뉴

    @ViewBuilder
    func contextualPanelHeader(_ title: String, detail: String, more: Bool, back: @escaping () -> Void) -> some View {
        if more {
            EditorWorkspaceHeader(title: title, subtitle: detail, subtitleVerbatim: true) {
                EditorBackButton(label: AppString.back_2df068.rawValue, action: back)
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
            ForEach(toolOrder.items(.textCreation)) { item in
                textCreationAction(item.command)
                    .tutorialHighlight(tutorialHighlights(item.command))
            }
        }.accessibilityIdentifier("editor.textCreationPanel")
    }

    @ViewBuilder
    private func textCreationAction(_ command: EditorToolbarCommand) -> some View {
        switch command {
        case .extra(.addText):
            mainClipAction(.addText, icon: "text.badge.plus", emphasized: true) { beginTextMode(nil) }
                .disabled(project.duration <= 0)
        case .extra(.autoCaptions):
            mainClipAction(generatingCaptions ? AppString.generating.rawValue : AppString.autoCaptions.rawValue, icon: "captions.bubble") {
                pendingCaptionLocale = nil; pendingCaptionRange = nil
                captionLanguageTranslateAfter = false
                showCaptionLanguagePicker = true
                offerTutorialTip(.smart)
            }.disabled(generatingCaptions || project.duration <= 0)
        case .extra(.translateCaptions):
            if SubtitleTranslationSupport.isAvailable {
                mainClipAction(.autoTranslation, icon: "character.bubble") { openSubtitleTranslation() }
                    .disabled(!project.canvasOverlays.contains { $0.text != nil && $0.hidden != true && $0.locked != true })
            } else {
                #if targetEnvironment(macCatalyst)
                mainClipAction(.autoTranslation, icon: "character.bubble") { openSubtitleTranslation() }
                    .accessibilityHint(FrameLocalization.text(SubtitleTranslationSupport.unavailableReason))
                #else
                mainClipAction(.autoTranslation, icon: "character.bubble") {}
                    .disabled(true).accessibilityHint(FrameLocalization.text(SubtitleTranslationSupport.unavailableReason))
                #endif
            }
        case .extra(.importSrt):
            mainClipAction(.importSrt, icon: "square.and.arrow.down") { showSubtitleImporter = true }
                .disabled(project.duration <= 0)
        case .extra(.exportSrt):
            mainClipAction(.exportSrt, icon: "square.and.arrow.up") { saveTextSRT() }
                .disabled(!project.canvasOverlays.contains { $0.text != nil })
        default: EmptyView()
        }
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
        activeTool = .text; contextualMoreTrack = nil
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
            result.textTrackID = nil
            updated.overlays = updated.canvasOverlays + [result]
            copy = result
        }
        pausePlayback()
        pushUndo(); project = updated
        overlaySelection = copy.id; selectedTrack = .overlay(copy.id)
        activeTool = copy.text == nil ? .sticker : .text
        contextualMoreTrack = nil
        let range = copy.interval(duration: project.duration)
        if !range.contains(playhead) || playhead >= range.upperBound { seek(to: range.lowerBound) }
        persist(); refreshPreview()
    }

    func deleteContextualOverlay(_ item: CanvasOverlay) {
        guard project.canvasOverlays.contains(where: { $0.id == item.id && $0.locked != true }) else { return }
        pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id }
        overlaySelection = nil; selectedTrack = nil; contextualMoreTrack = nil
        activeTool = .trim; mainClipTool = nil; selectedClipID = nil; inspectorOpen = false
        persist()
    }

    func contextualOverlayPanel(_ item: CanvasOverlay, expanded: Bool = false) -> some View {
        let isText = item.text != nil
        let more = contextualMoreTrack == .overlay(item.id)
        let editable = item.locked != true && item.hidden != true
        let length = item.interval(duration: project.duration)
        let detail = (isText ? (item.text ?? "") : AppString.sticker.localized) + " · " + (length.upperBound - length.lowerBound).timeLabel
        return Group {
            if item.drawing != nil && more {
                VStack(spacing: 2) {
                    contextualPanelHeader(AppString.valueEditingMore.format(AppString.freehandDrawing.localized), detail: length.upperBound.timeLabel, more: true) {
                        contextualMoreTrack = nil
                    }
                    EditorActionGrid {
                        overlayOrderButton(item)
                        overlayTrackingButton(item)
                        mainClipAction(.duplicate, icon: "plus.square.on.square") { duplicateContextualOverlay(item) }.disabled(item.locked == true)
                        mainClipAction(.delete, icon: "trash", destructive: true) { deleteContextualOverlay(item) }.disabled(item.locked == true)
                    }
                }.padding(.horizontal, 10).padding(.vertical, 2)
            } else if item.drawing != nil {
                drawingContextualActions(item)
            } else if more {
                VStack(spacing: 2) {
                    contextualPanelHeader(AppString.valueEditingMore.format( FrameLocalization.text(isText ? AppString.text.rawValue : AppString.sticker.rawValue)), detail: detail, more: true) {
                        contextualMoreTrack = nil
                    }
                    overlayMoreGrid(item)
                }.padding(.horizontal, 10).padding(.vertical, 2)
            } else {
                EditorSingleRowActions(back: { returnToGeneralToolsKeepingSelection() }, memory: browseMemory, scope: EditorBrowseMemory.trackToolScope(isText ? "text" : "sticker",id:item.id)) {
                    ForEach(toolOrder.items(isText ? .text : .sticker)) { tool in
                        orderedOverlayAction(tool.command, item: item, editable: editable)
                    }
                }
            }
        }.background(AppTheme.background)
            .accessibilityIdentifier(item.drawing != nil ? "editor.drawingContextPanel" : isText ? "editor.textContextPanel" : "editor.stickerContextPanel")
    }

    private func drawingContextualActions(_ item: CanvasOverlay) -> some View {
        let editable = item.locked != true && item.hidden != true
        let range = item.interval(duration:project.duration)
        return EditorSingleRowActions(back:{returnToGeneralToolsKeepingSelection()},memory:browseMemory,
            scope:EditorBrowseMemory.trackToolScope("drawing",id:item.id)) {
            ForEach(toolOrder.items(.drawing)) { row in
                switch row.command {
                case .extra(.splitDrawing):
                    mainClipAction(.split,icon:"scissors"){splitDrawingOverlay(item)}
                        .disabled(!editable || playhead-range.lowerBound<0.05 || range.upperBound-playhead<0.05)
                case .extra(.editDrawing):
                    mainClipAction(.edit_3537f0,icon:"pencil.tip"){beginFrameArtwork(drawing:true,item:item)}.disabled(!editable)
                case .extra(.transformSticker):
                    mainClipAction(.transform,icon:"arrow.up.left.and.arrow.down.right"){beginStickerMode(item,tab:.stickerAdjust)}.disabled(!editable)
                case .extra(.animateSticker):
                    mainClipAction(.animation,icon:"sparkles",applied:item.hasAppliedOverlayAnimation){beginStickerMode(item,tab:.animation)}.disabled(!editable)
                case .extra(.trackSticker): overlayTrackingButton(item)
                case .extra(.drawingKeyframes):
                    mainClipAction(.keyframes, icon: "diamond") { beginMotionEditor(target: .overlay(item.id)) }.disabled(!editable)
                case .extra(.more):
                    mainClipAction(.more_6e50be, icon: "ellipsis") { contextualMoreTrack = .overlay(item.id) }
                case .extra(.duplicate):
                    mainClipAction(.duplicate,icon:"plus.square.on.square"){duplicateContextualOverlay(item)}.disabled(item.locked == true)
                case .extra(.delete):
                    mainClipAction(.delete,icon:"trash",destructive:true){deleteContextualOverlay(item)}.disabled(item.locked == true)
                default: EmptyView()
                }
            }
        }
    }

    @ViewBuilder
    private func orderedOverlayAction(_ command: EditorToolbarCommand, item: CanvasOverlay, editable: Bool) -> some View {
        switch command {
        case .extra(.splitSticker):
            mainClipAction(.split, icon: "scissors") { splitDrawingOverlay(item) }
                .disabled(!editable || !item.canSplitOverlay(at: playhead, duration: project.duration) ||
                          overlayDraftMode || trackingOverlay || timelineScrubActive || scrubStart != nil ||
                          trackDrag != nil || timelineHeldClip != nil || timelinePanTrim != nil)
        case .extra(.splitText):
            mainClipAction(.split, icon: "scissors") { splitContextualText(item) }
                .disabled(!editable || !item.canSplitText(at: playhead, duration: project.duration) ||
                          overlayDraftMode || trackingOverlay || generatingCaptions || timelineScrubActive ||
                          scrubStart != nil || trackDrag != nil || timelineHeldClip != nil || timelinePanTrim != nil)
        case .text(let tool):
            mainClipAction(tool.displayTitle(editingExisting: true), icon: tool.displayIcon(editingExisting: true), applied: tool == .animation && item.hasAppliedOverlayAnimation) { beginTextMode(item, tab: tool.panelTab) }
                .disabled(!editable)
        case .extra(.duplicate):
            mainClipAction(.duplicate, icon: "plus.square.on.square") { duplicateContextualOverlay(item) }.disabled(item.locked == true)
        case .extra(.delete):
            mainClipAction(.delete, icon: "trash", destructive: true) { deleteContextualOverlay(item) }.disabled(item.locked == true)
        case .extra(.more):
            mainClipAction(.more_6e50be, icon: "ellipsis") { contextualMoreTrack = .overlay(item.id) }
        case .extra(.changeSticker):
            mainClipAction(.change, icon: "face.smiling", emphasized: true) { beginStickerMode(item, tab: .collection) }.disabled(!editable)
        case .extra(.transformSticker):
            mainClipAction(.transform, icon: "arrow.up.left.and.arrow.down.right") { beginStickerMode(item, tab: .stickerAdjust) }.disabled(!editable)
        case .extra(.animateSticker):
            mainClipAction(.animation, icon: "sparkles", applied: item.hasAppliedOverlayAnimation) { beginStickerMode(item, tab: .animation) }.disabled(!editable)
        case .extra(.trackSticker):
            overlayTrackingButton(item)
        default: EmptyView()
        }
    }

    func overlayTransformMenu(_ item: CanvasOverlay) -> some View {
        mainClipAction(.transform, icon: "arrow.up.left.and.arrow.down.right") { beginTextMode(item, tab: .transform) }
            .disabled(item.locked == true || item.hidden == true)
    }

    func overlayOrderButton(_ item: CanvasOverlay) -> some View {
        mainClipAction(.compositingOrder, icon: "square.3.layers.3d") {
            beginLayerOrder(item.id)
        }.disabled(item.locked == true)
    }

    func beginLayerOrder(_ id: UUID) {
        guard layerOrderRequest == nil, frameArtworkAvailable else { return }
        pausePlayback()
        layerOrderRequest = LayerOrderRequest(revision: editorProject, time: playhead, selectedID: id)
    }

    func commitLayerOrder(_ ids: [UUID], request: LayerOrderRequest) -> Bool {
        guard editorProject == request.revision,
              let next = request.reorderedProject(ids) else { return false }
        if next == project { return true }
        guard commitEditorChange(next) else { return false }
        refreshPreview()
        return true
    }

    func contextualOptionButton(_ option: ContextualLayerOption, icon: String, title: String? = nil, applied: Bool = false) -> some View {
        mainClipAction(title ?? option.displayKey, icon: icon, applied: applied) {
            pausePlayback(); if option == .tracking { trackingBoxSize = 0.2; subjectTrackingError = nil }; contextualOption = option
        }
    }

    private func overlayTrackingButton(_ item: CanvasOverlay) -> some View {
        contextualOptionButton(.tracking, icon: "viewfinder", title: trackingOverlay ? AppString.tracking.rawValue : AppString.subjectTracking.rawValue, applied: item.subjectTrackingApplied)
            .disabled(item.locked == true || item.hidden == true || trackingOverlay ||
                (item.subjectTracking == nil && item.subjectTrackingRange(at: playhead, duration: project.duration) == nil))
            .accessibilityIdentifier(item.text == nil ? "editor.sticker.subjectTracking" : "editor.text.subjectTracking")
    }

    private func removeOverlayTracking(_ item: CanvasOverlay) {
        guard !trackingOverlay, var overlays = project.overlays,
              let index = overlays.firstIndex(where: { $0.id == item.id }),
              overlays[index].locked != true, overlays[index].hidden != true,
              overlays[index].subjectTracking != nil else { return }
        overlays[index].clearSubjectTracking(duration: project.duration)
        var next = project
        next.overlays = overlays
        if commitEditorChange(next) {
            contextualOption = nil
            refreshPreview()
        }
    }

    func contextualOptionsPanel(_ option: ContextualLayerOption, item: CanvasOverlay? = nil, layer: VideoLayer? = nil) -> some View {
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: option.displayKey) {
                EditorBackButton(label: AppString.back_2df068.rawValue) {
                    subjectTrackingError = nil
                    contextualOption = nil
                }.disabled(option == .tracking && trackingOverlay)
            } trailing: { EmptyView() }
            if option == .tracking && trackingOverlay {
                ScrollView { subjectTrackingStatus() }.id("subjectTrackingProgress")
            } else {
            ScrollView {
                if option == .tracking {
                    subjectTrackingStatus()
                    trackingSizeControl()
                        .disabled(item?.locked == true || layer?.locked == true)
                        .padding(.horizontal, 10)
                }
                EditorActionGrid {
                    if let item {
                        switch option {
                        case .rotation:
                            mainClipAction(.left15, icon: "rotate.left") { editOverlay(item) { $0.setRotation($0.rotation(at: playhead) - 15, at: playhead) } }
                            mainClipAction(.right15, icon: "rotate.right") { editOverlay(item) { $0.setRotation($0.rotation(at: playhead) + 15, at: playhead) } }

                        case .spacing:
                            mainClipAction(.increaseLetterSpacing, icon: "arrow.left.and.right") { editOverlay(item) { $0.letterSpacing = min(10, ($0.letterSpacing ?? 0) + 1) } }
                            mainClipAction(.decreaseLetterSpacing, icon: "textformat") { editOverlay(item) { $0.letterSpacing = max(-2, ($0.letterSpacing ?? 0) - 1) } }
                            mainClipAction(.increaseLineSpacing, icon: "arrow.up.and.down") { editOverlay(item) { $0.lineSpacing = min(12, ($0.lineSpacing ?? 0) + 1) } }
                            mainClipAction(.decreaseLineSpacing, icon: "text.alignleft") { editOverlay(item) { $0.lineSpacing = max(0, ($0.lineSpacing ?? 0) - 1) } }
                        case .tracking:
                            if item.subjectTracking != nil {
                                mainClipAction(.removeTracking, icon: "xmark.circle", destructive: true) {
                                    removeOverlayTracking(item)
                                }.disabled(trackingOverlay || item.hidden == true)
                            }
                            trackingChoices { size in
                                guard let current = project.canvasOverlays.first(where: { $0.id == item.id }) else { return }
                                trackOverlay(current, boxSize: size)
                            }
                                .disabled(trackingOverlay || item.subjectTrackingRange(at: playhead, duration: project.duration) == nil)
                        case .timing:
                            mainClipAction(.showFromPlayhead, icon: "arrow.right.to.line") { editOverlay(item) { $0.visibleFrom = playhead; $0.animationReference = nil } }
                                .disabled(playhead >= (item.visibleUntil ?? project.duration))
                            mainClipAction(.showUntilPlayhead, icon: "arrow.left.to.line") { editOverlay(item) { $0.visibleUntil = playhead; $0.animationReference = nil } }
                                .disabled(playhead <= (item.visibleFrom ?? 0))
                        }
                    } else if let layer, option == .tracking {
                        trackingChoices { size in
                            guard let current = project.videoLayers?.first(where: { $0.id == layer.id }) else { return }
                            trackVideoLayer(current, boxSize: size)
                        }
                            .disabled(trackingOverlay || playhead < layer.start || playhead >= layer.start + layer.clip.duration)
                    }
                }.disabled(item?.locked == true || layer?.locked == true || (option == .tracking && trackingOverlay))
                    .padding(10)
            }.scrollIndicators(.visible).id(option)
            }
        }.background(AppTheme.background)
    }

    @inline(never)
    private func subjectTrackingStatus() -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 8) {
            if trackingOverlay {
                HStack {
                    Text(AppString.tracking.localized).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(verbatim: subjectTrackingProgress.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                }
                ProgressView(value: subjectTrackingProgress).tint(AppTheme.accent)
                    .accessibilityIdentifier("editor.subjectTracking.progress")
                Button(AppString.cancel.localized) { subjectTrackingTask?.cancel() }
                    .buttonStyle(.bordered).accessibilityIdentifier("editor.subjectTracking.cancel")
            } else {
                Label(AppString.uxTargetSettings.localized, systemImage: "scope").font(.headline)
                Text(AppString.trackingSelectionGuide.localized)
                    .font(.subheadline).foregroundStyle(AppTheme.secondaryText)
                Text(AppString.uxTrackingSizeUnchanged.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                if let error = subjectTrackingError {
                    Text(verbatim: error).font(.subheadline).foregroundStyle(.orange)
                        .accessibilityIdentifier("editor.subjectTracking.error")
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12))
    }

    private func trackingSizeControl() -> some View {
        // 추적 상자만 1% 단위로 조절하며 레이어의 실제 크기는 변경하지 않습니다.
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(AppString.trackingRegionSize.localized)
                Spacer(minLength: 0)
                Text(verbatim: trackingBoxSize.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().foregroundStyle(AppTheme.accent)
            }.font(.caption)
            Slider(value: $trackingBoxSize, in: 0.05...0.8, step: 0.01)
                .tint(AppTheme.accent)
                .accessibilityLabel(AppString.trackingRegionSize.localized)
                .accessibilityValue(trackingBoxSize.formatted(.percent.precision(.fractionLength(0))))
                .accessibilityIdentifier("editor.subjectTracking.regionSize")
        }.padding(8)
    }

    @ViewBuilder
    func trackingChoices(_ action: @escaping (Double) -> Void) -> some View {
        mainClipAction(.startAnalysis, icon: "scope", emphasized: true) { action(trackingBoxSize) }
            .disabled(previewObjectDraft != nil || trackingOverlay || wantsPlayback || previewLoading || previewError != nil || scrubStart != nil)
    }

    func setProjectTextPosition(from item: CanvasOverlay, applyExisting: Bool) {
        guard !overlayDraftMode, !trackingOverlay, let current = project.canvasOverlays.first(where: { $0.id == item.id }),
              current.text != nil, current.locked != true,
              let position = ProjectTextPosition(x: current.x, y: current.y) else { return }
        var next = project
        next.defaultTextPosition = position
        if applyExisting {
            // Animated/tracked text and locked items must retain their independently authored paths.
            next.overlays = next.canvasOverlays.map { value in
                guard value.text != nil, value.locked != true, value.subjectTracking == nil,
                      value.motion?.isEmpty != false, !value.visualTracks.hasIndependentPosition else { return value }
                var changed = value
                changed.x = position.x; changed.y = position.y
                return changed
            }
        }
        guard next.defaultTextPosition != project.defaultTextPosition || next.overlays != project.overlays else { return }
        pausePlayback()
        if commitEditorChange(next) { refreshPreview() }
    }

    func overlayMoreGrid(_ item: CanvasOverlay) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if item.text != nil {
                EditorActionSection(title: AppString.textAndCaptions.rawValue) {
            if item.text != nil {
                mainClipAction(.projectDefaultTextPosition, icon: "pin", multilineTitle: true) {
                    setProjectTextPosition(from: item, applyExisting: false)
                }.disabled(item.locked == true || item.hidden == true)
                mainClipAction(.applyProjectTextPosition, icon: "text.aligncenter", multilineTitle: true) {
                    setProjectTextPosition(from: item, applyExisting: true)
                }.disabled(item.locked == true || item.hidden == true)
                mainClipAction(.resetProjectTextPosition, icon: "arrow.counterclockwise", multilineTitle: true) {
                    var next = project; next.defaultTextPosition = nil
                    if commitEditorChange(next) { refreshPreview() }
                }.disabled(project.defaultTextPosition == nil)
                if SubtitleTranslationSupport.isAvailable {
                    mainClipAction(.translateSelection, icon: "character.bubble") {
                        openSubtitleTranslation(selection: [item.id])
                    }.disabled(item.locked == true || item.hidden == true || generatingCaptions)
                }
                let linkedGroups = Set(project.canvasOverlays.compactMap { overlay -> UUID? in
                    guard overlay.text != nil, overlay.subtitleRole != "source", overlay.subtitleRole != "caption",
                          overlay.id == item.id || overlay.subtitleTranslationSourceID == item.id else { return nil }
                    return overlay.subtitleTranslationGroup
                })
                if !linkedGroups.isEmpty {
                    mainClipAction(.manageTranslationGroups, icon: "rectangle.stack") {
                        openSubtitleGroups(groupID: linkedGroups.count == 1 ? linkedGroups.first : nil)
                    }
                }
                mainClipAction(generatingSpeech ? AppString.generating.rawValue : AppString.textToSpeech.rawValue, icon: "waveform") {
                    pausePlayback()
                    speechGenerationItem = item
                }
                    .disabled(item.locked == true || item.hidden == true || generatingSpeech || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
                }.id("text")
            }
            if item.text != nil {
                EditorActionSection(title: AppString.motionAndAdjustments.rawValue) {
                    overlayTrackingButton(item)
                    overlayTransformMenu(item)
                }.id("motion")
                EditorActionSection(title: AppString.advanced.rawValue) {
                    ForEach([SharedTextTool.outline, .shadow, .spacing, .placement, .advanced]) { tool in
                        orderedOverlayAction(.text(tool), item: item, editable: item.locked != true && item.hidden != true)
                    }
                }.id("format")
            }
            EditorActionGrid { overlayOrderButton(item) }.id("placement")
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
        activeTool = .trim; mainClipTool = nil; selectedClipID = nil; inspectorOpen = false
        persist(); refreshPreview()
    }

    func contextualPIPPanel(_ layer: VideoLayer, expanded: Bool = false) -> some View {
        let more = contextualMoreTrack == .pip(layer.id)
        return Group {
            if more {
                VStack(spacing: 2) {
                    sharedVideoMenuHeader(title: AppString.editVideoLayer.rawValue, detail: selectedItemDescription ?? layer.clip.duration.timeLabel, more: true) {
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
            EditorActionSection(title: AppString.layerOnly.rawValue) {
                sharedVisualAction(.blend, icon: "square.on.square", layer: layer)
                contextualOptionButton(.tracking, icon: "viewfinder", title: trackingOverlay ? AppString.tracking.rawValue : AppString.subjectTracking.rawValue)
                    .disabled(layer.locked == true || layer.hidden == true || trackingOverlay || playhead < layer.start || playhead >= layer.start + layer.clip.duration)
            }.id("layer")
            EditorActionSection(title: AppString.compositingOrder.rawValue) {
                mainClipAction(.bringToFront, icon: "square.3.layers.3d.top.filled") {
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
            defaultFraction: landscape ? 0.55 : 0.65,label: AppString.layerDetailsEditingArea.rawValue,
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
                if animationDraftPreview { overlayAnimationScrubbing = true }
                if scrubStart == nil { beginTimelineScrub() }
                updateSeekPosition(target)
                requestScrubPreview()
            },
            onScrubCancelled: {
                if scrubStart != nil { finishTimelineScrub(at: playhead) }
            },
            onSeek: { target in
                if animationDraftPreview { overlayAnimationScrubbing = true }
                finishTimelineScrub(at: target)
            })
    }
}


// The overlay array is rendered back-to-front. The workspace displays its reverse.
// Changes stay local until confirmation; locked entries retain their relative order.
struct LayerOrderRequest: Identifiable {
    let id = UUID()
    let revision: EditorProjectState
    let time: Double
    let selectedID: UUID

    var frontToBack: [CanvasOverlay] { Array(revision.project.canvasOverlays.reversed()) }

    func reorderedProject(_ ids: [UUID]) -> EditProject? {
        let original = frontToBack
        guard ids.count == original.count, Set(ids).count == ids.count,
              Set(ids) == Set(original.map(\.id)) else { return nil }
        let byID = Dictionary(uniqueKeysWithValues: original.map { ($0.id, $0) })
        let ordered = ids.compactMap { byID[$0] }
        guard original.filter({ $0.locked == true }).map(\.id) ==
              ordered.filter({ $0.locked == true }).map(\.id) else { return nil }
        var next = revision.project
        next.overlays = Array(ordered.reversed())
        return next
    }
}

struct LayerOrderWorkspace: View {
    let request: LayerOrderRequest
    let library: ProjectLibrary
    let commit: ([UUID]) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [CanvasOverlay]
    @State private var selected: UUID
    @State private var previewImage: CGImage?
    @State private var previewError: String?
    @State private var saveError = false
    @State private var rendering = true
    @State private var retry = UUID()

    init(request: LayerOrderRequest, library: ProjectLibrary, commit: @escaping ([UUID]) -> Bool) {
        self.request = request; self.library = library; self.commit = commit
        _rows = State(initialValue: request.frontToBack)
        _selected = State(initialValue: request.selectedID)
    }

    private var ids: [UUID] { rows.map(\.id) }
    private var selectedIndex: Int? { rows.firstIndex { $0.id == selected } }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                EditorWorkspaceHeader(title: AppString.compositingOrder.rawValue) {
                    EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue) { dismiss() }
                } trailing: {
                    EditorHeaderActionButton(.confirm, label: AppString.check.rawValue) {
                        if commit(ids) { dismiss() } else { saveError = true }
                    }
                }
                if geometry.size.width > geometry.size.height {
                    HStack(spacing: 12) {
                        previewPanel.frame(maxWidth: .infinity, maxHeight: .infinity)
                        controls.frame(width: min(420, geometry.size.width * 0.48))
                    }.padding(12)
                } else {
                    previewPanel.frame(height: min(300, max(100, geometry.size.height * 0.35))).padding(12)
                    controls
                }
                if saveError {
                    Text(AppString.saveFailedRetry.localized).font(.footnote)
                        .foregroundStyle(.orange).padding(8)
                }
            }
        }
        .foregroundStyle(AppTheme.primaryText).background(AppTheme.background)
        .interactiveDismissDisabled(true)
        .task(id: ids.map(\.uuidString).joined(separator: "|") + retry.uuidString) { await renderPreview() }
    }

    private var previewPanel: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color.black)
            if let previewImage {
                Image(decorative: previewImage, scale: 1).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if rendering { ProgressView().tint(.white).padding(12).background(.regularMaterial, in: Capsule()) }
            if let previewError {
                VStack(spacing: 8) {
                    Text(verbatim: previewError).font(.caption).multilineTextAlignment(.center)
                    Button(AppString.retry.localized) { retry = UUID() }.buttonStyle(.bordered)
                }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .accessibilityLabel(AppString.preview.localized)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                Label(AppString.bringToFront.localized, systemImage: "arrow.up")
                Spacer()
                Text(verbatim: request.time.timeLabel).monospacedDigit()
            }.font(.caption).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 16)
            List {
                ForEach(rows) { item in
                    Button {
                        selected = item.id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.drawing != nil ? "pencil.tip" : item.text != nil ? "textformat" : "face.smiling")
                                .font(.system(size: 18, weight: .medium))
                                .frame(width: 40, height: 40)
                                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: item.text?.isEmpty == false ? (item.text ?? "") : (item.drawing != nil ? AppString.freehandDrawing.localized : AppString.sticker.localized))
                                    .font(.subheadline.weight(.medium)).lineLimit(1)
                                let range = item.interval(duration: request.revision.project.duration)
                                Text(verbatim: range.lowerBound.timeLabel + " – " + range.upperBound.timeLabel)
                                    .font(.caption).foregroundStyle(AppTheme.secondaryText).monospacedDigit()
                            }
                            Spacer()
                            if item.hidden == true { Image(systemName: "eye.slash").foregroundStyle(AppTheme.secondaryText) }
                            if item.locked == true { Image(systemName: "lock.fill").foregroundStyle(AppTheme.secondaryText) }
                            if selected == item.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected == item.id ? .isSelected : [])
                    .listRowBackground(selected == item.id ? AppTheme.accent.opacity(0.14) : AppTheme.surface)
                    .moveDisabled(item.locked == true)
                }.onMove { source, destination in
                    guard source.allSatisfy({ rows[$0].locked != true }) else { return }
                    rows.move(fromOffsets: source, toOffset: destination)
                    saveError = false
                }
            }.listStyle(.plain).scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
            HStack {
                Label(AppString.sendToBack.localized, systemImage: "arrow.down")
                Spacer()
            }.font(.caption).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 16)
            HStack(spacing: 6) {
                orderAction(.bringToFront, icon: "chevron.up.2", destination: 0)
                orderAction(.moveForward, icon: "chevron.up", destination: max(0, (selectedIndex ?? 0) - 1))
                orderAction(.moveBackward, icon: "chevron.down", destination: min(rows.count - 1, (selectedIndex ?? 0) + 1))
                orderAction(.sendToBack, icon: "chevron.down.2", destination: rows.count - 1)
            }.padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    private func orderAction(_ title: AppString, icon: String, destination: Int) -> some View {
        Button {
            guard let index = selectedIndex, rows[index].locked != true,
                  rows.indices.contains(destination), index != destination else { return }
            let item = rows.remove(at: index)
            rows.insert(item, at: destination)
            saveError = false
        } label: {
            EditorActionTile(title: title.rawValue, icon: icon).frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
            .disabled(selectedIndex.map { rows[$0].locked == true || $0 == destination } ?? true)
    }

    @MainActor private func renderPreview() async {
        guard let scene = request.reorderedProject(ids) else { return }
        rendering = true; previewError = nil
        do {
            // Coalesce rapid reordering before rebuilding a composite frame.
            try await Task.sleep(for: .milliseconds(120))
            let image = try await FrameCaptureService.render(project: scene, library: library, time: request.time, quality: .p720, full: false)
            try Task.checkCancellation()
            previewImage = image; rendering = false
        } catch is CancellationError {} catch {
            guard !Task.isCancelled else { return }
            previewError = error.localizedDescription; rendering = false
        }
    }
}
