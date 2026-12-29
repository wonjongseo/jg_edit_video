import SwiftUI
import UIKit
import QuartzCore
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
    // 재생 버튼의 탭은 유지하고 세로 드래그만 타임라인 높이에 반영합니다.
    func isAudioLane(_ id: TrackKind) -> Bool {
        switch id {
        case .cue, .music: return true
        default: return false
        }
    }

    func laneHeight(_ lane: StudioLane) -> CGFloat {
        if isAudioLane(lane.id) {
            let configured = (audioLaneHeights[lane.id] ?? timelineDensity).points
            // 파형 OFF의 미선택 행은 압축하되 키프레임 및 터치 영역을 유지합니다.
            if !waveformDisplayEnabled {
                let selected = selectedTrack == lane.id || selectedAudioCue.map { lane.id == .cue($0.laneID) } == true
                return selected ? max(44, configured) : 44
            }
            return configured
        }
        guard timelineHeaderActualWidth >= TimelineTrackHeaderLayout.expandedWidth else { return trackLaneHeight }
        switch timelineDensity {
        case .compact: return 44
        case .standard: return 52
        case .expanded: return max(44, trackLaneHeight)
        }
    }

    func setAudioLaneHeight(_ value: TimelineAudioLaneHeight, lane: StudioLane) {
        guard isAudioLane(lane.id), trackRowDrag == nil, trackDrag == nil, scrubStart == nil else { return }
        audioLaneHeights[lane.id] = value
        UISelectionFeedbackGenerator().selectionChanged()
        if let selectedAudioCue, lane.id == .cue(selectedAudioCue.laneID) {
            // 변경한 행이 스크롤 영역 아래로 밀리면 다시 보이도록 합니다.
            audioRevealTrackID = selectedAudioCue.id
        }
    }

    // The workspace owns both split boundaries. Gestures never mutate the project.
    func sharedDetailDefault(landscape: Bool) -> Double { landscape ? 0.55 : 0.65 }

    func sharedDetailFraction(landscape: Bool) -> Double {
        landscape ? sharedDetailLandscapeFraction : sharedDetailPortraitFraction
    }

    func saveSharedDetailFraction(_ value: CGFloat, landscape: Bool) {
        guard value.isFinite else { return }
        if landscape { sharedDetailLandscapeFraction = Double(value) }
        else { sharedDetailPortraitFraction = Double(value) }
    }

    func workspacePortraitBase(height: CGFloat) -> EditorWorkspaceHeights {
        EditorWorkspaceHeights.streamlined(available: height, landscape: false, quick: usesSingleRowTools,
            previewFraction: workspacePreviewFraction,
            workFraction: workspaceWorkFraction,
            mainLaneHeight: mainTimelineLaneHeight, hasTransitions: false)
    }

    func workspaceLandscapeBase(height: CGFloat) -> EditorWorkspaceHeights {
        EditorWorkspaceHeights.streamlined(available: height, landscape: true, quick: usesSingleRowTools,
            previewFraction: 0, workFraction: workspaceLandscapeWorkFraction,
            mainLaneHeight: mainTimelineLaneHeight, hasTransitions: false)
    }

    // 편집 상태 및 기존 레이아웃의 stable identity를 유지합니다. 화면의 여러
    // 거대한 opaque 타입을 한 GeometryReader/ViewBuilder 스택에 올리지 않습니다.
    @inline(never)
    func responsiveWorkspace(size: CGSize) -> AnyView {
        let landscape = EditorAdaptiveLayout.isLandscape(size) && !EditorAdaptiveLayout.usesFullWidthTimeline(size, desktop: EditorPlatformUI.isDesktop, tablet: EditorPlatformUI.isTablet)
        let bar = workspaceTopBar()
        return AnyView(VStack(spacing: 0) {
            bar
            GeometryReader { geometry in
                workspaceGeometryContent(size: geometry.size, landscape: landscape)
            }
        })
    }

    @inline(never)
    private func workspaceTopBar() -> AnyView {
        AnyView(topBar.disabled(advancedVisualDraft != nil || textMode))
    }

    @inline(never)
    private func workspaceGeometryContent(size: CGSize, landscape requestedLandscape: Bool) -> AnyView {
        #if targetEnvironment(macCatalyst)
        if macWorkspaceLayout.usesDesktop(size: size, textMode: textMode, tutorial: isTutorialPractice) {
            return macDesktopWorkspace(size: size)
        }
        let landscape = macWorkspaceLayout == .horizontal && size.height >= 500 ? false : requestedLandscape
        let allowsWideInspector = macWorkspaceLayout.allowsWideInspector
        #else
        let landscape = requestedLandscape
        let allowsWideInspector = true
        #endif
        let typing = textMode && textUsesSoftwareKeyboardLayout
        let height = max(0, size.height)
        let transport = min(landscape ? EditorAdaptiveLayout.compactTransportHeight : EditorAdaptiveLayout.transportHeight, height)
        let budget = max(0, height - transport)
        let singleRow = usesSingleRowTools
        let heights = landscape
            ? workspaceLandscapeBase(height: budget).movingLower(by: singleRow ? 0 : -workspaceLowerTranslation)
            : workspacePortraitBase(height: budget).movingUpper(by: workspaceUpperTranslation).movingLower(by: singleRow ? 0 : -workspaceLowerTranslation)
        let widths = workspaceLandscapeWidths(width: size.width).moving(by: workspaceSideTranslation)
        let previewHeight = typing ? height * 0.27 : heights.preview
        if allowsWideInspector, !landscape, EditorAdaptiveLayout.usesWideInspector(size, desktop: EditorPlatformUI.isDesktop, tablet: EditorPlatformUI.isTablet), !singleRow, !typing {
            return wideWorkspace(size: size, heights: heights, widths: widths, transport: transport, budget: budget)
        }
        return standardWorkspace(size: size, landscape: landscape, typing: typing, singleRow: singleRow,
            heights: heights, widths: widths, transport: transport, budget: budget, previewHeight: previewHeight)
    }

    @inline(never)
    private func workspacePreviewContent(width: CGFloat?, height: CGFloat) -> AnyView {
        let content = workspacePreviewBase()
        return AnyView(content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: EditingPreviewSizeKey.self, value: proxy.size)
            })
            .frame(width: width, height: height).clipped())
    }

    @inline(never)
    private func workspacePreviewBase() -> AnyView { AnyView(preview) }

    @inline(never)
    private func workspaceTransportContent(compact: Bool, height: CGFloat) -> AnyView {
        AnyView(playbackControls(showKeyframe: false, compact: compact, showTimelineSettings: true)
            .frame(height: height).clipped())
    }

    @inline(never)
    private func workspaceTimelineContent(compact: Bool, height: CGFloat) -> AnyView {
        let content = timelineContent(compact: compact, streamlined: true)
        return AnyView(content.frame(height: height).clipped()
            .allowsHitTesting(advancedVisualDraft == nil && !textMode))
    }

    @inline(never)
    private func workspaceSideContent(width: CGFloat) -> AnyView { AnyView(workspaceSideHandle(width: width)) }

    @inline(never)
    private func workspaceUpperContent(height: CGFloat) -> AnyView { AnyView(workspaceUpperHandle(height: height)) }

    @inline(never)
    private func workspaceLowerContent(height: CGFloat, landscape: Bool) -> AnyView {
        AnyView(workspaceLowerHandle(height: height, landscape: landscape))
    }

    @inline(never)
    private func wideWorkspace(size: CGSize, heights: EditorWorkspaceHeights, widths: EditorWorkspaceWidths,
                               transport: CGFloat, budget: CGFloat) -> AnyView {
        let upper = heights.preview + heights.work + EditorWorkspaceHeights.handleHeight
        let previewContent = workspacePreviewContent(width: widths.preview, height: upper)
        let side = workspaceSideContent(width: size.width)
        let panel = standardToolPanel(height: upper)
        let controls = workspaceTransportContent(compact: false, height: transport)
        let lower = workspaceLowerContent(height: budget, landscape: false)
        let timeline = workspaceTimelineContent(compact: false, height: heights.timeline)
        return AnyView(VStack(spacing: 0) {
            HStack(spacing: 0) {
                previewContent
                side
                panel.frame(width: widths.editor, height: upper).clipped()
            }.frame(height: upper)
            controls
            lower
            timeline
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
    }

    #if targetEnvironment(macCatalyst)
    @inline(never)
    private func macDesktopWorkspace(size: CGSize) -> AnyView {
        AnyView(MacEditorWorkspace(size: size, sidebarFraction: $macSidebarFraction,
            inspectorFraction: $macInspectorFraction, timelineFraction: $macTimelineFraction,
            transportHeight: EditorAdaptiveLayout.transportHeight,
            sidebar: macToolSidebar(),
            preview: { width, height in workspacePreviewContent(width: width, height: height) },
            inspector: { height in macToolInspector(height: height) },
            transport: workspaceTransportContent(compact: false, height: EditorAdaptiveLayout.transportHeight),
            timeline: { height in workspaceTimelineContent(compact: false, height: height) }))
    }
    #endif

    @inline(never)
    private func standardWorkspace(size: CGSize, landscape: Bool, typing: Bool, singleRow: Bool,
                                   heights: EditorWorkspaceHeights, widths: EditorWorkspaceWidths,
                                   transport: CGFloat, budget: CGFloat, previewHeight: CGFloat) -> AnyView {
        let axis = landscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let height = max(0, size.height)
        let previewContent = workspacePreviewContent(width: landscape ? widths.preview : nil,
            height: landscape ? height : previewHeight)
        let handle = landscape ? workspaceSideContent(width: size.width) : (!typing ? workspaceUpperContent(height: budget) : nil)
        let controls = typing ? nil : workspaceTransportContent(compact: landscape, height: transport)
        let panel = standardToolPanel(height: typing ? (landscape ? height : height - previewHeight) : heights.work)
        let lower = !typing && !singleRow ? workspaceLowerContent(height: budget, landscape: landscape) : nil
        let timeline = typing ? nil : workspaceTimelineContent(compact: landscape, height: heights.timeline)
        return AnyView(axis {
            previewContent
            if let handle { handle }
            VStack(spacing: 0) {
                if let controls { controls }
                panel.clipped()
                if let lower { lower }
                if let timeline { timeline }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .frame(width: landscape ? widths.editor : nil, height: landscape ? height : nil, alignment: .top)
            .clipped()
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
    }

    func workspaceLandscapeWidths(width: CGFloat) -> EditorWorkspaceWidths {
        EditorWorkspaceWidths.make(available: width,
            previewFraction: workspaceLandscapePreviewWidthFraction)
    }

    func saveWorkspaceWidth(_ widths: EditorWorkspaceWidths) {
        guard widths.total > 0 else { return }
        var transaction = Transaction(animation: nil); transaction.disablesAnimations = true
        withTransaction(transaction) {
            workspaceLandscapePreviewWidthFraction = Double(widths.preview / widths.total)
        }
    }

    func workspaceSideHandle(width: CGFloat) -> some View {
        EditorWorkspaceResizeHandle(label: AppString.resizePreviewAndEditingAreaWidth.rawValue, vertical: true)
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($workspaceSideTranslation) { value, state, transaction in
                    transaction.disablesAnimations = true
                    if abs(value.translation.width) >= abs(value.translation.height) { state = value.translation.width }
                }
                .onEnded { value in
                    guard abs(value.translation.width) >= abs(value.translation.height) else { return }
                    saveWorkspaceWidth(workspaceLandscapeWidths(width: width).moving(by: value.translation.width))
                })
            .onTapGesture(count: 2) { workspaceLandscapePreviewWidthFraction = 0.44 }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: saveWorkspaceWidth(workspaceLandscapeWidths(width: width).moving(by: 24))
                case .decrement: saveWorkspaceWidth(workspaceLandscapeWidths(width: width).moving(by: -24))
                @unknown default: break
                }
            }
            .accessibilityIdentifier("editor.workspace.resizeSide")
    }

    func workspaceUpperHandle(height: CGFloat) -> some View {
        EditorWorkspaceResizeHandle(label: AppString.resizePreviewAndTimelineHeight.rawValue)
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($workspaceUpperTranslation) { value, state, transaction in
                    transaction.animation = nil
                    if abs(value.translation.height) >= abs(value.translation.width) { state = value.translation.height }
                }
                .onEnded { value in
                    guard abs(value.translation.height) >= abs(value.translation.width) else { return }
                    saveWorkspaceHeight(workspacePortraitBase(height: height).movingUpper(by: value.translation.height), landscape: false)
                })
            .onTapGesture(count: 2) { resetWorkspaceHeights() }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: saveWorkspaceHeight(workspacePortraitBase(height: height).movingUpper(by: 24), landscape: false)
                case .decrement: saveWorkspaceHeight(workspacePortraitBase(height: height).movingUpper(by: -24), landscape: false)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("editor.workspace.resizeUpper")
    }

    func workspaceLowerHandle(height: CGFloat, landscape: Bool) -> some View {
        EditorWorkspaceResizeHandle(label: AppString.resizeTimelineAndToolPanelHeight.rawValue, compact: landscape)
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($workspaceLowerTranslation) { value, state, transaction in
                    transaction.animation = nil
                    if abs(value.translation.height) >= abs(value.translation.width) { state = value.translation.height }
                }
                .onEnded { value in
                    guard abs(value.translation.height) >= abs(value.translation.width) else { return }
                    resizeWorkspaceLower(height: height, delta: value.translation.height, landscape: landscape)
                })
            .onTapGesture(count: 2) {
                if landscape { workspaceLandscapeWorkFraction = 0.25 }
                else { resetWorkspaceHeights() }
            }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: resizeWorkspaceLower(height: height, delta: -24, landscape: landscape)
                case .decrement: resizeWorkspaceLower(height: height, delta: 24, landscape: landscape)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("editor.workspace.resizeLower")
    }

    func resizeWorkspaceLower(height: CGFloat, delta: CGFloat, landscape: Bool) {
        let base = landscape ? workspaceLandscapeBase(height: height) : workspacePortraitBase(height: height)
        saveWorkspaceHeight(base.movingLower(by: -delta), landscape: landscape)
    }

    func saveWorkspaceHeight(_ layout: EditorWorkspaceHeights, landscape: Bool) {
        guard layout.total > 0 else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if landscape {
                if !usesSingleRowTools { workspaceLandscapeWorkFraction = Double(layout.work / layout.total) }
            } else {
                workspacePreviewFraction = Double(layout.preview / layout.total)
                if !usesSingleRowTools { workspaceWorkFraction = Double(layout.work / layout.total) }
            }
        }
    }

    func resetWorkspaceHeights() {
        workspacePreviewFraction = 0.40
        workspaceWorkFraction = 0.28
        // 가로/세로의 저장 비율은 서로 독립적입니다.
    }

}


enum TimelineLaneGroup: String, CaseIterable, Hashable {
    case video, text, sticker, drawing, audio
    var titleKey: AppString {
        switch self {
        case .video: return .video
        case .text: return .textAndCaptions
        case .sticker: return .sticker
        case .drawing: return .freehandDrawing
        case .audio: return .audio
        }
    }
    var displayKey: String { titleKey.rawValue }
}

extension EditorView {
    var mainTimelineLaneHeight: CGFloat {
        switch timelineDensity {
        case .compact: return 42
        case .standard: return 56
        case .expanded: return 82
        }
    }

    func timelineGroup(_ lane: StudioLane) -> TimelineLaneGroup {
        switch lane.id {
        case .pip: return .video
        case .cue, .music: return .audio
        case .overlay: return lane.icon == "pencil.tip" ? .drawing : lane.icon == "star.fill" ? .sticker : .text
        }
    }

    var visibleStudioLanes: [StudioLane] {
        return studioLanes.filter { !timelineCollapsedGroups.contains(timelineGroup($0)) }
    }


    func setTimelineDensity(_ value: TimelineAudioLaneHeight) {
        timelineDensity = value
        audioLaneHeights.removeAll()
    }

    // 이동 중에는 재생 위치를 변경하지 않고 시간축만 스크롤합니다.
    var timelineMovingID: String? {
        if let id = clipDragID { return "main:" + id.uuidString }
        if let drag = trackDrag, drag.leading == nil { return drag.id.storageID }
        return nil
    }

    func updateTimelineMoveEdge(location: CGPoint, translation: CGFloat, pps: CGFloat) {
        guard pps > 0 else { return }
        timelineMoveTranslation = Double(translation / pps)
        timelineEdgeDirection = TimelineWorkspaceMath.edgeDirection(x: location.x, frame: timelineViewportFrame)
    }

    func resetTimelineMoveEdge() {
        timelineLayerSnap = TimelineKeyframeSnap()
        timelineEdgeDirection = 0
        timelineEdgeOffset = 0
        timelineMoveTranslation = 0
    }
}


extension EditorView {
    var timelineMainSegments: [TimelineMainSegment] {
        ensureTimelineReadCache()
        return timelineReadCache.mainSegments
    }

    func timelineRangeVisible(_ range: ClosedRange<Double>, width: CGFloat, pps: CGFloat) -> Bool {
        TimelineWorkspaceMath.isVisible(range, center: timelineRenderCenter(width: width, pps: pps), width: width, pps: pps)
    }

    func updateTimelineViewport(_ frame: CGRect, labelWidth: CGFloat) {
        if timelineHeaderActualWidth != labelWidth { timelineHeaderActualWidth = labelWidth }
        let value = CGRect(x: frame.minX + labelWidth, y: frame.minY, width: max(0, frame.width - labelWidth), height: frame.height)
        if timelineViewportFrame != value {
            let widthChanged = abs(timelineViewportFrame.width - value.width) > 0.5
            // 회전/분할 창 크기 변경으로 이전 좌표에서 이동이 확정되지 않도록 합니다.
            if widthChanged, timelineHeldClip != nil {
                finishHeldTimelineClip(.zero, cancelled: true, pps: timelineZoom * 60)
            }
            if widthChanged, timelinePanTrim != nil {
                cancelActiveTimelineTrim()
            }
            if widthChanged, trackRowGestureActive {
                finishTrackHeaderReorder(translation: .zero, cancelled: true)
            }
            if widthChanged, timelineScrubPPS != nil, scrubStart != nil {
                // 회전·Split View에서 이전 드래그의 화면 좌표로 계속 탐색하지 않습니다.
                if timelineScrubActive { timelineScrubDirectionRejected = true }
                finishTimelineScrub(at: playhead)
            }
            timelineViewportFrame = value
            if widthChanged, value.width > 0, timelineHeldClip == nil, timelinePanTrim == nil {
                timelineZoom = TimelineZoomLayout.resolvedZoom(duration: timelineScopeDuration, width: value.width,
                                                             requested: timelineZoom, fitActive: timelineFitActive)
                lastScale = timelineZoom
            }
        }
    }

    func toggleTimelineGroup(_ group: TimelineLaneGroup) {
        if timelineCollapsedGroups.contains(group) { timelineCollapsedGroups.remove(group) }
        else { timelineCollapsedGroups.insert(group) }
    }

    func timelineTrackName(_ key: String, fallback: String) -> String {
        project.timelineTrackNames?[key] ?? fallback
    }

    func renameTimelineTrack(_ key: String, fallback: String) {
        timelineRenameDraft = timelineTrackName(key, fallback: fallback)
        timelineRenameID = key
    }

    func saveTimelineTrackName() {
        guard let id = timelineRenameID else { return }
        let name = timelineRenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        var names = project.timelineTrackNames ?? [:]
        let previous = names
        if name.isEmpty { names.removeValue(forKey: id) } else { names[id] = String(name.prefix(60)) }
        guard names != previous else { return }
        pushUndo()
        project.timelineTrackNames = names.isEmpty ? nil : names
        persist()
    }

    var timelineManager: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 6) {
                        EditorControlTab(title:AppString.all.rawValue,selected:trackManagerFilter == nil){trackManagerFilter = nil}
                        ForEach(TimelineLaneGroup.allCases,id:\.self){group in
                            EditorControlTab(title: group.titleKey.rawValue, selected:trackManagerFilter == group){trackManagerFilter = group}
                        }
                    }.fixedSize(horizontal:true,vertical:false).padding(8)
                }
                List {
                if trackManagerFilter == nil || trackManagerFilter == .video {
                Section {
                    DisclosureGroup(AppString.mainVideo.localized, isExpanded: $trackManagerMainExpanded) {
                    HStack {
                        Label(timelineTrackName("main", fallback: AppString.mainVideo.localized), systemImage: "film.fill")
                        Spacer()
                        Button { renameTimelineTrack("main", fallback: AppString.mainVideo.localized) } label: { Image(systemName: "pencil") }
                            .buttonStyle(.borderless).accessibilityLabel(AppString.renameMainVideo.localized)
                    }
                    ForEach(Array(project.clips.enumerated()), id: \.element.id) { index, clip in
                        if compoundInternalGroup == nil, let group = clip.compoundGroupID {
                            if project.compoundMembers(for: group).first?.id == clip.id {
                                HStack {
                                    Text(AppString.p1Compound.localized).font(.caption)
                                    Spacer()
                                    Button { duplicateCompound(group) } label: { Image(systemName: "plus.square.on.square") }
                                        .accessibilityLabel(AppString.duplicateMainClip.localized)
                                    Button(role: .destructive) { deleteCompound(group) } label: { Image(systemName: "trash") }
                                        .disabled(project.clips.count <= project.compoundMembers(for: group).count ||
                                            project.compoundMembers(for: group).contains { $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true })
                                        .accessibilityLabel(AppString.deleteMainClip.localized)
                                }.buttonStyle(.borderless)
                            }
                        } else if compoundInternalGroup == nil || clip.compoundGroupID == compoundInternalGroup {
                            HStack {
                                Text(AppString.videoValueValue.format(Int64(index + 1), clip.duration.timeLabel)).font(.caption)
                                Spacer()
                                Button { duplicateClip(clip) } label: { Image(systemName: "plus.square.on.square") }
                                    .accessibilityLabel(AppString.duplicateMainClip.localized)
                                Button(role: .destructive) { removeClip(clip) } label: { Image(systemName: "trash") }
                                    .disabled(project.clips.count <= 1).accessibilityLabel(AppString.deleteMainClip.localized)
                            }.buttonStyle(.borderless)
                        }
                    }
                    }
                }
                }
                let lanes = studioLanes
                ForEach(TimelineLaneGroup.allCases, id: \.self) { group in
                    let members = Array(lanes.enumerated()).filter { timelineGroup($0.element) == group }
                    if !members.isEmpty && (trackManagerFilter == nil || trackManagerFilter == group) {
                        Section {
                            DisclosureGroup(isExpanded:Binding(get:{ !trackManagerCollapsed.contains(group) },set:{ expanded in
                                if expanded { trackManagerCollapsed.remove(group) } else { trackManagerCollapsed.insert(group) }
                            })) {
                    ForEach(members, id: \.element.id) { index, lane in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(timelineTrackName(lane.id.storageID, fallback: lane.title), systemImage: lane.icon)
                                    .foregroundStyle(lane.color).lineLimit(2)
                                Text(verbatim: String(index + 1)).font(.caption2.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
                                Spacer(minLength: 4)
                                Button { moveTrackRow(lane.id, to: index - 1) } label: { Image(systemName: "arrow.up") }
                                    .disabled(index == 0).accessibilityLabel(AppString.moveUp.localized)
                                Button { moveTrackRow(lane.id, to: index + 1) } label: { Image(systemName: "arrow.down") }
                                    .disabled(index == lanes.count - 1).accessibilityLabel(AppString.moveDown.localized)
                                Button { renameTimelineTrack(lane.id.storageID, fallback: lane.title) } label: { Image(systemName: "pencil") }
                                    .accessibilityLabel(AppString.renameTrack.localized)
                            }.buttonStyle(.borderless)
                            if lane.clips.count > 1 {
                                Menu(AppString.trackControls.localized) { managedLaneStateMenu(lane) }
                            }
                            ForEach(lane.clips) { clip in
                                timelineManagerClip(clip, showTitle: lane.clips.count > 1)
                            }
                        }
                    }
                            } label: {
                                HStack {
                                    Text(group.titleKey.localized).font(.subheadline.weight(.semibold))
                                    Spacer(); Text(verbatim: String(members.count)).font(.caption.monospacedDigit())
                                }
                            }
                        }
                    }
                }
                if let filter = trackManagerFilter, filter != .video, !lanes.contains(where:{timelineGroup($0)==filter}) {
                    Text(AppString.noResults.localized).foregroundStyle(AppTheme.secondaryText)
                }
            }
            }
            .navigationTitle(AppString.manageTracks.localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                EditorHeaderActionButton(.confirm, label: AppString.finishTrackManagement.rawValue) { showTimelineManager = false }
            } }
            .alert(AppString.renameTrack.localized, isPresented: Binding(get: { timelineRenameID != nil }, set: { if !$0 { timelineRenameID = nil } })) {
                TextField(AppString.trackName.localized, text: $timelineRenameDraft)
                Button(AppString.cancel.localized, role: .cancel) { timelineRenameID = nil }
                Button(AppString.save.localized) { saveTimelineTrackName(); timelineRenameID = nil }
            } message: {
                Text(AppString.aBlankNameRestoresTheDefault.localized)
            }
            .alert(AppString.editAudio.localized, isPresented: Binding(
                get: { showTimelineManager && audioEditMessage != nil },
                set: { if !$0 { audioEditMessage = nil } }
            )) {
                Button(AppString.ok.localized, role: .cancel) { audioEditMessage = nil }
            } message: {
                Text(FrameLocalization.text(audioEditMessage ?? ""))
            }
        }
    }

    @ViewBuilder
    func timelineManagerClip(_ row: StudioTrack, showTitle: Bool) -> some View {
        let state = managedTrackState([row.id])
        HStack(spacing: 12) {
            if showTitle { Text(verbatim: row.title).font(.caption).lineLimit(1) }
            Spacer(minLength: 0)
            if state.count > 0 {
                Button { toggleManagedTrackLock(row.id) } label: {
                    Image(systemName: state.allLocked ? "lock.fill" : "lock.open")
                        .foregroundStyle(state.lockedCount > 0 ? AppTheme.accent : AppTheme.primaryText)
                }.accessibilityLabel(state.allLocked ? AppString.unlock.localized : AppString.lock.localized)
                    .accessibilityValue(trackStateValue(active: state.lockedCount, total: state.count))
                Button { toggleManagedTrackVisibility(row.id) } label: {
                    Image(systemName: isAudioLane(row.id)
                          ? (state.allHidden ? "speaker.slash" : "speaker.wave.2")
                          : (state.allHidden ? "eye.slash" : "eye"))
                        .foregroundStyle(state.hiddenCount > 0 ? AppTheme.accent : AppTheme.primaryText)
                }.disabled(!state.canChangeVisibility)
                    .accessibilityLabel(isAudioLane(row.id) ? AppString.toggleMute.localized : AppString.toggleVisibility.localized)
                    .accessibilityValue(trackStateValue(active: state.hiddenCount, total: state.count))
                if !isLinkedOriginalTrack(row.id) {
                    Button { duplicateManagedTrack(row.id) } label: { Image(systemName: "plus.square.on.square") }
                        .disabled(state.lockedCount > 0).accessibilityLabel(AppString.duplicateClip.localized)
                    Button(role: .destructive) { deleteManagedTrack(row.id) } label: { Image(systemName: "trash") }
                        .disabled(state.lockedCount > 0).accessibilityLabel(AppString.deleteClip.localized)
                }
            } else if row.id == .music {
                Button(role: .destructive) {
                    var next = project
                    next.musicFile = nil; next.musicStart = nil
                    if commitEditorChange(next) {
                        if selectedTrack == .music { clearTimelineSelection() }
                        refreshPreview()
                    }
                } label: { Image(systemName: "trash") }
                    .accessibilityLabel(AppString.removeBackgroundMusic.localized)
            }
        }.buttonStyle(.borderless)
    }

    func managedTrackTargets(_ ids: [TrackKind]) -> [TimelineManagedTrackTarget] {
        ensureTimelineReadCache()
        return ids.compactMap { id in
            switch id {
            case .overlay(let id): return .overlay(id)
            case .pip(let id): return .pip(id)
            case .cue(let id): return timelineReadCache.compoundAudioRows[id] == nil ? .cue(id) : .compoundAudio(id)
            case .music: return nil
            }
        }
    }

    func managedTrackState(_ ids: [TrackKind]) -> TimelineManagedTrackState {
        var locked = 0, hidden = 0, count = 0
        for target in managedTrackTargets(ids) {
            switch target {
            case .compoundAudio(let group):
                // 접힌 병합 그룹의 모든 연결 소리를 함께 읽습니다(별도 분리 음원 제외).
                if let state = timelineReadCache.compoundAudioStates[group] {
                    count += state.count; locked += state.lockedCount; hidden += state.hiddenCount
                }
            case .overlay(let id):
                count += 1
                if isTrackLocked(.overlay(id)) { locked += 1 }
                if isTrackHidden(.overlay(id)) { hidden += 1 }
            case .pip(let id):
                count += 1
                if isTrackLocked(.pip(id)) { locked += 1 }
                if isTrackHidden(.pip(id)) { hidden += 1 }
            case .cue(let id):
                count += 1
                if isTrackLocked(.cue(id)) { locked += 1 }
                if isTrackHidden(.cue(id)) { hidden += 1 }
            }
        }
        return TimelineManagedTrackState(count: count, lockedCount: locked, hiddenCount: hidden)
    }

    func changeManagedTrackState(_ ids: [TrackKind], property: TimelineManagedTrackProperty, enabled: Bool) {
        guard !timelineHeaderInteractionBlocked,
              let next = project.applyingTimelineTrackState(managedTrackTargets(ids), property: property, enabled: enabled) else { return }
        pausePlayback()
        if commitEditorChange(next), property == .hidden { refreshPreview() }
    }

    func toggleManagedTrackLock(_ id: TrackKind) {
        changeManagedTrackState([id], property: .locked, enabled: !managedTrackState([id]).allLocked)
    }

    func toggleManagedTrackVisibility(_ id: TrackKind) {
        changeManagedTrackState([id], property: .hidden, enabled: !managedTrackState([id]).allHidden)
    }

    @ViewBuilder
    func managedLaneStateMenu(_ row: StudioLane) -> some View {
        let ids = row.clips.map(\.id)
        let state = managedTrackState(ids)
        if state.count > 0 {
            Section(AppString.trackControls.localized) {
                Button { changeManagedTrackState(ids, property: .locked, enabled: !state.allLocked) } label: {
                    Label(state.allLocked ? AppString.unlockTrack.localized : AppString.lockTrack.localized,
                          systemImage: state.allLocked ? "lock.open" : "lock")
                }
                Button { changeManagedTrackState(ids, property: .hidden, enabled: !state.allHidden) } label: {
                    Label(isAudioLane(row.id) ? (state.allHidden ? AppString.unmuteTrack.localized : AppString.muteTrack.localized) :
                              (state.allHidden ? AppString.showTrackContent.localized : AppString.hideTrackContent.localized),
                          systemImage: isAudioLane(row.id) ? "speaker.wave.2" : "eye")
                }.disabled(!state.canChangeVisibility)
            }
        }
    }

    func moveTextToTimelineRow(_ id: UUID, rowID: UUID?) {
        var updated = project
        guard updated.moveTextOverlay(id: id, toRow: rowID) else { return }
        pushUndo()
        project = updated
        persist()
    }

    func insertTextTimelineRow(_ id: UUID, before row: TrackKind?) {
        var updated = project
        guard updated.insertTextTimelineRow(id: id, before: row?.storageID,
                                            orderedRows: studioLanes.map { $0.id.storageID }) else { return }
        pushUndo()
        project = updated
        persist()
    }

    func duplicateManagedTrack(_ id: TrackKind) {
        switch id {
        case .overlay(let id):
            if let item = project.canvasOverlays.first(where: { $0.id == id }) { duplicateContextualOverlay(item) }
        case .pip(let id):
            if let layer = project.videoLayers?.first(where: { $0.id == id }) { duplicateContextualPIP(layer) }
        case .cue(let id):
            if let cue = audioCue(id: id) { duplicateAudioCue(cue) }
        case .music: break
        }
    }

    func deleteManagedTrack(_ id: TrackKind) {
        switch id {
        case .overlay(let id):
            if let item = project.canvasOverlays.first(where: { $0.id == id }) { deleteContextualOverlay(item) }
        case .pip(let id):
            if let layer = project.videoLayers?.first(where: { $0.id == id }) { deleteContextualPIP(layer) }
        case .cue(let id):
            if !project.isLinkedOriginalAudio(id), let cue = audioCue(id: id) { deleteAudioCue(cue) }
        case .music: break
        }
    }
}

struct TimelineMainSegment: Identifiable {
    let clip: EditClip
    let start: Double
    var id: UUID { clip.id }
}

// 프로젝트는 놓는 순간에만 변경하고, 이동 중에는 순서 및 연결 음성의 표시 좌표만 계산합니다.
struct TimelineMainLaneEntry: Identifiable {
    let id: UUID
    let members: [TimelineMainSegment]
    let collapsed: Bool
}

struct TimelineMainReorderPlan {
    let source: Int
    let sourceEnd: Int
    let target: Int
    let duration: Double
    let delta: Double

    var movingRange: ClosedRange<Int> { source...sourceEnd }

    // 연결된 복합 클립은 단일 이동 단위로 취급한다. 일반 탐색은 이진 검색 유지.
    static func make(segments: [TimelineMainSegment], source: Int, delta: Double, internalGroup: UUID? = nil) -> Self? {
        guard segments.indices.contains(source), delta.isFinite else { return nil }
        func groupRange(_ index: Int) -> ClosedRange<Int> {
            guard let group = segments[index].clip.compoundGroupID else { return index...index }
            var lower = index, upper = index
            while lower > 0 && segments[lower - 1].clip.compoundGroupID == group { lower -= 1 }
            while upper + 1 < segments.count && segments[upper + 1].clip.compoundGroupID == group { upper += 1 }
            return lower...upper
        }
        func unit(_ index: Int) -> ClosedRange<Int> {
            if let internalGroup, segments[index].clip.compoundGroupID == internalGroup { return index...index }
            return groupRange(index)
        }
        let range = unit(source)
        let first = segments[range.lowerBound], last = segments[range.upperBound]
        let length = last.start + last.clip.duration - first.start
        let center = first.start + length / 2 + delta
        var low = 0, high = segments.count
        while low < high {
            let mid = (low + high) / 2
            let other = unit(mid)
            let start = segments[other.lowerBound].start
            let end = segments[other.upperBound].start + segments[other.upperBound].clip.duration
            if (start + end) / 2 < center { low = other.upperBound + 1 }
            else { high = other.lowerBound }
        }
        let count = range.count
        var target = min(segments.count - count, max(0, low - (low > range.upperBound ? count : 0)))
        if let internalGroup, segments[source].clip.compoundGroupID == internalGroup {
            let bounds = groupRange(source)
            target = min(bounds.upperBound,max(bounds.lowerBound,target))
        }
        return Self(source: range.lowerBound, sourceEnd: range.upperBound, target: target, duration: length, delta: delta)
    }

    func offset(index: Int) -> Double {
        if movingRange.contains(index) { return delta }
        if target < source, (target..<source).contains(index) { return duration }
        if target > source, (sourceEnd+1...target+movingRange.count-1).contains(index) { return -duration }
        return 0
    }

    var neighborShift: Double { target < source ? duration : target > source ? -duration : 0 }
}


// 선택한 트랙과 도구는 일반 편집 화면의 크기를 결정하지 않습니다.
enum EditorStandardPanelLayout {
    enum Mode: Equatable {
        case navigation, inspectorCollapsed, inspectorExpanded, trackEditing
    }

    static func toolHeight(available: CGFloat, mode: Mode = .trackEditing) -> CGFloat {
        let target: CGFloat
        switch mode {
        case .navigation: target = EditorPlatformUI.control(58, 66)
        case .inspectorCollapsed: target = EditorPlatformUI.control(88, 96)
        case .inspectorExpanded: target = EditorPlatformUI.control(136, 152)
        case .trackEditing: target = EditorPlatformUI.control(145, 165)
        }
        guard available.isFinite, available > 0 else { return target }
        // 작은 화면에서만 높이를 제한하고 넘치는 도구는 내부 스크롤로 제공합니다.
        return min(target, max(76, available * 0.30))
    }

    static func timelineHeight(available: CGFloat, hasAdditionalTracks: Bool, hasAudioTracks: Bool,
                               storedHeight: CGFloat?, focused: Bool, translation: CGFloat = 0,
                               mode: Mode = .trackEditing) -> CGFloat {
        guard available.isFinite, available > 0 else { return 0 }
        let minimum = min(available * 0.28, hasAdditionalTracks ? 196 : 158)
        // 도구 패널과 상단/재생 컨트롤 및 최소 미리보기 공간을 남깁니다.
        let remaining = max(minimum, available - toolHeight(available: available, mode: mode) - 168)
        let maximum = max(minimum, min(remaining, available * (focused ? 0.72 : 0.60)))
        let preferred = available * (hasAudioTracks ? 0.40 : 0.36)
        let fallback = min(maximum, max(minimum, preferred))
        let base = focused ? maximum : (storedHeight.flatMap { $0.isFinite ? $0 : nil } ?? fallback)
        return min(maximum, max(minimum, base - (translation.isFinite ? translation : 0)))
    }
}

 
// Heights describe the usable area AFTER the project header and splitter handles.
// In portrait the preview region includes the playback controls.
enum EditorAdaptiveLayout {
    @MainActor static var workspaceTransportButtonHeight: CGFloat { EditorPlatformUI.isDesktop || EditorPlatformUI.isTablet ? 48 : 44 }
    @MainActor static var transportHeight: CGFloat { workspaceTransportButtonHeight }
    @MainActor static var compactTransportHeight: CGFloat { workspaceTransportButtonHeight }
    static let compactTimelineHeaderHeight: CGFloat = 44
    static let compactTimelineRulerHeight: CGFloat = 22
    static let compactTimelineTopPadding: CGFloat = 3
    // 좁은 분할 창과 키보드가 열린 세로 iPhone은 넓은 화면으로 오인하지 않습니다.
    static func isLandscape(_ size: CGSize) -> Bool {
        size.width >= 560 && size.width > size.height
    }
    static func usesFullWidthTimeline(_ size: CGSize, desktop: Bool = false, tablet: Bool = false) -> Bool {
        guard size.width.isFinite, size.height.isFinite else { return false }
        if desktop && size.width >= 900 && size.height >= 500 { return true }
        if tablet && size.width >= 800 && size.height >= 600 { return true }
        // 일반 편집의 iPad 세로/분할 창도 가용 높이가 충분하면 전폭 타임라인을 사용합니다.
        return (size.width >= 960 && size.height >= 560) ||
               (size.width >= 768 && size.height >= 740)
    }

    static func usesWideInspector(_ size: CGSize, desktop: Bool = false, tablet: Bool = false) -> Bool {
        guard size.width.isFinite, size.height.isFinite else { return false }
        if desktop { return size.width >= 900 && size.height >= 440 }
        if tablet { return size.width >= 900 && size.height >= 500 }
        return size.width >= 960 && size.height >= 500
    }
}

// 키보드 프레임 이동은 고정 30fps가 아니라 현재 합성 프레임 간격을 사용합니다.
enum TimelineKeyboardPolicy {
    static func steppedTime(_ time: Double, direction: Double, frameDuration: Double, bounds: ClosedRange<Double>) -> Double {
        let step = frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30
        let position = time.isFinite ? time : bounds.lowerBound
        return min(bounds.upperBound, max(bounds.lowerBound, position + direction * step))
    }
}

// 일반 작업 공간의 재생 버튼은 좌우 동일 폭으로 배치합니다.
// 실제 가용 폭을 기준으로 전체 보기 및 프레임 단위 확대를 계산합니다.
// 프로젝트별 UI 상태: 수동 배율과 전체 보기 모드를 구분합니다.
struct EditorTimelineZoomPreference: Codable, Equatable {
    let zoom: Double
    let fitActive: Bool

    var validated: Self? {
        guard zoom.isFinite, zoom >= 0.000000001, zoom <= Double(TimelineZoomLayout.maximum) else { return nil }
        return self
    }
}

enum TimelineZoomLayout {
    static let maximum: CGFloat = 32
    static func minimum(duration: Double, width: CGFloat) -> CGFloat {
        guard duration.isFinite, duration > 0, width.isFinite, width > 0 else { return 0.1 }
        return min(maximum, max(0.000000001, min(0.1, width * 0.92 / (60 * CGFloat(duration)))))
    }
    static func fit(duration: Double, width: CGFloat) -> CGFloat {
        guard duration.isFinite, duration > 0, width.isFinite, width > 0 else { return 1 }
        return min(maximum, max(minimum(duration: duration, width: width), width * 0.92 / (60 * CGFloat(duration))))
    }
    // 첫 GeometryReader 패스부터 실제 폭 기준으로 배율/중심을 결정합니다.
    static func resolvedZoom(duration: Double, width: CGFloat, requested: CGFloat, fitActive: Bool) -> CGFloat {
        guard width.isFinite, width > 0 else { return requested }
        if fitActive { return fit(duration: duration, width: width) }
        return min(maximum, max(minimum(duration: duration, width: width), requested))
    }
    static func fits(duration: Double, width: CGFloat, zoom: CGFloat) -> Bool {
        duration.isFinite && duration > 0 && width.isFinite && width > 0 && zoom.isFinite && zoom > 0 &&
            CGFloat(duration) * 60 * zoom <= width + 0.000001
    }
    static func center(playhead: Double, offset: Double, duration: Double, width: CGFloat, zoom: CGFloat,
                       overviewPinned: Bool = true) -> Double {
        guard width > 0, zoom > 0, duration.isFinite, duration > 0 else { return playhead + offset }
        if overviewPinned && fits(duration: duration, width: width, zoom: zoom) { return duration / 2 }
        return min(duration, max(0, playhead + offset))
    }

    // 전체가 보이는 첫 화면에서도 기존 스크럽 방향/배율을 유지합니다.
    // 시작 시의 중심과 커서 차이를 보존하여 첫 드래그에서 화면이 갑자기 뛰지 않게 합니다.
    // 커서가 끝에 도달하면 남은 이동으로 중심을 경계까지 가져올 수 있습니다.
    static func fittedDragCenter(initialCenter: Double, initialPlayhead: Double, target: Double,
                                 translation: CGFloat, pps: CGFloat, duration: Double) -> Double {
        guard pps.isFinite, pps > 0, translation.isFinite, duration.isFinite, duration > 0 else { return initialCenter }
        let raw = initialPlayhead - Double(translation / pps)
        let position = raw < 0 || raw > duration ? raw : target
        return min(duration, max(0, initialCenter + position - initialPlayhead))
    }
    static func tickInterval(pps: CGFloat) -> Double {
        guard pps.isFinite, pps > 0 else { return 1 }
        let desired = Double(48 / pps)
        let power = pow(10.0, floor(log10(desired)))
        for step in [1.0, 2.0, 5.0, 10.0] where step * power >= desired { return step * power }
        return 10 * power
    }
}

struct EditorCenteredTransportLayout {
    let centerWidth: CGFloat
    let sideWidth: CGFloat
    let historyButtonWidth: CGFloat
    let transportButtonWidth: CGFloat
    let showsQuickZoom: Bool

    init(width: CGFloat, precision: Bool, preferredButtonWidth: CGFloat = 44) {
        let available = max(0, width.isFinite ? width : 0)
        let preferred = max(0, preferredButtonWidth.isFinite ? preferredButtonWidth : 44)
        let count: CGFloat = precision ? 3 : 1
        // 좁은 작업 영역에서 중앙 그룹만 우선 차지하지 않도록 동일 비율로 축소합니다.
        let unit = min(preferred, available / (count + 4))
        centerWidth = count * unit
        sideWidth = max(0, (available - centerWidth) / 2)
        historyButtonWidth = min(preferred, sideWidth / 2)
        transportButtonWidth = unit
        showsQuickZoom = preferred > 0 && sideWidth >= preferred * 2
    }
}

struct EditorWorkspaceWidths: Equatable {
    let total: CGFloat
    let preview: CGFloat
    let minPreview: CGFloat
    let minEditor: CGFloat
    var editor: CGFloat { max(0, total - preview) }

    static func make(available: CGFloat, previewFraction: Double) -> Self {
        let total = max(0, (available.isFinite ? available : 0) - EditorWorkspaceHeights.handleHeight)
        let factor = min(1, total / 476)
        let minimumPreview = 160 * factor, minimumEditor = 316 * factor
        let fraction = previewFraction.isFinite ? min(1, max(0, previewFraction)) : 0.44
        let preview = min(max(minimumPreview, total - minimumEditor), max(minimumPreview, total * CGFloat(fraction)))
        return Self(total: total, preview: preview, minPreview: minimumPreview, minEditor: minimumEditor)
    }

    func moving(by delta: CGFloat) -> Self {
        let next = min(max(minPreview, total - minEditor), max(minPreview, preview + (delta.isFinite ? delta : 0)))
        return Self(total: total, preview: next, minPreview: minPreview, minEditor: minEditor)
    }
}

struct EditorWorkspaceHeights: Equatable {
    static let handleHeight: CGFloat = 12
    static let compactHandleHeight: CGFloat = 20
    let total: CGFloat
    let preview: CGFloat
    let work: CGFloat
    let minPreview: CGFloat
    let minTimeline: CGFloat
    let minWork: CGFloat
    var timeline: CGFloat { max(0, total - preview - work) }

    private static func make(available: CGFloat, landscape: Bool, previewFraction: Double, workFraction: Double) -> Self {
        let total = max(0, (available.isFinite ? available : 0) - handleHeight * (landscape ? 1 : 2))
        let targetPreview: CGFloat = landscape ? 0 : 116
        let targetTimeline: CGFloat = 132
        let targetWork: CGFloat = 110
        let factor = min(1, total / (targetPreview + targetTimeline + targetWork))
        let minPreview = targetPreview * factor
        let minTimeline = targetTimeline * factor
        let minWork = targetWork * factor
        let workRatio = workFraction.isFinite ? min(1, max(0, workFraction)) : (landscape ? 0.36 : 0.28)
        let previewRatio = previewFraction.isFinite ? min(1, max(0, previewFraction)) : 0.40
        let work = min(max(minWork, total - minTimeline - minPreview), max(minWork, total * CGFloat(workRatio)))
        let preview = landscape ? 0 : min(max(minPreview, total - work - minTimeline), max(minPreview, total * CGFloat(previewRatio)))
        return Self(total: total, preview: preview, work: work, minPreview: minPreview, minTimeline: minTimeline, minWork: minWork)
    }

    static func portrait(available: CGFloat, previewFraction: Double, workFraction: Double) -> Self {
        make(available: available, landscape: false, previewFraction: previewFraction, workFraction: workFraction)
    }
    static func landscape(available: CGFloat, workFraction: Double,
                          mainLaneHeight: CGFloat = 56, hasTransitions: Bool = false) -> Self {
        // 트랙을 제외한 고정 UI 비용을 먼저 빼고 실제 한 행의 공간을 보호합니다.
        let total = max(0, (available.isFinite ? available : 0) - compactHandleHeight)
        let chrome = EditorAdaptiveLayout.compactTimelineHeaderHeight +
            EditorAdaptiveLayout.compactTimelineRulerHeight + EditorAdaptiveLayout.compactTimelineTopPadding
        let lane = mainLaneHeight.isFinite ? max(1, mainLaneHeight) : 56
        let rowTarget = chrome + lane
        // 일반 도구는 한 줄. 극히 낮은 창에서는 가능한 범위 내에서 트랙을 우선합니다.
        let minWork = min(EditorPlatformUI.control(58, 66), max(0, total - rowTarget))
        let minTimeline = min(total - minWork, rowTarget + (hasTransitions ? 40 : 0))
        let ratio = workFraction.isFinite ? min(1, max(0, workFraction)) : 0.25
        let work = min(total - minTimeline, max(minWork, total * CGFloat(ratio)))
        return Self(total: total, preview: 0, work: work, minPreview: 0,
                    minTimeline: minTimeline, minWork: minWork)
    }

    // 실제 UI 순서: 재생 / 도구 / 타임라인. 기본 메뉴는 한 행으로 잠그고 상세 조절만 크기를 바꿉니다.
    static func streamlined(available: CGFloat, landscape: Bool, quick: Bool, previewFraction: Double,
                            workFraction: Double, mainLaneHeight: CGFloat, hasTransitions: Bool) -> Self {
        let lower = quick ? 0 : (landscape ? compactHandleHeight : handleHeight)
        let upper = landscape ? 0 : handleHeight
        let total = max(0, (available.isFinite ? available : 0) - lower - upper)
        let lane = mainLaneHeight.isFinite ? max(1, mainLaneHeight) : 56
        let row = EditorAdaptiveLayout.compactTimelineRulerHeight + EditorAdaptiveLayout.compactTimelineTopPadding + lane
        let minTimeline = min(total, row)
        let remaining = max(0, total - minTimeline)
        let minWork = min(quick ? EditorToolbarMetrics.rowHeight : EditorPlatformUI.control(100, 116), remaining)
        let minPreview: CGFloat = landscape ? 0 : min(116, max(0, remaining - minWork))
        let targetTimeline = min(max(0, total - minWork - minPreview), minTimeline + (hasTransitions ? 40 : 0))
        let workRatio = workFraction.isFinite ? min(1, max(0, workFraction)) : 0.25
        let previewRatio = previewFraction.isFinite ? min(1, max(0, previewFraction)) : 0.4
        let work = quick ? minWork : min(max(minWork, total - targetTimeline - minPreview), max(minWork, total * CGFloat(workRatio)))
        let preview: CGFloat = landscape ? 0 : min(max(minPreview, total - work - targetTimeline), max(minPreview, total * CGFloat(previewRatio)))
        return Self(total: total, preview: preview, work: work, minPreview: minPreview,
                    minTimeline: targetTimeline, minWork: minWork)
    }

    func movingUpper(by delta: CGFloat) -> Self {
        let next = min(max(minPreview, total - work - minTimeline), max(minPreview, preview + (delta.isFinite ? delta : 0)))
        return Self(total: total, preview: next, work: work, minPreview: minPreview, minTimeline: minTimeline, minWork: minWork)
    }

    func movingLower(by delta: CGFloat) -> Self {
        let next = min(max(minWork, total - preview - minTimeline), max(minWork, work - (delta.isFinite ? delta : 0)))
        return Self(total: total, preview: preview, work: next, minPreview: minPreview, minTimeline: minTimeline, minWork: minWork)
    }
}

struct EditorWorkspaceResizeHandle: View {
    @Environment(\.locale) private var frameDisplayLocale
    let label: String
    var vertical = false
    var compact = false
    var body: some View {
        let _ = frameDisplayLocale
        ZStack {
            AppTheme.surface
            Capsule().fill(AppTheme.secondaryText.opacity(0.75))
                .frame(width: vertical ? 4 : 36, height: vertical ? 36 : 3)
        }
        .frame(maxWidth: .infinity, maxHeight: vertical ? .infinity : nil)
        .frame(width: vertical ? EditorWorkspaceHeights.handleHeight : nil,
               height: vertical ? nil : (compact ? EditorWorkspaceHeights.compactHandleHeight : EditorWorkspaceHeights.handleHeight))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FrameLocalization.text(label))
        .accessibilityHint(AppString.dragValueToResizeDoubleTapToRestoreDefaultSize.format( FrameLocalization.text(vertical ? AppString.leftAndRight.rawValue : AppString.upAndDown.rawValue)))
    }
}


// 하나의 UIKit 브리지가 같은 스크롤 뷰의 홀드/가로 팬을 소유합니다.
// 홀드 인식에 성공하면 가로 팬은 실패하고, 즉시 스와이프는 홀드의 이동 허용량을 넘겨
// 일반 스크롤/탐색/트림으로 처리됩니다. 두 인식기가 별도 상태로 경쟁하지 않습니다.
struct TimelineTrackHeaderFramesKey: PreferenceKey {
    static let defaultValue: [TrackKind: CGRect] = [:]
    static func reduce(value: inout [TrackKind: CGRect], nextValue: () -> [TrackKind: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

struct TimelineTextClipFramesKey: PreferenceKey {
    static let defaultValue: [TrackKind: CGRect] = [:]
    static func reduce(value: inout [TrackKind: CGRect], nextValue: () -> [TrackKind: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

#if targetEnvironment(macCatalyst)
struct MacTimelineScrollHandlers {
    let canBegin: () -> Bool
    let begin: (Bool) -> Bool
    let change: (CGFloat, Bool) -> Void
    let finish: (Bool) -> Void
}
#endif

struct TimelineTrackHeaderHoldBridge: UIViewRepresentable {
    let labelWidth: CGFloat
    let canBegin: (CGPoint) -> Bool
    let isActive: () -> Bool
    let onBegin: (CGPoint) -> Bool
    let onChange: (TimelineHoldMovement) -> Void
    let onFinish: (TimelineHoldMovement, Bool) -> Void
    let canStart: (CGPoint) -> Bool
    let allowsEdgeScroll: () -> Bool
    let canBeginPan: () -> Bool
    let onPanBegin: (CGPoint) -> Bool
    let onPanChange: (CGFloat, CGFloat, Double, CGFloat) -> Void
    let onPanFinish: (CGFloat, CGFloat, Double, Bool) -> Void
    #if targetEnvironment(macCatalyst)
    var macScroll: MacTimelineScrollHandlers? = nil
    var snapModifierChanged: (Bool) -> Void = { _ in }
    #endif

    static func canStartReorder(_ translation: CGPoint) -> Bool {
        translation.x.isFinite && translation.y.isFinite &&
            abs(translation.y) >= 6 && abs(translation.y) > abs(translation.x)
    }

    nonisolated static func edgeStep(y: CGFloat, height: CGFloat) -> CGFloat {
        guard y.isFinite, height.isFinite, height > 0 else { return 0 }
        let band = min(48, height / 3)
        if y < band { return -min(8, max(0, (band-y)/band*8)) }
        if y > height-band { return min(8, max(0, (y-height+band)/band*8)) }
        return 0
    }

    final class Probe: UIView {
        var onAttach: ((Probe) -> Void)?
        override func didMoveToSuperview() { super.didMoveToSuperview(); onAttach?(self) }
        override func didMoveToWindow() { super.didMoveToWindow(); onAttach?(self) }
        override func layoutSubviews() { super.layoutSubviews(); onAttach?(self) }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var configuration: TimelineTrackHeaderHoldBridge
        weak var probe: Probe?
        weak var scrollView: UIScrollView?
        private var started = false
        private var moved = false
        private var anchor = CGPoint.zero
        private var startOffset: CGFloat = 0
        private var latest = CGPoint.zero
        private var holdStartPoint = CGPoint.zero
        private var panStartPoint = CGPoint.zero
        private var panStarted = false
        private var lastPanTranslation: CGFloat = 0
        private var panWasEnabled = true
        private var displayLink: CADisplayLink?
        private lazy var hold: UILongPressGestureRecognizer = {
            let value = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
            value.minimumPressDuration = 0.30
            value.allowableMovement = 10
            value.numberOfTouchesRequired = 1
            value.cancelsTouchesInView = true
            value.delegate = self
            return value
        }()
        private lazy var horizontalPan: UIPanGestureRecognizer = {
            let value = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            value.minimumNumberOfTouches = 1
            value.maximumNumberOfTouches = 1
            value.cancelsTouchesInView = true
            value.delegate = self
            // 즉시 드래그는 허용 이동량을 넘으면 hold가 실패합니다. 인식된 hold는
            // 손가락을 떼기 전까지 이 가로 팬이 탐색/트림을 시작할 수 없습니다.
            value.require(toFail: self.hold)
            return value
        }()

        #if targetEnvironment(macCatalyst)
        private var wheelStarted = false
        private var wheelZoom = false
        private var wheelVertical = false
        private lazy var wheelPan: UIPanGestureRecognizer = {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handleWheel(_:)))
            recognizer.allowedTouchTypes = []
            recognizer.allowedScrollTypesMask = .all
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            return recognizer
        }()
        #endif

        init(_ configuration: TimelineTrackHeaderHoldBridge) { self.configuration = configuration }

        func attach(from probe: Probe) {
            guard probe.window != nil else { detach(); return }
            self.probe = probe
            var ancestor = probe.superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    guard scrollView !== scroll else { return }
                    detach(); self.probe = probe; scrollView = scroll
                    scroll.addGestureRecognizer(hold)
                    scroll.addGestureRecognizer(horizontalPan)
                    #if targetEnvironment(macCatalyst)
                    scroll.addGestureRecognizer(wheelPan)
                    #endif
                    scroll.isDirectionalLockEnabled = true
                    return
                }
                ancestor = view.superview
            }
        }

        func detach() {
            if started { finishHold(cancelled: true) }
            if panStarted {
                panStarted = false
                configuration.onPanFinish(lastPanTranslation, 0, CACurrentMediaTime(), true)
            }
            displayLink?.invalidate(); displayLink = nil
            #if targetEnvironment(macCatalyst)
            if wheelStarted {
                wheelStarted = false
                configuration.macScroll?.finish(wheelZoom)
            }
            configuration.snapModifierChanged(false)
            scrollView?.removeGestureRecognizer(wheelPan)
            #endif
            scrollView?.removeGestureRecognizer(horizontalPan)
            scrollView?.removeGestureRecognizer(hold)
            scrollView = nil; probe = nil
            lastPanTranslation = 0
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let probe, let scrollView, probe.window != nil,
                  scrollView.bounds.contains(touch.location(in: scrollView)) else { return false }
            // 두 인식기는 명시적으로 content 좌상단에 둔 동일한 probe를 사용합니다.
            let point = touch.location(in: probe)
            if gestureRecognizer === hold {
                holdStartPoint = point
                // Mouse/trackpad button drag has an intentional press; a touch still has
                // the original 300ms hold so native vertical scrolling stays responsive.
                hold.minimumPressDuration = touch.type == .indirectPointer ? 0.12 : 0.30
                return !panStarted && configuration.canBegin(point)
            }
            panStartPoint = point
            let viewportX = touch.location(in: scrollView).x - scrollView.bounds.minX
            return !started && viewportX >= configuration.labelWidth && viewportX <= scrollView.bounds.width
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let scrollView, probe != nil else { return false }
            #if targetEnvironment(macCatalyst)
            if gestureRecognizer === wheelPan {
                guard !started, !panStarted, configuration.macScroll?.canBegin() == true else { return false }
                let point = wheelPan.location(in: scrollView)
                let x = point.x - scrollView.bounds.minX
                guard x >= configuration.labelWidth, x <= scrollView.bounds.width else { return false }
                let velocity = wheelPan.velocity(in: scrollView)
                let translation = wheelPan.translation(in: scrollView)
                let direction = velocity == .zero ? translation : velocity
                let flags = wheelPan.modifierFlags
                wheelZoom = flags.contains(.command)
                wheelVertical = abs(direction.y) >= abs(direction.x)
                // Unmodified vertical wheel remains native track scrolling.
                return wheelZoom || flags.contains(.shift) || !wheelVertical
            }
            #endif
            if gestureRecognizer === hold {
                let nativePan = scrollView.panGestureRecognizer
                return !panStarted && nativePan.state != .began && nativePan.state != .changed &&
                    configuration.canBegin(holdStartPoint)
            }
            guard !started, hold.state != .began, hold.state != .changed, configuration.canBeginPan() else { return false }
            let velocity = horizontalPan.velocity(in: scrollView)
            let translation = horizontalPan.translation(in: scrollView)
            let direction = velocity == .zero ? translation : velocity
            return TimelineWorkspaceMath.prefersHorizontalPan(dx: direction.x, dy: direction.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // 네이티브 세로 스크롤은 홀드가 성립하기 전까지 지연시키지 않습니다.
            // 행의 탭/더블 탭도 실제 이동 여부를 별도로 검사합니다.
            #if targetEnvironment(macCatalyst)
            if gestureRecognizer === wheelPan || otherGestureRecognizer === wheelPan { return false }
            #endif
            if otherGestureRecognizer === hold || otherGestureRecognizer === horizontalPan { return false }
            if otherGestureRecognizer === scrollView?.panGestureRecognizer { return true }
            return !(otherGestureRecognizer is UIPinchGestureRecognizer)
        }

        private var movement: TimelineHoldMovement {
            TimelineHoldMovement(finger: CGPoint(x: latest.x-anchor.x, y: latest.y-anchor.y),
                                 scrollDelta: (scrollView?.contentOffset.y ?? startOffset)-startOffset,
                                 viewportPosition: latest)
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard started, let scroll = scrollView else { return }
            guard configuration.isActive() else { finishHold(cancelled: true); return }
            guard moved, configuration.allowsEdgeScroll() else { return }
            let y = latest.y
            let step = TimelineTrackHeaderHoldBridge.edgeStep(y: y, height: scroll.bounds.height) * CGFloat(link.duration * 60)
            let low = -scroll.adjustedContentInset.top
            let high = max(low, scroll.contentSize.height-scroll.bounds.height+scroll.adjustedContentInset.bottom)
            let next = min(high, max(low, scroll.contentOffset.y + step))
            if abs(next-scroll.contentOffset.y) > 0.01 {
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: next), animated: false)
                configuration.onChange(movement)
            }
        }

        private func finishHold(cancelled: Bool) {
            guard started else { return }
            let delta = moved ? movement : TimelineHoldMovement(finger: .zero, scrollDelta: 0)
            started = false
            displayLink?.invalidate(); displayLink = nil
            scrollView?.panGestureRecognizer.isEnabled = panWasEnabled
            configuration.onFinish(delta, cancelled)
            #if targetEnvironment(macCatalyst)
            configuration.snapModifierChanged(false)
            #endif
        }

        @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
            #if targetEnvironment(macCatalyst)
            configuration.snapModifierChanged(recognizer.modifierFlags.contains(.alternate))
            #endif
            // 창 좌표 대신 회전/분할 창에서도 일정한 스크롤뷰 화면 좌표를 사용합니다.
            // bounds 원점을 빼서 세로 자동 스크롤이 손가락 변위에 섞이지 않게 합니다.
            if let scroll = scrollView {
                let point = recognizer.location(in: scroll)
                latest = CGPoint(x: point.x - scroll.bounds.minX, y: point.y - scroll.bounds.minY)
            }
            switch recognizer.state {
            case .began:
                guard !panStarted, let scroll = scrollView,
                      configuration.onBegin(holdStartPoint) else { return }
                started = true; moved = false; anchor = latest; startOffset = scroll.contentOffset.y
                // 스크롤 뷰 자체를 잠그면 그 안의 인식기도 취소됩니다. 세로 팬만 중지합니다.
                panWasEnabled = scroll.panGestureRecognizer.isEnabled
                scroll.panGestureRecognizer.isEnabled = false
                let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
                link.add(to: .main, forMode: .common); displayLink = link
            case .changed:
                guard started else { return }
                if !configuration.isActive() { finishHold(cancelled: true); return }
                // 스크롤 오프셋 변화가 의도하지 않은 세로 방향 선택을 만들지 않게 합니다.
                if !moved { moved = configuration.canStart(movement.finger) }
                if moved { configuration.onChange(movement) }
            case .ended, .cancelled, .failed:
                if started && !moved && recognizer.state == .ended {
                    moved = configuration.canStart(movement.finger)
                }
                finishHold(cancelled: recognizer.state != .ended)
            default: break
            }
        }

        #if targetEnvironment(macCatalyst)
        @objc private func handleWheel(_ recognizer: UIPanGestureRecognizer) {
            guard let scrollView, let handlers = configuration.macScroll else { return }
            configuration.snapModifierChanged(recognizer.modifierFlags.contains(.alternate))
            defer { if !wheelStarted { configuration.snapModifierChanged(false) } }
            let translation = recognizer.translation(in: scrollView)
            let delta = wheelVertical ? translation.y : translation.x
            switch recognizer.state {
            case .began:
                wheelStarted = handlers.begin(wheelZoom)
                if wheelStarted { handlers.change(delta, wheelZoom) }
            case .changed:
                if wheelStarted { handlers.change(delta, wheelZoom) }
            case .ended, .cancelled, .failed:
                guard wheelStarted else { return }
                wheelStarted = false
                if recognizer.state == .ended { handlers.change(delta, wheelZoom) }
                handlers.finish(wheelZoom)
            default: break
            }
        }
        #endif

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let scrollView else { return }
            #if targetEnvironment(macCatalyst)
            configuration.snapModifierChanged(recognizer.modifierFlags.contains(.alternate))
            defer { if !panStarted { configuration.snapModifierChanged(false) } }
            #endif
            let translation = recognizer.translation(in: scrollView).x
            let velocity = recognizer.velocity(in: scrollView).x
            let sampleTime = CACurrentMediaTime()
            // 화면의 실제 손가락 위치는 시간축 이동·콘텐츠 좌표 변화와 독립적입니다.
            let viewportX = recognizer.location(in: scrollView).x - scrollView.bounds.minX - configuration.labelWidth
            switch recognizer.state {
            case .began:
                guard !started else { return }
                panStarted = configuration.onPanBegin(panStartPoint)
                lastPanTranslation = translation
                if panStarted { configuration.onPanChange(translation, velocity, sampleTime, viewportX) }
            case .changed:
                guard panStarted else { return }
                lastPanTranslation = translation
                configuration.onPanChange(translation, velocity, sampleTime, viewportX)
            case .ended, .cancelled, .failed:
                guard panStarted else { return }
                panStarted = false
                let cancelled = recognizer.state != .ended
                configuration.onPanFinish(cancelled ? lastPanTranslation : translation, velocity, sampleTime, cancelled)
                lastPanTranslation = 0
            default: break
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Probe {
        let view = Probe(); view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        view.onAttach = { [weak coordinator] probe in coordinator?.attach(from: probe) }
        return view
    }
    func updateUIView(_ uiView: Probe, context: Context) {
        context.coordinator.configuration = self
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak coordinator, weak uiView] in
            if let uiView, uiView.onAttach != nil { coordinator?.attach(from: uiView) }
        }
    }
    static func dismantleUIView(_ uiView: Probe, coordinator: Coordinator) {
        uiView.onAttach = nil; coordinator.detach()
    }
}

// 가용 창 폭으로 결정합니다. 사용자가 접은 상태를 회전/분할 창에서 임의로 초기화하지 않습니다.
struct TimelineTrackHeaderLayout: Equatable {
    static let expandedWidth: CGFloat = 176
    static let expandedMinimumViewport: CGFloat = 144
    let expanded: Bool
    let width: CGFloat

    init(available: CGFloat, compact: Bool, preference: Bool?) {
        let safe = available.isFinite ? max(0, available) : 0
        expanded = safe >= Self.expandedWidth + Self.expandedMinimumViewport && (preference ?? (safe >= 680))
        width = expanded ? (safe >= 680 ? 220 : Self.expandedWidth) : min(compact ? 78 : 94, max(0, safe - 1))
    }

    static func selectionWidth(headerWidth: CGFloat) -> CGFloat {
        headerWidth >= expandedWidth ? headerWidth - 132 : max(0, headerWidth - 28)
    }
}

#if targetEnvironment(macCatalyst)
// 데스크톱의 세 분할 비율은 기기 로컬 저장값이며 프로젝트/Undo와 독립적이다.
struct MacEditorWorkspace: View {
    let size: CGSize
    @Binding var sidebarFraction: Double
    @Binding var inspectorFraction: Double
    @Binding var timelineFraction: Double
    let transportHeight: CGFloat
    let sidebar: AnyView
    let preview: (CGFloat, CGFloat) -> AnyView
    let inspector: (CGFloat) -> AnyView
    let transport: AnyView
    let timeline: (CGFloat) -> AnyView
    @GestureState private var sidebarDelta: CGFloat = 0
    @GestureState private var inspectorDelta: CGFloat = 0
    @GestureState private var timelineDelta: CGFloat = 0
    private let handle: CGFloat = 12

    private func bounded(_ value: Double, fallback: Double, min lower: Double, max upper: Double) -> Double {
        Swift.min(upper, Swift.max(lower, value.isFinite ? value : fallback))
    }
    var body: some View {
        let width = max(1, size.width - 2 * handle)
        let budget = max(1, size.height - transportHeight - handle)
        let leftBase = width * CGFloat(bounded(sidebarFraction, fallback: 0.17, min: 0.12, max: 0.30))
        let rightBase = width * CGFloat(bounded(inspectorFraction, fallback: 0.27, min: 0.20, max: 0.42))
        let left = min(width * 0.30, max(150, leftBase + sidebarDelta))
        let right = min(width - left - 300, max(240, rightBase - inspectorDelta))
        let middle = max(0, width - left - right)
        let timeBase = budget * CGFloat(bounded(timelineFraction, fallback: 0.38, min: 0.25, max: 0.65))
        let timeHeight = min(budget - 180, max(150, timeBase - timelineDelta))
        let upper = max(0, budget - timeHeight)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar.frame(width: left, height: upper).clipped()
                EditorWorkspaceResizeHandle(label: AppString.resizePreviewAndEditingAreaWidth.rawValue, vertical: true)
                    .frame(width: handle)
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .updating($sidebarDelta) { value, delta, transaction in
                            transaction.disablesAnimations = true; delta = value.translation.width
                        }.onEnded { value in
                            sidebarFraction = Double(min(width * 0.30, max(150, leftBase + value.translation.width)) / width)
                        })
                    .onTapGesture(count: 2) { sidebarFraction = 0.17 }
                    .accessibilityAdjustableAction { direction in
                        sidebarFraction = bounded(sidebarFraction + (direction == .increment ? 0.025 : -0.025), fallback: 0.17, min: 0.12, max: 0.30)
                    }
                    .accessibilityIdentifier("editor.mac.resizeSidebar")
                preview(middle, upper)
                EditorWorkspaceResizeHandle(label: AppString.resizePreviewAndEditingAreaWidth.rawValue, vertical: true)
                    .frame(width: handle)
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .updating($inspectorDelta) { value, delta, transaction in
                            transaction.disablesAnimations = true; delta = value.translation.width
                        }.onEnded { value in
                            inspectorFraction = Double(min(width - left - 300, max(240, rightBase - value.translation.width)) / width)
                        })
                    .onTapGesture(count: 2) { inspectorFraction = 0.27 }
                    .accessibilityAdjustableAction { direction in
                        inspectorFraction = bounded(inspectorFraction + (direction == .increment ? 0.025 : -0.025), fallback: 0.27, min: 0.20, max: 0.42)
                    }
                    .accessibilityIdentifier("editor.mac.resizeInspector")
                inspector(upper).frame(width: right, height: upper).clipped()
            }.frame(height: upper)
            transport
            EditorWorkspaceResizeHandle(label: AppString.resizePreviewAndTimelineHeight.rawValue)
                .frame(height: handle)
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($timelineDelta) { value, delta, transaction in
                        transaction.disablesAnimations = true; delta = value.translation.height
                    }.onEnded { value in
                        timelineFraction = Double(min(budget - 180, max(150, timeBase - value.translation.height)) / budget)
                    })
                .onTapGesture(count: 2) { timelineFraction = 0.38 }
                .accessibilityAdjustableAction { direction in
                    timelineFraction = bounded(timelineFraction + (direction == .increment ? 0.05 : -0.05), fallback: 0.38, min: 0.25, max: 0.65)
                }
                .accessibilityIdentifier("editor.mac.resizeTimeline")
            timeline(timeHeight)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityIdentifier("editor.mac.workspace")
    }
}
#endif
