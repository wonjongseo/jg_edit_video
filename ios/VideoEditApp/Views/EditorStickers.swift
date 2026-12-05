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
    // 선택/가져오기/서식 수정은 완료를 누르기 전까지 하나의 편집 세션으로 처리합니다.
    var stickerDraft: CanvasOverlay? {
        guard stickerMode, let id = editingOverlay else { return nil }
        return project.canvasOverlays.first { $0.id == id }
    }

    var overlayDraftMode: Bool { textMode || stickerMode }
    var overlayAnimationPreviewKeys: [Double]? {
        guard animationDraftPreview,
              let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) else { return nil }
        return TimelineVisualKeyTimes.overlay(item, projectDuration: editorDuration)
    }

    var animationDraftPreview: Bool {
        (textMode && textTab == "애니메이션") || (stickerMode && stickerTab == "애니메이션")
    }
    var overlayAnimationPreviewPart: OverlayAnimationState.PreviewPart {
        animationTab == "아웃" ? .exit : animationTab == "루프" ? .loop : .entrance
    }
    var overlayAnimationPreviewDuration: Double {
        guard animationDraftPreview, let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) else { return 0 }
        return OverlayAnimationState.previewDuration(for: item, duration: project.duration, part: overlayAnimationPreviewPart)
    }
    func restartOverlayAnimationPreview() {
        overlayAnimationScrubbing = false
        textAnimationPreviewTime = 0
        textAnimationPreviewRevision = UUID()
    }

    var replayOverlayAnimationButton: some View {
        Button { restartOverlayAnimationPreview() } label: {
            Label(FrameLocalization.text("효과 다시 보기"), systemImage: "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
        }.buttonStyle(.bordered).disabled(wantsPlayback || overlayAnimationPreviewDuration <= 0)
    }

    func beginStickerMode(_ existing: CanvasOverlay?, tab: String? = nil) {
        guard project.duration > 0, !overlayDraftMode, !trackingOverlay, !importing, !generatingCaptions, !generatingSpeech,
              existing?.text == nil, existing?.locked != true, existing?.hidden != true else { return }
        pausePlayback()
        stickerPreviousSelection = (activeTool, overlaySelection, selectedTrack, pipSelection)
        stickerModeOriginal = project.canvasOverlays
        stickerModeHistory = history
        stickerModeRedo = redoHistory
        stickerDraftFiles = []
        stickerMode = true
        activeTool = "스티커"
        stickerTab = tab ?? (existing == nil ? "컬렉션" : "조절")
        stickerSearchFocused = false
        stickerColorTarget = "채우기"
        animationTab = browseMemory.stickerAnimationTab
        restartOverlayAnimationPreview()
        editingOverlay = existing?.id
        overlaySelection = existing?.id
        selectedTrack = existing.map { TrackKind.overlay($0.id) }
        pipSelection = nil
        if let existing {
            let interval = existing.interval(duration: project.duration)
            if playhead < interval.lowerBound || playhead >= interval.upperBound { seek(to: interval.lowerBound) }
        }
    }

    func selectStickerAsset(_ change: (inout CanvasOverlay) -> Void) {
        guard stickerMode else { return }
        if stickerDraft != nil {
            updateOverlayDraft(change)
        } else {
            let start = min(playhead, max(0, project.duration - 0.1))
            var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, visibleFrom: start, visibleUntil: min(project.duration, start + 3))
            change(&item)
            project.overlays = project.canvasOverlays + [item]
            editingOverlay = item.id
            overlaySelection = item.id
            selectedTrack = .overlay(item.id)
            if playhead >= project.duration { seek(to: start) }
        }
        restartOverlayAnimationPreview()
    }

    func finishStickerMode(save: Bool) {
        guard stickerMode else { return }
        if wantsPlayback { pausePlayback() }
        if save { updateOverlayDraft { $0.refreshAnimationKeyframes(duration: project.duration) } }
        let final = project.canvasOverlays
        let keep = save && stickerDraft != nil
        let selected = stickerDraft
        let committed = keep ? final : stickerModeOriginal
        let usedFiles = Set(committed.compactMap(\.gifFile))
        // 이 세션에서 새로 복사한 사용하지 않는 파일만 제거합니다. 기존 프로젝트/실행 취소 파일은 보존합니다.
        for file in stickerDraftFiles where !usedFiles.contains(file) {
            try? FileManager.default.removeItem(at: library.projectFile(file, projectID: project.id))
        }
        project.overlays = stickerModeOriginal
        history = stickerModeHistory
        redoHistory = stickerModeRedo
        if keep && final != stickerModeOriginal {
            pushUndo(); project.overlays = final
            if let selected {
                rememberOverlayAnimations(selected, original: stickerModeOriginal.first { $0.id == selected.id }, sticker: true)
            }
        }
        if keep, let selected {
            overlaySelection = selected.id
            selectedTrack = .overlay(selected.id)
            activeTool = "스티커"
            if let id = selected.stickerCatalogID {
                stickerRecent = StickerCatalog.remembering(id, in: stickerIDs(stickerRecent)).joined(separator: "|")
            }
        } else if let previous = stickerPreviousSelection {
            activeTool = previous.tool
            overlaySelection = previous.overlay
            selectedTrack = previous.track
            pipSelection = previous.pip
        }
        stickerSearchFocused = false
        stickerMode = false
        stickerPreviousSelection = nil
        stickerDraftFiles = []
        stickerModeOriginal = []
        stickerModeHistory = []
        stickerModeRedo = []
        editingOverlay = nil
        resetOverlayMove()
        inspectorOpen = true
        persist()
    }

    func importSticker(_ source: URL) {
        guard stickerMode else { return }
        do {
            let directory = library.projectFile("stickers", projectID: project.id).deletingLastPathComponent()
            let file = try StickerMedia.importFile(source, into: directory)
            stickerDraftFiles.insert(file)
            selectStickerAsset { item in
                item.sticker = nil; item.shape = nil; item.stickerPackID = nil; item.gifFile = file
            }
            stickerTab = "조절"
        } catch {
            pendingStickerImportError = error.localizedDescription
        }
    }

    func stickerIDs(_ value: String) -> [String] {
        value.split(separator: "|").map(String.init)
    }

    func toggleStickerFavorite(_ id: String) {
        var items = stickerIDs(stickerFavorites)
        if items.contains(id) { items.removeAll { $0 == id } }
        else { items.insert(id, at: 0) }
        stickerFavorites = items.joined(separator: "|")
    }

    // 핸들의 폭/높이를 제외한 공간을 기준으로 비율을 유지합니다.
    func stickerEditorLayout(size: CGSize) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        return EditorResizableSplit(size: size, storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: "스티커 편집 패널 크기",
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: AnyView(effectVideoPreview), panel: AnyView(stickerModePanel()))
    }

    func stickerPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let defaultFraction: Double = landscape ? 0.55 : 0.65
        let stored = landscape ? stickerLandscapePanelFraction : stickerPortraitPanelFraction
        return StickerPanelLayout.fraction(stored.isFinite ? stored : defaultFraction, available: available,
                                           landscape: landscape, translation: translation)
    }

    func setStickerPanelFraction(_ fraction: CGFloat, landscape: Bool) {
        if landscape { stickerLandscapePanelFraction = Double(fraction) }
        else { stickerPortraitPanelFraction = Double(fraction) }
    }



    func stickerModePanel() -> some View {
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: stickerTab == "컬렉션" ? "스티커 편집" : stickerTab, subtitle: "스티커") {
                EditorHeaderActionButton(.cancel, label: "스티커 편집 취소") { finishStickerMode(save: false) }
            } trailing: {
                EditorHeaderActionButton(.confirm, label: "스티커 편집 완료") { finishStickerMode(save: true) }
                    .disabled(stickerDraft == nil)
            }
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: EditorInlinePanelMetrics.buttonSpacing) {
                    ForEach([("컬렉션", "square.grid.2x2"),
                             ("조절", "slider.horizontal.3"), ("색상", "paintpalette"),
                             ("애니메이션", "sparkles"), ("가져오기", "square.and.arrow.down")], id: \.0) { tab, icon in
                        EditorControlTab(title: tab, icon: icon, selected: stickerTab == tab) {
                            stickerSearchFocused = false
                            stickerTab = tab
                            restartOverlayAnimationPreview()
                        }.frame(minWidth: EditorPlatformUI.control(74, 94)).id(tab)
                    }
                }.scrollTargetLayout().padding(.horizontal, 10).padding(.vertical, 4)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.tabs"), anchor: .leading)
            Divider()
            if stickerTab == "컬렉션" {
                stickerCollection
            } else {
                if stickerTab == "조절", stickerDraft != nil {
                    EditorResetRow {
                        updateOverlayDraft {
                            $0.resetOverlayTransform(includePosition: false)
                            $0.stickerFlipX = nil; $0.stickerFlipY = nil; $0.stickerShadow = nil
                        }
                    }
                }
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 8) {
                    if stickerTab == "가져오기" {
                        stickerImportPanel
                    } else if let item = stickerDraft {
                        switch stickerTab {
                        case "색상": stickerColorPanel(item)
                        case "조절": stickerAdjustmentPanel(item)
                        case "애니메이션":
                            overlayAnimationPanel(item, sticker: true)
                        default: EmptyView()
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "star.square").font(.system(size: 26)).foregroundStyle(AppTheme.secondaryText)
                            Text(FrameLocalization.text("먼저 스티커를 선택해 주세요.")).font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText)
                            Button(FrameLocalization.text("컬렉션 열기")) { stickerTab = "컬렉션" }.foregroundStyle(AppTheme.accent)
                        }.padding(20)
                    }
                    }.scrollTargetLayout().padding(.vertical, 8).frame(maxWidth: .infinity)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.panel", category: stickerTab))
                    .scrollDismissesKeyboard(.interactively)
            }
        }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).background(AppTheme.surface)
        .alert(FrameLocalization.text("스티커 색상"), isPresented: $showStickerHexEditor) {
            TextField("RRGGBB", text: $stickerHexDraft).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button(FrameLocalization.text("취소"), role: .cancel) {}
            Button(FrameLocalization.text("적용")) {
                if let hex = OverlayArtwork.normalizedHex(stickerHexDraft) { applyStickerColor(hex) }
            }.disabled(OverlayArtwork.normalizedHex(stickerHexDraft) == nil)
        } message: { Text(FrameLocalization.text("6자리 HEX 색상 코드 (예: #FF6347)")) }
    }

    var stickerCollection: some View {
        let entries = StickerCatalog.filtered(category: browseMemory.sticker.category, search: browseMemory.sticker.query,
                                              recent: stickerIDs(stickerRecent), favorites: stickerIDs(stickerFavorites))
        let key = EditorBrowseKey(page: "sticker.list", category: browseMemory.sticker.category, search: browseMemory.sticker.query)
        return ScrollView(.vertical, showsIndicators: true) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: EditorPlatformUI.sample(60), maximum: EditorPlatformUI.sample(90)), spacing: 7)], spacing: 7) {
                Section {
                    ForEach(entries) { entry in stickerCollectionTile(entry).id(entry.id) }
                } header: {
                    stickerCollectionHeader(count: entries.count).id("sticker.header")
                }
            }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 8)
        }.editorBrowsePosition($browseMemory, key: key, validIDs: ["sticker.header"] + entries.map(\.id),
                               preserveViewIdentity: true).scrollDismissesKeyboard(.interactively)
    }

    func stickerCollectionHeader(count: Int) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                TextField(FrameLocalization.text("스티커 · GIF 검색"), text: $browseMemory.sticker.query).font(.system(size: 13))
                    .autocorrectionDisabled().focused($stickerSearchFocused).submitLabel(.search)
                    .onSubmit { stickerSearchFocused = false }
                if !browseMemory.sticker.query.isEmpty {
                    Button { browseMemory.sticker.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel(FrameLocalization.text("검색 지우기"))
                }
                Menu {
                    Picker(FrameLocalization.text("카테고리"), selection: $browseMemory.sticker.category) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Text(FrameLocalization.text(category)).tag(category)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 19)).foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 28, minHeight: 28)
                }.accessibilityLabel(FrameLocalization.text("스티커 카테고리 선택"))
            }.padding(9).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Button { browseMemory.sticker.category = category } label: {
                                Text(FrameLocalization.text(category)).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10)
                                    .frame(minHeight: 34)
                                    .foregroundStyle(browseMemory.sticker.category == category ? AppTheme.accent : AppTheme.secondaryText)
                                    .background(browseMemory.sticker.category == category ? AppTheme.accent.opacity(0.15) : AppTheme.elevated,
                                                in: Capsule())
                            }.accessibilityAddTraits(browseMemory.sticker.category == category ? .isSelected : []).id(category)
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.categories"), anchor: .leading)
                .onChange(of: browseMemory.sticker.category) { _, category in
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(category, anchor: .center) }
                }
            }
            if count == 0 {
                Text(verbatim: browseMemory.sticker.category == "즐겨찾기" && browseMemory.sticker.query.isEmpty ? FrameLocalization.text("별 아이콘을 눌러 즐겨찾기를 추가하세요.") : FrameLocalization.text("표시할 스티커가 없습니다."))
                    .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).padding(18)
            } else {
                HStack {
                    Text(FrameLocalization.format("%lld개", Int64(count))).font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
                    Spacer()
                    Text(verbatim: browseMemory.sticker.category == "GIF" ? FrameLocalization.text("선택하면 움직임을 미리 볼 수 있어요") : FrameLocalization.text("스타일로도 검색할 수 있어요")).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
            }
        }
    }

    func stickerCollectionTile(_ entry: StickerCatalogEntry) -> some View {
        let selected = stickerDraft?.stickerCatalogID == entry.id
        let favorite = stickerIDs(stickerFavorites).contains(entry.id)
        return ZStack(alignment: .topTrailing) {
            Button {
                stickerSearchFocused = false
                selectStickerAsset { item in entry.apply(to: &item) }
            } label: {
                VStack(spacing: 2) {
                    stickerThumbnail(entry).frame(width: EditorPlatformUI.sample(44), height: EditorPlatformUI.sample(42))
                        .overlay(alignment: .bottomLeading) {
                            if entry.isGIF {
                                Text("GIF").font(.system(size: 8, weight: .heavy))
                                    .padding(.horizontal, 3).padding(.vertical, 2)
                                    .foregroundStyle(AppTheme.accentForeground)
                                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 3))
                            } else if entry.animated {
                                Image(systemName: "play.circle.fill").font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(AppTheme.accent).background(AppTheme.surface, in: Circle())
                            }
                        }
                    Text(FrameLocalization.catalogText(entry.title)).font(.system(size: EditorPlatformUI.label(10), weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: EditorPlatformUI.sample(68))
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                    .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
            }.accessibilityLabel(entry.isGIF ? FrameLocalization.format("%@, GIF 스티커", FrameLocalization.catalogText(entry.title)) : entry.animated ? FrameLocalization.format("%@, 움직이는 스티커", FrameLocalization.catalogText(entry.title)) : FrameLocalization.catalogText(entry.title)).accessibilityAddTraits(selected ? .isSelected : [])
            Button { toggleStickerFavorite(entry.id) } label: {
                Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(favorite ? Color.yellow : AppTheme.secondaryText)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }.accessibilityLabel(FrameLocalization.format(favorite ? "%@ 즐겨찾기 해제" : "%@ 즐겨찾기 추가", FrameLocalization.catalogText(entry.title)))
        }
    }

    @ViewBuilder
    func stickerThumbnail(_ entry: StickerCatalogEntry) -> some View {
        EditorStickerPoster(entry: entry)
    }

    var stickerImportPanel: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 27)).foregroundStyle(AppTheme.accent)
            Text(FrameLocalization.text("나만의 스티커")).font(.system(size: 15, weight: .semibold))
            Text(FrameLocalization.text("PNG · JPG · GIF 등\n투명 배경과 GIF 애니메이션을 지원합니다."))
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
            Button {
                pendingStickerImportError = nil
                stickerImportError = nil
                showStickerImporter = true
            } label: {
                Label(FrameLocalization.text("파일에서 가져오기"), systemImage: "folder")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12))
            }
            Text(FrameLocalization.text("최대 50MB · GIF 300프레임")).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, 14)
    }

    func applyStickerColor(_ value: String?) {
        updateOverlayDraft { item in
            guard item.supportsStickerColor else { return }
            if stickerColorTarget == "테두리" {
                item.stickerStrokeColor = value
                if value == "transparent" { item.stickerStrokeWidth = 0 }
                else if OverlayArtwork.stickerStrokeWidth(for: item) == 0 { item.stickerStrokeWidth = 0.035 }
            } else { item.textColor = value }
        }
    }

    func stickerColorPanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 8) {
            if item.supportsStickerColor {
                let border = stickerColorTarget == "테두리"
                let color = border ? OverlayArtwork.stickerBorderColor(for: item) : OverlayArtwork.stickerFillColor(for: item)
                let selected = OverlayArtwork.hexString(for: color) ?? "FFFFFF"
                let transparent = color.cgColor.alpha == 0 || (border && OverlayArtwork.stickerStrokeWidth(for: item) == 0)
                HStack(spacing: 6) {
                    textSegment("채우기", selected: !border) { stickerColorTarget = "채우기" }
                    textSegment("테두리", selected: border) { stickerColorTarget = "테두리" }
                }.padding(.horizontal, 12)
                stickerColorControls(border: border, color: color, selected: selected, transparent: transparent)
                stickerColorSwatches(selected: selected, transparent: transparent)
                if border {
                    let width = OverlayArtwork.stickerStrokeWidth(for: item)
                    EditorLayerValueSlider(title: "두께", value: width * 100, range: 0...12, step: 0.5,
                        format: "%.1f%%", resetValue: (StickerPackLibrary.design(item.stickerPackID)?.style.defaultStroke ?? 0) * 100) { value in
                        updateOverlayDraft {
                            $0.stickerStrokeWidth = value / 100
                            if value > 0 && $0.stickerStrokeColor == "transparent" { $0.stickerStrokeColor = nil }
                        }
                    }
                }
            } else {
                Label(FrameLocalization.text("이모지와 가져온 이미지는 원본 색상을 유지합니다. 도형이나 오리지널 스티커의 색상을 변경할 수 있어요."), systemImage: "info.circle")
                    .font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText).padding(16)
            }
        }
    }

    func stickerColorControls(border: Bool, color: UIColor, selected: String, transparent: Bool) -> some View {
        SharedTextColorControls(current: color,transparent: transparent,selectedHex: selected,
            resetLabel: "기본값",isReset: false,
            onColor: { applyStickerColor($0) },
            onHex: { stickerHexDraft = selected; showStickerHexEditor = true },
            onReset: {
                updateOverlayDraft {
                    if border { $0.stickerStrokeColor = nil; $0.stickerStrokeWidth = nil }
                    else { $0.textColor = nil }
                }
            })
    }

    func stickerColorSwatches(selected: String, transparent: Bool) -> some View {
        SharedTextColorSwatches(selectedHex: transparent ? nil : selected,label: stickerColorTarget,
            allowsTransparent: true,transparent: transparent,onColor: { applyStickerColor($0) },
            onTransparent: { applyStickerColor("transparent") })
            .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.colors", category: stickerColorTarget), anchor: .leading)
            .frame(height: 83)
    }

    // 텍스트와 스티커는 같은 수치 조절 UI와 레이어 전체 불투명도를 사용합니다.
    func overlayTransformControls(_ item: CanvasOverlay, includePosition: Bool) -> some View {
        let pose = item.motionValue(at: playhead)
        let wrapped = pose.rotation.truncatingRemainder(dividingBy: 360)
        let angle = wrapped > 180 ? wrapped - 360 : wrapped < -180 ? wrapped + 360 : wrapped
        return VStack(spacing: EditorInlinePanelMetrics.controlSpacing) {
            EditorLayerValueSlider(title: "크기", value: pose.scale, range: item.overlayScaleRange, step: 0.01,
                format: "%.0f%%", multiplier: 100, resetValue: 1) { value in
                updateOverlayDraft { $0.setScale(value, at: playhead) }
            }
            EditorLayerValueSlider(title: "회전", value: angle, range: -180...180, step: 1,
                format: "%.0f°", resetValue: 0) { value in
                updateOverlayDraft { $0.setRotation(pose.rotation + value - angle, at: playhead) }
            }
            if includePosition {
                EditorLayerValueSlider(title: "가로 위치", value: EditorPositionCoordinates.offset(pose.position.x),
                    range: EditorPositionCoordinates.offsetRange, step: 0.005, format: "%+.0f%%", multiplier: 100, resetValue: 0) { value in
                    updateOverlayDraft { $0.setStaticPosition(CGPoint(x: EditorPositionCoordinates.stored(value), y: $0.motionValue(at: playhead).position.y), at: playhead) }
                }
                EditorLayerValueSlider(title: "세로 위치", value: EditorPositionCoordinates.offset(pose.position.y),
                    range: EditorPositionCoordinates.offsetRange, step: 0.005, format: "%+.0f%%", multiplier: 100, resetValue: 0) { value in
                    updateOverlayDraft { $0.setStaticPosition(CGPoint(x: $0.motionValue(at: playhead).position.x, y: EditorPositionCoordinates.stored(value)), at: playhead) }
                }
            }
            EditorLayerValueSlider(title: "불투명도", value: pose.opacity, range: 0...1, step: 0.01,
                format: "%.0f%%", multiplier: 100, resetValue: 1) { value in
                updateOverlayDraft { $0.setOpacity(value, at: playhead) }
            }
        }
    }

    func stickerAdjustmentPanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: EditorInlinePanelMetrics.controlSpacing) {
            overlayTransformControls(item, includePosition: false).padding(.horizontal, 12)
            HStack(spacing: 6) {
                textFormatToggle("좌우 반전", icon: "arrow.left.and.right", selected: item.stickerFlipX == true) {
                    updateOverlayDraft { $0.stickerFlipX = $0.stickerFlipX != true }
                }
                textFormatToggle("상하 반전", icon: "arrow.up.and.down", selected: item.stickerFlipY == true) {
                    updateOverlayDraft { $0.stickerFlipY = $0.stickerFlipY != true }
                }
                textFormatToggle("그림자", icon: "square.on.square", selected: item.stickerShadow == true) {
                    updateOverlayDraft { $0.stickerShadow = $0.stickerShadow != true }
                }
            }.padding(.horizontal, 12)

            Text(FrameLocalization.text("캔버스에서 드래그, 두 손가락 확대·회전으로도 조절할 수 있어요."))
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
        }
    }

    // 애니메이션 탭, 프리셋, 속도/길이, 다시 보기, 키프레임 진입을 완전히 공유합니다.
    func overlayAnimationPanel(_ item: CanvasOverlay, sticker: Bool) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                ForEach([("인", "시작"), ("아웃", "종료"), ("루프", "반복")], id: \.0) { value, label in
                    textSegment(label, selected: animationTab == value) {
                        animationTab = value
                        if sticker { browseMemory.stickerAnimationTab = value }
                        else { browseMemory.textAnimationTab = value }
                        restartOverlayAnimationPreview()
                    }
                }
            }.padding(.horizontal, 12).padding(.top, 8).id("animation.tabs")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { textAnimationOptions(item) }
                    .scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: sticker ? "sticker.animation" : "text.options", category: animationTab), anchor: .leading).id("options")
            textAnimationTiming(item).id("timing")
            if VisualMotionChannel.transformChannels.contains(where: { item.visualTracks[$0]?.isEmpty == false }) ||
                item.visualTracks.hasIndependentPosition {
                Text(FrameLocalization.text("기존 키프레임과 선택한 효과가 함께 적용됩니다."))
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
            }
            replayOverlayAnimationButton.id("animation.replay")
            Button(FrameLocalization.text("키프레임 편집"), systemImage: "diamond") {
                // 부모 초안을 중간 커밋하지 않습니다. 확인 한 번으로 전체 적용, 취소 시 부모로 복귀.
                overlayMotionFromSticker = sticker
                if sticker { stickerMode = false } else { textMode = false }
                beginMotionEditor(target: .overlay(item.id))
                if motionDraft == nil {
                    overlayMotionFromSticker = nil
                    if sticker { stickerMode = true } else { textMode = true }
                }
            }.font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                .disabled(item.locked == true || item.hidden == true ||
                    (!sticker && titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
    }

}

private struct EditorStickerPoster: View {
    let entry: StickerCatalogEntry
    @Environment(\.editorPanelResizing) private var resizing
    @State private var poster: UIImage?
    @State private var loadedID: String?

    var body: some View {
        Group {
            if case .emoji(let value) = entry.kind {
                Text(verbatim: value).font(.system(size: 30))
            } else if let poster {
                Image(uiImage: poster).resizable().scaledToFit()
            } else {
                Image(systemName: loadedID == entry.id ? "exclamationmark.triangle" : "photo")
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }
        .task(id: entry.id + "|" + String(resizing)) { @MainActor in
            guard !resizing, loadedID != entry.id else { return }
            do { try await Task.sleep(for: .milliseconds(80)); try Task.checkCancellation() }
            catch { return }
            switch entry.kind {
            case .emoji: break
            case .gif(let file): poster = StickerGIFLibrary.thumbnail(file)
            default:
                var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
                entry.apply(to: &item)
                poster = OverlayArtwork.previewImage(for: item, size: CGSize(width: 96, height: 96), fontSize: nil)
            }
            loadedID = entry.id
        }
    }
}
