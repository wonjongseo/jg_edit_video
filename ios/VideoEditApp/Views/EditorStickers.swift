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
    var animationDraftPreview: Bool {
        (textMode && textTab == "애니메이션") || (stickerMode && stickerTab == "애니메이션")
    }

    func beginStickerMode(_ existing: CanvasOverlay?) {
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
        stickerTab = existing == nil ? "컬렉션" : "조절"
        stickerSearchFocused = false
        stickerColorTarget = "채우기"
        animationTab = browseMemory.stickerAnimationTab
        textAnimationPreviewTime = 0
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
        textAnimationPreviewTime = 0
    }

    func finishStickerMode(save: Bool) {
        guard stickerMode else { return }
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
        if keep && final != stickerModeOriginal { pushUndo(); project.overlays = final }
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
        overlayPinch = nil
        overlayRotate = nil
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
        let landscape = size.width > size.height
        let available = max(0, (landscape ? size.width : size.height) - 24)
        let fraction = stickerPanelFraction(landscape: landscape, available: available, translation: stickerResizeTranslation)
        let panel = available * fraction
        let previewSize = available - panel
        return Group {
            if landscape {
                HStack(spacing: 0) {
                    AnyView(preview).frame(width: previewSize).frame(maxHeight: .infinity)
                    stickerResizeHandle(landscape: true, available: available)
                    AnyView(stickerModePanel()).frame(width: panel).frame(maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    AnyView(preview).frame(height: previewSize).frame(maxWidth: .infinity)
                    stickerResizeHandle(landscape: false, available: available)
                    AnyView(stickerModePanel()).frame(height: panel).frame(maxWidth: .infinity)
                }
            }
        }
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

    func stickerResizeHandle(landscape: Bool, available: CGFloat) -> some View {
        let fraction = stickerPanelFraction(landscape: landscape, available: available, translation: stickerResizeTranslation)
        return Capsule().fill(AppTheme.secondaryText.opacity(0.8))
            .frame(width: landscape ? 4 : 36, height: landscape ? 36 : 4)
            .frame(width: landscape ? 24 : nil, height: landscape ? nil : 24)
            .frame(maxWidth: landscape ? 24 : .infinity, maxHeight: landscape ? .infinity : 24)
            .background(AppTheme.surface)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($stickerResizeTranslation) { value, state, transaction in
                        transaction.animation = nil
                        state = landscape ? value.translation.width : value.translation.height
                    }
                    .onEnded { value in
                        let translation = landscape ? value.translation.width : value.translation.height
                        setStickerPanelFraction(stickerPanelFraction(landscape: landscape, available: available,
                                                                    translation: translation), landscape: landscape)
                    }
            )
            .onTapGesture(count: 2) {
                setStickerPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("스티커 편집 패널 크기")
            .accessibilityValue("\(Int((fraction * 100).rounded()))퍼센트")
            .accessibilityHint(landscape ? "좌우로 드래그하여 조절, 두 번 탭하여 기본 크기" : "상하로 드래그하여 조절, 두 번 탭하여 기본 크기")
            .accessibilityAdjustableAction { direction in
                let change: CGFloat
                switch direction {
                case .increment: change = -available * 0.05
                case .decrement: change = available * 0.05
                @unknown default: return
                }
                setStickerPanelFraction(stickerPanelFraction(landscape: landscape, available: available,
                                                            translation: change), landscape: landscape)
            }
            .accessibilityAction(named: Text("기본 크기로 복원")) {
                setStickerPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape)
            }
    }

    func stickerModePanel() -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                EditorHeaderActionButton(.cancel, label: "스티커 편집 취소") { finishStickerMode(save: false) }
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text("스티커 편집").font(.system(size: 15, weight: .semibold))
                    Text("실시간 미리보기").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
                EditorHeaderActionButton(.confirm, label: "스티커 편집 완료") { finishStickerMode(save: true) }
                    .disabled(stickerDraft == nil)
            }.padding(.horizontal, 10).padding(.vertical, 4)
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach([("컬렉션", "square.grid.2x2"), ("가져오기", "square.and.arrow.down"),
                             ("색상", "paintpalette"), ("조절", "slider.horizontal.3"),
                             ("애니메이션", "sparkles")], id: \.0) { tab, icon in
                        Button {
                            stickerSearchFocused = false
                            stickerTab = tab
                            textAnimationPreviewTime = 0
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: icon).font(.system(size: 19, weight: .medium))
                                Text(tab).font(.system(size: 10, weight: .medium)).lineLimit(1)
                            }.frame(minWidth: 58, minHeight: 48)
                                .foregroundStyle(stickerTab == tab ? AppTheme.accent : AppTheme.secondaryText)
                                .background(stickerTab == tab ? AppTheme.accent.opacity(0.13) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 10))
                        }.accessibilityLabel(tab).accessibilityAddTraits(stickerTab == tab ? .isSelected : []).id(tab)
                    }
                }.scrollTargetLayout().padding(.horizontal, 10).padding(.vertical, 7)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.tabs"), anchor: .leading)
            Divider()
            if stickerTab == "컬렉션" {
                stickerCollection
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 8) {
                    if stickerTab == "가져오기" {
                        stickerImportPanel
                    } else if let item = stickerDraft {
                        switch stickerTab {
                        case "색상": stickerColorPanel(item)
                        case "조절": stickerAdjustmentPanel(item)
                        case "애니메이션":
                            stickerAnimationPanel(item)
                            Button("저장 후 키프레임 편집",systemImage:"diamond") {
                                let id = item.id
                                finishStickerMode(save:true)
                                beginMotionEditor(target:.overlay(id),details:true)
                            }.font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                                .disabled(item.locked == true || item.hidden == true)
                        default: EmptyView()
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "star.square").font(.system(size: 26)).foregroundStyle(AppTheme.secondaryText)
                            Text("먼저 스티커를 선택해 주세요.").font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText)
                            Button("컬렉션 열기") { stickerTab = "컬렉션" }.foregroundStyle(AppTheme.accent)
                        }.padding(20)
                    }
                    }.scrollTargetLayout().padding(.vertical, 8).frame(maxWidth: .infinity)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.panel", category: stickerTab))
                    .scrollDismissesKeyboard(.interactively)
            }
        }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).background(AppTheme.surface)
        .alert("스티커 색상", isPresented: $showStickerHexEditor) {
            TextField("RRGGBB", text: $stickerHexDraft).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("취소", role: .cancel) {}
            Button("적용") {
                if let hex = OverlayArtwork.normalizedHex(stickerHexDraft) { applyStickerColor(hex) }
            }.disabled(OverlayArtwork.normalizedHex(stickerHexDraft) == nil)
        } message: { Text("6자리 HEX 색상 코드 (예: #FF6347)") }
    }

    var stickerCollection: some View {
        let entries = StickerCatalog.filtered(category: browseMemory.sticker.category, search: browseMemory.sticker.query,
                                              recent: stickerIDs(stickerRecent), favorites: stickerIDs(stickerFavorites))
        let key = EditorBrowseKey(page: "sticker.list", category: browseMemory.sticker.category, search: browseMemory.sticker.query)
        return ScrollView(.vertical, showsIndicators: true) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60, maximum: 90), spacing: 7)], spacing: 7) {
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
                TextField("스티커 · GIF 검색", text: $browseMemory.sticker.query).font(.system(size: 13))
                    .autocorrectionDisabled().focused($stickerSearchFocused).submitLabel(.search)
                    .onSubmit { stickerSearchFocused = false }
                if !browseMemory.sticker.query.isEmpty {
                    Button { browseMemory.sticker.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("검색 지우기")
                }
                Menu {
                    Picker("카테고리", selection: $browseMemory.sticker.category) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Text(category).tag(category)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 19)).foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 28, minHeight: 28)
                }.accessibilityLabel("스티커 카테고리 선택")
            }.padding(9).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Button { browseMemory.sticker.category = category } label: {
                                Text(category).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10)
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
                Text(browseMemory.sticker.category == "즐겨찾기" && browseMemory.sticker.query.isEmpty ? "별 아이콘을 눌러 즐겨찾기를 추가하세요." : "표시할 스티커가 없습니다.")
                    .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).padding(18)
            } else {
                HStack {
                    Text("\(count)개").font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
                    Spacer()
                    Text(browseMemory.sticker.category == "GIF" ? "선택하면 움직임을 미리 볼 수 있어요" : "스타일로도 검색할 수 있어요").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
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
                    stickerThumbnail(entry).frame(width: 44, height: 42)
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
                    Text(entry.title).font(.system(size: 10, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: 68)
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                    .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
            }.accessibilityLabel(entry.title + (entry.isGIF ? ", GIF 스티커" : entry.animated ? ", 움직이는 스티커" : "")).accessibilityAddTraits(selected ? .isSelected : [])
            Button { toggleStickerFavorite(entry.id) } label: {
                Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(favorite ? Color.yellow : AppTheme.secondaryText)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }.accessibilityLabel(favorite ? "\(entry.title) 즐겨찾기 해제" : "\(entry.title) 즐겨찾기 추가")
        }
    }

    @ViewBuilder
    func stickerThumbnail(_ entry: StickerCatalogEntry) -> some View {
        switch entry.kind {
        case .emoji(let value): Text(value).font(.system(size: 30))
        case .gif(let file):
            if let image = StickerGIFLibrary.thumbnail(file) { Image(uiImage: image).resizable().scaledToFit() }
            else { Image(systemName: "exclamationmark.triangle").foregroundStyle(AppTheme.secondaryText) }
        default:
            let sample: CanvasOverlay = {
                var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
                entry.apply(to: &item)
                return item
            }()
            Image(uiImage: OverlayArtwork.previewImage(for: sample, size: CGSize(width: 96, height: 96), fontSize: nil))
                .resizable().scaledToFit()
        }
    }

    var stickerImportPanel: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 27)).foregroundStyle(AppTheme.accent)
            Text("나만의 스티커").font(.system(size: 15, weight: .semibold))
            Text("PNG · JPG · GIF 등\n투명 배경과 GIF 애니메이션을 지원합니다.")
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
            Button {
                pendingStickerImportError = nil
                stickerImportError = nil
                showStickerImporter = true
            } label: {
                Label("파일에서 가져오기", systemImage: "folder")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12))
            }
            Text("최대 50MB · GIF 300프레임").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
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
                    stickerSlider("두께", value: width * 100, bounds: 0...12, step: 0.5,
                                  display: String(format: "%.1f%%", width * 100)) { value in
                        updateOverlayDraft {
                            $0.stickerStrokeWidth = value / 100
                            if value > 0 && $0.stickerStrokeColor == "transparent" { $0.stickerStrokeColor = nil }
                        }
                    }
                }
            } else {
                Label("이모지와 가져온 이미지는 원본 색상을 유지합니다. 도형이나 오리지널 스티커의 색상을 변경할 수 있어요.", systemImage: "info.circle")
                    .font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText).padding(16)
            }
        }
    }

    func stickerColorControls(border: Bool, color: UIColor, selected: String, transparent: Bool) -> some View {
        HStack(spacing: 8) {
            ColorPicker("사용자 지정", selection: Binding(
                get: { Color(uiColor: transparent ? .white : color) },
                set: { if let hex = OverlayArtwork.hexString(for: UIColor($0)) { applyStickerColor(hex) } }
            ), supportsOpacity: false).font(.system(size: 12))
            Button {
                stickerHexDraft = selected; showStickerHexEditor = true
            } label: { Text("#\(selected)").font(.system(size: 11, design: .monospaced)).padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8)) }
            Button("기본값") {
                updateOverlayDraft {
                    if border { $0.stickerStrokeColor = nil; $0.stickerStrokeWidth = nil }
                    else { $0.textColor = nil }
                }
            }.font(.system(size: 12)).foregroundStyle(AppTheme.accent)
        }.padding(.horizontal, 12)
    }

    func stickerColorSwatches(selected: String, transparent: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: [GridItem(.fixed(36)), GridItem(.fixed(36))], spacing: 7) {
                Button { applyStickerColor("transparent") } label: {
                    Image(systemName: "nosign").font(.system(size: 23)).frame(width: 34, height: 34)
                        .background(AppTheme.elevated, in: Circle())
                        .overlay(Circle().strokeBorder(transparent ? AppTheme.accent : AppTheme.line, lineWidth: 2))
                }.accessibilityLabel("투명").id("transparent")
                ForEach(textPalette, id: \.self) { hex in
                    Button { applyStickerColor(hex) } label: {
                        Circle().fill(Color(uiColor: OverlayArtwork.color(hex: hex) ?? .white)).frame(width: 30, height: 30)
                            .padding(2).overlay(Circle().strokeBorder(!transparent && selected == hex ? AppTheme.accent : AppTheme.line, lineWidth: 2))
                    }.accessibilityLabel("색상 #\(hex)").accessibilityAddTraits(!transparent && selected == hex ? .isSelected : []).id(hex)
                }
            }.scrollTargetLayout().padding(.horizontal, 12)
        }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.colors", category: stickerColorTarget), anchor: .leading).frame(height: 82)
    }

    func stickerSlider(_ title: String, value: Double, bounds: ClosedRange<Double>, step: Double,
                               display: String, change: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium)).frame(width: 52, alignment: .leading)
            Slider(value: Binding(get: { min(bounds.upperBound, max(bounds.lowerBound, value)) }, set: change), in: bounds, step: step)
                .tint(AppTheme.accent).accessibilityLabel(title)
            Text(display).font(.system(size: 11, design: .monospaced)).frame(width: 52, alignment: .trailing)
        }.padding(.horizontal, 12)
    }

    func stickerAdjustmentPanel(_ item: CanvasOverlay) -> some View {
        let size = item.scale(at: playhead)
        let rawRotation = item.rotation(at: playhead)
        let wrapped = rawRotation.truncatingRemainder(dividingBy: 360)
        let angle = wrapped > 180 ? wrapped - 360 : wrapped < -180 ? wrapped + 360 : wrapped
        let opacity = item.opacity(at: playhead)
        return VStack(spacing: 9) {
            stickerSlider("크기", value: size * 100, bounds: 35...200, step: 1, display: "\(Int(size * 100))%") { value in
                updateOverlayDraft { $0.setScale(value / 100, at: playhead) }
            }
            stickerSlider("회전", value: angle, bounds: -180...180, step: 1, display: "\(Int(angle))°") { value in
                updateOverlayDraft { $0.setRotation(value, at: playhead) }
            }
            stickerSlider("투명도", value: opacity * 100, bounds: 0...100, step: 1, display: "\(Int(opacity * 100))%") { value in
                updateOverlayDraft { $0.setOpacity(value / 100, at: playhead) }
            }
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
            Button("변형·키프레임 초기화", systemImage: "arrow.counterclockwise") {
                updateOverlayDraft {
                    $0.scale = nil; $0.rotation = nil; $0.opacity = nil
                    $0.scaleMotion = nil; $0.rotationMotion = nil; $0.opacityMotion = nil
                    $0.stickerFlipX = nil; $0.stickerFlipY = nil; $0.stickerShadow = nil
                }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.accent).padding(4)
            Text("캔버스에서 드래그, 두 손가락 확대·회전으로도 조절할 수 있어요.")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
        }
    }

    func stickerAnimationPanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach([("인", "등장"), ("아웃", "퇴장"), ("루프", "반복")], id: \.0) { value, label in
                    textSegment(label, selected: animationTab == value) {
                        animationTab = value; browseMemory.stickerAnimationTab = value; textAnimationPreviewTime = 0
                    }
                }
            }.padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { textAnimationOptions(item) }.scrollTargetLayout().padding(.horizontal, 12)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.animation", category: animationTab), anchor: .leading)
            textAnimationTiming(item)
        }
    }
}
