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
    var fxCategories: [String] { VideoEffectCatalog.categories }

    var visibleEffectKinds: [String] {
        VideoEffectCatalog.entries(in: browseMemory.effect.searchVisible ? AppString.all.rawValue : browseMemory.effect.category,
                                   search: browseMemory.effect.searchVisible ? browseMemory.effect.query : "", recent: recentIDs(.effect)).map(\.id)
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
        effectDraft = draft
        effectSelectedID = browseMemory.appliedEffectSelection[clip.id].flatMap { id in draft.effect(id) == nil ? nil : id } ?? draft.effects.first?.id
        effectSearchFocused = false
        effectAppliedTab = !draft.effects.isEmpty && (browseMemory.effectAppliedTabs[clip.id] ?? true)
        effectBrowseID = effectAppliedTab ? nil : effectSelectedID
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
        if let browsing = effectBrowseID, draft.effect(browsing)?.kind == kind {
            moveEffectPreviewIntoRange()
            seek(to: playhead)
            return
        }
        let id = draft.choose(kind, replacing: effectBrowseID)
        effectDraft = draft
        effectBrowseID = id
        effectSelectedID = id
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
        effectAppliedTab = true
    }

    func returnToEffectBrowser() {
        // 조절 중이던 효과를 그대로 선택합니다. 새 효과 추가는 + 버튼만 담당합니다.
        effectBrowseID = EditorBrowseMemory.validEffectSelection(selected: effectSelectedID, browsing: effectBrowseID,
                                                                 available: effectDraft?.effects.map(\.id) ?? [])
        effectSelectedID = effectBrowseID
        effectSearchFocused = false
        effectAppliedTab = false
    }

    func beginAdditionalEffect() {
        guard let draft = effectDraft, draft.compoundGroup == nil || draft.effects.isEmpty else { return }
        pausePlayback()
        effectSearchFocused = false
        effectBrowseID = nil
        effectSelectedID = nil
        effectAppliedTab = false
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
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        EditorResizableSplit(size: size, storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: colorDraft != nil ? AppString.filterPanelSize.rawValue : AppString.effectEditorPanelSize.rawValue,
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: AnyView(effectVideoPreview), panel: AnyView(visualEditorPanel))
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
        EditorWorkspaceHeader(title: AppString.videoEffects.rawValue, subtitle: effectDraft.map { AppString.selectedVideoValue.format( String(describing: $0.duration.timeLabel)) }) {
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
            if let draft = effectDraft, draft.compoundGroup == nil || draft.effects.isEmpty {
                Divider().frame(height: 24)
                Button { beginAdditionalEffect() } label: {
                    Label(AppString.addEffect.localized, systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(AppTheme.accent)
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("editor.effects.add")
            }
        }.padding(.horizontal, 12)
    }

    var effectPanel: some View {
        VStack(spacing: 0) {
            effectModeHeader
            Divider()
            effectWorkspaceActions
            Divider()
            HStack(spacing: 8) {
                Text(verbatim: effectDraft?.compoundGroup != nil ? AppString.p1Compound.localized : (effectDraft?.allClips == true ? AppString.allClips.localized : AppString.currentClip.localized))
                    .font(.system(size: EditorPlatformUI.label(11))).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                if effectDraft?.compoundGroup == nil && compoundInternalGroup == nil {
                AllClipsScopeButton(isOn: effectDraft?.allClips == true) {
                    guard var draft = effectDraft else { return }
                    draft.allClips.toggle(); effectDraft = draft
                    scheduleEffectPreview(immediate: true)
                }.disabled(project.clips.count <= 1)
                }
            }.editorApplyScopeRow()
            Divider()
            HStack(spacing: 6) {
                fxTabButton(AppString.findEffects.rawValue, icon: "sparkles", active: !effectAppliedTab) {
                    if effectAppliedTab { returnToEffectBrowser() }
                }
                .tutorialHighlight(tutorialTip == .effects)
                fxTabButton(AppString.appliedEffectsValue.format( String(describing: effectDraft?.effects.count ?? 0)), icon: "square.stack", active: effectAppliedTab) {
                    showAppliedEffects()
                }
            }.padding(.horizontal, 12).padding(.vertical, 8)

            if effectAppliedTab {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            effectAppliedContent
                        }.padding(.horizontal, 12).padding(.bottom, 16)
                    }
                    .task(id: effectSelectedID) {
                        guard let id = effectSelectedID else { return }
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(id, anchor: .top)
                    }
                }
            } else {
                effectCategoryBar
                effectSampleHeader
                GeometryReader { viewport in
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(visibleEffectKinds, id: \.self) { kind in
                                if let entry = VideoEffectCatalog.byID[kind] {
                                    effectRow(entry, viewportHeight: viewport.size.height).id(kind)
                                        .tutorialHighlight(tutorialTip == .effects && kind == visibleEffectKinds.first, priority: 10)
                                }
                            }
                            if visibleEffectKinds.isEmpty {
                                EditorCatalogEmptyState(clear:{resetEffectSearch()},canClear:!browseMemory.effect.query.isEmpty)
                            }
                        }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 7)
                    }
                    .tutorialTargetViewport().editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "effect.list", category: browseMemory.effect.searchVisible ? "search" : browseMemory.effect.category, search: browseMemory.effect.searchVisible ? browseMemory.effect.query : ""), validIDs: visibleEffectKinds)
                    .coordinateSpace(name: EffectSampleThumbnail.viewport)
                    .scrollDismissesKeyboard(.interactively)
                }
                effectBrowseFooter
            }

        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
        .alert(AppString.videoEffects.localized, isPresented: Binding(get: { effectEditError != nil }, set: { if !$0 { effectEditError = nil } })) {
            Button(AppString.ok.localized, role: .cancel) {}
        } message: { Text(FrameLocalization.text(effectEditError ?? "")) }
    }

    func fxTabButton(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        EditorControlTab(title: title, icon: icon, selected: active, action: action)
    }

    var effectCategoryBar: some View {
        HStack(spacing: 6) {
            if browseMemory.effect.searchVisible {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13))
                    TextField(AppString.searchValueEffects.format( String(describing: VideoEffectCatalog.entries.count)), text: $browseMemory.effect.query)
                        .font(.system(size: 13))
                        .focused($effectSearchFocused)
                        .submitLabel(.search)
                        .onSubmit { effectSearchFocused = false }
                    if !browseMemory.effect.query.isEmpty {
                        Text(AppString.valueItems_9d715b.format( Int64(visibleEffectKinds.count))).font(.system(size: 10, design: .monospaced))
                        Button { browseMemory.effect.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel(AppString.clearSearch_13121d.localized)
                    }
                }.padding(.horizontal, 10).frame(height: 34)
                    .foregroundStyle(AppTheme.secondaryText)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                Button(AppString.close.localized) { resetEffectSearch() }
                    .font(.system(size: 12, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(fxCategories, id: \.self) { category in
                            EditorCatalogCategory(title:FrameLocalization.text(category),selected:browseMemory.effect.category==category){browseMemory.effect.category=category; browseMemory.effect.query=""}.id(category)
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "effect.categories"), anchor: .leading)
                Button {
                    browseMemory.effect.searchVisible = true
                    effectSearchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .foregroundStyle(AppTheme.primaryText)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).accessibilityLabel(AppString.searchEffects.localized)
            }
        }.padding(.horizontal, 12).padding(.bottom, 3)
    }

    var effectSampleHeader: some View {
        HStack(spacing: 8) {
            Label(AppString.sharedSample100Intensity.localized, systemImage: "film")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AppTheme.secondaryText)
            Spacer(minLength: 2)
            Button {
                fxSampleAutoplay.toggle()
            } label: {
                Label(fxSampleAutoplay ? AppString.autoplay.localized : AppString.stillPreview.localized,
                      systemImage: fxSampleAutoplay ? "pause.circle" : "play.circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(fxSampleAutoplay ? AppTheme.accent : AppTheme.secondaryText)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fxSampleAutoplay ? AppString.turnOffSampleAutoplay.localized : AppString.turnOnSampleAutoplay.localized)
        }
        .padding(.horizontal, 14)
    }

    func effectRow(_ entry: VideoEffectCatalog.Entry, viewportHeight: CGFloat) -> some View {
        let selected = effectBrowseID.flatMap { effectDraft?.effect($0)?.kind } == entry.id
        let tint = fxTint(entry.id)
        return Button { chooseEffect(entry.id) } label: {
            HStack(spacing: 10) {
                EffectSampleThumbnail(entry: entry, viewportHeight: viewportHeight,
                                      autoplay: fxSampleAutoplay,
                                      renderAllowed: !wantsPlayback && !previewLoading && previewStillTask == nil
                                          && scenePhase == .active && !showFullPreview,
                                      tint: tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(FrameLocalization.text(entry.title))
                        .font(.system(size: EditorPlatformUI.label(13), weight: .semibold))
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                        .lineLimit(2)
                    Text(FrameLocalization.text(entry.detail))
                        .font(.system(size: EditorPlatformUI.label(11)))
                        .foregroundStyle(AppTheme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(entry.animated ? AppString.animatedEffects.localized : AppString.staticEffects.localized,
                          systemImage: entry.animated ? "play.circle" : "photo")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
                    .font(.system(size: selected ? 17 : 11, weight: .semibold))
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(width: 18)
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(
                    selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(FrameLocalization.text(entry.title)))
        .accessibilityHint(FrameLocalization.text(entry.detail) + " " + AppString.tapToApplyToTheEditedVideo.localized)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var effectBrowseFooter: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let id = effectBrowseID, let entry = effectDraft?.effect(id) {
                HStack(spacing: 8) {
                    Image(systemName: fxIcon(entry.kind)).foregroundStyle(fxTint(entry.kind))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: effectTitle(entry.kind)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(AppString.intensityValueValueValue.format( String(describing: Int((entry.intensity * 100).rounded())), String(describing: entry.start.timeLabel), String(describing: entry.end.timeLabel)))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Button(AppString.adjust_bdb0be.localized, systemImage: "slider.horizontal.3") { showAppliedEffects() }
                        .font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(AppTheme.accent)

                }
                Text(AppString.tappingAnotherEffectChangesOnlyTheSelectedEffect.localized)
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
            } else {
                Text(AppString.tapASampleToApplyItDirectlyToTheVideoBeingEdited.localized)
                    .font(.system(size: EditorPlatformUI.label(11))).foregroundStyle(AppTheme.secondaryText)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.surface)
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
            fxSlider(AppString.intensity.rawValue, id: effect.id, parameter: .intensity, value: effect.intensity, range: 0...1)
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
