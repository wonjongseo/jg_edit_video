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

// A compact selection bar; the timeline owns selection and remains visible throughout.
struct CompoundSelectionBar: View {
    let count:Int
    let duration:Double
    let canMerge:Bool
    let canMulticam:Bool
    let multicamIssue:AppString?
    let highlightMerge:Bool
    let highlightMulticam:Bool
    let cancel:()->Void
    let clear:()->Void
    let merge:()->Void
    let multicam:()->Void

    var body:some View {
        GeometryReader{proxy in
            let compact=proxy.size.height<156
            if compact {
                ScrollView(.vertical) { content }.tutorialTargetViewport()
            }else{
                content
            }
        }.background(AppTheme.surface)
            .accessibilityIdentifier("editor.compound.selection")
    }

    private var content:some View {
        VStack(alignment:.leading,spacing:4) {
            HStack(spacing:8) {
                EditorHeaderActionButton(.cancel,label:AppString.cancel.rawValue,action:cancel)
                VStack(alignment:.leading,spacing:2) {
                    Text(AppString.p1MultiSelect.localized).font(.subheadline.weight(.semibold))
                    HStack(spacing:5) {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                        Text(AppString.selectedClipsValue.format(Int64(count))).fontWeight(.semibold)
                        Text(verbatim:"·") // l10n-ignore: language-independent separator
                        Text(verbatim:duration.timeLabel).monospacedDigit()
                    }.font(.caption).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                }.frame(maxWidth:.infinity,alignment:.leading)
                Button(action:clear) {
                    Text(AppString.deselectAll.localized).font(.caption.weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal,8).frame(minHeight:44)
                }.buttonStyle(.plain).disabled(count==0)
                    .foregroundStyle(count>0 ? AppTheme.accent:AppTheme.secondaryText)
                    .accessibilityIdentifier("editor.compound.clearSelection")
            }.frame(minHeight:44)
            HStack(spacing:8) {
                action(.p1Merge,icon:"link",enabled:canMerge,primary:true,perform:merge)
                    .accessibilityIdentifier("editor.compound.merge")
                    .tutorialHighlight(highlightMerge)
                action(.p1Multicam,icon:"video.badge.plus",enabled:canMulticam,primary:false,perform:multicam)
                    .accessibilityIdentifier("editor.multicam.create")
                    .tutorialHighlight(highlightMulticam)
            }
            Text((count<2 || !canMerge) ? AppString.p1SelectAdjacent.localized :
                 (multicamIssue.map{AppString.p1Multicam.localized+" · "+$0.localized} ?? AppString.p1MulticamDescription.localized))
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("editor.compound.selectionStatus")
        }.padding(.horizontal,10).padding(.bottom,4)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
    }

    private func action(_ title:AppString,icon:String,enabled:Bool,primary:Bool,perform:@escaping()->Void)->some View {
        Button(action:perform) {
            Label(title.localized,systemImage:icon)
                .font(.system(size:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.72)
                .frame(maxWidth:.infinity,minHeight:44)
                .foregroundStyle(enabled && primary ? AppTheme.accentForeground:enabled ? AppTheme.accent:AppTheme.secondaryText)
                .background(enabled && primary ? AppTheme.accent:AppTheme.elevated,in:RoundedRectangle(cornerRadius:10))
                .overlay{RoundedRectangle(cornerRadius:10).strokeBorder(enabled && !primary ? AppTheme.accent.opacity(0.6):AppTheme.line,lineWidth:1)}
        }.buttonStyle(.plain).disabled(!enabled)
            .accessibilityHint((title == .p1Multicam ? multicamIssue?.localized:nil) ?? (enabled ? "":AppString.p1SelectAdjacent.localized))
    }
}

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
        case .scale: return .clipScale
        case .position: return .clipPosition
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
        ("camera.filters", .filters), ("sparkles", .effects), ("rectangle", .canvas), ("camera", .capture), ("pencil.tip", .drawing)]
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

// 가벼운 값 스냅샷으로 전체 도구의 실제 SwiftUI 타입/클로저를 편집 상태와 분리합니다.
private struct EditorGlobalToolRow: Identifiable {
    let item: EditorToolbarItem
    let applied: Bool
    let highlighted: Bool
    let enabled: Bool
    var id: String { item.id }
}

private struct EditorGlobalToolNavigation: View {
    let rows: [EditorGlobalToolRow]
    let memory: EditorBrowseMemory
    let rememberToolScroll: Bool
    let action: (EditorToolbarCommand) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: EditorPlatformUI.isDesktop) {
            HStack(spacing: EditorToolbarMetrics.spacing) {
                ForEach(rows) { row in
                    EditorGlobalToolTile(row: row, action: action)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 3)
            .background {
                if rememberToolScroll {
                    EditorToolScrollMemoryBridge(memory: memory, scope: EditorBrowseMemory.globalToolScope)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .tutorialTargetViewport()
        .accessibilityIdentifier("editor.globalToolNavigation")
    }
}

private struct EditorGlobalToolTile: View {
    let row: EditorGlobalToolRow
    let action: (EditorToolbarCommand) -> Void

    @ViewBuilder
    var body: some View {
        if case .primary(let title) = row.item.command {
            Button { action(row.item.command) } label: {
                EditorActionTile(title: title == .trim ? AppString.edit.rawValue : title.titleKey.rawValue,
                    icon: row.item.icon, toolbar: true, applied: row.applied)
            }.buttonStyle(.plain).id(title)
                .tutorialHighlight(row.highlighted)
                .accessibilityLabel(title == .trim ? AppString.editVideo.localized : title.titleKey.localized)
                .accessibilityValue(row.applied ? AppString.applied.localized : "")
                .accessibilityIdentifier("editor.globalTool." + title.rawValue)
        } else {
            Button { action(row.item.command) } label: {
                EditorActionTile(title: AppString.delete.rawValue, icon: "trash", destructive: true, toolbar: true)
            }.buttonStyle(.plain).disabled(!row.enabled).id("selectedVideoDelete")
        }
    }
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

    var selectedCompoundAudioGroup: UUID? {
        guard activeTool == .audio, case .cue(let id)? = selectedTrack, compoundInternalGroup == nil else { return nil }
        ensureTimelineReadCache()
        return timelineReadCache.compoundAudioRows[id] == nil ? nil : id
    }

    var standardToolPanelMode: EditorStandardPanelLayout.Mode {
        if selectedCompoundAudioGroup != nil { return .trackEditing }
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
        if selectedCompoundAudioGroup != nil { return compoundAdjustment == nil }
        guard !compoundSelecting, !textMode, advancedVisualDraft == nil, !showLayerManagementPanel, contextualOption == nil else { return false }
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
        mainClipTool = nil; mainClipSpeedDraft = nil; discardCompoundAdjustment(); globalToolReturn = nil
        contextualMoreTrack = nil; contextualOption = nil
        audioTimelineTool = nil; audioSpeedDraft = nil; audioFadeDraft = nil
        audioRevealTrackID = nil
        activeTool = .trim; inspectorOpen = false
    }

    var usesDedicatedTrackWorkspace: Bool {
        if selectedCompoundAudioGroup != nil { return compoundAdjustment != nil }
        guard !compoundSelecting, motionDraft == nil else { return false }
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

    @inline(never)
    func dedicatedTrackWorkspace(size: CGSize) -> AnyView {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        let range: ClosedRange<Double> = {
            if showLayerManagementPanel || contextualOption == .timing { return 0...max(0,project.duration) }
            if let track = selectedTrack, let row = studioTracks.first(where: { $0.id == track }) {
                return row.start...max(row.start,row.end)
            }
            if let draft = compoundAdjustment, let first = draft.original.first {
                let start = clipStart(first)
                return start...(start + draft.original.reduce(0.0) { $0+$1.duration })
            }
            if let scope = selectedCompoundScope, let first = scope.members.first {
                let start = clipStart(first)
                return start...(start + scope.duration)
            }
            if let clip = selectedClip, let segment = timelineMainSegments.first(where: { $0.clip.id == clip.id }) {
                return segment.start...max(segment.start,segment.start + clip.duration)
            }
            return 0...max(0,project.duration)
        }()
        let previewContent = dedicatedTrackPreview(range: range)
        return AnyView(EditorResizableSplit(size: size, storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: AppString.detailEditingArea.rawValue,
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: previewContent, panel: GeometryReader { geometry in
                standardToolPanel(height: geometry.size.height)
            }))
    }

    @inline(never)
    private func dedicatedTrackPreview(range: ClosedRange<Double>) -> AnyView {
        let image = dedicatedTrackPreviewBase()
        if !dedicatedWorkspaceIsMenu {
            // 마스크/애니메이션 등 시간축 편집이 목적이 아닌 도구에는
            // 선택 구간 눈금조차 추가하지 않고 실제 영상 재생만 제공합니다.
            let strip = advancedVisualDraft == nil || advancedVisualTab.usesSelectionTimeStrip
                ? dedicatedTrackTimeStrip(detailPlaybackRange ?? range) : nil
            let controls = dedicatedTrackTransport()
            return AnyView(VStack(spacing: 0) {
                image
                if let strip { strip.disabled(contextualOption == .tracking && trackingOverlay) }
                controls.disabled(contextualOption == .tracking && trackingOverlay)
            })
        }
        return AnyView(VStack(spacing: 0) { image })
    }

    @inline(never)
    private func dedicatedTrackPreviewBase() -> AnyView {
        AnyView(preview.frame(maxWidth: .infinity, maxHeight: .infinity))
    }

    @inline(never)
    private func dedicatedTrackTimeStrip(_ range: ClosedRange<Double>) -> AnyView {
        AnyView(standardSelectionTimeStrip(range: range))
    }

    @inline(never)
    private func dedicatedTrackTransport() -> AnyView {
        AnyView(playbackControls(precision: advancedVisualDraft == nil || advancedVisualTab != .animation, showKeyframe: false))
    }

    // 최적화된 기기 빌드에서 전체 도구의 제네릭/스택을 동시에 만들지 않습니다.
    // 실제 선택된 경로만 평가하고 공통 프레임을 별도 단계로 적용합니다.
    @inline(never)
    func standardToolPanel(height: CGFloat) -> AnyView {
        let content = standardToolPanelContent()
        return standardToolPanelFrame(content, height: height)
    }

    @inline(never)
    private func standardToolPanelFrame(_ content: AnyView, height: CGFloat) -> AnyView {
        AnyView(content.frame(height: height)
            .background(AppTheme.background)
            .accessibilityIdentifier("editor.standardToolPanel"))
    }

    @inline(never)
    private func standardToolPanelContent() -> AnyView {
        if compoundSelecting { return compoundSelectionContent() }
        if let group = selectedCompoundAudioGroup {
            if let draft = compoundAdjustment, draft.group == group { return compoundAdjustmentContent(draft) }
            return compoundAudioPanelContent(group)
        }
        if let group = activeCompoundGroup {
            if let draft = compoundAdjustment, draft.group == group {
                return compoundAdjustmentContent(draft)
            }
            return compoundGroupContent(group, more: mainClipTool == .more)
        }
        if textMode { return textModeToolContent() }
        if let draft = advancedVisualDraft { return advancedVisualToolContent(draft) }
        if case let .main(clip, tool) = standardToolRoute, tool == .speed || tool == .rotation {
            return inlineMainDraftContent(clip, tool: tool)
        }
        let content = toolPanel()
        return standardRoutedToolContent(content, scroll: !(usesSingleRowTools || showLayerManagementPanel || contextualOption != nil))
    }

    @inline(never)
    private func compoundAudioPanelContent(_ group: UUID) -> AnyView {
        AnyView(EditorSingleRowActions(back: returnToGeneralToolsKeepingSelection, memory: browseMemory,
            scope: EditorBrowseMemory.trackToolScope("audio", id: group)) {
            HStack(spacing: EditorToolbarMetrics.spacing) {
                mainClipAction(.volume, icon: "speaker.wave.2", applied: (project.compoundMembers(for: group).first?.groupGain ?? 1) != 1) {
                    beginCompoundAdjustment(group, speed: false)
                }.disabled(!project.canAdjustCompound(group))
                mainClipAction(.p1EditMembers, icon: "square.stack") { beginCompoundWorkspace(group) }
                mainClipAction(.unlink, icon: "link.badge.minus") { confirmCompoundAudioDetach = true }
                    .disabled(!project.canAdjustCompound(group) || audioBusy ||
                        !project.compoundMembers(for: group).contains {
                            $0.originalAudioDetached != true && $0.compoundAudioMuted != true &&
                            $0.originalAudioSettings?.muted != true && videoHasOriginalAudio($0)
                        })
                let allMuted = project.compoundMembers(for: group).first?.compoundAudioMuted == true
                mainClipAction(allMuted ? .unmute : .mute, icon: allMuted ? "speaker.wave.2" : "speaker.slash") { toggleCompoundAudioMuted(group) }
                    .disabled(!project.canAdjustCompound(group))
            }
        }.frame(height: EditorToolbarMetrics.rowHeight).accessibilityIdentifier("editor.compound.audio.actions"))
    }

    func toggleCompoundAudioMuted(_ group: UUID) {
        guard !audioBusy, project.canAdjustCompound(group),
              let first = project.compoundMembers(for: group).first else { return }
        var next = project
        let muted = first.compoundAudioMuted != true
        for i in next.clips.indices where next.clips[i].compoundGroupID == group {
            next.clips[i].compoundAudioMuted = muted ? true : nil
        }
        pausePlayback()
        if commitEditorChange(next) { refreshPreview() }
    }

    @inline(never)
    private func compoundSelectionContent() -> AnyView {
        AnyView(compoundSelectionPanel)
    }

    @inline(never)
    private func compoundAdjustmentContent(_ draft: CompoundAdjustmentDraft) -> AnyView {
        AnyView(compoundAdjustmentPanel(draft))
    }

    @inline(never)
    private func compoundGroupContent(_ group: UUID, more: Bool) -> AnyView {
        if more { return AnyView(ScrollView { compoundGroupMore(group) }.tutorialTargetViewport()) }
        return AnyView(compoundGroupPanel(group))
    }

    @inline(never)
    private func textModeToolContent() -> AnyView {
        AnyView(textModePanel(scrollOptions: true))
    }

    @inline(never)
    private func advancedVisualToolContent(_ draft: AdvancedVisualDraft) -> AnyView {
        let header = advancedVisualToolHeader()
        let reset = advancedVisualToolReset(draft)
        let controls = advancedVisualToolControls(draft)
        let footer = advancedVisualToolFooter(draft)
        let tab = advancedVisualTab
        return AnyView(VStack(spacing: 0) {
            header
            footer
            reset
            ScrollView {
                controls
                    .padding(.horizontal, EditorInlinePanelMetrics.horizontal)
                    .padding(.top, EditorInlinePanelMetrics.contentTop)
                    .padding(.bottom, EditorInlinePanelMetrics.controlSpacing)
            }.tutorialTargetViewport().scrollIndicators(.visible).id(tab)
        })
    }

    @inline(never)
    private func advancedVisualToolHeader() -> AnyView {
        AnyView(inlineDraftHeader(title: advancedVisualTab.displayKey,
            cancel: { finishAdvancedVisual(save: false) },
            confirm: { finishAdvancedVisual(save: true) }))
    }

    @inline(never)
    private func advancedVisualToolReset(_ draft: AdvancedVisualDraft) -> AnyView {
        AnyView(advancedVisualControls(draft, resetOnly: true))
    }

    @inline(never)
    private func advancedVisualToolControls(_ draft: AdvancedVisualDraft) -> AnyView {
        AnyView(advancedVisualControls(draft))
    }

    @inline(never)
    private func advancedVisualToolFooter(_ draft: AdvancedVisualDraft) -> AnyView {
        AnyView(advancedVisualScopeFooter(draft))
    }

    @inline(never)
    private func inlineMainDraftContent(_ clip: EditClip, tool: MainClipTool) -> AnyView {
        let header = inlineMainDraftHeader(clip, tool: tool)
        let reset = inlineMainDraftReset(tool)
        let controls = inlineMainDraftControls(tool)
        return AnyView(VStack(spacing: 0) {
            header
            if tool == .rotation, let draft = mainClipRotationDraft { mainRotationScope(draft) }
            reset
            ScrollView {
                controls
                    .padding(.horizontal, EditorInlinePanelMetrics.horizontal)
                    .padding(.top, EditorInlinePanelMetrics.contentTop)
                    .padding(.bottom, EditorInlinePanelMetrics.buttonSpacing)
            }.tutorialTargetViewport().scrollIndicators(.visible).id(tool)
        })
    }

    @inline(never)
    private func inlineMainDraftHeader(_ clip: EditClip, tool: MainClipTool) -> AnyView {
        AnyView(inlineDraftHeader(title: tool.displayKey,
            cancel: { leaveMainClipPanel(tool: tool, clipID: clip.id) },
            confirm: {
                if tool == .speed { commitMainClipSpeed() } else { commitMainClipRotation() }
            }))
    }

    @inline(never)
    private func inlineMainDraftReset(_ tool: MainClipTool) -> AnyView {
        AnyView(mainClipResetRow(tool))
    }

    @inline(never)
    private func inlineMainDraftControls(_ tool: MainClipTool) -> AnyView {
        if tool == .speed, let draft = mainClipSpeedDraft { return mainSpeedToolContent(draft) }
        if tool == .rotation, let draft = mainClipRotationDraft { return mainRotationToolContent(draft) }
        return AnyView(EmptyView())
    }

    @inline(never)
    private func mainSpeedToolContent(_ draft: MainClipSpeedDraft) -> AnyView {
        AnyView(mainClipSpeedControls(draft))
    }

    @inline(never)
    private func mainRotationToolContent(_ draft: ClipRotationDraft) -> AnyView {
        AnyView(mainClipRotationControls(draft))
    }

    @inline(never)
    private func standardRoutedToolContent(_ content: AnyView, scroll: Bool) -> AnyView {
        if scroll {
            return AnyView(ScrollView(.vertical) { content.frame(maxWidth: .infinity) }.tutorialTargetViewport().scrollIndicators(.visible))
        }
        return AnyView(content.frame(maxWidth: .infinity))
    }

    func inlineDraftHeader(title: String, cancel: @escaping () -> Void, confirm: @escaping () -> Void) -> some View {
        EditorWorkspaceHeader(title: title) {
            EditorHeaderActionButton(.cancel, label: AppString.cancelEditing.rawValue) { cancel() }
        } trailing: {
            EditorHeaderActionButton(.confirm, label: AppString.finishEditing.rawValue) { confirm() }
        }.accessibilityIdentifier("editor.inlineDraftHeader")
    }

    @inline(never)
    func toolPanel() -> AnyView {
        if showLayerManagementPanel { return layerManagementToolContent() }
        if let option = contextualOption, let item = selectedInspectorOverlay {
            return overlayOptionToolContent(option, item: item)
        }
        if let option = contextualOption, let layer = project.videoLayers?.first(where: { $0.id == pipSelection }),
           selectedTrack == .pip(layer.id) {
            return pipOptionToolContent(option, layer: layer)
        }
        switch standardToolRoute {
        case let .main(clip, tool): return mainToolContent(clip, tool: tool)
        case let .audio(cue): return audioToolContent(cue)
        case let .legacyAudio(file): return legacyAudioToolContent(file)
        case let .overlay(item): return overlayToolContent(item)
        case .textCreation: return textCreationToolContent()
        case let .pip(layer): return pipToolContent(layer)
        case .navigation: return generalToolPanel()
        }
    }

    @inline(never)
    private func layerManagementToolContent() -> AnyView { AnyView(layerManagementPanel) }
    @inline(never)
    private func overlayOptionToolContent(_ option: ContextualLayerOption, item: CanvasOverlay) -> AnyView {
        AnyView(contextualOptionsPanel(option, item: item))
    }
    @inline(never)
    private func pipOptionToolContent(_ option: ContextualLayerOption, layer: VideoLayer) -> AnyView {
        AnyView(contextualOptionsPanel(option, layer: layer))
    }
    @inline(never)
    private func mainToolContent(_ clip: EditClip, tool: MainClipTool) -> AnyView { mainClipPanel(clip, tool: tool) }
    @inline(never)
    private func audioToolContent(_ cue: AudioCue) -> AnyView { AnyView(audioTimelinePanel(cue)) }
    @inline(never)
    private func legacyAudioToolContent(_ file: String) -> AnyView { AnyView(audioLegacyTimelinePanel(file)) }
    @inline(never)
    private func overlayToolContent(_ item: CanvasOverlay) -> AnyView { AnyView(contextualOverlayPanel(item, expanded: true)) }
    @inline(never)
    private func textCreationToolContent() -> AnyView { AnyView(textCreationPanel) }
    @inline(never)
    private func pipToolContent(_ layer: VideoLayer) -> AnyView { AnyView(contextualPIPPanel(layer, expanded: true)) }

    // 타임라인에서 메인 클립을 탭하면 전용 메뉴로 전환하고 전체 도구로 돌아갈 수 있습니다.
    @inline(never)
    func mainClipPanel(_ clip: EditClip, tool: MainClipTool) -> AnyView {
        if tool == .actions { return mainClipActionsContent(clip, tool: tool) }
        return mainClipDetailContent(clip, tool: tool)
    }

    @inline(never)
    private func mainClipActionsContent(_ clip: EditClip, tool: MainClipTool) -> AnyView {
        let actions = mainClipActionsBody(clip)
        return AnyView(EditorSingleRowActions(back: {
            if compoundInternalGroup != nil { leaveCompoundWorkspace() }
            else { leaveMainClipPanel(tool: tool, clipID: clip.id) }
        }, memory: browseMemory, scope: EditorBrowseMemory.trackToolScope("main",id:clip.id)) {
            actions
        }.frame(height: EditorToolbarMetrics.rowHeight).accessibilityIdentifier("editor.mainClipPanel"))
    }

    @inline(never)
    private func mainClipActionsBody(_ clip: EditClip) -> AnyView {
        AnyView(sharedVideoActionGrid(clip, layer: nil))
    }

    @inline(never)
    private func mainClipDetailContent(_ clip: EditClip, tool: MainClipTool) -> AnyView {
        let header = mainClipDetailHeader(clip, tool: tool)
        let reset = inlineMainDraftReset(tool)
        let controls = mainClipDetailControls(clip, tool: tool)
        return AnyView(VStack(spacing: 2) {
            header
            if tool == .rotation, let draft = mainClipRotationDraft { mainRotationScope(draft) }
            reset
            controls.frame(minHeight: EditorActionLayout.standardGridHeight, alignment: .top)
        }
        .padding(.horizontal, 10).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(AppTheme.background)
        .contentShape(Rectangle())
        .accessibilityIdentifier("editor.mainClipPanel"))
    }

    @inline(never)
    private func mainClipDetailHeader(_ clip: EditClip, tool: MainClipTool) -> AnyView {
        AnyView(mainClipPanelHeader(clip, tool: tool))
    }

    @inline(never)
    private func mainClipDetailControls(_ clip: EditClip, tool: MainClipTool) -> AnyView {
        switch tool {
        case .actions: return AnyView(mainClipActionGrid(clip))
        case .speed:
            if let draft = mainClipSpeedDraft { return mainSpeedToolContent(draft) }
            return AnyView(Text(AppString.selectTheClipAgain.localized).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText))
        case .rotation:
            if let draft = mainClipRotationDraft { return mainRotationToolContent(draft) }
            return AnyView(EmptyView())
        case .more: return mainClipMoreContent()
        }
    }

    @inline(never)
    private func mainClipMoreContent() -> AnyView { AnyView(mainClipMoreControls) }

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
            .tutorialHighlight(tutorialActionTarget(title))

    }

    func mainClipActionGrid(_ clip: EditClip) -> some View {
        sharedVideoActionGrid(clip, layer: nil)
    }

    func sharedVideoActionGrid(_ clip: EditClip, layer: VideoLayer?, vertical: Bool = false) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: EditorToolbarMetrics.spacing)) : AnyLayout(HStackLayout(spacing: EditorToolbarMetrics.spacing))
        return layout {
            ForEach(toolOrder.items(layer == nil ? .mainVideo : .pipVideo)) { item in
                switch item.command {
                case .extra(.compoundDelete):
                    if layer == nil && compoundInternalGroup != nil {
                        mainClipAction(.delete, icon: item.icon, destructive: true) { removeClip(clip) }
                            .disabled(!canUseSharedVideoTool(.delete, clip: clip, layer: nil))
                    }
                case .extra(.multiSelect):
                    if layer == nil && compoundInternalGroup == nil {
                        mainClipAction(.p1MultiSelect, icon: item.icon) { if prepareMainClipToolTarget() != nil { beginCompoundSelection() } }
                            .disabled(project.clips.count < 2)
                    }
                case .extra(.photoDuration):
                    if clip.isStillImage || isLegacyPhotoCandidate(clip) {
                        mainClipAction(clip.isStillImage ? AppString.photoDuration.rawValue : AppString.legacyPhotoDuration.rawValue, icon: item.icon) {
                            if layer != nil { beginPhotoDuration(clip) }
                            else if let current = prepareMainClipToolTarget(), current.isStillImage || isLegacyPhotoCandidate(current) { beginPhotoDuration(current) }
                        }
                            .disabled(!canUseSharedVideoTool(.speed, clip: clip, layer: layer))
                    }
                case .video(let tool):
                    if layer != nil || tool != .delete || compoundInternalGroup != nil {
                    mainClipAction(layer == nil && tool == .animation ? AppString.clipMotion.rawValue : tool.displayKey, icon: tool.icon, destructive: tool == .delete,
                                   applied: tool.isApplied(to: clip, layer: layer)) {
                        performSharedVideoTool(tool, clip: clip, layer: layer)
                    }.disabled(!canUseSharedVideoTool(tool, clip: clip, layer: layer))
                        .tutorialHighlight(canUseSharedVideoTool(tool, clip: clip, layer: layer) && tutorialHighlights(item.command))
                    }
                default: EmptyView()
                }
            }
        }.accessibilityIdentifier("editor.sharedVideoActions")
    }

    func canUseSharedVideoTool(_ tool: SharedVideoTool, clip: EditClip, layer: VideoLayer?) -> Bool {
        guard !audioBusy, !importing else { return false }
        if tool == .more { return true }
        if tool == .delete, layer == nil, let group = selectedCompoundGroup {
            let members = project.compoundMembers(for: group)
            return project.clips.count > members.count && !members.contains {
                $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true
            }
        }
        if layer == nil, tool == .delete, let group = compoundInternalGroup,
           project.compoundMembers(for: group).count <= 2 { return false }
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
        if let layer {
            guard canUseSharedVideoTool(tool, clip: clip, layer: layer) else { return }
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
            guard let clip = prepareMainClipToolTarget() else { return }
            if let group = selectedCompoundGroup {
                performCurrentCompoundVideoTool(tool, group: group)
                return
            }
            guard canUseSharedVideoTool(tool, clip: clip, layer: nil) else { return }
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
            case .animation:
                if isTutorialPractice { beginAdvancedVisual(.animation) }
                else { showClipMotionMenu = true }
            case .mask: beginAdvancedVisual(.mask)
            case .duplicate: duplicateClip(clip)
            case .delete: removeClip(clip)
            case .more: mainClipTool = .more
            }
        }
    }

    // 기본 행에 없는 고급 영상 조절만 더보기에 표시합니다.
    func sharedVideoMoreControls(layer: VideoLayer? = nil, prepare: @escaping () -> Void = {}) -> some View {
        EditorActionSection(title: AppString.advancedVideoAdjustments.rawValue) {
            ForEach(EditorVideoMenuCatalog.moreVisualTabs) { tab in
                sharedVisualAction(tab, icon: tab == .chroma ? "eyedropper" : "person.crop.rectangle", layer: layer, prepare: prepare)
            }
            if layer == nil {
                p1MosaicAction(prepare: prepare)
                p1StabilizationAction(prepare: prepare)
                if selectedCompoundScope == nil, selectedClip?.multicam != nil {
                    mainClipAction(.p1SwitchCamera, icon: "video.and.waveform", applied: true) { prepare(); if selectedCompoundScope == nil, selectedClip?.multicam != nil { p1Options = .camera } }
                }
            }
        }
    }

    func sharedVisualAction(_ tab: AdvancedVisualTab, icon: String, layer: VideoLayer?, prepare: @escaping () -> Void = {}) -> some View {
        let clips = layer.map { [$0.clip] } ?? selectedVideoTargets
        let applied = tab == .chroma ? (clips.contains { $0.advancedChroma != nil } || layer?.greenScreen == true) :
            (tab == .cutout && clips.contains { $0.automaticCutout != nil })
        return mainClipAction(tab.displayKey, icon: icon, applied: applied) { prepare(); beginAdvancedVisual(tab, layer: layer) }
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
        }, tutorialCurveHighlight: tutorialStep == .curve, tutorialRateTarget: tutorialHighlightsSpeedValue)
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
            }
        }.disabled(audioBusy)
    }

    func mainRotationScope(_ draft: ClipRotationDraft) -> some View {
        HStack(spacing: 8) {
            Text(draft.allClips ? AppString.allClips.localized : AppString.currentClip.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            Spacer(minLength: 0)
            AllClipsScopeButton(isOn: draft.allClips) {
                guard var current = mainClipRotationDraft else { return }
                current.allClips.toggle(); mainClipRotationDraft = current
                refreshPreview()
            }.disabled(project.clips.count <= 1 || compoundInternalGroup != nil || audioBusy)
        }.editorApplyScopeRow()
    }

    var mainClipMoreControls: some View { mainClipMoreControls(prepare: {}) }

    func mainClipMoreControls(prepare originalPrepare: @escaping () -> Void) -> some View {
        let prepare: () -> Void = {
            prepareMainClipToolTarget()
            originalPrepare()
        }
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.groupSpacing) {
            sharedVideoMoreControls(prepare: prepare).id("visual")
            EditorActionSection(title: AppString.timeAndMotion.rawValue) {
                p1InterpolationAction(prepare: prepare)
                if selectedCompoundScope != nil || isTutorialPractice || tutorialInteractionActive {
                    mainClipAction(.panZoom_b19a3b, icon: "viewfinder", applied: selectedCompoundScope?.members.first?.compoundAppearance?.panRange != nil || selectedClip?.mainPanRange != nil) {
                        prepare(); if let clip = selectedClip { beginPanZoomEditor(clip) }
                    }.disabled(selectedClip == nil || importing)
                }
                // Compound scopes have a distinct group speed control; retain that shortcut.
                if selectedCompoundScope != nil || tutorialStep == .curve {
                    mainClipAction(.speedCurve, icon: "waveform.path", applied: selectedVideoTargets.contains { $0.derivedEditType == .curve }) { prepare(); beginAdvancedTime(.curve) }.disabled(!selectedVideoTargetsAllowAnalysis)
                        .tutorialHighlight(tutorialStep == .curve)
                }
                mainClipAction(.reverse, icon: "arrow.uturn.backward", applied: selectedVideoTargets.contains { $0.derivedEditType == .reverse }) { prepare(); beginAdvancedTime(.reverse) }.disabled(!selectedVideoTargetsAllowAnalysis)
                mainClipAction(.freezeFrame, icon: "snowflake", applied: selectedVideoTargets.contains { $0.derivedEditType == .freeze }) { prepare(); if selectedCompoundScope != nil { beginAdvancedTime(.freeze) } else { beginFrameArtwork(drawing: false, freeze: true) } }.disabled(!selectedVideoTargetsAllowAnalysis)
            }.id("time")
            EditorActionSection(title: SmartClipEditMode.sectionTitle) {
                mainClipAction(SmartClipEditMode.silence.displayKey, icon: "waveform.slash", multilineTitle: true) { prepare(); beginSmartClipEdit(.silence) }
                    .disabled(selectedClip == nil)
                mainClipAction(SmartClipEditMode.transients.displayKey, icon: "waveform.path", multilineTitle: true) { prepare(); beginSmartClipEdit(.transients) }
                    .disabled(selectedClip == nil)
                mainClipAction(SmartClipEditMode.beats.displayKey, icon: "metronome", multilineTitle: true) { prepare(); beginSmartClipEdit(.beats) }
                    .disabled(selectedClip == nil)
                mainClipAction(SmartClipEditMode.highlights.displayKey, icon: "sparkles", multilineTitle: true) { prepare(); beginSmartClipEdit(.highlights) }
                    .disabled(selectedClip == nil)
            }.id("smart")
            // 연결/재연결은 오디오 행에서 실행합니다. 분리된 행까지 삭제된
            // 경우에만 메인 영상에서 원본 소리를 복원할 수 있습니다.
            if selectedCompoundScope == nil, let clip = selectedClip, videoHasOriginalAudio(clip),
               clip.originalAudioDetached == true, clip.multicam == nil, project.compoundAudioExtraction(for: clip.id) == nil,
               project.detachedOriginalAudio(for: clip.id).isEmpty {
                EditorActionSection(title: AppString.originalAudio_dcb39d.rawValue) {
                    mainClipAction(.restoreAudio, icon: "link.badge.plus") {
                        prepare()
                        guard selectedClipID == clip.id else { return }
                        requestOriginalAudioReconnect(clipID: clip.id)
                    }.disabled(audioBusy).accessibilityIdentifier("editor.video.reconnectOriginal")
                }.id("other")
            }
        }.scrollTargetLayout().disabled(audioBusy)
            .accessibilityIdentifier("editor.mainClip.more.tools")
    }

    func beginSmartClipEdit(_ mode: SmartClipEditMode) {
        guard !audioBusy, advancedTask == nil, selectedTrack == nil, let selected = selectedClip else { return }
        let scope=selectedCompoundScope
        let clip=scope?.displayClip ?? selected
        if let issue = selectedVideoTargets.compactMap({ project.smartClipEditIssue($0,mode:mode) }).first {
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
        smartEditRequest = SmartClipEditRequest(clip: clip, mode: mode, compound:scope)
    }

    func runSmartClipEdit(_ request: SmartClipEditRequest, options: SmartClipAnalysisOptions) {
        let clip = request.clip, mode = request.mode
        guard !audioBusy, advancedTask == nil, selectedTrack == nil else {return}
        if let scope=request.compound {
            guard project.compoundEditScope(scope.group)==scope else{return}
        }else{guard selectedClip==clip else{return}}
        guard (request.compound?.members ?? [clip]).allSatisfy({project.smartClipEditIssue($0,mode:mode)==nil}) else{return}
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
                } else if let scope=request.compound {
                    var combined:[Range<Double>]=[]
                    for (index,segment) in scope.segments.enumerated() {
                        try Task.checkCancellation()
                        let member=segment.clip
                        let source=library.mediaURL(for:member,projectID:snapshot.id)
                        let progress: @MainActor (Double)->Void = { value in
                            advancedProgress=(Double(index)+value)/Double(scope.members.count)
                        }
                        let parts:[Range<Double>]?
                        if mode == .highlights {
                            let waveform=try? await AudioWaveform.read(url:source,sourceRange:member.start..<member.end)
                            parts=try await AudioWaveform.activityHighlights(url:source,start:member.start,duration:member.duration,speed:segment.rate,waveform:waveform,options:options){progress($0)}
                        }else{
                            guard !(try await AVURLAsset(url:source).loadTracks(withMediaType:.audio)).isEmpty else {
                                advancedError=AppString.selectedVideoHasNoOriginalAudioTrackThisFeatureRequiresAVide_5d4ea8.rawValue;return
                            }
                            parts=try await AudioWaveform.analyzeSelection(url:source,start:member.start,duration:member.duration,speed:segment.rate,mode:mode,options:options){progress($0)}
                        }
                        let local=parts ?? [0..<member.duration]
                        if mode.removesTime {
                            for part in local {
                                let a=segment.offset+part.lowerBound,b=segment.offset+part.upperBound
                                if let previous=combined.last,abs(previous.upperBound-a)<0.000001 {
                                    combined[combined.count-1]=previous.lowerBound..<b
                                }else{combined.append(a..<b)}
                            }
                        }else{
                            // 기존 내부 경계는 이미 분할되어 있으므로 새 후보로 세지 않습니다.
                            for part in local.dropLast() {
                                let boundary=segment.offset+part.upperBound
                                combined.append((combined.last?.upperBound ?? 0)..<boundary)
                            }
                        }
                    }
                    if !mode.removesTime {combined.append((combined.last?.upperBound ?? 0)..<scope.duration)}
                    ranges=combined
                } else if mode == .highlights {
                    let waveform = try? await AudioWaveform.read(url: url, sourceRange: clip.start..<clip.end)
                    try Task.checkCancellation()
                    ranges = try await AudioWaveform.activityHighlights(url: url, start: clip.start,
                        duration: clip.duration, speed: min(10, max(0.1, clip.speed)), waveform: waveform, options: options) {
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
                    let speed = min(10, max(0.1, clip.speed))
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
                let plan = SmartClipEditPlan(original: clip, mode: mode, ranges: ranges, compound:request.compound)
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
        guard let plan = smartEditPlan, reviewed.original == plan.original, reviewed.mode == plan.mode,
              reviewed.compound == plan.compound else { return }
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
        guard commitEditorChange(updated) else{return}
        let selection=plan.compound.flatMap{updated.compoundMembers(for:$0.group).first?.id} ?? (updated.clips.contains(where:{$0.id==plan.original.id}) ? plan.original.id : updated.clips.first?.id)
        if let selection{returnToMainClipMenu(clipID:selection,menu:.more)}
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
              seconds.isFinite, seconds >= 0.1, seconds * max(0.1, old.speed) < Double(Int64.max) / 60_000 else {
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
        if let scope = selectedCompoundScope {
            guard !audioBusy, advancedTask == nil, project.canAdjustCompound(scope.group),
                  scope.members.allSatisfy({ action == .freeze || !$0.isStillImage }) else { return }
            guard scope.members.allSatisfy({ $0.subjectMosaic == nil && $0.subjectReframe == nil && $0.stabilization == nil && $0.interpolationOriginalFile == nil && $0.multicam == nil }) else {
                advancedError = AppString.p1NeedsClearTracking.rawValue; return
            }
            let local = playhead - clipStart(scope.members[0])
            if action == .freeze && (local < -0.001 || local > scope.duration + 0.001) {
                advancedError = AppString.moveThePlayheadToTheVideoPositionWhereYouWantToInsertAFreezeFrame.rawValue; return
            }
            pausePlayback()
            advancedTimeReturnMenu = mainClipTool == .more ? .more : .actions
            advancedTimeRequest = AdvancedTimeRequest(clip: scope.displayClip, action: action, localTime: min(scope.duration,max(0,local)), compound: scope)
            return
        }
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

    // All generated files are provisional until the entire collapsed clip can be saved.
    func startCompoundTimeEdit(_ scope: CompoundEditScope, request: AdvancedTimeRequest, choice: AdvancedTimeChoice) {
        guard !audioBusy, advancedTask == nil, project.compoundEditScope(scope.group) == scope,
              project.canAdjustCompound(scope.group) else { return }
        if case .curve(let curve) = choice, curve.rates.allSatisfy({ abs($0-1) < 0.000001 }) { return }
        let revision = editorProject
        pausePlayback()
        advancedProcessing = request.action.titleKey.localized; advancedProgress = 0
        let background = FrameContinuedWork(title: advancedProcessing ?? AppString.processing.localized, gpu: true,
            progress: { advancedProgress }, cancel: { advancedTask?.cancel() })
        advancedBackgroundWork = background
        advancedTask = Task { @MainActor in
            defer { background.finish(); advancedBackgroundWork = nil }
            var outputs: [URL] = []
            var keep = false
            defer {
                if !keep { for output in outputs { try? FileManager.default.removeItem(at: output) } }
                advancedProcessing = nil; advancedProgress = nil; advancedTask = nil
            }
            do {
                var next = revision.project
                let processor = AdvancedMediaProcessor.shared
                @MainActor func destination() -> (String, URL) {
                    let file = "edited_\(UUID().uuidString).mp4"
                    let output = library.projectFile(file, projectID: next.id)
                    outputs.append(output)
                    return (file, output)
                }
                var selection = scope.members[0].id
                switch choice {
                case .freeze(let seconds):
                    guard let segment = scope.segment(at: request.localTime) else { throw AdvancedMediaError.invalidDuration }
                    let original = segment.clip
                    let local = min(original.duration,max(0,request.localTime-segment.offset))
                    let (file, output) = destination()
                    let length = try await processor.freeze(url: library.mediaURL(for: original,projectID: next.id),clip: original,at: local,duration: seconds,output: output)
                    let frozen = DerivedClipEdit.freeze(original,file:file,seconds:local,duration:length)
                    guard next.insertFreeze(original:original,frozen:frozen,at:local) else { throw AdvancedMediaError.invalidDuration }
                    selection = frozen.id
                case .curve(let curve):
                    var replacements: [EditClip] = []
                    for (index, segment) in scope.segments.enumerated() {
                        try Task.checkCancellation()
                        let original = segment.clip
                        let (file, output) = destination()
                        let segments = scope.curveSegments(curve, for: segment)
                        let length = try await processor.speedCurve(url: library.mediaURL(for:original,projectID:next.id),clip:original,curve:curve,output:output,mappedSegments:segments)
                        let expected = segments.reduce(0.0) { $0 + $1.length }
                        var clip = DerivedClipEdit.retimed(original,file:file,duration:length,type:.curve,timeMap:{
                            SpeedCurve.outputTime($0,segments:segments)*length/max(0.001,expected)
                        })
                        clip.compoundPlaybackRate = nil
                        replacements.append(clip)
                        advancedProgress = Double(index+1)/Double(scope.members.count)
                    }
                    guard next.replaceCompound(scope,with:replacements) else { throw AdvancedMediaError.invalidDuration }
                case .reverse(let settings):
                    guard !request.reverseTooLong else { throw AdvancedMediaError.invalidDuration }
                    var replacements: [EditClip] = []
                    for (index, original) in scope.members.reversed().enumerated() {
                        try Task.checkCancellation()
                        let (file, output) = destination()
                        let length = try await processor.reverse(url:library.mediaURL(for:original,projectID:next.id),clip:original,settings:settings,output:output) {
                            advancedProgress = (Double(index)+$0)/Double(scope.members.count)
                        }
                        var clip = DerivedClipEdit.retimed(original,file:file,duration:original.duration,type:.reverse,timeMap:{
                            (original.end-$0)/min(10,max(0.1, original.speed))
                        },silent:true)
                        clip.sourceDuration = length; clip.compoundPlaybackRate = nil
                        // Move each original outgoing transition to its reversed adjacent boundary.
                        let boundary = index+1 < scope.members.count ? scope.members[scope.members.count-index-2] : scope.members.last!
                        clip.transitionOut = boundary.transitionOut
                        clip.transitionTarget = boundary.transitionOut == nil ? nil : (index+1 < scope.members.count ? boundary.id : boundary.transitionTarget)
                        clip.transitionDuration = boundary.transitionDuration
                        clip.transitionBefore = index+1 < scope.members.count ? boundary.transitionAfter : boundary.transitionBefore
                        clip.transitionAfter = index+1 < scope.members.count ? boundary.transitionBefore : boundary.transitionAfter
                        replacements.append(clip)
                    }
                    guard next.replaceCompound(scope,with:replacements) else { throw AdvancedMediaError.invalidDuration }
                    selection = replacements[0].id
                }
                try Task.checkCancellation()
                guard editorProject == revision else { throw AudioPitchError.changed }
                guard commitEditorChange(next) else { return }
                keep = true
                background.succeed()
                returnToMainClipMenu(clipID:selection,menu:advancedTimeReturnMenu)
                playhead = min(project.duration,max(0,playhead)); checkpointEditorCursor(force:true); refreshPreview()
            } catch is CancellationError {} catch {
                if !Task.isCancelled { advancedError = error.localizedDescription }
            }
        }
    }

    func startAdvancedTimeEdit(_ request: AdvancedTimeRequest, choice: AdvancedTimeChoice) {
        if let scope = request.compound {
            startCompoundTimeEdit(scope, request: request, choice: choice)
            return
        }
        let original = request.clip
        guard !audioBusy, project.clips.contains(original) else { return }
        if case .curve(let curve) = choice,
           curve.rates.allSatisfy({ abs($0-min(10, max(0.1, original.speed))) < 0.000001 }) {
            returnToMainClipMenu(clipID: original.id, menu: advancedTimeReturnMenu); return
        }
        pausePlayback()
        advancedProcessing = request.action.titleKey.localized
        advancedProgress = nil
        let file = "edited_\(UUID().uuidString).mp4"
        let url = library.mediaURL(for:original,projectID:project.id)
        let output = library.projectFile(file,projectID:project.id)
        let background = FrameContinuedWork(title: advancedProcessing ?? AppString.processing.localized, gpu: true,
            progress: { advancedProgress }, cancel: { advancedTask?.cancel() })
        advancedBackgroundWork = background
        advancedTask = Task { @MainActor in
            defer { background.finish(); advancedBackgroundWork = nil }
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
                            let sourceTime = original.start + local * min(10, max(0.1, original.speed))
                            return SpeedCurve.outputTime(sourceTime, segments: segments) * length / max(0.001, expected)
                        }
                    selected = clip.id
                case .reverse(let settings):
                    let length = try await processor.reverse(url:url,clip:original,settings:settings,output:output) { value in
                        advancedProgress = value
                    }
                    var clip = DerivedClipEdit.retimed(original,file:file,duration:original.duration,type:.reverse,timeMap:{
                        (original.end-$0)/min(10,max(0.1, original.speed))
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
                guard commitEditorChange(next) else { return }
                keep = true
                returnToMainClipMenu(clipID: selected, menu: advancedTimeReturnMenu)
                playhead = mappedCursor ?? min(project.duration, max(0, playhead))
                checkpointEditorCursor(force: true)
                background.succeed(); refreshPreview()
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
            if let status = advancedFaceProgress {
                let phase: AppString = {
                    switch status.phase {
                    case .resuming: return .p1MosaicResume
                    case .analyzing: return .p1MosaicAnalyzing
                    case .retrying: return .p1MosaicRetrying
                    case .finishing: return .p1MosaicFinishing
                    }
                }()
                Text(phase.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
                if let remaining = status.remaining {
                    Text(AppString.p1MosaicTiming.format(status.elapsed.timeLabel, remaining.timeLabel))
                        .font(.footnote).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
                } else {
                    Text(AppString.p1MosaicElapsed.format(status.elapsed.timeLabel))
                        .font(.footnote).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
                }
                Text(AppString.p1MosaicResumeHint.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                    .multilineTextAlignment(.center)
            } else {
                Text(AppString.preparingEditDataWhilePreservingOriginals.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
            Button(AppString.cancel.localized) { advancedTask?.cancel() }.buttonStyle(.bordered)
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity).background(AppTheme.background)
    }

    func beginAdvancedVisual(_ tab: AdvancedVisualTab, layer: VideoLayer? = nil) {
        guard advancedVisualDraft == nil, !audioBusy, layer?.locked != true, layer?.hidden != true,
              let clip = layer?.clip ?? selectedCompoundScope?.members.first ?? selectedClip else { return }
        let scope = layer == nil ? selectedCompoundScope : nil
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
        advancedVisualDraft = AdvancedVisualDraft(clip:clip,layer:layer,layerBasePosition:base,compoundScope:scope,compoundTab:tab)
        if let layer {
            selectedTrack = .pip(layer.id); pipSelection = layer.id; overlaySelection = nil; activeTool = .videoLayer
            if playhead < layer.start || playhead >= layer.start+layer.clip.duration { playhead = min(project.duration,layer.start+0.03) }
        } else {
            let duration = scope?.duration ?? clip.duration
            if playhead < clipStart(clip) || playhead >= clipStart(clip)+duration { playhead = clipStart(clip)+min(0.03,duration/2) }
        }
        refreshPreview()
        if tab == .speed { offerTutorialTip(.video) }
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
                                      tutorialSpeedTarget: !resetOnly && tutorialHighlightsSpeedValue,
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

    func updateAdvancedVisualDraft(_ requested: AdvancedVisualDraft, replayAnimation: Bool = false) {
        guard let previous = advancedVisualDraft else { return }
        var updated = requested
        if updated.compoundScope != nil, [.mask,.chroma,.cutout].contains(advancedVisualTab) {
            updated.compoundTouched = true
        }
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
        if advancedVisualTab == .volume, draft.originalLayer != nil {
            HStack(spacing: 8) {
                Text(draft.allLayerVolumes ? AppString.applyToAllVideoLayers.localized : AppString.currentClip.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                AllClipsScopeButton(isOn: draft.allLayerVolumes, title: AppString.applyToAllVideoLayers.rawValue) {
                    guard var updated = advancedVisualDraft else { return }
                    updated.allLayerVolumes.toggle(); updateAdvancedVisualDraft(updated)
                }
            }.editorApplyScopeRow()
        } else if draft.compoundScope == nil && compoundInternalGroup == nil && draft.originalLayer == nil && [.mask, .chroma, .cutout, .animation].contains(advancedVisualTab) {
            HStack(spacing: 8) {
                Text(verbatim: draft.allClips ? AppString.allClips.localized : AppString.currentClip.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                AllClipsScopeButton(isOn: draft.allClips) {
                    guard var updated = advancedVisualDraft else { return }
                    updated.allClips.toggle(); updateAdvancedVisualDraft(updated)
                }.disabled(project.clips.count <= 1)
            }.editorApplyScopeRow()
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
                guard commitEditorChange(updated) else { return }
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
        mainClipSpeedDraft = nil; discardCompoundAdjustment()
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
            mainClipSpeedDraft = nil; discardCompoundAdjustment()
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
        mainClipSpeedDraft = nil; discardCompoundAdjustment()
        if mainClipTool == .speed { mainClipTool = .actions }
    }

    func beginMainClipSpeed(_ clip: EditClip) {
        pausePlayback()
        mainClipSpeedDraft = MainClipSpeedDraft(clip: clip)
        mainClipTool = .speed
        offerTutorialTip(.video)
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
            guard commitEditorChange(updated) else { return }
            playhead = mapped
            checkpointEditorCursor(force: true)
            refreshPreview()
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
        if updated != project.clips {
            var next = project; next.clips = updated
            guard commitEditorChange(next) else { return }
        }
        mainClipRotationDraft = nil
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
        guard !audioBusy, clip.duration > 0, selectedVideoTargets.contains(clip) else { return }
        pausePlayback()
        mainClipSpeedDraft = nil; discardCompoundAdjustment()
        let elapsed = playhead - clipStart(clip)
        let sourceTime = elapsed >= 0 && elapsed < clip.duration
            ? clip.start + elapsed * min(10, max(0.1, clip.speed)) : clip.start
        cropEditingTime = clip.physicalSampleTime(min(max(clip.start, clip.end - 1.0/30), max(clip.start, sourceTime)))
        cropEditingLayer = nil
        cropEditingClip = clip
    }

    func beginPIPCrop(_ layer: VideoLayer) {
        guard !audioBusy, !importing, layer.locked != true, layer.hidden != true, layer.clip.duration > 0 else { return }
        pausePlayback()
        let elapsed = max(0, min(layer.clip.duration, playhead - layer.start))
        let source = layer.clip.start + elapsed * min(10, max(0.1, layer.clip.speed))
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
        guard let updated, updated != original || (allClips && selectedCompoundScope != nil) else { return }
        guard let index = project.clips.firstIndex(where: { $0.id == original.id }),
              project.clips[index] == original else {
            importError = AppString.videoChangedDuringEditingReopenCropEditing.rawValue
            return
        }
        if let scope = selectedCompoundScope {
            let changed = ClipCropScope.applying(original: original, edited: updated, allClips: true, to: scope.members)
            var next = project
            _ = next.editCompound(scope) { clip in
                if let replacement = changed.first(where: { $0.id == clip.id }) { clip = replacement }
                // An explicit reset applies the reference crop even if it already was the default.
                if allClips { clip.crop = updated.crop }
            }
            if next.clips != project.clips, commitEditorChange(next) { refreshPreview() }
            return
        }
        let clips = ClipCropScope.applying(original: original, edited: updated, allClips: allClips && compoundInternalGroup == nil, to: project.clips)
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

    @inline(never)
    func generalToolPanel() -> AnyView {
        if hasContextualInspectorActions { return layerInspectorToolContent() }
        return toolNavigation()
    }

    @inline(never)
    private func layerInspectorToolContent() -> AnyView {
        let actions = layerInspectorActionsContent()
        return AnyView(EditorSingleRowActions(back: { leaveContextualTools() }, memory: browseMemory, scope: "track.layer") {
            actions
        })
    }

    @inline(never)
    private func layerInspectorActionsContent() -> AnyView { AnyView(inspectorActions) }

    var inspectorActions: some View {
        HStack(spacing: EditorToolbarMetrics.spacing) {
            if activeTool == .videoLayer {
                ForEach(toolOrder.items(.videoLayer)) { item in
                    switch item.command {
                    case .extra(.addPip):
                        mainClipAction(.addPip, icon: item.icon) {
                            openVideoLayerPicker()
                        }.disabled(importing || project.duration-playhead <= 0.02)
                            .tutorialHighlight(tutorialHighlights(item.command))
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

    @inline(never)
    func toolNavigation() -> AnyView {
        let rows = globalToolRows()
        // ForEach/버튼별 빌더가 거대한 EditorView 값을 직접 캡처하지 않도록
        // 작은 행 모델과 단일 라우팅 콜백만 실제 툴바에 전달합니다.
        return AnyView(EditorGlobalToolNavigation(rows: rows, memory: browseMemory,
            rememberToolScroll: rememberToolScroll, action: { performGlobalTool($0) }))
    }

    @inline(never)
    private func globalToolRows() -> [EditorGlobalToolRow] {
        var rows: [EditorGlobalToolRow] = []
        let clip = selectedClip
        let canvas = project.canvas
        for item in toolOrder.items(.global) {
            if case .primary(let title) = item.command {
                rows.append(EditorGlobalToolRow(item: item,
                    applied: EditorVideoMenuCatalog.isApplied(title, clip: clip, canvas: canvas),
                    highlighted: tutorialHighlights(item.command), enabled: [.capture,.drawing].contains(title) ? frameArtworkAvailable : true))
            } else if item.command == .extra(.selectedVideoDelete), selectedTrack == nil, let clip {
                rows.append(EditorGlobalToolRow(item: item, applied: false, highlighted: false,
                    enabled: canUseSharedVideoTool(.delete, clip: clip, layer: nil)))
            }
        }
        return rows
    }

    @inline(never)
    private func performGlobalTool(_ command: EditorToolbarCommand) {
        switch command {
        case .primary(let title):
            if activeTool == .audio && title != activeTool { finishRecording() }
            chooseTool(title)
        case .extra(.selectedVideoDelete):
            guard selectedTrack == nil, let clip = prepareMainClipToolTarget(),
                  canUseSharedVideoTool(.delete, clip: clip, layer: nil) else { return }
            if let group = selectedCompoundGroup { deleteCompound(group) } else { removeClip(clip) }
        default: break
        }
    }

    #if targetEnvironment(macCatalyst)
    @inline(never)
    func macToolSidebar() -> AnyView {
        let rows = globalToolRows()
        let clips = project.clips
        let internalGroup = compoundInternalGroup
        let selectedGroup = selectedCompoundGroup
        let selection = selectedClipID
        let mainSelected = selectedTrack == nil
        var groupDurations: [UUID: Double] = [:]
        if internalGroup == nil {
            for clip in clips {
                if let group = clip.compoundGroupID { groupDurations[group, default: 0] += clip.duration }
            }
        }
        var seen = Set<UUID>()
        let media = clips.enumerated().compactMap { index, clip -> MacEditorMediaRow? in
            if let group = internalGroup, clip.compoundGroupID != group { return nil }
            if let group = clip.compoundGroupID, internalGroup == nil, !seen.insert(group).inserted { return nil }
            let duration = clip.compoundGroupID.flatMap { group in
                internalGroup == nil ? groupDurations[group] : nil
            } ?? clip.duration
            return MacEditorMediaRow(id: clip.id,
                title: AppString.clipValueValue_352193.format(String(index + 1), duration.timeLabel),
                icon: clip.isStillImage ? "photo" : "film",
                selected: mainSelected && (selection == clip.id || selectedGroup != nil && selectedGroup == clip.compoundGroupID))
        }
        return AnyView(MacEditorToolSidebar(rows: rows, media: media, enabled: macCanEditTimeline && !compoundSelecting,
            add: { openMainMediaPickerAtPlayhead() }, select: { id in
                guard let clip = project.clips.first(where: { $0.id == id }) else { return }
                selectMainTimelineClip(clip)
                seek(to: clipStart(clip), followCursorSelection: false)
            }, action: { performGlobalTool($0) },
            contextAction: { id, operation in macPerformMediaRow(id, operation: operation) },
            acceptDrop: { urls in macImportDroppedMedia(urls) }))
    }

    @inline(never)
    func macToolInspector(height: CGFloat) -> AnyView {
        if case let .main(clip, tool) = standardToolRoute, tool == .actions, activeCompoundGroup == nil {
            let actions = AnyView(sharedVideoActionGrid(clip, layer: nil, vertical: true))
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                mainClipPanelHeader(clip, tool: tool)
                ScrollView(.vertical) { actions.frame(maxWidth: .infinity, alignment: .leading).padding(8) }
            }.frame(height: height, alignment: .top).background(AppTheme.background)
                .accessibilityIdentifier("editor.mac.inspector"))
        }
        if case .navigation = standardToolRoute, !hasContextualInspectorActions, !compoundSelecting {
            return AnyView(VStack(alignment: .leading, spacing: 10) {
                Text(AppString.editVideo.localized).font(.headline)
                if let description = selectedItemDescription { Text(verbatim: description).foregroundStyle(AppTheme.secondaryText) }
                if selectedClip != nil {
                    Button(AppString.editVideo.localized) { chooseTool(.trim) }.buttonStyle(.bordered)
                        .disabled(!macCanEditTimeline)
                }
                Spacer(minLength: 0)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: height, alignment: .top).background(AppTheme.background)
                .accessibilityIdentifier("editor.mac.inspector"))
        }
        return AnyView(standardToolPanel(height: height).accessibilityIdentifier("editor.mac.inspector"))
    }
    #endif

    // MARK: - 타임라인 키프레임 편집
}

struct CompoundReturnViewport {
    let time: Double
    let zoom: CGFloat
    let fit: Bool
    let offset: Double
    let pinned: Bool
}

// P1 tools live outside the effect catalogue. All edits use the existing
// project, undo history, cancellation, and preview rebuild lifecycle.
extension EditorView {
    var selectedCompoundGroup: UUID? {
        guard !compoundSelecting, selectedTrack == nil, let group = selectedClip?.compoundGroupID,
              compoundInternalGroup != group else { return nil }
        return group
    }

    var selectedCompoundScope: CompoundEditScope? {
        selectedCompoundGroup.flatMap { project.compoundEditScope($0) }
    }

    var selectedVideoTargets: [EditClip] {
        selectedCompoundScope?.members ?? selectedClip.map { [$0] } ?? []
    }

    var selectedVideoTargetsAllowAnalysis: Bool {
        !selectedVideoTargets.isEmpty && selectedVideoTargets.allSatisfy { !$0.isStillImage && $0.duration >= 0.04 }
    }

    func editSelectedVideoTargets(_ change: (inout EditClip) -> Void) {
        guard !audioBusy, !importing, advancedTask == nil else { return }
        var next = project
        if let scope = selectedCompoundScope {
            guard next.editCompound(scope, change: change) else { return }
        } else if let clip = selectedClip, let index = next.clips.firstIndex(of: clip) {
            change(&next.clips[index])
        } else { return }
        guard next.clips != project.clips, commitEditorChange(next) else { return }
        refreshPreview()
    }

    var activeCompoundGroup: UUID? {
        guard activeTool == .trim, mainClipTool != nil, !canvasMode, colorDraft == nil,
              motionDraft == nil, advancedVisualDraft == nil else { return nil }
        return selectedCompoundGroup
    }

    var compoundWorkspaceRange: ClosedRange<Double>? {
        guard let group = compoundInternalGroup, let first = project.compoundMembers(for: group).first else { return nil }
        let start = clipStart(first)
        return start...(start + project.compoundMembers(for: group).reduce(0) { $0 + $1.duration })
    }

    var timelineScopeStart: Double { compoundWorkspaceRange?.lowerBound ?? 0 }
    var timelineScopeDuration: Double {
        compoundWorkspaceRange.map { $0.upperBound - $0.lowerBound } ?? editorDuration
    }

    func beginCompoundWorkspace(_ group: UUID, memberID: UUID? = nil) {
        let members = project.compoundMembers(for: group)
        guard let first = members.first else { return }
        let target = members.first(where: { $0.id == memberID }) ?? first
        pausePlayback()
        compoundReturnViewport = CompoundReturnViewport(time: playhead, zoom: timelineZoom,
            fit: timelineFitActive, offset: timelineViewportOffset, pinned: timelineOverviewPinned)
        compoundInternalGroup = group
        selectedTrack = nil; activeTool = .trim; audioTimelineTool = nil
        selectedClipID = target.id; mainClipTool = .actions
        let start = clipStart(target)
        if playhead < start || playhead >= start + target.duration || memberID == nil { playhead = start }
        timelineViewportOffset = 0; timelineOverviewPinned = true
        timelineFitActive = true
        timelineZoom = TimelineZoomLayout.fit(duration: timelineScopeDuration, width: timelineViewportFrame.width)
        lastScale = timelineZoom
        refreshPreview()
    }

    func reconcileCompoundWorkspace() {
        guard let group = compoundInternalGroup else { return }
        let members = project.compoundMembers(for: group)
        guard let first = members.first else { leaveCompoundWorkspace(); return }
        if !members.contains(where: { $0.id == selectedClipID }) { selectedClipID = first.id }
        if let range = compoundWorkspaceRange { playhead = min(range.upperBound, max(range.lowerBound, playhead)) }
        mainClipTool = .actions
    }

    func leaveCompoundWorkspace() {
        guard let group = compoundInternalGroup else { return }
        pausePlayback()
        compoundInternalGroup = nil
        selectedTrack = nil; activeTool = .trim; audioTimelineTool = nil
        if let saved = compoundReturnViewport {
            playhead = min(editorDuration, max(0, saved.time))
            timelineZoom = saved.zoom; lastScale = saved.zoom; timelineFitActive = saved.fit
            timelineViewportOffset = saved.offset; timelineOverviewPinned = saved.pinned
        }
        compoundReturnViewport = nil
        selectedClipID = project.compoundMembers(for: group).first?.id ?? project.clips.first?.id
        mainClipTool = .actions; timelineZoomDirty = false
        refreshPreview()
    }

    func beginCompoundSelection() {
        guard compoundInternalGroup == nil, !audioBusy, !importing, let clip = selectedClip else { return }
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
        let range=project.compoundSelectionRange(compoundSelection)
        let issue=project.multicamSelectionIssue(compoundSelection)
        let duration=project.clips.reduce(0.0) { $0 + (compoundSelection.contains($1.id) ? $1.duration:0) }
        return CompoundSelectionBar(count:compoundSelection.count,duration:duration,
            canMerge:range != nil,canMulticam:issue==nil,multicamIssue:issue,
            highlightMerge:range != nil && tutorialActionTarget(AppString.p1Merge.rawValue),
            highlightMulticam:issue==nil && tutorialStep == .multicam,
            cancel:cancelCompoundSelection,clear:{compoundSelection.removeAll()},
            merge:{
                var next=project
                guard let group=next.groupMainClips(compoundSelection),
                      let first=next.compoundMembers(for:group).first,
                      commitEditorChange(next) else{return}
                selectedClipID=first.id;mainClipTool = .actions
                cancelCompoundSelection();refreshPreview()
            },multicam:beginMulticamCreation)
    }

    func compoundGroupPanel(_ group: UUID) -> some View {
        let members = project.compoundMembers(for: group)
        return EditorSingleRowActions(back: { returnToGeneralToolsKeepingSelection() }, memory: browseMemory,
            scope: EditorBrowseMemory.trackToolScope("main", id: group)) {
            HStack(spacing: EditorToolbarMetrics.spacing) {
                ForEach(toolOrder.items(.mainVideo)) { item in
                    switch item.command {
                    case .extra(.editCompoundMembers):
                        mainClipAction(.p1EditMembers, icon: item.icon) {
                            guard prepareMainClipToolTarget() != nil, selectedCompoundGroup == group else { return }
                            beginCompoundWorkspace(group)
                        }
                    case .extra(.multiSelect):
                        mainClipAction(.p1MultiSelect, icon: item.icon) { if prepareMainClipToolTarget() != nil { beginCompoundSelection() } }
                    case .extra(.compoundDelete):
                        mainClipAction(.delete, icon: item.icon, destructive: true) {
                            if let clip = members.first { performSharedVideoTool(.delete, clip: clip, layer: nil) }
                        }
                            .disabled(project.clips.count <= members.count || members.contains {
                                $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true
                            })
                    case .video(let tool):
                        switch tool {
                        case .split:
                            mainClipAction(tool.displayKey, icon: tool.icon) { if let clip = members.first { performSharedVideoTool(tool, clip: clip, layer: nil) } }
                                .disabled(!canSplitCompound(group))
                        case .speed:
                            mainClipAction(tool.displayKey, icon: tool.icon, applied: (members.first?.groupRate ?? 1) != 1) {
                                if let clip = members.first { performSharedVideoTool(tool, clip: clip, layer: nil) }
                            }.disabled(!project.canAdjustCompound(group) || project.compoundRateRange(group).map { $0.lowerBound == $0.upperBound } != false)
                        case .volume:
                            mainClipAction(tool.displayKey, icon: tool.icon, applied: (members.first?.groupGain ?? 1) != 1) {
                                if let clip = members.first { performSharedVideoTool(tool, clip: clip, layer: nil) }
                            }.disabled(!project.canAdjustCompound(group) || !members.contains { $0.originalAudioDetached != true && videoHasOriginalAudio($0) })
                        case .rotation, .scale, .position, .opacity:
                            let channel: VisualMotionChannel = tool == .rotation ? .rotation : tool == .scale ? .scale : tool == .position ? .position : .opacity
                            let style = members.first?.compoundAppearance ?? CompoundAppearance()
                            let hasKeys = style.motion[channel]?.isEmpty == false ||
                                (channel == .position && style.motion.hasIndependentPosition)
                            let applied = hasKeys || channel.point(style.baseMotion ?? VisualMotionValue()) != channel.point(VisualMotionValue())
                            mainClipAction(tool.displayKey, icon: tool.icon, applied: applied) {
                                if let clip = members.first { performSharedVideoTool(tool, clip: clip, layer: nil) }
                            }
                        case .crop:
                            mainClipAction(tool.displayKey, icon: item.icon, applied: members.contains { $0.crop != nil }) {
                                if let clip = members.first { performSharedVideoTool(tool, clip: clip, layer: nil) }
                            }
                        case .mask, .animation:
                            mainClipAction(tool.displayKey, icon: item.icon) { if let clip = members.first { performSharedVideoTool(tool, clip: clip, layer: nil) } }
                        case .duplicate:
                            mainClipAction(.duplicate, icon: item.icon) { if let clip = members.first { performSharedVideoTool(tool, clip: clip, layer: nil) } }
                        case .delete:
                            mainClipAction(.delete, icon: item.icon, destructive: true) {
                            if let clip = members.first { performSharedVideoTool(.delete, clip: clip, layer: nil) }
                        }
                                .disabled(project.clips.count <= members.count || members.contains {
                                    $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true
                                })
                        case .more:
                            mainClipAction(tool.displayKey, icon: item.icon) { if let clip = members.first { performSharedVideoTool(tool, clip: clip, layer: nil) } }
                        default: EmptyView()
                        }
                    default: EmptyView()
                    }
                }
            }
        }.frame(height: EditorToolbarMetrics.rowHeight)
            .disabled(audioBusy || importing).accessibilityIdentifier("editor.compound.actions")
    }

    // 일반/병합 행이 경계에서 바뀌어도 현재 선택의 의미로 동일한 명령을 실행합니다.
    func performCurrentCompoundVideoTool(_ tool: SharedVideoTool, group: UUID) {
        let members = project.compoundMembers(for: group)
        guard let first = members.first, selectedCompoundGroup == group,
              !audioBusy, !importing else { return }
        switch tool {
        case .split: splitCompound(group)
        case .speed: beginCompoundAdjustment(group, speed: true)
        case .volume:
            guard members.contains(where: { $0.originalAudioDetached != true && videoHasOriginalAudio($0) }) else { return }
            beginCompoundAdjustment(group, speed: false)
        case .rotation, .scale, .position, .opacity:
            let channel: VisualMotionChannel = tool == .rotation ? .rotation : tool == .scale ? .scale : tool == .position ? .position : .opacity
            beginMotionEditor(target: .main(first.id))
            if motionDraft?.compoundGroup == group { compoundStaticChannel = channel }
        case .crop:
            if let scope = project.compoundEditScope(group),
               let reference = scope.segment(at: min(scope.duration, max(0, playhead - clipStart(first))))?.clip {
                beginMainClipCrop(reference)
            }
        case .mask, .animation: beginAdvancedVisual(tool == .mask ? .mask : .animation)
        case .duplicate: duplicateCompound(group)
        case .delete:
            guard canUseSharedVideoTool(.delete, clip: first, layer: nil) else { return }
            deleteCompound(group)
        case .more: mainClipTool = .more
        }
    }

    func canSplitCompound(_ group: UUID) -> Bool {
        guard let first = project.compoundMembers(for: group).first, project.canAdjustCompound(group) else { return false }
        let time = playhead - clipStart(first)
        let members = project.compoundMembers(for: group)
        let total = members.reduce(0.0) { $0+$1.duration }
        guard time >= 0.1, total-time >= 0.1 else { return false }
        var cursor = 0.0
        for member in members {
            let local = time-cursor
            if local > 0.000001 && local < member.duration-0.000001 {
                return local >= 0.04 && member.duration-local >= 0.04
            }
            cursor += member.duration
        }
        return true
    }

    func splitCompound(_ group: UUID) {
        guard canSplitCompound(group), let first = project.compoundMembers(for: group).first else { return }
        var next = project
        guard let right = next.splitCompoundGroup(group, at: playhead-clipStart(first)) else { return }
        pausePlayback(); pushUndo(); project = next
        selectedClipID = right; mainClipTool = .actions
        persist(); refreshPreview()
    }

    func beginCompoundAdjustment(_ group: UUID, speed: Bool) {
        let members = project.compoundMembers(for: group)
        guard let first = members.first, project.canAdjustCompound(group) else { return }
        let range: ClosedRange<Double>? = speed ? project.compoundRateRange(group) : (0...1)
        guard let range, range.lowerBound < range.upperBound else { return }
        pausePlayback()
        compoundAdjustment = CompoundAdjustmentDraft(group: group, isSpeed: speed, original: members,
            range: range, value: speed ? first.groupRate : first.groupGain)
        mainClipTool = .speed
        if speed { offerTutorialTip(.video) }
    }

    func updateCompoundAdjustment(_ value: Double) {
        guard var draft = compoundAdjustment, value.isFinite else { return }
        draft.value = min(draft.range.upperBound, max(draft.range.lowerBound, value))
        let changed = compoundAdjustment?.value != draft.value
        compoundAdjustment = draft
        if changed && !draft.isSpeed { refreshPreview() }
    }

    func discardCompoundAdjustment() {
        guard let draft = compoundAdjustment else { return }
        compoundAdjustment = nil
        if !draft.isSpeed { refreshPreview() }
    }

    func finishCompoundAdjustment(save: Bool) {
        guard let draft = compoundAdjustment else { return }
        guard save else { discardCompoundAdjustment(); mainClipTool = .actions; return }
        guard !audioBusy, project.compoundMembers(for: draft.group) == draft.original,
              let first = draft.original.first else { return }
        var next = project
        let changed = draft.isSpeed ? next.setCompoundRate(draft.group, rate: draft.value) : next.setCompoundGain(draft.group, gain: draft.value)
        guard changed else { discardCompoundAdjustment(); mainClipTool = .actions; return }
        let start = clipStart(first)
        let old = draft.original.reduce(0.0) { $0+$1.duration }
        let new = next.compoundMembers(for: draft.group).reduce(0.0) { $0+$1.duration }
        pausePlayback()
        guard commitEditorChange(next) else { return }
        compoundAdjustment = nil; mainClipTool = .actions
        if draft.isSpeed {
            playhead = VideoSpeedCursorMapping.time(playhead, start: start, oldDuration: old,
                newDuration: new, projectDuration: next.duration, ripple: true)
        }
        checkpointEditorCursor(force: true); refreshPreview()
    }

    func compoundAdjustmentPanel(_ draft: CompoundAdjustmentDraft) -> some View {
        VStack(spacing: 0) {
            inlineDraftHeader(title: (draft.isSpeed ? AppString.speed : AppString.volume).rawValue,
                cancel: { finishCompoundAdjustment(save: false) },
                confirm: { finishCompoundAdjustment(save: true) })
            EditorResetRow { updateCompoundAdjustment(1) }
            ScrollView {
                VStack(spacing: EditorInlinePanelMetrics.controlSpacing) {
                    if draft.isSpeed {
                        EditorRateControls(rate: draft.value, range: draft.range,
                            presets: [0.1, 0.25, 0.5, 1, 2, 3, 5, 10].filter { draft.range.contains($0) },
                            nonlinear: draft.range == (0.1...10), tutorialRateTarget: tutorialHighlightsSpeedValue,
                            change: updateCompoundAdjustment)
                        let old = draft.original.reduce(0.0) { $0+$1.duration }
                        Text(AppString.valueSValueS.format(old, old*(draft.original.first?.groupRate ?? 1)/draft.value))
                            .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                    } else {
                        EditorLayerValueSlider(title: AppString.volume.rawValue, value: draft.value, range: 0...1,
                            step: 0.01, format: "%.0f%%", multiplier: 100, resetValue: 1, change: updateCompoundAdjustment)
                    }
                }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
                    .padding(.top, EditorInlinePanelMetrics.contentTop)
                    .padding(.bottom, EditorInlinePanelMetrics.buttonSpacing)
            }.tutorialTargetViewport().scrollIndicators(.visible)
        }.disabled(audioBusy).accessibilityIdentifier(draft.isSpeed ? "editor.compound.speed" : "editor.compound.volume")
    }

    func compoundGroupMore(_ group: UUID) -> some View {
        let members = project.compoundMembers(for: group)
        return VStack(spacing: EditorInlinePanelMetrics.groupSpacing) {
            sharedVideoMenuHeader(title: AppString.p1Compound.rawValue,
                detail: members.reduce(0.0) { $0 + $1.duration }.timeLabel, more: true) { mainClipTool = .actions }
            mainClipMoreControls(prepare: {})
            EditorActionSection(title: AppString.p1Compound.rawValue) {
                mainClipAction(.p1Ungroup, icon: "link.badge.minus") {
                    guard prepareMainClipToolTarget() != nil, selectedCompoundGroup == group else { return }
                    if members.first?.compoundAppearance?.isEmpty == false { confirmStyledUngroup = true }
                    else { ungroupCompound(group) }
                }
            }
        }.padding(.horizontal, 10).disabled(audioBusy || importing)
            .confirmationDialog(AppString.p1UngroupStyleWarning.localized, isPresented: $confirmStyledUngroup, titleVisibility: .visible) {
                Button(AppString.p1Ungroup.localized, role: .destructive) { ungroupCompound(group) }
                Button(AppString.cancel.localized, role: .cancel) {}
            }
    }

    func ungroupCompound(_ group: UUID) {
        let existed = project.clips.contains { $0.compoundGroupID == group }
        pushUndo(); project.ungroupMainClips(group)
        compoundInternalGroup = nil
        let saved = persist()
        advanceTutorialGesture(.ungroup, changed: saved && existed && !project.clips.contains { $0.compoundGroupID == group })
        refreshPreview()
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
        let oldClips = project.clips, oldOverlays = project.overlays
        let boundary = clipStart(last) + last.duration
        project.shiftLayers(startingAt: boundary, by: copies.reduce(0) { $0 + $1.duration })
        project.clips[index].transitionOut = nil; project.clips[index].transitionTarget = nil
        project.clips[index].transitionDuration = nil; project.clips[index].transitionBefore = nil; project.clips[index].transitionAfter = nil
        project.clips.insert(contentsOf: copies, at: index + 1)
        project.followDrawingFrames(from: oldClips, oldOverlays: oldOverlays)
        selectedClipID = copies.first?.id; playhead = boundary
        persist(); refreshPreview()
    }

    func deleteCompound(_ group: UUID) {
        let members = project.compoundMembers(for: group)
        guard !members.isEmpty, project.clips.count > members.count,
              let first = members.first, let index = project.clips.firstIndex(where: { $0.id == first.id }),
              !members.contains(where: { $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true }) else { return }
        pausePlayback(); pushUndo()
        let oldClips = project.clips, oldOverlays = project.overlays
        let start = clipStart(first)
        project.shiftLayers(afterRemoving: start..<(start + members.reduce(0) { $0 + $1.duration }),
                            audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts)
        project.clips.removeAll { $0.compoundGroupID == group }
        project.followDrawingFrames(from: oldClips, oldOverlays: oldOverlays)
        let selected = project.clips[min(index, project.clips.count - 1)]
        selectedClipID = selected.id; playhead = clipStart(selected); compoundInternalGroup = nil
        persist(); refreshPreview()
    }

    func p1MosaicAction(prepare: @escaping () -> Void) -> some View {
        mainClipAction(.p1AutoMosaic, icon: "person.crop.rectangle", applied: selectedVideoTargets.contains { $0.subjectMosaic != nil }) {
            prepare(); beginMosaicWorkspace()
        }.disabled(!selectedVideoTargetsAllowAnalysis).accessibilityIdentifier("editor.video.autoMosaic")
    }

    func beginMosaicWorkspace() {
        guard !audioBusy,!importing,advancedTask==nil,selectedTrack==nil,
              selectedVideoTargetsAllowAnalysis, let clip=selectedClip else{return}
        pausePlayback()
        if let scope=selectedCompoundScope {
            let urls=Dictionary(uniqueKeysWithValues:scope.members.map{($0.id,library.mediaURL(for:$0,projectID:project.id))})
            let time=min(scope.duration-0.002,max(0,playhead-clipStart(scope.members[0])))
            mosaicWorkspace=MosaicWorkspaceDraft(revision:editorProject,clip:scope.displayClip,
                url:urls[scope.members[0].id]!,time:time,compound:scope,sourceURLs:urls)
        }else{
            let time=min(clip.end-0.002,max(clip.start,clip.start+(playhead-clipStart(clip))*clip.speed))
            mosaicWorkspace=MosaicWorkspaceDraft(revision:editorProject,clip:clip,
                url:library.mediaURL(for:clip,projectID:project.id),time:time)
        }
    }

    @inline(never)
    func mosaicWorkspaceContent(_ draft:MosaicWorkspaceDraft)->AnyView {
        let applyGroup:(([UUID:MosaicTrackSet])->Bool)? = draft.compound == nil ? nil : { sets in
            guard let scope=draft.compound, editorProject==draft.revision,
                  project.compoundEditScope(scope.group)==scope, sets.count==scope.members.count else{return false}
            var next=project
            _=next.editCompound(scope){clip in
                guard let set=sets[clip.id] else{return}
                clip.subjectMosaic = !set.hasContent ? nil:set.analysis(file:clip.fileName)
            }
            if next.clips != project.clips, !commitEditorChange(next){return false}
            mosaicWorkspace=nil;refreshPreview();return true
        }
        return AnyView(MosaicWorkspace(draft:draft,onCancel:{mosaicWorkspace=nil},onApply:{set in
            guard editorProject==draft.revision,
                  let index=project.clips.firstIndex(where:{$0.id==draft.clip.id && $0==draft.clip}) else{return false}
            var next=project
            next.clips[index].subjectMosaic=set?.analysis(file:draft.clip.fileName)
            if next.clips != project.clips {
                guard commitEditorChange(next) else{return false}
                showEditorSnackbar(AppString.p1ReviewMosaic.rawValue,icon:"eye")
            }
            mosaicWorkspace=nil;refreshPreview()
            return true
        },onReview:{advanceTutorialGesture(.mosaicReview,changed:true)},onApplyGroup:applyGroup,tutorialStep:tutorialStep).id(draft.id))
    }

    func p1StabilizationAction(prepare: @escaping () -> Void) -> some View {
        mainClipAction(.p1Stabilization, icon: "camera.shutter.button", applied: selectedVideoTargets.contains { $0.stabilization != nil }) {
            prepare(); p1Options = .stabilization
        }.disabled(!selectedVideoTargetsAllowAnalysis).accessibilityIdentifier("editor.video.stabilization")
    }

    func p1InterpolationAction(prepare: @escaping () -> Void) -> some View {
        mainClipAction(.p1FrameInterpolation, icon: "film.stack", applied: selectedVideoTargets.contains { $0.interpolationOriginalFile != nil }) {
            prepare(); p1Options = .interpolation
        }.disabled(!selectedVideoTargetsAllowAnalysis)
    }

    var autoReframeMenu: some View {
        mainClipAction(.p1AutoReframe, icon: "viewfinder", applied: selectedVideoTargets.contains { $0.subjectReframe != nil }) {
            p1Options = .reframe
        }.disabled(!selectedVideoTargetsAllowAnalysis || canvasImporting)
            .accessibilityIdentifier("editor.video.autoReframe")
    }

    func closeP1Options(_ action: @escaping () -> Void) {
        p1PendingAction = action
        p1Options = nil
    }

    @ViewBuilder
    func p1Settings(_ option: P1EditorOption) -> some View {
        P1EditorOptionsPanel(option: option, clip: selectedClip, canvasMode: canvasMode,
            tutorialStep: tutorialStep,
            onCancel: { p1Options = nil },
            onConfirm: { blur, opticalFlow, fps, ratio, all, sync in
                closeP1Options {
                    switch option {
                    case .stabilization: analyzeP1(.stabilize)
                    case .interpolation: applyFrameBlend(fps: fps, opticalFlow: opticalFlow)
                    case .reframe: startAutoReframe(ratio, all: all)
                    case .camera: if let clip = selectedClip { switchMulticam(clip, to: sync) }
                    }
                }
            }) {
                switch option {
                case .stabilization:
                    if let clip = selectedVideoTargets.first(where: { $0.stabilization != nil }) {
                        mainClipAction(.p1StabilizationSettings, icon: "slider.horizontal.3") { closeP1Options { stabilizationSettingsClip = clip } }
                        mainClipAction(.reset, icon: "arrow.counterclockwise") { closeP1Options { editSelectedVideoTargets { $0.stabilization = nil } } }
                    }
                case .interpolation:
                    if selectedVideoTargets.contains(where: { $0.interpolationOriginalFile != nil }) {
                        mainClipAction(.reset, icon: "arrow.counterclockwise") {
                            closeP1Options {
                                guard selectedVideoTargets.allSatisfy({ $0.subjectMosaic == nil && $0.subjectReframe == nil && $0.stabilization == nil }) else { advancedError = AppString.p1NeedsClearTracking.rawValue; return }
                                editSelectedVideoTargets { clip in
                                    if let original = clip.interpolationOriginalFile {
                                        clip.fileName = original; clip.interpolationOriginalFile = nil
                                    }
                                }
                            }
                        }
                    }
                case .reframe:
                    if selectedCompoundScope != nil {
                        if selectedVideoTargets.contains(where: { $0.subjectReframe != nil }) {
                            mainClipAction(.reset, icon: "arrow.counterclockwise") { closeP1Options { if canvasMode { finishCanvasMode(save: true) }; editSelectedVideoTargets { $0.subjectReframe = nil } } }
                        }
                    } else if let clip = selectedClip {
                        mainClipAction(.p1PickTarget, icon: "scope") { closeP1Options { if canvasMode { finishCanvasMode(save: true) }; subjectTargetReframe = true; subjectTargetKeyframe = false; mosaicTargetClip = clip } }
                        mainClipAction(.p1ReframeKey, icon: "diamond") { closeP1Options { if canvasMode { finishCanvasMode(save: true) }; subjectTargetReframe = true; subjectTargetKeyframe = true; mosaicTargetClip = clip } }
                        if clip.subjectReframe != nil {
                            if clip.subjectReframe?.centerKeys?.isEmpty == false {
                                mainClipAction(.p1ReframeKeyList, icon: "list.bullet") { closeP1Options { if canvasMode { finishCanvasMode(save: true) }; reframeKeyListClip = clip } }
                                mainClipAction(.p1ClearReframeKeys, icon: "trash") { closeP1Options { if canvasMode { finishCanvasMode(save: true) }; editClip(clip) { $0.subjectReframe?.centerKeys = nil } } }
                            }
                            mainClipAction(.reset, icon: "arrow.counterclockwise") { closeP1Options { if canvasMode { finishCanvasMode(save: true) }; editClip(clip) { $0.subjectReframe = nil } } }
                        }
                    }
                case .camera:
                    if let clip = selectedClip, let multicam = clip.multicam {
                        mainClipAction(.p1MulticamMonitor, icon: "video") { closeP1Options { pausePlayback(); multicamPreviewClip = clip } }
                        if !project.resolvedMulticamReferenceCues(for: multicam.id).isEmpty {
                            ForEach(multicam.angles.indices, id: \.self) { index in
                                mainClipAction(AppString.p1Camera.format(Int64(index + 1)), icon: "waveform") { closeP1Options { changeMulticamReference(clip, to: index) } }
                            }
                        }
                    }

                }
            }
    }

    func startAutoReframe(_ ratio: String, all: Bool) {
        guard !canvasImporting else { return }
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
        case reframe(ratio: String, all: Bool), stabilize
        case manualSubject(blur: Bool, boxes: [CGRect], start: Double, reframe: Bool)
        var title: AppString {
            switch self {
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
        else {
            guard selectedVideoTargetsAllowAnalysis else { return }
            if case .manualSubject = action, selectedCompoundScope != nil { return }
            targets = selectedVideoTargets
        }
        let revisionState = editorProject
        let revision = revisionState.project
        let pendingCanvas: CanvasEditDraft? = {
            if case .reframe = action, canvasMode { return canvasDraft }
            return nil
        }()
        let sources = targets.map { ($0, library.mediaURL(for: $0, projectID: revision.id)) }
        pausePlayback()
        advancedProcessing = action.title.localized; advancedProgress = 0
        advancedFaceProgress = nil
        let background = FrameContinuedWork(title: advancedProcessing ?? AppString.processing.localized, gpu: true,
            progress: { advancedProgress }, cancel: { advancedTask?.cancel() })
        advancedBackgroundWork = background
        advancedTask = Task { @MainActor in
            defer { background.finish(); advancedBackgroundWork = nil }
            defer { advancedTask = nil; advancedProcessing = nil; advancedProgress = nil; advancedFaceProgress = nil }
            do {
                var next = revision
                if let pendingCanvas {
                    next.clips = pendingCanvas.applying(to: next.clips)
                    next.canvas = pendingCanvas.ratio
                }
                for (offset, item) in sources.enumerated() {
                    let (original, url) = item
                    guard let index = next.clips.firstIndex(where: { $0.id == original.id }) else { continue }
                    let progress: @Sendable (Double) async -> Void = { value in
                        await MainActor.run {
                            advancedProgress = (Double(offset) + value) / Double(sources.count)
                        }
                    }
                    switch action {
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
                guard editorProject == revisionState, pendingCanvas == nil || pendingCanvas == canvasDraft else {
                    advancedError = AppString.projectChangedDuringAnalysisAnalyzeAgain.rawValue; return
                }
                let undoBefore = history, redoBefore = redoHistory
                pushUndo(); project = next
                guard persist() else {
                    project = revision; history = undoBefore; redoHistory = redoBefore
                    advancedError = AppString.couldNotSaveProjectChangesCheckStorageAndRetry.localized
                    return
                }
                if pendingCanvas != nil {
                    discardCanvasDraft(keeping: Set(project.clips.compactMap(\.backgroundFile)))
                    returnFromMainClipGlobalTool()
                }
                if advancedFaceProgress != nil { advancedProgress = 1 }
                background.succeed()
                refreshPreview()
                switch action {
                case .manualSubject(_, _, _, false):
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
              selectedVideoTargetsAllowAnalysis else { return }
        let targets = selectedVideoTargets
        guard targets.allSatisfy({ $0.subjectMosaic == nil && $0.subjectReframe == nil && $0.stabilization == nil && $0.multicam == nil }) else {
            advancedError = AppString.p1NeedsClearTracking.rawValue; return
        }
        let revision = editorProject
        pausePlayback()
        advancedProcessing = (opticalFlow ? AppString.p1OpticalFlow : AppString.p1FrameBlend).localized; advancedProgress = 0
        advancedTask = Task { @MainActor in
            var outputs: [URL] = []
            var keep = false
            defer {
                if !keep { for output in outputs { try? FileManager.default.removeItem(at: output) } }
                advancedTask = nil; advancedProcessing = nil; advancedProgress = nil
            }
            do {
                var next = revision.project
                for (offset, clip) in targets.enumerated() {
                    try Task.checkCancellation()
                    var sourceClip = clip
                    sourceClip.fileName = clip.interpolationOriginalFile ?? clip.fileName
                    let name = "blend_\(UUID().uuidString).mov"
                    let output = library.projectFile(name, projectID: next.id)
                    outputs.append(output)
                    let source = library.mediaURL(for: sourceClip, projectID: next.id)
                    try await AdvancedMediaProcessor.shared.blendFrames(url: source, output: output, targetFPS: fps, opticalFlow: opticalFlow) { progress in
                        await MainActor.run { advancedProgress = (Double(offset) + progress) / Double(targets.count) }
                    }
                    guard let index = next.clips.firstIndex(of: clip) else { throw AudioPitchError.changed }
                    next.clips[index].fileName = name
                    next.clips[index].interpolationOriginalFile = sourceClip.fileName
                }
                try Task.checkCancellation()
                guard editorProject == revision else { throw AudioPitchError.changed }
                guard commitEditorChange(next) else { return }
                keep = true; refreshPreview()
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
        project.multicamSelectionIssue(compoundSelection) == nil
    }

    func beginMulticamCreation() {
        guard !audioBusy, !importing, advancedTask == nil, canCreateMulticam,
              let range = project.compoundSelectionRange(compoundSelection) else { return }
        pausePlayback()
        let originals = Array(project.clips[range])
        multicamCreation = MulticamCreationDraft(revision: editorProject, clips: originals,
            urls: originals.map { library.mediaURL(for: $0, projectID: project.id) })
    }

    @inline(never)
    func multicamCreationContent(_ draft: MulticamCreationDraft) -> AnyView {
        AnyView(MulticamCreationWorkspace(draft: draft, onCancel: { multicamCreation = nil },
            onApply: { plan, reference in commitMulticamCreation(draft, plan: plan, reference: reference) }, tutorialTarget: tutorialStep == .multicam)
            .id(draft.id))
    }

    // 분석과 확인 화면은 프로젝트 밖의 초안입니다. 명시적 확인에서만 한 번 저장합니다.
    func commitMulticamCreation(_ draft: MulticamCreationDraft, plan: MulticamCreationPlan, reference: Int?) -> Bool {
        guard editorProject == draft.revision, canCreateMulticam,
              let range = project.compoundSelectionRange(compoundSelection),
              Array(project.clips[range]) == draft.clips,
              let first = draft.clips.first, let firstAngle = plan.angles.first,
              plan.angles.count == draft.clips.count,
              reference.map({ plan.angles.indices.contains($0) }) ?? true else { return false }
        let position = clipStart(first)
        var clip = first
        clip.start = firstAngle.start; clip.end = firstAngle.end
        clip.sourceStart = firstAngle.start; clip.sourceDuration = firstAngle.end
        clip.originalAudioDetached = true
        clip.multicam = MulticamClipSettings(id: UUID(), angles: plan.angles, active: 0)
        var next = project
        let removedEnd = position + draft.clips.reduce(0) { $0 + $1.duration }
        next.shiftLayers(afterRemoving: (position + plan.duration)..<removedEnd,
                         audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts)
        next.clips.replaceSubrange(range, with: [clip])
        if let reference {
            let angle = plan.angles[reference]
            let cue = AudioCue(file: angle.file, label: AppString.p1MulticamReference.rawValue,
                start: position, sourceStart: angle.start, length: plan.duration,
                multicamReferenceID: clip.multicam?.id, multicamReferenceAngle: reference,
                kind: "extracted", trackID: UUID())
            next.cues = (next.cues ?? []) + [cue]
        }
        guard commitEditorChange(next) else { return false }
        selectedClipID = clip.id; playhead = position; mainClipTool = .more
        cancelCompoundSelection(); multicamCreation = nil
        checkpointEditorCursor(force: true); refreshPreview()
        return true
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
// P1 전용 화면도 기존 편집기 헤더/수치 입력/여백의 규약을 공유합니다.
struct P1DetailWorkspace<Content: View>: View {
    let title: String
    let onCancel: () -> Void
    var canApply = true
    var onApply: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: title) {
                EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue, action: onCancel)
            } trailing: {
                if let onApply {
                    EditorHeaderActionButton(.confirm, label: AppString.apply.rawValue, action: onApply)
                        .disabled(!canApply)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
                    content()
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EditorInlinePanelMetrics.horizontal)
            }
        }.background(AppTheme.background).foregroundStyle(AppTheme.primaryText)
    }
}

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
            EditorWorkspaceHeader(title: AppString.p1PickTarget.rawValue) {
                EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue, action: onCancel)
            } trailing: {
                EditorHeaderActionButton(.confirm, label: AppString.apply.rawValue) { onApply(boxes, blur, sourceTime) }
                    .disabled(boxes.isEmpty || frame == nil || loadedSourceTime != sourceTime)
            }
            Text((manualKey ? AppString.p1ReframeKeyHint : reframe ? AppString.p1ReframeTargetHint : AppString.p1MultipleTargetsHint).localized)
                .font(.footnote).foregroundStyle(AppTheme.secondaryText)
            EditorLayerValueSlider(title: AppString.startTimeS.rawValue, value: sourceTime - clip.start,
                range: 0...max(0.001, clip.end - clip.start - 0.002), step: 0.001,
                format: "%.3f", resetValue: 0) { sourceTime = clip.start + $0 }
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
                            guard loadedSourceTime == sourceTime, size.width > 0, size.height > 0, reframe || boxes.count < 8 else { return }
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
                loadedSourceTime = nil; boxes = []; box = nil; failed = false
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
                } catch { if !Task.isCancelled { failed = true; frame = nil } }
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
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: AppString.p1MulticamMonitor.rawValue) {
                EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue) { pause(); onCancel() }
            } trailing: { EmptyView() }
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

// 효과와 모션의 편집 초안은 적용 시 한 번의 Undo로 전체 그룹에 반영한다.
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
        P1DetailWorkspace(title: AppString.p1ReframeKeyList.rawValue, onCancel: onCancel, onApply: { onApply(keys) }) {
                ForEach($keys, id: \.time) { $key in
                    VStack(alignment: .leading) {
                        HStack {
                            Text(verbatim: ((key.time-clip.start)/max(0.1, clip.speed)).timeLabel).monospacedDigit()
                            Spacer()
                            Button(role: .destructive) { let time = key.time; keys.removeAll { $0.time == time } } label: { Image(systemName: "trash") }
                        }
                        EditorLayerValueSlider(title: AppString.positionX.rawValue, value: key.x, range: 0...1,
                            step: 0.005, format: "%.0f%%", multiplier: 100, resetValue: 0.5) { key.x = $0 }
                        EditorLayerValueSlider(title: AppString.positionY.rawValue, value: key.y, range: 0...1,
                            step: 0.005, format: "%.0f%%", multiplier: 100, resetValue: 0.5) { key.y = $0 }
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
        P1DetailWorkspace(title: AppString.p1StabilizationSettings.rawValue, onCancel: onCancel, onApply: { onApply(draft) }) {
            Toggle(AppString.p1Stabilization.localized,isOn:Binding(get:{draft.enabled != false},set:{draft.enabled=$0}))
            EditorLayerValueSlider(title: AppString.intensity.rawValue, value: draft.strength, range: 0...1,
                step: 0.01, format: "%.0f%%", multiplier: 100, resetValue: 0.85) { draft.strength = $0 }
            EditorLayerValueSlider(title: AppString.p1StabilizationCrop.rawValue, value: draft.zoom, range: 1...1.5,
                step: 0.01, format: "%.0f%%", multiplier: 100, resetValue: 1) { draft.zoom = $0 }
            Toggle(AppString.p1Perspective.localized,isOn:Binding(get:{draft.perspectiveEnabled != false},set:{draft.perspectiveEnabled=$0}))
            Toggle(AppString.p1RollingShutter.localized,isOn:Binding(get:{draft.rollingShutterEnabled != false},set:{draft.rollingShutterEnabled=$0}))
            Text(AppString.p1StabilizationHint.localized).font(.footnote)
        }
    }
}

enum P1EditorOption: String, Identifiable {
    case stabilization, interpolation, reframe, camera
    var id: String { rawValue }
    var title: AppString {
        switch self {
        case .stabilization: return .p1Stabilization
        case .interpolation: return .p1FrameInterpolation
        case .reframe: return .p1AutoReframe
        case .camera: return .p1SwitchCamera
        }
    }
}

struct P1EditorOptionsPanel<Actions: View>: View {
    @Environment(\.locale) private var frameDisplayLocale
    let option: P1EditorOption
    let clip: EditClip?
    let canvasMode: Bool
    var tutorialStep: TutorialStep? = nil
    let onCancel: () -> Void
    let onConfirm: (Bool, Bool, Int, String, Bool, Int) -> Void
    @ViewBuilder var actions: () -> Actions
    @State private var blur = false
    @State private var opticalFlow = true
    @State private var fps = 60
    @State private var ratio = "9:16"
    @State private var all = false
    @State private var sync = 0

    var body: some View {
        let _ = frameDisplayLocale
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: option.title.rawValue) {
                EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue, action: onCancel)
            } trailing: {
                EditorHeaderActionButton(.confirm, label: AppString.apply.rawValue) {
                    onConfirm(blur, opticalFlow, fps, ratio, all, sync)
                }.tutorialHighlight(option == .stabilization && tutorialStep == .stabilization)
            }
            if option == .reframe {
                HStack {
                    Text(all ? AppString.allClips.localized : AppString.currentClip.localized)
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                    Spacer(minLength: 0)
                    AllClipsScopeButton(isOn: all) { all.toggle() }
                }.editorApplyScopeRow()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch option {
                    case .interpolation:
                        Text(AppString.frameInterpolationHint.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
                        Picker(AppString.p1FrameInterpolation.localized, selection: $opticalFlow) {
                            Text(AppString.p1FrameBlend.localized).tag(false)
                            Text(AppString.p1OpticalFlow.localized).tag(true)
                        }.pickerStyle(.segmented)
                        Picker(AppString.p1FrameInterpolation.localized, selection: $fps) {
                            ForEach([48, 50, 60, 120], id: \.self) { value in
                                Text(verbatim: "\(value) fps").tag(value) // l10n-ignore: universal frame rate unit
                            }
                        }.pickerStyle(.segmented).tutorialHighlight(tutorialStep == .interpolation)
                    case .reframe:
                        Picker(AppString.p1AutoReframe.localized, selection: $ratio) {
                            ForEach(["9:16", "16:9", "1:1", "4:5"], id: \.self) { value in Text(verbatim: value).tag(value) }
                        }.pickerStyle(.segmented).tutorialHighlight(tutorialStep == .reframe)
                    case .stabilization:
                        Text(AppString.p1StabilizationHint.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
                    case .camera:
                        if let multicam = clip?.multicam {
                            Picker(AppString.p1SwitchCamera.localized, selection: $sync) {
                                ForEach(multicam.angles.indices, id: \.self) { index in
                                    Text(AppString.p1Camera.format(Int64(index + 1))).tag(index)
                                }
                            }.pickerStyle(.inline)
                            .onAppear { sync = multicam.active }
                        }
                    }
                    EditorActionGrid { actions() }
                }.padding(12)
            }.tutorialTargetViewport()
        }.background(AppTheme.background).foregroundStyle(AppTheme.primaryText)
    }
}

#if targetEnvironment(macCatalyst)
private struct MacEditorMediaRow: Identifiable {
    let id: UUID
    let title: String
    let icon: String
    let selected: Bool
}

private struct MacEditorToolSidebar: View {
    let rows: [EditorGlobalToolRow]
    let media: [MacEditorMediaRow]
    let enabled: Bool
    let add: () -> Void
    let select: (UUID) -> Void
    let action: (EditorToolbarCommand) -> Void
    let contextAction: (UUID, MacEditorOperation) -> Void
    let acceptDrop: ([URL]) -> Bool
    @State private var mediaExpanded = true
    @State private var dropTargeted = false

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 3) {
                Text(AppString.allTools.localized).font(.headline).padding(.bottom, 5)
                Button(action: add) {
                    Label(AppString.importMedia.localized, systemImage: "plus.circle")
                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                }.buttonStyle(.plain).disabled(!enabled)
                    .editorPointerHelp(AppString.importMedia.rawValue)
                Divider()
                ForEach(rows) { row in
                    Button { action(row.item.command) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: row.item.icon).frame(width: 22)
                            Text(row.item.title.localized).lineLimit(2)
                            Spacer(minLength: 0)
                            if row.applied { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                        }.font(.system(size: 13)).frame(minHeight: 38).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!enabled || !row.enabled)
                        .editorPointerHelp(row.item.title.rawValue)
                        .tutorialHighlight(row.highlighted)
                }
                Divider()
                DisclosureGroup(isExpanded: $mediaExpanded) {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(media) { item in
                            Button { select(item.id) } label: {
                                Label(item.title, systemImage: item.icon)
                                    .font(.system(size: 12))
                                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                                    .padding(.horizontal, 5)
                                    .background(item.selected ? AppTheme.accent.opacity(0.15) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 5))
                            }.buttonStyle(.plain).disabled(!enabled)
                                .contextMenu {
                                    Button(AppString.duplicate.localized) { contextAction(item.id, .duplicate) }.disabled(!enabled)
                                    Button(AppString.delete.localized, role: .destructive) { contextAction(item.id, .delete) }.disabled(!enabled)
                                }
                        }
                    }
                } label: { Text(AppString.video.localized).font(.subheadline.weight(.semibold)) }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }.background(AppTheme.background)
            .overlay {
                if dropTargeted && enabled {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.accent, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                enabled && acceptDrop(urls)
            } isTargeted: { dropTargeted = $0 }
            .accessibilityIdentifier("editor.mac.sidebar")
    }
}
#endif
