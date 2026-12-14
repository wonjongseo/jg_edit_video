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
        (textMode && textTab == .animation) || (stickerMode && stickerTab == .animation)
    }
    var overlayAnimationPreviewPart: OverlayAnimationState.PreviewPart {
        animationTab == .exit ? .exit : animationTab == .loop ? .loop : .entrance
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
            Label(AppString.replayEffect.localized, systemImage: "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
        }.buttonStyle(.bordered).disabled(wantsPlayback || overlayAnimationPreviewDuration <= 0)
    }

    func beginStickerMode(_ existing: CanvasOverlay?, tab: EditorPanelTab? = nil) {
        guard project.duration > 0, !overlayDraftMode, !trackingOverlay, !importing, !generatingCaptions, !generatingSpeech,
              existing?.text == nil, existing?.locked != true, existing?.hidden != true else { return }
        pausePlayback()
        stickerPreviousSelection = (activeTool, overlaySelection, selectedTrack, pipSelection)
        stickerModeOriginal = project.canvasOverlays
        stickerModeHistory = history
        stickerModeRedo = redoHistory
        stickerDraftFiles = []
        stickerMode = true
        activeTool = .sticker
        stickerTab = tab ?? (existing == nil ? .collection : .stickerAdjust)
        stickerSearchFocused = false
        stickerColorTarget = .fill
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
        if keep {
            guard commitOverlayWorkspace(original: stickerModeOriginal, final: final,
                originalUndo: stickerModeHistory, originalRedo: stickerModeRedo) else { return }
            if final != stickerModeOriginal, let selected {
                rememberOverlayAnimations(selected, original: stickerModeOriginal.first { $0.id == selected.id }, sticker: true)
            }
        } else {
            project.overlays = stickerModeOriginal
            history = stickerModeHistory; redoHistory = stickerModeRedo
        }
        let usedFiles = Set(committed.compactMap(\.gifFile))
        // 저장 실패 시 초안 파일을 지우지 않고, 성공/취소 후 미사용 신규 파일만 정리합니다.
        for file in stickerDraftFiles where !usedFiles.contains(file) {
            try? FileManager.default.removeItem(at: library.projectFile(file, projectID: project.id))
        }
        if keep, let selected {
            overlaySelection = selected.id
            selectedTrack = .overlay(selected.id)
            activeTool = .sticker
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
            stickerTab = .stickerAdjust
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
            defaultFraction: sharedDetailDefault(landscape: landscape), label: AppString.stickerEditorPanelSize.rawValue,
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
            EditorWorkspaceHeader(title: stickerTab == .collection ? AppString.editSticker.rawValue : (stickerDraft?.drawing != nil && stickerTab == .stickerAdjust ? AppString.transform.rawValue : stickerTab.displayKey), subtitle: stickerDraft?.drawing == nil ? AppString.sticker.rawValue : AppString.freehandDrawing.rawValue) {
                EditorHeaderActionButton(.cancel, label: AppString.cancelStickerEditing.rawValue) { finishStickerMode(save: false) }
            } trailing: {
                EditorHeaderActionButton(.confirm, label: AppString.finishStickerEditing.rawValue) { finishStickerMode(save: true) }
                    .disabled(stickerDraft == nil)
            }
            Divider()
            if stickerDraft?.drawing == nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: EditorInlinePanelMetrics.buttonSpacing) {
                    ForEach([(EditorPanelTab.collection, "square.grid.2x2"),
                             (.stickerAdjust, "slider.horizontal.3"), (.color, "paintpalette"),
                             (.animation, "sparkles"), (.importText, "square.and.arrow.down")].filter { stickerDraft?.drawing == nil || [.stickerAdjust, .animation].contains($0.0) }, id: \.0) { tab, icon in
                        EditorControlTab(title: tab.displayKey, icon: icon, selected: stickerTab == tab) {
                            stickerSearchFocused = false
                            stickerTab = tab
                            restartOverlayAnimationPreview()
                        }.frame(minWidth: EditorPlatformUI.control(74, 94)).id(tab.rawValue)
                            .tutorialHighlight(tutorialTip == .stickers && tab == .collection)
                    }
                }.padding(.horizontal, 10).padding(.vertical, 4)
                    .background(EditorAudioCatalogScrollBridge(memory: browseMemory,
                        key: EditorBrowseKey(page: "sticker.tabs"), axis: .horizontal))
            }.tutorialTargetViewport().frame(maxWidth: .infinity).clipped()
            Divider()
            }
            if stickerTab == .collection {
                stickerCollection
            } else {
                if stickerTab == .stickerAdjust, stickerDraft != nil {
                    EditorResetRow {
                        updateOverlayDraft {
                            $0.resetOverlayTransform(includePosition: $0.drawing != nil)
                            $0.stickerFlipX = nil; $0.stickerFlipY = nil; $0.stickerShadow = nil; $0.stickerShadowSettings = nil
                        }
                    }
                }
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 8) {
                    if stickerTab == .importText {
                        stickerImportPanel
                    } else if let item = stickerDraft {
                        switch stickerTab {
                        case .color: stickerColorPanel(item)
                        case .stickerAdjust: stickerAdjustmentPanel(item)
                        case .animation:
                            overlayAnimationPanel(item, sticker: true)
                        default: EmptyView()
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "star.square").font(.system(size: 26)).foregroundStyle(AppTheme.secondaryText)
                            Text(AppString.selectAStickerFirst.localized).font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText)
                            Button(AppString.openCollection.localized) { stickerTab = .collection }.foregroundStyle(AppTheme.accent)
                        }.padding(20)
                    }
                    }.scrollTargetLayout().padding(.vertical, 8).frame(maxWidth: .infinity)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.panel", category: stickerTab.rawValue))
                    .scrollDismissesKeyboard(.interactively)
            }
        }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).background(AppTheme.surface)
        .alert(AppString.stickerColor.localized, isPresented: $showStickerHexEditor) {
            TextField("RRGGBB", text: $stickerHexDraft).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button(AppString.cancel.localized, role: .cancel) {}
            Button(AppString.apply.localized) {
                if let hex = OverlayArtwork.normalizedHex(stickerHexDraft) { applyStickerColor(hex) }
            }.disabled(OverlayArtwork.normalizedHex(stickerHexDraft) == nil)
        } message: { Text(AppString.value6DigitHexColorCodeEGFf6347.localized) }
    }

    var stickerCollection: some View {
        let entries = StickerCatalog.filtered(category: browseMemory.sticker.category, search: browseMemory.sticker.query,
                                              recent: stickerIDs(stickerRecent), favorites: stickerIDs(stickerFavorites))
        let key = EditorBrowseKey(page: "sticker.list", category: browseMemory.sticker.category, search: browseMemory.sticker.query)
        return GeometryReader { geometry in
            // 헤더의 가로 카테고리와 긴 번역이 세로 목록의 실제 폭을 늘리지 않도록 제한합니다.
            let width = max(1, geometry.size.width - 24)
            let spacing: CGFloat = 7
            let minimum = EditorPlatformUI.sample(84)
            let maximum = EditorPlatformUI.sample(112)
            let count = max(1, Int((width + spacing) / (minimum + spacing)))
            let tileWidth = min(maximum, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
            let columns = Array(repeating: GridItem(.fixed(tileWidth), spacing: spacing), count: count)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: spacing) {
                    stickerCollectionHeader(count: entries.count)
                        .frame(width: width)
                        .clipped()
                        .id("sticker.header")
                    LazyVGrid(columns: columns, alignment: .leading, spacing: spacing) {
                        ForEach(entries) { entry in
                            stickerCollectionTile(entry, tileWidth: tileWidth).id(entry.id)
                        }
                    }.frame(width: width, alignment: .leading)
                }.frame(width: width)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(EditorAudioCatalogScrollBridge(memory: browseMemory, key: key))
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("editor.sticker.catalog")
        }
    }

    func stickerCollectionHeader(count: Int) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                TextField(AppString.searchStickersAndGifs.localized, text: $browseMemory.sticker.query).font(.system(size: 13))
                    .autocorrectionDisabled().focused($stickerSearchFocused).submitLabel(.search)
                    .onSubmit { stickerSearchFocused = false }
                if !browseMemory.sticker.query.isEmpty {
                    Button { browseMemory.sticker.query = "" } label: { Image(systemName: "xmark.circle.fill").frame(width:44,height:44) }
                        .accessibilityLabel(AppString.clearSearch_3201d0.localized)
                }
                }.padding(.leading, 10).padding(.trailing, 4).frame(minHeight: 44)
                    .background {
                        RoundedRectangle(cornerRadius: 8).fill(AppTheme.elevated)
                            .padding(.vertical, 3)
                    }
                Menu {
                    Picker(AppString.category.localized, selection: $browseMemory.sticker.category) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Text(FrameLocalization.text(category)).tag(category)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 19)).foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel(AppString.chooseStickerCategory.localized)
            }.frame(minHeight: 44)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(StickerCatalog.categories, id: \.self) { category in
                        EditorCatalogCategory(title:FrameLocalization.text(category),selected:browseMemory.sticker.category==category){browseMemory.sticker.category=category}.id(category)
                    }
                }.background(EditorAudioCatalogScrollBridge(memory: browseMemory,
                    key: EditorBrowseKey(page: "sticker.categories"), axis: .horizontal))
            }.frame(maxWidth: .infinity).clipped()
            if count == 0 {
                EditorCatalogEmptyState(title:browseMemory.sticker.category == AppString.favorites.rawValue && browseMemory.sticker.query.isEmpty ? .tapTheStarToAddFavorites : .noStickersToDisplay,
                    clear:{browseMemory.sticker.query=""},canClear:!browseMemory.sticker.query.isEmpty)
            } else {
                HStack {
                    Text(AppString.valueItems_9d715b.format( Int64(count))).font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
                    Spacer()
                    Text(verbatim: browseMemory.sticker.category == AppString.gif.rawValue ? AppString.selectToPreviewMovement.localized : AppString.youCanAlsoSearchByStyle.localized).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1).truncationMode(.tail)
                }
            }
        }
    }

    func stickerCollectionTile(_ entry: StickerCatalogEntry, tileWidth: CGFloat) -> some View {
        let posterSize = min(EditorPlatformUI.sample(64), max(1, tileWidth - 8))
        let selected = stickerDraft?.stickerCatalogID == entry.id
        let favorite = stickerIDs(stickerFavorites).contains(entry.id)
        return ZStack(alignment: .topTrailing) {
            Button {
                stickerSearchFocused = false
                selectStickerAsset { item in entry.apply(to: &item) }
            } label: {
                VStack(spacing: 2) {
                    stickerThumbnail(entry).frame(width: posterSize, height: posterSize).clipped()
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
                        .lineLimit(1).truncationMode(.tail).padding(.horizontal, 4)
                }.frame(width: tileWidth, height: EditorPlatformUI.sample(88))
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                    .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
            }.accessibilityLabel(entry.isGIF ? AppString.valueGifSticker.format( FrameLocalization.catalogText(entry.title)) : entry.animated ? AppString.valueAnimatedSticker.format( FrameLocalization.catalogText(entry.title)) : FrameLocalization.catalogText(entry.title)).accessibilityAddTraits(selected ? .isSelected : [])
            Button { toggleStickerFavorite(entry.id) } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(favorite ? Color.yellow : AppTheme.secondaryText)
                    .padding(.top, 5)
                    .padding(.trailing, 5)
                    .frame(width: 44, height: 44, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }.accessibilityLabel(FrameLocalization.format(favorite ? AppString.removeValueFromFavorites.rawValue : AppString.addValueToFavorites.rawValue, FrameLocalization.catalogText(entry.title)))
        }.frame(width: tileWidth).clipped()
    }

    @ViewBuilder
    func stickerThumbnail(_ entry: StickerCatalogEntry) -> some View {
        EditorStickerPoster(entry: entry)
    }

    var stickerImportPanel: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 27)).foregroundStyle(AppTheme.accent)
            Text(AppString.myStickers.localized).font(.system(size: 15, weight: .semibold))
            Text(AppString.pngJpgGifAndMoreSupportsTransparentBackgroundsAndGifAnimation.localized)
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
            Button {
                pendingStickerImportError = nil
                stickerImportError = nil
                showStickerImporter = true
            } label: {
                Label(AppString.importFromFiles.localized, systemImage: "folder")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12))
            }
            Text(AppString.upTo50Mb300GifFrames.localized).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, 14)
    }

    func applyStickerColor(_ value: String?) {
        updateOverlayDraft { item in
            guard item.supportsStickerColor else { return }
            if stickerColorTarget == .border {
                item.stickerStrokeColor = value
                if value == "transparent" { item.stickerStrokeWidth = 0 }
                else if OverlayArtwork.stickerStrokeWidth(for: item) == 0 { item.stickerStrokeWidth = 0.035 }
            } else { item.textColor = value }
        }
    }

    func stickerColorPanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 8) {
            if item.supportsStickerColor {
                let border = stickerColorTarget == .border
                let color = border ? OverlayArtwork.stickerBorderColor(for: item) : OverlayArtwork.stickerFillColor(for: item)
                let selected = OverlayArtwork.hexString(for: color) ?? "FFFFFF"
                let transparent = color.cgColor.alpha == 0 || (border && OverlayArtwork.stickerStrokeWidth(for: item) == 0)
                HStack(spacing: 6) {
                    textSegment(AppString.fill.rawValue, selected: !border) { stickerColorTarget = .fill }
                    textSegment(AppString.border.rawValue, selected: border) { stickerColorTarget = .border }
                }.padding(.horizontal, 12)
                stickerColorControls(border: border, color: color, selected: selected, transparent: transparent)
                stickerColorSwatches(selected: selected, transparent: transparent)
                if border {
                    let width = OverlayArtwork.stickerStrokeWidth(for: item)
                    EditorLayerValueSlider(title: AppString.thickness.rawValue, value: width * 100, range: 0...12, step: 0.5,
                        format: "%.1f%%", resetValue: (StickerPackLibrary.design(item.stickerPackID)?.style.defaultStroke ?? 0) * 100) { value in
                        updateOverlayDraft {
                            $0.stickerStrokeWidth = value / 100
                            if value > 0 && $0.stickerStrokeColor == "transparent" { $0.stickerStrokeColor = nil }
                        }
                    }
                }
            } else {
                Label(AppString.emojiAndImportedImagesRetainTheirColorsShapeAndOriginalStick_33392c.localized, systemImage: "info.circle")
                    .font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText).padding(16)
            }
        }
    }

    func stickerColorControls(border: Bool, color: UIColor, selected: String, transparent: Bool) -> some View {
        SharedTextColorControls(current: color,transparent: transparent,selectedHex: selected,
            resetLabel: AppString.defaultText.rawValue,isReset: false,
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
        SharedTextColorSwatches(selectedHex: transparent ? nil : selected,label: stickerColorTarget.displayKey,
            allowsTransparent: true,transparent: transparent,onColor: { applyStickerColor($0) },
            onTransparent: { applyStickerColor("transparent") })
            .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.colors", category: stickerColorTarget.rawValue), anchor: .leading)
            .frame(height: 83)
    }

    // 텍스트와 스티커는 같은 수치 조절 UI와 레이어 전체 불투명도를 사용합니다.
    func overlayTransformControls(_ item: CanvasOverlay, includePosition: Bool) -> some View {
        let pose = item.motionValue(at: playhead)
        let wrapped = pose.rotation.truncatingRemainder(dividingBy: 360)
        let angle = wrapped > 180 ? wrapped - 360 : wrapped < -180 ? wrapped + 360 : wrapped
        return VStack(spacing: EditorInlinePanelMetrics.controlSpacing) {
            EditorLayerValueSlider(title: AppString.scale.rawValue, value: pose.scale, range: item.overlayScaleRange, step: 0.01,
                format: "%.0f%%", multiplier: 100, resetValue: 1) { value in
                updateOverlayDraft { $0.setScale(value, at: playhead) }
            }
            EditorLayerValueSlider(title: AppString.rotate.rawValue, value: angle, range: -180...180, step: 1,
                format: "%.0f°", resetValue: 0) { value in
                updateOverlayDraft { $0.setRotation(pose.rotation + value - angle, at: playhead) }
            }
            if includePosition {
                EditorLayerValueSlider(title: AppString.horizontalPosition.rawValue, value: EditorPositionCoordinates.offset(pose.position.x),
                    range: EditorPositionCoordinates.offsetRange, step: 0.005, format: "%+.0f%%", multiplier: 100, resetValue: 0) { value in
                    updateOverlayDraft { $0.setStaticPosition(CGPoint(x: EditorPositionCoordinates.stored(value), y: $0.motionValue(at: playhead).position.y), at: playhead) }
                }
                EditorLayerValueSlider(title: AppString.verticalPosition.rawValue, value: EditorPositionCoordinates.offset(pose.position.y),
                    range: EditorPositionCoordinates.offsetRange, step: 0.005, format: "%+.0f%%", multiplier: 100, resetValue: 0) { value in
                    updateOverlayDraft { $0.setStaticPosition(CGPoint(x: $0.motionValue(at: playhead).position.x, y: EditorPositionCoordinates.stored(value)), at: playhead) }
                }
            }
            EditorLayerValueSlider(title: AppString.opacity.rawValue, value: pose.opacity, range: 0...1, step: 0.01,
                format: "%.0f%%", multiplier: 100, resetValue: 1) { value in
                updateOverlayDraft { $0.setOpacity(value, at: playhead) }
            }
        }
    }

    func stickerAdjustmentPanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: EditorInlinePanelMetrics.controlSpacing) {
            if item.drawing != nil {
                overlayTransformControls(item, includePosition: true).padding(.horizontal, 12)
            } else {
                overlayTransformControls(item, includePosition: false).padding(.horizontal, 12)
            }
            if item.drawing == nil { HStack(spacing: 6) {
                textFormatToggle(AppString.flipHorizontally.rawValue, icon: "arrow.left.and.right", selected: item.stickerFlipX == true) {
                    updateOverlayDraft { $0.stickerFlipX = $0.stickerFlipX != true }
                }
                textFormatToggle(AppString.flipVertically.rawValue, icon: "arrow.up.and.down", selected: item.stickerFlipY == true) {
                    updateOverlayDraft { $0.stickerFlipY = $0.stickerFlipY != true }
                }
                textFormatToggle(AppString.shadow.rawValue, icon: "square.on.square", selected: item.stickerShadow == true) {
                    updateOverlayDraft { $0.stickerShadow = $0.stickerShadow != true }
                }
            }.padding(.horizontal, 12) }
            if item.drawing == nil, item.stickerShadow == true {
                stickerShadowControls(item).padding(.horizontal, 12)
            }

            Text(AppString.dragPinchAndRotateWithTwoFingersOnTheCanvas.localized)
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
        }
    }

    func updateStickerShadow(_ change: (inout StickerShadowSettings) -> Void) {
        updateOverlayDraft { item in
            var settings = item.stickerShadowSettings ?? StickerShadowSettings()
            change(&settings)
            item.stickerShadowSettings = settings
        }
    }

    func stickerShadowControls(_ item: CanvasOverlay) -> some View {
        let settings = item.stickerShadowSettings ?? StickerShadowSettings()
        let defaults = StickerShadowSettings()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            HStack {
                Text(AppString.shadow.localized).font(.subheadline.weight(.semibold))
                Spacer()
                Button(AppString.reset.localized) { updateOverlayDraft { $0.stickerShadowSettings = nil } }
                    .font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
            }
            ColorPicker(AppString.shadowColor.localized, selection: Binding(
                get: { Color(OverlayArtwork.color(hex: settings.colorHex) ?? .black) },
                set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) {
                        updateStickerShadow { $0.colorHex = hex }
                    }
                }), supportsOpacity: false)
            SharedTextColorSwatches(selectedHex: settings.colorHex, label: AppString.shadowColor.rawValue,
                allowsTransparent: false, transparent: false, onColor: { hex in
                    updateStickerShadow { $0.colorHex = hex }
                }, onTransparent: {})
                .frame(height: 83)
            EditorLayerValueSlider(title: AppString.shadowOpacity.rawValue, value: settings.safeOpacity,
                range: 0...1, step: 0.01, format: "%.0f%%", multiplier: 100, resetValue: defaults.opacity) {
                value in updateStickerShadow { $0.opacity = value }
            }
            EditorLayerValueSlider(title: AppString.distance.rawValue, value: settings.safeDistance,
                range: 0...0.12, step: 0.001, format: "%.1f%%", multiplier: 100, resetValue: defaults.distance) {
                value in updateStickerShadow { $0.distance = value }
            }
            EditorLayerValueSlider(title: AppString.direction.rawValue, value: settings.safeDirection,
                range: -180...180, step: 1, format: "%.0f°", resetValue: defaults.direction) {
                value in updateStickerShadow { $0.direction = value }
            }
            EditorLayerValueSlider(title: AppString.blur_e1b407.rawValue, value: settings.safeBlur,
                range: 0...0.10, step: 0.001, format: "%.1f%%", multiplier: 100, resetValue: defaults.blur) {
                value in updateStickerShadow { $0.blur = value }
            }
        }.padding(10).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("editor.sticker.shadow.settings")
    }

    // 부모 초안을 중간 커밋하지 않습니다. 확인 한 번으로 전체 적용, 취소 시 부모 복귀.
    func openOverlayMotionEditor(_ item: CanvasOverlay, sticker: Bool) {
        guard editingOverlay == item.id, stickerMode == sticker, textMode != sticker,
              item.locked != true, item.hidden != true else { return }
        textFocused = false; stickerSearchFocused = false
        overlayAnimationScrubbing = false
        cancelDirectPreviewTransform()
        overlayMotionFromSticker = sticker
        if sticker { stickerMode = false } else { textMode = false }
        beginMotionEditor(target: .overlay(item.id))
        if motionDraft == nil {
            overlayMotionFromSticker = nil
            if sticker { stickerMode = true } else { textMode = true }
        }
    }

    // 애니메이션 탭, 프리셋, 속도/길이, 다시 보기, 키프레임 진입을 완전히 공유합니다.
    func overlayAnimationPanel(_ item: CanvasOverlay, sticker: Bool) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                ForEach([(EditorPanelTab.entrance, AppString.start.rawValue), (.exit, AppString.end.rawValue), (.loop, AppString.loop.rawValue)], id: \.0) { value, label in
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
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: sticker ? "sticker.animation" : "text.options", category: animationTab.rawValue), anchor: .leading).id("options")
            textAnimationTiming(item).id("timing")
            if VisualMotionChannel.transformChannels.contains(where: { item.visualTracks[$0]?.isEmpty == false }) ||
                item.visualTracks.hasIndependentPosition {
                Text(AppString.existingKeyframesAndTheSelectedEffectAreAppliedTogether.localized)
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
            }
            if let drawing = item.drawing {
                Toggle(AppString.drawReveal.localized, isOn: Binding(get: { drawing.revealDuration != nil }, set: { enabled in
                    updateOverlayDraft { overlay in
                        guard var document = overlay.drawing else { return }
                        let range = overlay.animationInterval(duration: project.duration)
                        document.revealDuration = enabled ? min(1, max(0.01, range.upperBound-range.lowerBound)) : nil
                        document.changed(); overlay.drawing = document
                    }
                    restartOverlayAnimationPreview()
                })).padding(.horizontal, 12)
                if let duration = drawing.revealDuration {
                    let range = item.animationInterval(duration: project.duration)
                    let maximum = max(0.01, min(3, range.upperBound-range.lowerBound))
                    HStack {
                        Text(AppString.duration.localized)
                        Slider(value: Binding(get: { min(maximum, max(0.01, duration)) }, set: { value in
                            updateOverlayDraft { overlay in
                                guard var document = overlay.drawing else { return }
                                document.revealDuration = value; document.changed(); overlay.drawing = document
                            }
                            restartOverlayAnimationPreview()
                        }), in: 0.01...max(0.02, maximum)).disabled(maximum <= 0.02)
                        Text(verbatim: duration.formatted(.number.precision(.fractionLength(2)))).monospacedDigit()
                    }.padding(.horizontal, 12)
                }
            }
            replayOverlayAnimationButton.id("animation.replay")
            if item.drawing == nil {
            Button(AppString.keyframeEditor.localized, systemImage: "diamond") {
                openOverlayMotionEditor(item, sticker: sticker)
            }.font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                .accessibilityIdentifier("editor.overlay.animation.keyframes")
                .disabled(item.locked == true || item.hidden == true ||
                    (!sticker && titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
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
                poster = OverlayArtwork.previewImage(for: item, size: CGSize(width: 144, height: 144), fontSize: nil)
            }
            loadedID = entry.id
        }
    }
}
