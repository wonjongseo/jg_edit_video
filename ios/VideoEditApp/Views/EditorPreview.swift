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

private struct EditorPlaybackOverlayHost: View {
    let clock: EditorPlaybackPreviewClock
    let playing: Bool
    let fallback: Double
    let content: (Double) -> AnyView

    var body: some View { content(playing ? clock.time : fallback) }
}

// The same interaction identity stays mounted when selection changes during a drag.
enum PreviewInteractionEntry: Identifiable {
    case pip(Int, VideoLayer)
    case overlay(CanvasOverlay)
    var id: TrackKind {
        switch self {
        case .pip(_, let layer): return .pip(layer.id)
        case .overlay(let item): return .overlay(item.id)
        }
    }
    func hitPriority(selected: TrackKind?) -> Double {
        if case .pip = self { return id == selected ? 2 : 0 }
        return 1
    }
}

// 편집 상태는 EditorView가 단일 소유하며 기능별 메서드만 분리합니다.
extension EditorView {
    var preview: some View {
        ZStack {
            (showCanvasBoundary ? Color(white: 0.18) : Color.black)
            if showCanvasBoundary && previewCanvas.width > 0 && previewCanvas.height > 0 {
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                    Rectangle().fill(.black)
                        .frame(width: previewCanvas.width * scale, height: previewCanvas.height * scale)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }.allowsHitTesting(false)
            }
            EditorPlayerView(player: player)
            previewStillLayer
            colorComparisonOverlay
            if (trimDragClipID != nil || pipTrimID != nil), let image = trimPreviewImage {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
            if showCanvasBoundary && previewCanvas.width > 0 && previewCanvas.height > 0 {
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                    Rectangle().strokeBorder(.white.opacity(0.8), lineWidth: 1)
                        .frame(width: previewCanvas.width * scale, height: previewCanvas.height * scale)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }.allowsHitTesting(false)
            }
            if compoundInternalGroup == nil { overlayPreview.allowsHitTesting(advancedVisualDraft == nil) }
            // 이동 경로는 편집 핸들과 독립적인 읽기 전용 가이드입니다.
            if motionPathVisible, !showFullPreview, let draft = motionDraft {
                MotionPathGuide(draft: draft, canvas: previewCanvas)
                    .equatable().allowsHitTesting(false).accessibilityHidden(true)
            }
            // 프레임 준비 중에도 현재 초안의 앵커/선택 가이드는 계속 표시합니다.
            if motionDraft != nil && !showFullPreview && !wantsPlayback {
                motionPreviewGestureSurface.allowsHitTesting(motionCanEdit && scrubStart == nil)
            }
            if showCanvasSafeArea && previewCanvas.width > 0 && previewCanvas.height > 0 {
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                    Rectangle().strokeBorder(.white.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .frame(width: previewCanvas.width * scale * 0.9, height: previewCanvas.height * scale * 0.9)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }.allowsHitTesting(false)
            }
            // 기존 정상 프레임이 있으면 정지 프레임을 교체하는 동안 화면을 가리지 않습니다.
            // 실제 새 합성 준비(초기 불러오기/편집 변경)의 로딩 표시는 유지합니다.
            if trimDragClipID == nil && pipTrimID == nil && previewError == nil &&
                previewLoading && previewStillImage == nil && (previewCanvas.width <= 0 || player.currentItem == nil) {
                ProgressView().tint(.white).accessibilityLabel(AppString.preparingPreview_e217de.localized)
            } else if trimDragClipID == nil && pipTrimID == nil, let previewError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text(FrameLocalization.text(previewError)).font(.footnote).multilineTextAlignment(.center)
                    Text(AppString.uxPreviewRecovery.localized).font(.caption).multilineTextAlignment(.center)
                    Button(AppString.reloadPreview.localized) { refreshPreview() }
                        .buttonStyle(.borderedProminent).tint(AppTheme.accent).frame(minHeight:44)
                }.foregroundStyle(.white).padding(16)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14)).padding()
            } else if trimDragClipID == nil && pipTrimID == nil && !wantsPlayback, let stillError = previewStillError {
                VStack {
                    Spacer()
                    Button { refreshPreview() } label: {
                        Label(FrameLocalization.text(stillError) + AppString.reload_581f1c.localized, systemImage: "arrow.clockwise")
                            .font(.system(size: 10, weight: .medium)).multilineTextAlignment(.center)
                            .padding(8).foregroundStyle(.white)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                    Spacer(minLength: 12).frame(height: 44)
                }.padding(8)
            }
            VStack { HStack {
                Text(verbatim: canvasDisplayRatio ?? AppString.originalAspectRatio.localized).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(7).foregroundStyle(.white).background(.black.opacity(0.6), in: Capsule())
                Spacer(minLength: 4)
                if showPreviewAspectControl {
                    Button { previewAspectLocked.toggle() } label: {
                        Label(AppString.aspectRatio_4f2b88.localized, systemImage: previewAspectLocked ? "lock.fill" : "lock.open")
                            .font(.system(size: 11,weight:.semibold))
                            .foregroundStyle(previewAspectLocked ? AppTheme.accent : .white)
                            .padding(.horizontal,8).frame(minHeight:44)
                    }.buttonStyle(.plain)
                        .disabled(previewObjectDraft != nil)
                        .accessibilityLabel(AppString.keepAspectRatio.localized)
                        .accessibilityValue(previewAspectLocked ? AppString.on.localized : AppString.off.localized)
                }
                if colorDraft != nil { colorPreviewCompareControls }
            }; Spacer(); HStack {
                Button { showCanvasBoundary.toggle() } label: {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(showCanvasBoundary ? AppTheme.accent : Color.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: Circle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(AppString.guides.localized)
                    .accessibilityValue(showCanvasBoundary ? AppString.on.localized : AppString.off.localized)
                    .accessibilityAddTraits(showCanvasBoundary ? .isSelected : [])
                    .accessibilityIdentifier("editor.preview.boundary")
                Spacer(minLength: 4)
                Button { showFullPreview = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14))
                        .foregroundStyle(.white).frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: Circle())
                }.disabled(previewObjectDraft != nil || motionDraft != nil || advancedVisualDraft != nil || usesDedicatedTrackWorkspace || (audioMode && (recorder != nil || audioBusy)))
                    .accessibilityLabel(AppString.fullscreenPreview.localized)
            } }.padding(12)
        }.clipped().accessibilityIdentifier("editor.preview")
    }

    // 일시정지 상태에서는 AVPlayerLayer의 표시 갱신에만 의존하지 않고,
    // 동일한 AVVideoComposition으로 실제 합성된 프레임을 표시합니다.
    @ViewBuilder
    var previewStillLayer: some View {
        if (!wantsPlayback || isSeeking || macReversePreviewActive), trimDragClipID == nil, pipTrimID == nil, let image = previewStillImage,
           let time = previewStillTime,
           scrubStart != nil || abs(time - playhead) < 0.025 || previewLoading || isSeeking || previewStillTask != nil ||
                previewStillError != nil || previewError != nil || motionFastTask != nil || canvasDraft != nil {
            Image(uiImage: image).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    // 타임라인을 끄는 동안만 임시 오버레이를 렌더링합니다.
    // 프로젝트/Undo/AVPlayer는 변경하지 않아 커서가 고정되고 손을 뗄 때 한 번만 저장됩니다.
    func overlayForTimelinePreview(_ item: CanvasOverlay) -> CanvasOverlay {
        guard let drag = trackDrag, drag.id == .overlay(item.id) else { return item }
        let original = item.interval(duration: project.duration)
        guard abs(original.lowerBound - drag.start) < 0.000001,
              abs(original.upperBound - drag.end) < 0.000001 else { return item }
        let range = drag.displayRange(duration: project.duration)
        return item.applyingTimelineRange(range, movingFrom: drag.leading == nil ? drag.start : nil)
    }

    var previewOverlays: [CanvasOverlay] {
        motionPreviewProject.canvasOverlays.map { item in
            if let draft = previewObjectDraft?.overlay, draft.id == item.id { return draft }
            return overlayForTimelinePreview(item)
        }
    }

    var showPreviewAspectControl: Bool {
        guard !wantsPlayback, !showFullPreview, !previewLoading, previewError == nil,
              advancedVisualDraft == nil, motionDraft == nil, !usesDedicatedTrackWorkspace,
              !audioMode, !canvasMode, transitionDraft == nil, colorDraft == nil, effectDraft == nil else { return false }
        if let id = pipSelection, !overlayDraftMode,
           let layer = project.videoLayers?.first(where:{$0.id == id}), layer.locked != true, layer.hidden != true,
           playhead >= layer.start, playhead < layer.start+layer.clip.duration { return true }
        if let item = project.canvasOverlays.first(where:{$0.id == overlaySelection}), item.text == nil,
           item.locked != true, item.hidden != true, item.interval(duration:project.duration).contains(playhead),
           !stickerMode || stickerTab == .stickerAdjust { return true }
        return false
    }

    var overlayPreview: some View {
        // 일반 재생/탐색은 저장 revision의 시간 색인을 재사용합니다.
        // 초안 및 실제 이동 중에는 기존 표시 순서/변환 경로를 그대로 유지합니다.
        let draftOverlays = motionDraft != nil || previewObjectDraft?.overlay != nil || trackDrag != nil || overlayDraftMode ? previewOverlays : nil
        let hasLayers = !(draftOverlays ?? project.canvasOverlays).isEmpty || project.videoLayers?.isEmpty == false
        return EditorPlaybackOverlayHost(clock: playbackPreviewClock, playing: wantsPlayback && trimOverlayTime == nil && hasLayers,
                                         fallback: trimOverlayTime ?? playhead) { position in
            // 끝 트림을 잡았을 때는 기존 실제 프레임처럼 경계 직전 객체를 표시합니다.
            // 일반 탐색/분할에서는 오른쪽 구간을 보여 주는 반개구간 규칙을 사용합니다.
            let time: Double = {
                if !wantsPlayback, let edge = trimPausedBoundary, abs(position - edge.logical) < 0.000001 {
                    return max(edge.lower, edge.logical.nextDown)
                }
                return position
            }()
            return AnyView(GeometryReader { proxy in
                if previewCanvas.width > 0, previewCanvas.height > 0, player.currentItem != nil || previewStillImage != nil {
                    let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                    let canvas = CGSize(width:previewCanvas.width*scale,height:previewCanvas.height*scale)
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        let visible = draftOverlays?.filter {
                            $0.hidden != true && ($0.isVisible(at: time, duration: editorDuration) ||
                                (!wantsPlayback && overlayDraftMode && editingOverlay == $0.id))
                        } ?? editorProject.overlays(at: time)
                        let entries = previewInteractionEntries(overlays: visible, time: time)
                        ForEach(entries) { entry in
                            previewInteractionItem(entry, canvas: canvas, time: time)
                                .zIndex(entry.hitPriority(selected: selectedTrack))
                                .allowsHitTesting(contextualOption != .tracking || entry.id == selectedTrack)
                        }
                        if contextualOption == .tracking && !wantsPlayback,
                           let center = trackingPreviewCenter(canvas: canvas, time: time) {
                            let region = ObjectTracker.normalizedRegion(center: center, boxSize: trackingBoxSize)
                            Rectangle().strokeBorder(AppTheme.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                                .frame(width: region.width * canvas.width, height: region.height * canvas.height)
                                .position(x: region.midX * canvas.width, y: region.midY * canvas.height)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                        overlayCenterGuides(width:canvas.width,height:canvas.height)
                    }.frame(width:canvas.width,height:canvas.height)
                        .position(x:proxy.size.width/2,y:proxy.size.height/2)
                }
            })
        }.allowsHitTesting(!trackingOverlay && !previewLoading && previewError == nil && !showFullPreview && scrubStart == nil && trackDrag == nil && trimDragClipID == nil && !audioMode && motionDraft == nil && transitionDraft == nil && !canvasMode && effectDraft == nil && colorDraft == nil &&
                           (!usesDedicatedTrackWorkspace || contextualOption == .tracking) && !(activeTool == .audio && selectedAudioCue != nil && audioTimelineTool != nil))
        .onChange(of:previewObjectMoveActive) { _,active in
            if !active { DispatchQueue.main.async {
                if !previewObjectMoveActive, previewObjectDraft?.operation == .move { cancelDirectPreviewTransform() }
            } }
        }
        .onChange(of:previewObjectTransformActive) { _,active in
            if !active { DispatchQueue.main.async {
                if !previewObjectTransformActive, previewObjectDraft?.operation == .transform { cancelDirectPreviewTransform() }
            } }
        }
    }

    func trackingPreviewCenter(canvas: CGSize, time: Double) -> CGPoint? {
        guard let selectedTrack else { return nil }
        switch selectedTrack {
        case .overlay(let id):
            let item = previewObjectDraft?.overlay ?? project.canvasOverlays.first(where: { $0.id == id })
            guard let item, item.isVisible(at: time, duration: editorDuration) else { return nil }
            return item.motionValue(at: time).position
        case .pip(let id):
            let layers = project.videoLayers ?? []
            guard let index = layers.firstIndex(where: { $0.id == id }),
                  let source = pipSizes[id] else { return nil }
            let layer = previewObjectDraft?.pip ?? layers[index]
            guard time >= layer.start, time < layer.start + layer.clip.duration else { return nil }
            let size = layer.fittedSize(in: canvas, source: source)
            return layer.motionValue(at: time, position: layer.defaultPosition(index: index, in: canvas, size: size)).position
        default: return nil
        }
    }

    func previewInteractionEntries(overlays: [CanvasOverlay], time: Double) -> [PreviewInteractionEntry] {
        var entries: [PreviewInteractionEntry] = []
        if advancedVisualDraft == nil && motionDraft == nil && !overlayDraftMode && !showFullPreview && trimDragClipID == nil {
            let layers = project.videoLayers ?? []
            let indices = previewObjectDraft?.pip != nil ? Array(layers.indices) : editorProject.pipIndex.at(time)
            entries = indices.filter { layers.indices.contains($0) }.map { .pip($0, layers[$0]) }
        }
        return entries + overlays.map { .overlay($0) }
    }

    @inline(never)
    func previewInteractionItem(_ entry: PreviewInteractionEntry, canvas: CGSize, time: Double) -> AnyView {
        switch entry {
        case .pip(let index, let layer):
            return AnyView(pipHandles(index: index, original: layer, canvas: canvas, time: time))
        case .overlay(let item):
            return AnyView(previewOverlayObject(item, canvas: canvas, time: time)
                .modifier(EditorCanvasViewport(size: canvas)))
        }
    }

    @ViewBuilder
    func previewOverlayObject(_ item: CanvasOverlay, canvas: CGSize, time: Double) -> some View {
        let pose = item.motionValue(at:time)
        let layoutItem = textPreviewItem(item.animatedText(at:time))
        let layout = OverlayArtwork.layout(for:layoutItem,in:canvas)
        let target = TrackKind.overlay(item.id)
        let selected = motionDraft == nil && overlaySelection == item.id
        let moving = previewObjectDraft?.target == target
        let editingTab: EditorPanelTab? = editingOverlay == item.id ? (textMode ? textTab : stickerMode ? stickerTab : nil) : nil
        let isAnimationPreview = animationDraftPreview && editingOverlay == item.id
        let guide = PreviewSelectionPolicy.mode(selected:selected,playing:wantsPlayback,fullScreen:showFullPreview,
            animating:isAnimationPreview,tab:editingTab == .transform ? .stickerAdjust : editingTab,moving:moving,canResize:item.locked != true && contextualOption != .tracking)
        let animation: OverlayAnimationState = {
            if !wantsPlayback && overlayDraftMode && editingOverlay == item.id {
                if !isAnimationPreview {
                    if stickerMode && stickerTab == .collection && !moving {
                        return StickerPackLibrary.motion(for:item,elapsed:textAnimationPreviewTime)
                    }
                    return OverlayAnimationState()
                }
                if overlayAnimationScrubbing { return OverlayAnimationState.value(for:item,time:time,duration:editorDuration) }
                let part: OverlayAnimationState.PreviewPart = animationTab == .exit ? .exit : animationTab == .loop ? .loop : .entrance
                return OverlayAnimationState.preview(for:item,elapsed:textAnimationPreviewTime,duration:editorDuration,part:part)
            }
            return OverlayAnimationState.value(for:item,time:time,duration:editorDuration)
        }()
        let displayed = item.text != nil && moving && previewObjectDraft?.operation == .move ? OverlayAnimationState() : animation
        let geometry = PreviewObjectGeometry(center:CGPoint(x:(pose.position.x+displayed.x)*canvas.width,
            y:(pose.position.y+displayed.y)*canvas.height),size:layout.size,anchor:pose.anchor,
            scaleX:displayed.scale*pose.scale/item.artworkBaseScale*pose.axisScale.width,
            scaleY:displayed.scale*pose.scale/item.artworkBaseScale*pose.axisScale.height,
            degrees:pose.rotation+displayed.rotation)
        ZStack(alignment:.topLeading) {
            ArtworkPreview(item:layoutItem,size:layout.size,fontSize:layout.fontSize,
                gifURL:item.gifFile.map { library.stickerMediaURL($0,projectID:project.id) },
                time:!wantsPlayback && stickerMode && editingOverlay == item.id && item.gifFile != nil ? textAnimationPreviewTime : time-(item.visibleFrom ?? 0))
                .opacity(item.opacity(at:time))
                .overlay { if guide != .hidden { PreviewSelectionCorners() } }
                .contentShape(ArtworkHitShape(bounds:selected ? nil:item.drawing?.hitBounds))
                .onTapGesture {
                    if textMode {
                        if editingOverlay == item.id && textTab != .transform { textTab = .input; textFocused = true }
                        return
                    }
                    if stickerMode { return }
                    selectPreviewObject(target)
                }
                .gesture(directPreviewMoveGesture(target:target,geometry:geometry,pose:pose,canvas:canvas))
                .simultaneousGesture(directPreviewTransformGesture(target:target,geometry:geometry,pose:pose,canvas:canvas))
                .compositingGroup()
                .scaleEffect(x:geometry.scaleX,y:geometry.scaleY,anchor:UnitPoint(x:pose.anchor.x,y:pose.anchor.y))
                .rotationEffect(.degrees(geometry.degrees),anchor:UnitPoint(x:pose.anchor.x,y:pose.anchor.y))
                .opacity(displayed.opacity)
                .position(geometry.center)
            if guide == .resize {
                // 텍스트 상자 탭만 기존 폭/높이 손잡이로 정밀 편집합니다.
                // 일반 선택과 스티커 조절은 네 모서리 자체를 크기 조절 핸들로 사용합니다.
                directPreviewResizeHandles(target:target,geometry:geometry,pose:pose,canvas:canvas,
                    cornersOnly:editingTab != .textBox)
            }
        }.frame(width:canvas.width,height:canvas.height)
    }

    func selectPreviewObject(_ target: TrackKind) {
        guard !overlayDraftMode, previewObjectDraft == nil, contextualOption != .tracking,
              let row = studioTracks.first(where:{$0.id == target}) else { return }
        selectTrack(row)
    }

    func beginDirectPreviewTransform(target: TrackKind, operation: PreviewObjectOperation,
                                     geometry: PreviewObjectGeometry, pose: VisualMotionValue, canvas: CGSize) -> Bool {
        // 핀치가 진행 중인 이동 초안을 취소하기 전 추적 모드의 허용 여부를 확인합니다.
        guard contextualOption != .tracking || (target == selectedTrack &&
                  target.allowsSubjectTrackingOperation(operation)) else { return false }
        var initialGeometry = geometry
        var initialPose = pose
        if let draft = previewObjectDraft {
            if draft.target == target && draft.operation == operation { return true }
            // 두 손가락 제스처가 시작되면 아직 저장하지 않은 한 손가락 이동을 대체합니다.
            guard draft.target == target, draft.operation == .move, operation == .transform else { return false }
            initialGeometry = draft.geometry; initialPose = draft.pose
            cancelDirectPreviewTransform(restoreFrame:false)
        }
        guard scenePhase == .active, !trackingOverlay, !audioBusy, !importing, !previewLoading, previewError == nil, scrubStart == nil,
              motionDraft == nil, advancedVisualDraft == nil, !showFullPreview,
              (!usesDedicatedTrackWorkspace || contextualOption == .tracking),
              (contextualOption != .tracking || (target == selectedTrack &&
                  target.allowsSubjectTrackingOperation(operation))),
              trackDrag == nil, trimDragClipID == nil, canvas.width > 0, canvas.height > 0,
              geometry.size.width > 0, geometry.size.height > 0 else { return false }
        let pip: VideoLayer?
        let overlay: CanvasOverlay?
        switch target {
        case .pip(let id):
            guard !overlayDraftMode, let layer = project.videoLayers?.first(where:{$0.id == id}),
                  layer.locked != true, layer.hidden != true, playhead >= layer.start, playhead < layer.start+layer.clip.duration else { return false }
            pip = layer; overlay = nil
        case .overlay(let id):
            guard !animationDraftPreview, !overlayDraftMode || editingOverlay == id,
                  let item = project.canvasOverlays.first(where:{$0.id == id}),
                  item.locked != true, item.hidden != true,
                  item.interval(duration:project.duration).contains(playhead) || (overlayDraftMode && editingOverlay == id) else { return false }
            pip = nil; overlay = item
        default: return false
        }
        if operation != .move && selectedTrack != target { return false }
        if !overlayDraftMode, (selectedTrack != target || !inspectorOpen) { selectPreviewObject(target) }
        pausePlayback()
        overlayCenterSnap = .init()
        previewObjectDraft = PreviewObjectDraft(target:target,operation:operation,time:playhead,canvas:canvas,
            geometry:initialGeometry,pose:initialPose,aspectLocked:previewAspectLocked,pip:pip,overlay:overlay)
        return true
    }

    func updateDirectPreviewTransform(_ draft: PreviewObjectDraft) {
        previewObjectDraft = draft
        if draft.pip != nil { updateMotionStill() }
    }

    func directPreviewMoveGesture(target: TrackKind, geometry: PreviewObjectGeometry,
                                  pose: VisualMotionValue, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance:4,coordinateSpace:.global)
            .updating($previewObjectMoveActive) { _,state,transaction in state = true; transaction.disablesAnimations = true }
            .onChanged { event in
                guard beginDirectPreviewTransform(target:target,operation:.move,geometry:geometry,pose:pose,canvas:canvas),
                      var draft = previewObjectDraft else { return }
                let raw = CGPoint(x:draft.pose.position.x+event.translation.width/draft.canvas.width,
                                  y:draft.pose.position.y+event.translation.height/draft.canvas.height)
                let inset: CGPoint
                if draft.originalOverlay != nil {
                    inset = CGPoint(x:min(0.5,draft.geometry.size.width*draft.geometry.scaleX/draft.canvas.width/2),
                                    y:min(0.5,draft.geometry.size.height*draft.geometry.scaleY/draft.canvas.height/2))
                } else { inset = .zero }
                let snapped = CanvasCenterSnap.resolve(raw:raw,canvas:draft.canvas,inset:inset,previous:overlayCenterSnap)
                if (snapped.axes.x && !overlayCenterSnap.x) || (snapped.axes.y && !overlayCenterSnap.y) {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                overlayCenterSnap = snapped.axes
                draft.move(to:snapped.point)
                updateDirectPreviewTransform(draft)
            }
            .onEnded { _ in finishDirectPreviewTransform(target:target,operation:.move) }
    }

    func directPreviewTransformGesture(target: TrackKind, geometry: PreviewObjectGeometry,
                                       pose: VisualMotionValue, canvas: CGSize) -> some Gesture {
        SimultaneousGesture(MagnificationGesture(),RotationGesture())
            .updating($previewObjectTransformActive) { _,state,transaction in state = true; transaction.disablesAnimations = true }
            .onChanged { event in
                guard beginDirectPreviewTransform(target:target,operation:.transform,geometry:geometry,pose:pose,canvas:canvas),
                      var draft = previewObjectDraft else { return }
                if let factor = event.first { draft.pinchFactor = Double(factor) }
                if let angle = event.second { draft.rotationDelta = angle.degrees }
                draft.applyTransform(factor:draft.pinchFactor,degrees:draft.rotationDelta)
                updateDirectPreviewTransform(draft)
            }
            .onEnded { _ in finishDirectPreviewTransform(target:target,operation:.transform) }
    }

    func directPreviewResizeHandles(target: TrackKind, geometry: PreviewObjectGeometry,
                                     pose: VisualMotionValue, canvas: CGSize, cornersOnly: Bool = false) -> some View {
        PreviewObjectResizeHandles(geometry:geometry,cornersOnly:cornersOnly,onChange:{ edge,translation in
            guard beginDirectPreviewTransform(target:target,operation:.resize(edge),geometry:geometry,pose:pose,canvas:canvas),
                  var draft = previewObjectDraft else { return }
            draft.resize(edge:edge,translation:translation)
            updateDirectPreviewTransform(draft)
        },onEnd:{ edge in
            finishDirectPreviewTransform(target:target,operation:.resize(edge))
        },onCancel:{ edge in
            if previewObjectDraft?.target == target, previewObjectDraft?.operation == .resize(edge) { cancelDirectPreviewTransform() }
        }).frame(width:canvas.width,height:canvas.height)
    }

    func finishDirectPreviewTransform(target: TrackKind, operation: PreviewObjectOperation) {
        guard let draft = previewObjectDraft, draft.target == target, draft.operation == operation else { return }
        guard draft.changed, selectedTrack == target, abs(playhead-draft.time) < 0.000001 else {
            cancelDirectPreviewTransform(); return
        }
        if let original = draft.originalPIP, let updated = draft.pip,
           let index = project.videoLayers?.firstIndex(where:{$0.id == original.id}),
           project.videoLayers?[index] == original {
            previewObjectDraft = nil; overlayCenterSnap = .init(); cancelMotionFastFrame()
            pushUndo(); project.videoLayers?[index] = updated
            persist(); refreshPreview()
        } else if let original = draft.originalOverlay, let updated = draft.overlay,
                  let index = project.overlays?.firstIndex(where:{$0.id == original.id}),
                  project.overlays?[index] == original {
            previewObjectDraft = nil; overlayCenterSnap = .init()
            if !overlayDraftMode { pushUndo() }
            project.overlays?[index] = updated
            if !overlayDraftMode { persist() }
        } else { cancelDirectPreviewTransform() }
    }

    func cancelDirectPreviewTransform(restoreFrame: Bool = true) {
        let hadPIP = previewObjectDraft?.pip != nil
        previewObjectDraft = nil; overlayCenterSnap = .init()
        if hadPIP {
            cancelMotionFastFrame()
            cancelPreviewStill(clear:true)
            if restoreFrame, scenePhase == .active, !previewLoading, previewError == nil {
                seekPreview(immediateStill:true)
            }
        }
    }

    @ViewBuilder
    func overlayCenterGuides(width: CGFloat, height: CGFloat) -> some View {
        if previewObjectMoveActive && previewObjectDraft?.operation == .move && !showFullPreview {
            // 실제 영상 사각형에만 표시되는 편집용 가이드입니다. 내보내기에는 포함되지 않습니다.
            let guideColor = Color(red: 1, green: 0.18, blue: 0.25)
            if overlayCenterSnap.x {
                Rectangle().fill(guideColor).frame(width: 2, height: height)
                    .shadow(color: .black.opacity(0.8), radius: 1)
                    .position(x: width / 2, y: height / 2).allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if overlayCenterSnap.y {
                Rectangle().fill(guideColor).frame(width: width, height: 2)
                    .shadow(color: .black.opacity(0.8), radius: 1)
                    .position(x: width / 2, y: height / 2).allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    func resetOverlayMove() {
        cancelDirectPreviewTransform(restoreFrame:false)
    }

    func textPreviewItem(_ item: CanvasOverlay) -> CanvasOverlay {
        guard textMode, editingOverlay == item.id, item.text?.isEmpty == true else { return item }
        var preview = item
        // 빈 입력란에서도 스타일을 미리 확인할 수 있으며 실제 저장값은 변경하지 않습니다.
        preview.text = AppString.textInput.localized( language: editorLocale.identifier)
        return preview
    }

}

private struct ArtworkHitShape: Shape {
    let bounds: DrawingBounds?
    func path(in rect: CGRect) -> Path { Path(bounds?.rect(in:rect) ?? rect) }
}
