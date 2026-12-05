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
    func beginColorMode() {
        guard !overlayDraftMode, !canvasMode, !audioMode, !audioBusy, !importing, effectDraft == nil, colorDraft == nil else { return }
        let atPlayhead = editorProject.mainClipIndex.clip(at: playhead)
        guard let clip = (selectedTrack == nil ? selectedClip : atPlayhead) ?? atPlayhead ?? selectedClip ?? project.clips.last,
              clip.duration > 0 else { return }
        pausePlayback()
        colorReturnPosition = (playhead, timelineViewportOffset)
        selectMainTimelineClip(clip)
        activeTool = "필터"
        colorDraft = ColorEditDraft(clip: clip)
        colorCompare = false; colorSearchFocused = false
        colorDraftLUTFiles = []
        colorSavedPresets = library.loadColorPresets()
        hslBand = 0; curveChannel = "master"
        colorComparePrevious = false; colorCompareFull = false; colorCompareFraction = 0.5
        colorSource = nil; colorReferenceImage = nil; colorCopyNotice = nil
        let start = clipStart(clip)
        if playhead < start || playhead >= start + clip.duration { playhead = start + min(0.1, clip.duration / 2) }
        loadColorThumbnailFrame()
        refreshPreview()
    }

    func finishColorMode(keep: Bool) {
        guard let draft = colorDraft else { return }
        cancelColorFastPreview()
        colorReferenceTask?.cancel(); colorSourceTask?.cancel()
        colorReferenceToken = UUID()
        pausePlayback()
        if keep {
            guard project.clips.contains(where: { $0 == draft.original }) else {
                colorError = "편집 중 원본 클립이 변경되었습니다. 취소 후 다시 열어주세요."
                return
            }
            let updated = draft.applying(to: project.clips)
            if updated != project.clips { pushUndo(); project.clips = updated; persist() }
            if let id = draft.grade.tintFilter {
                colorRecentIDs = ColorFilterHistory.adding(id, to: recentColorFilters).joined(separator: ",")
            }
        }
        let referenced = Set(project.clips.compactMap(\.lutFile))
        for name in colorDraftLUTFiles where !referenced.contains(name) {
            try? FileManager.default.removeItem(at: library.projectFile(name, projectID: project.id))
        }
        colorDraftLUTFiles = []
        colorDraft = nil; closeColorComparison(); colorSearchFocused = false
        colorReferenceImage = nil; colorReferenceTime = nil; colorReferenceKey = nil; colorSource = nil; colorCopyNotice = nil
        if let position = colorReturnPosition {
            playhead = min(project.duration, max(0, position.time)); timelineViewportOffset = position.offset
        }
        colorReturnPosition = nil
        returnFromMainClipGlobalTool()
        refreshPreview()
    }

    func cancelColorFastPreview() {
        colorTaskToken = UUID()
        colorRefreshTask?.cancel(); colorRefreshTask = nil
    }

    // 드래그 중에는 AVPlayerItem을 재생성하지 않고 동일 원본 프레임에 색상 초안만 렌더링합니다.
    func scheduleColorPreview(immediate: Bool = false) {
        guard colorDraft != nil else { return }
        colorRevision = UUID()
        pausePlayback()
        if immediate {
            cancelColorFastPreview()
            refreshPreview()
            return
        }
        guard colorRefreshTask == nil else { return }
        let token = UUID(); colorTaskToken = token
        colorRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled, colorTaskToken == token, let draft = colorDraft else { return }
            let revision = colorRevision
            defer {
                if colorTaskToken == token {
                    colorRefreshTask = nil
                    if colorRevision != revision { scheduleColorPreview() }
                }
            }
            guard !previewLoading, previewError == nil, let item = player.currentItem,
                  let composition = item.videoComposition, composition.customVideoCompositorClass != nil else { return }
            let time = playhead, decodeTime = previewDecodeTime(time, item: item)
            let overrides = colorOverrides(draft: draft, previous: false, raw: false)
            cancelPreviewStill(clear: false)
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                    videoComposition: composition, time: decodeTime, colorOverrides: overrides)
                guard !Task.isCancelled, colorTaskToken == token, revision == colorRevision,
                      player.currentItem === item, !wantsPlayback, abs(playhead - time) < 0.025 else { return }
                previewStillImage = UIImage(cgImage: frame); previewStillTime = time; previewStillError = nil
            } catch {
                if !Task.isCancelled, colorTaskToken == token { previewStillError = error.localizedDescription }
            }
        }
    }

    func updateColorDraft(immediate: Bool = false, _ change: (inout ClipColorGrade) -> Void) {
        guard var draft = colorDraft else { return }
        change(&draft.grade); colorDraft = draft
        scheduleColorPreview(immediate: immediate)
    }

    var recentColorFilters: [String] { colorRecentIDs.split(separator: ",").map(String.init) }

    func colorOverrides(draft: ColorEditDraft, previous: Bool, raw: Bool) -> [UUID: PreviewColorOverride] {
        Dictionary(uniqueKeysWithValues: project.clips.filter { draft.affects($0) }.map { clip in
            let grade = raw ? ClipColorGrade() : (previous ? ClipColorGrade(clip) : draft.grade(for: clip))
            return (clip.id, PreviewColorOverride(grade: grade,
                lutURL: grade.lutFile.map { library.projectFile($0, projectID: project.id) }))
        })
    }

    func loadColorThumbnailFrame() {
        colorSourceTask?.cancel()
        guard let draft = colorDraft, !wantsPlayback else {
            colorSourceLoading = false; return
        }
        let clip = project.clips.first(where: { draft.affects($0) && playhead >= clipStart($0) && playhead < clipStart($0) + $0.duration }) ?? draft.original
        let local = min(max(0, clip.duration - 1.0 / 30), max(0, playhead - clipStart(clip)))
        let seconds = min(max(clip.start, clip.end - 1.0 / 600), clip.start + local * min(10, max(0.25, clip.speed)))
        let url = library.mediaURL(for: clip, projectID: project.id)
        if let source = colorSource, !source.key.hasPrefix(url.path + "|") { colorSource = nil }
        colorSourceLoading = true; colorSourceError = false
        colorSourceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, colorDraft != nil else { return }
            do {
                let result = try await ColorFilterThumbnailCache.shared.sourceFrame(url: url, seconds: seconds)
                guard !Task.isCancelled, colorDraft != nil, !wantsPlayback else { return }
                colorSource = result; colorSourceLoading = false
            } catch {
                if !Task.isCancelled { colorSource = nil; colorSourceError = true; colorSourceLoading = false }
            }
        }
    }

    func loadColorReference() {
        guard colorCompare, let draft = colorDraft, !wantsPlayback else { return }
        let affected = project.clips.filter { draft.affects($0) }.map { $0.id.uuidString }.joined(separator: ",")
        let key = "\(playhead)|\(colorComparePrevious)|" + affected
        if colorReferenceKey == key, colorReferenceImage != nil { return }
        colorReferenceTask?.cancel(); colorReferenceToken = UUID()
        colorReferenceImage = nil; colorReferenceTime = nil; colorReferenceKey = nil
        guard !previewLoading, previewError == nil,
              let item = player.currentItem, let composition = item.videoComposition,
              composition.customVideoCompositorClass != nil else { return }
        let token = colorReferenceToken, time = playhead, decodeTime = previewDecodeTime(playhead, item: item)
        let overrides = colorOverrides(draft: draft, previous: colorComparePrevious, raw: !colorComparePrevious)
        colorReferenceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(85))
            guard !Task.isCancelled, colorReferenceToken == token else { return }
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                    videoComposition: composition, time: decodeTime, colorOverrides: overrides)
                guard !Task.isCancelled, colorReferenceToken == token, colorCompare,
                      abs(playhead - time) < 0.025, !wantsPlayback else { return }
                colorReferenceImage = UIImage(cgImage: frame); colorReferenceTime = time; colorReferenceKey = key
            } catch {
                if !Task.isCancelled, colorReferenceToken == token { colorError = FrameLocalization.format("비교 프레임을 읽지 못했습니다: %@", error.localizedDescription); colorCompare = false }
            }
        }
    }

    func closeColorComparison() {
        colorCompare = false; colorCompareFull = false
        colorReferenceTask?.cancel(); colorReferenceTask = nil
        colorReferenceToken = UUID()
        colorReferenceImage = nil; colorReferenceTime = nil; colorReferenceKey = nil
    }

    func toggleColorComparison() {
        if colorCompare {
            closeColorComparison()
        } else {
            colorCompare = true; colorCompareFull = false
            colorCompareFraction = 0.5
            pausePlayback()
            loadColorReference()
        }
    }

    // 비교 방법은 영상 위에서 선택해 필터 목록의 높이를 확보합니다.
    var colorPreviewCompareControls: some View {
        HStack(spacing: 4) {
            Button { toggleColorComparison() } label: {
                HStack(spacing: 4) {
                    if colorCompare && colorReferenceImage == nil {
                        ProgressView().tint(.white).controlSize(.small)
                    } else {
                        Image(systemName: "rectangle.split.2x1")
                    }
                    Text(verbatim: colorCompare ? FrameLocalization.text("비교 중") : FrameLocalization.text("비교")).lineLimit(1)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(colorCompare ? AppTheme.accentForeground : .white)
                .padding(.horizontal, 9).frame(height: 34)
                .background(colorCompare ? AppTheme.accent : Color.black.opacity(0.65), in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(FrameLocalization.text("보정 전후 비교"))
                .accessibilityAddTraits(colorCompare ? .isSelected : [])
            if colorCompare {
                Menu {
                    Button {
                        colorComparePrevious = false; loadColorReference()
                    } label: {
                        Label(FrameLocalization.text("원본"), systemImage: colorComparePrevious ? "circle" : "checkmark.circle.fill")
                    }
                    Button {
                        colorComparePrevious = true; loadColorReference()
                    } label: {
                        Label(FrameLocalization.text("편집 전"), systemImage: colorComparePrevious ? "checkmark.circle.fill" : "circle")
                    }
                    Divider()
                    Button {
                        colorCompareFull.toggle()
                    } label: {
                        Label(colorCompareFull ? FrameLocalization.text("분할 비교") : FrameLocalization.text("전체 비교"), systemImage: "rectangle.split.2x1")
                    }
                    Button(FrameLocalization.text("비교 종료"), role: .cancel) { closeColorComparison() }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 34, height: 34)
                        .background(.black.opacity(0.65), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(FrameLocalization.text("비교 방식 선택"))
            }
        }
    }

    @ViewBuilder
    var colorComparisonOverlay: some View {
        if colorCompare, !wantsPlayback, let frame = colorReferenceImage,
           let time = colorReferenceTime, abs(time - playhead) < 0.025,
           previewCanvas.width > 0, previewCanvas.height > 0 {
            GeometryReader { geo in
                let scale = min(geo.size.width / previewCanvas.width, geo.size.height / previewCanvas.height)
                let w = previewCanvas.width * scale, h = previewCanvas.height * scale
                let split = w * CGFloat(colorCompareFull ? 1 : colorCompareFraction)
                ZStack(alignment: .leading) {
                    Image(uiImage: frame).resizable().scaledToFit().frame(width: w, height: h)
                        .mask(alignment: .leading) { Rectangle().frame(width: split, height: h) }
                        .allowsHitTesting(false)
                    if !colorCompareFull {
                        Rectangle().fill(.white).frame(width: 2, height: h).position(x: split, y: h / 2)
                            .allowsHitTesting(false)
                        Image(systemName: "arrow.left.and.right").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.black).frame(width: 34, height: 34).background(.white, in: Circle())
                            .position(x: split, y: h / 2)
                    }
                    // 전체 비교 면에서 선을 드래그할 수 있습니다.
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            colorCompareFull = false
                            colorCompareFraction = min(1, max(0, Double(value.location.x / max(1, w))))
                        })
                    VStack {
                        Spacer()
                        HStack(spacing: 6) {
                            Text(verbatim: colorComparePrevious ? FrameLocalization.text("편집 전") : FrameLocalization.text("원본"))
                            if !colorCompareFull {
                                Image(systemName: "arrow.left.and.right")
                                Text(FrameLocalization.text("현재 보정"))
                            }
                        }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                            .padding(5).background(.black.opacity(0.65), in: Capsule())
                            .padding(.bottom, 5)
                    }.frame(maxWidth: .infinity).allowsHitTesting(false)
                }.frame(width: w, height: h).position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
    }

    func chooseColorFilter(_ id: String?) {
        colorSearchFocused = false
        updateColorDraft(immediate: true) {
            if id == nil { $0.resetFilter() } else { $0.tintFilter = id }
        }
        if let id { colorRecentIDs = ColorFilterHistory.adding(id, to: recentColorFilters).joined(separator: ",") }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    var colorFavorites: Set<String> {
        Set(colorFavoriteIDs.split(separator: ",").map(String.init))
    }

    func toggleColorFavorite(_ id: String) {
        var values = colorFavorites
        if values.contains(id) { values.remove(id) } else { values.insert(id) }
        colorFavoriteIDs = values.sorted().joined(separator: ",")
    }

    func importColorLUT(_ source: URL) throws {
        guard colorDraft != nil else { return }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: source)
        guard data.count <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        _ = try CubeLUT.parse(data)
        let name = "lut_\(UUID().uuidString).cube"
        try data.write(to: library.projectFile(name, projectID: project.id), options: .atomic)
        colorDraftLUTFiles.insert(name)
        updateColorDraft(immediate: true) { $0.lutFile = name; $0.lutIntensity = nil }
    }

    func saveCurrentColorPreset() {
        guard let grade = colorDraft?.grade else { return }
        do {
            let saved = try library.saveColorPreset(name: colorPresetName, grade: grade, projectID: project.id)
            colorSavedPresets.insert(saved, at: 0); colorTab = "내 필터"
        } catch { colorError = error.localizedDescription }
    }

    func applyColorPreset(_ preset: SavedColorPreset) {
        do {
            let grade = try library.materializeColorPreset(preset, projectID: project.id)
            if let name = grade.lutFile { colorDraftLUTFiles.insert(name) }
            updateColorDraft(immediate: true) { $0 = grade }
        } catch { colorError = error.localizedDescription }
    }

    var colorPanel: some View {
        VStack(spacing: 0) {
            colorModeHeader
            HStack(spacing: 5) {
                ForEach([("필터", "camera.filters"), ("조정", "slider.horizontal.3"), ("내 필터", "heart.text.square")], id: \.0) { title, icon in
                    fxTabButton(title, icon: icon, active: colorTab == title) {
                        if colorTab != title { colorSearchFocused = false; colorTab = title }
                    }
                }
            }.padding(.horizontal, 8).padding(.vertical, 3)
            if colorTab == "필터" {
                colorFilterBrowser
            } else if colorTab == "조정" {
                EditorResetRow(title: "보정 초기화") { updateColorDraft(immediate: true) { $0.resetAdjustments() } }
                ScrollView { colorAdjustmentContent.padding(8) }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.adjust", category: colorAdvancedTab ? "advanced" : "basic"))
                    .frame(maxHeight: .infinity)
            } else {
                colorPersonalResetMenu
                ScrollView { colorPersonalContent.padding(8) }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.personal"))
                    .frame(maxHeight: .infinity)
            }
            Divider()
            colorScopeFooter
        }
        .onChange(of: playhead) { _, _ in
            guard !wantsPlayback else { return }
            loadColorThumbnailFrame()
            if colorCompare { loadColorReference() }
        }
        .onChange(of: wantsPlayback) { _, playing in
            if playing {
                closeColorComparison()
                colorSourceTask?.cancel(); colorSourceLoading = false
            } else { loadColorThumbnailFrame() }
        }
        .onChange(of: previewLoading) { _, loading in
            if !loading && colorCompare { loadColorReference() }
        }
        .sheet(isPresented: $colorScopeSheet) { colorScopePicker }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
        .alert(FrameLocalization.text("내 필터 저장"), isPresented: $colorSavePrompt) {
            TextField(FrameLocalization.text("필터 이름"), text: $colorPresetName)
            Button(FrameLocalization.text("취소"), role: .cancel) {}
            Button(FrameLocalization.text("저장")) { saveCurrentColorPreset() }
        } message: { Text(FrameLocalization.text("현재 필터, 보정값, LUT를 내 필터에 저장합니다.")) }
        .alert(FrameLocalization.text("내 필터 이름 변경"), isPresented: $colorRenamePrompt) {
            TextField(FrameLocalization.text("필터 이름"), text: $colorPresetName)
            Button(FrameLocalization.text("취소"), role: .cancel) { colorRenamingPreset = nil }
            Button(FrameLocalization.text("저장")) {
                guard let preset = colorRenamingPreset else { return }
                do {
                    let renamed = try library.renameColorPreset(preset, name: colorPresetName)
                    if let index = colorSavedPresets.firstIndex(where: { $0.id == preset.id }) { colorSavedPresets[index] = renamed }
                } catch { colorError = error.localizedDescription }
                colorRenamingPreset = nil
            }
        }
        .alert(FrameLocalization.text("색상 보정"), isPresented: Binding(get: { colorError != nil }, set: { if !$0 { colorError = nil } })) {
            Button(FrameLocalization.text("확인"), role: .cancel) {}
        } message: { Text(FrameLocalization.text(colorError ?? "")) }
    }

    var colorModeHeader: some View {
        EditorWorkspaceHeader(title: "필터 및 보정") {
            EditorHeaderActionButton(.cancel, label: "필터 편집 취소") { finishColorMode(keep: false) }
        } trailing: {
            EditorHeaderActionButton(.confirm, label: "필터 편집 완료") { finishColorMode(keep: true) }
        }
    }

    func resetColorSearch() {
        colorSearchFocused = false; browseMemory.color.searchVisible = false; browseMemory.color.query = ""
    }

    var colorFilterCategoryBar: some View {
        HStack(spacing: 5) {
            if browseMemory.color.searchVisible {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12))
                    TextField(FrameLocalization.format("%@개 필터 검색", String(describing: ColorFilterCatalog.entries.count)), text: $browseMemory.color.query)
                        .font(.system(size: 12)).focused($colorSearchFocused).submitLabel(.search)
                        .onSubmit { colorSearchFocused = false }
                    if !browseMemory.color.query.isEmpty {
                        Button { browseMemory.color.query = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 30, height: 34)
                        }.buttonStyle(.plain).accessibilityLabel(FrameLocalization.text("검색어 지우기"))
                    }
                }.padding(.horizontal, 8).frame(height: 34)
                    .foregroundStyle(AppTheme.secondaryText)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
                Button(FrameLocalization.text("닫기")) { resetColorSearch() }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    .buttonStyle(.plain).frame(minWidth: 38, minHeight: 36)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(ColorFilterCatalog.categories, id: \.self) { category in
                            Button { browseMemory.color.category = category; browseMemory.color.query = "" } label: {
                                Text(FrameLocalization.text(category)).font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 10).frame(height: 30)
                                    .foregroundStyle(browseMemory.color.category == category ? AppTheme.accentForeground : AppTheme.secondaryText)
                                    .background(browseMemory.color.category == category ? AppTheme.accent : AppTheme.elevated, in: Capsule())
                                    .frame(minHeight: 36).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(browseMemory.color.category == category ? .isSelected : []).id(category)
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.categories"), anchor: .leading)
                if colorSourceLoading && colorSource == nil {
                    ProgressView().controlSize(.small).accessibilityLabel(FrameLocalization.text("영상 프레임 준비 중"))
                } else if colorSourceError {
                    Button { loadColorThumbnailFrame() } label: {
                        Image(systemName: "arrow.clockwise.circle").font(.system(size: 17))
                            .frame(width: 32, height: 36)
                    }.buttonStyle(.plain).foregroundStyle(AppTheme.secondaryText)
                        .accessibilityLabel(FrameLocalization.text("영상 프레임 다시 불러오기"))
                }
                Button {
                    browseMemory.color.searchVisible = true; colorSearchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 34)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).accessibilityLabel(FrameLocalization.text("필터 검색"))
            }
        }.padding(.horizontal, 8)
    }

    var colorFilterBrowser: some View {
        let entries = ColorFilterCatalog.filtered(category: browseMemory.color.category, search: browseMemory.color.query, favorites: colorFavorites, recent: recentColorFilters)
        return VStack(spacing: 2) {
            colorFilterCategoryBar
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: EditorPlatformUI.sample(95)), spacing: 6)], spacing: 6) {
                    colorFilterCard(nil).id("color.none")
                    ForEach(entries) { entry in
                        colorFilterCard(entry).id(entry.id)
                    }
                }.scrollTargetLayout().padding(.horizontal, 8).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.list", category: browseMemory.color.category, search: browseMemory.color.query), validIDs: ["color.none"] + entries.map(\.id))
                .scrollDismissesKeyboard(.interactively)
                .frame(maxHeight: .infinity)
        }.frame(maxHeight: .infinity)
    }

    func colorFilterCard(_ entry: ColorFilterCatalog.Entry?) -> some View {
        let id = entry?.id
        let selected = colorDraft?.grade.tintFilter == id
        var grade = ClipColorGrade(); grade.tintFilter = id
        let thumbnailGrade = grade
        return ZStack(alignment: .topTrailing) {
            Button { chooseColorFilter(id) } label: {
                VStack(spacing: 5) {
                    ColorFilterThumbnail(key: "builtin:" + (id ?? "original"), grade: thumbnailGrade, lutURL: nil, source: colorSource)
                        .frame(height: EditorPlatformUI.sample(62))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    Text(FrameLocalization.text(entry?.title ?? "필터 없음")).font(.system(size: EditorPlatformUI.label(11), weight: selected ? .bold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                }.padding(5).frame(maxWidth: .infinity)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 2 : 1) }
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            if let id {
                Button { toggleColorFavorite(id) } label: {
                    Image(systemName: colorFavorites.contains(id) ? "heart.fill" : "heart")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(colorFavorites.contains(id) ? .pink : .white)
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.62), in: Circle())
                }.buttonStyle(.plain).padding(8).accessibilityLabel(FrameLocalization.text("즐겨찾기 변경"))
            }
        }
    }

    var colorScopeLabel: String {
        guard let draft = colorDraft else { return FrameLocalization.text("현재 클립") }
        if draft.allClips { return FrameLocalization.format("모든 클립 (%lld)", project.clips.count) }
        return draft.additionalClipIDs.isEmpty ? FrameLocalization.text("현재 클립") : FrameLocalization.format("선택 클립 (%lld)", draft.additionalClipIDs.count + 1)
    }

    func changeColorScope(all: Bool, ids: Set<UUID> = []) {
        guard var draft = colorDraft else { return }
        draft.allClips = all; draft.additionalClipIDs = ids.subtracting([draft.original.id]); colorDraft = draft
        loadColorThumbnailFrame(); scheduleColorPreview(immediate: true)
        if colorCompare { loadColorReference() }
    }

    var colorStrengthControl: some View {
        let value = colorDraft?.grade.filterIntensity ?? 1
        return HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 1) {
                Text(FrameLocalization.text("강도")).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                Text("\(Int((min(1, max(0, value)) * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.accent)
            }.frame(minWidth: 31, alignment: .leading)
            Slider(value: Binding(get: { min(1, max(0, colorDraft?.grade.filterIntensity ?? 1)) },
                                  set: { value in updateColorDraft { $0.filterIntensity = value } }),
                   in: 0...1, onEditingChanged: { editing in
                if !editing { scheduleColorPreview(immediate: true) }
            }).tint(AppTheme.accent).accessibilityLabel(FrameLocalization.text("필터 강도"))
        }.frame(maxWidth: .infinity)
    }

    var colorScopeFooter: some View {
        HStack(spacing: 5) {
            if colorTab == "필터", colorDraft?.grade.tintFilter != nil {
                colorStrengthControl
                Divider().frame(height: 24)
            } else {
                Text(verbatim: colorScopeLabel).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Button { colorScopeSheet = true } label: {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(colorDraft?.additionalClipIDs.isEmpty == false ? AppTheme.accent : AppTheme.secondaryText).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(FrameLocalization.format("적용할 클립 직접 선택: %@", colorScopeLabel))
                .disabled(project.clips.count <= 1)
            AllClipsScopeButton(isOn: colorDraft?.allClips == true) {
                changeColorScope(all: colorDraft?.allClips != true)
            }.disabled(project.clips.count <= 1)
                .layoutPriority(1)
        }.padding(.horizontal, 8).frame(minHeight: 44).background(AppTheme.surface)
    }

    var colorScopePicker: some View {
        NavigationStack {
            List {
                Section(FrameLocalization.text("현재 클립은 항상 포함됩니다")) {
                    ForEach(Array(project.clips.enumerated()), id: \.element.id) { index, clip in
                        let selected = colorDraft?.affects(clip) == true
                        Button {
                            guard let draft = colorDraft, clip.id != draft.original.id else { return }
                            var ids = draft.allClips ? Set(project.clips.map(\.id).filter { $0 != draft.original.id }) : draft.additionalClipIDs
                            if ids.contains(clip.id) { ids.remove(clip.id) } else { ids.insert(clip.id) }
                            changeColorScope(all: false, ids: ids)
                        } label: {
                            HStack {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                                Text(FrameLocalization.format("클립 %lld", Int64(index + 1))).foregroundStyle(AppTheme.primaryText)
                                Spacer()
                                Text("\(clip.duration.timeLabel)").font(.caption).foregroundStyle(AppTheme.secondaryText)
                            }
                        }.disabled(clip.id == colorDraft?.original.id)
                    }
                }
                Section { Text(FrameLocalization.text("체크 버튼을 누르면 선택한 클립의 색상 보정값을 현재 설정으로 변경합니다. 원본 영상과 영상 효과는 그대로 유지됩니다."))
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText) }
            }.navigationTitle(FrameLocalization.text("적용할 클립 선택")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { EditorHeaderActionButton(.confirm, label: "필터 적용 범위 선택 완료") { colorScopeSheet = false } } }
        }
    }

    func colorSlider(_ title: String, key: WritableKeyPath<ClipColorGrade, Double?>,
                             normal: Double, range: ClosedRange<Double>, percent: Bool = false) -> some View {
        let value = colorDraft?.grade[keyPath: key] ?? normal
        return colorValueSlider(title, value: value, range: range, resetValue: normal, read: {
            colorDraft?.grade[keyPath: key] ?? normal
        }, write: { value in updateColorDraft { $0[keyPath: key] = value } }, percent: percent)
    }

    func colorValueSlider(_ title: String, value: Double, range: ClosedRange<Double>, resetValue: Double,
                                  read: @escaping () -> Double, write: @escaping (Double) -> Void,
                                  percent: Bool = false) -> some View {
        EditorLayerValueSlider(title: title, value: read(), range: range, step: nil,
            format: percent ? "%.0f%%" : "%.2f", multiplier: percent ? 100 : 1, resetValue: resetValue,
            onEditingChanged: { if !$0 { scheduleColorPreview(immediate: true) } },
            onCommit: { next in write(next); scheduleColorPreview(immediate: true) }, change: write)
    }

    var colorAdjustmentContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                textSegment("기본", selected: !colorAdvancedTab) { colorAdvancedTab = false }
                textSegment("고급", selected: colorAdvancedTab) { colorAdvancedTab = true }
                Spacer(minLength: 0)
            }
            if colorAdvancedTab {
                colorAdvancedContent
            } else {
                colorBasicContent
            }
        }
    }

    var colorBasicContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let histogram = colorSource?.histogram {
                Button {
                    updateColorDraft(immediate: true) {
                        $0.exposure = histogram.automaticExposure; $0.contrast = histogram.automaticContrast
                    }
                } label: {
                    Label(FrameLocalization.text("자동 밝기·대비 보정"), systemImage: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).tint(AppTheme.accent)
            }
            colorSlider("밝기", key: \.brightness, normal: 0, range: -0.5...0.5).id("밝기")
            colorSlider("노출", key: \.exposure, normal: 0, range: -2...2).id("노출")
            colorSlider("대비", key: \.contrast, normal: 1, range: 0...2).id("대비")
            colorSlider("하이라이트", key: \.highlights, normal: 1, range: 0...1).id("하이라이트")
            colorSlider("그림자", key: \.shadows, normal: 0, range: 0...1).id("그림자")
            Divider()
            colorSlider("채도", key: \.saturation, normal: 1, range: 0...2).id("채도")
            colorAdvancedSlider("생동감", key: \.vibrance, range: -1...1).id("생동감")
            colorSlider("색온도", key: \.warmth, normal: 0, range: -1...1).id("색온도")
            colorSlider("색조", key: \.hue, normal: 0, range: -1...1).id("색조")
            colorSlider("선명도", key: \.sharpness, normal: 0, range: 0...2).id("선명도")
            colorSlider("비네팅", key: \.vignetteAmount, normal: 0, range: 0...2).id("비네팅")
        }.scrollTargetLayout()
    }

    var colorAdvancedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let histogram = colorSource?.histogram {
                Text(FrameLocalization.text("원본 프레임 RGB 히스토그램")).font(.system(size: 12, weight: .semibold))
                colorHistogramGraph(histogram).id("histogram")
            }
            colorCurveContent.id("curve")
            Divider()
            colorHSLContent.id("hsl")
            Divider()
            Text(FrameLocalization.text("색상 휠")).font(.system(size: 13, weight: .bold))
            HStack(alignment: .top, spacing: 10) {
                colorWheel("그림자", key: \.shadows)
                colorWheel("중간톤", key: \.midtones)
                colorWheel("하이라이트", key: \.highlights)
            }
            Divider()
            colorAdvancedSlider("안개 감소 · 대비", key: \.dehaze, range: 0...1).id("dehaze")
            colorAdvancedSlider("필름 그레인", key: \.grain, range: 0...1).id("grain")
        }.scrollTargetLayout()
    }

    func colorAdvancedSlider(_ title: String, key: WritableKeyPath<AdvancedColorGrade, Double>,
                                     range: ClosedRange<Double>) -> some View {
        let read: () -> Double = { (colorDraft?.grade.advancedColor ?? AdvancedColorGrade())[keyPath: key] }
        return colorValueSlider(title, value: read(), range: range, resetValue: AdvancedColorGrade()[keyPath: key], read: read, write: { value in
            updateColorDraft {
                var settings = $0.advancedColor ?? AdvancedColorGrade()
                settings[keyPath: key] = value
                $0.advancedColor = settings.isNeutral ? nil : settings
            }
        })
    }

    func colorWheel(_ title: String, key: WritableKeyPath<AdvancedColorGrade, ColorWheelValue>) -> some View {
        ColorWheelControl(title: title, value: (colorDraft?.grade.advancedColor ?? AdvancedColorGrade())[keyPath: key],
                          write: { value in
            updateColorDraft {
                var settings = $0.advancedColor ?? AdvancedColorGrade()
                settings[keyPath: key] = value
                $0.advancedColor = settings.isNeutral ? nil : settings
            }
        }, finish: { scheduleColorPreview(immediate: true) })
    }

    func colorHistogramGraph(_ histogram: ColorFrameHistogram) -> some View {
        let maximum = max(1, (histogram.red + histogram.green + histogram.blue).max() ?? 1)
        return GeometryReader { geo in
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let data = [histogram.red, histogram.green, histogram.blue][index]
                    let channel = [Color.red, .green, .blue][index]
                    Path { path in
                        for i in data.indices {
                            let x = CGFloat(i) * geo.size.width / CGFloat(max(1, data.count - 1))
                            let y = geo.size.height * (1 - CGFloat(data[i]) / CGFloat(maximum))
                            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }.stroke(channel.opacity(0.85), lineWidth: 1.3)
                }
            }
        }.frame(height: 70).padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
    }

    var colorHSLContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(FrameLocalization.text("HSL · 색상별 보정")).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { updateColorDraft(immediate: true) { $0.hslAdjustments = nil } } label: { EditorResetLabel() }.buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                let colors: [Color] = [.red, .yellow, .green, .cyan, .blue, .pink]
                ForEach(0..<6, id: \.self) { index in
                    Button { hslBand = index } label: {
                        Circle().fill(colors[index]).frame(width: 28, height: 28)
                            .overlay { Circle().strokeBorder(hslBand == index ? .white : .clear, lineWidth: 3) }
                    }.buttonStyle(.plain).accessibilityLabel(FrameLocalization.text(["빨강","노랑","초록","청록","파랑","자홍"][index]))
                }
            }.frame(maxWidth: .infinity)
            colorHSLSlider("색상", key: \.hue)
            colorHSLSlider("채도", key: \.saturation)
            colorHSLSlider("명도", key: \.lightness)
        }
    }

    func colorHSLSlider(_ title: String, key: WritableKeyPath<HSLBand, Double>) -> some View {
        let band = hslBand
        let read: () -> Double = {
            let values = colorDraft?.grade.hslAdjustments?.bands ?? HSLAdjustments().bands
            return values.count == 6 ? values[band][keyPath: key] : 0
        }
        return colorValueSlider(title, value: read(), range: -1...1, resetValue: 0, read: read, write: { value in
            updateColorDraft {
                var settings = $0.hslAdjustments ?? HSLAdjustments()
                if settings.bands.count != 6 { settings = HSLAdjustments() }
                settings.bands[band][keyPath: key] = value; $0.hslAdjustments = settings
            }
        })
    }

    var colorCurveContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(FrameLocalization.text("RGB 곡선")).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { updateColorDraft(immediate: true) { $0.rgbCurves = nil } } label: { EditorResetLabel(title: "곡선 초기화") }.buttonStyle(.plain)
            }
            HStack {
                ForEach([("master", "전체"), ("red", "빨강"), ("green", "초록"), ("blue", "파랑")], id: \.0) { value, title in
                    textSegment(title, selected: curveChannel == value) { curveChannel = value }
                }
            }
            let color: Color = curveChannel == "red" ? .red : curveChannel == "green" ? .green : curveChannel == "blue" ? .blue : AppTheme.primaryText
            ColorCurveControl(values: colorCurveValues(), color: color, write: { index, value in
                updateColorDraft {
                    var curves = $0.rgbCurves ?? RGBCurves()
                    let normal = [0.0, 0.25, 0.5, 0.75, 1.0]
                    if curves.red.count != 5 || curves.green.count != 5 || curves.blue.count != 5 { curves = RGBCurves() }
                    switch curveChannel {
                    case "master":
                        var master = curves.master ?? normal
                        if master.count != 5 { master = normal }
                        master[index] = value; curves.master = master
                    case "red": curves.red[index] = value
                    case "green": curves.green[index] = value
                    default: curves.blue[index] = value
                    }
                    $0.rgbCurves = curves
                }
            }, finish: { scheduleColorPreview(immediate: true) })
            Text(FrameLocalization.text("곡선의 점을 위아래로 움직여 해당 밝기 구간을 보정하세요."))
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }
    }

    func colorCurveValues() -> [Double] {
        let curves = colorDraft?.grade.rgbCurves ?? RGBCurves()
        let normal = [0.0, 0.25, 0.5, 0.75, 1.0]
        let values: [Double]
        switch curveChannel {
        case "master": values = curves.master ?? normal
        case "red": values = curves.red
        case "green": values = curves.green
        default: values = curves.blue
        }
        return values.count == 5 && values.allSatisfy(\.isFinite) ? values.map { min(1, max(0, $0)) } : normal
    }

    func copyCurrentColor() {
        guard let grade = colorDraft?.grade else { return }
        do { try library.copyColorGrade(grade, projectID: project.id); colorCopyNotice = "보정값을 복사했어요." }
        catch { colorError = error.localizedDescription }
    }

    func pasteCurrentColor() {
        do {
            guard let grade = try library.pasteColorGrade(projectID: project.id) else { return }
            if let name = grade.lutFile { colorDraftLUTFiles.insert(name) }
            updateColorDraft(immediate: true) { $0 = grade }
            colorCopyNotice = "복사한 보정값을 적용했어요."
        } catch { colorError = error.localizedDescription }
    }

    var colorPersonalResetMenu: some View {
        HStack {
            Spacer(minLength: 0)
            Menu {
                Button(FrameLocalization.text("기본 필터만 초기화")) { updateColorDraft(immediate: true) { $0.resetFilter() } }
                Button(FrameLocalization.text("보정만 초기화")) { updateColorDraft(immediate: true) { $0.resetAdjustments() } }
                Button(FrameLocalization.text("모두 초기화"), role: .destructive) { updateColorDraft(immediate: true) { $0 = ClipColorGrade() } }
            } label: { EditorResetLabel() }
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    var colorPersonalContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(FrameLocalization.text("복사"), systemImage: "doc.on.doc") { copyCurrentColor() }.buttonStyle(.bordered)
                Button(FrameLocalization.text("붙여넣기"), systemImage: "doc.on.clipboard") { pasteCurrentColor() }
                    .buttonStyle(.bordered).disabled(library.copiedColorGrade == nil)
                Spacer(minLength: 0)

            }.font(.system(size: 12, weight: .medium))
            if let notice = colorCopyNotice { Text(FrameLocalization.text(notice)).font(.system(size: 11)).foregroundStyle(AppTheme.accent) }
            Divider()
            HStack {
                Text("LUT · .cube").font(.system(size: 13, weight: .bold))
                Spacer()
                Button(FrameLocalization.text("가져오기"), systemImage: "square.and.arrow.down") { showLUTImporter = true }
                    .font(.system(size: 12, weight: .medium)).buttonStyle(.bordered)
            }
            if colorDraft?.grade.lutFile != nil {
                Label(FrameLocalization.text("LUT 적용 중"), systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(AppTheme.accent)
                colorSlider("LUT 강도", key: \.lutIntensity, normal: 1, range: 0...1, percent: true)
                Button(FrameLocalization.text("LUT 제거"), role: .destructive) { updateColorDraft(immediate: true) { $0.lutFile = nil; $0.lutIntensity = nil } }
                    .font(.system(size: 12))
            } else {
                Text(FrameLocalization.text("외부 3D LUT 파일을 가져와 필터와 함께 적용할 수 있어요.")).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            Divider()
            HStack {
                Text(FrameLocalization.text("내 필터")).font(.system(size: 13, weight: .bold))
                Spacer()
                Button(FrameLocalization.text("현재 필터 저장"), systemImage: "plus") { colorPresetName = ""; colorSavePrompt = true }
                    .font(.system(size: 12, weight: .semibold)).buttonStyle(.borderedProminent).tint(AppTheme.accent)
            }
            if colorSavedPresets.isEmpty {
                Text(FrameLocalization.text("마음에 드는 색감과 보정값을 저장해 다른 프로젝트에서 사용하세요."))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).padding(.vertical, 8)
            }
            ForEach(colorSavedPresets) { preset in
                HStack(spacing: 10) {
                    ColorFilterThumbnail(key: "custom:" + preset.id.uuidString, grade: preset.grade,
                                         lutURL: library.colorPresetLUTURL(preset), source: colorSource)
                        .frame(width: 98, height: 55).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: preset.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(verbatim: preset.hasLUT ? FrameLocalization.text("보정 + LUT") : FrameLocalization.text("사용자 보정")).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Button(FrameLocalization.text("적용")) { applyColorPreset(preset) }.font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered)
                    Menu {
                        Button(FrameLocalization.text("이름 변경"), systemImage: "pencil") {
                            colorRenamingPreset = preset; colorPresetName = preset.name; colorRenamePrompt = true
                        }
                        Button(role: .destructive) {
                            do { try library.deleteColorPreset(preset); colorSavedPresets.removeAll { $0.id == preset.id } }
                            catch { colorError = error.localizedDescription }
                        } label: { Label(FrameLocalization.text("삭제"), systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 14)).frame(width: 32, height: 34) }
                        .accessibilityLabel(FrameLocalization.text("내 필터 관리"))
                }.padding(7).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10)).id(preset.id.uuidString)
            }
        }.scrollTargetLayout()
    }

    // MARK: - 캔버스 스튜디오
}
