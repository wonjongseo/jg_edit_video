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
    var transitionIndex: Int? { transitionDraft?.index(in: project.clips) }
    var transitionSelectedTiming: TransitionTiming? {
        guard let draft = transitionDraft, let index = transitionIndex else { return nil }
        return TransitionTiming.resolved(draft.applying(to: project.clips))[index]
    }
    var transitionCut: Double {
        guard let index = transitionIndex else { return 0 }
        return project.clips.prefix(index+1).reduce(0) { $0+$1.duration }
    }
    var transitionLimits: (before: Double, after: Double) {
        guard let index = transitionIndex else { return (0,0) }
        let left = project.clips[index], right = project.clips[index+1]
        if transitionDraft?.allBoundaries == true { return (left.duration,right.duration) }
        let timings = TransitionTiming.resolved(project.clips)
        let previous = index > 0 ? timings[index-1]?.after ?? 0 : 0
        let next = index+1 < timings.count ? timings[index+1]?.before ?? 0 : 0
        return (max(0,left.duration-previous),max(0,right.duration-next))
    }
    var transitionReplayRange: ClosedRange<Double> {
        guard let index = transitionIndex else { return 0...max(0.001,project.duration) }
        let cut = transitionCut
        let timing = transitionSelectedTiming
        let lower = max(cut-project.clips[index].duration, cut-(timing?.before ?? 0)-0.35)
        let upper = min(cut+project.clips[index+1].duration, cut+(timing?.after ?? 0)+0.35)
        return lower...max(lower+0.001, upper)
    }

    func beginTransitionEditor(leftID: UUID, rightID: UUID) {
        finishMotionEditor(save:true)
        guard transitionDraft == nil, !canvasMode, !overlayDraftMode, !audioMode, !audioBusy,
              effectDraft == nil, colorDraft == nil, !importing,
              let index = project.clips.firstIndex(where: { $0.id == leftID }),
              index+1 < project.clips.count, project.clips[index+1].id == rightID else { return }
        pausePlayback()
        transitionReturnPosition = (playhead,timelineViewportOffset)
        let existing = TransitionTiming.resolved(project.clips)[index]
        transitionDraft = TransitionEditDraft(left: project.clips[index], right: project.clips[index+1], existing: existing)
        let boundary = leftID.uuidString + ":" + rightID.uuidString
        transitionBrowseBoundary = boundary
        transitionTab = existing == nil ? .transition : (browseMemory.transitionTabs[boundary] ?? .transition)
        transitionSearchFocused = false
        showTransitionFrame()
        refreshPreview()
    }

    func finishTransitionEditor(save: Bool) {
        guard let draft = transitionDraft else { return }
        if save {
            guard draft.index(in: project.clips) != nil else { return }
            let updated = draft.applying(to: project.clips)
            if updated != project.clips {
                var next = project; next.clips = updated
                guard commitEditorChange(next) else { return }
                if let kind = draft.kind { rememberRecent(kind, scope: .transition) }
            }
        }
        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
        if let boundary = transitionBrowseBoundary { browseMemory.transitionTabs[boundary] = transitionTab }
        transitionBrowseBoundary = nil
        pausePlayback(); transitionDraft = nil; transitionSearchFocused = false
        if let position = transitionReturnPosition {
            playhead = min(project.duration,max(0,position.time)); timelineViewportOffset = position.offset
        }
        transitionReturnPosition = nil
        refreshPreview()
    }

    func showTransitionFrame() {
        let timing = transitionSelectedTiming
        let cut = transitionCut
        // 검정/흰색 페이드의 정확한 중앙만 멈춰 보이지 않도록 전환이 진행 중인 시점으로 이동합니다.
        if let timing, timing.before > 0.001 { playhead = max(0,cut-timing.before*0.45) }
        else if let timing, timing.after > 0.001 { playhead = min(project.duration,cut+timing.after*0.45) }
        else { playhead = min(project.duration,max(0,cut-0.04)) }
    }

    func scheduleTransitionPreview(immediate: Bool = false) {
        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
        pausePlayback()
        showTransitionFrame()
        if immediate { refreshPreview(); return }
        transitionRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, transitionDraft != nil else { return }
            transitionRefreshTask = nil
            refreshPreview()
        }
    }

    func chooseTransition(_ kind: String?) {
        guard var draft = transitionDraft else { return }
        transitionSearchFocused = false
        draft.kind = kind
        if kind != nil {
            let limits = transitionLimits
            draft.before = min(limits.before, max(0,draft.before))
            draft.after = min(limits.after, max(0,draft.after))
            if draft.before+draft.after <= 0.001 {
                draft.before = min(0.3,limits.before); draft.after = min(0.3,limits.after)
            }
        }
        transitionDraft = draft; scheduleTransitionPreview(immediate: true)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func setTransitionTime(before: Double? = nil, after: Double? = nil, immediate: Bool = false) {
        guard var draft = transitionDraft, draft.kind != nil else { return }
        let limits = transitionLimits
        if let before { draft.before = TransitionTiming.safe(before, maximum: limits.before) }
        if let after { draft.after = TransitionTiming.safe(after, maximum: limits.after) }
        transitionDraft = draft; scheduleTransitionPreview(immediate: immediate)
    }

    func setTransitionTotal(_ seconds: Double, immediate: Bool = false) {
        let limits = transitionLimits
        let target = min(limits.before+limits.after,max(0,seconds))
        var before = min(limits.before,target/2), after = min(limits.after,target/2)
        before += min(limits.before-before,max(0,target-before-after))
        after += min(limits.after-after,max(0,target-before-after))
        setTransitionTime(before: before, after: after, immediate: immediate)
    }

    func toggleTransitionScope() {
        guard var draft = transitionDraft else { return }
        draft.allBoundaries.toggle(); transitionDraft = draft
        if draft.kind != nil {
            let limits = transitionLimits
            draft.before = min(limits.before,draft.before); draft.after = min(limits.after,draft.after)
            transitionDraft = draft
        }
        scheduleTransitionPreview(immediate: true)
    }

    func playTransitionPreview() {
        if wantsPlayback {
            if let stoppedAt = pausePlayback() { playhead = min(editorDuration, max(0, stoppedAt)) }
            return
        }
        guard transitionDraft != nil, !previewLoading, previewError == nil, transitionRefreshTask == nil,
              player.currentItem != nil else { return }
        let range = transitionReplayRange
        playhead = range.lowerBound
        transitionPlaybackRange = range
        wantsPlayback = true
        seekPreview(playAfter: true)
    }


    func saveTransitionFraction(_ fraction: CGFloat, landscape: Bool) {
        if landscape { transitionLandscapeFraction = Double(fraction) }
        else { transitionPortraitFraction = Double(fraction) }
    }


    @ViewBuilder
    func transitionEditorLayout(size: CGSize) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        EditorResizableSplit(size: size, storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: AppString.transitionPanelSize.rawValue,
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: AnyView(transitionVideoPreview), panel: AnyView(transitionEditorPanel))
    }

    var transitionVideoPreview: some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity,maxHeight: .infinity)
            transitionTransport
        }
    }

    var transitionTransport: some View {
        let range = transitionReplayRange
        return VStack(spacing: 1) {
            HStack(spacing: 6) {
                Text(verbatim: playhead.timeLabel).font(.system(size: 11,weight: .bold,design: .monospaced))
                Spacer(minLength: 2)
                Button { playTransitionPreview() } label: {
                    Label(wantsPlayback ? AppString.pause_4f51c0.localized : AppString.playTransition.localized,systemImage: wantsPlayback ? "pause.fill" : "play.fill")
                        .font(.system(size: 12,weight: .bold)).padding(.horizontal,10).frame(height: 32)
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent,in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).disabled(previewLoading || previewError != nil || transitionRefreshTask != nil)
                Spacer(minLength: 2)
                Image(systemName: "repeat").font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            }
            Slider(value: Binding(get: { min(range.upperBound,max(range.lowerBound,playhead)) },
                                  set: { seek(to: $0) }), in: range)
                .tint(AppTheme.accent).frame(height: 20).accessibilityLabel(AppString.transitionPreviewPlayPosition.localized)
        }.padding(.horizontal,10).padding(.vertical,4).background(AppTheme.surface)
    }

    var transitionEditorPanel: some View {
        VStack(spacing: 0) {
            transitionHeader
            HStack(spacing: 5) {
                fxTabButton(AppString.transition_e63f12.rawValue,icon: "arrow.left.arrow.right",active: transitionTab == .transition) {
                    transitionTab = .transition
                }
                fxTabButton(AppString.duration.rawValue,icon: "clock",active: transitionTab == .duration) {
                    transitionSearchFocused = false; transitionTab = .duration
                }
            }.padding(.horizontal,8).padding(.vertical,3)
            if transitionTab == .transition { transitionBrowser }
            else {
                ScrollView { transitionDurationContent.padding(10) }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "transition.duration"))
                    .frame(maxHeight: .infinity)
            }
            Divider()
            transitionFooter
        }.frame(maxWidth: .infinity,maxHeight: .infinity).background(AppTheme.background)
    }

    var transitionHeader: some View {
        EditorWorkspaceHeader(title: AppString.transition_18062f.rawValue, subtitle: transitionIndex.map { AppString.clipValueValue_3eeeb2.format( String(describing: $0+1), String(describing: $0+2)) }) {
            EditorHeaderActionButton(.cancel, label: AppString.cancelTransition.rawValue) { finishTransitionEditor(save: false) }
        } trailing: {
            EditorHeaderActionButton(.confirm, label: AppString.transitionApplied.rawValue) { finishTransitionEditor(save: true) }
        }
    }

    var transitionFavorites: Set<String> { Set(transitionFavoriteIDs.split(separator: ",").map(String.init)) }
    func toggleTransitionFavorite(_ id: String) {
        var favorites = transitionFavorites
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        transitionFavoriteIDs = favorites.sorted().joined(separator: ",")
    }
    func resetTransitionSearch() {
        transitionSearchFocused = false; browseMemory.transition.searchVisible = false; browseMemory.transition.query = ""
    }

    var transitionCategoryBar: some View {
        HStack(spacing: 5) {
            if browseMemory.transition.searchVisible {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    TextField(AppString.searchValueTransitions.format( String(describing: TransitionCatalog.entries.count)),text: $browseMemory.transition.query)
                        .font(.system(size:12)).focused($transitionSearchFocused).submitLabel(.search)
                        .onSubmit { transitionSearchFocused = false }
                    if !browseMemory.transition.query.isEmpty {
                        Button { browseMemory.transition.query = "" } label: { Image(systemName:"xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel(AppString.clearSearch_13121d.localized)
                    }
                }.padding(.horizontal,8).frame(height:34)
                    .foregroundStyle(AppTheme.secondaryText).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:8))
                Button(AppString.close.localized) { resetTransitionSearch() }
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent).buttonStyle(.plain)
            } else {
                ScrollView(.horizontal,showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(TransitionCatalog.categories,id: \.self) { category in
                            Button { browseMemory.transition.category = category } label: {
                                Text(FrameLocalization.text(category)).font(.system(size:12,weight:.medium)).padding(.horizontal,10).frame(height:30)
                                    .foregroundStyle(browseMemory.transition.category == category ? AppTheme.accentForeground : AppTheme.secondaryText)
                                    .background(browseMemory.transition.category == category ? AppTheme.accent : AppTheme.elevated,in: Capsule())
                                    .frame(minHeight:36)
                            }.buttonStyle(.plain).id(category)
                        }
                    }.scrollTargetLayout()
                }.modifier(EditorLocalBrowsePosition(memory: browseMemory,
                    key: EditorBrowseKey(page: "transition.categories"),
                    validIDs: TransitionCatalog.categories, anchor: .leading))
                Button {
                    browseMemory.transition.searchVisible = true; transitionSearchFocused = true
                } label: {
                    Image(systemName:"magnifyingglass").font(.system(size:15,weight:.semibold))
                        .frame(width:36,height:34).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:8))
                }.buttonStyle(.plain).accessibilityLabel(AppString.searchTransitions.localized)
            }
            Button { transitionSampleAutoplay.toggle() } label: {
                Image(systemName: transitionSampleAutoplay ? "play.rectangle.fill" : "pause.rectangle")
                    .font(.system(size:15)).foregroundStyle(transitionSampleAutoplay ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(width:32,height:34)
            }.buttonStyle(.plain).accessibilityLabel(AppString.autoPlaySelectedTransitionSample.localized)
        }.padding(.horizontal,8)
    }

    var transitionBrowser: some View {
        let entries = TransitionCatalog.filtered(category: browseMemory.transition.category, search: browseMemory.transition.query, favorites: transitionFavorites, recent: recentIDs(.transition))
        let key = EditorBrowseKey(page: "transition.list", category: browseMemory.transition.category, search: browseMemory.transition.query)
        let ids = (browseMemory.transition.query.isEmpty ? ["transition.none"] : []) + entries.map(\.id)
        return VStack(spacing: 2) {
            transitionCategoryBar
            GeometryReader { geo in
                ScrollView {
                    LazyVStack(spacing: 5) {
                        if browseMemory.transition.query.isEmpty {
                            Button { chooseTransition(nil) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "circle.slash").font(.system(size: 19)).frame(width:42,height:40)
                                    Text(AppString.noTransition.localized).font(.system(size:13,weight:.semibold))
                                    Spacer()
                                    Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                                        .opacity(transitionDraft?.kind == nil ? 1 : 0)
                                }.padding(.horizontal,8).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:9))
                            }.buttonStyle(.plain).id("transition.none")
                        }
                        ForEach(entries) { entry in transitionRow(entry,viewportHeight: geo.size.height).id(entry.id) }
                        if entries.isEmpty {
                            Text(AppString.noTransitionsFoundTryAnotherCategoryOrSearchTerm.localized)
                                .font(.system(size:12)).foregroundStyle(AppTheme.secondaryText).padding(20)
                        }
                    }.scrollTargetLayout().padding(.horizontal,8).padding(.vertical,5)
                }.modifier(EditorLocalBrowsePosition(memory: browseMemory, key: key, validIDs: ids, anchor: .top))
                    .id(key)
                    .coordinateSpace(name:TransitionSampleThumbnail.viewport).scrollDismissesKeyboard(.interactively)
            }
        }.frame(maxHeight:.infinity)
    }

    func transitionRow(_ entry: TransitionCatalog.Entry, viewportHeight: CGFloat) -> some View {
        let selected = transitionDraft?.kind == entry.id
        return HStack(spacing: 6) {
            Button { chooseTransition(entry.id) } label: {
                HStack(spacing: 9) {
                    TransitionSampleThumbnail(entry:entry,viewportHeight:viewportHeight,
                        autoplay:transitionSampleAutoplay && selected && !wantsPlayback && !previewLoading)
                    VStack(alignment:.leading,spacing:4) {
                        Text(FrameLocalization.text(entry.title)).font(.system(size:EditorPlatformUI.label(13),weight:selected ? .bold : .semibold)).lineLimit(1)
                            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                        Text(FrameLocalization.text(entry.detail)).font(.system(size:EditorPlatformUI.label(10))).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
                    }
                    Spacer(minLength:0)
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                        .opacity(selected ? 1 : 0).accessibilityHidden(!selected)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            Button { toggleTransitionFavorite(entry.id) } label: {
                Image(systemName:transitionFavorites.contains(entry.id) ? "heart.fill" : "heart")
                    .foregroundStyle(transitionFavorites.contains(entry.id) ? .pink : AppTheme.secondaryText)
                    .font(.system(size:14,weight:.semibold)).frame(width:34,height:40)
            }.buttonStyle(.plain).accessibilityLabel(AppString.favoriteTransitions.localized)
        }.padding(5).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:10))
            .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(selected ? AppTheme.accent : AppTheme.line,lineWidth:selected ? 2 : 1) }
    }

    var transitionDurationContent: some View {
        VStack(alignment:.leading,spacing:9) {
            if let draft = transitionDraft, draft.kind != nil {
                let timing = transitionSelectedTiming
                let before = timing?.before ?? 0, after = timing?.after ?? 0
                let limits = transitionLimits
                HStack {
                    Text(AppString.transitionDuration_ee016d.localized).font(.system(size:13,weight:.bold))
                    Spacer()
                    Text(AppString.valueS_ea3f2f.format(before+after)).font(.system(size:13,weight:.bold,design:.monospaced)).foregroundStyle(AppTheme.accent)
                }
                transitionRangeDiagram(before:before,after:after).id("range")
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:5) {
                        ForEach([0.2,0.5,1.0,1.5,2.0,3.0],id:\.self) { seconds in
                            Button { setTransitionTotal(seconds,immediate:true) } label: {
                                Text(AppString.valueS_8dc5c1.format(seconds)).font(.system(size:12,weight:.medium))
                                    .padding(.horizontal,9).frame(height:32)
                                    .foregroundStyle(abs(before+after-seconds)<0.04 ? AppTheme.accentForeground : AppTheme.secondaryText)
                                    .background(abs(before+after-seconds)<0.04 ? AppTheme.accent : AppTheme.elevated,in:Capsule())
                            }.buttonStyle(.plain).id(String(seconds))
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "transition.presets"), anchor: .leading).id("presets")
                Slider(value:Binding(get:{ min(limits.before+limits.after,max(0, (transitionDraft?.before ?? 0)+(transitionDraft?.after ?? 0))) },
                    set:{ setTransitionTotal($0) }),in:0...max(0.001,limits.before+limits.after),
                    onEditingChanged:{ if !$0 { scheduleTransitionPreview(immediate:true) } })
                    .tint(AppTheme.accent).accessibilityLabel(AppString.totalTransitionDuration.localized).id("duration")
                Divider()
                Text(AppString.fineTuneBeforeAfterBoundary.localized).font(.system(size:13,weight:.semibold))
                transitionSideSlider(AppString.previousClip.rawValue,value:before,limit:limits.before,isBefore:true).id("before")
                transitionSideSlider(AppString.nextClip.rawValue,value:after,limit:limits.after,isBefore:false).id("after")
                if abs(before-draft.before)>0.001 || abs(after-draft.after)>0.001 {
                    Text(AppString.theEffectiveDurationWasAdjustedAutomaticallyToAvoidOverlappi_d0701e.localized)
                        .font(.system(size:11)).foregroundStyle(AppTheme.accent)
                }
                Text(AppString.videoDurationAndAudioPositionArePreservedAdjacentClipsUseBou_395701.localized)
                    .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
            } else {
                VStack(spacing:8) {
                    Image(systemName:"clock").font(.system(size:26)).foregroundStyle(AppTheme.secondaryText)
                    Text(AppString.selectATransitionFirst.localized).font(.system(size:13,weight:.semibold))
                    Button(AppString.selectTransition.localized) { transitionTab = .transition }.font(.system(size:12)).buttonStyle(.bordered).tint(AppTheme.accent)
                }.frame(maxWidth:.infinity).padding(20)
            }
        }.scrollTargetLayout()
    }

    func transitionSideSlider(_ title: String, value: Double, limit: Double, isBefore: Bool) -> some View {
        EditorLayerValueSlider(title: title, value: value, range: 0...max(0.001, limit), step: nil,
            format: AppString.valueS_ea3f2f.rawValue, resetValue: min(limit, 0.25),
            onEditingChanged: { if !$0 { scheduleTransitionPreview(immediate: true) } },
            onCommit: { next in
                if isBefore { setTransitionTime(before: next) } else { setTransitionTime(after: next) }
                scheduleTransitionPreview(immediate: true)
            }) { next in
                if isBefore { setTransitionTime(before: next) } else { setTransitionTime(after: next) }
            }.disabled(limit <= 0.001).accessibilityLabel(AppString.valueTransitionDuration.format( FrameLocalization.text(title)))
    }

    func transitionRangeDiagram(before: Double, after: Double) -> some View {
        let total = max(0.001,before+after)
        return VStack(spacing:5) {
            HStack {
                Text(verbatim: (transitionCut-before).timeLabel)
                Spacer()
                Text(AppString.cutValue.format( transitionCut.timeLabel))
                Spacer()
                Text(verbatim: (transitionCut+after).timeLabel)
            }.font(.system(size:10,design:.monospaced)).foregroundStyle(AppTheme.secondaryText)
            GeometryReader { geo in
                let split = geo.size.width * CGFloat(before/total)
                ZStack(alignment:.leading) {
                    HStack(spacing:0) {
                        Rectangle().fill(AppTheme.video.opacity(0.65)).frame(width:split)
                        Rectangle().fill(AppTheme.accent.opacity(0.65))
                    }
                    Rectangle().fill(.white).frame(width:2).position(x:split,y:geo.size.height/2)
                }.clipShape(RoundedRectangle(cornerRadius:7))
                    .overlay {
                        HStack { Text(AppString.previousClip.localized); Spacer(); Text(AppString.nextClip.localized) }
                            .font(.system(size:10,weight:.semibold)).foregroundStyle(.white).padding(.horizontal,8)
                    }
            }.frame(height:32)
        }
    }

    var transitionFooter: some View {
        HStack(spacing:8) {
            Button {
                transitionSearchFocused = false; transitionTab = .duration
            } label: {
                Label(transitionSelectedTiming.map { AppString.valueS_ea3f2f.format($0.duration) } ?? AppString.noTransition.localized,
                      systemImage:"clock").font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent)
            }.buttonStyle(.plain)
            Spacer(minLength:0)
            AllClipsScopeButton(isOn: transitionDraft?.allBoundaries == true, title: AppString.allTransitions.rawValue) {
                toggleTransitionScope()
            }.disabled(project.clips.count <= 2)
        }.padding(.horizontal,10).frame(minHeight:44).background(AppTheme.surface)
    }

    // MARK: - 영상 효과 스튜디오
}
