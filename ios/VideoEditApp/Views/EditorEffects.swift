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
        VideoEffectCatalog.entries(in: browseMemory.effect.searchVisible ? "전체" : browseMemory.effect.category,
                                   search: browseMemory.effect.searchVisible ? browseMemory.effect.query : "").map(\.id)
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
        let atPlayhead = project.clips.first { playhead >= clipStart($0) && playhead < clipStart($0) + $0.duration }
        guard let clip = (selectedTrack == nil ? selectedClip : atPlayhead) ?? atPlayhead ?? selectedClip ?? project.clips.last,
              clip.duration > 0 else { return }
        pausePlayback()
        effectReturnPosition = (playhead, timelineViewportOffset)
        selectMainTimelineClip(clip)
        activeTool = "효과"
        let draft = VideoEffectDraft(clip: clip)
        effectDraft = draft
        effectSelectedID = browseMemory.appliedEffectSelection[clip.id].flatMap { id in draft.effect(id) == nil ? nil : id } ?? draft.effects.first?.id
        effectSearchFocused = false
        effectAppliedTab = !draft.effects.isEmpty && (browseMemory.effectAppliedTabs[clip.id] ?? true)
        effectBrowseID = effectAppliedTab ? nil : effectSelectedID
        let start = clipStart(clip)
        if playhead < start || playhead >= start + clip.duration {
            playhead = start + min(0.1, clip.duration / 2)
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
                effectEditError = "편집 중 원본 클립이 변경되었습니다. 취소 후 다시 열어주세요."
                return
            }
            let updated = draft.applying(to: project.clips)
            if updated != project.clips {
                let feedback = EditorOperationFeedback.effectChange(before: project.clips, after: updated)
                pushUndo(); project.clips = updated; persist()
                if let feedback { showEditorSnackbar(feedback.appliedMessage, icon: "checkmark.circle.fill") }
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
        guard effectDraft != nil else { return }
        pausePlayback()
        if immediate {
            refreshPreview()
            return
        }
        effectRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, effectDraft != nil else { return }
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

    func effectResizeHandle(landscape: Bool, available: CGFloat) -> some View {
        Capsule().fill(AppTheme.secondaryText.opacity(0.8))
            .frame(width: landscape ? 4 : 36, height: landscape ? 36 : 4)
            .frame(maxWidth: landscape ? 24 : .infinity, maxHeight: landscape ? .infinity : 24)
            .background(AppTheme.surface).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($fxResizeTranslation) { value, state, transaction in
                    transaction.animation = nil
                    state = landscape ? value.translation.width : value.translation.height
                }.onEnded { value in
                    let movement = landscape ? value.translation.width : value.translation.height
                    setEffectPanelFraction(effectPanelFraction(landscape: landscape, available: available,
                                                               translation: movement), landscape: landscape)
                })
            .onTapGesture(count: 2) { setEffectPanelFraction(0.65, landscape: landscape) }
            .accessibilityLabel(colorDraft != nil ? "필터 편집 패널 크기" : "효과 편집 패널 크기")
            .accessibilityHint("드래그하여 조절, 두 번 탭하여 기본 크기로 복원")
            .accessibilityAdjustableAction { direction in
                let movement: CGFloat
                switch direction {
                case .increment: movement = -available * 0.05
                case .decrement: movement = available * 0.05
                @unknown default: return
                }
                setEffectPanelFraction(effectPanelFraction(landscape: landscape, available: available,
                                                           translation: movement), landscape: landscape)
            }
    }

    var effectVideoPreview: some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
            effectPreviewTransport
        }
    }

    var effectPreviewTransport: some View {
        VStack(spacing: 1) {
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(playhead.timeLabel).font(.system(size: 12, weight: .bold, design: .monospaced))
                    Text("/ " + project.duration.timeLabel)
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                }.lineLimit(1)
                Spacer(minLength: 0)
                Button { seek(by: -1.0 / 30.0) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: 34, height: 34)
                }.accessibilityLabel("이전 프레임")
                Button { togglePlayback() } label: {
                    Image(systemName: wantsPlayback ? "pause.fill" : "play.fill")
                        .frame(width: 40, height: 34).foregroundStyle(AppTheme.accentForeground)
                        .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                }.disabled(previewLoading || previewError != nil || player.currentItem == nil || (canvasMode && canvasSettleTask != nil))
                    .accessibilityLabel(wantsPlayback ? "일시정지" : "재생")
                Button { seek(by: 1.0 / 30.0) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: 34, height: 34)
                }.accessibilityLabel("다음 프레임")
            }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
            Slider(value: Binding(get: { min(project.duration, max(0, playhead)) },
                                  set: { seek(to: $0) }),
                   in: 0...max(0.001, project.duration))
                .tint(AppTheme.accent).frame(height: 20).accessibilityLabel("미리보기 재생 위치")
        }.padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(AppTheme.primaryText).background(AppTheme.surface)
    }

    @ViewBuilder
    func effectEditorLayout(size: CGSize) -> some View {
        let landscape = size.width > size.height
        let available = max(1, (landscape ? size.width : size.height) - 24)
        let fraction = effectPanelFraction(landscape: landscape, available: available, translation: fxResizeTranslation)
        let panel = available * fraction
        if landscape {
            HStack(spacing: 0) {
                AnyView(effectVideoPreview).frame(width: available - panel).frame(maxHeight: .infinity)
                effectResizeHandle(landscape: true, available: available).frame(width: 24)
                AnyView(visualEditorPanel).frame(width: panel).frame(maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                AnyView(effectVideoPreview).frame(height: available - panel).frame(maxWidth: .infinity)
                effectResizeHandle(landscape: false, available: available).frame(height: 24)
                AnyView(visualEditorPanel).frame(height: panel).frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    var visualEditorPanel: some View {
        if colorDraft != nil { colorPanel } else { effectPanel }
    }

    var effectModeHeader: some View {
        HStack(spacing: 6) {
            EditorHeaderActionButton(.cancel, label: "효과 편집 취소") { finishEffectMode(keep: false) }
            VStack(alignment: .leading, spacing: 3) {
                Text("영상 효과").font(.system(size: 16, weight: .bold))
                if let draft = effectDraft {
                    Text("선택 영상 · \(draft.duration.timeLabel)").font(.system(size: 11))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
            Spacer(minLength: 4)
            EditorHeaderActionButton(.confirm, label: "영상 효과 적용 완료") { finishEffectMode(keep: true) }
        }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).padding(.horizontal, 8)
    }

    var effectPanel: some View {
        VStack(spacing: 0) {
            effectModeHeader
            Divider()
            HStack(spacing: 6) {
                fxTabButton("효과 찾기", icon: "sparkles", active: !effectAppliedTab) {
                    if effectAppliedTab { returnToEffectBrowser() }
                }
                fxTabButton("적용된 효과 \(effectDraft?.effects.count ?? 0)", icon: "square.stack", active: effectAppliedTab) {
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
                                }
                            }
                            if visibleEffectKinds.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass").font(.system(size: 25))
                                    Text("검색 결과가 없어요").font(.system(size: 13, weight: .semibold))
                                    Text("다른 효과 이름을 검색해 보세요.").font(.system(size: 11))
                                }.foregroundStyle(AppTheme.secondaryText)
                                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                            }
                        }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 7)
                    }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "effect.list", category: browseMemory.effect.searchVisible ? "search" : browseMemory.effect.category, search: browseMemory.effect.searchVisible ? browseMemory.effect.query : ""), validIDs: visibleEffectKinds)
                    .coordinateSpace(name: EffectSampleThumbnail.viewport)
                    .scrollDismissesKeyboard(.interactively)
                }
                effectBrowseFooter
            }
            Divider()
            HStack(spacing: 8) {
                Text(effectDraft?.allClips == true ? "모든 클립" : "현재 클립")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                AllClipsScopeButton(isOn: effectDraft?.allClips == true) {
                    guard var draft = effectDraft else { return }
                    draft.allClips.toggle(); effectDraft = draft
                    scheduleEffectPreview(immediate: true)
                }.disabled(project.clips.count <= 1)
            }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
        .alert("영상 효과", isPresented: Binding(get: { effectEditError != nil }, set: { if !$0 { effectEditError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(effectEditError ?? "") }
    }

    func fxTabButton(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 12, weight: active ? .bold : .medium))
                .lineLimit(1).frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(active ? AppTheme.accent : AppTheme.secondaryText)
                .background(active ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    var effectCategoryBar: some View {
        HStack(spacing: 6) {
            if browseMemory.effect.searchVisible {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13))
                    TextField("\(VideoEffectCatalog.entries.count)개 효과 검색", text: $browseMemory.effect.query)
                        .font(.system(size: 13))
                        .focused($effectSearchFocused)
                        .submitLabel(.search)
                        .onSubmit { effectSearchFocused = false }
                    if !browseMemory.effect.query.isEmpty {
                        Text("\(visibleEffectKinds.count)개").font(.system(size: 10, design: .monospaced))
                        Button { browseMemory.effect.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("검색어 지우기")
                    }
                }.padding(.horizontal, 10).frame(height: 34)
                    .foregroundStyle(AppTheme.secondaryText)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                Button("닫기") { resetEffectSearch() }
                    .font(.system(size: 12, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(fxCategories, id: \.self) { category in
                            Button { browseMemory.effect.category = category } label: {
                                Text(category == "전체" ? "전체 \(VideoEffectCatalog.entries.count)" : category)
                                    .font(.system(size: 12, weight: browseMemory.effect.category == category ? .semibold : .medium))
                                    .padding(.horizontal, 13).frame(minHeight: 34)
                                    .foregroundStyle(browseMemory.effect.category == category ? AppTheme.accentForeground : AppTheme.secondaryText)
                                    .background(browseMemory.effect.category == category ? AppTheme.accent : AppTheme.elevated, in: Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(browseMemory.effect.category == category ? .isSelected : []).id(category)
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "effect.categories"), anchor: .leading)
                Button {
                    browseMemory.effect.searchVisible = true
                    effectSearchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 34)
                        .foregroundStyle(AppTheme.primaryText)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).accessibilityLabel("영상 효과 검색")
            }
        }.padding(.horizontal, 12).padding(.bottom, 3)
    }

    var effectSampleHeader: some View {
        HStack(spacing: 8) {
            Label("공통 샘플 · 강도 100%", systemImage: "film")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AppTheme.secondaryText)
            Spacer(minLength: 2)
            Button {
                fxSampleAutoplay.toggle()
            } label: {
                Label(fxSampleAutoplay ? "자동 재생" : "정지 미리보기",
                      systemImage: fxSampleAutoplay ? "pause.circle" : "play.circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(fxSampleAutoplay ? AppTheme.accent : AppTheme.secondaryText)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fxSampleAutoplay ? "샘플 자동 재생 끄기" : "샘플 자동 재생 켜기")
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
                    Text(entry.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                        .lineLimit(2)
                    Text(entry.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(entry.animated ? "움직이는 효과" : "정적 효과",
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
        .accessibilityLabel(entry.title)
        .accessibilityHint(entry.detail + " 탭하면 편집 영상에 적용됩니다.")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var effectBrowseFooter: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let id = effectBrowseID, let entry = effectDraft?.effect(id) {
                HStack(spacing: 8) {
                    Image(systemName: fxIcon(entry.kind)).foregroundStyle(fxTint(entry.kind))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(effectTitle(entry.kind)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text("강도 \(Int((entry.intensity * 100).rounded()))% · \(entry.start.timeLabel)~\(entry.end.timeLabel)")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Button("조절", systemImage: "slider.horizontal.3") { showAppliedEffects() }
                        .font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                    Button { beginAdditionalEffect() } label: {
                        Image(systemName: "plus").font(.system(size: 14, weight: .bold)).frame(width: 34, height: 34)
                            .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).accessibilityLabel("다른 효과 추가")
                }
                Text("다른 효과를 탭하면 선택 중인 효과만 바뀝니다.")
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
            } else {
                Text("샘플을 탭하면 편집 중인 영상에 바로 적용됩니다.")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.surface)
    }

    @ViewBuilder
    var effectAppliedContent: some View {
        if let draft = effectDraft {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("적용된 효과").font(.system(size: 13, weight: .bold))
                    Text("위에서부터 순서대로 합성됩니다.").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                Button { beginAdditionalEffect() } label: {
                    Label("효과 추가", systemImage: "plus").font(.system(size: 12, weight: .semibold))
                }.buttonStyle(.bordered).tint(AppTheme.accent)
            }
            if draft.effects.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "sparkles").font(.system(size: 28)).foregroundStyle(AppTheme.accent)
                    Text("아직 적용된 효과가 없어요").font(.system(size: 13, weight: .semibold))
                    Text("효과를 찾아 영상을 꾸며보세요.").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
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
            fxFadeInToggle
            if !draft.effects.isEmpty {
                Button(role: .destructive) { clearEffects() } label: {
                    Label("모든 영상 효과 제거", systemImage: "trash").font(.system(size: 12, weight: .medium))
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
                        .frame(width: 36, height: 36)
                        .background(fxTint(effect.kind).opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(effectTitle(effect.kind)).font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.primaryText)
                        Text("\(effect.start.timeLabel) ~ \(effect.end.timeLabel) · \(Int((effect.intensity * 100).rounded()))%")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: selected ? "chevron.up" : "chevron.down").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            Button(role: .destructive) { removeEffect(effect.id) } label: {
                Image(systemName: "trash").font(.system(size: 13, weight: .medium))
                    .frame(width: 40, height: 40)
            }.buttonStyle(.plain).foregroundStyle(.red).accessibilityLabel("\(effectTitle(effect.kind)) 효과 제거")
        }.padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5) }
    }

    func effectSettings(_ effect: ClipEffect, duration: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("효과 설정").font(.system(size: 12, weight: .bold))
                Spacer()
                Button("종류 변경", systemImage: "arrow.triangle.2.circlepath") {
                    effectBrowseID = effect.id
                    effectSelectedID = effect.id
                    effectSearchFocused = false
                    effectAppliedTab = false
                }.font(.system(size: 11, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            fxSlider("강도", id: effect.id, parameter: .intensity, value: effect.intensity, range: 0...1)
            Divider()
            HStack {
                Text("적용 구간").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("전체 영상") {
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
            fxSlider("시작", id: effect.id, parameter: .start, value: effect.start, range: 0...max(0.001, duration))
            fxSlider("종료", id: effect.id, parameter: .end, value: effect.end, range: 0...max(0.001, duration))
            Text("시간은 선택한 영상 클립의 시작점 기준입니다.")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.padding(12).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 11))
    }

    func fxSlider(_ label: String, id: UUID, parameter: VideoEffectDraft.Parameter,
                          value: Double, range: ClosedRange<Double>) -> some View {
        let isIntensity = parameter == .intensity
        return VStack(spacing: 1) {
            HStack {
                Text(label).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(isIntensity ? "\(Int((value * 100).rounded()))%" : String(format: "%.2f초", value))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value: Binding(get: {
                guard let entry = effectDraft?.effect(id) else { return value }
                switch parameter {
                case .start: return entry.start
                case .end: return entry.end
                case .intensity: return entry.intensity
                }
            }, set: { newValue in
                guard var draft = effectDraft else { return }
                draft.set(parameter, value: newValue, id: id)
                effectDraft = draft
                moveEffectPreviewIntoRange()
                scheduleEffectPreview()
            }), in: range, onEditingChanged: { editing in
                if !editing { scheduleEffectPreview(immediate: true) }
            }).tint(AppTheme.accent).accessibilityLabel(label)
        }
    }

    var fxFadeInToggle: some View {
        Toggle(isOn: Binding(get: { effectDraft?.fadeIn == true }, set: { enabled in
            guard var draft = effectDraft else { return }
            draft.fadeIn = enabled
            effectDraft = draft
            scheduleEffectPreview(immediate: true)
        })) {
            VStack(alignment: .leading, spacing: 3) {
                Text("클립 페이드 인").font(.system(size: 12, weight: .semibold))
                Text("영상과 연결된 원본 소리가 서서히 시작됩니다.").font(.system(size: 10))
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }.tint(AppTheme.accent).padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
    }

    func effectTitle(_ id: String) -> String {
        VideoEffectCatalog.byID[id]?.title ?? id
    }
}
