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
        if title == "텍스트" {
            audioTimelineTool = nil; audioSpeedDraft = nil; audioFadeDraft = nil
            audioOpenedFromMore = false; audioRevealTrackID = nil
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
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
        activeTool = title
        inspectorOpen = true
        if ["자르기", "캔버스", "효과", "필터"].contains(title) {
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            if selectedClip == nil {
                selectedClipID = project.clips.first(where: { playhead < clipStart($0) + $0.duration })?.id ?? project.clips.last?.id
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
                project.overlays?[index].motion = (old + positions).sorted { $0.time < $1.time }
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
                project.videoLayers?[index].motion = (old + relative).sorted { $0.time < $1.time }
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

    func openSubtitleTranslation(selection: Set<UUID> = []) {
        guard !generatingCaptions, !overlayDraftMode else { return }
        pausePlayback()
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
        guard let overlays = SubtitleTranslationPolicy.applying(original: original, translated: translated,
                to: project.canvasOverlays, options: options) else { return false }
        guard overlays != project.canvasOverlays else { return true }
        pausePlayback(); pushUndo()
        project.overlays = overlays
        persist(); refreshPreview()
        showEditorSnackbar("자막 \(translated.count)개 번역 적용", icon: "character.bubble")
        return true
    }

    func generateCaptions(locale: String, translateAfter: Bool = false) {
        guard !generatingCaptions else { return }
        pausePlayback(); generatingCaptions = true; captionError = nil
        let clips = project.clips
        let projectID = project.id
        Task {
            defer { generatingCaptions = false }
            do {
                let cues = try await OnDeviceCaptions.transcribe(clips: clips, projectID: projectID, library: library, locale: locale)
                guard project.id == projectID, project.clips == clips else { throw CaptionRecognitionError.projectChanged }
                guard !cues.isEmpty else { throw CaptionRecognitionError.noSpeech }
                pushUndo()
                let captions = cues.map { cue in
                    CanvasOverlay(text: cue.text, x: 0.5, y: 0.85, visibleFrom: cue.start, visibleUntil: cue.end,
                                  subtitleRole: "caption", subtitleLanguage: locale)
                }
                project.overlays = project.canvasOverlays + captions
                persist(); refreshPreview()
                showEditorSnackbar("자동 자막 \(cues.count)개를 추가했습니다.", icon: "captions.bubble")
                if translateAfter {
                    if #available(iOS 18.0, *) {
                        subtitleTranslationSelection = Set(captions.map(\.id))
                        showSubtitleTranslation = true
                    }
                }
            } catch is CancellationError {
                // 취소는 오류 경고를 표시하지 않습니다.
            } catch {
                if let error = error as? CaptionRecognitionError {
                    captionError = error.localizedDescription
                } else {
                    let detail = error as NSError
                    captionError = "자동 자막 처리에 실패했습니다.\n" + detail.localizedDescription
                        + "\n(" + detail.domain + " " + String(detail.code) + ")"
                }
            }
        }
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
        VStack(spacing: 2) {
            contextualPanelHeader("텍스트 및 자막", detail: "텍스트 추가 · 프로젝트 자막 관리", more: false) { leaveContextualTools() }
            EditorActionGrid {
                mainClipAction("텍스트 추가", icon: "text.badge.plus", emphasized: true) { beginTextMode(nil) }
                    .disabled(project.duration <= 0)
                mainClipAction(generatingCaptions ? "생성 중…" : "자동 자막", icon: "captions.bubble") {
                    pendingCaptionLocale = nil
                    captionLanguageTranslateAfter = false
                    showCaptionLanguagePicker = true
                }.disabled(generatingCaptions || project.duration <= 0)
                if #available(iOS 18.0, *) {
                    mainClipAction("자막 번역", icon: "character.bubble") { openSubtitleTranslation() }
                        .disabled(!project.canvasOverlays.contains { $0.text != nil && $0.hidden != true && $0.locked != true })
                } else {
                    mainClipAction("자막 번역", icon: "character.bubble") {}
                        .disabled(true).accessibilityHint("iOS 18 이상에서 지원합니다.")
                }
                mainClipAction("SRT 가져오기", icon: "square.and.arrow.down") { showSubtitleImporter = true }
                    .disabled(project.duration <= 0)
                mainClipAction("SRT 내보내기", icon: "square.and.arrow.up") { saveTextSRT() }
                    .disabled(!project.canvasOverlays.contains { $0.text != nil })
                if #available(iOS 18.0, *) {
                    mainClipAction("자동 자막 및 번역", icon: "captions.bubble.fill") {
                        pendingCaptionLocale = nil
                        captionLanguageTranslateAfter = true
                        showCaptionLanguagePicker = true
                    }.disabled(generatingCaptions || project.duration <= 0)
                } else {
                    Color.clear.frame(maxWidth: .infinity).frame(height: 46).accessibilityHidden(true)
                }
            }
        }.padding(.horizontal, 10).padding(.vertical, 2)
            .background(AppTheme.background).accessibilityIdentifier("editor.textCreationPanel")
    }

    func duplicateContextualOverlay(_ item: CanvasOverlay) {
        guard let current = project.canvasOverlays.first(where: { $0.id == item.id }), current.locked != true else { return }
        pushUndo(); var copy = current; copy.id = UUID()
        copy.x = min(0.95, copy.x + 0.05); copy.y = min(0.95, copy.y + 0.05)
        copy.motion = nil
        project.overlays = project.canvasOverlays + [copy]
        overlaySelection = copy.id; selectedTrack = .overlay(copy.id)
        contextualMoreTrack = nil; persist()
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
        return VStack(spacing: 2) {
            contextualPanelHeader((isText ? "텍스트" : "스티커") + (more ? " 편집 · 더보기" : " 편집"), detail: detail, more: more) {
                if more { contextualMoreTrack = nil } else { leaveContextualTools() }
            }
            if more {
                ScrollView {
                    overlayMoreGrid(item)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "overlay.more", category: item.id.uuidString), anchor: .top)
                    .frame(maxHeight: expanded ? .infinity : 160).scrollIndicators(.visible)
            } else {
                EditorActionGrid {
                    mainClipAction(isText ? "편집" : "변경", icon: isText ? "square.and.pencil" : "face.smiling", emphasized: true) {
                        if isText { beginTextMode(item, tab: "입력") }
                        else { beginStickerMode(item, tab: "컬렉션") }
                    }.disabled(!editable)
                    mainClipAction(isText ? "스타일" : "크기", icon: isText ? "paintpalette" : "arrow.up.left.and.arrow.down.right") {
                        if isText { beginTextMode(item, tab: "스타일") }
                        else { beginStickerMode(item, tab: "조절") }
                    }.disabled(!editable)
                    if isText {
                        overlayTransformMenu(item)
                    } else {
                        overlayRotationMenu(item)
                    }
                    mainClipAction("애니메이션", icon: "sparkles") {
                        if isText { beginTextMode(item, tab: "애니메이션") }
                        else { beginStickerMode(item, tab: "애니메이션") }
                    }.disabled(!editable)
                    mainClipAction("복제", icon: "plus.square.on.square") { duplicateContextualOverlay(item) }
                        .disabled(item.locked == true)
                    overlayOrderButton(item)
                    mainClipAction("삭제", icon: "trash", destructive: true) { deleteContextualOverlay(item) }
                        .disabled(item.locked == true)
                    mainClipAction("더보기", icon: "ellipsis") { contextualMoreTrack = .overlay(item.id) }
                }
            }
        }.padding(.horizontal, 10).padding(.vertical, 2).background(AppTheme.background)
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
                            if option == .transform {
                                mainClipAction("초기화", icon: "arrow.counterclockwise") { editOverlay(item) { $0.scale = nil; $0.rotation = nil; $0.opacity = nil; $0.scaleMotion = nil; $0.rotationMotion = nil; $0.opacityMotion = nil } }
                            }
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
                            mainClipAction("재생 헤드부터 표시", icon: "arrow.right.to.line") { editOverlay(item) { $0.visibleFrom = playhead } }
                                .disabled(playhead >= (item.visibleUntil ?? project.duration))
                            mainClipAction("재생 헤드까지 표시", icon: "arrow.left.to.line") { editOverlay(item) { $0.visibleUntil = playhead } }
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
                if #available(iOS 18.0, *) {
                    mainClipAction("선택 번역", icon: "character.bubble") {
                        openSubtitleTranslation(selection: [item.id])
                    }.disabled(item.locked == true || item.hidden == true || generatingCaptions)
                }
                contextualOptionButton(.speech, icon: "waveform", title: generatingSpeech ? "생성 중…" : "음성 생성")
                    .disabled(item.locked == true || generatingSpeech || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
                }.id("text")
                EditorActionSection(title: "서식") {
            if item.text != nil {
                mainClipAction("서식 전체 적용", icon: "paintbrush") {
                    pushUndo()
                    for index in (project.overlays ?? []).indices where project.overlays?[index].text != nil && project.overlays?[index].locked != true {
                        project.overlays?[index].applyTextStyle(from: item)
                    }
                    persist()
                }.disabled(item.locked == true)
                mainClipAction("높이 자동", icon: "arrow.up.and.down") { editOverlay(item) { $0.textBoxHeight = nil } }
                    .disabled(item.locked == true || item.textBoxHeight == nil)
                contextualOptionButton(.spacing, icon: "text.alignleft").disabled(item.locked == true)
            }
                }.id("style")
            }
            EditorActionSection(title: "움직임 및 조절") {
            contextualOptionButton(.tracking, icon: "viewfinder", title: trackingOverlay ? "추적 중…" : "피사체 추적")
                .disabled(item.locked == true || trackingOverlay || playhead < (item.visibleFrom ?? 0) || playhead >= (item.visibleUntil ?? project.duration))
            if item.text != nil {
                overlayTransformMenu(item)
                contextualOptionButton(.opacity, icon: "circle.lefthalf.filled").disabled(item.locked == true)
            }
            }.id("motion")
            EditorActionSection(title: "배치 및 보호") {
            contextualOptionButton(.timing, icon: "clock").disabled(item.locked == true)
            overlayOrderButton(item)
            mainClipAction(item.hidden == true ? "표시" : "숨기기", icon: item.hidden == true ? "eye" : "eye.slash") {
                editOverlay(item) { $0.hidden = $0.hidden != true }
            }.disabled(item.locked == true)
            mainClipAction(item.locked == true ? "잠금 해제" : "잠금", icon: item.locked == true ? "lock.open" : "lock") {
                guard let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                pushUndo(); project.overlays?[index].locked = item.locked != true; persist()
            }
            }.id("protect")
        }.scrollTargetLayout().padding(.bottom, 2)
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
        let editable = layer.locked != true && layer.hidden != true
        return VStack(spacing: 2) {
            contextualPanelHeader(more ? "영상 레이어 편집 · 더보기" : "영상 레이어 편집", detail: layer.clip.duration.timeLabel, more: more) {
                if more { contextualMoreTrack = nil } else { leaveContextualTools() }
            }
            if more {
                ScrollView { pipMoreGrid(layer) }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "pip.more", category: layer.id.uuidString), anchor: .top)
                    .frame(maxHeight: expanded ? .infinity : 160).scrollIndicators(.visible)
            } else {
                EditorActionGrid {
                    pipAdjustmentButton(.scale, icon: "arrow.up.left.and.arrow.down.right", layer: layer)
                    pipAdjustmentButton(.rotation, icon: "rotate.right", layer: layer)
                    mainClipAction("합성", icon: "square.on.square", emphasized: true) { beginAdvancedVisual(.blend, layer: layer) }.disabled(!editable)
                    mainClipAction("마스크", icon: "circle.dashed") { beginAdvancedVisual(.mask, layer: layer) }.disabled(!editable)
                    mainClipAction("복제", icon: "plus.square.on.square") { duplicateContextualPIP(layer) }.disabled(layer.locked == true)
                    pipAdjustmentButton(.volume, icon: "speaker.wave.2", layer: layer)
                    mainClipAction("삭제", icon: "trash", destructive: true) { deleteContextualPIP(layer) }.disabled(layer.locked == true)
                    mainClipAction("더보기", icon: "ellipsis") { contextualMoreTrack = .pip(layer.id) }
                }
            }
        }.padding(.horizontal, 10).padding(.vertical, 2).background(AppTheme.background)
            .accessibilityIdentifier("editor.pipContextPanel")
    }

    func pipAdjustmentButton(_ tab: AdvancedVisualTab, icon: String, layer: VideoLayer) -> some View {
        mainClipAction(tab.rawValue, icon: icon) { beginAdvancedVisual(tab, layer: layer) }
            .disabled(layer.locked == true || layer.hidden == true || audioBusy)
    }

    func pipMoreGrid(_ layer: VideoLayer) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            EditorActionSection(title: "영상 조절") {
            pipAdjustmentButton(.rotation, icon: "rotate.right", layer: layer)
            pipAdjustmentButton(.position, icon: "arrow.up.and.down.and.arrow.left.and.right", layer: layer)
            pipAdjustmentButton(.opacity, icon: "circle.lefthalf.filled", layer: layer)
            pipAdjustmentButton(.speed, icon: "speedometer", layer: layer)
            pipAdjustmentButton(.volume, icon: "speaker.wave.2", layer: layer)
            pipAdjustmentButton(.chroma, icon: "eyedropper", layer: layer)
            pipAdjustmentButton(.cutout, icon: "person.crop.rectangle", layer: layer)
            pipAdjustmentButton(.animation, icon: "sparkles", layer: layer)
            contextualOptionButton(.tracking, icon: "viewfinder", title: trackingOverlay ? "추적 중…" : "피사체 추적")
                .disabled(layer.locked == true || trackingOverlay || playhead < layer.start || playhead >= layer.start + layer.clip.duration)
            mainClipAction("위치 초기화", icon: "arrow.counterclockwise") { editLayer(layer) { $0.x = nil; $0.y = nil; $0.motion = nil } }
                .disabled(layer.locked == true)
            }.id("visual")
            EditorActionSection(title: "배치 및 보호") {
            mainClipAction("맨 앞으로", icon: "square.3.layers.3d.top.filled") {
                pushUndo(); project.videoLayers = (project.videoLayers ?? []).filter { $0.id != layer.id } + [layer]; persist(); refreshPreview()
            }.disabled(layer.locked == true)
            mainClipAction(layer.hidden == true ? "표시" : "숨기기", icon: layer.hidden == true ? "eye" : "eye.slash") {
                editLayer(layer) { $0.hidden = $0.hidden != true }
            }.disabled(layer.locked == true)
            mainClipAction(layer.locked == true ? "잠금 해제" : "잠금", icon: layer.locked == true ? "lock.open" : "lock") {
                guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }) else { return }
                pushUndo(); project.videoLayers?[index].locked = layer.locked != true; persist()
            }
            }.id("protect")
            EditorActionSection(title: "레이어 관리") {
            mainClipAction("PIP 추가", icon: "plus.rectangle.on.rectangle") {
                pausePlayback(); addingVideoLayer = true; showAddPicker = true
            }.disabled(importing || project.duration <= playhead)
            layerManagementMenu
            }.id("manage")
        }.scrollTargetLayout().padding(.bottom, 2)
    }

    // MARK: - 오디오 전용 편집 화면
}


extension EditorView {
    func contextualDetailLayout(size: CGSize, range: ClosedRange<Double>, panel: AnyView) -> some View {
        let landscape = size.width > size.height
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
    func standardSelectionTimeStrip(range: ClosedRange<Double>, keys: [Double] = []) -> some View {
        EditorSelectionTimeStrip(range: range,time: playhead,keys: keys,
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
