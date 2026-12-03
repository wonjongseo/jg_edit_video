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
    // 재생 버튼의 탭은 유지하고 세로 드래그만 타임라인 높이에 반영합니다.
    func isAudioLane(_ id: TrackKind) -> Bool {
        switch id {
        case .cue, .music: return true
        default: return false
        }
    }

    func laneHeight(_ lane: StudioLane) -> CGFloat {
        isAudioLane(lane.id) ? (audioLaneHeights[lane.id] ?? timelineDensity).points : trackLaneHeight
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
            previewFraction: timelineFocused ? 0 : workspacePreviewFraction,
            workFraction: timelineFocused ? 0 : workspaceWorkFraction,
            mainLaneHeight: mainTimelineLaneHeight, hasTransitions: false)
    }

    func workspaceLandscapeBase(height: CGFloat) -> EditorWorkspaceHeights {
        EditorWorkspaceHeights.streamlined(available: height, landscape: true, quick: usesSingleRowTools,
            previewFraction: 0, workFraction: timelineFocused ? 0 : workspaceLandscapeWorkFraction,
            mainLaneHeight: mainTimelineLaneHeight, hasTransitions: false)
    }

    // 같은 뷰의 정체성을 유지하고 축/배치만 전환합니다. 프로젝트와 초안은 EditorView가 소유합니다.
    func responsiveWorkspace(size: CGSize) -> some View {
        // 폭이 충분한 iPad/Mac 창은 하단 전폭 타임라인을 사용합니다.
        // 작은 분할 창과 iPhone 가로 화면은 기존 좌우 작업 공간을 유지합니다.
        let landscape = EditorAdaptiveLayout.isLandscape(size) && !EditorAdaptiveLayout.usesFullWidthTimeline(size)
        let axis = landscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return VStack(spacing: 0) {
            topBar.disabled(advancedVisualDraft != nil || textMode)
            GeometryReader { geometry in
                let typing = textMode && textFocused
                let height = max(0, geometry.size.height)
                let transport = min(landscape ? EditorAdaptiveLayout.compactTransportHeight : EditorAdaptiveLayout.transportHeight, height)
                // 재생 컨트롤은 타임라인 쪽에 고정하고 나머지 세 영역만 독립적으로 조절합니다.
                let budget = max(0, height - transport)
                let heights = landscape
                    ? workspaceLandscapeBase(height: budget).movingLower(by: usesSingleRowTools ? 0 : -workspaceLowerTranslation)
                    : workspacePortraitBase(height: budget).movingUpper(by: workspaceUpperTranslation).movingLower(by: usesSingleRowTools ? 0 : -workspaceLowerTranslation)
                let widths = workspaceLandscapeWidths(width: geometry.size.width).moving(by: workspaceSideTranslation)
                let previewHeight = typing ? height * 0.27 : heights.preview
                axis {
                    AnyView(preview)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: EditingPreviewSizeKey.self, value: proxy.size)
                        })
                        .frame(width: landscape ? widths.preview : nil, height: landscape ? height : previewHeight)
                        .clipped()

                    if landscape {
                        workspaceSideHandle(width: geometry.size.width)
                    } else if !typing {
                        workspaceUpperHandle(height: budget)
                    }

                    VStack(spacing: 0) {
                        if !typing {
                            playbackControls(showKeyframe: false, compact: landscape, showTimelineSettings: true)
                                .frame(height: transport).clipped()
                        }
                        standardToolPanel(height: typing ? (landscape ? height : height - previewHeight) : heights.work)
                            .clipped()
                        if !typing {
                            if !usesSingleRowTools {
                                workspaceLowerHandle(height: budget, landscape: landscape)
                            }
                            AnyView(timelineContent(compact: landscape, streamlined: true))
                                .frame(height: heights.timeline).clipped()
                                .allowsHitTesting(advancedVisualDraft == nil && !textMode)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .frame(width: landscape ? widths.editor : nil, height: landscape ? height : nil, alignment: .top)
                    .clipped()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    func workspaceLandscapeWidths(width: CGFloat) -> EditorWorkspaceWidths {
        EditorWorkspaceWidths.make(available: width,
            previewFraction: timelineFocused ? 0.28 : workspaceLandscapePreviewWidthFraction)
    }

    func saveWorkspaceWidth(_ widths: EditorWorkspaceWidths) {
        guard widths.total > 0 else { return }
        var transaction = Transaction(animation: nil); transaction.disablesAnimations = true
        withTransaction(transaction) {
            workspaceLandscapePreviewWidthFraction = Double(widths.preview / widths.total)
            timelineFocused = false
        }
    }

    func workspaceSideHandle(width: CGFloat) -> some View {
        EditorWorkspaceResizeHandle(label: "미리보기 및 편집 영역 너비 조절", vertical: true)
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($workspaceSideTranslation) { value, state, transaction in
                    transaction.disablesAnimations = true
                    if abs(value.translation.width) >= abs(value.translation.height) { state = value.translation.width }
                }
                .onEnded { value in
                    guard abs(value.translation.width) >= abs(value.translation.height) else { return }
                    saveWorkspaceWidth(workspaceLandscapeWidths(width: width).moving(by: value.translation.width))
                })
            .onTapGesture(count: 2) { workspaceLandscapePreviewWidthFraction = 0.44; timelineFocused = false }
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
        EditorWorkspaceResizeHandle(label: "미리보기 및 타임라인 높이 조절")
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
        EditorWorkspaceResizeHandle(label: "타임라인 및 작업 패널 높이 조절", compact: landscape)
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
                if landscape { workspaceLandscapeWorkFraction = 0.25; timelineFocused = false }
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
                timelineFocused = false
            } else {
                workspacePreviewFraction = Double(layout.preview / layout.total)
                if !usesSingleRowTools { workspaceWorkFraction = Double(layout.work / layout.total) }
                timelineFocused = false
            }
        }
    }

    func resetWorkspaceHeights() {
        workspacePreviewFraction = 0.40
        workspaceWorkFraction = 0.28
        // 가로/세로의 저장 비율은 서로 독립적입니다.
        timelineFocused = false
    }

}


enum TimelineLaneGroup: String, CaseIterable, Hashable {
    case video = "영상", text = "텍스트 및 자막", sticker = "스티커", audio = "오디오"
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
        case .overlay: return lane.icon == "star.fill" ? .sticker : .text
        }
    }

    var visibleStudioLanes: [StudioLane] {
        studioLanes.filter { !timelineCollapsedGroups.contains(timelineGroup($0)) }
    }

    func toggleTimelineFocus() { timelineFocused.toggle() }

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
        let value = CGRect(x: frame.minX + labelWidth, y: frame.minY, width: max(0, frame.width - labelWidth), height: frame.height)
        if timelineViewportFrame != value {
            let widthChanged = abs(timelineViewportFrame.width - value.width) > 0.5
            timelineViewportFrame = value
            if widthChanged, value.width > 0, timelineHeldClip == nil, timelinePanTrim == nil {
                timelineZoom = TimelineZoomLayout.resolvedZoom(duration: project.duration, width: value.width,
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
            List {
                Section("그룹 표시") {
                    ForEach(TimelineLaneGroup.allCases, id: \.self) { group in
                        let count = studioLanes.filter { timelineGroup($0) == group }.count
                        Toggle("\(group.rawValue) (\(count))", isOn: Binding(
                            get: { !timelineCollapsedGroups.contains(group) },
                            set: { visible in
                                if visible { timelineCollapsedGroups.remove(group) }
                                else { timelineCollapsedGroups.insert(group) }
                            }))
                    }
                    Text("접힌 그룹은 타임라인에서만 숨겨집니다. 합성 및 내보내기는 바뀌지 않습니다. 메인 영상은 항상 표시합니다.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("트랙") {
                    HStack {
                        Label(timelineTrackName("main", fallback: "메인 영상"), systemImage: "film.fill")
                        Spacer()
                        Button { renameTimelineTrack("main", fallback: "메인 영상") } label: { Image(systemName: "pencil") }
                            .buttonStyle(.borderless).accessibilityLabel("메인 영상 이름 변경")
                    }
                    ForEach(Array(project.clips.enumerated()), id: \.element.id) { index, clip in
                        HStack {
                            Text("영상 \(index + 1) · \(clip.duration.timeLabel)").font(.caption)
                            Spacer()
                            Button { duplicateClip(clip) } label: { Image(systemName: "plus.square.on.square") }
                                .accessibilityLabel("메인 클립 복제")
                            Button(role: .destructive) { removeClip(clip) } label: { Image(systemName: "trash") }
                                .disabled(project.clips.count <= 1).accessibilityLabel("메인 클립 삭제")
                        }.buttonStyle(.borderless)
                    }
                    let lanes = studioLanes
                    ForEach(Array(lanes.enumerated()), id: \.element.id) { index, lane in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(timelineTrackName(lane.id.storageID, fallback: lane.title), systemImage: lane.icon)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Button { moveTrackRow(lane.id, to: index - 1) } label: { Image(systemName: "arrow.up") }
                                    .disabled(index == 0).accessibilityLabel("위로 이동")
                                Button { moveTrackRow(lane.id, to: index + 1) } label: { Image(systemName: "arrow.down") }
                                    .disabled(index == lanes.count - 1).accessibilityLabel("아래로 이동")
                                Button { renameTimelineTrack(lane.id.storageID, fallback: lane.title) } label: { Image(systemName: "pencil") }
                                    .accessibilityLabel("트랙 이름 변경")
                            }.buttonStyle(.borderless)
                            ForEach(lane.clips) { clip in
                                timelineManagerClip(clip, showTitle: lane.clips.count > 1)
                            }
                        }
                    }
                }
            }
            .navigationTitle("트랙 관리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                EditorHeaderActionButton(.confirm, label: "트랙 관리 완료") { showTimelineManager = false }
            } }
            .alert("트랙 이름 변경", isPresented: Binding(get: { timelineRenameID != nil }, set: { if !$0 { timelineRenameID = nil } })) {
                TextField("트랙 이름", text: $timelineRenameDraft)
                Button("취소", role: .cancel) { timelineRenameID = nil }
                Button("저장") { saveTimelineTrackName(); timelineRenameID = nil }
            } message: {
                Text("빈 이름을 저장하면 기본 이름으로 돌아갑니다.")
            }
        }
    }

    @ViewBuilder
    func timelineManagerClip(_ row: StudioTrack, showTitle: Bool) -> some View {
        HStack(spacing: 12) {
            if showTitle { Text(row.title).font(.caption).lineLimit(1) }
            Spacer(minLength: 0)
            if row.id != .music {
                Button { toggleManagedTrackLock(row.id) } label: {
                    Image(systemName: isTrackLocked(row.id) ? "lock.fill" : "lock.open")
                }.accessibilityLabel(isTrackLocked(row.id) ? "잠금 해제" : "잠금")
                Button { toggleManagedTrackVisibility(row.id) } label: {
                    Image(systemName: isAudioLane(row.id)
                          ? (isTrackHidden(row.id) ? "speaker.slash" : "speaker.wave.2")
                          : (isTrackHidden(row.id) ? "eye.slash" : "eye"))
                }.disabled(isTrackLocked(row.id)).accessibilityLabel(isAudioLane(row.id) ? "음소거 전환" : "표시 전환")
                if !isLinkedOriginalTrack(row.id) {
                    Button { duplicateManagedTrack(row.id) } label: { Image(systemName: "plus.square.on.square") }
                        .disabled(isTrackLocked(row.id)).accessibilityLabel("클립 복제")
                    Button(role: .destructive) { deleteManagedTrack(row.id) } label: { Image(systemName: "trash") }
                        .disabled(isTrackLocked(row.id)).accessibilityLabel("클립 삭제")
                }
            } else {
                Button(role: .destructive) {
                    pushUndo()
                    project.musicFile = nil
                    project.musicStart = nil
                    if selectedTrack == .music { selectedTrack = nil }
                    persist(); refreshPreview()
                } label: { Image(systemName: "trash") }
                    .accessibilityLabel("기존 배경 음악 삭제")
            }
        }.buttonStyle(.borderless)
    }

    func toggleManagedTrackLock(_ id: TrackKind) {
        switch id {
        case .overlay(let id):
            guard let i = project.canvasOverlays.firstIndex(where: { $0.id == id }) else { return }
            var items = project.canvasOverlays
            items[i].locked = items[i].locked != true
            pushUndo(); project.overlays = items; persist()
        case .pip(let id):
            guard let i = project.videoLayers?.firstIndex(where: { $0.id == id }) else { return }
            let locked = project.videoLayers?[i].locked == true
            pushUndo(); project.videoLayers?[i].locked = !locked; persist()
        case .cue(let id): updateAudioCue(id, allowLocked: true, refresh: false) { $0.locked = $0.locked != true }
        case .music: break
        }
    }

    func toggleManagedTrackVisibility(_ id: TrackKind) {
        guard !isTrackLocked(id) else { return }
        switch id {
        case .overlay(let id):
            guard let i = project.canvasOverlays.firstIndex(where: { $0.id == id }) else { return }
            var items = project.canvasOverlays
            items[i].hidden = items[i].hidden != true
            pushUndo(); project.overlays = items; persist(); refreshPreview()
        case .pip(let id):
            guard let layer = project.videoLayers?.first(where: { $0.id == id }) else { return }
            editLayer(layer) { $0.hidden = $0.hidden != true }
        case .cue(let id): updateAudioCue(id) { $0.muted = $0.muted != true }
        case .music: break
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


// iOS 17에서도 UIKit의 방향 판정을 사용합니다.
// SwiftUI 행마다 DragGesture를 붙이면 세로 팬이 인식되기 전에 자식 제스처가 터치를 가져갈 수 있습니다.
struct TimelineHorizontalPanBridge: UIViewRepresentable {
    let labelWidth: CGFloat
    let canBegin: () -> Bool
    let onBegin: (CGPoint) -> Bool
    let onChange: (CGFloat) -> Void
    let onFinish: (CGFloat, Bool) -> Void

    final class Probe: UIView {
        var onAttach: ((Probe) -> Void)?
        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            onAttach?(self)
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onAttach?(self)
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            onAttach?(self)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var configuration: TimelineHorizontalPanBridge
        weak var scrollView: UIScrollView?
        weak var probe: Probe?
        private var initialPoint = CGPoint.zero
        private var started = false
        private var lastTranslation: CGFloat = 0
        private lazy var pan: UIPanGestureRecognizer = {
            let value = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            value.minimumNumberOfTouches = 1
            value.maximumNumberOfTouches = 1
            value.cancelsTouchesInView = true
            value.delegate = self
            return value
        }()

        init(_ configuration: TimelineHorizontalPanBridge) {
            self.configuration = configuration
        }

        func attach(from probe: Probe) {
            guard probe.window != nil else { detach(); return }
            self.probe = probe
            var ancestor = probe.superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    guard scrollView !== scroll else { return }
                    detach()
                    self.probe = probe
                    scrollView = scroll
                    scroll.addGestureRecognizer(pan)
                    // Rotation must not leave a failure dependency on a detached recognizer.
                    scroll.isDirectionalLockEnabled = true
                    return
                }
                ancestor = view.superview
            }
        }

        func detach() {
            if started {
                started = false
                configuration.onFinish(lastTranslation, true)
            }
            scrollView?.removeGestureRecognizer(pan)
            scrollView = nil
            probe = nil
            lastTranslation = 0
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let scrollView, let probe else { return false }
            initialPoint = touch.location(in: probe)
            let x = touch.location(in: scrollView).x - scrollView.bounds.minX
            // 헤더에서는 탭과 행 이동만 처리합니다. 세로 스크롤은 허용합니다.
            return x >= configuration.labelWidth && x <= scrollView.bounds.width
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let scrollView, configuration.canBegin() else { return false }
            let velocity = pan.velocity(in: scrollView)
            let translation = pan.translation(in: scrollView)
            let direction = velocity == .zero ? translation : velocity
            return TimelineWorkspaceMath.prefersHorizontalPan(dx: direction.x, dy: direction.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // Native vertical scrolling stays available. Horizontal pan has its own direction gate.
            true
        }

        @objc private func handle(_ recognizer: UIPanGestureRecognizer) {
            guard let scrollView else { return }
            let translation = recognizer.translation(in: scrollView).x
            switch recognizer.state {
            case .began:
                started = configuration.onBegin(initialPoint)
                lastTranslation = translation
                if started { configuration.onChange(translation) }
            case .changed:
                guard started else { return }
                lastTranslation = translation
                configuration.onChange(translation)
            case .ended, .cancelled, .failed:
                guard started else { return }
                started = false
                let cancelled = recognizer.state != .ended
                configuration.onFinish(cancelled ? lastTranslation : translation, cancelled)
                lastTranslation = 0
            default: break
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        view.onAttach = { [weak coordinator] probe in coordinator?.attach(from: probe) }
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) {
        context.coordinator.configuration = self
        let coordinator = context.coordinator
        // SwiftUI가 스크롤 뷰의 호스팅 계층을 구성한 이후에도 다시 연결을 확인합니다.
        DispatchQueue.main.async { [weak coordinator, weak uiView] in
            if let uiView { coordinator?.attach(from: uiView) }
        }
    }

    static func dismantleUIView(_ uiView: Probe, coordinator: Coordinator) {
        uiView.onAttach = nil
        coordinator.detach()
    }
}


// 선택한 트랙과 도구는 일반 편집 화면의 크기를 결정하지 않습니다.
enum EditorStandardPanelLayout {
    enum Mode: Equatable {
        case navigation, inspectorCollapsed, inspectorExpanded, trackEditing
    }

    static func toolHeight(available: CGFloat, mode: Mode = .trackEditing) -> CGFloat {
        let target: CGFloat
        switch mode {
        case .navigation: target = 58
        case .inspectorCollapsed: target = 88
        case .inspectorExpanded: target = 136
        case .trackEditing: target = 145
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
    static let transportHeight: CGFloat = 48
    static let compactTransportHeight: CGFloat = 44
    static let compactTimelineHeaderHeight: CGFloat = 44
    static let compactTimelineRulerHeight: CGFloat = 22
    static let compactTimelineTopPadding: CGFloat = 3
    // 좁은 분할 창과 키보드가 열린 세로 iPhone은 넓은 화면으로 오인하지 않습니다.
    static func isLandscape(_ size: CGSize) -> Bool {
        size.width >= 560 && size.width > size.height
    }
    static func usesFullWidthTimeline(_ size: CGSize) -> Bool {
        guard size.width.isFinite, size.height.isFinite else { return false }
        // iPad 세로/분할 창도 가용 높이가 충분하면 전폭 문맥 타임라인을 유지합니다.
        return (size.width >= 960 && size.height >= 560) ||
               (size.width >= 768 && size.height >= 740)
    }
    static func detailTimelineHeight(_ size: CGSize) -> CGFloat {
        guard usesFullWidthTimeline(size) else { return 0 }
        // 키보드 또는 Stage Manager 크기 변경 후에도 상세 조절 영역을 먼저 보존합니다.
        return min(220, max(130, size.height * 0.27), max(0, size.height - 420))
    }
}

// 일반 작업 공간의 재생 버튼은 좌우 동일 폭으로 배치합니다.
// 실제 가용 폭을 기준으로 전체 보기 및 프레임 단위 확대를 계산합니다.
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
    static func center(playhead: Double, offset: Double, duration: Double, width: CGFloat, zoom: CGFloat) -> Double {
        guard width > 0, zoom > 0, duration.isFinite, duration > 0 else { return playhead + offset }
        if fits(duration: duration, width: width, zoom: zoom) { return duration / 2 }
        return min(duration, max(0, playhead + offset))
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

    init(width: CGFloat, precision: Bool) {
        let available = max(0, width.isFinite ? width : 0)
        let count: CGFloat = precision ? 3 : 1
        centerWidth = min(available, count * 44)
        sideWidth = max(0, (available - centerWidth) / 2)
        historyButtonWidth = min(44, sideWidth / 2)
        transportButtonWidth = centerWidth / count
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
        let minWork = min(58, max(0, total - rowTarget))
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
        let minWork = min(quick ? 52 : 100, remaining)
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
    let label: String
    var vertical = false
    var compact = false
    var body: some View {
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
        .accessibilityLabel(label)
        .accessibilityHint((vertical ? "좌우" : "위아래") + "로 드래그하여 크기 조절, 두 번 탭하여 기본 크기 복원")
    }
}


// A native hold recognizer cooperates with the SAME vertical UIScrollView as the
// clips. Unlike a SwiftUI sequenced DragGesture/context menu it has no drag
// recognizer competing with a normal swipe before the hold is recognized.
struct TimelineTrackHeaderFramesKey: PreferenceKey {
    static let defaultValue: [TrackKind: CGRect] = [:]
    static func reduce(value: inout [TrackKind: CGRect], nextValue: () -> [TrackKind: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

struct TimelineTrackHeaderHoldBridge: UIViewRepresentable {
    let canBegin: (CGPoint) -> Bool
    let isActive: () -> Bool
    let onBegin: (CGPoint) -> Bool
    let onChange: (CGPoint) -> Void
    let onFinish: (CGPoint, Bool) -> Void
    var canStart: (CGPoint) -> Bool = { TimelineTrackHeaderHoldBridge.canStartReorder($0) }
    var allowsEdgeScroll: () -> Bool = { true }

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
        private var panWasEnabled = true
        private var displayLink: CADisplayLink?
        private lazy var hold: UILongPressGestureRecognizer = {
            let value = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
            value.minimumPressDuration = 0.30
            value.allowableMovement = 10
            value.numberOfTouchesRequired = 1
            value.cancelsTouchesInView = true
            value.delegate = self
            return value
        }()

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
                    return
                }
                ancestor = view.superview
            }
        }

        func detach() {
            if started { finish(cancelled: true) }
            displayLink?.invalidate(); displayLink = nil
            scrollView?.removeGestureRecognizer(hold)
            scrollView = nil; probe = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let probe, let scrollView, probe.window != nil,
                  scrollView.bounds.contains(touch.location(in: scrollView)) else { return false }
            return configuration.canBegin(touch.location(in: probe))
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let scrollView, let probe else { return false }
            let pan = scrollView.panGestureRecognizer.state
            return pan != .began && pan != .changed && configuration.canBegin(hold.location(in: probe))
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer === scrollView?.panGestureRecognizer
        }

        private var translation: CGPoint {
            CGPoint(x: latest.x-anchor.x, y: latest.y-anchor.y + (scrollView?.contentOffset.y ?? startOffset)-startOffset)
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard started, let scroll = scrollView else { return }
            guard configuration.isActive() else { finish(cancelled: true); return }
            guard moved, configuration.allowsEdgeScroll() else { return }
            let y = scroll.convert(latest, from: nil).y - scroll.bounds.minY
            let step = TimelineTrackHeaderHoldBridge.edgeStep(y: y, height: scroll.bounds.height) * CGFloat(link.duration * 60)
            let low = -scroll.adjustedContentInset.top
            let high = max(low, scroll.contentSize.height-scroll.bounds.height+scroll.adjustedContentInset.bottom)
            let next = min(high, max(low, scroll.contentOffset.y + step))
            if abs(next-scroll.contentOffset.y) > 0.01 {
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: next), animated: false)
                configuration.onChange(translation)
            }
        }

        private func finish(cancelled: Bool) {
            guard started else { return }
            let delta = moved ? translation : .zero
            started = false
            displayLink?.invalidate(); displayLink = nil
            scrollView?.panGestureRecognizer.isEnabled = panWasEnabled
            configuration.onFinish(delta, cancelled)
        }

        @objc private func handle(_ recognizer: UILongPressGestureRecognizer) {
            latest = recognizer.location(in: nil)
            switch recognizer.state {
            case .began:
                guard let probe, let scroll = scrollView,
                      configuration.onBegin(recognizer.location(in: probe)) else { return }
                started = true; moved = false; anchor = latest; startOffset = scroll.contentOffset.y
                // Disable only the native pan while the hold owns the touch, not
                // the entire scroll view (which cancels its attached recognizers).
                panWasEnabled = scroll.panGestureRecognizer.isEnabled
                scroll.panGestureRecognizer.isEnabled = false
                let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
                link.add(to: .main, forMode: .common); displayLink = link
            case .changed:
                guard started else { return }
                if !configuration.isActive() { finish(cancelled: true); return }
                if !moved { moved = configuration.canStart(translation) }
                if moved { configuration.onChange(translation) }
            case .ended, .cancelled, .failed:
                finish(cancelled: recognizer.state != .ended)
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
            if let uiView { coordinator?.attach(from: uiView) }
        }
    }
    static func dismantleUIView(_ uiView: Probe, coordinator: Coordinator) {
        uiView.onAttach = nil; coordinator.detach()
    }
}
