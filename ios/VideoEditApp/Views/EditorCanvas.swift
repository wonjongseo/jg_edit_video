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
    var canvasDisplayRatio: String? {
        if let draft = canvasDraft { return draft.ratio }
        return project.canvas
    }

    var canvasScopeLabel: String {
        guard let draft = canvasDraft else { return AppString.currentClip.localized }
        if draft.allClips { return AppString.allClipsValue.format( Int64(project.clips.count)) }
        return draft.additionalClipIDs.isEmpty ? AppString.currentClip.localized : AppString.selectedClipsValue.format( Int64(draft.additionalClipIDs.count + 1))
    }

    func beginCanvasMode() {
        guard !overlayDraftMode, !audioMode, !audioBusy, !importing, !canvasMode, effectDraft == nil,
              colorDraft == nil, !project.clips.isEmpty else { return }
        let atPlayhead = editorProject.mainClipIndex.clip(at: playhead)
        guard let clip = (selectedTrack == nil ? selectedClip : atPlayhead) ?? atPlayhead ?? project.clips.last,
              clip.duration > 0 else { return }
        pausePlayback()
        canvasReturnPosition = (playhead, timelineViewportOffset)
        selectMainTimelineClip(clip); activeTool = .canvas
        canvasDraft = CanvasEditDraft(clip: clip, ratio: project.canvas)
        canvasSessionID = UUID(); canvasDraftFiles = []; canvasImporting = false
        canvasSourceSize = .zero; canvasPreviewRatio = nil
        canvasOriginalAspect = 1
        customRatioVisible = false
        canvasDragOrigin = nil; canvasPinchBase = nil; canvasSnap = .init()
        syncCanvasBackgroundControls(selectTab: !browseMemory.canvasVisited)
        browseMemory.canvasVisited = true
        let start = clipStart(clip)
        if playhead < start || playhead >= start + clip.duration { playhead = start + min(0.1, clip.duration / 2) }
        canvasMode = true
        refreshPreview()
        let session = canvasSessionID
        let projectID = project.id
        let first = project.clips.first
        Task { @MainActor in
            let size = await canvasMediaSize(clip, projectID: projectID)
            guard canvasSessionID == session, canvasDraft?.original.id == clip.id else { return }
            canvasSourceSize = size
            if let first {
                let original = await canvasMediaSize(first, projectID: projectID, includeCrop: false)
                guard canvasSessionID == session else { return }
                if original.width > 0, original.height > 0 {
                    canvasOriginalAspect = Double(original.width / original.height)
                }
            }
        }
    }

    func canvasMediaSize(_ clip: EditClip, projectID: UUID, includeCrop: Bool = true) async -> CGSize {
        let asset = AVURLAsset(url: library.mediaURL(for: clip, projectID: projectID))
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize),
              let preferred = try? await track.load(.preferredTransform) else { return .zero }
        let oriented = CGRect(origin: .zero, size: size).applying(preferred).standardized.size
        return includeCrop ? ClipCropGeometry.contentSize(source: oriented, clip: clip)
            : ClipCropGeometry.stageSize(source: oriented, degrees: clip.rotationDegrees ?? 0)
    }

    func discardCanvasDraft(keeping files: Set<String> = []) {
        cancelCanvasPreviewTasks()
        canvasSessionID = UUID()
        for name in canvasDraftFiles where !files.contains(name) {
            try? FileManager.default.removeItem(at: library.projectFile(name, projectID: project.id))
        }
        canvasDraftFiles = []; canvasDraft = nil; canvasMode = false
        canvasPlayAfterBuild = false; canvasBuiltRevision = nil; canvasRenderedRevision = nil
        canvasDragOrigin = nil; canvasPinchBase = nil; canvasSnap = .init()
        canvasImporting = false; backgroundItem = nil; canvasPreviewRatio = nil
        if let position = canvasReturnPosition {
            playhead = min(project.duration, max(0, position.time)); timelineViewportOffset = position.offset
        }
        canvasReturnPosition = nil
    }

    func finishCanvasMode(save: Bool) {
        guard let draft = canvasDraft else { return }
        pausePlayback()
        if save {
            guard !canvasImporting, project.clips.contains(where: { $0 == draft.original }) else { return }
            let clips = draft.applying(to: project.clips)
            if clips != project.clips || draft.ratio != project.canvas {
                var next = project
                next.clips = clips; next.canvas = draft.ratio
                guard commitEditorChange(next) else { return }
            }
        }
        discardCanvasDraft(keeping: Set(project.clips.compactMap(\.backgroundFile)))
        returnFromMainClipGlobalTool()
        refreshPreview()
    }

    func ensureCanvasPreviewTarget() {
        guard let draft = canvasDraft else { return }
        let current = editorProject.mainClipIndex.clip(at: playhead)
        if current.map({ draft.affects($0) }) != true {
            playhead = clipStart(draft.original) + min(0.1, draft.original.duration / 2)
        }
    }

    func updateCanvasClip(immediate: Bool = true, _ change: (inout EditClip) -> Void) {
        guard var draft = canvasDraft else { return }
        change(&draft.clip)
        guard draft != canvasDraft else { return }
        canvasPlayAfterBuild = false
        canvasDraft = draft
        ensureCanvasPreviewTarget()
        scheduleCanvasPreview(immediate: immediate)
    }

    func setCanvasRatio(_ value: String?) {
        guard var draft = canvasDraft, draft.ratio != value else { return }
        canvasPlayAfterBuild = false
        draft.ratio = value; canvasDraft = draft
        scheduleCanvasPreview(immediate: true)
    }

    func setCanvasScope(all: Bool, ids: Set<UUID> = []) {
        guard var draft = canvasDraft else { return }
        draft.allClips = all; draft.additionalClipIDs = ids.subtracting([draft.original.id])
        // 범위 토글만으로 기존 크기·위치나 배경을 덮어쓰지 않습니다.
        draft.copyPlacement = false; draft.copyBackground = false
        canvasDraft = draft
        ensureCanvasPreviewTarget()
        scheduleCanvasPreview(immediate: true)
    }

    func syncCanvasBackgroundControls(selectTab: Bool = true) {
        switch CanvasBackdrop.parse(canvasDraft?.clip.backdrop) {
        case .solid(let hex): if selectTab { canvasBackgroundTab = .solid }; canvasSolidHex = hex
        case .gradient(let a, let b, let angle):
            if selectTab { canvasBackgroundTab = .gradient }; canvasGradientA = a; canvasGradientB = b; canvasGradientAngle = angle
        case .blur: if selectTab { canvasBackgroundTab = .blur }
        case .pattern: if selectTab { canvasBackgroundTab = .pattern }
        case .image: if selectTab { canvasBackgroundTab = .photos }
        }
    }

    func chooseCanvasBackground(_ style: CanvasBackdrop, immediate: Bool = true) {
        updateCanvasClip(immediate: immediate) {
            $0.backdrop = style.storage
            if style != .image { $0.backgroundFile = nil }
        }
    }

    func importCanvasBackground(_ item: PhotosPickerItem) {
        let session = canvasSessionID, projectID = project.id
        canvasImporting = true
        Task { @MainActor in
            defer {
                if canvasSessionID == session { canvasImporting = false; backgroundItem = nil }
            }
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 4096
                      ] as CFDictionary),
                      let encoded = UIImage(cgImage: frame).jpegData(compressionQuality: 0.92) else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                guard canvasSessionID == session, canvasDraft != nil, project.id == projectID else { return }
                let name = "background_\(UUID().uuidString).jpg"
                try encoded.write(to: library.projectFile(name, projectID: projectID), options: .atomic)
                canvasDraftFiles.insert(name)
                updateCanvasClip { $0.backgroundFile = name; $0.backdrop = "image" }
                canvasBackgroundTab = .photos
            } catch {
                if canvasSessionID == session { importError = error.localizedDescription }
            }
        }
    }

    func canvasPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let stored = landscape ? canvasLandscapePanelFraction : canvasPortraitPanelFraction
        return StickerPanelLayout.fraction(stored.isFinite ? stored : 0.65, available: available,
                                           landscape: landscape, translation: translation)
    }

    func saveCanvasPanelFraction(_ value: CGFloat, landscape: Bool) {
        if landscape { canvasLandscapePanelFraction = Double(value) }
        else { canvasPortraitPanelFraction = Double(value) }
    }



    @ViewBuilder
    func canvasEditorLayout(size: CGSize) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        EditorResizableSplit(size: size, storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: AppString.canvasEditingPanelSize.rawValue,
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: AnyView(canvasVideoPreview), panel: AnyView(canvasPanel))
    }

    var canvasVideoPreview: some View {
        VStack(spacing: 0) {
            canvasPreview.frame(maxWidth: .infinity, maxHeight: .infinity)
            effectPreviewTransport
        }
    }

    func canvasVisibleSize(in size: CGSize) -> CGSize {
        guard previewCanvas.width > 0, previewCanvas.height > 0 else { return .zero }
        let scale = min(size.width / previewCanvas.width, size.height / previewCanvas.height)
        return CGSize(width: previewCanvas.width * scale, height: previewCanvas.height * scale)
    }

    var canvasPosition: CGPoint {
        guard let clip = canvasDraft?.clip else { return CGPoint(x: 0.5, y: 0.5) }
        return CanvasPlacement.center(source: canvasSourceSize, canvas: previewCanvas, clip: clip)
    }

    var canvasPreview: some View {
        GeometryReader { geo in
            let visible = canvasVisibleSize(in: geo.size)
            let bounds = CGRect(x: (geo.size.width - visible.width) / 2, y: (geo.size.height - visible.height) / 2,
                                width: visible.width, height: visible.height)
            ZStack {
                preview
                if canvasSnap.x || canvasSnap.y {
                    ZStack {
                        if canvasSnap.x { Rectangle().fill(.red).frame(width: 1.5, height: visible.height) }
                        if canvasSnap.y { Rectangle().fill(.red).frame(width: visible.width, height: 1.5) }
                    }.position(x: geo.size.width / 2, y: geo.size.height / 2).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(canvasPanGesture(bounds: bounds, visible: visible))
            .simultaneousGesture(canvasMagnifyGesture())
            .onChange(of: canvasPanActive) { _, active in
                if !active && canvasDragOrigin != nil {
                    canvasDragOrigin = nil; canvasSnap = .init()
                    scheduleCanvasPreview(immediate: true)
                }
            }
            .onChange(of: canvasPinchActive) { _, active in
                if !active && canvasPinchBase != nil {
                    canvasPinchBase = nil
                    scheduleCanvasPreview(immediate: true)
                }
            }
        }
    }

    func canvasPanGesture(bounds: CGRect, visible: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .updating($canvasPanActive) { _, active, _ in active = true }
            .onChanged { value in
                guard canvasTab == .scaleAndPosition, canvasDraft != nil, canvasSourceSize.width > 0,
                      bounds.contains(value.startLocation), visible.width > 0, visible.height > 0,
                      canvasPinchBase == nil, !previewLoading || canvasDragOrigin != nil else { return }
                if canvasDragOrigin == nil {
                    ensureCanvasPreviewTarget()
                    canvasDragOrigin = canvasPosition; pausePlayback()
                }
                guard let base = canvasDragOrigin else { return }
                let raw = CGPoint(x: base.x + value.translation.width / visible.width,
                                  y: base.y + value.translation.height / visible.height)
                let result = CanvasCenterSnap.resolve(raw: raw, canvas: visible, previous: canvasSnap, allowOffCanvas: true)
                if result.axes != canvasSnap && ((result.axes.x && !canvasSnap.x) || (result.axes.y && !canvasSnap.y)) {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                canvasSnap = result.axes
                updateCanvasClip(immediate: false) { clip in
                    clip.canvasCenterX = Double(result.point.x); clip.canvasCenterY = Double(result.point.y)
                }
            }.onEnded { _ in
                guard canvasDragOrigin != nil else { return }
                canvasDragOrigin = nil; canvasSnap = .init()
                scheduleCanvasPreview(immediate: true)
            }
    }

    func canvasMagnifyGesture() -> some Gesture {
        MagnificationGesture().updating($canvasPinchActive) { _, active, _ in active = true }
            .onChanged { value in
            guard canvasTab == .scaleAndPosition, let draft = canvasDraft else { return }
            if canvasPinchBase == nil {
                canvasPinchBase = draft.clip.canvasScale ?? 1
                canvasDragOrigin = nil; canvasSnap = .init()
            }
            let zoom = min(3, max(0.3, (canvasPinchBase ?? 1) * Double(value)))
            updateCanvasClip(immediate: false) { $0.canvasScale = zoom }
        }.onEnded { _ in
            guard canvasPinchBase != nil else { return }
            canvasPinchBase = nil; scheduleCanvasPreview(immediate: true)
        }
    }

    var canvasPanel: some View {
        VStack(spacing: 0) {
            canvasModeHeader
            HStack(spacing: 5) {
                fxTabButton(AppString.aspectRatio_4f2b88.rawValue, icon: "rectangle", active: canvasTab == .ratio) { canvasTab = .ratio }
                    .tutorialHighlight((tutorialTip == .canvas || tutorialStep == .reframe) && canvasTab != .ratio)
                fxTabButton(AppString.scaleAndPosition.rawValue, icon: "arrow.up.left.and.arrow.down.right", active: canvasTab == .scaleAndPosition) { canvasTab = .scaleAndPosition }
                fxTabButton(AppString.background_d643b2.rawValue, icon: "square.on.square", active: canvasTab == .background) { canvasTab = .background }
            }.padding(.horizontal, 8).padding(.vertical, 3)
            if canvasTab == .scaleAndPosition { EditorResetRow { resetCanvasPlacement() } }
            ScrollView {
                Group {
                    if canvasTab == .ratio { canvasRatioContent }
                    else if canvasTab == .scaleAndPosition { canvasPlacementContent }
                    else { canvasBackgroundContent }
                }.padding(.horizontal, 10).padding(.vertical, 7)
            }.tutorialTargetViewport().editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "canvas.panel", category: canvasTab == .background ? "background:" + canvasBackgroundTab.rawValue : canvasTab.rawValue))
                .scrollDismissesKeyboard(.interactively).frame(maxHeight: .infinity)
            if canvasTab != .ratio {
                Divider()
                canvasScopeFooter
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(AppTheme.background)
            .sheet(isPresented: $canvasScopeSheet) { canvasScopePicker }
    }

    var canvasModeHeader: some View {
        EditorWorkspaceHeader(title: AppString.canvas.rawValue, subtitle: canvasImporting ? AppString.loadingImage.rawValue : nil) {
            EditorHeaderActionButton(.cancel, label: AppString.cancelCanvasEditing.rawValue) { finishCanvasMode(save: false) }
        } trailing: {
            EditorHeaderActionButton(.confirm, label: AppString.canvasApplied.rawValue) { finishCanvasMode(save: true) }
                .disabled(canvasImporting)
        }
    }

    var canvasRatios: [(String, String)] {
        [(AppString.original.rawValue, AppString.originalSize.rawValue), ("9:16", AppString.shortsReels.rawValue), ("16:9", AppString.landscapeVideo.rawValue), ("1:1", AppString.square.rawValue),
         ("4:5", AppString.feed.rawValue), ("4:3", AppString.classic.rawValue), ("3:4", AppString.portraitVideo.rawValue), ("2:3", AppString.portraitPhoto.rawValue),
         ("3:2", AppString.landscapePhoto.rawValue), ("21:9", AppString.cinema_12fe44.rawValue), ("2:1", AppString.wide.rawValue), ("5:4", AppString.photos.rawValue)]
    }

    func canvasRatioCard(_ ratio: String, subtitle: String) -> some View {
        let selected = (canvasDisplayRatio ?? AppString.original.rawValue) == ratio
        let aspect = CanvasAspectRatio.value(ratio) ?? canvasOriginalAspect
        let width = CGFloat(aspect >= 1 ? 46 : max(10, 42 * aspect))
        let height = CGFloat(aspect >= 1 ? max(10, 46 / aspect) : 42)
        return Button { customRatioVisible = false; setCanvasRatio(ratio == AppString.original.rawValue ? nil : ratio) } label: {
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 3).strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText, lineWidth: 1.6)
                    .frame(width: EditorPlatformUI.sample(width), height: EditorPlatformUI.sample(height)).frame(height: EditorPlatformUI.sample(44))
                Text(FrameLocalization.text(ratio)).font(.system(size: 12, weight: .bold))
                Text(FrameLocalization.text(subtitle)).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity).padding(.vertical, 7)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 2 : 1) }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    var canvasRatioContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(AppString.aspectRatio_519039.localized).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { showCanvasSafeArea.toggle() } label: {
                    Label(AppString.safeArea.localized, systemImage: showCanvasSafeArea ? "checkmark.square" : "square.dashed")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(showCanvasSafeArea ? AppTheme.accent : AppTheme.secondaryText)
                }.buttonStyle(.plain)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: EditorPlatformUI.sample(74)), spacing: 6)], spacing: 6) {
                ForEach(canvasRatios, id: \.0) { ratio, title in
                    canvasRatioCard(ratio, subtitle: title).id(ratio)
                        .tutorialHighlight(tutorialTip == .canvas && ratio == "9:16", priority: 10)
                }
                if let custom = canvasDisplayRatio, !canvasRatios.contains(where: { $0.0 == custom }) {
                    canvasRatioCard(custom, subtitle: AppString.custom.rawValue).id(custom)
                }
                Button {
                    if let ratio = canvasDisplayRatio?.split(separator: ":"), ratio.count == 2 {
                        customRatioWidth = String(ratio[0]); customRatioHeight = String(ratio[1])
                    }
                    customRatioVisible.toggle()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "plus").font(.system(size: 21)).frame(height: 44)
                        Text(AppString.customSettings.localized).font(.system(size: 12, weight: .bold))
                        Text(AppString.custom.localized).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                    }.frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent).id("custom")
            }.scrollTargetLayout()
            if customRatioVisible {
                let value = "\(customRatioWidth):\(customRatioHeight)"
                HStack(spacing: 6) {
                    TextField(AppString.width.localized, text: $customRatioWidth).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    Text(":")
                    TextField(AppString.height.localized, text: $customRatioHeight).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    Button(AppString.apply.localized) { setCanvasRatio(value); customRatioVisible = false }
                        .buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(CanvasAspectRatio.value(value) == nil)
                }
                if CanvasAspectRatio.value(value) == nil {
                    Text(AppString.eachValue11000Ratio110101.localized).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
            }
            autoReframeMenu
            Text(AppString.aspectRatioAppliesToTheEntireProject.localized).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }
    }

    func canvasPlacementAction(_ title: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(FrameLocalization.text(title)).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(active ? AppTheme.accent : AppTheme.primaryText)
                .background(active ? AppTheme.accent.opacity(0.14) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    func resetCanvasPlacement(fill: Bool? = nil) {
        updateCanvasClip {
            $0.canvasFill = fill; $0.canvasScale = nil; $0.canvasCenterX = nil; $0.canvasCenterY = nil
            $0.canvasX = nil; $0.canvasY = nil; $0.alignment = nil
        }
    }

    var canvasPlacementContent: some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Text(AppString.dragVideoInThePreviewOrPinchToZoom.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).id("instructions")
            HStack(spacing: 6) {
                canvasPlacementAction(AppString.fit_56bee4.rawValue, icon: "arrow.down.right.and.arrow.up.left", active: canvasDraft?.clip.canvasFill != true) {
                    resetCanvasPlacement(fill: false)
                }
                canvasPlacementAction(AppString.fill.rawValue, icon: "arrow.up.left.and.arrow.down.right", active: canvasDraft?.clip.canvasFill == true) {
                    resetCanvasPlacement(fill: true)
                }
            }.id("fit")
            canvasPrecisionSlider(AppString.scale.rawValue, value: canvasDraft?.clip.canvasScale ?? 1, range: 0.3...3, multiplier: 100, resetValue: 1) { value in
                updateCanvasClip(immediate: false) { $0.canvasScale = value }
            }.id("zoom")
            Text(AppString.center0RelativeToCanvasWidthHeight.localized).font(.caption2).foregroundStyle(AppTheme.secondaryText)
            canvasPrecisionSlider(AppString.horizontalX.rawValue, value: EditorPositionCoordinates.offset(canvasPosition.x), range: EditorPositionCoordinates.offsetRange, multiplier: 100, resetValue: 0) { value in
                setCanvasPosition(x: EditorPositionCoordinates.stored(value))
            }.id("position.x")
            canvasPrecisionSlider(AppString.verticalY.rawValue, value: EditorPositionCoordinates.offset(canvasPosition.y), range: EditorPositionCoordinates.offsetRange, multiplier: 100, resetValue: 0) { value in
                setCanvasPosition(y: EditorPositionCoordinates.stored(value))
            }.id("position.y")
            HStack {
                Text(AppString.alignPosition.localized).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(AppString.center_ad48b3.localized) { updateCanvasClip { $0.canvasCenterX = 0.5; $0.canvasCenterY = 0.5 } }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.accent)
            }
            HStack(spacing: 6) {
                canvasPlacementAction(AppString.left.rawValue, icon: "align.horizontal.left") { alignCanvas(x: 0) }
                canvasPlacementAction(AppString.right.rawValue, icon: "align.horizontal.right") { alignCanvas(x: 1) }
                canvasPlacementAction(AppString.top_e0bebb.rawValue, icon: "align.vertical.top") { alignCanvas(y: 0) }
                canvasPlacementAction(AppString.bottom_8f2ea9.rawValue, icon: "align.vertical.bottom") { alignCanvas(y: 1) }
            }.id("position")
            Text(AppString.snapsToTheCenterAndShowsARedAlignmentGuide.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }.scrollTargetLayout()
    }

    func canvasPrecisionSlider(_ title: String, value: Double, range: ClosedRange<Double>, multiplier: Double, resetValue: Double,
                               change: @escaping (Double) -> Void) -> some View {
        let safe = min(range.upperBound, max(range.lowerBound, value.isFinite ? value : 0))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(FrameLocalization.text(title)).font(.system(size: 12, weight: .medium))
                Spacer()
                EditorNumericValueButton(label: title, value: safe, range: range, format: "%.1f%%",
                                         multiplier: multiplier, resetValue: resetValue, onChange: change)
            }
            Slider(value: Binding(get: { safe }, set: change), in: range, step: 0.005)
                .tint(AppTheme.accent).accessibilityLabel(Text(FrameLocalization.text(title)))
        }
    }

    func setCanvasPosition(x: Double? = nil, y: Double? = nil) {
        let current = canvasPosition
        // Explicit normalized center coordinates use the same coordinate system
        // as direct preview dragging. 0% in the UI is the center.
        updateCanvasClip(immediate: false) { clip in
            CanvasPlacement.setCenter(&clip, x: x, y: y, current: current)
        }
    }

    func alignCanvas(x: Double? = nil, y: Double? = nil) {
        updateCanvasClip {
            if let x { $0.canvasCenterX = nil; $0.canvasX = x }
            if let y { $0.canvasCenterY = nil; $0.canvasY = y }
        }
    }

    func canvasColor(_ hex: String) -> Color { Color(uiColor: OverlayArtwork.color(hex: hex) ?? .black) }

    func canvasBackgroundCard<Content: View>(_ label: String, selected: Bool,
                                                      action: @escaping () -> Void, @ViewBuilder thumbnail: () -> Content) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                thumbnail().frame(height: EditorPlatformUI.sample(44)).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 7))
                Text(FrameLocalization.text(label)).font(.system(size: EditorPlatformUI.label(10), weight: selected ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }.padding(5).frame(maxWidth: .infinity)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 2 : 1) }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    var canvasBackgroundContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach([EditorPanelTab.solid, .gradient, .blur, .pattern, .photos], id: \.self) { title in
                        Button { canvasBackgroundTab = title } label: {
                            Text(title.titleKey.localized).font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 32)
                                .foregroundStyle(canvasBackgroundTab == title ? AppTheme.accentForeground : AppTheme.secondaryText)
                                .background(canvasBackgroundTab == title ? AppTheme.accent : AppTheme.elevated, in: Capsule())
                        }.buttonStyle(.plain).id(title)
                    }
                }.scrollTargetLayout()
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "canvas.background.categories"), anchor: .leading)
            switch canvasBackgroundTab {
            case .gradient: canvasGradientContent
            case .blur: canvasBlurContent
            case .pattern: canvasPatternContent
            case .photos: canvasPhotoContent
            default: canvasSolidContent
            }
            Text(AppString.aVideoFillingTheScreenMayCoverTheBackground.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            Button(AppString.adjustScaleAndPosition.localized, systemImage: "arrow.up.left.and.arrow.down.right") { canvasTab = .scaleAndPosition }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent)
        }
    }

    var canvasSolidContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: EditorPlatformUI.sample(50)), spacing: 5)], spacing: 5) {
                ForEach(CanvasBackdrop.solids, id: \.1) { title, hex in
                    canvasBackgroundCard(title, selected: CanvasBackdrop.parse(canvasDraft?.clip.backdrop) == .solid(hex)) {
                        canvasSolidHex = hex; chooseCanvasBackground(.solid(hex))
                    } thumbnail: { canvasColor(hex) }.id(hex)
                }
            }.scrollTargetLayout()
            HStack(spacing: 8) {
                ColorPicker(AppString.custom.localized, selection: Binding(
                    get: { canvasColor(CanvasBackdrop.hex(canvasSolidHex) ?? "000000") },
                    set: { value in
                        if let hex = OverlayArtwork.hexString(for: UIColor(value)) {
                            canvasSolidHex = hex; chooseCanvasBackground(.solid(hex), immediate: false)
                        }
                    }), supportsOpacity: false)
                    .font(.system(size: 12)).frame(minWidth: 100)
                TextField("HEX", text: $canvasSolidHex).textInputAutocapitalization(.characters)
                    .autocorrectionDisabled().textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                Button(AppString.apply.localized) {
                    if let hex = CanvasBackdrop.hex(canvasSolidHex) { canvasSolidHex = hex; chooseCanvasBackground(.solid(hex)) }
                }.font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).disabled(CanvasBackdrop.hex(canvasSolidHex) == nil)
            }
        }
    }

    func canvasGradient(_ a: String, _ b: String, angle: Double) -> LinearGradient {
        let radians = angle * .pi / 180
        let dx = cos(radians) * 0.5, dy = sin(radians) * 0.5
        return LinearGradient(colors: [canvasColor(a), canvasColor(b)],
                              startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                              endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    func applyCanvasGradient() {
        chooseCanvasBackground(.gradient(canvasGradientA, canvasGradientB, canvasGradientAngle), immediate: false)
    }

    var canvasGradientContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: EditorPlatformUI.sample(70)), spacing: 6)], spacing: 6) {
                ForEach(CanvasBackdrop.gradients, id: \.0) { title, a, b in
                    canvasBackgroundCard(title, selected: CanvasBackdrop.parse(canvasDraft?.clip.backdrop) == .gradient(a,b,45)) {
                        canvasGradientA = a; canvasGradientB = b; canvasGradientAngle = 45
                        chooseCanvasBackground(.gradient(a,b,45))
                    } thumbnail: { canvasGradient(a,b,angle: 45) }.id(title)
                }
            }.scrollTargetLayout()
            RoundedRectangle(cornerRadius: 8).fill(canvasGradient(canvasGradientA, canvasGradientB, angle: canvasGradientAngle)).frame(height: 40)
            HStack {
                ColorPicker(AppString.startColor.localized, selection: Binding(get: { canvasColor(canvasGradientA) }, set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) { canvasGradientA = hex; applyCanvasGradient() }
                }), supportsOpacity: false)
                ColorPicker(AppString.endColor.localized, selection: Binding(get: { canvasColor(canvasGradientB) }, set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) { canvasGradientB = hex; applyCanvasGradient() }
                }), supportsOpacity: false)
            }.font(.system(size: 12))
            HStack {
                Text(AppString.direction.localized).font(.system(size: 12, weight: .medium))
                Slider(value: Binding(get: { canvasGradientAngle }, set: { value in
                    canvasGradientAngle = value; applyCanvasGradient()
                }), in: 0...360, step: 1, onEditingChanged: { if !$0 { scheduleCanvasPreview(immediate: true) } })
                    .tint(AppTheme.accent).accessibilityLabel(AppString.gradientDirection.localized)
                Text("\(Int(canvasGradientAngle))°").font(.system(size: 12, design: .monospaced))
            }
            Button(AppString.applyGradient.localized) { chooseCanvasBackground(.gradient(canvasGradientA, canvasGradientB, canvasGradientAngle)) }
                .font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
        }
    }

    var canvasBlurContent: some View {
        let style = CanvasBackdrop.parse(canvasDraft?.clip.backdrop)
        let strength: Double = { if case .blur(let value) = style { return value }; return 0.5 }()
        return VStack(alignment: .leading, spacing: 10) {
            Button { chooseCanvasBackground(.blur(strength)) } label: {
                Label(AppString.blurVideoBackground.localized, systemImage: "drop.halffull").font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(10)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).foregroundStyle(style == .blur(strength) ? AppTheme.accent : AppTheme.primaryText)
            HStack {
                Text(AppString.blurIntensity.localized).font(.system(size: 12, weight: .medium))
                Spacer()
                Text("\(Int((strength * 100).rounded()))%").font(.system(size: 12, design: .monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value: Binding(get: {
                if case .blur(let value) = CanvasBackdrop.parse(canvasDraft?.clip.backdrop) { return value }; return 0.5
            }, set: { chooseCanvasBackground(.blur($0), immediate: false) }), in: 0...1,
                   onEditingChanged: { if !$0 { scheduleCanvasPreview(immediate: true) } })
                .tint(AppTheme.accent).accessibilityLabel(AppString.backgroundBlur.localized)
        }.scrollTargetLayout()
    }

    func canvasPatternSample(_ id: String, a: String, b: String) -> some View {
        Canvas { context, size in
            let step = max(5, min(size.width, size.height) / 8)
            let columns = Int(ceil(size.width / step)) + 1, rows = Int(ceil(size.height / step)) + 1
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(canvasColor(a)))
            for row in 0..<rows {
                for col in 0..<columns {
                    let x = CGFloat(col) * step, y = CGFloat(row) * step
                    var path = Path()
                    if id == "dots" {
                        path.addEllipse(in: CGRect(x: x + step * 0.35, y: y + step * 0.35, width: step * 0.3, height: step * 0.3))
                    } else if id == "checker" {
                        if (row + col) % 2 == 0 { path.addRect(CGRect(x: x, y: y, width: step, height: step)) }
                    } else if id == "stripes" {
                        path.move(to: CGPoint(x: x, y: y + step)); path.addLine(to: CGPoint(x: x + step, y: y))
                        context.stroke(path, with: .color(canvasColor(b)), lineWidth: step * 0.4)
                        continue
                    } else if id == "paper" {
                        path.addRect(CGRect(x: x + step * 0.3, y: y + step * 0.6, width: step * 0.25, height: 0.7))
                    } else {
                        path.addRect(CGRect(x: x, y: y, width: step, height: 0.7))
                        path.addRect(CGRect(x: x, y: y, width: 0.7, height: step))
                    }
                    context.fill(path, with: .color(canvasColor(b)))
                }
            }
        }
    }

    var canvasPatternContent: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: EditorPlatformUI.sample(88)), spacing: 6)], spacing: 6) {
            ForEach(CanvasBackdrop.patterns, id: \.0) { id, title, a, b in
                canvasBackgroundCard(title, selected: CanvasBackdrop.parse(canvasDraft?.clip.backdrop) == .pattern(id)) {
                    chooseCanvasBackground(.pattern(id))
                } thumbnail: { canvasPatternSample(id, a: a, b: b) }.id(id)
            }
        }.scrollTargetLayout()
    }

    var canvasPhotoContent: some View {
        VStack(spacing: 8) {
            if let clip = canvasDraft?.clip, clip.backdrop == "image", let file = clip.backgroundFile,
               let image = UIImage(contentsOfFile: library.projectFile(file, projectID: project.id).path) {
                Image(uiImage: image).resizable().scaledToFill().frame(height: EditorPlatformUI.sample(84)).frame(maxWidth: .infinity)
                    .clipped().clipShape(RoundedRectangle(cornerRadius: 9))
            }
            Button { showBackgroundPicker = true } label: {
                Label(canvasImporting ? AppString.loadingPhoto.localized : AppString.importPhoto.localized, systemImage: "photo.badge.plus")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).padding(12)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).foregroundStyle(AppTheme.accent).disabled(canvasImporting)
            if canvasDraft?.clip.backdrop == "image" {
                Button(AppString.removePhotoBackground.localized, role: .destructive) { chooseCanvasBackground(.solid("000000")); syncCanvasBackgroundControls() }
                    .font(.system(size: 12))
            }
        }
    }

    @ViewBuilder
    var canvasScopeFooter: some View {
        // 이전 비율 안내 줄을 별도 표시하지 않습니다.
        if canvasTab != .ratio {
            HStack(spacing: 8) {
                Text(verbatim: canvasScopeLabel).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                Button { canvasScopeSheet = true } label: {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canvasDraft?.additionalClipIDs.isEmpty == false ? AppTheme.accent : AppTheme.secondaryText).frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(AppString.selectClipsToApply.localized)
                    .disabled(project.clips.count <= 1)
                AllClipsScopeButton(isOn: canvasDraft?.allClips == true) {
                    setCanvasScope(all: canvasDraft?.allClips != true)
                }.disabled(project.clips.count <= 1)
            }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
        }
    }

    var canvasScopePicker: some View {
        NavigationStack {
            List {
                Section(AppString.theCurrentClipIsAlwaysIncluded.localized) {
                    ForEach(Array(project.clips.enumerated()), id: \.element.id) { index, clip in
                        Button {
                            guard let draft = canvasDraft, clip.id != draft.original.id else { return }
                            var ids = draft.allClips ? Set(project.clips.map(\.id).filter { $0 != draft.original.id }) : draft.additionalClipIDs
                            if ids.contains(clip.id) { ids.remove(clip.id) } else { ids.insert(clip.id) }
                            setCanvasScope(all: false, ids: ids)
                        } label: {
                            HStack {
                                Image(systemName: canvasDraft?.affects(clip) == true ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(AppTheme.accent)
                                Text(AppString.clipValue.format( Int64(index + 1))).foregroundStyle(AppTheme.primaryText)
                                Spacer()
                                Text(verbatim: clip.duration.timeLabel).font(.caption).foregroundStyle(AppTheme.secondaryText)
                            }
                        }.disabled(clip.id == canvasDraft?.original.id)
                    }
                }
                Section { Text(AppString.applyCurrentTabSettingsAndChangesFromOtherTabsToSelectedClip_71dc5b.localized)
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText) }
            }.navigationTitle(AppString.selectClipsToApplyTo_d55ef1.localized).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { EditorHeaderActionButton(.confirm, label: AppString.canvasScopeSelected.rawValue) { canvasScopeSheet = false } } }
        }
    }
}
