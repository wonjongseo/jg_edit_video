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

// 개별 조정 행과 탭을 작은 타입 경계로 조립합니다. 최적화 빌드에서 큰 EditorView
// 제네릭 튜플을 한 프레임에 생성하지 않고 실제 선택된 탭만 평가합니다.
private struct ColorAdjustmentRow: Identifiable {
    let id: String
    let content: AnyView
    init(_ id: String, _ content: AnyView) { self.id = id; self.content = content }
}

private struct ColorAdjustmentRows: View {
    let rows: [ColorAdjustmentRow]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows) { row in row.content }
        }.scrollTargetLayout()
    }
}

private struct ColorPanelLayout: View {
    let header: AnyView
    let scope: AnyView
    let strength: AnyView?
    let tabs: AnyView
    let content: AnyView
    var body: some View {
        VStack(spacing: 0) {
            header
            scope
            if let strength { strength }
            tabs
            content
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.background)
    }
}

struct ColorRuntimeControls {
    let tab: Binding<EditorPanelTab>
    let advanced: Binding<Bool>
    let changeBrightness: (Double) -> Void
    let finish: (Bool) -> Void
}

enum ColorAdjustmentSafety {
    static func value(_ value: Double, range: ClosedRange<Double>, fallback: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, value.isFinite ? value : fallback))
    }
}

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
        activeTool = .filters
        colorDraft = ColorEditDraft(clip: clip)
        colorCompare = false; colorSearchFocused = false; colorChangedOnly = false; colorActiveControl = nil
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
                colorError = AppString.sourceClipsChangedDuringEditingCancelAndReopen.rawValue
                return
            }
            let updated = draft.applying(to: project.clips)
            if updated != project.clips {
                var next = project; next.clips = updated
                guard commitEditorChange(next) else { return }
            }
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
                if !Task.isCancelled, colorReferenceToken == token { colorError = AppString.couldNotReadComparisonFrameValue.format( error.localizedDescription); colorCompare = false }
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
                    Text(verbatim: colorCompare ? AppString.comparing.localized : AppString.compare.localized).lineLimit(1)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(colorCompare ? AppTheme.accentForeground : .white)
                .padding(.horizontal, 9).frame(height: 34)
                .background(colorCompare ? AppTheme.accent : Color.black.opacity(0.65), in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(AppString.beforeAfter.localized)
                .accessibilityAddTraits(colorCompare ? .isSelected : [])
            if colorCompare {
                Menu {
                    Button {
                        colorComparePrevious = false; loadColorReference()
                    } label: {
                        Label(AppString.original.localized, systemImage: colorComparePrevious ? "circle" : "checkmark.circle.fill")
                    }
                    Button {
                        colorComparePrevious = true; loadColorReference()
                    } label: {
                        Label(AppString.beforeEditing.localized, systemImage: colorComparePrevious ? "checkmark.circle.fill" : "circle")
                    }
                    Divider()
                    Button {
                        colorCompareFull.toggle()
                    } label: {
                        Label(colorCompareFull ? AppString.splitComparison.localized : AppString.fullComparison.localized, systemImage: "rectangle.split.2x1")
                    }
                    Button(AppString.endComparison.localized, role: .cancel) { closeColorComparison() }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 34, height: 34)
                        .background(.black.opacity(0.65), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(AppString.comparisonMode.localized)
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
                            Text(verbatim: colorComparePrevious ? AppString.beforeEditing.localized : AppString.original.localized)
                            if !colorCompareFull {
                                Image(systemName: "arrow.left.and.right")
                                Text(AppString.currentAdjustments.localized)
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
            colorSavedPresets.insert(saved, at: 0); colorTab = .myFilters
        } catch { colorError = error.localizedDescription }
    }

    func applyColorPreset(_ preset: SavedColorPreset) {
        do {
            let grade = try library.materializeColorPreset(preset, projectID: project.id)
            if let name = grade.lutFile { colorDraftLUTFiles.insert(name) }
            updateColorDraft(immediate: true) { $0 = grade }
        } catch { colorError = error.localizedDescription }
    }

    var colorPanel: AnyView { makeColorPanel() }

    @inline(never)
    private func makeColorPanel() -> AnyView {
        let header = AnyView(colorModeHeader)
        let scope = colorTab == .filters ? AnyView(EmptyView()) : AnyView(HStack { Spacer(); colorScopeFooter }.padding(.horizontal, 10))
        let strength: AnyView? = nil
        let tabs = colorPanelTabs()
        let content = colorSelectedPanel()
        let panel = ColorPanelLayout(header: header, scope: scope, strength: strength, tabs: tabs, content: content)
        return colorPanelLifecycle(AnyView(panel))
    }

    @inline(never)
    private func colorStrengthPanel() -> AnyView {
        AnyView(colorStrengthControl.padding(.horizontal, 10))
    }

    @inline(never)
    private func colorPanelTabs() -> AnyView {
        AnyView(HStack(spacing: 5) {
            ForEach([(EditorPanelTab.filters, "camera.filters"), (.colorAdjust, "slider.horizontal.3"), (.myFilters, "heart.text.square")], id: \.0) { title, icon in
                fxTabButton(title.displayKey, icon: icon, active: colorTab == title) {
                    if colorTab != title { colorSearchFocused = false; colorTab = title }
                }.tutorialHighlight((tutorialStep == .color || tutorialTip == .effects) && title == .colorAdjust && colorTab != .colorAdjust)
            }
            Button {
                if let draft = colorDraft, draft.applying(to: project.clips) != project.clips {
                    showTimedColorTransition = true
                } else {
                    finishColorMode(keep: true)
                    if colorDraft == nil { beginTimedColorMode() }
                }
            } label: {
                Label(AppString.timedColorFilters.localized, systemImage: "clock")
                    .font(.caption).lineLimit(2)
            }.disabled(colorDraft == nil)
        }.padding(.horizontal, 8).padding(.vertical, 3)
        .confirmationDialog(AppString.finishFilterEditing.localized, isPresented: $showTimedColorTransition, titleVisibility: .visible) {
            Button(AppString.apply.localized) {
                finishColorMode(keep: true)
                if colorDraft == nil { beginTimedColorMode() }
            }
            Button(AppString.cancel.localized, role: .cancel) {}
        })
    }

    @inline(never)
    private func colorSelectedPanel() -> AnyView {
        let selected = colorTab
        let advanced = colorAdvancedTab
        let content: AnyView
        if selected == .colorAdjust { content = colorAdjustmentPanel() }
        else if selected == .myFilters { content = colorPersonalPanel() }
        else { content = colorFiltersPanel() }
        guard let appearance = colorRuntimeAppearance else { return content }
        let controls = ColorRuntimeControls(tab: $colorTab, advanced: $colorAdvancedTab,
            changeBrightness: { value in
                writeColorAdjustment(\.brightness, value: value, range: -0.5...0.5, normal: 0)
                scheduleColorPreview(immediate: true)
            }, finish: { finishColorMode(keep: $0) })
        return AnyView(content.onAppear { appearance(selected, advanced, controls) }
            .id(selected.rawValue + (selected == .colorAdjust ? (advanced ? ".advanced" : ".basic") : "")))
    }

    @inline(never)
    private func colorFiltersPanel() -> AnyView { AnyView(colorFilterBrowser) }

    @inline(never)
    private func colorAdjustmentPanel() -> AnyView {
        let content = colorAdjustmentContent
        return AnyView(VStack(spacing: 0) {
            EditorResetRow(title: AppString.resetAdjustments.rawValue) { updateColorDraft(immediate: true) { $0.resetAdjustments() } }
            ScrollView { content.padding(8) }.tutorialTargetViewport()
                .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.adjust", category: colorAdvancedTab ? "advanced" : "basic"))
                .frame(maxHeight: .infinity)
        })
    }

    @inline(never)
    private func colorPersonalPanel() -> AnyView {
        let content = colorPersonalContent
        return AnyView(VStack(spacing: 0) {
            colorPersonalResetMenu
            ScrollView { content.padding(8) }
                .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.personal"))
                .frame(maxHeight: .infinity)
        })
    }

    @inline(never)
    private func colorPanelLifecycle(_ panel: AnyView) -> AnyView {
        AnyView(panel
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
        .alert(AppString.saveMyFilter.localized, isPresented: $colorSavePrompt) {
            TextField(AppString.filterName.localized, text: $colorPresetName)
            Button(AppString.cancel.localized, role: .cancel) {}
            Button(AppString.save.localized) { saveCurrentColorPreset() }
        } message: { Text(AppString.saveCurrentFilterAdjustmentsAndLutToMyFilters.localized) }
        .alert(AppString.renameMyFilter.localized, isPresented: $colorRenamePrompt) {
            TextField(AppString.filterName.localized, text: $colorPresetName)
            Button(AppString.cancel.localized, role: .cancel) { colorRenamingPreset = nil }
            Button(AppString.save.localized) {
                guard let preset = colorRenamingPreset else { return }
                do {
                    let renamed = try library.renameColorPreset(preset, name: colorPresetName)
                    if let index = colorSavedPresets.firstIndex(where: { $0.id == preset.id }) { colorSavedPresets[index] = renamed }
                } catch { colorError = error.localizedDescription }
                colorRenamingPreset = nil
            }
        }
        .alert(AppString.colorCorrection.localized, isPresented: Binding(get: { colorError != nil }, set: { if !$0 { colorError = nil } })) {
            Button(AppString.ok.localized, role: .cancel) {}
        } message: { Text(FrameLocalization.text(colorError ?? "")) })
    }

    var colorModeHeader: some View {
        EditorWorkspaceHeader(title: AppString.filtersAndAdjustments.rawValue) {
            EditorHeaderActionButton(.cancel, label: AppString.cancelFilterEditing.rawValue) { finishColorMode(keep: false) }
        } trailing: {
            EditorHeaderActionButton(.confirm, label: AppString.finishFilterEditing.rawValue) { finishColorMode(keep: true) }
        }
    }

    func resetColorSearch() {
        colorSearchFocused = false; browseMemory.color.searchVisible = false; browseMemory.color.query = ""
    }

    var colorFilterCategoryBar: some View {
        EditorCatalogBar(searching: browseMemory.color.searchVisible,
            categories: AnyView(ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(ColorFilterCatalog.categories, id: \.self) { category in
                        EditorCatalogCategory(title: FrameLocalization.text(category), selected: browseMemory.color.category == category) {
                            browseMemory.color.category = category; browseMemory.color.query = ""
                        }.id(category)
                    }
                }.scrollTargetLayout()
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.categories"), anchor: .leading)),
            searchField: AnyView(HStack(spacing: 6) {
                TextField(AppString.searchValueFilters.format(String(ColorFilterCatalog.entries.count)), text: $browseMemory.color.query)
                    .font(.subheadline).focused($colorSearchFocused).submitLabel(.search)
                    .onSubmit { colorSearchFocused = false }
                if !browseMemory.color.query.isEmpty {
                    Button { browseMemory.color.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(AppString.clearSearch_13121d.localized)
                }
            }.padding(.leading, 10).frame(minHeight: 44)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))),
            searchAction: {
                if browseMemory.color.searchVisible { resetColorSearch() }
                else { browseMemory.color.searchVisible = true; colorSearchFocused = true }
            }, searchTitle: AppString.searchFilters.rawValue, expanded: catalogExpanded("color"),
            expandAction: { toggleCatalogExpansion("color") }, accessory: colorCatalogStatus, runtimeAppearance: catalogRuntimeAppearance)
    }

    private var colorCatalogStatus: AnyView? {
        if colorSourceLoading && colorSource == nil {
            return AnyView(ProgressView().controlSize(.small).accessibilityLabel(AppString.preparingVideoFrame.localized))
        }
        if colorSourceError {
            return AnyView(EditorCatalogIconButton(icon: "arrow.clockwise", title: AppString.reloadVideoFrame.rawValue) {
                loadColorThumbnailFrame()
            })
        }
        return nil
    }

    var colorFilterBrowser: some View {
        let entries = ColorFilterCatalog.filtered(category: browseMemory.color.category, search: browseMemory.color.query, favorites: colorFavorites, recent: recentColorFilters)
        return VStack(spacing: 2) {
            colorFilterCategoryBar
            GeometryReader { geo in
                let width = max(1, geo.size.width - 2 * EditorCatalogMetrics.inset)
                ScrollView {
                    LazyVGrid(columns: EditorCatalogMetrics.columns(width: width), spacing: EditorCatalogMetrics.gap) {
                        colorFilterCard(nil).id("color.none")
                        ForEach(entries) { entry in colorFilterCard(entry).id(entry.id) }
                    }.scrollTargetLayout().padding(.horizontal, EditorCatalogMetrics.inset).padding(.vertical, 4)
                    if entries.isEmpty { EditorCatalogEmptyState(clear: { resetColorSearch() }, canClear: !browseMemory.color.query.isEmpty) }
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.list", category: browseMemory.color.category, search: browseMemory.color.query), validIDs: ["color.none"] + entries.map(\.id))
                    .scrollDismissesKeyboard(.interactively).clipped()
            }
            colorCatalogFooter
        }.frame(maxHeight: .infinity)
    }

    private var colorCatalogFooter: some View {
        HStack(spacing: 8) {
            if colorDraft?.grade.tintFilter != nil { colorStrengthControl }
            else { Spacer(minLength: 0) }
            colorScopeFooter
        }.padding(.horizontal, EditorCatalogMetrics.inset).padding(.vertical, 2)
            .background(AppTheme.surface)
    }

    func colorFilterCard(_ entry: ColorFilterCatalog.Entry?) -> some View {
        let id = entry?.id
        let selected = colorDraft?.grade.tintFilter == id
        var grade = ClipColorGrade(); grade.tintFilter = id
        let thumbnailGrade = grade
        return Button { chooseColorFilter(id) } label: {
            VStack(spacing: 2) {
                ColorFilterThumbnail(key: "builtin:" + (id ?? "original"), grade: thumbnailGrade, lutURL: nil, source: colorSource)
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(alignment: .topLeading) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                                .padding(4).accessibilityHidden(true)
                        }
                    }
                Text(FrameLocalization.text(entry?.title ?? AppString.noFilter.rawValue))
                    .font(.system(size: EditorPlatformUI.label(11), weight: selected ? .semibold : .medium))
                    .lineLimit(2).foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }.padding(3).modifier(EditorCatalogCardChrome(selected: selected))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(Text(FrameLocalization.text(entry?.title ?? AppString.noFilter.rawValue)))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .overlay(alignment: .topTrailing) {
                if let id {
                    EditorCatalogFavoriteButton(favorite: colorFavorites.contains(id), corner: true) { toggleColorFavorite(id) }
                        .background(alignment: .topTrailing) {
                            Circle().fill(AppTheme.surface.opacity(0.9)).frame(width: 24, height: 24).padding(2)
                                .allowsHitTesting(false)
                        }
                }
            }
    }

    var colorScopeLabel: String {
        guard let draft = colorDraft else { return AppString.currentClip.localized }
        if draft.allClips { return AppString.allClipsValue.format( project.clips.count) }
        return draft.additionalClipIDs.isEmpty ? AppString.currentClip.localized : AppString.selectedClipsValue.format( draft.additionalClipIDs.count + 1)
    }

    func changeColorScope(all: Bool, ids: Set<UUID> = []) {
        guard var draft = colorDraft else { return }
        draft.allClips = all; draft.additionalClipIDs = ids.subtracting([draft.original.id]); colorDraft = draft
        loadColorThumbnailFrame(); scheduleColorPreview(immediate: true)
        if colorCompare { loadColorReference() }
    }

    var colorStrengthControl: some View {
        let value = ColorAdjustmentSafety.value(colorDraft?.grade.filterIntensity ?? 1, range: 0...1, fallback: 1)
        return HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 1) {
                Text(AppString.intensity.localized).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                Text("\(Int((min(1, max(0, value)) * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.accent)
            }.frame(minWidth: 31, alignment: .leading)
            Slider(value: Binding(get: { ColorAdjustmentSafety.value(colorDraft?.grade.filterIntensity ?? 1, range: 0...1, fallback: 1) },
                                  set: { value in updateColorDraft { $0.filterIntensity = value } }),
                   in: 0...1, onEditingChanged: { editing in
                if !editing { scheduleColorPreview(immediate: true) }
            }).tint(AppTheme.accent).accessibilityLabel(AppString.filterIntensity.localized)
        }.frame(maxWidth: .infinity)
    }

    var colorScopeFooter: some View {
        Menu {
            Button { changeColorScope(all: false) } label: {
                Label(AppString.currentClip.localized, systemImage: colorDraft?.allClips != true && colorDraft?.additionalClipIDs.isEmpty != false ? "checkmark" : "film")
            }
            Button { changeColorScope(all: true) } label: {
                Label(AppString.applyToAll.localized, systemImage: colorDraft?.allClips == true ? "checkmark" : "square.stack")
            }.disabled(project.clips.count <= 1)
            Button { colorScopeSheet = true } label: {
                Label(AppString.selectClipsToApplyTo_d55ef1.localized, systemImage: "list.bullet.rectangle")
            }.disabled(project.clips.count <= 1)
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: colorScopeLabel).font(.caption.weight(.medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
            }.foregroundStyle(AppTheme.accent).frame(minHeight: 44)
        }.accessibilityLabel(AppString.chooseClipsToApplyToValue.format(colorScopeLabel))
    }

    var colorScopePicker: some View {
        NavigationStack {
            List {
                Section(AppString.theCurrentClipIsAlwaysIncluded.localized) {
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
                                Text(AppString.clipValue.format( Int64(index + 1))).foregroundStyle(AppTheme.primaryText)
                                Spacer()
                                Text("\(clip.duration.timeLabel)").font(.caption).foregroundStyle(AppTheme.secondaryText)
                            }
                        }.disabled(clip.id == colorDraft?.original.id)
                    }
                }
                Section { Text(AppString.confirmToReplaceSelectedClipsColorAdjustmentsWithTheCurrentS_05ba46.localized)
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText) }
            }.navigationTitle(AppString.selectClipsToApplyTo_d55ef1.localized).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { EditorHeaderActionButton(.confirm, label: AppString.filterScopeSelected.rawValue) { colorScopeSheet = false } } }
        }
    }

    private func writeColorAdjustment(_ key: WritableKeyPath<ClipColorGrade, Double?>, value: Double,
                                      range: ClosedRange<Double>, normal: Double) {
        updateColorDraft { $0[keyPath: key] = ColorAdjustmentSafety.value(value, range: range, fallback: normal) }
    }

    @inline(never)
    func colorSlider(_ title: String, key: WritableKeyPath<ClipColorGrade, Double?>,
                             normal: Double, range: ClosedRange<Double>, percent: Bool = false) -> AnyView {
        let value = colorDraft?.grade[keyPath: key] ?? normal
        return colorValueSlider(title, value: value, range: range, resetValue: normal, read: {
            colorDraft?.grade[keyPath: key] ?? normal
        }, write: { value in writeColorAdjustment(key, value: value, range: range, normal: normal) }, percent: percent)
    }

    @inline(never)
    func colorValueSlider(_ title: String, value: Double, range: ClosedRange<Double>, resetValue: Double,
                                  read: @escaping () -> Double, write: @escaping (Double) -> Void,
                                  percent: Bool = false) -> AnyView {
        let safe = ColorAdjustmentSafety.value(read(), range: range, fallback: resetValue)
        let changed = abs(safe - resetValue) > 0.000001
        guard !colorChangedOnly || changed || colorActiveControl == title else { return AnyView(EmptyView()) }
        let apply: (Double) -> Void = { write(ColorAdjustmentSafety.value($0, range: range, fallback: resetValue)) }
        return AnyView(
                EditorLayerValueSlider(title: title, value: safe, range: range, step: nil,
                    format: percent ? "%.0f%%" : "%.2f", multiplier: percent ? 100 : 1, resetValue: resetValue,
                    onEditingChanged: { editing in
                        colorActiveControl = editing ? title : nil
                        if !editing { scheduleColorPreview(immediate: true) }
                    },
                    onCommit: { next in apply(next); scheduleColorPreview(immediate: true) }, change: apply)
                    .padding(6).background(changed ? AppTheme.accent.opacity(0.10) : Color.clear,in:RoundedRectangle(cornerRadius:8)))
    }

    var colorAdjustmentContent: AnyView { makeColorAdjustmentContent() }

    @inline(never)
    private func makeColorAdjustmentContent() -> AnyView {
        let controls = colorAdjustmentTabs()
        let content = colorAdvancedTab ? colorAdvancedContent : colorBasicContent
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            controls
            if !colorAdvancedTab && colorChangedOnly && !hasChangedBasicColor {
                Text(AppString.uxNoChangedProperties.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            content
        })
    }

    @inline(never)
    private func colorAdjustmentTabs() -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                textSegment(AppString.basic.rawValue, selected: !colorAdvancedTab) { colorAdvancedTab = false }
                textSegment(AppString.advanced.rawValue, selected: colorAdvancedTab) { colorAdvancedTab = true }
                Spacer(minLength: 0)
            }
            Toggle(AppString.uxChangedProperties.localized, isOn: $colorChangedOnly).tint(AppTheme.accent).font(.subheadline)
        })
    }

    private var hasChangedBasicColor: Bool {
        guard let grade = colorDraft?.grade else { return false }
        let values: [Double] = [grade.brightness ?? 0,grade.exposure ?? 0,(grade.contrast ?? 1)-1,
            (grade.highlights ?? 1)-1,grade.shadows ?? 0,(grade.saturation ?? 1)-1,grade.warmth ?? 0,
            grade.hue ?? 0,grade.sharpness ?? 0,grade.vignetteAmount ?? 0,grade.advancedColor?.vibrance ?? 0]
        return values.contains { abs($0) > 0.000001 }
    }

    private func colorRowVisible(_ title: String, value: Double, range: ClosedRange<Double>, normal: Double) -> Bool {
        !colorChangedOnly || colorActiveControl == title ||
            abs(ColorAdjustmentSafety.value(value, range: range, fallback: normal) - normal) > 0.000001
    }

    var colorBasicContent: AnyView { makeColorBasicContent() }

    @inline(never)
    private func makeColorBasicContent() -> AnyView {
        var rows: [ColorAdjustmentRow] = []
        if colorSource?.isHDR != true, colorSource?.histogram != nil { rows.append(ColorAdjustmentRow("auto", colorAutomaticCorrection())) }
        if colorRowVisible(AppString.brightness.rawValue, value: colorDraft?.grade.brightness ?? 0, range: -0.5...0.5, normal: 0) {
            rows.append(ColorAdjustmentRow(AppString.brightness.rawValue, AnyView(colorSlider(AppString.brightness.rawValue, key: \.brightness, normal: 0, range: -0.5...0.5).id(AppString.brightness.rawValue))))
        }
        if colorRowVisible(AppString.exposure.rawValue, value: colorDraft?.grade.exposure ?? 0, range: -2...2, normal: 0) {
            rows.append(ColorAdjustmentRow(AppString.exposure.rawValue, AnyView(colorSlider(AppString.exposure.rawValue, key: \.exposure, normal: 0, range: -2...2).id(AppString.exposure.rawValue))))
        }
        if colorRowVisible(AppString.contrast.rawValue, value: colorDraft?.grade.contrast ?? 1, range: 0...2, normal: 1) {
            rows.append(ColorAdjustmentRow(AppString.contrast.rawValue, AnyView(colorSlider(AppString.contrast.rawValue, key: \.contrast, normal: 1, range: 0...2).id(AppString.contrast.rawValue))))
        }
        if colorRowVisible(AppString.highlights_1b7d4d.rawValue, value: colorDraft?.grade.highlights ?? 1, range: 0...1, normal: 1) {
            rows.append(ColorAdjustmentRow(AppString.highlights_1b7d4d.rawValue, AnyView(colorSlider(AppString.highlights_1b7d4d.rawValue, key: \.highlights, normal: 1, range: 0...1).id(AppString.highlights_1b7d4d.rawValue))))
        }
        if colorRowVisible(AppString.shadow.rawValue, value: colorDraft?.grade.shadows ?? 0, range: 0...1, normal: 0) {
            rows.append(ColorAdjustmentRow(AppString.shadow.rawValue, AnyView(colorSlider(AppString.shadow.rawValue, key: \.shadows, normal: 0, range: 0...1).id(AppString.shadow.rawValue))))
        }
        rows.append(ColorAdjustmentRow("divider", AnyView(Divider())))
        if colorRowVisible(AppString.saturation.rawValue, value: colorDraft?.grade.saturation ?? 1, range: 0...2, normal: 1) {
            rows.append(ColorAdjustmentRow(AppString.saturation.rawValue, AnyView(colorSlider(AppString.saturation.rawValue, key: \.saturation, normal: 1, range: 0...2).id(AppString.saturation.rawValue))))
        }
        if colorRowVisible(AppString.vibrance.rawValue, value: colorDraft?.grade.advancedColor?.vibrance ?? 0, range: -1...1, normal: 0) {
            rows.append(ColorAdjustmentRow(AppString.vibrance.rawValue, AnyView(colorAdvancedSlider(AppString.vibrance.rawValue, key: \.vibrance, range: -1...1).id(AppString.vibrance.rawValue).tutorialHighlight(tutorialStep == .color || tutorialTip == .effects, priority: 10))))
        }
        if colorRowVisible(AppString.temperature.rawValue, value: colorDraft?.grade.warmth ?? 0, range: -1...1, normal: 0) {
            rows.append(ColorAdjustmentRow(AppString.temperature.rawValue, AnyView(colorSlider(AppString.temperature.rawValue, key: \.warmth, normal: 0, range: -1...1).id(AppString.temperature.rawValue))))
        }
        if colorRowVisible(AppString.hue.rawValue, value: colorDraft?.grade.hue ?? 0, range: -1...1, normal: 0) {
            rows.append(ColorAdjustmentRow(AppString.hue.rawValue, AnyView(colorSlider(AppString.hue.rawValue, key: \.hue, normal: 0, range: -1...1).id(AppString.hue.rawValue))))
        }
        if colorRowVisible(AppString.sharpness.rawValue, value: colorDraft?.grade.sharpness ?? 0, range: 0...2, normal: 0) {
            rows.append(ColorAdjustmentRow(AppString.sharpness.rawValue, AnyView(colorSlider(AppString.sharpness.rawValue, key: \.sharpness, normal: 0, range: 0...2).id(AppString.sharpness.rawValue))))
        }
        if colorRowVisible(AppString.vignette_dc96e5.rawValue, value: colorDraft?.grade.vignetteAmount ?? 0, range: 0...2, normal: 0) {
            rows.append(ColorAdjustmentRow(AppString.vignette_dc96e5.rawValue, AnyView(colorSlider(AppString.vignette_dc96e5.rawValue, key: \.vignetteAmount, normal: 0, range: 0...2).id(AppString.vignette_dc96e5.rawValue))))
        }
        return AnyView(ColorAdjustmentRows(rows: rows))
    }

    @inline(never)
    private func colorAutomaticCorrection() -> AnyView {
        AnyView(Group {
            if colorSource?.isHDR != true, let histogram = colorSource?.histogram {
                Button {
                    updateColorDraft(immediate: true) {
                        $0.exposure = histogram.automaticExposure; $0.contrast = histogram.automaticContrast
                    }
                } label: {
                    Label(AppString.autoBrightnessAndContrast.localized, systemImage: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).tint(AppTheme.accent)
            }
        })
    }

    var colorAdvancedContent: AnyView { makeColorAdvancedContent() }

    @inline(never)
    private func makeColorAdvancedContent() -> AnyView {
        let grade = colorDraft?.grade
        let curves = grade?.rgbCurves ?? RGBCurves()
        let identity = RGBCurves()
        let hasCurves = curves.red != identity.red || curves.green != identity.green || curves.blue != identity.blue ||
            (curves.master ?? identity.red) != identity.red
        let hasHSL = (grade?.hslAdjustments ?? HSLAdjustments()) != HSLAdjustments()
        let hasWheel = grade?.advancedColor?.hasWheel == true
        var rows: [ColorAdjustmentRow] = [ColorAdjustmentRow("scopes", colorScopeGraphs())]
        // 고급 항목의 ID와 순서를 고정해 변경 항목 필터에서도 다른 컨트롤로 상태가 이동하지 않도록 합니다.
        if !colorChangedOnly || hasCurves || colorActiveControl == "curve" { rows.append(ColorAdjustmentRow("curve", colorCurveSection(changed: hasCurves))) }
        if !colorChangedOnly || hasHSL || colorActiveControl != nil { rows.append(ColorAdjustmentRow("hsl", colorHSLSection(changed: hasHSL))) }
        if !colorChangedOnly || hasWheel || colorActiveControl == "wheel" { rows.append(ColorAdjustmentRow("wheel", colorWheelSection())) }
        rows.append(ColorAdjustmentRow("divider", AnyView(Divider())))
        rows.append(ColorAdjustmentRow("empty", colorAdvancedEmptyNotice(hasCurves: hasCurves, hasHSL: hasHSL, hasWheel: hasWheel)))
        if colorRowVisible(AppString.dehazeContrast.rawValue, value: colorDraft?.grade.advancedColor?.dehaze ?? 0, range: 0...1, normal: 0) {
            rows.append(ColorAdjustmentRow("dehaze", AnyView(colorAdvancedSlider(AppString.dehazeContrast.rawValue, key: \.dehaze, range: 0...1).id("dehaze"))))
        }
        if colorRowVisible(AppString.filmGrain.rawValue, value: colorDraft?.grade.advancedColor?.grain ?? 0, range: 0...1, normal: 0) {
            rows.append(ColorAdjustmentRow("grain", AnyView(colorAdvancedSlider(AppString.filmGrain.rawValue, key: \.grain, range: 0...1).id("grain"))))
        }
        return AnyView(ColorAdjustmentRows(rows: rows))
    }

    @inline(never)
    private func colorScopeGraphs() -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 8) {
            if let tags = colorSource?.sourceColorTags, !tags.isEmpty {
                Text(AppString.p1SourceColorTags.localized).font(.system(size: 12, weight: .semibold))
                Text(verbatim: tags.joined(separator: " · ")).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(AppTheme.secondaryText).textSelection(.enabled)
            }
            if let scopes = colorSource?.hdrScopes {
                Text(AppString.p1HDRCodeScope.localized).font(.system(size: 12, weight: .semibold))
                sourceScope(scopes.waveform, circular: false).id("hdrWaveform")
                Text(AppString.p1HDRChromaScope.localized).font(.system(size: 12, weight: .semibold))
                sourceScope(scopes.vectorscope, circular: true).id("hdrVectorscope")
                if let nits=scopes.nitsWaveform,let peak=scopes.peakNits,let average=scopes.averageNits {
                    Text((scopes.mode == .hdrHLG ? AppString.p1HLGNitsScope : AppString.p1PQNitsScope).localized)
                        .font(.system(size:12,weight:.semibold))
                    HStack(spacing:4) {
                        VStack(alignment:.trailing) {
                            ForEach([10000,1000,100,10,0],id:\.self) { value in
                                Text(verbatim:String(value)).font(.caption2).monospacedDigit()
                                if value>0 { Spacer(minLength:0) }
                            }
                        }.frame(height:88)
                        sourceScope(nits,circular:false)
                    }
                    HStack {
                        Text(AppString.p1PeakNits.localized)
                        Text(verbatim:peak.formatted(.number.precision(.fractionLength(1)))).monospacedDigit()
                        Spacer()
                        Text(AppString.p1AverageNits.localized)
                        Text(verbatim:average.formatted(.number.precision(.fractionLength(1)))).monospacedDigit()
                    }.font(.caption)
                }
            } else if colorSource?.isHDR == true {
                Text(AppString.p1HDRScopeUnavailable.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            } else if let histogram = colorSource?.histogram {
                Text(AppString.sourceRgbHistogram.localized).font(.system(size: 12, weight: .semibold))
                colorHistogramGraph(histogram).id("histogram")
                Text(AppString.p1LumaWaveform.localized).font(.system(size: 12, weight: .semibold))
                sourceScope(histogram.lumaWaveform, circular: false).id("lumaWaveform")
                Text(AppString.p1Vectorscope.localized).font(.system(size: 12, weight: .semibold))
                sourceScope(histogram.vectorscope, circular: true).id("vectorscope")
            }
        })
    }

    @inline(never)
    private func colorCurveSection(changed: Bool) -> AnyView {
        AnyView(VStack(spacing: 8) {
            colorCurveContent.id("curve").padding(6).background(changed ? AppTheme.accent.opacity(0.08) : Color.clear)
            Divider()
        })
    }

    @inline(never)
    private func colorHSLSection(changed: Bool) -> AnyView {
        AnyView(VStack(spacing: 8) {
            colorHSLContent.id("hsl").padding(6).background(changed ? AppTheme.accent.opacity(0.08) : Color.clear)
            Divider()
        })
    }

    @inline(never)
    private func colorWheelSection() -> AnyView {
        let shadow = AnyView(colorWheel(AppString.shadow.rawValue, key: \.shadows))
        let middle = AnyView(colorWheel(AppString.midtones.rawValue, key: \.midtones))
        let highlights = AnyView(colorWheel(AppString.highlights_1b7d4d.rawValue, key: \.highlights))
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            Text(AppString.colorWheel.localized).font(.system(size: 13, weight: .bold))
            HStack(alignment: .top, spacing: 10) { shadow; middle; highlights }
        })
    }

    @inline(never)
    private func colorAdvancedEmptyNotice(hasCurves: Bool, hasHSL: Bool, hasWheel: Bool) -> AnyView {
        let grade = colorDraft?.grade
        return AnyView(Group {
            if colorChangedOnly && !hasCurves && !hasHSL && !hasWheel &&
                abs(grade?.advancedColor?.dehaze ?? 0) < 0.000001 && abs(grade?.advancedColor?.grain ?? 0) < 0.000001 {
                Text(AppString.uxNoChangedProperties.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        })
    }

    @inline(never)
    func colorAdvancedSlider(_ title: String, key: WritableKeyPath<AdvancedColorGrade, Double>,
                                     range: ClosedRange<Double>) -> AnyView {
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
            colorActiveControl = "wheel"
            updateColorDraft {
                var settings = $0.advancedColor ?? AdvancedColorGrade()
                settings[keyPath: key] = value
                $0.advancedColor = settings.isNeutral ? nil : settings
            }
        }, finish: { colorActiveControl = nil; scheduleColorPreview(immediate: true) })
    }

    func sourceScope(_ density: [Int], circular: Bool) -> some View {
        Canvas { context, size in
            guard density.count == 4096 else { return }
            let plot = circular ? CGRect(x: (size.width - size.height) / 2, y: 0,
                                         width: size.height, height: size.height) :
                CGRect(origin: .zero, size: size)
            var grid = Path()
            if circular {
                grid.addEllipse(in: plot.insetBy(dx: plot.width * 0.03, dy: plot.height * 0.03))
                for fraction in [0.25, 0.5, 0.75] {
                    let inset = plot.width * (1 - fraction) / 2
                    grid.addEllipse(in: plot.insetBy(dx: inset, dy: inset))
                }
                grid.move(to: CGPoint(x: plot.midX, y: plot.minY))
                grid.addLine(to: CGPoint(x: plot.midX, y: plot.maxY))
            } else {
                for level in 0...4 {
                    let y = plot.height * CGFloat(level) / 4
                    grid.move(to: CGPoint(x: plot.minX, y: y)); grid.addLine(to: CGPoint(x: plot.maxX, y: y))
                }
            }
            grid.move(to: CGPoint(x: plot.minX, y: plot.midY)); grid.addLine(to: CGPoint(x: plot.maxX, y: plot.midY))
            context.stroke(grid, with: .color(AppTheme.secondaryText.opacity(0.4)), lineWidth: 0.5)
            let stepX = plot.width / 64, stepY = plot.height / 64
            let peak = Double(max(1, density.max() ?? 1))
            for index in density.indices where density[index] > 0 {
                let rect = CGRect(x: plot.minX + CGFloat(index % 64) * stepX,
                                  y: plot.maxY - CGFloat(index / 64 + 1) * stepY,
                                  width: max(1, stepX), height: max(1, stepY))
                let alpha = max(0.14, sqrt(Double(density[index]) / peak))
                context.fill(Path(rect), with: .color(AppTheme.accent.opacity(alpha)))
            }
        }.frame(height: circular ? 130 : 88).padding(8)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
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
                Text(AppString.hslPerColorAdjustment.localized).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { updateColorDraft(immediate: true) { $0.hslAdjustments = nil } } label: { EditorResetLabel() }.buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                let colors: [Color] = [.red, .yellow, .green, .cyan, .blue, .pink]
                ForEach(0..<6, id: \.self) { index in
                    Button { hslBand = index } label: {
                        Circle().fill(colors[index]).frame(width: 28, height: 28)
                            .overlay { Circle().strokeBorder(hslBand == index ? .white : .clear, lineWidth: 3) }
                    }.buttonStyle(.plain).accessibilityLabel(FrameLocalization.text([AppString.red_91515f.rawValue,AppString.yellow_abfa58.rawValue,AppString.green_04631d.rawValue,AppString.teal.rawValue,AppString.blue_5751d6.rawValue,AppString.magenta.rawValue][index]))
                }
            }.frame(maxWidth: .infinity)
            colorHSLSlider(AppString.color.rawValue, key: \.hue)
            colorHSLSlider(AppString.saturation.rawValue, key: \.saturation)
            colorHSLSlider(AppString.luminosity.rawValue, key: \.lightness)
        }
    }

    @inline(never)
    func colorHSLSlider(_ title: String, key: WritableKeyPath<HSLBand, Double>) -> AnyView {
        let band = min(5, max(0, hslBand))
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
                Text(AppString.rgbCurves.localized).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { updateColorDraft(immediate: true) { $0.rgbCurves = nil } } label: { EditorResetLabel(title: AppString.resetCurves.rawValue) }.buttonStyle(.plain)
            }
            HStack {
                ForEach([("master", AppString.all.rawValue), ("red", AppString.red_91515f.rawValue), ("green", AppString.green_04631d.rawValue), ("blue", AppString.blue_5751d6.rawValue)], id: \.0) { value, title in
                    textSegment(title, selected: curveChannel == value) { curveChannel = value }
                }
            }
            let color: Color = curveChannel == "red" ? .red : curveChannel == "green" ? .green : curveChannel == "blue" ? .blue : AppTheme.primaryText
            ColorCurveControl(values: colorCurveValues(), color: color, write: { index, value in
                guard (0..<5).contains(index), value.isFinite else { return }
                colorActiveControl = "curve"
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
            }, finish: { colorActiveControl = nil; scheduleColorPreview(immediate: true) })
            Text(AppString.dragCurvePointsUpOrDownToAdjustTheCorrespondingBrightnessRange.localized)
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
        do { try library.copyColorGrade(grade, projectID: project.id); colorCopyNotice = AppString.adjustmentsCopied.rawValue }
        catch { colorError = error.localizedDescription }
    }

    func pasteCurrentColor() {
        do {
            guard let grade = try library.pasteColorGrade(projectID: project.id) else { return }
            if let name = grade.lutFile { colorDraftLUTFiles.insert(name) }
            updateColorDraft(immediate: true) { $0 = grade }
            colorCopyNotice = AppString.copiedAdjustmentsApplied.rawValue
        } catch { colorError = error.localizedDescription }
    }

    var colorPersonalResetMenu: some View {
        HStack {
            Spacer(minLength: 0)
            Menu {
                Button(AppString.resetBaseFilterOnly.localized) { updateColorDraft(immediate: true) { $0.resetFilter() } }
                Button(AppString.resetAdjustmentsOnly.localized) { updateColorDraft(immediate: true) { $0.resetAdjustments() } }
                Button(AppString.resetAll.localized, role: .destructive) { updateColorDraft(immediate: true) { $0 = ClipColorGrade() } }
            } label: { EditorResetLabel() }
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    var colorPersonalContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(AppString.copy_37b3d3.localized, systemImage: "doc.on.doc") { copyCurrentColor() }.buttonStyle(.bordered)
                Button(AppString.paste.localized, systemImage: "doc.on.clipboard") { pasteCurrentColor() }
                    .buttonStyle(.bordered).disabled(library.copiedColorGrade == nil)
                Spacer(minLength: 0)

            }.font(.system(size: 12, weight: .medium))
            if let notice = colorCopyNotice { Text(FrameLocalization.text(notice)).font(.system(size: 11)).foregroundStyle(AppTheme.accent) }
            Divider()
            HStack {
                Text("LUT · .cube").font(.system(size: 13, weight: .bold))
                Spacer()
                Button(AppString.importText.localized, systemImage: "square.and.arrow.down") { showLUTImporter = true }
                    .font(.system(size: 12, weight: .medium)).buttonStyle(.bordered)
            }
            if colorDraft?.grade.lutFile != nil {
                Label(AppString.applyingLut.localized, systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(AppTheme.accent)
                colorSlider(AppString.lutIntensity.rawValue, key: \.lutIntensity, normal: 1, range: 0...1, percent: true)
                Button(AppString.removeLut.localized, role: .destructive) { updateColorDraft(immediate: true) { $0.lutFile = nil; $0.lutIntensity = nil } }
                    .font(.system(size: 12))
            } else {
                Text(AppString.importAnExternal3dLutAndApplyItWithFilters.localized).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            Divider()
            HStack {
                Text(AppString.myFilters.localized).font(.system(size: 13, weight: .bold))
                Spacer()
                Button(AppString.saveCurrentFilter.localized, systemImage: "plus") { colorPresetName = ""; colorSavePrompt = true }
                    .font(.system(size: 12, weight: .semibold)).buttonStyle(.borderedProminent).tint(AppTheme.accent)
            }
            if colorSavedPresets.isEmpty {
                Text(AppString.saveYourFavoriteColorsAndAdjustmentsToUseInOtherProjects.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).padding(.vertical, 8)
            }
            ForEach(colorSavedPresets) { preset in
                HStack(spacing: 10) {
                    ColorFilterThumbnail(key: "custom:" + preset.id.uuidString, grade: preset.grade,
                                         lutURL: library.colorPresetLUTURL(preset), source: colorSource)
                        .frame(width: 98, height: 55).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: preset.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(verbatim: preset.hasLUT ? AppString.adjustmentsLut.localized : AppString.customAdjustments.localized).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Button(AppString.apply.localized) { applyColorPreset(preset) }.font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered)
                    Menu {
                        Button(AppString.rename.localized, systemImage: "pencil") {
                            colorRenamingPreset = preset; colorPresetName = preset.name; colorRenamePrompt = true
                        }
                        Button(role: .destructive) {
                            do { try library.deleteColorPreset(preset); colorSavedPresets.removeAll { $0.id == preset.id } }
                            catch { colorError = error.localizedDescription }
                        } label: { Label(AppString.delete.localized, systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 14)).frame(width: 32, height: 34) }
                        .accessibilityLabel(AppString.manageMyFilters.localized)
                }.padding(7).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10)).id(preset.id.uuidString)
            }
        }.scrollTargetLayout()
    }

    // MARK: - 캔버스 스튜디오
}
