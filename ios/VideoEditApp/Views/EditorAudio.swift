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
    var selectedAudioCue: AudioCue? {
        guard case .some(.cue(let id)) = selectedTrack else { return nil }
        return audioCue(id: id)
    }

    var audioBusy: Bool { audioAssetLoading != nil || processingPitch || audioExtracting || preparingRecording || importing || advancedProcessing != nil || generatingSpeech }
    var audioAddStart: Double { min(playhead, max(0, project.duration - 0.05)) }

    func beginAudioMode(tab: AudioEditorTab = .home) {
        guard project.duration > 0, !overlayDraftMode, !canvasMode, !importing, !audioBusy else { return }
        pausePlayback()
        stopAudioAudition()
        // 이전 합성 음악·효과음의 저장된 탐색 ID만 정리합니다.
        let retainedFavorites = AudioCatalog.removingRetiredAudioIDs(from: audioFavorites)
        let retainedRecent = AudioCatalog.removingRetiredAudioIDs(from: audioRecent)
        if retainedFavorites != audioFavorites { audioFavorites = retainedFavorites }
        if retainedRecent != audioRecent { audioRecent = retainedRecent }
        switch selectedTrack {
        case .some(.cue(_)), .some(.music): break
        default:
            selectedTrack = nil; overlaySelection = nil; pipSelection = nil
            if let clip = editorProject.mainClipIndex.clip(at: playhead) ?? project.clips.last {
                selectedClipID = clip.id
            }
        }
        audioSearchFocused = false
        audioTab = tab.addDestination
        validateAudioCategory()
        audioTimelineTool = nil
        audioSpeedDraft = nil
        audioFadeDraft = nil
        activeTool = .audio; inspectorOpen = true; audioMode = true
    }

    private func validateAudioCategory() {
        let categories = audioTab == .effects ? AudioCatalog.soundCategories : AudioCatalog.musicCategories
        if (audioTab == .effects || audioTab == .music),
           audioCategory != AppString.all.rawValue, !categories.contains(where: { $0.0 == audioCategory }) {
            audioCategory = AppString.all.rawValue
        }
    }

    func closeAudioMode() {
        guard !audioBusy, recorder == nil else { return }
        audioSearchFocused = false
        audioSpeechDictation.cancel()
        stopAudioAudition()
        pausePlayback()
        audioMode = false
        audioTab = .home
        persist()
    }

    func chooseAudioTab(_ tab: AudioEditorTab) {
        guard !audioBusy, recorder == nil else { return }
        let destination = tab.addDestination
        guard destination != audioTab else { return }
        audioSpeechDictation.cancel()
        stopAudioAudition()
        audioSearchFocused = false
        audioTab = destination
        validateAudioCategory()
    }

    func audioBack() {
        if audioTab == .home { closeAudioMode() }
        else { chooseAudioTab(.home) }
    }

    // 음원 종류에 관계없이 추가 완료 시 새 트랙을 선택하여 타임라인으로 돌아갑니다.
    func selectAddedAudio(_ cue: AudioCue) {
        audioSearchFocused = false
        stopAudioAudition()
        audioMode = false
        audioTab = .home
        audioTimelineTool = nil
        audioSpeedDraft = nil
        audioFadeDraft = nil
        selectedTrack = .cue(cue.id)
        audioRevealTrackID = cue.id
        overlaySelection = nil; pipSelection = nil
        activeTool = .audio; inspectorOpen = true
        // 추출/복제한 트랙의 시작 위치도 바로 확인할 수 있게 합니다.
        if playhead < cue.start || playhead >= project.duration {
            updateSeekPosition(cue.start)
        } else {
            // 복제 후 또는 추출 후 기존 재생 위치가 새 트랙 밖이면 시작 위치로 이동합니다.
            if let range = audioRange(cue), playhead >= range.end { updateSeekPosition(range.start) }
        }
    }

    func leaveAudioTrackSelection() {
        guard !audioBusy else { return }
        selectedTrack = nil
        overlaySelection = nil; pipSelection = nil
        audioTimelineTool = nil; audioSpeedDraft = nil
        audioFadeDraft = nil; audioRevealTrackID = nil
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        activeTool = .trim; inspectorOpen = false
    }

    func audioPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        StickerPanelLayout.fraction(landscape ? audioLandscapePanelFraction : audioPortraitPanelFraction,
                                    available: available, landscape: landscape, translation: translation)
    }

    func setAudioPanelFraction(_ fraction: CGFloat, landscape: Bool) {
        if landscape { audioLandscapePanelFraction = Double(fraction) }
        else { audioPortraitPanelFraction = Double(fraction) }
    }



    var audioVideoPreview: some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
            effectPreviewTransport
                .disabled(recorder != nil || audioBusy)
        }
    }

    @ViewBuilder
    func audioEditorLayout(size: CGSize) -> some View {
        let landscape = isAudioCatalogPage ? catalogLandscape(size: size) : EditorAdaptiveLayout.isLandscape(size)
        let page: String? = isAudioCatalogPage ? "audio:" + audioBrowsePage : nil
        EditorResizableSplit(size: size, storedFraction: catalogSplitFraction(page, landscape: landscape),
            defaultFraction: catalogDefaultFraction(page, landscape: landscape), label: AppString.audioEditorPanelSize.rawValue,
            save: { saveCatalogSplit($0, page: page, landscape: landscape) },
            preview: AnyView(audioVideoPreview), panel: AnyView(audioModePanel), landscapeOverride: landscape, catalogPriority: page != nil)
    }

    var isAudioCatalogPage: Bool {
        audioTab == .music || audioTab == .effects || audioTab == .favorites
    }

    var audioModePanel: some View {
        VStack(spacing: 0) {
            audioAddHeader
            Rectangle().fill(AppTheme.line).frame(height: 1)
            if audioTab == .music && AudioCatalog.libraryMusic.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "music.note").font(.system(size: 30))
                    Text(AppString.noBuiltInMusicAvailable.localized).font(.system(size: 13))
                    Button { chooseAudioTab(.importFile) } label: {
                        Label(AppString.importText.localized, systemImage: "folder")
                    }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                }
                .foregroundStyle(AppTheme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(12)
            } else if isAudioCatalogPage {
                audioCollection
            } else {
                ScrollView(.vertical) {
                    audioAddContent.padding(12)
                }.tutorialTargetViewport().frame(maxHeight: .infinity).scrollDismissesKeyboard(.interactively)
            }
        }.background(AppTheme.surface)
            .foregroundStyle(AppTheme.primaryText)
            .task(id: audioPreviewPlaying) {
                guard audioPreviewPlaying else { return }
                while !Task.isCancelled, audioPreviewPlaying, !auditionScrubbing, let audition = audioPreview {
                    // 카탈로그에는 진행 시간 표시가 없으므로 재생 중 매 프레임 목록을 갱신하지 않습니다.
                    if !audition.isPlaying {
                        audioPreviewTime = audioPreviewDuration
                        audioPreviewPlaying = false
                        break
                    }
                    do { try await Task.sleep(for: .milliseconds(80)) } catch { break }
                }
            }
            .task(id: recorder != nil) {
                while !Task.isCancelled, let recording = recorder {
                    if !recording.isRecording { finishRecording(); break }
                    recordingElapsed = recording.currentTime
                    recording.updateMeters()
                    recordingLevel = min(1, max(0, pow(10, Double(recording.averagePower(forChannel: 0)) / 20)))
                    do { try await Task.sleep(for: .milliseconds(80)) } catch { break }
                }
            }
    }

    var audioAddHeader: some View {
        EditorWorkspaceHeader(title: audioTab.displayKey,
            sideWidth: audioTab == .home ? 44 : 88) {
                HStack(spacing: 0) {
                    EditorHeaderActionButton(.cancel, label: AppString.backToTimeline.rawValue, action: closeAudioMode)
                    if audioTab != .home {
                        EditorBackButton(label: AppString.backToAddAudioMenu.rawValue, action: audioBack)
                    }
                }.disabled(audioBusy || recorder != nil)
        } trailing: {
            // Reserve the same concrete width as the leading controls.
            Color.clear.accessibilityHidden(true).allowsHitTesting(false)
        }
    }

    @ViewBuilder
    var audioAddPage: some View {
        switch audioTab {
        case .home: audioAddHome
        case .music, .effects, .favorites: EmptyView()
        case .record: audioRecordPanel
        case .importFile, .extract: audioImportPanel
        case .speech:
            AudioSpeechGenerationPanel(dictation: audioSpeechDictation, audition: audioSpeechAudition,
                busy: audioBusy, prepareAudio: prepareAudioSpeechInteraction,
                restoreAudio: restoreAudioAfterSpeechDictation, onGenerate: generateStandaloneSpeech)
        }
    }

    var audioAddContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            audioAddPage
            if audioBusy && !isAudioCatalogPage && audioTab != .speech {
                EditorProgressStatus(title: AppString.preparingAudio.rawValue).frame(maxWidth: .infinity)
            }
        }
    }

    var audioAddHome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AppString.whatSoundWouldYouLikeToAdd.localized)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(AudioEditorTab.sources, id: \.rawValue) { tab in
                    audioSourceCard(tab)
                }
            }
            Text(AppString.afterAddingAudioAdjustItsLengthAndVolumeDirectlyOnTheTimeline.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }
    }

    func audioSourceCard(_ tab: AudioEditorTab) -> some View {
        Button { chooseAudioTab(tab) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: tab.icon).font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(AppTheme.accent).frame(height: 27)
                Text(tab.titleKey.localized).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.primaryText)
                Text(FrameLocalization.text(tab.subtitle)).font(.system(size: 10))
                    .foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(audioBusy)
        .accessibilityLabel(tab.titleKey.localized + ", " + FrameLocalization.text(tab.subtitle))
        .tutorialHighlight((tutorialStep == .noise || tutorialTip == .audio) && tab == .importFile && !audioBusy)
    }

    func audioIDs(_ value: String) -> [String] { value.split(separator: "|").map(String.init).map(AudioCatalog.canonicalID) }

    func toggleAudioFavorite(_ id: String) {
        var ids = audioIDs(audioFavorites)
        if ids.contains(id) { ids.removeAll { $0 == id } }
        else { ids.insert(id, at: 0) }
        audioFavorites = ids.joined(separator: "|")
    }

    func recordAudioRecent(_ id: String) {
        audioRecent = ([id] + audioIDs(audioRecent).filter { $0 != id }).prefix(30).joined(separator: "|")
    }

    var audioCollection: some View { makeAudioCollection() }

    @inline(never)
    private func makeAudioCollection() -> AnyView {
        let kind: AudioCatalogEntry.Kind? = audioTab == .music ? .music : audioTab == .effects ? .effect : nil
        let categories = [AppString.all.rawValue] + (audioTab == .music ? AudioCatalog.musicCategories.map { $0.0 } :
                                     audioTab == .effects ? AudioCatalog.soundCategories.map { $0.0 } : [])
        let ids: [String]? = audioTab == .favorites ? audioIDs(browseMemory.audioFavoritesScope == AppString.favorites.rawValue ? audioFavorites : audioRecent) : nil
        let entries = AudioCatalog.filtered(kind: kind, category: audioCategory, search: audioSearch, ids: ids)
        let key = EditorBrowseKey(page: "audio:" + audioBrowsePage, category: audioCategory, search: audioSearch)
        let header = audioCatalogHeader(categories: categories)
        return AnyView(VStack(spacing: 0) {
            header
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if entries.isEmpty {
                        EditorCatalogEmptyState(title: audioTab == .favorites && audioSearch.isEmpty ? .noSavedAudioYet : .noResults,
                            icon: audioTab == .favorites && audioSearch.isEmpty ? "star" : "magnifyingglass",
                            clear: { audioSearch = "" }, canClear: !audioSearch.isEmpty)
                    }
                    ForEach(entries) { entry in
                        VStack(spacing: 0) {
                            audioCatalogTile(entry)
                            Rectangle().fill(AppTheme.line).frame(height: 1)
                        }.id(entry.id)
                    }
                }.padding(.horizontal, EditorCatalogMetrics.inset).padding(.vertical, 4)
                    .background(EditorAudioCatalogScrollBridge(memory: browseMemory, key: key))
            }.frame(maxHeight: .infinity).scrollDismissesKeyboard(.interactively).clipped()
                .accessibilityIdentifier("editor.audio.catalog")
        })
    }

    @inline(never)
    private func audioCatalogCategories(_ categories: [String]) -> AnyView {
        if audioTab == .favorites {
            return AnyView(ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    EditorCatalogCategory(title: AppString.favorites.localized, selected: browseMemory.audioFavoritesScope == AppString.favorites.rawValue) {
                        browseMemory.audioFavoritesScope = AppString.favorites.rawValue
                    }
                    EditorCatalogCategory(title: AppString.recentlyUsed.localized, selected: browseMemory.audioFavoritesScope == AppString.recentlyUsed.rawValue) {
                        browseMemory.audioFavoritesScope = AppString.recentlyUsed.rawValue
                    }
                }
            })
        }
        return AnyView(ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(categories, id: \.self) { category in
                    EditorCatalogCategory(title: AudioCatalog.categoryTitle(category, language: editorLocale.identifier), selected: audioCategory == category) {
                        audioCategory = category
                    }.id(category)
                }
            }.scrollTargetLayout()
        }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "audio.categories:" + audioBrowsePage), anchor: .leading))
    }

    @inline(never)
    private func audioCatalogHeader(categories: [String]) -> AnyView {
        let page = audioBrowsePage
        let searching = browseMemory.audioFilter(for: page).searchVisible
        return AnyView(EditorCatalogBar(searching: searching, categories: audioCatalogCategories(categories),
            searchField: AnyView(HStack(spacing: 6) {
                TextField(AppString.searchTitleOrMood.localized, text: audioSearchBinding(for: page))
                    .font(.subheadline).focused($audioSearchFocused).submitLabel(.search)
                    .onSubmit { audioSearchFocused = false }
                if !audioSearch.isEmpty {
                    Button { audioSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(AppString.clearAudioSearch.localized)
                }
            }.padding(.leading, 10).frame(minHeight: 44)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))),
            searchAction: {
                var filter = browseMemory.audioFilter(for: page)
                filter.searchVisible.toggle()
                if !filter.searchVisible { filter.query = "" }
                browseMemory.audio[page] = filter
                audioSearchFocused = filter.searchVisible
            }, searchTitle: AppString.search.rawValue, expanded: catalogExpanded("audio:" + page),
            expandAction: { toggleCatalogExpansion("audio:" + page) }, runtimeAppearance: catalogRuntimeAppearance))
    }

    func audioCatalogTile(_ entry: AudioCatalogEntry) -> some View {
        let active = auditionEntry?.id == entry.id
        let selected = active || browseMemory.audioSelection[audioBrowsePage] == entry.id
        let favorite = audioIDs(audioFavorites).contains(entry.id)
        let duration = entry.kind == .music ? entry.duration.timeLabel : AppString.valueS_ea3f2f.format( entry.duration)
        let title = entry.displayTitle(language: editorLocale.identifier)
        let subtitle = duration
        return HStack(spacing: 6) {
            Button { browseMemory.audioSelection[audioBrowsePage] = entry.id; playAudioAudition(entry) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(AppTheme.accent.opacity(active ? 0.20 : 0.08))
                    if audioAssetLoading == entry.id {
                        ProgressView().tint(AppTheme.accent)
                    } else {
                        Image(systemName: active && audioPreviewPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    }
                }.frame(width: 44, height: 44)
            }.buttonStyle(.plain).disabled(audioBusy || recorder != nil)
                .accessibilityLabel(FrameLocalization.format(active && audioPreviewPlaying ? AppString.pauseValue.rawValue : AppString.previewValue.rawValue, title))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(verbatim: subtitle)
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            EditorCatalogFavoriteButton(favorite: favorite) { toggleAudioFavorite(entry.id) }
            Button { browseMemory.audioSelection[audioBrowsePage] = entry.id; audioSearchFocused = false; insertAudioAsset(entry) } label: {
                Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
                    .frame(width: 32, height: 32).foregroundStyle(AppTheme.accentForeground)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 8))
                    .frame(width: 44, height: 44)
            }.buttonStyle(.plain).disabled(audioBusy || recorder != nil || project.duration <= 0)
                .accessibilityLabel(AppString.addValueToTimeline.format( title))
        }.frame(minHeight: 44).padding(.horizontal, 3).padding(.vertical, 2)
            .modifier(EditorCatalogCardChrome(selected: selected, flat: true))
    }

    func stopAudioAudition() {
        if audioSpeechAudition.playing { audioSpeechAudition.stop() }
        auditionScrubbing = false
        auditionResumeOnScrubEnd = false
        audioPreview?.stop(); audioPreview = nil
        auditionEntry = nil; auditionURL = nil; audioPreviewPlaying = false; audioPreviewTime = 0; audioPreviewDuration = 0
    }

    func playAudioAudition(_ entry: AudioCatalogEntry) {
        guard audioMode, !audioBusy, recorder == nil else { return }
        pausePlayback()
        if auditionEntry?.id == entry.id, let preview = audioPreview {
            if auditionScrubbing { return }
            if audioPreviewPlaying {
                preview.pause(); audioPreviewTime = preview.currentTime; audioPreviewPlaying = false
            } else {
                do { try configurePlaybackAudio() } catch { importError = error.localizedDescription; return }
                if audioPreviewTime >= preview.duration - 0.01 { preview.currentTime = 0 }
                audioPreviewTime = preview.currentTime
                audioPreviewPlaying = preview.play()
            }
            return
        }
        stopAudioAudition()
        audioAssetLoading = entry.id
        let projectID = project.id
        Task {
            defer { audioAssetLoading = nil }
            do {
                let url = try await library.prepareAudioAudition(entry, projectID: projectID)
                guard audioMode, project.id == projectID, scenePhase == .active, !showFullPreview else { return }
                pausePlayback()
                try configurePlaybackAudio()
                let preview = try AVAudioPlayer(contentsOf: url)
                preview.prepareToPlay()
                guard preview.play() else { throw ProjectError.cannotReadSelectedMedia }
                audioPreview = preview; auditionEntry = entry; auditionURL = url
                audioPreviewDuration = preview.duration; audioPreviewTime = 0; audioPreviewPlaying = true
            } catch { importError = error.localizedDescription }
        }
    }

    func insertAudioAsset(_ entry: AudioCatalogEntry) {
        guard audioMode, !audioBusy, recorder == nil, project.duration > 0 else { return }
        pausePlayback(); stopAudioAudition()
        let start = audioAddStart, projectID = project.id
        audioAssetLoading = entry.id
        Task {
            defer { audioAssetLoading = nil }
            do {
                let file = try await library.prepareBuiltInAudio(entry, projectID: projectID)
                await prepareCueMetadata(file, projectID: projectID)
                guard audioMode, project.id == projectID, scenePhase == .active else { return }
                // 원본 길이는 기존 음원과 동일합니다. 실제 소스 범위는 로드한 메타데이터를 따릅니다.
                recordAudioRecent(entry.id)
                let label = entry.displayTitle(language: editorLocale.identifier)
                addCue(AudioCue(file: file, label: label, start: start,
                                volume: entry.kind == .music ? 0.25 : 1,
                                kind: entry.kind == .music ? "music" : "effect"))
                if playhead >= project.duration { seek(to: start) }
            } catch { importError = error.localizedDescription }
        }
    }

    func audioRange(_ cue: AudioCue) -> AudioEditorRange? {
        AudioEditorRange.make(cue: cue, sourceEnd: audioSourceEnds[cue.file], sourceBeginning: audioSourceStarts[cue.file] ?? 0,
                              projectDuration: project.duration)
    }

    var audioLaneSpans: [AudioLaneSpan] {
        editorAudioCues.compactMap { cue in
            guard let range = audioRange(cue) else { return nil }
            return AudioLaneSpan(id: cue.id, laneID: cue.laneID, start: range.start, end: range.end)
        }
    }

    func audioLaneBounds(_ cue: AudioCue, range: AudioEditorRange) -> ClosedRange<Double>? {
        guard !editorAudioCues.contains(where: {
            $0.laneID == cue.laneID && $0.id != cue.id && $0.start < project.duration &&
            audioSourceEnds[$0.file] == nil && $0.length == nil
        }) else { return nil }
        return AudioLaneLayout.bounds(for: AudioLaneSpan(id: cue.id, laneID: cue.laneID, start: range.start, end: range.end),
                               in: audioLaneSpans, duration: project.duration)
    }

    func normalizedAudioCue(_ cue: AudioCue, range: AudioEditorRange) -> AudioCue {
        var result = cue
        result.start = range.start
        result.sourceStart = range.sourceStart
        result.length = range.sourceLength
        return result
    }

    // 공통 툴바 위에 작은 컨트롤을 쌓지 않고 전용 설정 화면으로 교체합니다.
    @inline(never)
    func audioDetailEditorLayout(size: CGSize, cue: AudioCue, tool: AudioEditTool) -> AnyView {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        let previewContent = audioDetailPreview(cue, tool: tool)
        let panelContent = audioDetailPanel(cue, tool: tool)
        return AnyView(EditorResizableSplit(size: size,
            storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: AppString.audioDetailWorkspace.rawValue,
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: previewContent, panel: panelContent))
    }

    @inline(never)
    private func audioDetailPreview(_ cue: AudioCue, tool: AudioEditTool) -> AnyView {
        let video = audioDetailVideo()
        let transport = audioDetailTransport()
        var strip: AnyView?
        if tool != .keyframe, let range = audioRange(cue) {
            strip = audioKeyframeTimeStrip(range, times: [])
        }
        return AnyView(VStack(spacing: 0) {
            video.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let strip { strip }
            transport
        })
    }

    @inline(never)
    private func audioDetailVideo() -> AnyView { AnyView(preview) }

    @inline(never)
    private func audioDetailTransport() -> AnyView { AnyView(playbackControls(showKeyframe: false)) }

    @inline(never)
    private func audioDetailSummary(_ cue: AudioCue) -> AnyView {
        let current = (audioKeyframeDraft?.id == cue.id ? audioKeyframeDraft : nil) ?? cue
        let range = audioRange(current)
        return AnyView(VStack(spacing:4) {
            if let range {
                HStack {
                    Label(AppString.start.localized,systemImage:"arrow.right.to.line")
                    Text(verbatim:range.start.timeLabel).monospacedDigit()
                    Spacer(minLength:4)
                    Text(AppString.duration.localized)
                    Text(verbatim:range.duration.timeLabel).monospacedDigit()
                }
                HStack {
                    Text(AppString.time.localized)
                    Text(verbatim:(range.fraction(at:playhead)*range.duration).timeLabel).monospacedDigit()
                    Spacer(minLength:4)
                    Text(AppString.volume.localized)
                    Text(verbatim:current.muted == true ? AppString.muted.localized : AudioWaveformGain(cue:current,range:range,muted:current.muted == true).level(at:range.fraction(at:playhead)).formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                }
            } else { Label(AppString.loadingWaveform.localized,systemImage:"waveform") }
        }.font(.caption).foregroundStyle(AppTheme.secondaryText).padding(8)
            .frame(maxWidth:.infinity).background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8)).padding(.horizontal,8))
    }

    @inline(never)
    private func audioDetailHeader(_ cue: AudioCue, tool: AudioEditTool) -> AnyView {
        AnyView(EditorWorkspaceHeader(title: tool.displayKey,
                                  subtitle: cue.displayLabel(language: editorLocale.identifier), subtitleVerbatim: true) {
                if tool == .keyframe || tool == .speed {
                    EditorHeaderActionButton(.cancel, label: AppString.cancelAudioChanges.rawValue) {
                        closeAudioDetail(cue)
                    }
                } else {
                    EditorBackButton(label: AppString.back_2df068.rawValue) {
                        closeAudioDetail(cue)
                    }
                }
            } trailing: {
                EditorHeaderActionButton(.confirm, label: AppString.finishAudioEditing.rawValue) { confirmAudioDetail(cue, tool: tool) }
                    .disabled(tool == .speed && !canConfirmAudioSpeed(cue))
            })
    }

    @inline(never)
    private func audioDetailVolumeScope(_ cue: AudioCue) -> AnyView {
        AnyView(
                HStack(spacing: 8) {
                    Text(verbatim: audioVolumeApplyAll ? (project.isLinkedOriginalAudio(cue.id) ? AppString.allLinkedMainVideoOriginalAudioExceptLockedClips.localized : AppString.allClipsOnTheSameAudioTrackExceptLockedClips.localized) : AppString.applyToCurrentClipOnly.localized)
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                    Spacer(minLength: 0)
                    AllClipsScopeButton(isOn: audioVolumeApplyAll) { audioVolumeApplyAll.toggle() }
                }.editorApplyScopeRow()
                    .disabled(audioBusy || cue.locked == true))
    }

    // QA-70과 동일하게 실제 활성 도구만 독립된 반환 경계에서 구성합니다.
    @inline(never)
    func audioDetailPanel(_ cue: AudioCue, tool: AudioEditTool) -> AnyView {
        let header = audioDetailHeader(cue, tool: tool)
        let summary = audioDetailSummary(cue)
        let reset = audioDetailResetContent(cue, tool: tool)
        let scope = tool == .volume ? audioDetailVolumeScope(cue) : nil
        let history = tool == .keyframe ? audioKeyframeHistoryButtons(cue) : nil
        let controls = tool == .keyframe ? audioKeyframeControls(cue) : audioNonKeyframeControls(cue, tool: tool)
        let panel = AnyView(VStack(spacing: 0) {
            header
            if let scope { scope }
            if let history { history }
            summary
            reset
            Divider()
            ScrollView(.vertical, showsIndicators: true) {
                controls.disabled(audioBusy || cue.locked == true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).id(tool)
            }.frame(maxHeight: .infinity)
        }.background(AppTheme.surface))
        return AnyView(panel.alert(AppString.editAudio.localized, isPresented: Binding(
                get: { audioEditMessage != nil && !showTimelineManager },
                set: { if !$0 && !showTimelineManager { audioEditMessage = nil } }
            )) {
                Button(AppString.ok.localized, role: .cancel) { audioEditMessage = nil }
            } message: {
                Text(FrameLocalization.text(audioEditMessage ?? ""))
            })
    }

    @inline(never)
    private func audioDetailResetContent(_ cue: AudioCue, tool: AudioEditTool) -> AnyView {
        AnyView(audioDetailResetRow(cue, tool: tool).disabled(audioBusy || cue.locked == true))
    }

    @inline(never)
    private func audioNonKeyframeControls(_ cue: AudioCue, tool: AudioEditTool) -> AnyView {
        AnyView(audioCueControls(cue, tool: tool))
    }

    func closeAudioDetail(_ cue: AudioCue) {
        let needsRefresh = audioKeyframeDraft != nil || audioSoloPreviewCueID != nil
        audioSoloPreviewCueID = nil; fadeAuditionRange = nil
        audioKeyframeDraft = nil
        audioKeyframeHistory = .init()
        audioVolumeApplyAll = false
        audioFadeDraft = nil
        audioSpeedDraft = nil
        audioTimelineTool = nil
        audioRevealTrackID = cue.id
        if needsRefresh { refreshPreview() }
    }

    func audioSpeedMaximumDuration(_ cue: AudioCue) -> Double {
        guard let range = audioRange(cue), let gap = audioLaneBounds(cue, range: range) else { return 0 }
        return max(0, gap.upperBound - range.start)
    }

    func canConfirmAudioSpeed(_ cue: AudioCue) -> Bool {
        guard !audioBusy, cue.locked != true, let draft = audioSpeedDraft, let range = audioRange(cue),
              draft.matches(cue: cue, range: range) else { return false }
        return draft.fits(maximumDuration: audioSpeedMaximumDuration(cue))
    }

    func confirmAudioDetail(_ cue: AudioCue, tool: AudioEditTool) {
        if tool == .keyframe, let draft = audioKeyframeDraft, draft.id == cue.id {
            guard !audioBusy, cue.locked != true else { return }
            if draft.volumePoints != cue.volumePoints || draft.balancePoints != cue.balancePoints {
                pushUndo()
                var changed = cue
                changed.volumePoints = draft.volumePoints
                changed.balancePoints = draft.balancePoints
                project.storeAudioCueSettings(changed)
                persist()
            }
        }
        if tool == .speed {
            guard canConfirmAudioSpeed(cue), let draft = audioSpeedDraft else { return }
            if draft.hasChanges && !changeAudioSpeed(cue, to: draft.rate) {
                audioEditMessage = AppString.theClipPositionOrLengthChangedCheckAgain.rawValue
                return
            }
        }
        closeAudioDetail(cue)
    }

    func audioTimelinePanel(_ cue: AudioCue) -> some View {
        EditorSingleRowActions(back: returnToGeneralToolsKeepingSelection, memory: browseMemory, scope: EditorBrowseMemory.trackToolScope("audio",id:cue.id)) {
            audioQuickActions(cue)
        }.background(AppTheme.background)
        .accessibilityHint(cue.locked == true ? AppString.unlockItInTheTimelineTrackMenu.localized
            : cue.kind == "original" ? AppString.moveSplitChangeSpeedWithVideo.localized
            : AppString.holdAndDragClipsSidewaysToMoveDragEndHandlesToTrim.localized)
            .alert(AppString.editAudio.localized, isPresented: Binding(
                get: { audioEditMessage != nil && !showTimelineManager },
                set: { if !$0 && !showTimelineManager { audioEditMessage = nil } }
            )) {
                Button(AppString.ok.localized, role: .cancel) { audioEditMessage = nil }
            } message: {
                Text(FrameLocalization.text(audioEditMessage ?? ""))
            }
    }

    func audioTrackHeader(_ title: String, subtitle: String) -> some View {
        EditorTrackPanelHeader(title: title, subtitle: FrameLocalization.text(subtitle), back: leaveAudioTrackSelection) {
            EmptyView()
        }.disabled(audioBusy)
    }

    func toggleAudioTimelineTool(_ tool: AudioEditTool) {
        // 중복 진입이나 선택이 바뀐 직후의 호출로 기존 키 초안을 덮어쓰지 않습니다.
        if tool == .keyframe {
            guard !audioBusy, let cue = selectedAudioCue, cue.locked != true else { return }
            if audioTimelineTool == .keyframe, audioKeyframeDraft?.id == cue.id { return }
        }
        pausePlayback()
        audioSpeedDraft = nil
        audioFadeDraft = nil
        if tool == .speed, let cue = selectedAudioCue {
            guard !project.isLinkedOriginalAudio(cue.id) else { return }
            guard let range = audioRange(cue) else {
                audioEditMessage = AppString.speedCanBeChangedOnceAudioDurationIsLoaded.rawValue
                return
            }
            audioSpeedDraft = AudioSpeedDraft(cue: cue, range: range)
        }
        audioVolumeApplyAll = false
        audioKeyframeDraft = tool == .keyframe ? selectedAudioCue : nil
        audioKeyframeHistory = .init()
        audioKeyframeAutoAdd = true
        audioTimelineTool = tool
        audioRevealTrackID = selectedAudioCue?.id
    }

    func audioQuickActions(_ cue: AudioCue) -> some View {
        let locked = cue.locked == true
        let linked = project.isLinkedOriginalAudio(cue.id)
        return HStack(spacing: EditorToolbarMetrics.spacing) {
            ForEach(toolOrder.items(.audio)) { item in
                orderedAudioAction(item.command, cue: cue, locked: locked, linked: linked)
            }
        }
    }

    @ViewBuilder
    private func orderedAudioAction(_ command: EditorToolbarCommand, cue: AudioCue, locked: Bool, linked: Bool) -> some View {
        switch command {
        case .extra(.splitAudio):
            audioQuickButton(AppString.split.rawValue, icon: "scissors") { splitAudioCue(cue) }
                .disabled(linked || locked || audioBusy || !canSplitAudio(cue))
                .accessibilityHint(linked ? AppString.splitLinkedOriginalAudioInTheVideoTrack.localized : AppString.splitWhenThePlayheadIsInsideTheAudioTrack.localized)
        case .extra(.speedAudio):
            audioQuickButton(AppString.speed.rawValue, icon: "speedometer") { toggleAudioTimelineTool(.speed) }
                .disabled(linked || locked || audioBusy)
        case .extra(.volumeAudio):
            audioQuickButton(AppString.volume.rawValue, icon: "speaker.wave.2") { toggleAudioTimelineTool(.volume) }
                .disabled(locked || audioBusy)
        case .extra(.fadeAudio):
            audioQuickButton(AppString.fade.rawValue, icon: "waveform.path") { toggleAudioTimelineTool(.fade) }
                .disabled(locked || audioBusy)
        case .extra(.duplicate):
            audioQuickButton(AppString.duplicate.rawValue, icon: "plus.square.on.square") { duplicateAudioCue(cue) }
                .disabled(linked || locked || audioBusy)
                .accessibilityHint(linked ? AppString.detachOriginalAudioBeforeDuplicating.localized : AppString.duplicatesDirectlyAfterTheSelectedAudioOnTheSameTrackMovingO_ea01c6.localized)
        case .extra(.unlink):
            if linked {
                audioQuickButton(AppString.unlink.rawValue, icon: "link", selected: true) { detachOriginalAudio(cue) }
                    .disabled(locked || audioBusy)
            }
        case .extra(.relink):
            if !linked, cue.compoundAudioSourceIDs != nil {
                audioQuickButton(AppString.relink.rawValue, icon: "link.badge.plus") { compoundAudioReconnect = cue }
                    .disabled(locked || audioBusy || !project.canReconnectCompoundAudio(cue))
            } else if !linked, let owner = project.detachedOriginalOwner(for: cue) {
                audioQuickButton(AppString.relink.rawValue, icon: "link.badge.plus") { requestOriginalAudioReconnect(clipID: owner, preferredCueID: cue.id) }
                    .disabled(locked || audioBusy || project.detachedOriginalAudio(for: owner).contains(where: { $0.locked == true }))
            }
        case .extra(.voiceNoise):
            if !linked {
                audioQuickButton(AppString.voiceNoise.rawValue, icon: "mic") { toggleAudioTimelineTool(.voice) }
                    .disabled(locked || audioBusy)
            }
        case .extra(.delete):
            audioQuickButton(AppString.delete.rawValue, icon: "trash", destructive: true) { deleteAudioCue(cue) }
                .disabled(locked || audioBusy)
        default: EmptyView()
        }
    }

    func audioQuickLabel(_ title: String, icon: String, selected: Bool = false, destructive: Bool = false) -> some View {
        EditorActionTile(title: title, icon: icon, emphasized: selected, destructive: destructive)
    }

    func audioQuickButton(_ title: String, icon: String, selected: Bool = false, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            audioQuickLabel(title, icon: icon, selected: selected, destructive: destructive)
        }.buttonStyle(.plain).frame(maxWidth: .infinity)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .tutorialHighlight(tutorialActionTarget(title))
    }

    func audioLegacyTimelinePanel(_ file: String) -> some View {
        VStack(spacing: 4) {
            audioTrackHeader(AppString.backgroundMusic.rawValue, subtitle: AppString.legacyAudio.rawValue)
            ScrollView(.vertical) { audioLegacyMusicPanel(file).padding(6) }.frame(maxHeight: 166)
        }.padding(.horizontal, 8).padding(.vertical, 4).background(AppTheme.background)
    }

    func audioProjectWaveform(file: String, title: String, range: AudioEditorRange) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(FrameLocalization.text(title), systemImage: "waveform").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(verbatim: range.duration.timeLabel).font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
            }
            AudioWaveformScrubber(url: library.projectFile(file, projectID: project.id),
                                  sourceStart: range.sourceStart, sourceLength: range.sourceLength,
                                  progress: range.fraction(at: playhead), seek: { fraction in
                stopAudioAudition(); seek(to: range.time(at: fraction))
            }).disabled(audioBusy || recorder != nil)
            HStack {
                Text(verbatim: range.start.timeLabel)
                Spacer()
                Button {
                    stopAudioAudition()
                    if !wantsPlayback && (playhead < range.start || playhead >= range.end) { seek(to: range.start) }
                    togglePlayback()
                } label: {
                    Image(systemName: wantsPlayback ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 28)).foregroundStyle(AppTheme.accent)
                }.disabled(previewLoading || audioBusy || recorder != nil)
                    .accessibilityLabel(wantsPlayback ? AppString.pauseProject.localized : AppString.listenInProject.localized)
                Spacer()
                Text(verbatim: range.end.timeLabel)
            }.font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
        }.padding(10).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
    }

    @ViewBuilder
    func audioDetailResetRow(_ cue: AudioCue, tool: AudioEditTool) -> some View {
        switch tool {
        case .volume:
            EditorResetRow { applyAudioClipVolume(cue, value: 1) }
        case .fade:
            if audioRange(cue) != nil {
                EditorResetRow {
                    audioFadeDraft = nil
                    updateAudioCue(cue.id) {
                        $0.fadeInDuration = nil; $0.fadeOutDuration = nil
                        $0.fadeInCurve = nil; $0.fadeOutCurve = nil
                    }
                }
            }
        case .speed:
            if audioSpeedDraft != nil { EditorResetRow { audioSpeedDraft?.selectRate(1) } }
        default: EmptyView()
        }
    }

    func waveformDisplayCue(_ cue: AudioCue?) -> AudioCue? {
        guard let cue else {
            return AudioCue(file: project.musicFile ?? "", label: AppString.backgroundMusic.rawValue,
                            start: project.musicStart ?? 0, volume: 0.25, kind: "music")
        }
        if project.isLinkedOriginalAudio(cue.id),
           let clip = project.clips.first(where: { $0.id == cue.id }), compoundInternalGroup == nil {
            return clip.applyingCompoundGain(to: cue)
        }
        return cue
    }

    @ViewBuilder
    @inline(never)
    func audioCueControls(_ cue: AudioCue, tool: AudioEditTool) -> some View {
        switch tool {
        case .volume:
            VStack(alignment: .leading, spacing: 12) {
                if waveformDisplayEnabled, let range = audioRange(cue) {
                    let gain = AudioWaveformGain(cue: waveformDisplayCue(cue), range: range, muted: isTrackHidden(.cue(cue.id)))
                    AudioWaveformView(url: library.projectFile(cue.file, projectID: project.id),
                        sourceStart: range.sourceStart, sourceLength: range.sourceLength,
                        showsStatus: true, tint: AppTheme.audio, gain: gain.level, showsOriginalWithGain: false)
                        .frame(height: 48)
                }
                AudioValueSlider(title: AppString.clipVolume.rawValue, value: Double(cue.volume), bounds: 0...1, step: 0.01,
                                 format: { "\(Int(($0 * 100).rounded()))%" }, showReset: false) { value in
                    applyAudioClipVolume(cue, value: value)
                }
                HStack(spacing: 6) {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { percent in
                        textSegment("\(percent)%", selected: abs(Double(cue.volume) - Double(percent) / 100) < 0.005) {
                            applyAudioClipVolume(cue, value: Double(percent) / 100)
                        }
                    }
                }
                if cue.kind == "music" {
                    Toggle(AppString.autoDucking.localized, isOn: Binding(
                        get: { project.audioCue(id: cue.id)?.duckUnderVoice == true },
                        set: { enabled in updateAudioCue(cue.id) { $0.duckUnderVoice = enabled } }
                    )).tint(AppTheme.accent)
                    Text(AppString.automaticallyLowersThisMusicsVolumeWhileNarrationPlays.localized)
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
            }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
        case .fade:
            if let range = audioRange(cue) {
                let fades = cue.fadeDurations(for: range.duration)
                AudioFadeSettings(range: range,
                    url: library.projectFile(cue.file, projectID: project.id), playhead: playhead,
                    fadeIn: fades.0, fadeOut: fades.1, inCurve: cue.fadeInCurve ?? .linear,
                    outCurve: cue.fadeOutCurve ?? .linear, solo: audioSoloPreviewCueID == cue.id,
                    playbackReady: !previewLoading && previewError == nil,
                    seek: { seek(to: $0) }, audition: { playFadeRegion(cue, leading: $0) },
                    toggleSolo: {
                        audioSoloPreviewCueID = audioSoloPreviewCueID == cue.id ? nil : cue.id
                        refreshPreview()
                    }, preview: { incoming, outgoing in
                        if wantsPlayback { pausePlayback() }
                        audioFadeDraft = (cue.id, incoming, outgoing)
                    }, commit: { incoming, outgoing, inCurve, outCurve in
                        audioFadeDraft = nil
                        updateAudioCue(cue.id) {
                            $0.fadeInDuration = incoming > 0 ? incoming : nil
                            $0.fadeOutDuration = outgoing > 0 ? outgoing : nil
                            $0.fadeInCurve = inCurve == .linear ? nil : inCurve
                            $0.fadeOutCurve = outCurve == .linear ? nil : outCurve
                        }
                    }).onDisappear { if audioFadeDraft?.id == cue.id { audioFadeDraft = nil } }
            } else {
                Text(AppString.youCanAdjustAfterTheAudioDurationLoads.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        case .speed:
            if let draft = audioSpeedDraft, let range = audioRange(cue) {
                if draft.matches(cue: cue, range: range) {
                    AudioSpeedSettings(draft: draft, maximumDuration: audioSpeedMaximumDuration(cue)) { value in
                        audioSpeedDraft?.selectRate(value)
                    }
                } else {
                    Text(AppString.theAudioRangeHasChangedReopenSpeedSettings.localized)
                        .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                }
            } else {
                Text(AppString.youCanAdjustAfterTheAudioDurationLoads.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        case .voice:
            VStack(alignment: .leading, spacing: 10) {
                Text(AppString.voiceChanger.localized).font(.system(size: 12, weight: .semibold))
                audioChoiceRow([(AppString.lower8.rawValue, -8), (AppString.lower4.rawValue, -4), (AppString.original.rawValue, 0), (AppString.higher4.rawValue, 4), (AppString.higher8.rawValue, 8)],
                               current: cue.pitchSemitones ?? 0) { applyPitch(to: cue, semitones: $0) }.disabled(cue.neuralSpeechMode != nil)
                Text(AppString.reduceNoise.localized).font(.system(size: 12, weight: .semibold))
                audioChoiceRow([(AppString.turnOff.rawValue, 0), (AppString.weak_04e36f.rawValue, 0.35), (AppString.normal_666599.rawValue, 0.65), (AppString.strong_779b81.rawValue, 1)],
                               current: cue.noiseReduction ?? 0) { applyNoiseReduction(to: cue, amount: $0) }.disabled(cue.neuralSpeechMode != nil)
                Divider()
                Button {
                    applyNeuralSpeech(to: cue, residual: false)
                } label: {
                    Label(AppString.p1AINoise.localized, systemImage: cue.neuralSpeechMode == "speech" ? "checkmark.circle.fill" : "waveform.badge.minus")
                }.buttonStyle(.bordered).tutorialHighlight(tutorialActionTarget(AppString.p1AINoise.rawValue))
                Button {
                    applyNeuralSpeech(to: cue, residual: true)
                } label: {
                    Label(AppString.p1SpeechResidual.localized, systemImage: cue.neuralSpeechMode == "residual" ? "checkmark.circle.fill" : "waveform")
                }.buttonStyle(.bordered)
                if cue.neuralSpeechMode == nil && cue.pitchOriginalFile == nil && cue.multicamReferenceID == nil {
                    Button(AppString.p1SpeechPair.localized) { separateSpeechPair(cue) }.buttonStyle(.bordered)
                }
                if cue.neuralSpeechMode != nil {
                    Button(AppString.reset.localized) { resetNeuralSpeech(cue) }.buttonStyle(.bordered)
                }
                Text(AppString.existingOfflineAudioProcessingThatPreservesTheOriginal.localized).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
            }
        case .keyframe: audioKeyframeControls(cue)
        }
    }

    func audioChoiceRow(_ options: [(String, Double)], current: Double, action: @escaping (Double) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(options, id: \.0) { label, value in
                    Button { action(value) } label: {
                        Text(FrameLocalization.text(label)).font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).frame(height: 38)
                            .foregroundStyle(abs(current - value) < 0.001 ? AppTheme.accent : AppTheme.secondaryText)
                            .background(abs(current - value) < 0.001 ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                                        in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    func playFadeRegion(_ cue: AudioCue, leading: Bool) {
        guard !previewLoading, previewError == nil, let range = audioRange(cue), range.duration > 0 else { return }
        let fades = cue.fadeEnvelope(for: range.duration)
        let length = min(range.duration, max(1, (leading ? fades.incoming : fades.outgoing) + 0.75))
        pausePlayback()
        let scope: ClosedRange<Double> = leading ? (range.start...(range.start+length)) : ((range.end-length)...range.end)
        fadeAuditionRange = scope
        playhead = scope.lowerBound
        togglePlayback()
    }

    func updateAudioCue(_ id: UUID, allowLocked: Bool = false, refresh: Bool = true, _ change: (inout AudioCue) -> Void) {
        guard !audioBusy, var cue = audioCue(id: id), allowLocked || cue.locked != true else { return }
        let previous = cue
        change(&cue)
        guard cue != previous else { return }
        pushUndo(); project.storeAudioCueSettings(cue); persist()
        if refresh { refreshPreview() }
    }

    func canSplitAudio(_ cue: AudioCue) -> Bool {
        guard !project.isLinkedOriginalAudio(cue.id), let range = audioRange(cue), let sourceEnd = audioSourceEnds[cue.file] else { return false }
        let normalized = normalizedAudioCue(cue, range: range)
        return playhead > range.start + 0.05 && playhead < range.end - 0.05 &&
            normalized.split(at: playhead, sourceEnd: sourceEnd) != nil
    }

    func splitAudioCue(_ cue: AudioCue) {
        guard !audioBusy, cue.locked != true, canSplitAudio(cue), let range = audioRange(cue),
              let end = audioSourceEnds[cue.file],
              let (left, right) = normalizedAudioCue(cue, range: range).split(at: playhead, sourceEnd: end),
              let index = project.cues?.firstIndex(where: { $0.id == cue.id }) else { return }
        pausePlayback(); pushUndo()
        project.cues?.replaceSubrange(index...index, with: [left, right])
        // 두 클립은 동일한 트랙 키를 사용하므로 행 순서와 스크롤 위치를 유지합니다.
        selectedTrack = .cue(right.id)
        audioTimelineTool = nil; audioSpeedDraft = nil
        persist(); refreshPreview()
    }

    func duplicateAudioCue(_ cue: AudioCue) {
        guard !audioBusy, !project.isLinkedOriginalAudio(cue.id), cue.locked != true else { return }
        guard let range = audioRange(cue) else {
            audioEditMessage = AppString.audioCanBeDuplicatedAfterItsDurationLoads.rawValue
            return
        }
        guard audioLaneBounds(cue, range: range) != nil else {
            audioEditMessage = AppString.clipsOnTheSameTrackHaveInvalidOrOverlappingRanges.rawValue
            return
        }
        let result = AudioLaneLayout.duplicate(cue, range: range, in: project.cues ?? [],
                                               spans: audioLaneSpans, duration: project.duration)
        switch result {
        case .failure(let error):
            audioEditMessage = error.message
        case .success(let insertion):
            // 복제와 후속 클립 이동을 하나의 작업으로 저장해 한 번에 실행 취소합니다.
            pausePlayback(); pushUndo()
            project.cues = insertion.cues
            selectAddedAudio(insertion.copy)
            persist(); refreshPreview()
        }
    }

    func deleteAudioCue(_ cue: AudioCue) {
        guard !audioBusy, cue.locked != true, audioCue(id: cue.id) == cue else { return }
        pausePlayback(); pushUndo()
        if project.isLinkedOriginalAudio(cue.id) {
            project.disconnectOriginalAudio(id: cue.id)
        } else {
            project.cues?.removeAll { $0.id == cue.id }
        }
        let sibling = editorAudioCues.filter { $0.laneID == cue.laneID }
            .min(by: { abs($0.start - cue.start) < abs($1.start - cue.start) })
        if sibling == nil {
            project.timelineTrackOrder?.removeAll { $0 == TrackKind.cue(cue.laneID).storageID }
        }
        selectedTrack = sibling.map { .cue($0.id) }
        audioTimelineTool = nil; audioSpeedDraft = nil
        persist(); refreshPreview()
    }

    func moveAudioCueToPlayhead(_ cue: AudioCue) {
        guard !audioBusy, !project.isLinkedOriginalAudio(cue.id), cue.locked != true, let range = audioRange(cue) else { return }
        let target = audioAddStart
        guard let gap = audioLaneBounds(cue, range: range),
              target >= gap.lowerBound - AudioLaneLayout.tolerance,
              target + range.duration <= gap.upperBound + AudioLaneLayout.tolerance else {
            audioEditMessage = AppString.theEntireClipDoesNotFitHereMoveThePlayheadToAnEmptyPartOfThe_d08b0d.rawValue
            return
        }
        updateAudioCue(cue.id) {
            $0 = normalizedAudioCue($0, range: range)
            $0.start = target
        }
    }

    func changeAudioSpeed(_ cue: AudioCue, to rate: Double) -> Bool {
        guard !audioBusy, !project.isLinkedOriginalAudio(cue.id), cue.locked != true, rate.isFinite, (0.25...2).contains(rate),
              let range = audioRange(cue), let gap = audioLaneBounds(cue, range: range),
              range.start + range.sourceLength / rate <= gap.upperBound + AudioLaneLayout.tolerance else { return false }
        updateAudioCue(cue.id) {
            $0 = normalizedAudioCue($0, range: range)
            $0.speed = rate
        }
        return true
    }

    func audioActionTile(_ title: String, icon: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(FrameLocalization.text(title), systemImage: icon).font(.system(size: 11, weight: .medium)).lineLimit(2)
                .foregroundStyle(destructive ? Color.red : AppTheme.primaryText)
                .frame(maxWidth: .infinity, minHeight: 43)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
    }

    // 기준 음량만 변경하고 음량 키프레임/페이드/음소거는 보존합니다.
    func applyAudioClipVolume(_ cue: AudioCue, value: Double) {
        guard !audioBusy, value.isFinite, let current = audioCue(id: cue.id), current.locked != true else { return }
        let linked = project.isLinkedOriginalAudio(cue.id)
        let candidates = audioVolumeApplyAll ? editorAudioCues.filter { candidate in
            if linked {
                return project.isLinkedOriginalAudio(candidate.id) &&
                    (compoundInternalGroup == nil || project.clips.contains { clip in clip.id == candidate.id && clip.compoundGroupID == compoundInternalGroup })
            }
            return !project.isLinkedOriginalAudio(candidate.id) && candidate.laneID == current.laneID
        } : [current]
        let volume = Float(min(1, max(0, value)))
        let changed = candidates.filter { $0.locked != true && $0.volume != volume }
        guard !changed.isEmpty else { return }
        pausePlayback(); pushUndo()
        for var target in changed {
            target.volume = volume
            project.storeAudioCueSettings(target)
        }
        persist(); refreshPreview()
    }

    func editAudioKeyframeDraft(_ cue: AudioCue, group: String? = nil, _ change: (inout AudioCue) -> Void) {
        guard audioTimelineTool == .keyframe, selectedAudioCue?.id == cue.id,
              !audioBusy, cue.locked != true, var draft = audioKeyframeDraft, draft.id == cue.id else { return }
        pausePlayback()
        let original = draft
        change(&draft)
        guard draft != original else { return }
        audioKeyframeHistory.record(original, next: draft, group: group)
        audioKeyframeDraft = draft
        refreshPreview()
    }

    func changeAudioKeyframeHistory(_ cue: AudioCue, undo: Bool) {
        guard audioTimelineTool == .keyframe, !audioBusy, cue.locked != true,
              let current = audioKeyframeDraft, current.id == cue.id else { return }
        guard let next = undo ? audioKeyframeHistory.undo(current) : audioKeyframeHistory.redo(current) else { return }
        pausePlayback(); audioKeyframeDraft = next; refreshPreview()
    }

    @inline(never)
    func audioKeyframeHistoryButtons(_ cue: AudioCue) -> AnyView {
        AnyView(HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button { changeAudioKeyframeHistory(cue, undo: true) } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44).contentShape(Rectangle())
            }.disabled(audioKeyframeHistory.undoStack.isEmpty || audioBusy || cue.locked == true)
                .accessibilityLabel(AppString.undoAudioKeyframe.localized).keyboardShortcut("z", modifiers: .command)
            Button { changeAudioKeyframeHistory(cue, undo: false) } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 44,height: 44).contentShape(Rectangle())
            }.disabled(audioKeyframeHistory.redoStack.isEmpty || audioBusy || cue.locked == true)
                .accessibilityLabel(AppString.redoAudioKeyframe.localized).keyboardShortcut("z", modifiers: [.command,.shift])
        }.buttonStyle(.plain).padding(.horizontal, 8))
    }

    @inline(never)
    func audioKeyframeControls(_ cue: AudioCue) -> AnyView {
        let draft = (audioKeyframeDraft?.id == cue.id ? audioKeyframeDraft : nil) ?? cue
        guard let range = audioRange(cue), range.start.isFinite, range.end.isFinite,
              range.sourceStart.isFinite, range.sourceLength.isFinite, range.sourceLength > 0,
              range.end > range.start else {
            return AnyView(Text(AppString.youCanEditOnceTheAudioDurationIsLoaded.localized).font(.footnote))
        }
        let inside = playhead.isFinite && playhead >= range.start - AudioLaneLayout.tolerance && playhead <= range.end + AudioLaneLayout.tolerance
        let sourceTime = range.sourceStart + range.sourceLength * range.fraction(at: playhead.isFinite ? playhead : range.start)
        let points = (draft.volumePoints ?? []).filter {
            $0.sourceTime.isFinite && $0.value.isFinite &&
            $0.sourceTime >= range.sourceStart - 0.000001 && $0.sourceTime <= range.sourceStart + range.sourceLength + 0.000001
        }.sorted { $0.sourceTime < $1.sourceTime }
        let nearest = points.min { abs($0.sourceTime-sourceTime) < abs($1.sourceTime-sourceTime) }
        let key: AudioVolumePoint? = nearest.flatMap { abs($0.sourceTime-sourceTime) <= 1.0/60 ? $0 : nil }
        let previous = points.last { $0.sourceTime < sourceTime - 1.0/60 }
        let next = points.first { $0.sourceTime > sourceTime + 1.0/60 }
        let value = draft.volumeMultiplier(at: sourceTime)
        let times = points.map { range.time(at: ($0.sourceTime-range.sourceStart)/range.sourceLength) }
        let strip = audioKeyframeTimeStrip(range, times: times)
        let graph = audioKeyframeGraph(draft, range: range, points: points)
        let volume = audioKeyframeVolumeSection(cue, range: range, sourceTime: sourceTime, inside: inside,
            key: key, previous: previous, next: next, value: value)
        let balance = audioKeyframeBalanceSection(cue, draft: draft, range: range, sourceTime: sourceTime, inside: inside)
        let actions = audioKeyframeActions(cue, draft: draft, sourceTime: sourceTime, inside: inside, key: key)
        return AnyView(VStack(alignment: .leading, spacing: 12) {
            strip
            graph
            volume
            Divider()
            balance
            actions
        }.accessibilityIdentifier("editor.audio.keyframes.controls")
            .onAppear { audioKeyframeRuntimeAppearance?() })
    }

    @inline(never)
    private func audioKeyframeTimeStrip(_ range: AudioEditorRange, times: [Double]) -> AnyView {
        AnyView(standardSelectionTimeStrip(range: range.start...range.end, keys: times))
    }

    @inline(never)
    private func audioKeyframeGraph(_ draft: AudioCue, range: AudioEditorRange, points: [AudioVolumePoint]) -> AnyView {
        let position = range.fraction(at: playhead.isFinite ? playhead : range.start)
        return AnyView(
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(AppTheme.elevated)
                Path { path in
                    for index in 0...100 {
                        let f = Double(index)/100
                        let level = draft.volumeMultiplier(at: range.sourceStart+range.sourceLength*f)
                        let safeLevel = level.isFinite ? min(1, max(0, level)) : 0
                        let p = CGPoint(x: geo.size.width*CGFloat(f), y: geo.size.height*(1-CGFloat(safeLevel)))
                        if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                }.stroke(AppTheme.accent,lineWidth: 2)
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    let f = min(1,max(0,(point.sourceTime-range.sourceStart)/range.sourceLength))
                    Image(systemName: "diamond.fill").font(.system(size: 10))
                        .foregroundStyle(AppTheme.accent)
                        .position(x: geo.size.width*CGFloat(f),y: geo.size.height*(1-CGFloat(min(1,max(0,point.value)))))
                }
                Rectangle().fill(AppTheme.primaryText).frame(width: 1)
                    .position(x: geo.size.width*CGFloat(position),y: geo.size.height/2)
            }.padding(6)
        }.frame(height: 110).accessibilityLabel(AppString.linearVolumeKeyframeGraph.localized)
        )
    }

    @inline(never)
    private func audioKeyframeVolumeSection(_ cue: AudioCue, range: AudioEditorRange, sourceTime: Double,
        inside: Bool, key: AudioVolumePoint?, previous: AudioVolumePoint?, next: AudioVolumePoint?, value: Double) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 5) {
            mainClipAction(.previous,icon:"backward.end.fill") {
                if let previous { seek(to:range.time(at:(previous.sourceTime-range.sourceStart)/range.sourceLength)) }
            }.disabled(previous == nil)
            mainClipAction(key == nil ? AppString.addKey_8a3893.rawValue : AppString.removeKey.rawValue,icon:key == nil ? "diamond" : "diamond.fill",emphasized:true) {
                editAudioKeyframeDraft(cue) {
                    if let key { $0.volumePoints?.removeAll { point in abs(point.sourceTime-key.sourceTime)<0.000001 } }
                    else { $0.setVolumePoint(at:sourceTime,value:value) }
                }
            }.disabled(!inside)
            mainClipAction(.next,icon:"forward.end.fill") {
                if let next { seek(to:range.time(at:(next.sourceTime-range.sourceStart)/range.sourceLength)) }
            }.disabled(next == nil)
        }.padding(.top, 8)
        Toggle(AppString.autoAddKeyframes.localized, isOn:$audioKeyframeAutoAdd).tint(AppTheme.accent)
        AudioValueSlider(title:AppString.segmentVolume.rawValue,value:value,bounds:0...1,step:0.01,format:{ "\(Int(($0*100).rounded()))%" }) { next in
            editAudioKeyframeDraft(cue, group: "volume:\(key?.sourceTime ?? sourceTime)") { $0.setVolumePoint(at:key?.sourceTime ?? sourceTime,value:next) }
        }.disabled(!inside || (!audioKeyframeAutoAdd && key == nil))
        })
    }

    @inline(never)
    private func audioKeyframeBalanceSection(_ cue: AudioCue, draft: AudioCue, range: AudioEditorRange,
        sourceTime: Double, inside: Bool) -> AnyView {
        let balance = draft.balance(at: sourceTime)
        let balanceKey = (draft.balancePoints ?? []).first { abs($0.sourceTime-sourceTime)<=1.0/60 }
        let balanceTimes = (draft.balancePoints ?? []).filter { $0.sourceTime.isFinite && $0.sourceTime >= range.sourceStart && $0.sourceTime <= range.sourceStart+range.sourceLength }
        let strip = audioKeyframeTimeStrip(range, times: balanceTimes.map { range.time(at:($0.sourceTime-range.sourceStart)/range.sourceLength) })
        return AnyView(VStack(alignment: .leading, spacing: 12) {
        Text(AppString.stereoBalanceKeys.localized).font(.system(size:13,weight:.bold))
        strip
        AudioValueSlider(title:AppString.leftRightBalance.rawValue,value:balance,bounds:-1...1,step:0.01,format:{
            abs($0)<0.005 ? AppString.center_25c630.localized : ($0<0 ? "L " : "R ")+String(Int(abs($0)*100))+"%"
        }, resetValue: 0) { next in
            editAudioKeyframeDraft(cue, group: "balance:\(balanceKey?.sourceTime ?? sourceTime)") { $0.setBalancePoint(at:balanceKey?.sourceTime ?? sourceTime,value:next) }
        }.disabled(!inside || (!audioKeyframeAutoAdd && balanceKey == nil))
        HStack {
            Button(balanceKey == nil ? AppString.addBalanceKeyframe.localized : AppString.removeBalanceKeyframe.localized) {
                editAudioKeyframeDraft(cue) {
                    if let balanceKey { $0.balancePoints?.removeAll { abs($0.sourceTime-balanceKey.sourceTime)<0.000001 } }
                    else { $0.setBalancePoint(at:sourceTime,value:balance) }
                }
            }.disabled(!inside)
            Spacer()
            Button(AppString.clearAllBalanceKeys.localized,role:.destructive) { editAudioKeyframeDraft(cue) { $0.balancePoints = nil } }
                .disabled(draft.balancePoints?.isEmpty != false)
        }.font(.caption).buttonStyle(.bordered)
        Text(AppString.preparesOriginalAudioInStereoToAdjustLeftAndRightVolumePrevi_cc4e7e.localized)
            .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        })
    }

    @inline(never)
    private func audioKeyframeActions(_ cue: AudioCue, draft: AudioCue, sourceTime: Double,
        inside: Bool, key: AudioVolumePoint?) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 12) {
        EditorActionGrid {
            mainClipAction(.copy_37b3d3,icon:"doc.on.doc") { audioKeyframeCopiedValue = key?.value }.disabled(key == nil)
            mainClipAction(.paste,icon:"doc.on.clipboard") {
                if let copied = audioKeyframeCopiedValue {
                    editAudioKeyframeDraft(cue) { $0.setVolumePoint(at:key?.sourceTime ?? sourceTime,value:copied) }
                }
            }.disabled(!inside || audioKeyframeCopiedValue == nil)
            mainClipAction(.deleteAll,icon:"trash",destructive:true) {
                editAudioKeyframeDraft(cue) { $0.volumePoints = nil }
            }.disabled(draft.volumePoints?.isEmpty != false)
        }
        Text(AppString.segmentValuesMultiplyTheBaseVolumeLinearInterpolationIsPrese_3d06be.localized)
            .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
        })
    }

    func audioLegacyMusicPanel(_ file: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(AppString.convertLegacyBackgroundMusicToARegularAudioTrackToUseAllEdit_ec7f72.localized)
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            Button(AppString.convertToAudioTrack.localized) { convertLegacyMusic(file) }
                .buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(audioBusy || audioDurations[file] == nil)
            HStack {
                Button(AppString.moveToCurrentPosition.localized) {
                    pushUndo(); project.musicStart = audioAddStart; persist(); refreshPreview()
                }.buttonStyle(.bordered)
                Button(AppString.remove.localized, role: .destructive) {
                    pushUndo(); project.musicFile = nil; project.musicStart = nil; selectedTrack = nil; persist(); refreshPreview()
                }.buttonStyle(.bordered)
            }.disabled(audioBusy)
            if let duration = audioDurations[file], duration > 0 {
                let start = project.musicStart ?? 0
                let length = max(0, min(duration, project.duration - start))
                if length > 0 {
                    audioProjectWaveform(file: file, title: AppString.backgroundMusic.rawValue, range: AudioEditorRange(start: start, duration: length,
                                         sourceStart: audioSourceStarts[file] ?? 0, sourceLength: length))
                }
            }
        }
    }

    func convertLegacyMusic(_ file: String) {
        guard !audioBusy, project.musicFile == file, let duration = audioDurations[file], duration > 0 else { return }
        let cue = AudioCue(file: file, label: AppString.backgroundMusic.rawValue, start: project.musicStart ?? 0,
                           sourceStart: audioSourceStarts[file] ?? 0, length: duration, volume: 0.25, kind: "music")
        pushUndo()
        project.musicFile = nil; project.musicStart = nil
        project.cues = (project.cues ?? []) + [cue]
        if let order = project.timelineTrackOrder { project.timelineTrackOrder = order.map { $0 == "music" ? TrackKind.cue(cue.id).storageID : $0 } }
        selectAddedAudio(cue)
        persist(); refreshPreview()
    }

    var audioRecordPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Image(systemName: "mic.fill").font(.system(size: 27)).foregroundStyle(recorder == nil ? AppTheme.accent : .red)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: recorder == nil ? AppString.recordNarration.localized : AppString.recording.localized).font(.system(size: 15, weight: .semibold))
                    Text(AppString.startPositionValue.format( (recorder == nil ? playhead : recordingStart).timeLabel)).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                Text(verbatim: recordingElapsed.timeLabel).font(.system(size: 18, weight: .bold, design: .monospaced))
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(AppTheme.elevated)
                    Capsule().fill(recorder == nil ? AppTheme.secondaryText : .red)
                        .frame(width: geometry.size.width * recordingLevel)
                }
            }.frame(height: 10).accessibilityLabel(AppString.microphoneInputLevel.localized)
            Button {
                if recorder != nil { finishRecording() }
                else { Task { await beginRecording() } }
            } label: {
                Label(recorder == nil ? AppString.startRecording.localized : AppString.recordingComplete.localized, systemImage: recorder == nil ? "record.circle" : "stop.circle.fill")
                    .font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.white).background(Color.red, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).disabled(preparingRecording || (recorder == nil && (audioBusy || playhead >= project.duration - 0.05)))
            Text(AppString.recordsFromTheCurrentPlayPositionVideoPausesDuringRecordingW_4622b7.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
    }

    var audioImportPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(AppString.myAudio.localized, systemImage: "folder").font(.system(size: 14, weight: .semibold))
            Text(AppString.chooseMusicOrSoundEffectsFromFilesOriginalFilesAreNeverModified.localized)
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            audioActionTile(AppString.importMusicFile.rawValue, icon: "music.note") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "music"; showMusicPicker = true
            }
            .tutorialHighlight(tutorialStep == .noise, priority: 10)
            audioActionTile(AppString.importSoundEffectFile.rawValue, icon: "waveform") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "effect"; showMusicPicker = true
            }
            audioActionTile(AppString.extractAudioFromVideo.rawValue, icon: "film") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "extracted"; showMusicPicker = true
            }
            Text(AppString.originalAudioIsAlreadyOnTheTimelineSelectThatClipAndUnlinkIt_3cde93.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            Text(AppString.youAreResponsibleForCheckingUsageRightsForImportedFiles.localized).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.disabled(audioBusy || recorder != nil)
    }

    func prepareAudioSpeechInteraction() -> Bool {
        guard audioMode, audioTab == .speech, !audioBusy, recorder == nil,
              !generatingCaptions, !textDictation.isBusy, scenePhase == .active else { return false }
        pausePlayback(); stopAudioAudition()
        do {
            try configurePlaybackAudio()
            return true
        } catch {
            importError = AppString.couldNotStartAudioPlaybackValue.format(error.localizedDescription)
            return false
        }
    }

    func restoreAudioAfterSpeechDictation() {
        if scenePhase == .active && editorViewVisible {
            do { try configurePlaybackAudio() }
            catch { showEditorSnackbar(AppString.couldNotPreparePlaybackAudioValue.format(error.localizedDescription), icon: "speaker.slash") }
        } else {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func generateStandaloneSpeech(_ text: String, _ voiceIdentifier: String, _ rateMultiplier: Double) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !voiceIdentifier.isEmpty, !audioSpeechDictation.isBusy,
              project.duration > 0, prepareAudioSpeechInteraction() else { return }
        let projectID = project.id
        let start = audioAddStart
        let name = "speech_\(UUID().uuidString).caf"
        let destination = library.projectFile(name, projectID: projectID)
        generatingSpeech = true
        Task {
            defer { generatingSpeech = false }
            do {
                let writer = SpeechFileWriter()
                try await writer.render(text: value, voiceIdentifier: voiceIdentifier, destination: destination,
                                        rateMultiplier: rateMultiplier)
                await prepareCueMetadata(name, projectID: projectID)
                guard project.id == projectID, audioMode, audioTab == .speech,
                      scenePhase == .active, editorViewVisible else {
                    try? FileManager.default.removeItem(at: destination)
                    return
                }
                addCue(AudioCue(file: name, label: AppString.voiceNarration.rawValue, start: start, kind: "voice"))
            } catch {
                try? FileManager.default.removeItem(at: destination)
                if project.id == projectID, audioMode, audioTab == .speech { importError = error.localizedDescription }
            }
        }
    }

    func videoHasOriginalAudio(_ clip: EditClip) -> Bool {
        guard !clip.isStillImage, let end = audioSourceEnds[clip.fileName] else { return false }
        return end > clip.start && (audioSourceStarts[clip.fileName] ?? 0) < clip.end
    }

    func originalAudioStatus(_ cue: AudioCue) -> String {
        let state: String
        if cue.kind == "original" { state = AppString.linkedToVideo.rawValue }
        else if cue.kind == "originalDetached" {
            state = project.detachedOriginalOwner(for: cue) == nil ? AppString.detachedOriginalAudio.rawValue : AppString.unlinkedFromVideo.rawValue
        } else { state = AppString.audioClip.rawValue }
        if cue.locked == true { return FrameLocalization.text(state) + AppString.locked_858a83.localized }
        if cue.muted == true { return FrameLocalization.text(state) + AppString.muted.localized }
        return FrameLocalization.text(state)
    }

    func makeOriginalAudioReconnectRequest(clipID: UUID, preferredCueID: UUID?) -> OriginalAudioReconnectRequest? {
        guard project.clips.contains(where: { $0.id == clipID && $0.originalAudioDetached == true }),
              let expected = project.originalAudioCandidate(id: clipID),
              audioSourceEnds[expected.file] != nil,
              let targetRange = audioRange(expected) else { return nil }
        let related = project.detachedOriginalAudio(for: clipID)
        guard !related.contains(where: { $0.locked == true }) else { return nil }
        let chosen: AudioCue?
        if let preferredCueID {
            guard let audio = related.first(where: { $0.id == preferredCueID }) else { return nil }
            chosen = audio
        } else {
            chosen = related.first(where: { $0.id == clipID }) ?? related.first
        }
        guard let chosen else {
            return OriginalAudioReconnectRequest(clipID: clipID, preferredCueID: nil, expected: expected, related: [],
                sourceOffset: nil, requiresConfirmation: true,
                message: AppString.reEnablesTheSelectedVideoSOriginalAudioIndependentAudioAndBa_fd880b.rawValue)
        }
        let offset: Double?
        if let stored = chosen.originalAudioSourceOffset, stored.isFinite { offset = stored }
        else if let extractedStart = audioSourceStarts[chosen.file], let originalStart = audioSourceStarts[expected.file] {
            offset = extractedStart - originalStart
        } else { offset = nil }

        let timingMatches: Bool
        if audioSourceEnds[chosen.file] != nil, let offset, let actual = audioRange(chosen) {
            // AAC 추출 과정의 수 밀리초 차이는 실제 시간 편집으로 보지 않습니다.
            let tolerance = 0.035
            timingMatches = abs(actual.start - targetRange.start) <= tolerance &&
                abs(actual.sourceStart - offset - targetRange.sourceStart) <= tolerance &&
                abs(actual.sourceLength - targetRange.sourceLength) <= tolerance &&
                abs(chosen.speed - expected.speed) <= 0.000001
        } else { timingMatches = false }
        let hasProcessing = related.contains {
            $0.pitchOriginalFile != nil || ($0.pitchSemitones ?? 0) != 0 ||
            ($0.noiseReduction ?? 0) != 0 || $0.duckUnderVoice == true
        }
        var warnings = [AppString.audioPositionLengthAndSpeedWillMatchTheCurrentVideo.localized]
        if related.count > 1 {
            warnings.append(AppString.valueDetachedAudioClipsBecomeOneOriginalAudioClipOnlyTheRefe_874b6e.format( String(describing: related.count)))
        } else {
            warnings.append(AppString.volumeAndFadesAreRetained.localized)
        }
        if hasProcessing { warnings.append(AppString.settingsUnsupportedByLinkedOriginalAudioSuchAsVoiceEffectsAn_9213e6.localized) }
        if offset == nil && chosen.volumePoints?.isEmpty == false { warnings.append(AppString.someVolumeKeyframesCannotBeKeptBecauseThePreviousAudioTimeli_2287af.localized) }
        return OriginalAudioReconnectRequest(clipID: clipID, preferredCueID: chosen.id, expected: expected, related: related,
            sourceOffset: offset, requiresConfirmation: related.count > 1 || !timingMatches || hasProcessing,
            message: warnings.joined(separator: "\n\n"))
    }

    func requestOriginalAudioReconnect(clipID: UUID, preferredCueID: UUID? = nil) {
        guard !audioBusy else { return }
        guard let request = makeOriginalAudioReconnectRequest(clipID: clipID, preferredCueID: preferredCueID) else {
            audioLinkError = AppString.cannotVerifyTheSourceVideoOrAudioRangeUnlockLockedAudioFirst.rawValue
            return
        }
        pausePlayback(); stopAudioAudition()
        if request.requiresConfirmation {
            audioReconnectRequest = request
            showAudioReconnectConfirmation = true
        } else {
            completeOriginalAudioReconnect(request)
        }
    }

    func selectOriginalAudioWithoutSeeking(_ id: UUID) {
        selectedTrack = .cue(id)
        audioTimelineTool = nil; audioSpeedDraft = nil; audioFadeDraft = nil
        audioRevealTrackID = id
        overlaySelection = nil; pipSelection = nil
        activeTool = .audio; inspectorOpen = true
    }

    func completeOriginalAudioReconnect(_ request: OriginalAudioReconnectRequest) {
        audioReconnectRequest = nil
        showAudioReconnectConfirmation = false
        guard !audioBusy,
              makeOriginalAudioReconnectRequest(clipID: request.clipID, preferredCueID: request.preferredCueID) == request else {
            audioLinkError = AppString.audioStateChangedSelectItAgain.rawValue
            return
        }
        let previousOrder = studioLanes.map { $0.id.storageID }
        let originalLane = TrackKind.cue(project.id)
        let detachedLane = TrackKind.cue(request.clipID)
        let selectedRelated = request.related.contains { selectedTrack == .cue($0.id) }
        var updated = project
        guard updated.reconnectOriginalAudio(id: request.clipID, preferredCueID: request.preferredCueID,
                                             sourceOffset: request.sourceOffset) else {
            audioLinkError = AppString.couldNotRelinkOriginalAudio.rawValue
            return
        }
        updated.timelineTrackOrder = TimelineTrackOrder.reconnecting(detachedLane.storageID,
            to: originalLane.storageID, in: previousOrder)
        pausePlayback(); stopAudioAudition(); pushUndo()
        project = updated
        if !previousOrder.contains(originalLane.storageID), let height = audioLaneHeights[detachedLane] {
            audioLaneHeights[originalLane] = height
        }
        if selectedRelated { selectOriginalAudioWithoutSeeking(request.clipID) }
        persist(); refreshPreview()
    }

    // 병합 오디오의 현재 실제 믹스를 독립 클립 한 개로 분리합니다.
    // 원본 영상/자막/PIP/독립 음악은 건드리지 않고, 분리 후 기존 음성·페이드 도구를 그대로 사용합니다.
    func detachCompoundAudio(_ group: UUID) {
        guard !audioBusy, advancedTask == nil, project.canAdjustCompound(group) else { return }
        let members = project.compoundMembers(for: group)
        guard let first = members.first else { return }
        let linked = members.filter { $0.originalAudioDetached != true && videoHasOriginalAudio($0) }
        guard !linked.isEmpty else { return }
        let revision = editorProject
        let start = clipStart(first)
        let duration = members.reduce(0.0) { $0 + $1.duration }
        let name = "compound_audio_\(UUID().uuidString).m4a"
        let destination = library.projectFile(name, projectID: project.id)
        var audioProject = project
        audioProject.clips = members
        audioProject.cues = nil; audioProject.musicFile = nil; audioProject.musicStart = nil
        audioProject.videoLayers = nil; audioProject.overlays = nil
        pausePlayback(); stopAudioAudition()
        advancedProcessing = AppString.compoundAudio.localized; advancedProgress = nil
        advancedTask = Task { @MainActor in
            var keep = false
            defer {
                if !keep { try? FileManager.default.removeItem(at: destination) }
                advancedTask = nil; advancedProcessing = nil; advancedProgress = nil
            }
            do {
                try await OnDeviceCaptions.exportMixedAudio(project: audioProject, library: library,
                    to: destination, start: 0, duration: duration)
                let asset = AVURLAsset(url: destination)
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let range = try await track.load(.timeRange)
                try Task.checkCancellation()
                guard editorProject == revision, range.start.seconds.isFinite, range.duration.seconds.isFinite,
                    abs(range.duration.seconds - duration) <= 0.05 else { throw AudioPitchError.changed }
                var next = project
                for clip in linked {
                    guard next.disconnectOriginalAudio(id: clip.id) else { throw AudioPitchError.changed }
                }
                let cue = AudioCue(file: name, label: AppString.compoundAudio.rawValue, start: start,
                    sourceStart: max(0, range.start.seconds), length: min(duration, range.duration.seconds),
                    compoundAudioSourceIDs: linked.map(\.id), compoundAudioGroupID: group,
                    compoundAudioGroupMembers: members.map(\.id), kind: "extracted", trackID: UUID())
                next.cues = (next.cues ?? []) + [cue]
                guard commitEditorChange(next) else { return }
                keep = true
                audioSourceStarts[name] = max(0, range.start.seconds)
                audioSourceEnds[name] = range.end.seconds; audioDurations[name] = range.duration.seconds
                selectedTrack = .cue(cue.id); activeTool = .audio; inspectorOpen = true
                audioTimelineTool = nil; mainClipTool = nil
                refreshPreview()
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { advancedError = error.localizedDescription } }
        }
    }

    func reconnectCompoundAudio(_ cue: AudioCue) {
        guard !audioBusy else { return }
        var next = project
        guard next.reconnectCompoundAudio(cue) else { return }
        pausePlayback()
        guard commitEditorChange(next) else { return }
        selectedTrack = nil; activeTool = .trim; mainClipTool = .actions
        selectedClipID = cue.compoundAudioGroupMembers?.first
        refreshPreview()
    }

    func detachOriginalAudio(_ cue: AudioCue) {
        guard !audioBusy, cue.locked != true, project.isLinkedOriginalAudio(cue.id),
              let visibleRange = audioRange(cue) else { return }
        pausePlayback(); stopAudioAudition()
        audioExtracting = true
        let projectID = project.id
        let sourceURL = library.projectFile(cue.file, projectID: projectID)
        let name = "original_audio_\(UUID().uuidString).m4a"
        let destination = library.projectFile(name, projectID: projectID)
        Task {
            defer { audioExtracting = false }
            do {
                let asset = AVURLAsset(url: sourceURL)
                guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let available = try await source.load(.timeRange)
                guard available.start.seconds.isFinite, available.duration.seconds.isFinite, available.duration.seconds > 0 else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let composition = AVMutableComposition()
                guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw ExportError.cannotCreateTrack
                }
                // 전체 오디오를 보존하여 연결 해제 뒤에도 트림 손잡이로 원본 구간을 늘릴 수 있습니다.
                try track.insertTimeRange(available, of: source, at: .zero)
                guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
                    throw ExportError.exportFailed
                }
                exporter.outputURL = destination
                exporter.outputFileType = .m4a
                await withCheckedContinuation { continuation in exporter.exportAsynchronously { continuation.resume() } }
                guard exporter.status == .completed else { throw exporter.error ?? ExportError.exportFailed }
                let exported = AVURLAsset(url: destination)
                guard let exportedTrack = try await exported.loadTracks(withMediaType: .audio).first else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let exportedRange = try await exportedTrack.load(.timeRange)
                guard exportedRange.start.seconds.isFinite, exportedRange.end.seconds.isFinite, exportedRange.duration.seconds > 0,
                      project.id == projectID, project.isLinkedOriginalAudio(cue.id),
                      audioCue(id: cue.id) == cue, audioRange(cue) == visibleRange else { throw AudioPitchError.changed }
                var detached = normalizedAudioCue(cue, range: visibleRange)
                let offset = exportedRange.start.seconds - available.start.seconds
                detached.file = name
                detached.label = AudioCue.detachedLabel(cue.label) // 기존 프로젝트 포맷의 안정적인 라벨; 표시 시 번역
                detached.kind = "originalDetached"
                detached.trackID = cue.id
                detached.originalAudioSourceOffset = offset
                detached.sourceStart = max(0, visibleRange.sourceStart + offset)
                detached.length = min(visibleRange.sourceLength, max(0, exportedRange.end.seconds - detached.sourceStart))
                guard (detached.length ?? 0) > 0 else { throw ProjectError.cannotReadSelectedMedia }
                detached.volumePoints = detached.volumePoints?.map {
                    AudioVolumePoint(sourceTime: $0.sourceTime + offset, value: $0.value)
                }
                detached.balancePoints = detached.balancePoints?.map {
                    AudioBalancePoint(sourceTime: $0.sourceTime + offset, value: $0.value)
                }
                // 추출 중 사용자가 행을 이동했을 수도 있으므로 완료 직전 표시 순서를 사용합니다.
                let previousOrder = studioLanes.map { $0.id.storageID }
                let originalLane = TrackKind.cue(cue.laneID)
                let detachedLane = TrackKind.cue(detached.laneID)
                pushUndo()
                guard project.disconnectOriginalAudio(id: cue.id, replacement: detached) else { throw AudioPitchError.changed }
                let hasLinkedClips = editorAudioCues.contains { $0.laneID == cue.laneID }
                project.timelineTrackOrder = TimelineTrackOrder.detaching(
                    detachedLane.storageID, from: originalLane.storageID,
                    keepingOriginal: hasLinkedClips, in: previousOrder
                )
                // 행의 높이도 유지하고 기존 선택 및 실행 취소 동작은 그대로 둡니다.
                if let height = audioLaneHeights[originalLane] {
                    audioLaneHeights[detachedLane] = height
                }
                audioSourceStarts[name] = max(0, exportedRange.start.seconds)
                audioSourceEnds[name] = max(0, exportedRange.end.seconds)
                audioDurations[name] = exportedRange.duration.seconds
                // 분리/재연결은 선택 상태만 바꾸고 재생 커서 또는 가로 스크롤은 이동시키지 않습니다.
                if selectedTrack == .cue(cue.id) { selectOriginalAudioWithoutSeeking(cue.id) }
                persist(); refreshPreview()
            } catch {
                try? FileManager.default.removeItem(at: destination)
                importError = error.localizedDescription
            }
        }
    }

    func applyPitch(to cue: AudioCue, semitones: Double) {
        applyAudioProcessing(to: cue, semitones: semitones, noiseReduction: cue.noiseReduction ?? 0)
    }

    func applyNoiseReduction(to cue: AudioCue, amount: Double) {
        applyAudioProcessing(to: cue, semitones: cue.pitchSemitones ?? 0, noiseReduction: amount)
    }

    func applyAudioProcessing(to cue: AudioCue, semitones: Double, noiseReduction: Double) {
        guard !processingPitch, cue.locked != true, cue.neuralSpeechMode == nil,
              abs((cue.pitchSemitones ?? 0) - semitones) > 0.0001 ||
              abs((cue.noiseReduction ?? 0) - noiseReduction) > 0.0001 else { return }
        let original = cue.pitchOriginalFile ?? cue.file
        guard let index = project.cues?.firstIndex(where: { $0.id == cue.id }) else { return }
        if semitones == 0 && noiseReduction == 0 {
            guard cue.pitchOriginalFile != nil else { return }
            pausePlayback(); pushUndo(); project.cues?[index].file = original
            project.cues?[index].pitchOriginalFile = nil; project.cues?[index].pitchSemitones = nil; project.cues?[index].noiseReduction = nil
            persist(); refreshPreview(); return
        }
        let projectID = project.id
        let source = library.projectFile(original, projectID: projectID)
        let outputName = "pitch_\(UUID().uuidString).caf"
        let destination = library.projectFile(outputName, projectID: projectID)
        pausePlayback(); processingPitch = true
        let renderProgress = Progress(totalUnitCount: 1000)
        let background = FrameContinuedWork(title: AppString.noiseReduction.localized,
            progress: { renderProgress.fractionCompleted }, cancel: { audioProcessingTask?.cancel() })
        audioProcessingBackgroundWork = background
        audioProcessingTask = Task {
            defer { background.finish(); audioProcessingBackgroundWork = nil; audioProcessingTask = nil; processingPitch = false }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try AudioPitchRenderer.render(source: source, destination: destination, semitones: semitones,
                        noiseReduction: noiseReduction, progress: { renderProgress.completedUnitCount = Int64($0 * 1000) })
                }
                try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                guard project.id == projectID, let current = project.cues?.firstIndex(where: { $0.id == cue.id }), project.cues?[current] == cue else { throw AudioPitchError.changed }
                var next = project
                next.cues?[current].file = outputName
                next.cues?[current].pitchOriginalFile = original; next.cues?[current].pitchSemitones = semitones == 0 ? nil : semitones
                next.cues?[current].noiseReduction = noiseReduction == 0 ? nil : noiseReduction
                guard commitEditorChange(next) else { try? FileManager.default.removeItem(at: destination); return }
                background.succeed(); refreshPreview()
            } catch {
                try? FileManager.default.removeItem(at: destination)
                if !Task.isCancelled { importError = error.localizedDescription }
            }
        }
    }

    // Load the actual audio interval before selecting a reusable track.
    func prepareCueMetadata(_ file: String, projectID: UUID) async {
        guard audioSourceEnds[file] == nil else { return }
        let asset = AVURLAsset(url: library.projectFile(file, projectID: projectID))
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = tracks.first, let range = try? await track.load(.timeRange),
              project.id == projectID, range.isValid,
              range.start.seconds.isFinite, range.end.seconds.isFinite,
              range.duration.seconds > 0 else { return }
        audioSourceStarts[file] = max(0, range.start.seconds)
        audioSourceEnds[file] = range.end.seconds
        audioDurations[file] = range.duration.seconds
    }

    func addCue(_ cue: AudioCue, refresh: Bool = true) {
        var placed = cue
        // Reuse only ordinary audio lanes; never merge linked/extracted source audio.
        func eligible(_ item: AudioCue) -> Bool {
            ["music", "effect", "voice"].contains(item.kind ?? "") &&
                item.locked != true && item.muted != true && item.multicamReferenceID == nil &&
                item.compoundAudioSourceIDs == nil
        }
        func fullRange(_ item: AudioCue) -> AudioEditorRange? {
            AudioEditorRange.make(cue: item, sourceEnd: audioSourceEnds[item.file],
                                  sourceBeginning: audioSourceStarts[item.file] ?? 0,
                                  projectDuration: .greatestFiniteMagnitude)
        }
        if cue.trackID == nil, eligible(cue), let range = fullRange(cue) {
            let existing = project.cues ?? []
            let lanes = Dictionary(grouping: existing, by: { $0.laneID })
            for candidate in existing {
                guard let members = lanes[candidate.laneID],
                      members.allSatisfy({ other in
                          guard eligible(other), let interval = fullRange(other) else { return false }
                          return interval.end <= range.start || range.end <= interval.start
                      }) else { continue }
                placed.trackID = candidate.laneID
                break
            }
        }
        pushUndo()
        project.cues = (project.cues ?? []) + [placed]
        selectAddedAudio(placed)
        persist()
        if refresh { refreshPreview() }
    }

    // 무음 모드에서도 영상과 음악을 들을 수 있도록 재생 시점에 세션을 활성화합니다.
    func configurePlaybackAudio() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .moviePlayback)
        try session.setActive(true)
    }

    func beginRecording() async {
        guard !preparingRecording, recorder == nil, playhead < project.duration - 0.05 else { return }
        stopAudioAudition()
        preparingRecording = true
        defer { preparingRecording = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            importError = AppString.allowMicrophoneAccessInSettings.rawValue
            return
        }
        guard scenePhase == .active, audioMode else { return }
        pausePlayback()
        let session = AVAudioSession.sharedInstance()
        let file = library.projectFile("voice_\(UUID()).m4a", projectID: project.id)
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let recording = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1
            ])
            recording.isMeteringEnabled = true
            guard recording.prepareToRecord(), recording.record(forDuration: max(0.05, project.duration - playhead)) else { throw ProjectError.cannotReadSelectedMedia }
            recordingStart = playhead
            recordingElapsed = 0; recordingLevel = 0
            recorder = recording
        } catch {
            try? FileManager.default.removeItem(at: file)
            do { try configurePlaybackAudio() }
            catch { importError = AppString.couldNotSwitchRecordingPlaybackValue.format( error.localizedDescription); return }
            importError = error.localizedDescription
        }
    }

    func finishRecording() {
        guard let recording = recorder else { return }
        let url = recording.url
        let start = recordingStart
        let projectID = project.id
        recording.stop()
        recorder = nil
        recordingLevel = 0; recordingElapsed = 0
        preparingRecording = true
        // 파일이 닫힌 이후 실제 AVAssetTrack 범위와 디코딩 가능성을 검증하고,
        // 녹음 성공 전에는 프로젝트/Undo/미리보기 상태를 변경하지 않습니다.
        Task { @MainActor in
            defer { preparingRecording = false }
            // 세션 복구 실패는 저장 실패와 구분합니다. 백그라운드에서는 재생 준비를 다음 활성화까지 보류합니다.
            var sessionError: Error?
            let restoredWhileActive = scenePhase == .active && editorViewVisible
            if restoredWhileActive {
                do { try configurePlaybackAudio() }
                catch { sessionError = error }
            }
            do {
                let file = try AVAudioFile(forReading: url)
                guard file.length > 0, file.processingFormat.sampleRate > 0,
                      let probe = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                try file.read(into: probe, frameCount: AVAudioFrameCount(min(file.length, 1024)))
                guard probe.frameLength > 0 else { throw ProjectError.cannotReadSelectedMedia }
                let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let range = try await track.load(.timeRange)
                guard range.isValid, range.start.seconds.isFinite, range.duration.seconds.isFinite,
                      range.end.seconds.isFinite else { throw ProjectError.cannotReadSelectedMedia }
                let from = max(0, range.start.seconds)
                let length = min(range.end.seconds - from, project.duration - start)
                guard project.id == projectID, range.isValid, from.isFinite, length.isFinite, length > 0.04 else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let name = url.lastPathComponent
                audioSourceStarts[name] = from
                audioSourceEnds[name] = range.end.seconds
                audioDurations[name] = range.duration.seconds
                let cue = AudioCue(file: name, label: AppString.narration.rawValue, start: start,
                                   sourceStart: from, length: length, kind: "voice")
                preparingRecording = false
                let canRefresh = scenePhase == .active && editorViewVisible
                if canRefresh && !restoredWhileActive {
                    do { try configurePlaybackAudio() }
                    catch { sessionError = error }
                }
                addCue(cue, refresh: canRefresh)
                recordingNeedsPreviewRefresh = !canRefresh
                if let sessionError {
                    importError = AppString.recordingSavedButPlaybackAudioSessionCouldNotBePreparedValue.format( sessionError.localizedDescription)
                }
            } catch {
                // 실패한 신규 파일만 정리하고 기존 프로젝트나 원본 미디어는 보존합니다.
                try? FileManager.default.removeItem(at: url)
                importError = AppString.couldNotAddTheRecordingValue.format( compositionErrorDetails(error))
            }
        }
    }
}

extension EditorView {
    func applyNeuralSpeech(to cue: AudioCue, residual: Bool) {
        guard !audioBusy, advancedTask == nil, cue.locked != true, project.cues?.contains(cue) == true,
              cue.neuralSpeechMode != (residual ? "residual" : "speech") else { return }
        let revisionState = editorProject
        let revision = revisionState.project
        let original = cue.pitchOriginalFile ?? cue.file
        let source = library.projectFile(original, projectID: revision.id)
        let name = "speech_\(UUID().uuidString).caf"
        let output = library.projectFile(name, projectID: revision.id)
        pausePlayback()
        advancedProcessing = residual ? AppString.p1SpeechResidual.localized : AppString.p1AINoise.localized
        advancedProgress = 0
        let background = FrameContinuedWork(title: advancedProcessing ?? AppString.processing.localized,
            progress: { advancedProgress }, cancel: { advancedTask?.cancel() })
        advancedBackgroundWork = background
        advancedTask = Task { @MainActor in
            defer { background.finish(); advancedBackgroundWork = nil }
            var keep = false
            defer {
                if !keep { try? FileManager.default.removeItem(at: output) }
                advancedTask = nil; advancedProcessing = nil; advancedProgress = nil
            }
            do {
                try await NeuralSpeechRenderer.shared.render(source: source, destination: output, residual: residual) { progress in
                    await MainActor.run { advancedProgress = progress }
                }
                try Task.checkCancellation()
                guard editorProject == revisionState, let index = project.cues?.firstIndex(where: { $0 == cue }) else {
                    throw AudioPitchError.changed
                }
                var next = project
                next.cues?[index].file = name
                next.cues?[index].pitchOriginalFile = original
                next.cues?[index].pitchSemitones = nil
                next.cues?[index].noiseReduction = nil
                next.cues?[index].neuralSpeechMode = residual ? "residual" : "speech"
                guard commitEditorChange(next) else { return }
                keep = true; background.succeed(); refreshPreview()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { advancedError = compositionErrorDetails(error) }
            }
        }
    }

    // Two approximate RNNoise components, not a music/voice/instrument stem model.
    func separateSpeechPair(_ cue: AudioCue) {
        guard !audioBusy, !importing, advancedTask == nil, cue.locked != true,
              cue.neuralSpeechMode == nil, cue.pitchOriginalFile == nil,
              cue.multicamReferenceID == nil, project.cues?.contains(cue) == true else { return }
        let revision = editorProject
        let projectID = project.id
        let source = library.projectFile(cue.file, projectID: projectID)
        let names = (0..<2).map { _ in "speech_\(UUID().uuidString).caf" }
        let outputs = names.map { library.projectFile($0, projectID: projectID) }
        pausePlayback()
        advancedProcessing = AppString.p1SpeechPair.localized; advancedProgress = 0
        let background = FrameContinuedWork(title: advancedProcessing ?? AppString.processing.localized,
            progress: { advancedProgress }, cancel: { advancedTask?.cancel() })
        advancedBackgroundWork = background
        advancedTask = Task { @MainActor in
            defer { background.finish(); advancedBackgroundWork = nil }
            var keep = false
            defer {
                if !keep { outputs.forEach { try? FileManager.default.removeItem(at: $0) } }
                advancedTask = nil; advancedProcessing = nil; advancedProgress = nil
            }
            do {
                for index in outputs.indices {
                    try await NeuralSpeechRenderer.shared.render(source: source, destination: outputs[index], residual: index == 1) { progress in
                        await MainActor.run { advancedProgress = (Double(index) + progress)/2 }
                    }
                }
                try Task.checkCancellation()
                guard editorProject == revision, var cues = project.cues,
                      let index = cues.firstIndex(of: cue) else { throw AudioPitchError.changed }
                var speech = cue, residual = cue
                speech.file = names[0]; speech.label = AppString.p1AINoise.rawValue
                speech.pitchOriginalFile = cue.file; speech.neuralSpeechMode = "speech"
                speech.noiseReduction = nil
                residual.id = UUID(); residual.trackID = UUID()
                residual.file = names[1]; residual.label = AppString.p1SpeechResidual.rawValue
                residual.pitchOriginalFile = cue.file; residual.neuralSpeechMode = "residual"
                residual.noiseReduction = nil
                cues[index] = speech; cues.insert(residual, at: index+1)
                var next = project; next.cues = cues
                guard commitEditorChange(next) else { return }
                keep = true; background.succeed(); refreshPreview()
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { advancedError = compositionErrorDetails(error) } }
        }
    }

    func resetNeuralSpeech(_ cue: AudioCue) {
        guard !audioBusy, cue.locked != true, cue.neuralSpeechMode != nil,
              let original = cue.pitchOriginalFile,
              let index = project.cues?.firstIndex(where: { $0 == cue }) else { return }
        pausePlayback(); pushUndo()
        project.cues?[index].file = original
        project.cues?[index].pitchOriginalFile = nil
        project.cues?[index].neuralSpeechMode = nil
        persist(); refreshPreview()
    }
}
