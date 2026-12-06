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

// One source of truth for main and overlay video tool order, names and icons.
enum SharedVideoTool: String, CaseIterable, Identifiable, Hashable {
    case split, speed, rotation, crop, scale
    case position, volume, opacity, animation, mask
    case duplicate, delete, more
    var titleKey: AppString {
        switch self {
        case .split: return .split
        case .speed: return .speed
        case .rotation: return .rotate
        case .crop: return .crop
        case .scale: return .scale
        case .position: return .position
        case .volume: return .volume
        case .opacity: return .opacity
        case .animation: return .animation
        case .mask: return .mask
        case .duplicate: return .duplicate
        case .delete: return .delete
        case .more: return .more_6e50be
        }
    }
    var displayKey: String { titleKey.rawValue }
    var id: String { rawValue }

    // 초안/버튼 선택 상태가 아니라 현재 저장된 영상 속성으로 표시를 계산합니다.
    func isApplied(to clip: EditClip, layer: VideoLayer? = nil) -> Bool {
        let tracks = layer?.visualTracks ?? clip.mainMotion ?? VisualMotionTracks()
        func changed(_ value: Double?, from base: Double = 0) -> Bool {
            guard let value, value.isFinite else { return false }
            return abs(value - base) > 0.000001
        }
        func channelChanged(_ channel: VisualMotionChannel) -> Bool {
            let base = channel.keyframeResetValue
            return tracks[channel]?.contains {
                changed($0.x, from: base) || (channel == .position && changed($0.y, from: base))
            } == true
        }
        switch self {
        case .speed:
            return changed(clip.speed, from: 1) || clip.derivedEditType == .curve
        case .rotation:
            return changed((clip.rotationDegrees ?? 0).truncatingRemainder(dividingBy: 360)) ||
                changed(layer?.rotation) || clip.mirrored == true || channelChanged(.rotation)
        case .crop:
            return clip.crop?.isIdentity == false
        case .scale:
            return changed(layer?.scale, from: 1) || changed(layer?.axisScaleX, from: 1) ||
                changed(layer?.axisScaleY, from: 1) || [.scale, .scaleX, .scaleY].contains(where: channelChanged)
        case .position:
            if let layer {
                // PIP 기본 좌표는 소스 크기/슬롯에 의존하므로 명시적 위치만 판단합니다.
                return layer.x != nil || layer.y != nil || [.position, .positionX, .positionY].contains {
                    tracks[$0]?.isEmpty == false
                }
            }
            return [.position, .positionX, .positionY].contains(where: channelChanged)
        case .volume:
            return changed(clip.volume.map { Double($0) }, from: layer == nil ? 1 : 0) ||
                clip.originalAudioSettings?.muted == true || clip.originalAudioSettings?.volumePoints?.contains {
                    changed($0.value, from: 1)
                } == true
        case .opacity:
            return changed(layer?.opacity, from: 1) || channelChanged(.opacity)
        case .animation:
            // Apple 프리셋은 모션 키로 저장됩니다. 수동 모션도 같은 의미로 표시하되
            // 단일 정적 키나 값이 모두 같은 키는 애니메이션으로 표시하지 않습니다.
            return (VisualMotionChannel.transformChannels + VisualMotionChannel.extraTransformChannels + [.positionX, .positionY]).contains { channel in
                guard let keys = tracks[channel], let first = keys.first else { return false }
                return keys.dropFirst().contains { changed($0.x, from: first.x) || changed($0.y, from: first.y) }
            }
        case .mask:
            if let mask = clip.advancedMask { return mask.shape != "none" }
            return (layer?.maskShape ?? (layer?.circleMask == true ? "circle" : "none")) != "none"
        case .more:
            return clip.advancedChroma != nil || layer?.greenScreen == true || clip.automaticCutout != nil ||
                clip.mainPanRange != nil || clip.derivedEditLabel != nil
        case .split, .duplicate, .delete:
            return false
        }
    }

    var icon: String {
        switch self {
        case .split: return "scissors"
        case .speed: return "speedometer"
        case .rotation: return "rotate.right"
        case .crop: return "crop"
        case .scale: return "arrow.up.left.and.arrow.down.right"
        case .position: return "arrow.up.and.down.and.arrow.left.and.right"
        case .volume: return "speaker.wave.2"
        case .opacity: return "circle.lefthalf.filled"
        case .animation: return "sparkles"
        case .mask: return "circle.dashed"
        case .duplicate: return "plus.square.on.square"
        case .delete: return "trash"
        case .more: return "ellipsis"
        }
    }
}

// 화면 폭과 상관없이 한 기능은 하나의 메뉴에만 배치합니다.
enum EditorVideoMenuCatalog {
    static let globalTools: [(String, EditorPrimaryTool)] = [("scissors", .trim), ("speaker.wave.2", .audio),
        ("textformat", .text), ("star", .sticker), ("rectangle.on.rectangle", .videoLayer),
        ("camera.filters", .filters), ("sparkles", .effects), ("rectangle", .canvas)]
    static let moreVisualTabs: [AdvancedVisualTab] = [.chroma, .cutout]

    // 전체 도구의 표시도 현재 선택한 메인 영상에 한정합니다.
    static func isApplied(_ title: EditorPrimaryTool, clip: EditClip?, canvas: String?) -> Bool {
        if title == .canvas, canvas != nil { return true }
        guard let clip else { return false }
        func changed(_ value: Double?, from base: Double = 0) -> Bool {
            guard let value, value.isFinite else { return false }
            return abs(value - base) > 0.000001
        }
        switch title {
        case .trim:
            return SharedVideoTool.allCases.contains { $0.isApplied(to: clip) }
        case .effects:
            return clip.allEffects.contains { $0.intensity > 0 && $0.end > $0.start }
        case .filters:
            let neutral = RGBCurves()
            let curves = clip.rgbCurves
            let hasCurves = curves.map {
                ($0.master ?? neutral.red) != neutral.red || $0.red != neutral.red ||
                    $0.green != neutral.green || $0.blue != neutral.blue
            } ?? false
            return (clip.tintFilter.map { ColorFilterCatalog.byID[$0] != nil } == true && (clip.filterIntensity ?? 1) > 0) ||
                (clip.lutFile != nil && (clip.lutIntensity ?? 1) > 0) || hasCurves ||
                (clip.hslAdjustments ?? HSLAdjustments()) != HSLAdjustments() ||
                changed(clip.brightness) || changed(clip.contrast, from: 1) ||
                changed(clip.saturation, from: 1) || changed(clip.exposure) ||
                changed(clip.warmth) || changed(clip.hue) || changed(clip.highlights, from: 1) ||
                changed(clip.shadows) || changed(clip.sharpness) || changed(clip.vignetteAmount) ||
                clip.advancedColor?.isNeutral == false ||
                VisualMotionChannel.colorChannels.contains { clip.mainMotion?[$0]?.isEmpty == false }
        case .canvas:
            return (clip.backdrop != nil && CanvasBackdrop.parse(clip.backdrop) != .solid("000000")) || clip.backgroundFile != nil || clip.canvasFill == true ||
                changed(clip.canvasScale, from: 1) || changed(clip.canvasCenterX ?? clip.canvasX ?? clip.alignment, from: 0.5) ||
                changed(clip.canvasCenterY ?? clip.canvasY, from: 0.5)
        default:
            return false
        }
    }
}

private enum EditorStandardToolRoute {
    case main(EditClip, MainClipTool)
    case audio(AudioCue)
    case legacyAudio(String)
    case overlay(CanvasOverlay)
    case textCreation
    case pip(VideoLayer)
    case navigation
}

// 편집 상태는 EditorView가 단일 소유하며 기능별 메서드만 분리합니다.
extension EditorView {
    var selectedItemDescription: String? {
        if let selectedTrack {
            return studioTracks.first(where: { $0.id == selectedTrack })?.title
        }
        guard let clip = selectedClip, let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return nil }
        return AppString.clipValueValue_352193.format( String(describing: index + 1), String(describing: clip.duration.timeLabel))
    }

    private var standardToolRoute: EditorStandardToolRoute {
        if activeTool == .trim, selectedTrack == nil, let clip = selectedClip, let tool = mainClipTool {
            return .main(clip, tool)
        } else if activeTool == .audio, let cue = selectedAudioCue {
            return .audio(cue)
        } else if activeTool == .audio, selectedTrack == .music, let file = project.musicFile {
            return .legacyAudio(file)
        } else if let item = selectedInspectorOverlay {
            return .overlay(item)
        } else if activeTool == .text {
            return .textCreation
        } else if activeTool == .videoLayer,
                  let layer = project.videoLayers?.first(where: { $0.id == pipSelection }),
                  selectedTrack == .pip(layer.id) {
            return .pip(layer)
        }
        return .navigation
    }

    var standardToolPanelMode: EditorStandardPanelLayout.Mode {
        if advancedVisualDraft != nil || showLayerManagementPanel || contextualOption != nil { return .trackEditing }
        switch standardToolRoute {
        case .navigation:
            if hasContextualInspectorActions {
                return inspectorOpen ? .inspectorExpanded : .inspectorCollapsed
            }
            return .navigation
        default:
            return .trackEditing
        }
    }

    var usesSingleRowTools: Bool {
        guard !compoundSelecting, activeCompoundGroup == nil, !textMode, advancedVisualDraft == nil, !showLayerManagementPanel, contextualOption == nil else { return false }
        switch standardToolRoute {
        case .main(_, let tool): return tool == .actions
        case .overlay, .pip: return contextualMoreTrack == nil
        case .legacyAudio: return false
        default: return true
        }
    }

    func returnToGeneralToolsKeepingSelection() {
        guard !audioBusy else { return }
        discardMainClipRotationDraft()
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        contextualMoreTrack = nil; contextualOption = nil
        audioTimelineTool = nil; audioSpeedDraft = nil; audioFadeDraft = nil
        audioRevealTrackID = nil
        activeTool = .trim; inspectorOpen = false
    }

    var usesDedicatedTrackWorkspace: Bool {
        guard !compoundSelecting, activeCompoundGroup == nil, motionDraft == nil else { return false }
        if advancedVisualDraft != nil || showLayerManagementPanel || contextualOption != nil { return true }
        switch standardToolRoute {
        case .main(_, let tool): return tool != .actions
        case .overlay, .pip: return contextualMoreTrack != nil
        default: return false
        }
    }

    var dedicatedWorkspaceIsMenu: Bool {
        if showLayerManagementPanel || contextualMoreTrack != nil { return contextualOption == nil && advancedVisualDraft == nil }
        if case .main(_, let tool) = standardToolRoute { return tool == .more }
        return false
    }

    func dedicatedTrackWorkspace(size: CGSize) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        let range: ClosedRange<Double> = {
            if showLayerManagementPanel || contextualOption == .timing { return 0...max(0,project.duration) }
            if let track = selectedTrack, let row = studioTracks.first(where: { $0.id == track }) {
                return row.start...max(row.start,row.end)
            }
            if let clip = selectedClip, let segment = timelineMainSegments.first(where: { $0.clip.id == clip.id }) {
                return segment.start...max(segment.start,segment.start + clip.duration)
            }
            return 0...max(0,project.duration)
        }()
        return EditorResizableSplit(size: size, storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: AppString.detailEditingArea.rawValue,
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: VStack(spacing: 0) {
                AnyView(preview).frame(maxWidth: .infinity,maxHeight: .infinity)
                if !dedicatedWorkspaceIsMenu {
                    // 마스크/애니메이션 등 시간축 편집이 목적이 아닌 도구에는
                    // 선택 구간 눈금조차 추가하지 않고 실제 영상 재생만 제공합니다.
                    if advancedVisualDraft == nil || advancedVisualTab.usesSelectionTimeStrip {
                        standardSelectionTimeStrip(range: detailPlaybackRange ?? range)
                    }
                    playbackControls(precision: advancedVisualDraft == nil || advancedVisualTab != .animation,
                                     showKeyframe: false)
                }
            }, panel: GeometryReader { geometry in
                standardToolPanel(height: geometry.size.height)
            })
    }

    // 단일 행은 고정 높이, 실제 설정 및 더보기는 기존 상세 편집 패널을 유지합니다.
    func standardToolPanel(height: CGFloat) -> some View {
        return Group {
            if compoundSelecting {
                ScrollView { compoundSelectionPanel }
            } else if let group = activeCompoundGroup {
                ScrollView { compoundGroupPanel(group) }
            } else if textMode {
                textModePanel(scrollOptions: true)
            } else if let draft = advancedVisualDraft {
                VStack(spacing: 0) {
                    inlineDraftHeader(title: advancedVisualTab.displayKey,
                        cancel: { finishAdvancedVisual(save: false) },
                        confirm: { finishAdvancedVisual(save: true) })
                    advancedVisualControls(draft, resetOnly: true)
                    ScrollView {
                        advancedVisualControls(draft)
                            .padding(.horizontal, EditorInlinePanelMetrics.horizontal)
                            .padding(.top, EditorInlinePanelMetrics.contentTop)
                            .padding(.bottom, EditorInlinePanelMetrics.controlSpacing)
                        advancedVisualScopeFooter(draft)
                    }.scrollIndicators(.visible).id(advancedVisualTab)
                }
            } else if case let .main(clip, tool) = standardToolRoute, tool == .speed || tool == .rotation {
                VStack(spacing: 0) {
                    inlineDraftHeader(title: tool.displayKey,
                        cancel: { leaveMainClipPanel(tool: tool, clipID: clip.id) },
                        confirm: {
                            if tool == .speed { commitMainClipSpeed() } else { commitMainClipRotation() }
                        })
                    mainClipResetRow(tool)
                    ScrollView {
                        Group {
                            if tool == .speed, let draft = mainClipSpeedDraft {
                                mainClipSpeedControls(draft)
                            } else if tool == .rotation, let draft = mainClipRotationDraft {
                                mainClipRotationControls(draft)
                            }
                        }
                        .padding(.horizontal, EditorInlinePanelMetrics.horizontal)
                        .padding(.top, EditorInlinePanelMetrics.contentTop)
                        .padding(.bottom, EditorInlinePanelMetrics.buttonSpacing)
                    }.scrollIndicators(.visible).id(tool)
                }
            } else if usesSingleRowTools || showLayerManagementPanel || contextualOption != nil {
                // 자체 ScrollView를 가진 관리/레이어 옵션은 이중 세로 스크롤을 만들지 않습니다.
                toolPanel.frame(maxWidth: .infinity)
            } else {
                ScrollView(.vertical) {
                    toolPanel.frame(maxWidth: .infinity)
                }.scrollIndicators(.visible)
            }
        }
        .frame(height: height)
        .background(AppTheme.background)
        .accessibilityIdentifier("editor.standardToolPanel")
    }

    func inlineDraftHeader(title: String, cancel: @escaping () -> Void, confirm: @escaping () -> Void) -> some View {
        EditorWorkspaceHeader(title: title) {
            EditorHeaderActionButton(.cancel, label: AppString.cancelEditing.rawValue) { cancel() }
        } trailing: {
            EditorHeaderActionButton(.confirm, label: AppString.finishEditing.rawValue) { confirm() }
        }.accessibilityIdentifier("editor.inlineDraftHeader")
    }

    @ViewBuilder
    var toolPanel: some View {
        if showLayerManagementPanel {
            layerManagementPanel
        } else if let option = contextualOption, let item = selectedInspectorOverlay {
            contextualOptionsPanel(option, item: item)
        } else if let option = contextualOption, let layer = project.videoLayers?.first(where: { $0.id == pipSelection }),
                  selectedTrack == .pip(layer.id) {
            contextualOptionsPanel(option, layer: layer)
        } else {
            switch standardToolRoute {
            case let .main(clip, tool): mainClipPanel(clip, tool: tool)
            case let .audio(cue): audioTimelinePanel(cue)
            case let .legacyAudio(file): audioLegacyTimelinePanel(file)
            case let .overlay(item): contextualOverlayPanel(item, expanded: true)
            case .textCreation: textCreationPanel
            case let .pip(layer): contextualPIPPanel(layer, expanded: true)
            case .navigation: generalToolPanel
            }
        }
    }

    // 타임라인에서 메인 클립을 탭하면 전용 메뉴로 전환하고 전체 도구로 돌아갈 수 있습니다.
    @ViewBuilder
    func mainClipPanel(_ clip: EditClip, tool: MainClipTool) -> some View {
        if tool == .actions {
            EditorSingleRowActions(back: { leaveMainClipPanel(tool: tool, clipID: clip.id) }, memory: browseMemory, scope: EditorBrowseMemory.trackToolScope("main",id:clip.id)) {
                sharedVideoActionGrid(clip, layer: nil)
            }.frame(height: EditorToolbarMetrics.rowHeight).accessibilityIdentifier("editor.mainClipPanel")
        } else {
        VStack(spacing: 2) {
            mainClipPanelHeader(clip, tool: tool)
            mainClipResetRow(tool)
            Group {
                switch tool {
                case .actions:
                    mainClipActionGrid(clip)
                case .speed:
                    if let draft = mainClipSpeedDraft {
                        mainClipSpeedControls(draft)
                    } else {
                        Text(AppString.selectTheClipAgain.localized).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    }
                case .rotation:
                    if let draft = mainClipRotationDraft {
                        mainClipRotationControls(draft)
                    }
                case .more:
                    mainClipMoreControls
                }
            }
            // 완료/뒤로 탭 순간에 패널 높이가 바뀌어 다른 컨트롤을 누르는 일을 방지합니다.
            .frame(minHeight: EditorActionLayout.standardGridHeight, alignment: .top)
        }
        .padding(.horizontal, 10).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(AppTheme.background)
        .contentShape(Rectangle())
        .accessibilityIdentifier("editor.mainClipPanel")
        }
    }

    func sharedVideoMenuHeader(title: String, detail: String, more: Bool, back: @escaping () -> Void) -> some View {
        EditorTrackPanelHeader(title: more ? AppString.valueMore.format( FrameLocalization.text(title)) : title, subtitle: detail,
                               backTitle: more ? AppString.back_2df068.rawValue : AppString.allTools.rawValue, back: back) { EmptyView() }
    }

    @ViewBuilder
    func mainClipPanelHeader(_ clip: EditClip, tool: MainClipTool, detail: Bool = false) -> some View {
        if tool == .actions || tool == .more {
            sharedVideoMenuHeader(title: AppString.editVideo.rawValue, detail: selectedItemDescription ?? clip.duration.timeLabel,
                                  more: tool == .more) { leaveMainClipPanel(tool: tool, clipID: clip.id) }
        } else {
            EditorTrackPanelHeader(title: tool.displayKey,
            subtitle: selectedItemDescription ?? clip.duration.timeLabel,
            backTitle: tool == .actions ? AppString.allTools.rawValue : (tool == .speed || tool == .rotation ? AppString.cancel.rawValue : AppString.back_2df068.rawValue),
            back: { leaveMainClipPanel(tool: tool, clipID: clip.id) }) {
                if tool == .speed {
                    EditorHeaderActionButton(.confirm, label: AppString.videoSpeedChanged.rawValue) { commitMainClipSpeed() }
                        .disabled(audioBusy || mainClipSpeedDraft?.original != clip)
                        .accessibilityIdentifier("editor.mainClipSpeed.done")
                } else if tool == .rotation {
                    EditorHeaderActionButton(.confirm, label: AppString.videoRotationApplied.rawValue) { commitMainClipRotation() }
                        .disabled(audioBusy || mainClipRotationDraft?.original != clip)
                }
            }
        }
    }

    func mainClipAction(_ title: AppString, icon: String, destructive: Bool = false,
                        emphasized: Bool = false, multilineTitle: Bool = false, applied: Bool = false,
                        action: @escaping () -> Void) -> some View {
        mainClipAction(title.rawValue, icon: icon, destructive: destructive,
                       emphasized: emphasized, multilineTitle: multilineTitle, applied: applied, action: action)
    }

    func mainClipAction(_ title: String, icon: String, destructive: Bool = false,
                                emphasized: Bool = false, multilineTitle: Bool = false, applied: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            EditorActionTile(title: title, icon: icon, emphasized: emphasized, destructive: destructive, multilineTitle: multilineTitle, applied: applied)
        }.buttonStyle(.plain).accessibilityLabel(Text(FrameLocalization.text(title)))
            .accessibilityValue(applied ? AppString.applied.localized : "")

    }

    func mainClipActionGrid(_ clip: EditClip) -> some View {
        sharedVideoActionGrid(clip, layer: nil)
    }

    func sharedVideoActionGrid(_ clip: EditClip, layer: VideoLayer?) -> some View {
        HStack(spacing: EditorToolbarMetrics.spacing) {
            ForEach(toolOrder.items(layer == nil ? .mainVideo : .pipVideo)) { item in
                switch item.command {
                case .extra(.photoDuration):
                    if clip.isStillImage || isLegacyPhotoCandidate(clip) {
                        mainClipAction(clip.isStillImage ? AppString.photoDuration.rawValue : AppString.legacyPhotoDuration.rawValue, icon: item.icon) { beginPhotoDuration(clip) }
                            .disabled(!canUseSharedVideoTool(.speed, clip: clip, layer: layer))
                    }
                case .video(let tool):
                    mainClipAction(tool.displayKey, icon: tool.icon, destructive: tool == .delete,
                                   applied: tool.isApplied(to: clip, layer: layer)) {
                        performSharedVideoTool(tool, clip: clip, layer: layer)
                    }.disabled(!canUseSharedVideoTool(tool, clip: clip, layer: layer))
                        .tutorialHighlight(tutorialHighlights(item.command))
                default: EmptyView()
                }
            }
        }.accessibilityIdentifier("editor.sharedVideoActions")
    }

    func canUseSharedVideoTool(_ tool: SharedVideoTool, clip: EditClip, layer: VideoLayer?) -> Bool {
        guard !audioBusy, !importing else { return false }
        if tool == .more { return true }
        if let layer {
            guard layer.locked != true else { return false }
            if tool == .delete || tool == .duplicate { return true }
            guard layer.hidden != true else { return false }
            if tool == .split { return layer.canSplit(at: playhead, projectDuration: project.duration) }
            if tool == .volume { return videoHasOriginalAudio(clip) }
            return clip.duration > 0
        }
        switch tool {
        case .split: return canCut(clip, margin: 0.12)
        case .delete: return project.clips.count > 1
        case .volume:
            return videoHasOriginalAudio(clip) && clip.originalAudioDetached != true && clip.originalAudioSettings?.locked != true
        default: return clip.duration > 0
        }
    }

    func performSharedVideoTool(_ tool: SharedVideoTool, clip: EditClip, layer: VideoLayer?) {
        guard canUseSharedVideoTool(tool, clip: clip, layer: layer) else { return }
        if tool == .speed { offerTutorialTip(.video) }
        if let layer {
            switch tool {
            case .split: splitContextualPIP(layer)
            case .speed: beginAdvancedVisual(.speed, layer: layer)
            case .rotation: beginAdvancedVisual(.rotation, layer: layer)
            case .crop: beginPIPCrop(layer)
            case .scale: beginAdvancedVisual(.scale, layer: layer)
            case .position: beginAdvancedVisual(.position, layer: layer)
            case .volume: beginAdvancedVisual(.volume, layer: layer)
            case .opacity: beginAdvancedVisual(.opacity, layer: layer)
            case .animation: beginAdvancedVisual(.animation, layer: layer)
            case .mask: beginAdvancedVisual(.mask, layer: layer)
            case .duplicate: duplicateContextualPIP(layer)
            case .delete: deleteContextualPIP(layer)
            case .more: contextualMoreTrack = .pip(layer.id)
            }
        } else {
            switch tool {
            case .split: splitSelected()
            case .speed: beginMainClipSpeed(clip)
            case .rotation:
                pausePlayback(); mainClipRotationDraft = ClipRotationDraft(clip: clip); mainClipTool = .rotation
            case .crop: beginMainClipCrop(clip)
            case .scale: beginAdvancedVisual(.scale)
            case .position: beginAdvancedVisual(.position)
            case .volume: beginAdvancedVisual(.volume)
            case .opacity: beginAdvancedVisual(.opacity)
            case .animation: beginAdvancedVisual(.animation)
            case .mask: beginAdvancedVisual(.mask)
            case .duplicate: duplicateClip(clip)
            case .delete: removeClip(clip)
            case .more: mainClipTool = .more
            }
        }
    }

    // 기본 행에 없는 고급 영상 조절만 더보기에 표시합니다.
    func sharedVideoMoreControls(layer: VideoLayer? = nil) -> some View {
        EditorActionSection(title: AppString.advancedVideoAdjustments.rawValue) {
            ForEach(EditorVideoMenuCatalog.moreVisualTabs) { tab in
                sharedVisualAction(tab, icon: tab == .chroma ? "eyedropper" : "person.crop.rectangle", layer: layer)
            }
        }
    }

    func sharedVisualAction(_ tab: AdvancedVisualTab, icon: String, layer: VideoLayer?) -> some View {
        let clip = layer?.clip ?? selectedClip
        let applied = tab == .chroma ? (clip?.advancedChroma != nil || layer?.greenScreen == true) :
            (tab == .cutout && clip?.automaticCutout != nil)
        return mainClipAction(tab.displayKey, icon: icon, applied: applied) { beginAdvancedVisual(tab, layer: layer) }
            .disabled(audioBusy || layer?.locked == true || layer?.hidden == true)
    }

    // FRAME EDIT-002: 일반 배속과 프리셋의 터치 영역을 분리합니다.
    @ViewBuilder
    func mainClipResetRow(_ tool: MainClipTool) -> some View {
        if tool == .speed, let draft = mainClipSpeedDraft {
            EditorResetRow { updateMainClipSpeed(1, clipID: draft.original.id) }.disabled(audioBusy)
        } else if tool == .rotation, mainClipRotationDraft != nil {
            EditorResetRow { updateMainClipRotation { $0.resetRotationWithCrop() } }.disabled(audioBusy)
        }
    }

    func mainClipSpeedControls(_ draft: MainClipSpeedDraft) -> some View {
        EditorSpeedPanel(draft: draft, onRateChange: { value in
            updateMainClipSpeed(value, clipID: draft.original.id)
        }, onCurve: {
            discardMainClipSpeedDraft()
            beginAdvancedTime(.curve)
        }, tutorialCurveHighlight: tutorialHighlightEnabled && tutorialStep == .curve)
    }

    func mainClipRotationControls(_ draft: ClipRotationDraft) -> some View {
        let clip = draft.clip
        let angle = ((clip.rotationDegrees ?? 0).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return VStack(spacing: 5) {
            HStack(spacing: 5) {
                mainClipAction(.left90, icon: "rotate.left") { updateMainClipRotation { $0.turnWithCrop(clockwise: false) } }
                mainClipAction(.right90, icon: "rotate.right") { updateMainClipRotation { $0.turnWithCrop(clockwise: true) } }
                mainClipAction(.flipHorizontally, icon: "arrow.left.and.right",
                               emphasized: clip.mirrored == true) { updateMainClipRotation { $0.flipWithCrop() } }
            }
            HStack(spacing: 8) {
                Text(AppString.currentAngleValue.format( angle) + (clip.mirrored == true ? AppString.flipped.localized : ""))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                AllClipsScopeButton(isOn: draft.allClips) {
                    guard var current = mainClipRotationDraft else { return }
                    current.allClips.toggle(); mainClipRotationDraft = current
                    refreshPreview()
                }.disabled(project.clips.count <= 1)
            }
        }.disabled(audioBusy)
    }

    var mainClipMoreControls: some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.groupSpacing) {
            sharedVideoMoreControls().id("visual")
            advancedP1Tools.id("advancedP1")
            EditorActionSection(title: AppString.timeAndMotion.rawValue) {
                mainClipAction(.panZoom_b19a3b, icon: "viewfinder", applied: selectedClip?.mainPanRange != nil) {
                    if let clip = selectedClip { beginPanZoomEditor(clip) }
                }.disabled(selectedClip == nil || importing)
                mainClipAction(.speedCurve, icon: "waveform.path", applied: selectedClip?.derivedEditType == .curve) { beginAdvancedTime(.curve) }.disabled(selectedClip?.isStillImage == true)
                    .tutorialHighlight(tutorialHighlightEnabled && tutorialStep == .curve)
                mainClipAction(.reverse, icon: "arrow.uturn.backward", applied: selectedClip?.derivedEditType == .reverse) { beginAdvancedTime(.reverse) }.disabled(selectedClip?.isStillImage == true)
                mainClipAction(.freezeFrame, icon: "snowflake", applied: selectedClip?.derivedEditType == .freeze) { beginAdvancedTime(.freeze) }.disabled(selectedClip?.isStillImage == true)
            }.id("time")
            EditorActionSection(title: SmartClipEditMode.sectionTitle) {
                mainClipAction(SmartClipEditMode.silence.displayKey, icon: "waveform.slash", multilineTitle: true) { beginSmartClipEdit(.silence) }
                    .disabled(selectedClip == nil)
                mainClipAction(SmartClipEditMode.transients.displayKey, icon: "waveform.path", multilineTitle: true) { beginSmartClipEdit(.transients) }
                    .disabled(selectedClip == nil)
                mainClipAction(SmartClipEditMode.beats.displayKey, icon: "metronome", multilineTitle: true) { beginSmartClipEdit(.beats) }
                    .disabled(selectedClip == nil)
                mainClipAction(SmartClipEditMode.highlights.displayKey, icon: "sparkles", multilineTitle: true) { beginSmartClipEdit(.highlights) }
                    .disabled(selectedClip == nil)
            }.id("smart")
            // 연결/재연결은 오디오 행에서 실행합니다. 분리된 행까지 삭제된
            // 경우에만 메인 영상에서 원본 소리를 복원할 수 있습니다.
            if let clip = selectedClip, videoHasOriginalAudio(clip),
               clip.originalAudioDetached == true, clip.multicam == nil, project.detachedOriginalAudio(for: clip.id).isEmpty {
                EditorActionSection(title: AppString.originalAudio_dcb39d.rawValue) {
                    mainClipAction(.restoreAudio, icon: "link.badge.plus") {
                        requestOriginalAudioReconnect(clipID: clip.id)
                    }.disabled(audioBusy).accessibilityIdentifier("editor.video.reconnectOriginal")
                }.id("other")
            }
        }.scrollTargetLayout().disabled(audioBusy)
            .accessibilityIdentifier("editor.mainClip.more.tools")
    }

    func beginSmartClipEdit(_ mode: SmartClipEditMode) {
        guard !audioBusy, advancedTask == nil, selectedTrack == nil, let clip = selectedClip else { return }
        if let issue = project.smartClipEditIssue(clip, mode: mode) {
            advancedError = issue
            return
        }
        if mode == .highlights && clip.duration < 4 {
            advancedError = AppString.sceneAndVolumeChangeDetectionRequiresAtLeast4SecondsOfVideo.rawValue
            return
        }
        if mode == .beats && clip.duration < 3 {
            advancedError = AppString.beatEstimationRequiresAtLeast3SecondsOfVideo.rawValue
            return
        }
        pausePlayback()
        smartEditRequest = SmartClipEditRequest(clip: clip, mode: mode)
    }

    func runSmartClipEdit(_ request: SmartClipEditRequest, options: SmartClipAnalysisOptions) {
        let clip = request.clip, mode = request.mode
        guard !audioBusy, advancedTask == nil, selectedTrack == nil, selectedClip == clip else { return }
        guard project.smartClipEditIssue(clip, mode: mode) == nil else { return }
        pausePlayback()
        smartEditPlan = nil; smartEditBase = nil
        advancedProcessing = mode.titleKey.localized
        advancedProgress = nil
        let url = library.mediaURL(for: clip, projectID: project.id)
        let revision = editorProject
        let snapshot = revision.project
        let offset = clipStart(clip)
        advancedTask = Task { @MainActor in
            defer { advancedProcessing = nil; advancedProgress = nil; advancedTask = nil }
            do {
                let ranges: [Range<Double>]?
                if mode == .beats {
                    // 별도 BGM, PIP, 원본 소리 및 음량 설정을 포함한 실제 선택 구간 믹스입니다.
                    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("beat_\(UUID().uuidString).m4a")
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    try await OnDeviceCaptions.exportMixedAudio(project: snapshot, library: library, to: temporary,
                                                                start: offset, duration: clip.duration)
                    let asset = AVURLAsset(url: temporary)
                    guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                        throw ProjectError.cannotReadSelectedMedia
                    }
                    let available = try await track.load(.timeRange)
                    try Task.checkCancellation()
                    let end = min(clip.duration, available.duration.seconds)
                    if let parts = try await AudioWaveform.analyzeSelection(url: temporary, start: available.start.seconds,
                        duration: end, speed: 1, mode: mode, options: options, progress: { advancedProgress = $0 }) {
                        // AAC 끝 패딩/반올림 차이는 마지막 구간에만 흡수합니다.
                        ranges = parts.last.map { Array(parts.dropLast()) + [$0.lowerBound..<clip.duration] }
                    } else { ranges = nil }
                } else if mode == .highlights {
                    let waveform = try? await AudioWaveform.read(url: url, sourceRange: clip.start..<clip.end)
                    try Task.checkCancellation()
                    ranges = try await AudioWaveform.activityHighlights(url: url, start: clip.start,
                        duration: clip.duration, speed: min(10, max(0.25, clip.speed)), waveform: waveform, options: options) {
                            advancedProgress = $0
                        }
                } else {
                    let asset = AVURLAsset(url: url)
                    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                    try Task.checkCancellation()
                    guard !audioTracks.isEmpty else {
                        advancedError = AppString.selectedVideoHasNoOriginalAudioTrackThisFeatureRequiresAVide_5d4ea8.rawValue
                        return
                    }
                    let speed = min(10, max(0.25, clip.speed))
                    ranges = try await AudioWaveform.analyzeSelection(url: url, start: clip.start,
                        duration: clip.duration, speed: speed, mode: mode, options: options) { advancedProgress = $0 }
                }
                try Task.checkCancellation()
                guard editorProject == revision else {
                    advancedError = AppString.projectChangedDuringAnalysisAnalyzeAgain.rawValue
                    return
                }
                guard let ranges, !ranges.isEmpty else {
                    advancedError = mode.noCandidateMessage
                    return
                }
                let plan = SmartClipEditPlan(original: clip, mode: mode, ranges: ranges)
                guard plan.hasEffectiveChange else {
                    advancedError = mode.noCandidateMessage
                    return
                }
                smartEditBase = revision
                smartEditPlan = plan
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled {
                    if mode == .beats {
                        advancedError = AppString.cannotAnalyzeAudioMixInTheSelectedRangeCheckThatSoundPlaysAn_6a87d2.rawValue
                    } else if mode == .highlights {
                        advancedError = AppString.cannotAnalyzeSceneChangesCheckThatTheSelectedVideoPlaysNormally.rawValue
                    } else {
                        advancedError = AppString.cannotReadSelectedVideoSOriginalAudioCheckThatAudioPlaysNormally.rawValue
                    }
                }
            }
        }
    }

    func confirmSmartClipEdit(_ reviewed: SmartClipEditPlan) {
        guard let plan = smartEditPlan, reviewed.original == plan.original, reviewed.mode == plan.mode else { return }
        smartEditPlan = nil
        let base = smartEditBase; smartEditBase = nil
        var updated = project
        guard base == editorProject else {
            advancedError = AppString.projectChangedAnalyzeAgain.rawValue
            return
        }
        guard updated.applySmartClipEdit(reviewed, audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts) else {
            advancedError = AppString.candidatesFoundButCannotSafelyApplyThemToTheCurrentClipsAndL_2151b3.rawValue
            return
        }
        pausePlayback()
        pushUndo()
        project = updated
        returnToMainClipMenu(clipID: plan.original.id, menu: .more)
        if let clip = selectedClip { playhead = clipStart(clip) }
        timelineViewportOffset = 0
        persist(); refreshPreview()
    }

    func isLegacyPhotoCandidate(_ clip: EditClip) -> Bool {
        clip.stillImage == nil && clip.derivedEditLabel == nil &&
            abs(clip.sourceDuration - 3) < 0.08 && !videoHasOriginalAudio(clip)
    }

    func photoDurationClip(_ id: UUID) -> EditClip? {
        project.clips.first(where: { $0.id == id }) ?? project.videoLayers?.first(where: { $0.id == id })?.clip
    }

    func beginPhotoDuration(_ clip: EditClip) {
        pausePlayback()
        photoDurationClipID = clip.id
        photoDurationDraft = String(format: "%.3f", clip.duration)
        showPhotoDuration = true
    }

    func applyPhotoDuration() {
        guard let id = photoDurationClipID, let old = photoDurationClip(id) else { return }
        guard old.isStillImage || isLegacyPhotoCandidate(old) else { return }
        let parser = NumberFormatter()
        parser.locale = FrameLocalization.locale(for: UserDefaults.standard.string(forKey: FrameLocalization.preferenceKey) ?? FrameLocalization.system); parser.numberStyle = .decimal
        guard let seconds = Double(photoDurationDraft) ?? parser.number(from: photoDurationDraft)?.doubleValue,
              seconds.isFinite, seconds >= 0.1, seconds * max(0.25, old.speed) < Double(Int64.max) / 60_000 else {
            advancedError = AppString.enterAValidPhotoDuration.rawValue; return
        }
        if !old.isStillImage {
            let url = library.mediaURL(for: old, projectID: project.id)
            Task { @MainActor in
                // 이전 사진 후보가 메타데이터 로딩 전 영상으로 오인되지 않도록 실제 트랙을 확인합니다.
                let asset = AVURLAsset(url: url)
                guard let audio = try? await asset.loadTracks(withMediaType: .audio), audio.isEmpty,
                      let duration = try? await asset.load(.duration).seconds,
                      duration.isFinite, abs(duration - 3) < 0.08 else {
                    advancedError = AppString.enterAValidPhotoDuration.localized; return
                }
                guard photoDurationClip(old.id) == old else { return }
                updatePhotoDuration(old, seconds: seconds)
            }
            return
        }
        updatePhotoDuration(old, seconds: seconds)
    }

    private func updatePhotoDuration(_ old: EditClip, seconds: Double) {
        guard !audioBusy, !importing, photoDurationClip(old.id) == old else { return }
        var updated = project
        if let layer = updated.videoLayers?.first(where: { $0.id == old.id }) {
            // 독립 레이어는 메인 영상의 끝을 늘리지 않습니다. 물리 3초와 무관하게
            // 남은 메인 시간 전체를 사용할 수 있습니다.
            let remaining = updated.duration - layer.start
            guard remaining >= 0.1, seconds <= remaining + 0.000001 else {
                advancedError = AppString.maximumDisplayDuration.localized + ": " + String(format: "%.2f", max(0, remaining))
                return
            }
        }
        guard updated.setPhotoDuration(id: old.id, seconds: seconds, confirmedLegacyPhoto: !old.isStillImage) else { return }
        pausePlayback(); pushUndo()
        project = updated
        playhead = min(playhead, editorDuration)
        persist(); refreshPreview()
    }

    func beginAdvancedTime(_ action: AdvancedTimeAction) {
        guard !audioBusy, let clip = selectedClip, selectedTrack == nil, clip.duration > 0.04, !clip.isStillImage else { return }
        guard clip.subjectMosaic == nil, clip.subjectReframe == nil, clip.stabilization == nil, clip.interpolationOriginalFile == nil, clip.multicam == nil else {
            advancedError = AppString.p1NeedsClearTracking.rawValue; return
        }
        pausePlayback()
        let local = playhead - clipStart(clip)
        if action == .freeze && (local < -0.001 || local > clip.duration+0.001) {
            advancedError = AppString.moveThePlayheadToTheVideoPositionWhereYouWantToInsertAFreezeFrame.rawValue
            return
        }
        advancedTimeReturnMenu = mainClipTool == .more ? .more : .actions
        advancedTimeRequest = AdvancedTimeRequest(clip:clip,action:action,localTime:min(clip.duration,max(0,local)))
    }

    func startAdvancedTimeEdit(_ request: AdvancedTimeRequest, choice: AdvancedTimeChoice) {
        let original = request.clip
        guard !audioBusy, project.clips.contains(original) else { return }
        if case .curve(let curve) = choice,
           curve.rates.allSatisfy({ abs($0-min(10, max(0.25, original.speed))) < 0.000001 }) {
            returnToMainClipMenu(clipID: original.id, menu: advancedTimeReturnMenu); return
        }
        pausePlayback()
        advancedProcessing = request.action.titleKey.localized
        advancedProgress = nil
        let file = "edited_\(UUID().uuidString).mp4"
        let url = library.mediaURL(for:original,projectID:project.id)
        let output = library.projectFile(file,projectID:project.id)
        advancedTask = Task { @MainActor in
            var keep = false
            defer {
                if !keep { try? FileManager.default.removeItem(at:output) }
                advancedProcessing = nil; advancedProgress = nil; advancedTask = nil
            }
            do {
                let processor = AdvancedMediaProcessor.shared
                var next = project
                let selected: UUID
                var mappedCursor: Double?
                switch choice {
                case .curve(let curve):
                    let length = try await processor.speedCurve(url:url,clip:original,curve:curve,output:output)
                    let segments = curve.segments(from:original.start,to:original.end)
                    let expected = segments.reduce(0.0) { $0+$1.length }
                    let clip = DerivedClipEdit.retimed(original,file:file,duration:length,type:.curve,timeMap:{
                        SpeedCurve.outputTime($0,segments:segments)*length/max(0.001,expected)
                    })
                    try Task.checkCancellation()
                    next = project
                    guard next.replaceRetime(original:original,updated:clip) else { throw AdvancedMediaError.invalidDuration }
                    mappedCursor = VideoSpeedCursorMapping.time(playhead, start: clipStart(original),
                        oldDuration: original.duration, newDuration: clip.duration, projectDuration: next.duration, ripple: true) { local in
                            let sourceTime = original.start + local * min(10, max(0.25, original.speed))
                            return SpeedCurve.outputTime(sourceTime, segments: segments) * length / max(0.001, expected)
                        }
                    selected = clip.id
                case .reverse(let settings):
                    let length = try await processor.reverse(url:url,clip:original,settings:settings,output:output) { value in
                        advancedProgress = value
                    }
                    var clip = DerivedClipEdit.retimed(original,file:file,duration:original.duration,type:.reverse,timeMap:{
                        (original.end-$0)/min(10,max(0.25,original.speed))
                    },silent:true)
                    clip.sourceDuration = length
                    try Task.checkCancellation()
                    next = project
                    guard next.replaceRetime(original:original,updated:clip) else { throw AdvancedMediaError.invalidDuration }
                    selected = clip.id
                case .freeze(let seconds):
                    let length = try await processor.freeze(url:url,clip:original,at:request.localTime,duration:seconds,output:output)
                    let frozen = DerivedClipEdit.freeze(original,file:file,seconds:request.localTime,duration:length)
                    try Task.checkCancellation()
                    next = project
                    guard next.insertFreeze(original:original,frozen:frozen,at:request.localTime) else { throw AdvancedMediaError.invalidDuration }
                    selected = frozen.id
                }
                try Task.checkCancellation()
                pushUndo(); project = next; keep = true
                returnToMainClipMenu(clipID: selected, menu: advancedTimeReturnMenu)
                playhead = mappedCursor ?? min(project.duration, max(0, playhead))
                checkpointEditorCursor(force: true)
                persist(); refreshPreview()
            } catch is CancellationError {
                returnToMainClipMenu(clipID: original.id, menu: advancedTimeReturnMenu)
            } catch {
                returnToMainClipMenu(clipID: original.id, menu: advancedTimeReturnMenu)
                if case .reverse(let settings) = choice, project.clips.contains(where: { $0 == original }) {
                    // 파일/코덱/기기 실패 원인을 숨기지 않고, 원래 프로젝트를 보존한 채
                    // 낮은 조합을 제안합니다. 새 확인 동작에서만 다시 인코딩합니다.
                    let asset = AVURLAsset(url: url)
                    var size = CGSize.zero
                    var fps = 0.0
                    if let track = (try? await asset.loadTracks(withMediaType: .video))?.first {
                        let natural = (try? await track.load(.naturalSize)) ?? .zero
                        let transform = (try? await track.load(.preferredTransform)) ?? .identity
                        size = CGRect(origin: .zero, size: natural).applying(transform).standardized.size
                        fps = Double((try? await track.load(.nominalFrameRate)) ?? 0)
                    }
                    let suggestion = settings.retrySuggestion(source: size, sourceFPS: fps)
                    if !Task.isCancelled, project.clips.contains(original) {
                        advancedTimeRequest = AdvancedTimeRequest(clip: original, action: .reverse, localTime: request.localTime,
                            reverseRetry: suggestion, reverseRetryMessage: AppString.processingFailedValueCheckSettingsAndTryAgain.format( String(describing: error.localizedDescription)))
                    }
                } else {
                    advancedError = error.localizedDescription
                }
            }
        }
    }

    var advancedProcessingView: some View {
        VStack(spacing:16) {
            if let advancedProgress {
                ProgressView(value:advancedProgress).tint(AppTheme.accent).frame(maxWidth:240)
                Text("\(Int(advancedProgress*100))%").monospacedDigit().font(.title3)
            } else { ProgressView().tint(AppTheme.accent) }
            Text(AppString.processingValue.format( advancedProcessing ?? AppString.edit.localized)).font(.headline)
            Text(AppString.preparingEditDataWhilePreservingOriginals.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            Button(AppString.cancel.localized) { advancedTask?.cancel() }.buttonStyle(.bordered)
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity).background(AppTheme.background)
    }

    func beginAdvancedVisual(_ tab: AdvancedVisualTab, layer: VideoLayer? = nil) {
        guard advancedVisualDraft == nil, !audioBusy, layer?.locked != true, layer?.hidden != true,
              let clip = layer?.clip ?? selectedClip else { return }
        pausePlayback()
        advancedVisualReturn = (playhead,timelineViewportOffset)
        advancedVisualReturnMenu = mainClipTool == .more ? .more : .actions
        advancedVisualTab = tab
        var base = CGPoint(x:0.5,y:0.5)
        if let layer {
            let canvas = previewCanvas
            let size = layer.fittedSize(in:canvas,source:pipSizes[layer.id] ?? CGSize(width:1,height:1))
            let index = project.videoLayers?.firstIndex(where:{ $0.id == layer.id }) ?? 0
            base = layer.defaultPosition(index:index,in:canvas,size:size)
        }
        advancedVisualDraft = AdvancedVisualDraft(clip:clip,layer:layer,layerBasePosition:base)
        if let layer {
            selectedTrack = .pip(layer.id); pipSelection = layer.id; overlaySelection = nil; activeTool = .videoLayer
            if playhead < layer.start || playhead >= layer.start+layer.clip.duration { playhead = min(project.duration,layer.start+0.03) }
        } else {
            if playhead < clipStart(clip) || playhead >= clipStart(clip)+clip.duration { playhead = clipStart(clip)+min(0.03,clip.duration/2) }
        }
        refreshPreview()
    }

    // Reuse the keyframe editor's cached-source renderer for inexpensive visual changes.
    var advancedVisualUsesFastPreview: Bool {
        guard let draft = advancedVisualDraft else { return false }
        switch advancedVisualTab {
        case .scale, .position, .opacity: return true
        case .rotation, .blend: return draft.originalLayer != nil
        default: return false
        }
    }

    var advancedVisualPIPOverrides: [UUID: VideoLayer] {
        guard advancedVisualUsesFastPreview, var layer = advancedVisualDraft?.layer else { return [:] }
        if layer.layoutIndex == nil {
            layer.layoutIndex = project.videoLayers?.firstIndex(where: { $0.id == layer.id })
        }
        return [layer.id: layer]
    }

    func advancedVisualControls(_ draft: AdvancedVisualDraft, resetOnly: Bool = false) -> some View {
        let start = draft.layer?.start ?? clipStart(draft.original)
        let duration = draft.clip.duration
        let time = min(max(start, start + duration - min(1.0 / 600, duration / 2)), max(start, playhead))
        return AdvancedVisualControls(draft: Binding(get: { advancedVisualDraft ?? draft }, set: { updateAdvancedVisualDraft($0) }),
                                      tab: $advancedVisualTab, time: draft.layer == nil ? time - start : time, resetOnly: resetOnly,
                                      selectAnimation: selectAdvancedAnimation)
    }

    func selectAdvancedAnimation(_ preset: ClipAnimationPreset) {
        guard advancedVisualTab == .animation, var updated = advancedVisualDraft else { return }
        if updated.animationPreset != preset {
            updated.animate(preset, seconds: min(updated.clip.duration, updated.animationSeconds))
        }
        // 이미 선택한 프리셋을 다시 눌러도 같은 키를 새로 생성하지 않고 재생합니다.
        updateAdvancedVisualDraft(updated, replayAnimation: true)
    }

    func updateAdvancedVisualDraft(_ updated: AdvancedVisualDraft, replayAnimation: Bool = false) {
        guard let previous = advancedVisualDraft else { return }
        let shouldPlay = advancedVisualTab == .animation &&
            updated.animationPreset.map { $0 != .none } == true &&
            (replayAnimation || previous.animationPreset != updated.animationPreset ||
             previous.animationSeconds != updated.animationSeconds)
        guard previous != updated || shouldPlay else { return }
        advancedVisualDraft = updated
        pausePlayback()
        let start = updated.layer?.start ?? clipStart(updated.original)
        let duration = updated.clip.duration
        if advancedVisualTab == .animation, let range = detailPlaybackRange {
            // 자동/수동 재생은 동일한 실제 문맥 구간의 처음부터 시작합니다.
            trimPausedBoundary = nil
            playhead = range.lowerBound
            timelineViewportOffset = 0
        } else if playhead < start || playhead >= start + duration {
            seek(to: min(project.duration, start + min(0.03, duration / 2)))
        }
        advancedVisualRefresh?.cancel(); advancedVisualRefresh = nil
        if advancedVisualTab == .animation {
            // 새 선택 시 진행 중인 합성/seek를 즉시 폐기합니다. debounce 동안에도
            // 직전 프리셋 완료 콜백이 최신 선택을 자동 재생할 수 없게 합니다.
            seekGeneration = UUID()
            pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false; previewSeekInFlight = nil
            player.currentItem?.cancelPendingSeeks()
            cancelPreviewStill(clear: false)
            if shouldPlay, previous == updated, advancedVisualBuiltDraft == updated,
               !previewLoading, previewError == nil, scenePhase == .active {
                do { try configurePlaybackAudio(); startPreparedPlayback() }
                catch { importError = AppString.couldNotStartAudioPlaybackValue.format( String(describing: error.localizedDescription)) }
                return
            }
            previewTask?.cancel(); previewTask = nil
            advancedVisualBuiltDraft = nil
            previewLoading = true
            advancedVisualPlayAfterBuild = shouldPlay
        }
        if advancedVisualUsesFastPreview {
            updateMotionStill()
        } else {
            // Masks, chroma keys and retiming still require rebuilding cached composition data.
            advancedVisualRefresh = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, advancedVisualDraft != nil else { return }
                advancedVisualRefresh = nil
                refreshPreview()
            }
        }
    }

    @ViewBuilder
    func advancedVisualScopeFooter(_ draft: AdvancedVisualDraft) -> some View {
        if draft.originalLayer == nil && [.mask, .chroma, .cutout, .animation].contains(advancedVisualTab) {
            HStack(spacing: 8) {
                Text(verbatim: draft.allClips ? AppString.allClips.localized : AppString.currentClip.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                AllClipsScopeButton(isOn: draft.allClips) {
                    guard var updated = advancedVisualDraft else { return }
                    updated.allClips.toggle(); updateAdvancedVisualDraft(updated)
                }.disabled(project.clips.count <= 1)
            }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
        }
    }

    func finishAdvancedVisual(save: Bool) {
        guard let draft = advancedVisualDraft else { return }
        advancedVisualRefresh?.cancel(); advancedVisualRefresh = nil
        advancedVisualPlayAfterBuild = false
        cancelMotionFastFrame()
        pausePlayback()
        var returnTime = advancedVisualReturn?.time ?? playhead
        if save {
            let updated = draft.applying(to:project)
            if updated.clips != project.clips || updated.videoLayers != project.videoLayers {
                if let old = draft.originalLayer, let new = updated.videoLayers?.first(where: { $0.id == old.id }),
                   old.clip.speed != new.clip.speed {
                    returnTime = VideoSpeedCursorMapping.time(returnTime, start: old.start,
                        oldDuration: old.clip.duration, newDuration: new.clip.duration, projectDuration: updated.duration, ripple: false)
                }
                pushUndo(); project = updated; persist()
                if let preset = draft.animationPreset, preset != .none {
                    rememberRecent(preset.rawValue, scope: .clipAnimation)
                }
            }
        }
        advancedVisualDraft = nil
        playhead = min(project.duration,max(0,returnTime))
        if let position = advancedVisualReturn { timelineViewportOffset = position.offset }
        advancedVisualReturn = nil
        checkpointEditorCursor(force: true)
        if let layer = draft.originalLayer {
            selectedTrack = .pip(layer.id); pipSelection = layer.id; activeTool = .videoLayer; inspectorOpen = true
        } else { returnToMainClipMenu(clipID: draft.original.id, menu: advancedVisualReturnMenu) }
        refreshPreview()
    }

    func applyEditingTemplate(_ template: ProjectTemplateChoice, addTitle: Bool) {
        guard !audioBusy, !project.clips.isEmpty else { return }
        pausePlayback()
        let updated = template.applying(to: project, addTitle: addTitle)
        guard updated.clips != project.clips || updated.canvas != project.canvas ||
              updated.overlays != project.overlays || updated.recentTemplateID != project.recentTemplateID else { return }
        // 프로젝트 단위 작업은 현재 선택, 커서, 도구 화면을 건드리지 않습니다.
        pushUndo(); project = updated
        persist(); refreshPreview()
        rememberRecent(template.id, scope: .template)
    }

    func captureToolReturnRoute() -> EditorToolReturnRoute {
        let menu = mainClipTool == .speed || mainClipTool == .rotation ? .actions : mainClipTool
        return EditorToolReturnRoute(activeTool: activeTool, mainTool: menu, clipID: selectedClipID,
                                     track: selectedTrack, overlayID: overlaySelection, pipID: pipSelection,
                                     inspectorOpen: inspectorOpen)
    }

    func returnToMainClipMenu(clipID: UUID, menu: MainClipTool = .actions) {
        globalToolReturn = nil
        mainClipSpeedDraft = nil
        activeTool = .trim
        guard project.clips.contains(where: { $0.id == clipID }) else {
            mainClipTool = nil; inspectorOpen = false
            return
        }
        selectedClipID = clipID
        selectedTrack = nil; pipSelection = nil; overlaySelection = nil
        mainClipTool = menu
        inspectorOpen = true
    }

    func returnFromMainClipGlobalTool() {
        guard let route = globalToolReturn else { return }
        globalToolReturn = nil
        activeTool = route.activeTool
        selectedClipID = route.clipID.flatMap { id in project.clips.contains(where: { $0.id == id }) ? id : nil }
        selectedTrack = route.track; overlaySelection = route.overlayID; pipSelection = route.pipID
        mainClipTool = selectedClipID != nil && route.track == nil ? route.mainTool : nil
        inspectorOpen = route.inspectorOpen
    }

    func leaveMainClipPanel(tool: MainClipTool, clipID: UUID) {
        if tool == .rotation { discardMainClipRotationDraft() }
        if let parent = tool.parent {
            returnToMainClipMenu(clipID: clipID, menu: parent)
        } else {
            mainClipSpeedDraft = nil
            globalToolReturn = nil
            mainClipTool = nil
            inspectorOpen = false
        }
    }

    func updateMainClipSpeed(_ value: Double, clipID: UUID) {
        guard mainClipTool == .speed, selectedClipID == clipID,
              var draft = mainClipSpeedDraft, draft.original.id == clipID else { return }
        let previous = draft.rate
        draft.selectRate(value)
        // Optional 내부를 직접 변경하는 대신 전체 초안 상태를 교체해 값 변경을 확실히 전달합니다.
        guard abs(draft.rate - previous) > 0.000001 else { return }
        mainClipSpeedDraft = draft
    }

    func discardMainClipSpeedDraft() {
        mainClipSpeedDraft = nil
        if mainClipTool == .speed { mainClipTool = .actions }
    }

    func beginMainClipSpeed(_ clip: EditClip) {
        pausePlayback()
        mainClipSpeedDraft = MainClipSpeedDraft(clip: clip)
        mainClipTool = .speed
    }

    func commitMainClipSpeed() {
        guard !audioBusy, let draft = mainClipSpeedDraft, selectedClip == draft.original else {
            discardMainClipSpeedDraft()
            return
        }
        var updated = project
        if updated.applyMainClipSpeed(draft) {
            pausePlayback()
            let mapped = VideoSpeedCursorMapping.time(playhead, start: clipStart(draft.original),
                oldDuration: draft.originalDuration, newDuration: draft.proposedDuration,
                projectDuration: updated.duration, ripple: true)
            pushUndo()
            project = updated
            playhead = mapped
            checkpointEditorCursor(force: true)
            persist(); refreshPreview()
        }
        returnToMainClipMenu(clipID: draft.original.id)
    }

    func updateMainClipRotation(_ change: (inout EditClip) -> Void) {
        guard var draft = mainClipRotationDraft, selectedClip == draft.original else { return }
        pausePlayback()
        change(&draft.clip)
        mainClipRotationDraft = draft
        refreshPreview()
    }

    func commitMainClipRotation() {
        guard let draft = mainClipRotationDraft, selectedClip == draft.original else { return }
        pausePlayback()
        let updated = draft.applying(to: project.clips)
        mainClipRotationDraft = nil
        if updated != project.clips {
            pushUndo(); project.clips = updated; persist()
        }
        returnToMainClipMenu(clipID: draft.original.id)
        refreshPreview()
    }

    func discardMainClipRotationDraft() {
        guard mainClipRotationDraft != nil else { return }
        mainClipRotationDraft = nil
        if mainClipTool == .rotation { mainClipTool = .actions }
        refreshPreview()
    }

    func beginMainClipCrop(_ clip: EditClip) {
        guard !audioBusy, clip.duration > 0, selectedClip == clip else { return }
        pausePlayback()
        mainClipSpeedDraft = nil
        let elapsed = playhead - clipStart(clip)
        let sourceTime = elapsed >= 0 && elapsed < clip.duration
            ? clip.start + elapsed * min(10, max(0.25, clip.speed)) : clip.start
        cropEditingTime = clip.physicalSampleTime(min(max(clip.start, clip.end - 1.0/30), max(clip.start, sourceTime)))
        cropEditingLayer = nil
        cropEditingClip = clip
    }

    func beginPIPCrop(_ layer: VideoLayer) {
        guard !audioBusy, !importing, layer.locked != true, layer.hidden != true, layer.clip.duration > 0 else { return }
        pausePlayback()
        let elapsed = max(0, min(layer.clip.duration, playhead - layer.start))
        let source = layer.clip.start + elapsed * min(10, max(0.25, layer.clip.speed))
        cropEditingTime = layer.clip.physicalSampleTime(min(max(layer.clip.start, layer.clip.end - 1.0/30), source))
        cropEditingLayer = layer
        var edited = layer.clip
        if let source = pipSizes[layer.id] { edited.crop = layer.resolvedCrop(in:previewCanvas,source:source) }
        cropEditingClip = edited
    }

    func finishMainClipCrop(_ updated: EditClip?, _ allClips: Bool) {
        guard let original = cropEditingClip else { return }
        cropEditingClip = nil
        if let layer = cropEditingLayer {
            cropEditingLayer = nil
            guard let updated, updated != original,
                  let index = project.videoLayers?.firstIndex(of: layer) else { return }
            pushUndo()
            project.videoLayers?[index].clip = updated
            pipSelection = layer.id; selectedTrack = .pip(layer.id); activeTool = .videoLayer
            persist(); refreshPreview()
            return
        }
        returnToMainClipMenu(clipID: original.id)
        guard let updated, updated != original else { return }
        guard let index = project.clips.firstIndex(where: { $0.id == original.id }),
              project.clips[index] == original else {
            importError = AppString.videoChangedDuringEditingReopenCropEditing.rawValue
            return
        }
        let clips = ClipCropScope.applying(original: original, edited: updated, allClips: allClips, to: project.clips)
        guard clips != project.clips else { return }
        pushUndo(); project.clips = clips
        persist(); refreshPreview()
    }

    // 하단 메뉴에서 직접 열 수 있는 편집 도구는 중복 표시하지 않습니다.
    var selectedInspectorOverlay: CanvasOverlay? {
        guard activeTool == .text || activeTool == .sticker else { return nil }
        return project.canvasOverlays.first {
            $0.id == overlaySelection && selectedTrack == .overlay($0.id)
                && ($0.text != nil) == (activeTool == .text)
        }
    }

    var hasContextualInspectorActions: Bool {
        switch activeTool {
        case .videoLayer:
            return true
        default:
            return false
        }
    }

    @ViewBuilder
    var generalToolPanel: some View {
        if hasContextualInspectorActions {
            EditorSingleRowActions(back: { leaveContextualTools() }, memory: browseMemory, scope: "track.layer") {
                inspectorActions
            }
        } else {
            toolNavigation
        }
    }

    var inspectorActions: some View {
        HStack(spacing: EditorToolbarMetrics.spacing) {
            if activeTool == .videoLayer {
                ForEach(toolOrder.items(.videoLayer)) { item in
                    switch item.command {
                    case .extra(.addPip):
                        mainClipAction(.addPip, icon: item.icon) {
                            openVideoLayerPicker()
                        }.disabled(importing || project.duration-playhead <= 0.02)
                    case .extra(.layout): videoLayoutPresetMenu
                    case .extra(.manageLayers): layerManagementMenu
                    default: EmptyView()
                    }
                }
            }
        }
    }

    var videoLayoutPresetMenu: some View {
        Button { openVideoLayerPicker(.topRight) } label: {
            EditorActionTile(title:AppString.layout.rawValue,icon:"square.grid.2x2",toolbar:true)
        }.buttonStyle(.plain).disabled(importing || audioBusy || project.duration-playhead <= 0.02)
            .accessibilityIdentifier("editor.videoLayoutPresets")
    }

    var toolNavigation: some View {
                ScrollView(.horizontal, showsIndicators: EditorPlatformUI.isDesktop) {
                    HStack(spacing: EditorToolbarMetrics.spacing) {
                        ForEach(toolOrder.items(.global)) { item in
                            if case .primary(let title) = item.command {
                                let applied = EditorVideoMenuCatalog.isApplied(title, clip: selectedClip, canvas: project.canvas)
                                Button {
                                    if activeTool == .audio && title != activeTool { finishRecording() }
                                    chooseTool(title)
                                } label: {
                                    EditorActionTile(title: title == .trim ? AppString.edit.rawValue : title.titleKey.rawValue, icon: item.icon, toolbar: true, applied: applied)
                                }.buttonStyle(.plain).id(title)
                                    .tutorialHighlight(tutorialHighlights(item.command))
                                    .accessibilityLabel(title == .trim ? AppString.editVideo.localized : title.titleKey.localized)
                                    .accessibilityValue(applied ? AppString.applied.localized : "")
                            } else if item.command == .extra(.selectedVideoDelete), selectedTrack == nil, let clip = selectedClip {
                                Button { removeClip(clip) } label: {
                                    EditorActionTile(title: AppString.delete.rawValue, icon: "trash", destructive: true, toolbar: true)
                                }.buttonStyle(.plain)
                                    .disabled(!canUseSharedVideoTool(.delete, clip: clip, layer: nil))
                                    .id("selectedVideoDelete")
                            }
                        }
                    }.padding(.horizontal, 12).padding(.vertical, 3)
                    .background {
                        if rememberToolScroll {
                            EditorToolScrollMemoryBridge(memory: browseMemory, scope: EditorBrowseMemory.globalToolScope)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                }
    }

    // MARK: - 타임라인 키프레임 편집
}

// P1 tools live outside the effect catalogue. All edits use the existing
// project, undo history, cancellation, and preview rebuild lifecycle.
extension EditorView {
    var activeCompoundGroup: UUID? {
        guard !compoundSelecting, selectedTrack == nil, activeTool == .trim,
              mainClipTool != nil, !canvasMode, colorDraft == nil, motionDraft == nil,
              advancedVisualDraft == nil, let group = selectedClip?.compoundGroupID,
              compoundInternalGroup != group,
              project.compoundMembers(for: group).count > 1 || selectedClip?.compoundAppearance?.isEmpty == false else { return nil }
        return group
    }

    func beginCompoundSelection() {
        guard !audioBusy, !importing, let clip = selectedClip else { return }
        pausePlayback()
        compoundInternalGroup = nil
        compoundSelecting = true
        compoundSelection = Set((clip.compoundGroupID.map { project.compoundMembers(for: $0) } ?? [clip]).map(\.id))
    }

    func toggleCompoundSelection(_ clip: EditClip) {
        let ids = Set((clip.compoundGroupID.map { project.compoundMembers(for: $0) } ?? [clip]).map(\.id))
        if ids.isSubset(of: compoundSelection) { compoundSelection.subtract(ids) }
        else { compoundSelection.formUnion(ids) }
    }

    func cancelCompoundSelection() {
        compoundSelecting = false; compoundSelection.removeAll()
    }

    var compoundSelectionPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppString.p1MultiSelect.localized).font(.headline)
            Text(AppString.p1SelectAdjacent.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            if canCreateMulticam {
                Text(AppString.p1MulticamDescription.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                Menu {
                    Button(AppString.p1SyncAudio.localized) { createMulticam(autoSync: true) }
                    Button(AppString.p1SyncTimecode.localized) { createMulticam(autoSync: false,timecodeSync:true) }
                    Button(AppString.p1SyncManual.localized) { openMulticamAlignment() }
                } label: {
                    Label(AppString.p1Multicam.localized, systemImage: "video.badge.plus")
                }.buttonStyle(.bordered)
            }
            HStack {
                Button(AppString.cancel.localized) { cancelCompoundSelection() }.buttonStyle(.bordered)
                Spacer()
                Text(AppString.selectedClipsValue.format(Int64(compoundSelection.count))).font(.caption)
                Button(AppString.p1Merge.localized) {
                    var next = project
                    guard let group = next.groupMainClips(compoundSelection),
                          let first = next.compoundMembers(for: group).first else { return }
                    pushUndo()
                    project = next; selectedClipID = first.id; mainClipTool = .actions
                    cancelCompoundSelection()
                    persist(); refreshPreview()
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                    .disabled(project.compoundSelectionRange(compoundSelection) == nil)
                    .accessibilityIdentifier("editor.compound.merge")
            }
        }.padding(12).accessibilityIdentifier("editor.compound.selection")
    }

    func compoundGroupPanel(_ group: UUID) -> some View {
        let members = project.compoundMembers(for: group)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { returnToGeneralToolsKeepingSelection() } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel(AppString.allTools.localized)
                Text(AppString.p1Compound.localized).font(.headline)
                Spacer()
                Text(AppString.selectedClipsValue.format(Int64(members.count))).font(.caption)
            }
            EditorActionSection(title: AppString.p1Compound.rawValue) {
                mainClipAction(.p1EditMembers, icon: "square.stack") {
                    compoundInternalGroup = group; mainClipTool = .actions
                }
                mainClipAction(.p1Ungroup, icon: "link.badge.minus") {
                    if members.first?.compoundAppearance?.isEmpty == false { confirmStyledUngroup = true }
                    else { ungroupCompound(group) }
                }
                mainClipAction(.p1CompoundAppearance, icon: "wand.and.stars") { compoundAppearanceClip = members.first }
                mainClipAction(.moveForward, icon: "arrow.left") { moveCompound(group, direction: -1) }
                    .disabled(project.clips.first?.compoundGroupID == group)
                mainClipAction(.moveBackward, icon: "arrow.right") { moveCompound(group, direction: 1) }
                    .disabled(project.clips.last?.compoundGroupID == group)
                mainClipAction(.p1TrimCompound, icon: "scissors") { compoundTrimClip = members.first }
                    .disabled(members.contains { $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true })
                mainClipAction(.duplicate, icon: "plus.square.on.square") { duplicateCompound(group) }
                mainClipAction(.delete, icon: "trash", destructive: true) { deleteCompound(group) }
                    .disabled(project.clips.count <= members.count || members.contains {
                        $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true
                    })
                mainClipAction(.p1MultiSelect, icon: "checkmark.circle") { beginCompoundSelection() }
            }
        }.padding(12).disabled(audioBusy || importing).accessibilityIdentifier("editor.compound.actions")
            .confirmationDialog(AppString.p1UngroupStyleWarning.localized, isPresented: $confirmStyledUngroup, titleVisibility: .visible) {
                Button(AppString.p1Ungroup.localized, role: .destructive) { ungroupCompound(group) }
                Button(AppString.cancel.localized, role: .cancel) {}
            }
    }

    func ungroupCompound(_ group: UUID) {
        pushUndo(); project.ungroupMainClips(group)
        compoundInternalGroup = nil; persist(); refreshPreview()
    }

    func moveCompound(_ group: UUID, direction: Int) {
        var next = project
        guard next.moveCompoundGroup(group, direction: direction) else { return }
        pausePlayback(); pushUndo(); project = next
        if let clip = selectedClip { playhead = clipStart(clip) }
        persist(); refreshPreview()
    }

    func duplicateCompound(_ group: UUID) {
        let members = project.compoundMembers(for: group)
        guard let last = members.last, let index = project.clips.firstIndex(where: { $0.id == last.id }) else { return }
        let ids = Dictionary(uniqueKeysWithValues: members.map { ($0.id, UUID()) })
        let newGroup = UUID()
        let copies = members.map { clip -> EditClip in
            var copy = clip
            copy.id = ids[clip.id]!
            copy.compoundGroupID = newGroup
            copy.additionalEffects = clip.additionalEffects?.map { effect in
                var copy = effect; copy.id = UUID(); return copy
            }
            copy.transitionTarget = clip.transitionTarget.flatMap { ids[$0] }
            if copy.transitionTarget == nil {
                copy.transitionOut = nil; copy.transitionDuration = nil
                copy.transitionBefore = nil; copy.transitionAfter = nil
            }
            return copy
        }
        pausePlayback(); pushUndo()
        let boundary = clipStart(last) + last.duration
        project.shiftLayers(startingAt: boundary, by: copies.reduce(0) { $0 + $1.duration })
        project.clips[index].transitionOut = nil; project.clips[index].transitionTarget = nil
        project.clips[index].transitionDuration = nil; project.clips[index].transitionBefore = nil; project.clips[index].transitionAfter = nil
        project.clips.insert(contentsOf: copies, at: index + 1)
        selectedClipID = copies.first?.id; playhead = boundary
        persist(); refreshPreview()
    }

    func trimCompound(_ group: UUID, keeping range: ClosedRange<Double>) {
        guard !audioBusy, !importing, advancedTask == nil else { return }
        let members = Set(project.compoundMembers(for: group).map(\.id))
        var next = project
        guard next.trimCompoundGroup(group, keeping: range, audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts) else { return }
        pausePlayback(); pushUndo(); project = next
        compoundInternalGroup = nil
        if let selected = project.clips.first(where: { members.contains($0.id) }) {
            selectedClipID = selected.id; playhead = clipStart(selected)
        } else { selectedClipID = project.clips.first?.id; playhead = min(playhead, project.duration) }
        persist(); refreshPreview()
    }

    func deleteCompound(_ group: UUID) {
        let members = project.compoundMembers(for: group)
        guard !members.isEmpty, project.clips.count > members.count,
              let first = members.first, let index = project.clips.firstIndex(where: { $0.id == first.id }),
              !members.contains(where: { $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true }) else { return }
        pausePlayback(); pushUndo()
        let start = clipStart(first)
        project.shiftLayers(afterRemoving: start..<(start + members.reduce(0) { $0 + $1.duration }),
                            audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts)
        project.clips.removeAll { $0.compoundGroupID == group }
        let selected = project.clips[min(index, project.clips.count - 1)]
        selectedClipID = selected.id; playhead = clipStart(selected); compoundInternalGroup = nil
        persist(); refreshPreview()
    }

    var advancedP1Tools: some View {
        EditorActionSection(title: AppString.p1AdvancedTools.rawValue) {
            mainClipAction(.p1MultiSelect, icon: "checkmark.circle") { beginCompoundSelection() }
                .disabled(project.clips.count < 2)
            if let group = selectedClip?.compoundGroupID, compoundInternalGroup == group {
                mainClipAction(.p1Compound, icon: "square.stack") {
                    compoundInternalGroup = nil
                }
            }
            Menu {
                Button(AppString.p1MosaicPixels.localized) { analyzeP1(.mosaic(blur: false, seed: nil)) }
                Button(AppString.p1MosaicBlur.localized) { analyzeP1(.mosaic(blur: true, seed: nil)) }
                Button(AppString.p1PickTarget.localized) { subjectTargetReframe = false; subjectTargetKeyframe = false; mosaicTargetClip = selectedClip }
                if let clip = selectedClip, clip.subjectMosaic != nil {
                    Button(AppString.p1MosaicSettings.localized) { mosaicReviewClip = clip }
                    Button(AppString.reset.localized, role: .destructive) { editClip(clip) { $0.subjectMosaic = nil } }
                }
            } label: {
                EditorActionTile(title: AppString.p1AutoMosaic.rawValue, icon: "person.crop.rectangle",
                                 applied: selectedClip?.subjectMosaic != nil)
            }.disabled(selectedClip?.isStillImage != false)
                .accessibilityIdentifier("editor.video.autoMosaic")
            if let clip = selectedClip, let multicam = clip.multicam {
                Menu {
                    Button(AppString.p1MulticamMonitor.localized) {
                        pausePlayback(); multicamPreviewClip = clip
                    }
                    if !project.resolvedMulticamReferenceCues(for: multicam.id).isEmpty {
                        Menu(AppString.p1MulticamReference.localized) {
                            ForEach(multicam.angles.indices, id: \.self) { index in
                                Button(AppString.p1Camera.format(Int64(index + 1))) { changeMulticamReference(clip, to: index) }
                            }
                        }
                    }
                    ForEach(multicam.angles.indices, id: \.self) { index in
                        Button {
                            switchMulticam(clip, to: index)
                        } label: {
                            Label(AppString.p1Camera.format(Int64(index + 1)),
                                  systemImage: index == multicam.active ? "checkmark.circle.fill" : "video")
                        }.disabled(index == multicam.active)
                    }
                } label: {
                    EditorActionTile(title: AppString.p1SwitchCamera.rawValue, icon: "video.and.waveform", applied: true)
                }
            }
            autoReframeMenu
            Menu {
                Menu(AppString.p1FrameBlend.localized) {
                    ForEach([48, 50, 60, 120], id: \.self) { fps in
                        Button { applyFrameBlend(fps: fps) } label: { Text(verbatim: "\(fps) fps") } // l10n-ignore: universal frame rate unit
                    }
                }
                Menu(AppString.p1OpticalFlow.localized) {
                    ForEach([48, 50, 60, 120], id: \.self) { fps in
                        Button { applyFrameBlend(fps: fps, opticalFlow: true) } label: { Text(verbatim: "\(fps) fps") } // l10n-ignore: universal frame rate unit
                    }
                }
                if let clip = selectedClip, let original = clip.interpolationOriginalFile {
                    Button(AppString.reset.localized, role: .destructive) {
                        guard clip.subjectMosaic == nil, clip.subjectReframe == nil, clip.stabilization == nil else {
                            advancedError = AppString.p1NeedsClearTracking.rawValue; return
                        }
                        editClip(clip) { $0.fileName = original; $0.interpolationOriginalFile = nil }
                    }
                }
            } label: {
                EditorActionTile(title: AppString.p1FrameInterpolation.rawValue, icon: "film.stack",
                                 applied: selectedClip?.interpolationOriginalFile != nil)
            }.disabled(selectedClip?.isStillImage != false)
            Menu {
                Button(AppString.apply.localized) { analyzeP1(.stabilize) }
                if let clip = selectedClip, clip.stabilization != nil {
                    Button(AppString.p1StabilizationSettings.localized) { stabilizationSettingsClip = clip }
                    Button(AppString.weak_04e36f.localized) { editClip(clip) { $0.stabilization?.strength = 0.4 } }
                    Button(AppString.normal_666599.localized) { editClip(clip) { $0.stabilization?.strength = 0.7 } }
                    Button(AppString.strong_779b81.localized) { editClip(clip) { $0.stabilization?.strength = 1 } }
                    Button(AppString.reset.localized, role: .destructive) { editClip(clip) { $0.stabilization = nil } }
                }
            } label: {
                EditorActionTile(title: AppString.p1Stabilization.rawValue, icon: "camera.shutter.button",
                                 applied: selectedClip?.stabilization != nil)
            }.disabled(selectedClip?.isStillImage != false)
                .accessibilityIdentifier("editor.video.stabilization")
        }
    }

    var autoReframeMenu: some View {
        Menu {
            ForEach(["9:16", "16:9", "1:1", "4:5"], id: \.self) { ratio in
                Menu(ratio) {
                    Button(AppString.currentClip.localized) { startAutoReframe(ratio, all: false) }
                    Button(AppString.allClips.localized) { startAutoReframe(ratio, all: true) }
                }
            }
            if !canvasMode {
                Button(AppString.p1PickTarget.localized) { subjectTargetReframe = true; subjectTargetKeyframe = false; mosaicTargetClip = selectedClip }
                Button(AppString.p1ReframeKey.localized) { subjectTargetReframe = true; subjectTargetKeyframe = true; mosaicTargetClip = selectedClip }
            }
            if let clip = selectedClip, clip.subjectReframe != nil, !canvasMode {
                if clip.subjectReframe?.centerKeys?.isEmpty == false {
                    Button(AppString.p1ReframeKeyList.localized) { reframeKeyListClip = clip }
                    Button(AppString.p1ClearReframeKeys.localized, role: .destructive) { editClip(clip) { $0.subjectReframe?.centerKeys = nil } }
                }
                Button(AppString.reset.localized, role: .destructive) { editClip(clip) { $0.subjectReframe = nil } }
            }
        } label: {
            EditorActionTile(title: AppString.p1AutoReframe.rawValue, icon: "viewfinder",
                             applied: selectedClip?.subjectReframe != nil)
        }.disabled(selectedClip?.isStillImage != false || canvasImporting)
            .accessibilityIdentifier("editor.video.autoReframe")
    }

    func startAutoReframe(_ ratio: String, all: Bool) {
        if canvasMode {
            finishCanvasMode(save: true)
            guard !canvasMode else { return }
        }
        analyzeP1(.reframe(ratio: ratio, all: all))
    }

    func setReframeKey(_ clip: EditClip, box: CGRect, time: Double) {
        guard !importing, !audioBusy, advancedTask == nil, project.clips.contains(clip) else { return }
        let revision = editorProject
        let url = library.mediaURL(for: clip, projectID: project.id)
        pausePlayback()
        advancedProcessing = AppString.p1ReframeKey.localized
        advancedTask = Task { @MainActor in
            defer { advancedTask = nil; advancedProcessing = nil; advancedProgress = nil }
            do {
                let point = try await AdvancedSubjectAnalyzer.shared.rawCenter(url: url, displayBox: box)
                try Task.checkCancellation()
                guard editorProject == revision, let index = project.clips.firstIndex(of: clip) else {
                    throw AudioPitchError.changed
                }
                var analysis = clip.subjectReframe ?? SubjectMotionAnalysis(sourceFile: clip.fileName, samples: [], strength: 0.9,padding: 0.35,blur: false)
                analysis.setCenterKey(at: time, point: point)
                pushUndo(); project.clips[index].subjectReframe = analysis; persist(); refreshPreview()
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { advancedError = error.localizedDescription } }
        }
    }

    enum P1AnalysisAction {
        case mosaic(blur: Bool, seed: CGRect?), reframe(ratio: String, all: Bool), stabilize
        case manualSubject(blur: Bool, boxes: [CGRect], start: Double, reframe: Bool)
        var title: AppString {
            switch self {
            case .mosaic: return .p1AutoMosaic
            case .reframe: return .p1AutoReframe
            case .stabilize: return .p1Stabilization
            case .manualSubject(_, _, _, let reframe): return reframe ? .p1AutoReframe : .p1AutoMosaic
            }
        }
    }

    func analyzeP1(_ action: P1AnalysisAction) {
        guard !audioBusy, !importing, advancedTask == nil, selectedTrack == nil,
              let clip = selectedClip, !clip.isStillImage else { return }
        let targets: [EditClip]
        if case .reframe(_, true) = action { targets = project.clips.filter { !$0.isStillImage } }
        else { targets = [clip] }
        let revisionState = editorProject
        let revision = revisionState.project
        let sources = targets.map { ($0, library.mediaURL(for: $0, projectID: revision.id)) }
        pausePlayback()
        advancedProcessing = action.title.localized; advancedProgress = 0
        advancedTask = Task { @MainActor in
            defer { advancedTask = nil; advancedProcessing = nil; advancedProgress = nil }
            do {
                var next = revision
                for (offset, item) in sources.enumerated() {
                    let (original, url) = item
                    guard let index = next.clips.firstIndex(where: { $0.id == original.id }) else { continue }
                    let progress: @Sendable (Double) async -> Void = { value in
                        await MainActor.run {
                            advancedProgress = (Double(offset) + value) / Double(sources.count)
                        }
                    }
                    switch action {
                    case .mosaic(let blur, let seed):
                        next.clips[index].subjectMosaic = try await AdvancedSubjectAnalyzer.shared.subjects(
                            url: url, clip: original, facesOnly: true, blur: blur, seed: seed, progress: progress)
                    case .reframe(let ratio, _):
                        next.clips[index].subjectReframe = try await AdvancedSubjectAnalyzer.shared.subjects(
                            url: url, clip: original, facesOnly: false, blur: false, progress: progress)
                        next.canvas = ratio
                    case .manualSubject(let blur, let boxes, let start, let reframe):
                        var selectedRange = original
                        selectedRange.start = max(original.start, min(start, original.end - 0.002))
                        let result = try await AdvancedSubjectAnalyzer.shared.subjects(url: url, clip: selectedRange,
                            facesOnly: !reframe, blur: blur, seeds: reframe ? Array(boxes.prefix(1)) : boxes, progress: progress)
                        if reframe {
                            next.clips[index].subjectReframe = original.subjectReframe?.replacingTail(with: result, from: selectedRange.start) ?? result
                        } else {
                            next.clips[index].subjectMosaic = original.subjectMosaic?.replacingTail(with: result, from: selectedRange.start) ?? result
                        }
                    case .stabilize:
                        next.clips[index].stabilization = try await AdvancedSubjectAnalyzer.shared.stabilize(
                            url: url, clip: original, progress: progress)
                    }
                }
                try Task.checkCancellation()
                guard editorProject == revisionState else {
                    advancedError = AppString.projectChangedDuringAnalysisAnalyzeAgain.rawValue; return
                }
                pushUndo(); project = next; persist(); refreshPreview()
                switch action {
                case .mosaic, .manualSubject(_, _, _, false):
                    showEditorSnackbar(AppString.p1ReviewMosaic.rawValue, icon: "eye")
                default: break
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { advancedError = error.localizedDescription }
            }
        }
    }
}

extension EditorView {
    func applyFrameBlend(fps: Int = 60, opticalFlow: Bool = false) {
        guard !audioBusy, !importing, advancedTask == nil, selectedTrack == nil,
              let clip = selectedClip, !clip.isStillImage, clip.interpolationOriginalFile == nil, clip.multicam == nil else { return }
        guard clip.subjectMosaic == nil, clip.subjectReframe == nil, clip.stabilization == nil else {
            advancedError = AppString.p1NeedsClearTracking.rawValue; return
        }
        let revisionState = editorProject
        let revision = revisionState.project
        let source = library.mediaURL(for: clip, projectID: revision.id)
        let name = "blend_\(UUID().uuidString).mov"
        let output = library.projectFile(name, projectID: revision.id)
        pausePlayback()
        advancedProcessing = (opticalFlow ? AppString.p1OpticalFlow : AppString.p1FrameBlend).localized; advancedProgress = 0
        advancedTask = Task { @MainActor in
            var keep = false
            defer {
                if !keep { try? FileManager.default.removeItem(at: output) }
                advancedTask = nil; advancedProcessing = nil; advancedProgress = nil
            }
            do {
                try await AdvancedMediaProcessor.shared.blendFrames(url: source, output: output, targetFPS: fps, opticalFlow: opticalFlow) { progress in
                    await MainActor.run { advancedProgress = progress }
                }
                try Task.checkCancellation()
                guard editorProject == revisionState, let index = project.clips.firstIndex(where: { $0 == clip }) else {
                    advancedError = AppString.projectChangedDuringAnalysisAnalyzeAgain.rawValue; return
                }
                pushUndo()
                project.clips[index].fileName = name
                project.clips[index].interpolationOriginalFile = clip.fileName
                keep = true; persist(); refreshPreview()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { advancedError = error.localizedDescription }
            }
        }
    }
}

extension EditorView {
    var canCreateMulticam: Bool {
        guard let range = project.compoundSelectionRange(compoundSelection), (2...4).contains(range.count) else { return false }
        return project.clips[range].allSatisfy(\.canBecomeMulticamAngle)
    }

    func openMulticamAlignment() {
        guard canCreateMulticam,let range=project.compoundSelectionRange(compoundSelection) else { return }
        multicamAlignment = MulticamAlignmentDraft(clips:Array(project.clips[range]))
    }

    func createMulticam(autoSync: Bool, manualOffsets: [Double]? = nil, timecodeSync:Bool = false) {
        guard !audioBusy, !importing, advancedTask == nil, canCreateMulticam,
              let range = project.compoundSelectionRange(compoundSelection) else { return }
        let originals = Array(project.clips[range])
        let revisionState = editorProject
        let revision = revisionState.project
        guard let first = originals.first else { return }
        let urls = originals.map { library.mediaURL(for: $0, projectID: revision.id) }
        let position = clipStart(first)
        pausePlayback()
        advancedProcessing = AppString.p1Multicam.localized; advancedProgress = 0
        advancedTask = Task { @MainActor in
            defer { advancedTask = nil; advancedProcessing = nil; advancedProgress = nil }
            do {
                var offsets = manualOffsets ?? [Double](repeating: 0, count: originals.count)
                guard offsets.count == originals.count, offsets.allSatisfy({$0.isFinite && abs($0)<=30}),offsets.first==0 else { throw AdvancedMediaError.multicamSync }
                if timecodeSync {
                    let reference=try await MulticamTimecode.read(url:urls[0])
                    for index in originals.indices.dropFirst() {
                        try Task.checkCancellation()
                        let timecode=try await MulticamTimecode.read(url:urls[index])
                        guard let offset=reference.offset(to:timecode,referenceStart:originals[0].start,otherStart:originals[index].start) else {throw AdvancedMediaError.multicamSync}
                        offsets[index]=offset
                        advancedProgress=Double(index+1)/Double(originals.count)
                    }
                } else if autoSync {
                    var reference: AudioWaveform?
                    var referencePCM: MulticamPCM?
                    for (index, clip) in originals.enumerated() {
                        try Task.checkCancellation()
                        let end = min(clip.end, clip.start + 30)
                        let waveform = try await AudioWaveform.read(url: urls[index],
                            bins: max(100, Int((end-clip.start)*100)), sourceRange: clip.start..<end)
                        let pcm = try await MulticamPCM.read(url:urls[index],range:clip.start..<end)
                        if let reference, let referencePCM {
                            guard let coarse = MulticamAudioSync.offset(reference: reference, other: waveform),
                                  let offset = MulticamPCM.refine(reference:referencePCM,other:pcm,coarse:coarse) else {
                                throw AdvancedMediaError.multicamSync
                            }
                            offsets[index] = offset
                        } else { reference = waveform; referencePCM = pcm }
                        advancedProgress = Double(index + 1) / Double(originals.count)
                    }
                }
                let overlapStart = max(0, -(offsets.min() ?? 0))
                let length = zip(originals, offsets).map { clip, shift in
                    clip.end - (clip.start + overlapStart + shift)
                }.min() ?? 0
                guard length >= 0.3 else { throw AdvancedMediaError.multicamSync }
                let angles = zip(originals, offsets).map { clip, shift in
                    let start = clip.start + overlapStart + shift
                    return MulticamAngle(file: clip.fileName, start: start, end: start + length,
                                         sourceDuration: clip.sourceDuration)
                }
                var clip = first
                clip.start = angles[0].start; clip.end = angles[0].end
                clip.sourceStart = clip.start; clip.sourceDuration = clip.end
                clip.originalAudioDetached = true
                clip.multicam = MulticamClipSettings(id: UUID(), angles: angles, active: 0)
                let referenceAsset = AVURLAsset(url: urls[0])
                let audioTracks = try await referenceAsset.loadTracks(withMediaType: .audio)
                var updated = revision
                let removedEnd = position + originals.reduce(0) { $0 + $1.duration }
                // User chose a single synchronized interval rather than serial footage.
                updated.shiftLayers(afterRemoving: (position + length)..<removedEnd,
                                    audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts)
                updated.clips.replaceSubrange(range, with: [clip])
                if !audioTracks.isEmpty {
                    let cue = AudioCue(file: first.fileName, label: AppString.p1MulticamReference.rawValue,
                                       start: position, sourceStart: angles[0].start, length: length,
                                       multicamReferenceID: clip.multicam?.id, multicamReferenceAngle: 0,
                                       kind: "extracted", trackID: UUID())
                    updated.cues = (updated.cues ?? []) + [cue]
                }
                try Task.checkCancellation()
                guard editorProject == revisionState else {
                    advancedError = AppString.projectChangedDuringAnalysisAnalyzeAgain.rawValue; return
                }
                pushUndo(); project = updated
                selectedClipID = clip.id; playhead = position; mainClipTool = .more
                cancelCompoundSelection()
                persist(); refreshPreview()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { advancedError = AppString.p1SyncFailed.rawValue }
            }
        }
    }

    func changeMulticamReference(_ clip: EditClip, to angle: Int) {
        guard !audioBusy, !importing, advancedTask == nil, let settings = clip.multicam,
              settings.angles.indices.contains(angle), let cues = project.cues else { return }
        let references = project.resolvedMulticamReferenceCues(for: settings.id)
        guard !references.isEmpty, references.allSatisfy({ cue in
            cue.locked != true && cue.pitchOriginalFile == nil && cue.neuralSpeechMode == nil &&
            settings.angles.indices.contains(cue.multicamReferenceAngle ?? -1)
        }) else { advancedError = AppString.p1NeedsClearTracking.rawValue; return }
        let revision = editorProject
        let target = settings.angles[angle]
        let url = library.projectFile(target.file, projectID: project.id)
        pausePlayback()
        advancedProcessing = AppString.p1MulticamReference.localized
        advancedTask = Task { @MainActor in
            defer { advancedTask = nil; advancedProcessing = nil; advancedProgress = nil }
            do {
                guard let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first else {
                    throw AdvancedMediaError.unavailable
                }
                let available = try await track.load(.timeRange)
                var next = cues
                for index in next.indices {
                    guard let reference = references.first(where: { $0.id == next[index].id }) else { continue }
                    next[index] = reference
                    let prior = settings.angles[next[index].multicamReferenceAngle ?? 0]
                    let start = target.start + next[index].sourceStart - prior.start
                    guard let length = next[index].length, length > 0,
                          start >= available.start.seconds - 0.001,
                          start + length <= available.end.seconds + 0.001,
                          start >= target.start - 0.001,
                          start + length <= target.end + 0.001 else {
                        throw AdvancedMediaError.multicamSync
                    }
                    let delta = start - next[index].sourceStart
                    next[index].volumePoints = next[index].volumePoints?.map { point in
                        var shifted = point; shifted.sourceTime += delta; return shifted
                    }
                    next[index].balancePoints = next[index].balancePoints?.map { point in
                        var shifted = point; shifted.sourceTime += delta; return shifted
                    }
                    next[index].file = target.file; next[index].sourceStart = start
                    next[index].multicamReferenceAngle = angle
                }
                try Task.checkCancellation()
                guard editorProject == revision else { throw AudioPitchError.changed }
                pushUndo(); project.cues = next; persist(); refreshPreview()
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { advancedError = error.localizedDescription } }
        }
    }

    func switchMulticam(_ clip: EditClip, to angle: Int) {
        guard !audioBusy, !importing, let settings = clip.multicam,
              let index = project.clips.firstIndex(where: { $0 == clip }) else { return }
        guard settings.switching(clip, to: angle) != nil else {
            advancedError = AppString.p1NeedsClearTracking.rawValue; return
        }
        pausePlayback()
        let position = clipStart(clip)
        let elapsed = playhead - position
        guard elapsed >= -0.001, elapsed < clip.duration - 0.1 else {
            advancedError = AppString.p1MovePlayhead.rawValue; return
        }
        var parts: [EditClip]
        if elapsed < 0.1 {
            guard let changed = settings.switching(clip, to: angle) else { return }
            parts = [changed]
        } else {
            var left = DerivedClipEdit.slice(clip, from: 0, to: elapsed, id: clip.id)
            left.transitionOut = nil; left.transitionTarget = nil; left.transitionDuration = nil
            left.transitionBefore = nil; left.transitionAfter = nil
            let right = DerivedClipEdit.slice(clip, from: elapsed, to: clip.duration, id: UUID())
            guard let changed = settings.switching(right, to: angle) else { return }
            parts = [left, changed]
        }
        pushUndo(); project.clips.replaceSubrange(index...index, with: parts)
        selectedClipID = parts.last?.id; mainClipTool = .more
        persist(); refreshPreview()
    }
}

// Source-oriented target picker: tap a subject for a starting box, or drag
// a custom rectangle. The same coordinate system is passed into Vision.
struct MosaicTargetPanel: View {
    let clip: EditClip
    let url: URL
    let reframe: Bool
    let manualKey: Bool
    let onApply: ([CGRect], Bool, Double) -> Void
    let onCancel: () -> Void
    @State private var sourceTime: Double
    @State private var frame: CGImage?
    @State private var loadedSourceTime: Double?
    @State private var boxes: [CGRect] = []
    @State private var box: CGRect?
    @State private var blur = false
    @State private var failed = false

    init(clip: EditClip, url: URL, initialTime: Double, reframe: Bool, manualKey: Bool = false,
         onApply: @escaping ([CGRect], Bool, Double) -> Void, onCancel: @escaping () -> Void) {
        self.clip = clip; self.url = url; self.reframe = reframe; self.manualKey = manualKey
        self.onApply = onApply; self.onCancel = onCancel
        _sourceTime = State(initialValue: max(clip.start, min(initialTime, clip.end - 0.002)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(AppString.cancel.localized, action: onCancel)
                Spacer()
                Text(AppString.p1PickTarget.localized).font(.headline)
                Spacer()
                Button(AppString.apply.localized) { onApply(boxes, blur, sourceTime) }
                    .disabled(boxes.isEmpty || frame == nil || loadedSourceTime != sourceTime)
            }
            Text((manualKey ? AppString.p1ReframeKeyHint : reframe ? AppString.p1ReframeTargetHint : AppString.p1MultipleTargetsHint).localized)
                .font(.footnote).foregroundStyle(AppTheme.secondaryText)
            HStack {
                Text(AppString.startTimeS.localized)
                Spacer()
                Text(verbatim: (sourceTime - clip.start).timeLabel).monospacedDigit()
            }.font(.caption)
            Slider(value: $sourceTime, in: clip.start...max(clip.start + 0.001, clip.end - 0.002))
                .accessibilityLabel(AppString.startTimeS.localized)
            if let frame {
                GeometryReader { geometry in
                    let ratio = min(geometry.size.width / CGFloat(frame.width), geometry.size.height / CGFloat(frame.height))
                    let size = CGSize(width: CGFloat(frame.width) * ratio, height: CGFloat(frame.height) * ratio)
                    ZStack(alignment: .topLeading) {
                        Image(decorative: frame, scale: 1).resizable().frame(width: size.width, height: size.height)
                        ForEach(Array((boxes + (box.map { [$0] } ?? [])).enumerated()), id: \.offset) { _, region in
                            Rectangle().strokeBorder(AppTheme.accent, lineWidth: 3)
                                .background(AppTheme.accent.opacity(0.12))
                                .frame(width: region.width * size.width, height: region.height * size.height)
                                .position(x: region.midX * size.width, y: (1 - region.midY) * size.height)
                                .allowsHitTesting(false)
                        }
                    }.frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            guard size.width > 0, size.height > 0, reframe || boxes.count < 8 else { return }
                            func point(_ p: CGPoint) -> CGPoint {
                                CGPoint(x: min(1, max(0, p.x / size.width)), y: min(1, max(0, 1-p.y/size.height)))
                            }
                            let a = point(value.startLocation), b = point(value.location)
                            let w = max(0.08, abs(a.x-b.x)), h = max(0.08, abs(a.y-b.y))
                            box = CGRect(x: min(1-w, max(0, (a.x+b.x-w)/2)),
                                         y: min(1-h, max(0, (a.y+b.y-h)/2)), width: w, height: h)
                        }.onEnded { _ in
                            if let box {
                                if reframe { boxes = [box] }
                                else if boxes.count < 8 { boxes.append(box) }
                            }
                            box = nil
                        })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if failed {
                Text(AppString.cannotReadOriginalVideoTrack.localized).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Text(verbatim: "\(boxes.count) / \(reframe ? 1 : 8)").monospacedDigit()
                Spacer()
                Button(AppString.undo_ce7064.localized) { if !boxes.isEmpty { boxes.removeLast() } }.disabled(boxes.isEmpty)
                Button(AppString.reset.localized) { boxes = []; box = nil }.disabled(boxes.isEmpty)
            }
            if !reframe {
                Picker(AppString.p1AutoMosaic.localized, selection: $blur) {
                    Text(AppString.p1MosaicPixels.localized).tag(false)
                    Text(AppString.p1MosaicBlur.localized).tag(true)
                }.pickerStyle(.segmented)
            }
        }.padding().background(AppTheme.background)
            .task(id: sourceTime) {
                frame = nil; loadedSourceTime = nil; boxes = []; box = nil; failed = false
                do {
                    try await Task.sleep(for: .milliseconds(150))
                    let requestedTime = sourceTime
                    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: 960, height: 960)
                    generator.requestedTimeToleranceBefore = .zero
                    generator.requestedTimeToleranceAfter = .zero
                    let image = try await generator.image(at: CMTime(seconds: requestedTime, preferredTimescale: 60000)).0
                    try Task.checkCancellation()
                    guard requestedTime == sourceTime else { return }
                    frame = image; loadedSourceTime = requestedTime
                } catch { if !Task.isCancelled { failed = true } }
            }
    }
}

// 추적 실패 구간은 안전한 전체 모자이크로 렌더한다. 사용자가 실제 시간 범위를 검토할 수 있다.
struct MosaicReviewPanel: View {
    let analysis: SubjectMotionAnalysis
    let range: ClosedRange<Double>
    let gaps: [ClosedRange<Double>]
    let onApply: (SubjectMotionAnalysis) -> Void
    let onCancel: () -> Void
    let onInspect: (Double) -> Void
    @State private var reviewTime: Double
    @State private var strength: Double
    @State private var padding: Double

    init(analysis: SubjectMotionAnalysis, range: ClosedRange<Double>,
         onApply: @escaping (SubjectMotionAnalysis) -> Void, onCancel: @escaping () -> Void,
         onInspect: @escaping (Double) -> Void) {
        self.analysis = analysis; self.range = range
        self.gaps = analysis.reviewGaps(in: range)
        self.onApply = onApply; self.onCancel = onCancel; self.onInspect=onInspect
        _reviewTime=State(initialValue:range.lowerBound)
        _strength = State(initialValue: min(1, max(0.3, analysis.strength)))
        _padding = State(initialValue: min(1, max(0.2, analysis.padding)))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Slider(value: $strength, in: 0.3...1) { Text(AppString.p1MosaicStrength.localized) }
                    Slider(value: $padding, in: 0.2...1) { Text(AppString.p1MosaicPadding.localized) }
                }
                Section(AppString.p1ReviewGaps.localized) {
                    Text(AppString.p1ReviewMosaic.localized).font(.footnote)
                    Canvas { context,size in
                        let length=max(0.001,range.upperBound-range.lowerBound)
                        for gap in gaps {
                            let x=(gap.lowerBound-range.lowerBound)/length*size.width
                            let width=max(2,(gap.upperBound-gap.lowerBound)/length*size.width)
                            context.fill(Path(CGRect(x:x,y:0,width:width,height:size.height)),with:.color(.red.opacity(0.7)))
                        }
                        let cursor=(reviewTime-range.lowerBound)/length*size.width
                        context.fill(Path(CGRect(x:cursor,y:0,width:2,height:size.height)),with:.color(AppTheme.accent))
                    }.frame(height:18).background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:4))
                    Slider(value:$reviewTime,in:range)
                    Button(AppString.p1InspectFrame.localized) { onInspect(reviewTime) }
                    Text(AppString.p1InspectFrameHint.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                    if gaps.isEmpty { Text(AppString.p1NoGaps.localized) }
                    ForEach(Array(gaps.enumerated()), id: \.offset) { _, gap in
                        Button { reviewTime=gap.lowerBound; onInspect(reviewTime) } label: {
                            Text(verbatim: [(gap.lowerBound - range.lowerBound).timeLabel, (gap.upperBound - range.lowerBound).timeLabel].joined(separator: " – ")) // l10n-ignore: numeric time range separator
                                .monospacedDigit()
                        }
                    }
                }
            }
            .navigationTitle(AppString.p1MosaicSettings.localized)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(AppString.cancel.localized, action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppString.apply.localized) {
                        var result = analysis
                        result.strength = strength; result.padding = padding
                        onApply(result)
                    }
                }
            }
        }
    }
}

// Synchronized source-angle monitor. It does not replace the composed editor audio mix.
struct MulticamPreviewPanel: View {
    let clip: EditClip
    let settings: MulticamClipSettings
    let urls: [URL]
    let referenceAngle: Int
    let onChoose: (Int, Double) -> Void
    let onCancel: () -> Void
    @State private var elapsed: Double
    @State private var players: [AVPlayer] = []
    @State private var playing = false
    @State private var ready = false
    @State private var failed = false

    init(clip: EditClip, settings: MulticamClipSettings, urls: [URL], referenceAngle: Int,
         initialTime: Double, onChoose: @escaping (Int, Double) -> Void, onCancel: @escaping () -> Void) {
        self.clip = clip; self.settings = settings; self.urls = urls
        self.referenceAngle = referenceAngle; self.onChoose = onChoose; self.onCancel = onCancel
        _elapsed = State(initialValue: max(0, min(initialTime, clip.duration - 0.11)))
    }

    private func time(_ index: Int, _ elapsed: Double) -> CMTime {
        CMTime(seconds: settings.angles[index].start + clip.start - settings.angles[settings.active].start + elapsed * clip.speed,
               preferredTimescale: 60000)
    }

    private func pause() {
        players.forEach { $0.pause() }; playing = false
    }

    private func seek(_ value: Double) {
        pause()
        elapsed = value
        for i in players.indices { players[i].seek(to: time(i, value), toleranceBefore: .zero, toleranceAfter: .zero) }
    }

    private func play() {
        guard ready else { return }
        let host = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(value: 1, timescale: 3)
        for i in players.indices { players[i].setRate(Float(clip.speed), time: time(i, elapsed), atHostTime: host) }
        playing = true
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if failed {
                    Text(AppString.cannotReadOriginalVideoTrack.localized).foregroundStyle(AppTheme.secondaryText)
                } else if players.isEmpty {
                    ProgressView()
                } else {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                        ForEach(players.indices, id: \.self) { index in
                            VStack {
                                VideoPlayer(player: players[index]).allowsHitTesting(false).aspectRatio(16.0/9, contentMode: .fit)
                                Button {
                                    pause(); onChoose(index, elapsed)
                                } label: {
                                    Label(AppString.p1Camera.format(Int64(index + 1)), systemImage: index == settings.active ? "checkmark.circle.fill" : "video")
                                }.disabled(!ready || index == settings.active)
                            }
                        }
                    }
                }
                Slider(value: Binding(get: { elapsed }, set: { seek($0) }), in: 0...max(0.001, clip.duration - 0.11)).disabled(!ready)
                Text(verbatim: elapsed.timeLabel).monospacedDigit()
                Button {
                    if playing { pause() } else { play() }
                } label: { Image(systemName: playing ? "pause.fill" : "play.fill").font(.title2) }
                .disabled(!ready)
                Spacer(minLength: 0)
            }.padding()
            .navigationTitle(AppString.p1MulticamMonitor.localized)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(AppString.cancel.localized) { pause(); onCancel() } } }
            .task {
                guard settings.angles.indices.contains(settings.active), urls.count == settings.angles.count else { failed = true; return }
                var monitorURLs = urls
                var protected = Set<URL>()
                for index in urls.indices where index != referenceAngle {
                    if Task.isCancelled { return }
                    let url=urls[index]
                    if let track = (try? await AVURLAsset(url:url).loadTracks(withMediaType:.video))?.first {
                        if await PreviewProxyCache.cachedURL(for:url,source:track) == nil {
                            _ = try? await PreviewProxyCache.prepare(url,preserving:protected)
                        }
                        if let proxy = await PreviewProxyCache.cachedURL(for:url,source:track) { monitorURLs[index]=proxy; protected.insert(url) }
                    }
                }
                guard !Task.isCancelled else { return }
                players = monitorURLs.enumerated().map { index, url in
                    let player = AVPlayer(url: url); player.isMuted = index != referenceAngle
                    player.automaticallyWaitsToMinimizeStalling = false
                    return player
                }
                defer { pause() }
                for _ in 0..<100 {
                    if Task.isCancelled { return }
                    if players.contains(where: { $0.currentItem?.status == .failed }) { failed = true; return }
                    if players.allSatisfy({ $0.currentItem?.status == .readyToPlay }) { ready = true; break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard ready else { failed = true; return }
                seek(elapsed)
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    if playing, let player = players.first {
                        let current = (player.currentTime().seconds - time(0, 0).seconds) / clip.speed
                        if current.isFinite, current >= elapsed { elapsed = min(max(0, clip.duration-0.11), current) }
                        if elapsed >= clip.duration-0.11 { pause() }
                    }
                }
            }
            .onDisappear { pause() }
        }
    }
}

struct CompoundTrimPanel: View {
    let duration: Double
    let onApply: (ClosedRange<Double>) -> Void
    let onCancel: () -> Void
    @State private var start = 0.0
    @State private var end: Double

    init(duration: Double, onApply: @escaping (ClosedRange<Double>) -> Void, onCancel: @escaping () -> Void) {
        self.duration = duration; self.onApply = onApply; self.onCancel = onCancel
        _end = State(initialValue: duration)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(AppString.startTimeS.localized) {
                    Slider(value: Binding(get: { start }, set: { start = min($0, end-0.1) }), in: 0...max(0.001, duration-0.1))
                    Text(verbatim: start.timeLabel).monospacedDigit()
                }
                Section(AppString.endTimeS.localized) {
                    Slider(value: Binding(get: { end }, set: { end = max(start+0.1, $0) }), in: min(0.1,duration)...max(0.101,duration))
                    Text(verbatim: end.timeLabel).monospacedDigit()
                }
            }
            .navigationTitle(AppString.p1TrimCompound.localized)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(AppString.cancel.localized, action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppString.apply.localized) { onApply(start...end) }
                        .disabled(end-start < 0.099 || (start < 0.001 && duration-end < 0.001))
                }
            }
        }
    }
}

// 효과와 모션의 편집 초안은 적용 시 한 번의 Undo로 전체 그룹에 반영한다.
struct CompoundAppearancePanel: View {
    let duration: Double
    let onApply: (CompoundAppearance) -> Void
    let onCancel: () -> Void
    @State private var draft: CompoundAppearance
    @State private var progress: Double
    @State private var pose: VisualMotionValue
    @State private var easing = "linear"

    init(appearance: CompoundAppearance, duration: Double, initialTime: Double,
         onApply: @escaping (CompoundAppearance) -> Void, onCancel: @escaping () -> Void) {
        self.duration = duration; self.onApply = onApply; self.onCancel = onCancel
        let fraction = min(1,max(0,initialTime/max(0.001,duration)))
        _draft = State(initialValue: appearance)
        _progress = State(initialValue: fraction)
        _pose = State(initialValue: appearance.value(at: fraction))
    }

    private var hasKey: Bool { draft.motion.times(in: 0...1).contains { abs($0-progress) < 0.000001 } }

    private func update(_ value: VisualMotionValue) {
        pose = value
        draft.addKey(at: progress, value: value, easing: easing)
    }

    private func selectTime(_ fraction: Double) {
        progress = fraction
        pose = draft.value(at: fraction)
        easing = draft.motion.position?.first(where: { abs($0.time-fraction) < 0.000001 })?.easing ?? "linear"
    }

    private func slider(_ title: AppString, value: Double, range: ClosedRange<Double>,
                        change: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title.localized)
                Spacer()
                Text(verbatim: value.formatted(.number.precision(.fractionLength(2)))).monospacedDigit()
            }.font(.caption)
            Slider(value: Binding(get: { value }, set: change), in: range)
                .accessibilityLabel(title.localized)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(AppString.effects.localized) {
                    Picker(AppString.none.localized, selection: $draft.effect) {
                        Text(AppString.none.localized).tag(nil as String?)
                        ForEach(VideoEffectCatalog.Category.allCases, id: \.self) { category in
                            Section(category.titleKey.localized) {
                                ForEach(VideoEffectCatalog.entries.filter { $0.category == category }) { entry in
                                    Text(FrameLocalization.text(entry.title)).tag(Optional(entry.id))
                                }
                            }
                        }
                    }
                    if draft.effect != nil {
                        slider(.intensity, value: draft.intensity, range: 0...1) { draft.intensity = $0 }
                    }
                }
                Section(AppString.keyframes.localized) {
                    HStack {
                        Text(verbatim: (progress*duration).timeLabel).monospacedDigit()
                        Spacer()
                        Text(verbatim: duration.timeLabel).monospacedDigit()
                    }
                    Slider(value: Binding(get: { progress }, set: { selectTime($0) }), in: 0...1)
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(draft.motion.times(in: 0...1), id: \.self) { key in
                                Button {
                                    selectTime(key)
                                } label: {
                                    VStack(spacing: 3) {
                                        Image(systemName: abs(key-progress)<0.000001 ? "diamond.fill" : "diamond")
                                        Text(verbatim: (key*duration).timeLabel).font(.caption2).monospacedDigit()
                                    }.frame(minWidth: 44,minHeight: 44)
                                }.buttonStyle(.bordered)
                            }
                        }
                    }
                    HStack {
                        Button(AppString.addKeyframeAtCurrentPosition.localized) { update(pose) }.disabled(hasKey)
                        Spacer()
                        Button(AppString.delete.localized, role: .destructive) {
                            draft.removeKey(at: progress); selectTime(progress)
                        }.disabled(!hasKey)
                    }
                    slider(.positionX, value: Double(pose.position.x), range: -1...2) { value in var next = pose; next.position.x = value; update(next) }
                    slider(.positionY, value: Double(pose.position.y), range: -1...2) { value in var next = pose; next.position.y = value; update(next) }
                    slider(.scale, value: pose.scale, range: 0.05...8) { value in var next = pose; next.scale = value; update(next) }
                    slider(.rotate, value: pose.rotation, range: -180...180) { value in var next = pose; next.rotation = value; update(next) }
                    slider(.opacity, value: pose.opacity, range: 0...1) { value in var next = pose; next.opacity = value; update(next) }
                    Picker(AppString.p1InterpolationCurve.localized, selection: $easing) {
                        Text(AppString.linear.localized).tag("linear")
                        Text(AppString.easeIn.localized).tag("easeIn")
                        Text(AppString.easeOut.localized).tag("easeOut")
                        Text(AppString.sCurve.localized).tag("easeInOut")
                    }.onChange(of: easing) { _, curve in
                        if hasKey { draft.motion.setEasing(curve,at: progress) }
                    }.disabled(!hasKey)
                }
                Button(AppString.reset.localized, role: .destructive) {
                    draft = CompoundAppearance(); selectTime(progress)
                }
            }
            .navigationTitle(AppString.p1CompoundAppearance.localized)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(AppString.cancel.localized, action: onCancel) }
                ToolbarItem(placement: .confirmationAction) { Button(AppString.apply.localized) { onApply(draft) } }
            }
        }
    }
}

struct ReframeKeyListPanel: View {
    let clip: EditClip
    let onApply: ([MotionPoint]) -> Void
    let onCancel: () -> Void
    @State private var keys: [MotionPoint]

    init(clip: EditClip, onApply: @escaping ([MotionPoint]) -> Void, onCancel: @escaping () -> Void) {
        self.clip = clip; self.onApply = onApply; self.onCancel = onCancel
        _keys = State(initialValue: clip.subjectReframe?.centerKeys ?? [])
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach($keys, id: \.time) { $key in
                    VStack(alignment: .leading) {
                        HStack {
                            Text(verbatim: ((key.time-clip.start)/max(0.25,clip.speed)).timeLabel).monospacedDigit()
                            Spacer()
                            Button(role: .destructive) { let time = key.time; keys.removeAll { $0.time == time } } label: { Image(systemName: "trash") }
                        }
                        HStack {
                            Text(AppString.positionX.localized)
                            Slider(value: $key.x, in: 0...1)
                        }
                        HStack {
                            Text(AppString.positionY.localized)
                            Slider(value: $key.y, in: 0...1)
                        }
                        Picker(AppString.p1InterpolationCurve.localized, selection: Binding(
                            get: { key.easing ?? "linear" }, set: { key.easing = $0 })) {
                            Text(AppString.linear.localized).tag("linear")
                            Text(AppString.easeIn.localized).tag("easeIn")
                            Text(AppString.easeOut.localized).tag("easeOut")
                            Text(AppString.sCurve.localized).tag("easeInOut")
                        }
                    }
                }
            }
            .navigationTitle(AppString.p1ReframeKeyList.localized)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(AppString.cancel.localized,action:onCancel) }
                ToolbarItem(placement: .confirmationAction) { Button(AppString.apply.localized) { onApply(keys) } }
            }
        }
    }
}

struct MulticamAlignmentDraft: Identifiable {
    let id=UUID()
    let clips:[EditClip]
}

struct MulticamAlignmentPanel: View {
    let clips:[EditClip]
    let onApply: ([Double])->Void
    let onCancel: ()->Void
    @State private var offsets:[Double]

    init(clips:[EditClip],onApply:@escaping([Double])->Void,onCancel:@escaping()->Void) {
        self.clips=clips;self.onApply=onApply;self.onCancel=onCancel
        _offsets=State(initialValue:Array(repeating:0,count:clips.count))
    }
    private var overlap:Double {
        let start=max(0,-(offsets.min() ?? 0))
        return zip(clips,offsets).map{$0.0.duration-start-$0.1}.min() ?? 0
    }
    var body:some View {
        NavigationStack {
            Form {
                Text(AppString.p1AlignmentHint.localized).font(.footnote)
                ForEach(Array(clips.indices.dropFirst()),id:\.self) { index in
                    Section(AppString.p1Camera.format(Int64(index+1))) {
                        HStack {
                            Text(verbatim:offsets[index].formatted(.number.precision(.fractionLength(3)))).monospacedDigit()
                            Spacer()
                            Button { offsets[index]=max(-30,offsets[index]-0.001) } label:{Image(systemName:"minus.circle")}
                            Button { offsets[index]=min(30,offsets[index]+0.001) } label:{Image(systemName:"plus.circle")}
                        }
                        Slider(value:$offsets[index],in:-30...30,step:0.01)
                    }
                }
                Section(AppString.duration.localized) { Text(verbatim:max(0,overlap).timeLabel).monospacedDigit() }
            }
            .navigationTitle(AppString.p1SyncManual.localized)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button(AppString.cancel.localized,action:onCancel)}
                ToolbarItem(placement:.confirmationAction){Button(AppString.apply.localized){onApply(offsets)}.disabled(overlap<0.3)}
            }
        }
    }
}

struct StabilizationSettingsPanel: View {
    let onApply:(CameraMotionAnalysis)->Void
    let onCancel:()->Void
    @State private var draft:CameraMotionAnalysis
    init(analysis:CameraMotionAnalysis,onApply:@escaping(CameraMotionAnalysis)->Void,onCancel:@escaping()->Void) {
        _draft=State(initialValue:analysis);self.onApply=onApply;self.onCancel=onCancel
    }
    var body:some View {
        NavigationStack {
            Form {
                Toggle(AppString.p1Stabilization.localized,isOn:Binding(get:{draft.enabled != false},set:{draft.enabled=$0}))
                Section(AppString.intensity.localized) { Slider(value:$draft.strength,in:0...1) }
                Section(AppString.p1StabilizationCrop.localized) { Slider(value:$draft.zoom,in:1...1.5) }
                Toggle(AppString.p1Perspective.localized,isOn:Binding(get:{draft.perspectiveEnabled != false},set:{draft.perspectiveEnabled=$0}))
                Toggle(AppString.p1RollingShutter.localized,isOn:Binding(get:{draft.rollingShutterEnabled != false},set:{draft.rollingShutterEnabled=$0}))
                Text(AppString.p1StabilizationHint.localized).font(.footnote)
            }
            .navigationTitle(AppString.p1StabilizationSettings.localized)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button(AppString.cancel.localized,action:onCancel)}
                ToolbarItem(placement:.confirmationAction){Button(AppString.apply.localized){onApply(draft)}}
            }
        }
    }
}
