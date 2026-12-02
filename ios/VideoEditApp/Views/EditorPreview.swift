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
            overlayPreview.allowsHitTesting(advancedVisualDraft == nil)
            if motionCanEdit && !showFullPreview { motionPreviewGestureSurface.allowsHitTesting(scrubStart == nil) }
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
            if trimDragClipID == nil && pipTrimID == nil && (previewLoading || (scrubStart == nil && !wantsPlayback && previewStillTask != nil && previewStillImage == nil)) {
                ProgressView().tint(.white).accessibilityLabel("미리보기 준비 중")
            } else if trimDragClipID == nil && pipTrimID == nil, let previewError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text(previewError).font(.footnote).multilineTextAlignment(.center)
                    Button("미리보기 다시 불러오기") { refreshPreview() }
                        .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                }.foregroundStyle(.white).padding(16)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14)).padding()
            } else if trimDragClipID == nil && pipTrimID == nil && !wantsPlayback, let stillError = previewStillError {
                VStack {
                    Spacer()
                    Button { refreshPreview() } label: {
                        Label(stillError + " · 다시 불러오기", systemImage: "arrow.clockwise")
                            .font(.system(size: 10, weight: .medium)).multilineTextAlignment(.center)
                            .padding(8).foregroundStyle(.white)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                    Spacer(minLength: 12).frame(height: 44)
                }.padding(8)
            }
            VStack { HStack {
                Text(canvasDisplayRatio ?? "원본 비율").font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(7).foregroundStyle(.white).background(.black.opacity(0.6), in: Capsule())
                Spacer(minLength: 4)
                if colorDraft != nil { colorPreviewCompareControls }
            }; Spacer(); HStack {
                Button { showCanvasBoundary.toggle() } label: {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(showCanvasBoundary ? AppTheme.accent : Color.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: Circle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("경계선")
                    .accessibilityValue(showCanvasBoundary ? "켜짐" : "꺼짐")
                    .accessibilityAddTraits(showCanvasBoundary ? .isSelected : [])
                    .accessibilityIdentifier("editor.preview.boundary")
                Spacer(minLength: 4)
                Button { showFullPreview = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14))
                        .foregroundStyle(.white).frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: Circle())
                }.disabled(motionDraft != nil || advancedVisualDraft != nil || usesDedicatedTrackWorkspace || (audioMode && (recorder != nil || audioBusy)))
                    .accessibilityLabel("전체 화면 미리보기")
            } }.padding(12)
        }.clipped().accessibilityIdentifier("editor.preview")
    }

    // 일시정지 상태에서는 AVPlayerLayer의 표시 갱신에만 의존하지 않고,
    // 동일한 AVVideoComposition으로 실제 합성된 프레임을 표시합니다.
    @ViewBuilder
    var previewStillLayer: some View {
        if (!wantsPlayback || isSeeking), trimDragClipID == nil, pipTrimID == nil, let image = previewStillImage,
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
        motionPreviewProject.canvasOverlays.map { overlayForTimelinePreview($0) }
    }

    var overlayPreview: some View {
        GeometryReader { proxy in
            if previewCanvas.width > 0, previewCanvas.height > 0, !previewLoading, previewError == nil {
                let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                let width = previewCanvas.width * scale
                let height = previewCanvas.height * scale
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if advancedVisualDraft == nil && motionDraft == nil && !overlayDraftMode && !showFullPreview && trimDragClipID == nil { pipHandles(canvas: CGSize(width: width, height: height)) }
                    ForEach(previewOverlays.filter {
                        $0.hidden != true && ($0.interval(duration: project.duration).contains(trimOverlayTime ?? playhead) || (overlayDraftMode && editingOverlay == $0.id))
                    }) { item in
                        let pose = item.motionValue(at: trimOverlayTime ?? playhead)
                        let storedPosition = pose.position
                        let position = overlayDragPosition?.id == item.id ? (overlayDragPosition?.point ?? storedPosition) : storedPosition
                        let layoutItem = itemWithPreviewBox(textPreviewItem(item).animatedText(at: trimOverlayTime ?? playhead))
                        let layout = OverlayArtwork.layout(for: layoutItem, in: CGSize(width: width, height: height))
                        let size = layout.size
                        let animationTime = trimOverlayTime ?? playhead
                        let isAnimationPreview = animationDraftPreview && editingOverlay == item.id
                        let selected = motionDraft == nil && overlaySelection == item.id
                        let moving = overlayDragPosition?.id == item.id || overlayBoxDrag?.id == item.id ||
                            overlayPinch?.id == item.id || overlayRotate?.id == item.id
                        let editingTab: String? = editingOverlay == item.id ? (textMode ? textTab : stickerMode ? stickerTab : nil) : nil
                        let guide = PreviewSelectionPolicy.mode(selected: selected, playing: wantsPlayback,
                            fullScreen: showFullPreview, animating: isAnimationPreview,
                            tab: editingTab, moving: moving, canResize: item.text != nil && item.locked != true)
                        let showsResizeHandle = guide == .resize
                        let animation: OverlayAnimationState = {
                            if overlayDraftMode && editingOverlay == item.id {
                                guard isAnimationPreview else {
                                    if stickerMode && stickerTab == "컬렉션" && overlayDragStart == nil && overlayPinch == nil && overlayRotate == nil {
                                        return StickerPackLibrary.motion(for: item, elapsed: textAnimationPreviewTime)
                                    }
                                    return OverlayAnimationState()
                                }
                                let part: OverlayAnimationState.PreviewPart = animationTab == "아웃" ? .exit : animationTab == "루프" ? .loop : .entrance
                                return OverlayAnimationState.preview(for: item, elapsed: textAnimationPreviewTime, duration: project.duration, part: part)
                            }
                            return OverlayAnimationState.value(for: item, time: animationTime, duration: project.duration)
                        }()
                        // 드래그 중에는 텍스트의 일시적인 애니메이션 변위를 제거해
                        // 표시되는 중심과 저장될 중심 및 가이드선이 일치하게 합니다.
                        let displayedAnimation = item.text != nil && overlayDragPosition?.id == item.id ? OverlayAnimationState() : animation
                        ArtworkPreview(item: layoutItem, size: size, fontSize: layout.fontSize, gifURL: item.gifFile.map { library.stickerMediaURL($0, projectID: project.id) }, time: stickerMode && editingOverlay == item.id && item.gifFile != nil ? textAnimationPreviewTime : (trimOverlayTime ?? playhead) - (item.visibleFrom ?? 0))
                        // 기존 수동 불투명도는 텍스트에만 적용하고 선택 영역은 편집 가능하게 유지합니다.
                        .opacity(item.opacity(at: animationTime))
                        .overlay {
                            if guide != .hidden {
                                PreviewSelectionCorners()
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if textMode {
                                if editingOverlay == item.id { textTab = "입력"; textFocused = true }
                                return
                            }
                            if stickerMode { return }
                            inspectorOpen = true
                            overlaySelection = item.id
                            selectedTrack = .overlay(item.id)
                            pipSelection = nil
                            activeTool = item.text == nil ? "스티커" : "텍스트"
                            if item.locked != true && !overlayDraftMode {
                                if item.text != nil { beginTextMode(item) }
                                else { beginStickerMode(item) }
                            }
                        }
                        .gesture(overlayMoveGesture(item: item, position: position, size: size,
                                                    canvas: CGSize(width: width, height: height), isAnimationPreview: isAnimationPreview))
                        .overlay(alignment: .bottomTrailing) {
                            if showsResizeHandle {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 30, height: 30).background(AppTheme.accent, in: Circle())
                                    .frame(width: 44, height: 44).contentShape(Rectangle()).offset(x: 14, y: 14)
                                    .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { value in
                                        if overlayBoxDrag?.id != item.id {
                                            pausePlayback()
                                            let defaultWidth = min(width * 0.86, min(width, height) * 0.84) / width
                                            let initialWidth = item.textDesign?.autoWidth == true
                                                ? Double(size.width / width / item.safeScale)
                                                : item.textBoxWidth ?? defaultWidth
                                            let initialHeight = item.textBoxHeight ?? Double(size.height / height / item.safeScale)
                                            overlayBoxDrag = (item.id, initialWidth, initialWidth, initialHeight, initialHeight, false, false)
                                        }
                                        guard let drag = overlayBoxDrag, drag.id == item.id else { return }
                                        let nextWidth = min(1, max(0.15, drag.initialWidth + Double(value.translation.width) / width / item.safeScale * 2))
                                        let nextHeight = min(1, max(0.05, drag.initialHeight + Double(value.translation.height) / height / item.safeScale * 2))
                                        let changedWidth = abs(value.translation.width) > 2
                                        let changedHeight = abs(value.translation.height) > 2
                                        overlayBoxDrag = (item.id, drag.initialWidth, nextWidth, drag.initialHeight, nextHeight, changedWidth, changedHeight)
                                    }.onEnded { _ in
                                        defer { overlayBoxDrag = nil }
                                        guard let drag = overlayBoxDrag, drag.id == item.id,
                                              drag.changedWidth || drag.changedHeight,
                                              let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                                        if !overlayDraftMode { pushUndo() }
                                        if drag.changedWidth {
                                            project.overlays?[index].textBoxWidth = drag.width
                                            project.overlays?[index].textDesign?.autoWidth = false
                                        }
                                        if drag.changedHeight { project.overlays?[index].textBoxHeight = drag.height }
                                        if !overlayDraftMode { persist() }
                                    })
                                    .accessibilityLabel("텍스트 상자 크기 조절")
                            }
                        }
                        .simultaneousGesture(MagnificationGesture().onChanged { value in
                            guard !isAnimationPreview, item.locked != true, overlaySelection == item.id,
                                  !overlayDraftMode || editingOverlay == item.id, trimDragClipID == nil,
                                  let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                            if overlayPinch == nil {
                                if !overlayDraftMode && overlayRotate == nil { pushUndo() }
                                pausePlayback(); overlayPinch = (item.id, project.overlays?[index].scale(at: playhead) ?? 1)
                            }
                            guard let state = overlayPinch, state.id == item.id else { return }
                            project.overlays?[index].setScale(min(2, max(0.35, state.scale * value)), at: playhead)
                        }.onEnded { _ in
                            guard overlayPinch?.id == item.id else { return }
                            overlayPinch = nil; if !overlayDraftMode { persist() }
                        })
                        .simultaneousGesture(RotationGesture().onChanged { value in
                            guard !isAnimationPreview, item.locked != true, overlaySelection == item.id,
                                  !overlayDraftMode || editingOverlay == item.id, trimDragClipID == nil,
                                  let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                            if overlayRotate == nil {
                                if !overlayDraftMode && overlayPinch == nil { pushUndo() }
                                pausePlayback(); overlayRotate = (item.id, project.overlays?[index].rotation(at: playhead) ?? 0)
                            }
                            guard let state = overlayRotate, state.id == item.id else { return }
                            project.overlays?[index].setRotation(state.degrees + value.degrees, at: playhead)
                        }.onEnded { _ in
                            guard overlayRotate?.id == item.id else { return }
                            overlayRotate = nil; if !overlayDraftMode { persist() }
                        })
                        // 텍스트, 배경, 선택 테두리와 핸들을 하나의 좌표계에서 변환합니다.
                        // 크기/회전/페이드는 장식을 추가한 뒤 적용해야 서로 어긋나지 않습니다.
                        .compositingGroup()
                        .scaleEffect(x: displayedAnimation.scale * item.scale(at: animationTime) / item.safeScale * pose.axisScale.width,
                                     y: displayedAnimation.scale * item.scale(at: animationTime) / item.safeScale * pose.axisScale.height,
                                     anchor: UnitPoint(x: pose.anchor.x, y: pose.anchor.y))
                        .rotationEffect(.degrees(item.rotation(at: animationTime) + displayedAnimation.rotation), anchor: UnitPoint(x: pose.anchor.x, y: pose.anchor.y))
                        .opacity(displayedAnimation.opacity)
                        .position(x: (position.x + displayedAnimation.x) * width, y: (position.y + displayedAnimation.y) * height)
                    }
                    overlayCenterGuides(width: width, height: height)
                }.frame(width: width, height: height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }.allowsHitTesting(!showFullPreview && scrubStart == nil && trackDrag == nil && trimDragClipID == nil && !audioMode && motionDraft == nil && transitionDraft == nil && !canvasMode && effectDraft == nil && colorDraft == nil &&
                           !usesDedicatedTrackWorkspace && !(activeTool == "오디오" && selectedAudioCue != nil && audioTimelineTool != nil))
        .onChange(of: overlayMoveGestureActive) { _, active in
            guard !active else { return }
            DispatchQueue.main.async {
                if !overlayMoveGestureActive { resetOverlayMove() }
            }
        }
    }

    func overlayMoveGesture(item: CanvasOverlay, position: CGPoint, size: CGSize,
                                    canvas: CGSize, isAnimationPreview: Bool) -> some Gesture {
        let width = max(1, canvas.width)
        let height = max(1, canvas.height)
        return DragGesture(coordinateSpace: .global)
            .updating($overlayMoveGestureActive) { _, state, transaction in
                state = true; transaction.disablesAnimations = true
            }
            .onChanged { value in
                guard !isAnimationPreview, item.locked != true, !overlayDraftMode || editingOverlay == item.id else { return }
                guard overlayDragPosition == nil || overlayDragPosition?.id == item.id else { return }
                if overlayDragStart == nil {
                    pausePlayback()
                    overlayDragStart = position
                    overlayCenterSnap = CanvasCenterSnap.Axes()
                    overlaySelection = item.id
                    selectedTrack = .overlay(item.id)
                    pipSelection = nil
                    activeTool = item.text == nil ? "스티커" : "텍스트"
                }
                guard let start = overlayDragStart else { return }
                let insetX = min(0.5, size.width / width / 2)
                let insetY = min(0.5, size.height / height / 2)
                let raw = CGPoint(x: start.x + value.translation.width / width,
                                  y: start.y + value.translation.height / height)
                if item.text != nil {
                    let snapped = CanvasCenterSnap.resolve(raw: raw, canvas: CGSize(width: width, height: height),
                                                           inset: CGPoint(x: insetX, y: insetY), previous: overlayCenterSnap)
                    if (snapped.axes.x && !overlayCenterSnap.x) || (snapped.axes.y && !overlayCenterSnap.y) {
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    if overlayCenterSnap != snapped.axes { overlayCenterSnap = snapped.axes }
                    if overlayDragPosition?.point != snapped.point { overlayDragPosition = (item.id, snapped.point) }
                } else {
                    overlayCenterSnap = CanvasCenterSnap.Axes()
                    overlayDragPosition = (item.id, CGPoint(x: min(1 - insetX, max(insetX, raw.x)),
                                                           y: min(1 - insetY, max(insetY, raw.y))))
                }
            }
            .onEnded { _ in
                guard overlayDragPosition?.id == item.id else { return }
                defer { resetOverlayMove() }
                guard let draft = overlayDragPosition, draft.id == item.id,
                      let index = project.overlays?.firstIndex(where: { $0.id == item.id }),
                      let start = overlayDragStart, hypot(draft.point.x - start.x, draft.point.y - start.y) > 0.0001 else { return }
                if !overlayDraftMode { pushUndo() }
                project.overlays?[index].setStaticPosition(draft.point,at:playhead)
                if !overlayDraftMode { persist() }
            }
    }

    @ViewBuilder
    func overlayCenterGuides(width: CGFloat, height: CGFloat) -> some View {
        if overlayMoveGestureActive && overlayDragPosition != nil && !showFullPreview {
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
        overlayDragStart = nil
        overlayDragPosition = nil
        overlayCenterSnap = CanvasCenterSnap.Axes()
    }

    func textPreviewItem(_ item: CanvasOverlay) -> CanvasOverlay {
        guard textMode, editingOverlay == item.id, item.text?.isEmpty == true else { return item }
        var preview = item
        // 빈 입력란에서도 스타일을 미리 확인할 수 있으며 실제 저장값은 변경하지 않습니다.
        preview.text = "텍스트 입력"
        return preview
    }

    func itemWithPreviewBox(_ item: CanvasOverlay) -> CanvasOverlay {
        guard let drag = overlayBoxDrag, drag.id == item.id else { return item }
        var value = item
        if drag.changedWidth { value.textBoxWidth = drag.width; value.textDesign?.autoWidth = false }
        if drag.changedHeight { value.textBoxHeight = drag.height }
        return value
    }
}
