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
    var fxCategories: [String] { timedColorCatalog ? [AppString.all.rawValue, AppString.recentlyUsed.rawValue] : VideoEffectCatalog.categories }

    var visibleEffectKinds: [String] {
        VideoEffectCatalog.entries(in: browseMemory.effect.searchVisible ? AppString.all.rawValue : browseMemory.effect.category,
                                   search: browseMemory.effect.searchVisible ? browseMemory.effect.query : "", recent: recentIDs(.effect)).filter { VideoEffectCatalog.browsable($0, timedColor: timedColorCatalog) }.map(\.id)
    }

    func fxIcon(_ kind: String) -> String {
        guard let icon = VideoEffectCatalog.byID[kind]?.icon, UIImage(systemName: icon) != nil else { return "sparkles" }
        return icon
    }

    func fxTint(_ kind: String) -> Color {
        switch VideoEffectCatalog.byID[kind]?.category {
        case .motion: return Color(red: 0.37, green: 0.64, blue: 1)
        case .film: return Color(red: 0.96, green: 0.63, blue: 0.40)
        case .light: return Color(red: 0.98, green: 0.77, blue: 0.39)
        case .color: return Color(red: 0.94, green: 0.54, blue: 0.72)
        case .distortion: return Color(red: 0.69, green: 0.53, blue: 0.98)
        case .blur: return Color(red: 0.48, green: 0.81, blue: 0.86)
        case .digital: return Color(red: 0.38, green: 0.89, blue: 0.68)
        case .art: return Color(red: 0.98, green: 0.54, blue: 0.45)
        case .mirror: return Color(red: 0.51, green: 0.69, blue: 0.99)
        case .frame: return Color(red: 0.76, green: 0.83, blue: 0.52)
        case nil: return AppTheme.accent
        }
    }

    func resetEffectSearch() {
        effectSearchFocused = false
        browseMemory.effect.searchVisible = false
        browseMemory.effect.query = ""
    }

    func beginTimedColorMode() {
        beginEffectMode()
        guard effectDraft != nil else { return }
        timedColorCatalog = true
        browseMemory.effect.category = AppString.all.rawValue
        resetEffectSearch()
        effectAppliedTab = false
    }

    func beginEffectMode() {
        guard !overlayDraftMode, !canvasMode, !audioMode, !audioBusy, !importing, effectDraft == nil, colorDraft == nil else { return }
        let atPlayhead = editorProject.mainClipIndex.clip(at: playhead)
        guard let clip = (selectedTrack == nil ? selectedClip : atPlayhead) ?? atPlayhead ?? selectedClip ?? project.clips.last,
              clip.duration > 0 else { return }
        pausePlayback()
        effectReturnPosition = (playhead, timelineViewportOffset)
        selectMainTimelineClip(clip)
        activeTool = .effects
        let group: UUID? = clip.compoundGroupID.flatMap { compoundInternalGroup == $0 ? nil : $0 }
        let members = group.map { project.compoundMembers(for: $0) } ?? []
        let original = members.first ?? clip
        if group != nil { selectedClipID = original.id }
        let draft = VideoEffectDraft(clip: original, compoundGroup: group,
            compoundDuration: group == nil ? nil : members.reduce(0) { $0 + $1.duration })
        timedColorCatalog = false
        effectDraft = draft
        effectSelectedID = browseMemory.appliedEffectSelection[clip.id].flatMap { id in draft.effect(id) == nil ? nil : id } ?? draft.effects.first?.id
        effectSearchFocused = false
        effectAppliedTab = !draft.effects.isEmpty && (browseMemory.effectAppliedTabs[clip.id] ?? false)
        effectBrowseID = nil
        let start = clipStart(original)
        if playhead < start || playhead >= start + draft.duration {
            playhead = start + min(0.1, draft.duration / 2)
        }
        moveEffectPreviewIntoRange()
        seek(to: playhead)
    }

    func finishEffectMode(keep: Bool) {
        guard let draft = effectDraft else { return }
        effectRefreshTask?.cancel()
        effectRefreshTask = nil
        pausePlayback()
        if keep, draft.hasChanges {
            guard let index = project.clips.firstIndex(where: { $0.id == draft.original.id }),
                  project.clips[index] == draft.original else {
                effectEditError = AppString.sourceClipsChangedDuringEditingCancelAndReopen.rawValue
                return
            }
            let updated = draft.applying(to: project.clips)
            if updated != project.clips {
                let feedback = EditorOperationFeedback.effectChange(before: project.clips, after: updated)
                var next = project; next.clips = updated
                guard commitEditorChange(next) else { return }
                for effect in draft.effects where !draft.original.allEffects.contains(effect) {
                    rememberRecent(effect.kind, scope: .effect)
                }
                if let feedback { showEditorSnackbar(feedback.localizedAppliedMessage(), icon: "checkmark.circle.fill") }
            }
        }
        browseMemory.effectAppliedTabs[draft.original.id] = effectAppliedTab
        if let id = effectSelectedID, (keep ? draft.effect(id) != nil : draft.original.allEffects.contains(where: { $0.id == id })) {
            browseMemory.appliedEffectSelection[draft.original.id] = id
        }
        effectSearchFocused = false
        effectDraft = nil
        effectSelectedID = nil
        effectBrowseID = nil
        if let position = effectReturnPosition {
            playhead = min(project.duration, max(0, position.time))
            timelineViewportOffset = position.offset
        }
        effectReturnPosition = nil
        returnFromMainClipGlobalTool()
        refreshPreview()
    }

    // 슬라이더는 초안만 변경하고, 빠른 연속 입력을 한 번의 미리보기 재구성으로 묶습니다.
    func scheduleEffectPreview(immediate: Bool = false) {
        effectRefreshTask?.cancel()
        effectRefreshTask = nil
        guard effectDraft != nil else { return }
        pausePlayback()
        if immediate {
            refreshPreview()
            return
        }
        effectRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, effectDraft != nil else { return }
            effectRefreshTask = nil
            refreshPreview()
        }
    }

    func moveEffectPreviewIntoRange() {
        guard let draft = effectDraft, let id = effectSelectedID, let effect = draft.effect(id),
              effect.end > effect.start else { return }
        let clipOffset = clipStart(draft.original)
        let local = playhead - clipOffset
        if local < effect.start || local >= effect.end {
            playhead = clipOffset + effect.start + min(0.12, (effect.end - effect.start) / 2)
            timelineViewportOffset = 0
        }
    }

    func chooseEffect(_ kind: String) {
        guard var draft = effectDraft else { return }
        effectSearchFocused = false
        let previousSelection = effectSelectedID
        if let replacing = effectBrowseID, draft.effect(replacing) != nil {
            effectSelectedID = draft.choose(kind, replacing: replacing)
            effectBrowseID = nil
            effectAppliedTab = true
        } else {
            effectBrowseID = nil
            let added = draft.toggleCatalogEffect(kind)
            effectSelectedID = added ?? previousSelection.flatMap { draft.effect($0)?.id } ?? draft.effects.last?.id
        }
        effectDraft = draft
        UISelectionFeedbackGenerator().selectionChanged()
        moveEffectPreviewIntoRange()
        scheduleEffectPreview(immediate: true)
    }

    func showAppliedEffects() {
        effectSearchFocused = false
        if let draft = effectDraft {
            effectSelectedID = effectBrowseID.flatMap { draft.effect($0)?.id }
                ?? effectSelectedID.flatMap { draft.effect($0)?.id } ?? draft.effects.first?.id
        }
        effectBrowseID = nil
        effectAppliedTab = true
    }

    func returnToEffectBrowser() {
        // 일반 탐색 진입은 기존 효과 교체 모드를 해제합니다.
        effectSelectedID = EditorBrowseMemory.validEffectSelection(selected: effectSelectedID, browsing: effectBrowseID,
                                                                 available: effectDraft?.effects.map(\.id) ?? [])
        effectBrowseID = nil
        effectSearchFocused = false
        effectAppliedTab = false
    }

    func beginAdditionalEffect() {
        guard effectDraft != nil else { return }
        pausePlayback()
        returnToEffectBrowser()
    }

    func selectAppliedEffect(_ id: UUID) {
        guard effectDraft?.effect(id) != nil else { return }
        effectSelectedID = id
        effectBrowseID = nil
        moveEffectPreviewIntoRange()
        // 변경 없이 다른 효과를 선택할 때는 현재 초안 미리보기를 그대로 사용합니다.
        seek(to: playhead)
    }

    func removeEffect(_ id: UUID) {
        guard var draft = effectDraft else { return }
        draft.remove(id)
        effectDraft = draft
        if effectBrowseID == id { effectBrowseID = nil }
        if effectSelectedID == id { effectSelectedID = draft.effects.last?.id }
        scheduleEffectPreview(immediate: true)
    }

    func clearEffects() {
        guard var draft = effectDraft else { return }
        draft.removeAll()
        effectDraft = draft
        effectSelectedID = nil; effectBrowseID = nil
        scheduleEffectPreview(immediate: true)
    }

    func effectPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let stored = landscape ? fxLandscapePanelFraction : fxPortraitPanelFraction
        return StickerPanelLayout.fraction(stored.isFinite ? stored : 0.65, available: available,
                                           landscape: landscape, translation: translation)
    }

    func setEffectPanelFraction(_ fraction: CGFloat, landscape: Bool) {
        if landscape { fxLandscapePanelFraction = Double(fraction) }
        else { fxPortraitPanelFraction = Double(fraction) }
    }



    var effectVideoPreview: some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
            effectPreviewTransport
        }
    }

    var effectPreviewTransport: some View {
        VStack(spacing: 1) {
            if let range = detailPlaybackRange {
                standardSelectionTimeStrip(range: range, keys: overlayAnimationPreviewKeys)
            } else {
                Slider(value: Binding(get: { min(project.duration, max(0, playhead)) },
                                      set: { seek(to: $0) }), in: 0...max(0.001, project.duration))
                    .tint(AppTheme.accent).frame(height: 18).accessibilityLabel(AppString.previewPlayhead.localized)
                    .padding(.horizontal, 10)
            }
            playbackControls(showKeyframe: false, extraDisabled: canvasMode && canvasSettleTask != nil, compact: true)
        }.background(AppTheme.surface)
    }

    @ViewBuilder
    func effectEditorLayout(size: CGSize) -> some View {
        let landscape = catalogLandscape(size: size)
        let page: String? = colorDraft != nil ? (colorTab == .filters ? "color" : nil) : (effectAppliedTab ? nil : "effect")
        EditorResizableSplit(size: size, storedFraction: catalogSplitFraction(page, landscape: landscape),
            defaultFraction: catalogDefaultFraction(page, landscape: landscape), label: colorDraft != nil ? AppString.filterPanelSize.rawValue : AppString.effectEditorPanelSize.rawValue,
            save: { saveCatalogSplit($0, page: page, landscape: landscape) },
            preview: AnyView(effectVideoPreview), panel: AnyView(visualEditorPanel), landscapeOverride: landscape, catalogPriority: page != nil)
    }

    var visualEditorPanel: AnyView { makeVisualEditorPanel() }

    @inline(never)
    private func makeVisualEditorPanel() -> AnyView {
        if colorDraft != nil { return colorPanel }
        return isolatedEffectPanel()
    }

    @inline(never)
    private func isolatedEffectPanel() -> AnyView { AnyView(effectPanel) }

    var effectModeHeader: some View {
        EditorWorkspaceHeader(title: (timedColorCatalog ? AppString.timedColorFilters : AppString.videoEffects).rawValue, subtitle: effectDraft.map { AppString.selectedVideoValue.format( String(describing: $0.duration.timeLabel)) }) {
            EditorHeaderActionButton(.cancel, label: AppString.cancelEffectEditing.rawValue) { finishEffectMode(keep: false) }
        } trailing: {
            EditorHeaderActionButton(.confirm, label: AppString.videoEffectsApplied.rawValue) { finishEffectMode(keep: true) }
        }
    }

    // Play the actual draft from the beginning of the selected clip, without saving it.
    func previewVideoEffects() {
        if wantsPlayback { togglePlayback(); return }
        guard let draft = effectDraft, !draft.effects.isEmpty, effectRefreshTask == nil,
              !previewLoading, previewError == nil, player.currentItem != nil else { return }
        effectSearchFocused = false
        playhead = clipStart(draft.original)
        timelineViewportOffset = 0
        togglePlayback()
    }

    var effectWorkspaceActions: some View {
        HStack(spacing: 8) {
            Button { previewVideoEffects() } label: {
                Label((wantsPlayback ? AppString.pause_4f51c0 : AppString.preview).localized,
                      systemImage: wantsPlayback ? "pause.fill" : "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(AppTheme.accent)
            }.buttonStyle(.plain)
                .disabled(!wantsPlayback && (effectDraft?.effects.isEmpty != false || effectRefreshTask != nil
                    || previewLoading || previewError != nil || player.currentItem == nil))
                .accessibilityIdentifier("editor.effects.preview")
            if effectAppliedTab {
                Divider().frame(height: 24)
                Button { beginAdditionalEffect() } label: {
                    Label(AppString.findEffects.localized, systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(AppTheme.accent)
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("editor.effects.add")
            }
        }.padding(.horizontal, 12)
    }

    var effectPanel: AnyView { makeEffectCatalogPanel() }

    @inline(never)
    private func makeEffectCatalogPanel() -> AnyView {
        let header = AnyView(effectModeHeader)
        let tabs = effectCatalogTabs()
        let content = effectAppliedTab ? effectAppliedPanel() : effectCatalogGrid()
        return AnyView(VStack(spacing: 0) {
            header
            if effectAppliedTab { tabs }
            content
            effectCatalogFooter
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.background)
            .alert(AppString.videoEffects.localized, isPresented: Binding(get: { effectEditError != nil }, set: { if !$0 { effectEditError = nil } })) {
                Button(AppString.ok.localized, role: .cancel) {}
            } message: { Text(FrameLocalization.text(effectEditError ?? "")) })
    }

    @inline(never)
    private func effectCatalogTabs() -> AnyView {
        AnyView(HStack(spacing: 6) {
            fxTabButton(AppString.findEffects.rawValue, icon: "sparkles", active: !effectAppliedTab) {
                if effectAppliedTab { returnToEffectBrowser() }
            }.tutorialHighlight(tutorialTip == .effects)
            fxTabButton(AppString.appliedEffectsValue.format("(\(effectDraft?.effects.count ?? 0))"), icon: "square.stack", active: effectAppliedTab) {
                showAppliedEffects()
            }
        }.padding(.horizontal, EditorCatalogMetrics.inset).padding(.vertical, 3))
    }

    @inline(never)
    private func effectAppliedPanel() -> AnyView {
        AnyView(ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { effectAppliedContent }
                    .padding(.horizontal, 12).padding(.bottom, 16)
            }.task(id: effectSelectedID) {
                guard let id = effectSelectedID else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(id, anchor: .top)
            }
        })
    }

    @inline(never)
    private func effectCatalogGrid() -> AnyView {
        let kinds = visibleEffectKinds
        return AnyView(VStack(spacing: 0) {
            effectCategoryBar
            GeometryReader { viewport in
                let width = max(1, viewport.size.width - 2 * EditorCatalogMetrics.inset)
                ScrollView {
                    LazyVStack(spacing: EditorCatalogMetrics.gap) {
                        ForEach(kinds, id: \.self) { kind in
                            if let entry = VideoEffectCatalog.byID[kind] {
                                effectRow(entry, viewportHeight: viewport.size.height, rowWidth: width).id(kind)
                                    .tutorialHighlight(tutorialTip == .effects && kind == kinds.first, priority: 10)
                            }
                        }
                    }.scrollTargetLayout().padding(.horizontal, EditorCatalogMetrics.inset).padding(.vertical, 4)
                    if kinds.isEmpty {
                        EditorCatalogEmptyState(clear: { resetEffectSearch() }, canClear: !browseMemory.effect.query.isEmpty)
                    }
                }.tutorialTargetViewport()
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "effect.list", category: browseMemory.effect.searchVisible ? "search" : browseMemory.effect.category, search: browseMemory.effect.searchVisible ? browseMemory.effect.query : ""), validIDs: kinds)
                    .coordinateSpace(name: EffectSampleThumbnail.viewport)
                    .scrollDismissesKeyboard(.interactively).clipped()
            }
        })
    }

    private var effectCatalogFooter: some View {
        HStack(spacing: 5) {
            Menu {
                Button { previewVideoEffects() } label: {
                    Label((wantsPlayback ? AppString.pause_4f51c0 : AppString.preview).localized, systemImage: wantsPlayback ? "pause.fill" : "play.fill")
                }.disabled(!wantsPlayback && (effectDraft?.effects.isEmpty != false || effectRefreshTask != nil || previewLoading || previewError != nil || player.currentItem == nil))
                    .accessibilityIdentifier("editor.effects.preview")
                Button { fxSampleAutoplay.toggle() } label: {
                    Label(AppString.autoplay.localized, systemImage: fxSampleAutoplay ? "checkmark" : "play.circle")
                }
                if effectDraft?.compoundGroup == nil && compoundInternalGroup == nil {
                    Button { setEffectScope(all: false) } label: {
                        Label(AppString.currentClip.localized, systemImage: effectDraft?.allClips == true ? "film" : "checkmark")
                    }
                    Button { setEffectScope(all: true) } label: {
                        Label(AppString.applyToAll.localized, systemImage: effectDraft?.allClips == true ? "checkmark" : "square.stack")
                    }.disabled(project.clips.count <= 1)
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 20))
                    .foregroundStyle(AppTheme.accent).frame(width: 44, height: 44)
            }.accessibilityLabel(AppString.effectSettings.localized)
            if let replacing = effectBrowseID, let entry = effectDraft?.effect(replacing), !effectAppliedTab {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppString.changeType.localized).font(.caption.weight(.semibold))
                    Text(verbatim: effectTitle(entry.kind)).font(.caption2).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(AppString.cancel.localized) { showAppliedEffects() }
                    .font(.caption.weight(.semibold)).frame(minHeight: 44)
            } else if !effectAppliedTab {
                Button { showAppliedEffects() } label: {
                    Label(AppString.appliedEffectsValue.format("(\(effectDraft?.effects.count ?? 0))"), systemImage: "square.stack")
                        .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(minHeight: 44)
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            Spacer(minLength: 0)
            if effectAppliedTab {
                Button { beginAdditionalEffect() } label: {
                    Label(AppString.findEffects.localized, systemImage: "sparkles")
                        .font(.caption.weight(.semibold)).lineLimit(1).padding(.horizontal, 8).frame(minHeight: 44)
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                    .accessibilityIdentifier("editor.effects.add")
            }
        }.padding(.horizontal, EditorCatalogMetrics.inset)
            .background(AppTheme.surface)
    }

    private func setEffectScope(all: Bool) {
        guard var draft = effectDraft, draft.compoundGroup == nil, compoundInternalGroup == nil, draft.allClips != all else { return }
        draft.allClips = all; effectDraft = draft
        scheduleEffectPreview(immediate: true)
    }

    func fxTabButton(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        EditorControlTab(title: title, icon: icon, selected: active, action: action)
    }

    var effectCategoryBar: some View {
        EditorCatalogBar(searching: browseMemory.effect.searchVisible,
            categories: AnyView(ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(fxCategories, id: \.self) { category in
                        EditorCatalogCategory(title: FrameLocalization.text(category), selected: browseMemory.effect.category == category) {
                            browseMemory.effect.category = category; browseMemory.effect.query = ""
                        }.id(category)
                    }
                }.scrollTargetLayout()
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "effect.categories"), anchor: .leading)),
            searchField: AnyView(HStack(spacing: 6) {
                TextField(AppString.searchValueEffects.format(String(VideoEffectCatalog.entries.count)), text: $browseMemory.effect.query)
                    .font(.subheadline).focused($effectSearchFocused).submitLabel(.search)
                    .onSubmit { effectSearchFocused = false }
                if !browseMemory.effect.query.isEmpty {
                    Button { browseMemory.effect.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(AppString.clearSearch_13121d.localized)
                }
            }.padding(.leading, 10).frame(minHeight: 44)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))),
            searchAction: {
                if browseMemory.effect.searchVisible { resetEffectSearch() }
                else { browseMemory.effect.searchVisible = true; effectSearchFocused = true }
            }, searchTitle: AppString.searchEffects.rawValue, expanded: catalogExpanded("effect"),
            expandAction: { toggleCatalogExpansion("effect") }, runtimeAppearance: catalogRuntimeAppearance)
    }

    func effectRow(_ entry: VideoEffectCatalog.Entry, viewportHeight: CGFloat, rowWidth: CGFloat) -> some View {
        let selected = effectDraft?.effects.contains(where: { $0.kind == entry.id }) == true
        let focused = effectSelectedID.flatMap { effectDraft?.effect($0)?.kind } == entry.id
        let replacing = effectBrowseID != nil
        let previewWidth = min(240, max(1, rowWidth * 0.44))
        return Button { chooseEffect(entry.id) } label: {
            HStack(spacing: 10) {
                EffectSampleThumbnail(entry: entry, viewportHeight: viewportHeight,
                    autoplay: fxSampleAutoplay && selected && focused,
                    renderAllowed: !wantsPlayback && !previewLoading && previewStillTask == nil && scenePhase == .active && !showFullPreview,
                    tint: fxTint(entry.id), catalogTile: true)
                    .frame(width: previewWidth)
                VStack(alignment: .leading, spacing: 4) {
                    Text(FrameLocalization.text(entry.title))
                        .font(.system(size: EditorPlatformUI.label(13), weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                        .lineLimit(2)
                    Text(FrameLocalization.text(entry.detail))
                        .font(.caption2).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: replacing ? "arrow.triangle.2.circlepath" : (selected ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                    .accessibilityHidden(true)
            }.padding(6).frame(maxWidth: .infinity, minHeight: 44)
                .modifier(EditorCatalogCardChrome(selected: selected))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(Text(FrameLocalization.text(entry.title)))
            .accessibilityHint(replacing ? AppString.changeType.localized : (selected ? AppString.removeValueEffect.format(FrameLocalization.text(entry.title)) : AppString.tapToApplyToTheEditedVideo.localized))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .editorPointerHelp(entry.title, description: nil)
    }

    @ViewBuilder
    var effectAppliedContent: some View {
        if let draft = effectDraft {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppString.appliedEffects.localized).font(.system(size: 13, weight: .bold))
                    Text(AppString.compositedInOrderFromTopToBottom.localized).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()

            }
            if draft.effects.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "sparkles").font(.system(size: 28)).foregroundStyle(AppTheme.accent)
                    Text(AppString.noEffectsAppliedYet.localized).font(.system(size: EditorPlatformUI.label(13), weight: .semibold))
                    Text(AppString.findEffectsToEnhanceYourVideo.localized).font(.system(size: EditorPlatformUI.label(11))).foregroundStyle(AppTheme.secondaryText)
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
            }
            ForEach(draft.effects) { entry in
                if let effect = draft.effect(entry.id) {
                    VStack(spacing: 8) {
                        effectAppliedRow(effect)
                        if effectSelectedID == effect.id { effectSettings(effect, duration: draft.duration) }
                    }.id(effect.id)
                }
            }
            if draft.compoundGroup == nil { fxFadeInToggle }
            if !draft.effects.isEmpty {
                Button(role: .destructive) { clearEffects() } label: {
                    Label(AppString.removeAllEffects.localized, systemImage: "trash").font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(.bordered)
            }
        }
    }

    func effectAppliedRow(_ effect: ClipEffect) -> some View {
        let selected = effectSelectedID == effect.id
        return HStack(spacing: 8) {
            Button { selectAppliedEffect(effect.id) } label: {
                HStack(spacing: 9) {
                    Image(systemName: fxIcon(effect.kind)).foregroundStyle(fxTint(effect.kind))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .background(fxTint(effect.kind).opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: effectTitle(effect.kind)).font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.primaryText)
                        Text("\(effect.start.timeLabel) ~ \(effect.end.timeLabel) · \(Int((effect.intensity * 100).rounded()))%")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: selected ? "chevron.up" : "chevron.down").font(.system(size: EditorPlatformUI.label(11))).foregroundStyle(AppTheme.secondaryText)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            Button(role: .destructive) { removeEffect(effect.id) } label: {
                Image(systemName: "trash").font(.system(size: 13, weight: .medium))
                    .frame(width: 40, height: 40)
            }.buttonStyle(.plain).foregroundStyle(.red).accessibilityLabel(AppString.removeValueEffect.format( String(describing: effectTitle(effect.kind))))
        }.padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5) }
    }

    func effectSettings(_ effect: ClipEffect, duration: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(AppString.effectSettings.localized).font(.system(size: 12, weight: .bold))
                Spacer()
                Button(AppString.changeType.localized, systemImage: "arrow.triangle.2.circlepath") {
                    effectBrowseID = effect.id
                    effectSelectedID = effect.id
                    effectSearchFocused = false
                    effectAppliedTab = false
                }.font(.system(size: 11, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            if let entry = VideoEffectCatalog.byID[effect.kind] {
                Text(FrameLocalization.text(entry.detail)).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            fxSlider(AppString.intensity.rawValue, id: effect.id, parameter: .intensity, value: effect.intensity, range: 0...1)
            if effect.kind == "camcorder_vhs" {
                camcorderSettings(effect)
            }
            if effectDraft?.compoundGroup == nil {
            Divider()
            HStack {
                Text(AppString.applyRange.localized).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(AppString.entireVideo.localized) {
                    guard var draft = effectDraft else { return }
                    draft.fullRange(effect.id)
                    effectDraft = draft
                    moveEffectPreviewIntoRange()
                    scheduleEffectPreview(immediate: true)
                }.font(.system(size: 11, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                let start = CGFloat(effect.start / max(0.001, duration))
                let length = CGFloat(max(0, effect.end - effect.start) / max(0.001, duration))
                ZStack(alignment: .leading) {
                    Capsule().fill(AppTheme.secondaryText.opacity(0.2))
                    Capsule().fill(AppTheme.accent.opacity(0.8)).frame(width: width * length)
                        .offset(x: width * start)
                }
            }.frame(height: 8).accessibilityHidden(true)
            fxSlider(AppString.start.rawValue, id: effect.id, parameter: .start, value: effect.start, range: 0...max(0.001, duration))
            fxSlider(AppString.end.rawValue, id: effect.id, parameter: .end, value: effect.end, range: 0...max(0.001, duration))
            Text(AppString.timeIsRelativeToTheSelectedVideoClipsStart.localized)
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
            }
        }.padding(12).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 11))
    }

    private func camcorderBinding<Value>(_ id: UUID, _ keyPath: WritableKeyPath<CamcorderVHSSettings, Value>,
                                         fallback: CamcorderVHSSettings) -> Binding<Value> {
        Binding(get: {
            (effectDraft?.effect(id)?.camcorder ?? fallback)[keyPath: keyPath]
        }, set: { value in
            guard var draft = effectDraft, let effect = draft.effect(id), effect.kind == "camcorder_vhs" else { return }
            var settings = effect.camcorder ?? fallback
            settings[keyPath: keyPath] = value
            draft.setCamcorder(settings, id: id)
            effectDraft = draft
            moveEffectPreviewIntoRange()
            scheduleEffectPreview()
        })
    }

    @ViewBuilder private func camcorderSettings(_ effect: ClipEffect) -> some View {
        let options = effect.camcorder ?? .sample
        Divider()
        Toggle(AppString.recordingRec.localized, isOn: camcorderBinding(effect.id, \.showREC, fallback: options))
        Toggle(AppString.viewfinder.localized, isOn: camcorderBinding(effect.id, \.showFrame, fallback: options))
        Toggle(AppString.camcorderShowDate.localized, isOn: camcorderBinding(effect.id, \.showDate, fallback: options))
        Toggle(AppString.camcorderShowTime.localized, isOn: camcorderBinding(effect.id, \.showTime, fallback: options))
        if options.showDate || options.showTime {
            DatePicker(AppString.camcorderTimestamp.localized,
                       selection: camcorderBinding(effect.id, \.timestamp, fallback: options),
                       displayedComponents: options.showDate && options.showTime ? [.date, .hourAndMinute] : options.showDate ? [.date] : [.hourAndMinute])
                .environment(\.timeZone, options.timeZone)
        }
        EditorLayerValueSlider(title: AppString.camcorderNoise.rawValue, value: options.noiseAmount,
            range: 0...1, step: nil, format: "%.0f%%", multiplier: 100, resetValue: 0.65,
            onEditingChanged: { if !$0 { scheduleEffectPreview(immediate: true) } },
            onCommit: { camcorderBinding(effect.id, \.noise, fallback: options).wrappedValue = $0 }) {
                camcorderBinding(effect.id, \.noise, fallback: options).wrappedValue = $0
            }
    }

    func fxSlider(_ label: String, id: UUID, parameter: VideoEffectDraft.Parameter,
                          value: Double, range: ClosedRange<Double>) -> some View {
        let isIntensity = parameter == .intensity
        let apply: (Double, Bool) -> Void = { next, immediate in
            guard var draft = effectDraft else { return }
            draft.set(parameter, value: next, id: id)
            effectDraft = draft
            moveEffectPreviewIntoRange()
            scheduleEffectPreview(immediate: immediate)
        }
        return EditorLayerValueSlider(title: label, value: value, range: range, step: nil,
            format: isIntensity ? "%.0f%%" : AppString.valueS_ea3f2f.rawValue, multiplier: isIntensity ? 100 : 1,
            resetValue: isIntensity ? 1 : parameter == .start ? range.lowerBound : range.upperBound,
            onEditingChanged: { if !$0 { scheduleEffectPreview(immediate: true) } },
            onCommit: { apply($0, true) }) { apply($0, false) }
    }

    var fxFadeInToggle: some View {
        Toggle(isOn: Binding(get: { effectDraft?.fadeIn == true }, set: { enabled in
            guard var draft = effectDraft else { return }
            draft.fadeIn = enabled
            effectDraft = draft
            scheduleEffectPreview(immediate: true)
        })) {
            VStack(alignment: .leading, spacing: 3) {
                Text(AppString.clipFadeIn.localized).font(.system(size: 12, weight: .semibold))
                Text(AppString.theOriginalAudioLinkedToTheVideoFadesIn.localized).font(.system(size: 10))
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }.tint(AppTheme.accent).padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
    }

    func effectTitle(_ id: String) -> String {
        VideoEffectCatalog.byID[id].map { FrameLocalization.text($0.title) } ?? id
    }
}
