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

    var audioBusy: Bool { audioAssetLoading != nil || processingPitch || audioExtracting || preparingRecording || importing || advancedProcessing != nil }
    var audioAddStart: Double { min(playhead, max(0, project.duration - 0.05)) }

    func beginAudioMode(tab: AudioEditorTab = .home) {
        guard project.duration > 0, !overlayDraftMode, !canvasMode, !importing, !audioBusy else { return }
        pausePlayback()
        stopAudioAudition()
        // 이전 합성 음악의 저장된 탐색 ID만 정리합니다.
        let retainedFavorites = AudioCatalog.removingRetiredMusicIDs(from: audioFavorites)
        let retainedRecent = AudioCatalog.removingRetiredMusicIDs(from: audioRecent)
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
        audioTab = tab
        audioTimelineTool = nil
        audioSpeedDraft = nil
        audioFadeDraft = nil
        activeTool = "오디오"; inspectorOpen = true; audioMode = true
    }

    func closeAudioMode() {
        guard !audioBusy, recorder == nil else { return }
        audioSearchFocused = false
        stopAudioAudition()
        pausePlayback()
        audioMode = false
        audioTab = .home
        persist()
    }

    func chooseAudioTab(_ tab: AudioEditorTab) {
        guard !audioBusy, recorder == nil else { return }
        guard tab != audioTab else { return }
        stopAudioAudition()
        audioSearchFocused = false
        audioTab = tab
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
        activeTool = "오디오"; inspectorOpen = true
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
        activeTool = "자르기"; inspectorOpen = false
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
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        EditorResizableSplit(size: size, storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: "오디오 편집 패널 크기",
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: AnyView(audioVideoPreview), panel: AnyView(audioModePanel))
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
                    Text(FrameLocalization.text("기본 제공 음악이 없습니다.")).font(.system(size: 13))
                    Button { chooseAudioTab(.importFile) } label: {
                        Label(FrameLocalization.text("가져오기"), systemImage: "folder")
                    }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                }
                .foregroundStyle(AppTheme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(12)
            } else if isAudioCatalogPage {
                audioCollection
                // 곡을 바꾸거나 로딩해도 목록의 높이는 달라지지 않습니다.
                audioAuditionDock
            } else {
                ScrollView(.vertical) {
                    audioAddContent.padding(12)
                }.frame(maxHeight: .infinity).scrollDismissesKeyboard(.interactively)
            }
        }.background(AppTheme.surface)
            .foregroundStyle(AppTheme.primaryText)
            .task(id: audioPreviewPlaying) {
                guard audioPreviewPlaying else { return }
                while !Task.isCancelled, audioPreviewPlaying, !auditionScrubbing, let audition = audioPreview {
                    if audition.isPlaying {
                        audioPreviewTime = audition.currentTime
                    } else {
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
        EditorWorkspaceHeader(title: audioTab.rawValue,
            subtitle: audioTab == .extract ? FrameLocalization.text("영상의 소리를 분리해요") : FrameLocalization.format("추가 위치 %@", audioAddStart.timeLabel),
            sideWidth: audioTab == .home ? 44 : 88) {
                HStack(spacing: 0) {
                    EditorHeaderActionButton(.cancel, label: "타임라인으로 돌아가기", action: closeAudioMode)
                    if audioTab != .home {
                        EditorBackButton(label: "오디오 추가 메뉴로 돌아가기", action: audioBack)
                    }
                }.disabled(audioBusy || recorder != nil)
        } trailing: {
            EmptyView()
        }
    }

    @ViewBuilder
    var audioAddPage: some View {
        switch audioTab {
        case .home: audioAddHome
        case .music, .effects, .favorites: EmptyView()
        case .record: audioRecordPanel
        case .importFile: audioImportPanel
        case .extract: audioExtractPanel
        }
    }

    var audioAddContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            audioAddPage
            if audioBusy && !isAudioCatalogPage {
                EditorProgressStatus(title: "오디오 준비 중…").frame(maxWidth: .infinity)
            }
        }
    }

    var audioAddHome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(FrameLocalization.text("어떤 소리를 추가할까요?"))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(AudioEditorTab.sources, id: \.rawValue) { tab in
                    audioSourceCard(tab)
                }
            }
            Text(FrameLocalization.text("음원을 추가하면 타임라인에서 바로 길이와 음량을 조절할 수 있어요."))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }
    }

    func audioSourceCard(_ tab: AudioEditorTab) -> some View {
        Button { chooseAudioTab(tab) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: tab.icon).font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(AppTheme.accent).frame(height: 27)
                Text(FrameLocalization.text(tab.rawValue)).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.primaryText)
                Text(FrameLocalization.text(tab.subtitle)).font(.system(size: 10))
                    .foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(audioBusy)
        .accessibilityLabel(FrameLocalization.text(tab.rawValue) + ", " + FrameLocalization.text(tab.subtitle))
    }

    func audioIDs(_ value: String) -> [String] { value.split(separator: "|").map(String.init) }

    func toggleAudioFavorite(_ id: String) {
        var ids = audioIDs(audioFavorites)
        if ids.contains(id) { ids.removeAll { $0 == id } }
        else { ids.insert(id, at: 0) }
        audioFavorites = ids.joined(separator: "|")
    }

    func recordAudioRecent(_ id: String) {
        audioRecent = ([id] + audioIDs(audioRecent).filter { $0 != id }).prefix(30).joined(separator: "|")
    }

    var audioCollection: some View {
        let kind: AudioCatalogEntry.Kind? = audioTab == .music ? .music : audioTab == .effects ? .effect : nil
        let categories = ["전체"] + (audioTab == .music ? AudioCatalog.musicCategories.map { $0.0 } :
                                     audioTab == .effects ? AudioCatalog.soundCategories.map { $0.0 } : [])
        let ids: [String]? = audioTab == .favorites ? audioIDs(browseMemory.audioFavoritesScope == "즐겨찾기" ? audioFavorites : audioRecent) : nil
        let entries = AudioCatalog.filtered(kind: kind, category: audioCategory, search: audioSearch, ids: ids)
        let key = EditorBrowseKey(page: "audio:" + audioBrowsePage, category: audioCategory, search: audioSearch)
        return ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                        TextField(FrameLocalization.text("제목 · 분위기 검색"), text: audioSearchBinding(for: audioBrowsePage)).font(.system(size: 13))
                            .focused($audioSearchFocused).submitLabel(.search)
                        if !audioSearch.isEmpty {
                            Button { audioSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel(FrameLocalization.text("오디오 검색 지우기"))
                        }
                    }.padding(10).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                    if audioTab == .favorites {
                        HStack(spacing: 6) {
                            textSegment("즐겨찾기", selected: browseMemory.audioFavoritesScope == "즐겨찾기") { browseMemory.audioFavoritesScope = "즐겨찾기" }
                            textSegment("최근 사용", selected: browseMemory.audioFavoritesScope == "최근 사용") { browseMemory.audioFavoritesScope = "최근 사용" }
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(categories, id: \.self) { category in
                                    Button { audioCategory = category } label: {
                                        Text(verbatim: AudioCatalog.categoryTitle(category, language: editorLocale.identifier))
                                            .font(.system(size: 12, weight: .medium))
                                            .padding(.horizontal, 10).frame(height: 34)
                                            .foregroundStyle(audioCategory == category ? AppTheme.accent : AppTheme.secondaryText)
                                            .background(audioCategory == category ? AppTheme.accent.opacity(0.15) : AppTheme.elevated, in: Capsule())
                                    }.buttonStyle(.plain)
                                        .accessibilityAddTraits(audioCategory == category ? .isSelected : []).id(category)
                                }
                            }.scrollTargetLayout()
                        }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "audio.categories:" + audioBrowsePage), anchor: .leading)
                    }
                    HStack {
                        Text(FrameLocalization.format("%lld개", Int64(entries.count))).font(.system(size: 11, weight: .medium))
                        Spacer()
                        Text(FrameLocalization.text("앱 내장 · 직접 합성한 음원")).font(.system(size: 10))
                    }.foregroundStyle(AppTheme.secondaryText)
                }.id("audio.header")
                if entries.isEmpty {
                    VStack(spacing: 7) {
                    Image(systemName: audioTab == .favorites ? "star" : "magnifyingglass").font(.system(size: 25))
                    Text(verbatim: audioTab == .favorites && audioSearch.isEmpty ? FrameLocalization.text("아직 저장한 음원이 없어요") : FrameLocalization.text("검색 결과가 없어요")).font(.system(size: 12))
                    }.frame(maxWidth: .infinity).padding(22).foregroundStyle(AppTheme.secondaryText)
                }
                ForEach(entries) { entry in audioCatalogTile(entry).id(entry.id) }
            }.scrollTargetLayout().padding(12)
        }.editorBrowsePosition($browseMemory, key: key,
                              validIDs: ["audio.header"] + entries.map(\.id), preserveViewIdentity: true)
            .frame(maxHeight: .infinity).scrollDismissesKeyboard(.interactively)
    }

    func audioCatalogTile(_ entry: AudioCatalogEntry) -> some View {
        let active = auditionEntry?.id == entry.id
        let selected = active || browseMemory.audioSelection[audioBrowsePage] == entry.id
        let favorite = audioIDs(audioFavorites).contains(entry.id)
        let tempo = entry.bpm.map { "\(Int($0)) BPM · " } ?? ""
        let duration = entry.kind == .music ? entry.duration.timeLabel : FrameLocalization.format("%.2f초", entry.duration)
        let title = entry.displayTitle(language: editorLocale.identifier)
        let subtitle = entry.displayCategory(language: editorLocale.identifier) + " · " + tempo + duration
        return HStack(spacing: 9) {
            Button { browseMemory.audioSelection[audioBrowsePage] = entry.id; playAudioAudition(entry) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(AppTheme.accent.opacity(active ? 0.23 : 0.12))
                    if audioAssetLoading == entry.id {
                        ProgressView().tint(AppTheme.accent)
                    } else {
                        Image(systemName: active && audioPreviewPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    }
                }.frame(width: 44, height: 44)
            }.buttonStyle(.plain).disabled(audioBusy || recorder != nil)
                .accessibilityLabel(FrameLocalization.format(active && audioPreviewPlaying ? "%@ 일시정지" : "%@ 미리 듣기", title))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(verbatim: subtitle)
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { toggleAudioFavorite(entry.id) } label: {
                Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 15))
                    .foregroundStyle(favorite ? Color.yellow : AppTheme.secondaryText).frame(width: 40, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(favorite ? FrameLocalization.text("즐겨찾기 해제") : FrameLocalization.text("즐겨찾기 추가"))
            Button { browseMemory.audioSelection[audioBrowsePage] = entry.id; audioSearchFocused = false; insertAudioAsset(entry) } label: {
                Text(FrameLocalization.text("추가")).font(.system(size: 12, weight: .bold))
                    .frame(width: 48, height: 34).foregroundStyle(AppTheme.accentForeground)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                    .frame(width: 52, height: 44)
            }.buttonStyle(.plain).disabled(audioBusy || recorder != nil || project.duration <= 0)
                .accessibilityLabel(FrameLocalization.format("%@ 타임라인에 추가", title))
        }.frame(height: 44).padding(8)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? AppTheme.accent : Color.clear, lineWidth: 1))
    }

    // 재생 전, 로딩, 재생, 일시정지, 정지 모두 정확히 같은 높이를 사용합니다.
    var audioAuditionDock: some View {
        VStack(spacing: 4) {
            audioAuditionDockHeader
            audioAuditionDockWaveform
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(height: 92)
        .background(AppTheme.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(AppTheme.line).frame(height: 1)
        }
        .accessibilityIdentifier("editor.audio.previewDock")
    }

    var audioAuditionDockHeader: some View {
        let loading = audioAssetLoading != nil
        let pending = audioAssetLoading.flatMap { id in AudioCatalog.all.first { $0.id == id } }
        let title = (pending ?? auditionEntry)?.displayTitle(language: editorLocale.identifier)
            ?? FrameLocalization.text("미리 듣기")
        let status: String
        if loading { status = "음원 준비 중…" }
        else if auditionEntry == nil { status = "목록에서 재생 버튼을 눌러주세요" }
        else if audioPreviewPlaying { status = "미리 듣는 중" }
        else if audioPreviewDuration > 0 && audioPreviewTime >= audioPreviewDuration - 0.01 { status = "재생 완료" }
        else { status = "일시정지" }
        return HStack(spacing: 8) {
            Button {
                if let entry = auditionEntry { playAudioAudition(entry) }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(AppTheme.accent.opacity(0.14))
                    if loading {
                        ProgressView().tint(AppTheme.accent)
                    } else {
                        Image(systemName: audioPreviewPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    }
                }.frame(width: 40, height: 40)
                    .frame(width: 44, height: 44)
            }.buttonStyle(.plain)
                .disabled(auditionEntry == nil || audioBusy)
                .accessibilityLabel(audioPreviewPlaying ? FrameLocalization.text("미리 듣기 일시정지") : FrameLocalization.text("미리 듣기 재생"))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(FrameLocalization.text(status)).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button {
                if let entry = auditionEntry {
                    audioSearchFocused = false
                    insertAudioAsset(entry)
                }
            } label: {
                Text(FrameLocalization.text("추가")).font(.system(size: 12, weight: .bold))
                    .frame(width: 48, height: 34)
                    .foregroundStyle(AppTheme.accentForeground)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                    .frame(width: 52, height: 44)
            }.buttonStyle(.plain).disabled(auditionEntry == nil || audioBusy || project.duration <= 0)
                .accessibilityLabel(FrameLocalization.text("미리 듣는 음원을 타임라인에 추가"))
            Button(action: stopAudioAudition) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 19))
                    .foregroundStyle(AppTheme.secondaryText).frame(width: 44, height: 44)
            }.buttonStyle(.plain).disabled(auditionEntry == nil || audioBusy)
                .accessibilityLabel(FrameLocalization.text("미리 듣기 정지"))
        }.frame(height: 44)
    }

    var audioAuditionDockWaveform: some View {
        HStack(spacing: 5) {
            Text(verbatim: audioAuditionTimeLabel(audioPreviewTime))
                .frame(width: 44, alignment: .leading)
            if let url = auditionURL, audioPreviewDuration > 0 {
                AudioWaveformScrubber(url: url, sourceStart: 0, sourceLength: audioPreviewDuration,
                                      progress: audioPreviewTime / audioPreviewDuration, height: 28,
                                      onScrubbingChanged: { active in
                    handleAuditionScrubbing(active, url: url)
                }, seek: { fraction in
                    guard let audition = audioPreview, auditionURL == url else { return }
                    let target = min(audition.duration, max(0, fraction * audition.duration))
                    audition.currentTime = target
                    audioPreviewTime = target
                }).id(url)
            } else {
                // 로딩 중에도 실제 파형과 동일한 높이의 빈 영역을 유지합니다.
                RoundedRectangle(cornerRadius: 7).fill(AppTheme.background)
                    .overlay {
                        Text(verbatim: audioAssetLoading == nil ? FrameLocalization.text("파형 미리 보기") : FrameLocalization.text("준비 중…"))
                            .font(.system(size: 10)).lineLimit(1)
                    }.frame(height: 28)
            }
            Text(verbatim: audioAuditionTimeLabel(audioPreviewDuration))
                .frame(width: 44, alignment: .trailing)
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(AppTheme.secondaryText)
        .frame(height: 28)
    }

    func audioAuditionTimeLabel(_ time: Double) -> String {
        // 매우 짧은 효과음도 재생 시간을 구분할 수 있게 합니다.
        if audioPreviewDuration > 0, audioPreviewDuration < 1 {
            return FrameLocalization.format("%.2f초", max(0, time))
        }
        return time.timeLabel
    }

    func handleAuditionScrubbing(_ active: Bool, url: URL) {
        guard auditionURL == url, let audition = audioPreview else { return }
        if active {
            guard !auditionScrubbing else { return }
            auditionScrubbing = true
            auditionResumeOnScrubEnd = audioPreviewPlaying
            audition.pause()
            audioPreviewPlaying = false
        } else {
            guard auditionScrubbing else { return }
            auditionScrubbing = false
            let resume = auditionResumeOnScrubEnd
            auditionResumeOnScrubEnd = false
            if resume && audioPreviewTime < audition.duration - 0.001 {
                audioPreviewPlaying = audition.play()
            }
        }
    }

    func stopAudioAudition() {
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
                guard audioMode, project.id == projectID, scenePhase == .active else { return }
                // 원본 길이는 기존 음원과 동일합니다. 실제 소스 범위는 로드한 메타데이터를 따릅니다.
                recordAudioRecent(entry.id)
                let label = entry.kind == .music ? entry.displayTitle(language: editorLocale.identifier) : entry.title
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
    func audioDetailEditorLayout(size: CGSize, cue: AudioCue, tool: AudioEditTool) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        return EditorResizableSplit(size: size,
            storedFraction: sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: "오디오 상세 편집 영역",
            save: { saveSharedDetailFraction($0, landscape: landscape) },
            preview: VStack(spacing: 0) {
                AnyView(preview).frame(maxWidth: .infinity,maxHeight: .infinity)
                if tool != .keyframe, let range = audioRange(cue) {
                    standardSelectionTimeStrip(range: range.start...max(range.start,range.end))
                }
                playbackControls(showKeyframe: false)
            }, panel: audioDetailPanel(cue, tool: tool))
    }

    func audioDetailPanel(_ cue: AudioCue, tool: AudioEditTool) -> some View {
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: tool.rawValue,
                                  subtitle: cue.displayLabel(language: editorLocale.identifier), subtitleVerbatim: true) {
                if tool == .keyframe || tool == .speed {
                    EditorHeaderActionButton(.cancel, label: "오디오 변경 취소") {
                        closeAudioDetail(cue)
                    }
                } else {
                    EditorBackButton(label: "뒤로") {
                        closeAudioDetail(cue)
                    }
                }
            } trailing: {
                EditorHeaderActionButton(.confirm, label: "오디오 편집 완료") { confirmAudioDetail(cue, tool: tool) }
                    .disabled(tool == .speed && !canConfirmAudioSpeed(cue))
            }
            if tool == .keyframe { audioKeyframeHistoryButtons(cue) }
            audioDetailResetRow(cue, tool: tool).disabled(audioBusy || cue.locked == true)
            Divider()
            ScrollView(.vertical, showsIndicators: true) {
                audioCueControls(cue, tool: tool)
                    .disabled(audioBusy || cue.locked == true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .id(tool)
            }.frame(maxHeight: .infinity)
        }.background(AppTheme.surface)
            .alert(FrameLocalization.text("오디오 편집"), isPresented: Binding(
                get: { audioEditMessage != nil && !showTimelineManager },
                set: { if !$0 && !showTimelineManager { audioEditMessage = nil } }
            )) {
                Button(FrameLocalization.text("확인"), role: .cancel) { audioEditMessage = nil }
            } message: {
                Text(FrameLocalization.text(audioEditMessage ?? ""))
            }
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
                audioEditMessage = "클립의 위치나 길이가 바뀌었어요. 다시 확인해 주세요."
                return
            }
        }
        closeAudioDetail(cue)
    }

    func audioTimelinePanel(_ cue: AudioCue) -> some View {
        EditorSingleRowActions(back: returnToGeneralToolsKeepingSelection, memory: browseMemory, scope: EditorBrowseMemory.trackToolScope("audio",id:cue.id)) {
            audioQuickActions(cue)
        }.background(AppTheme.background)
        .accessibilityHint(cue.locked == true ? FrameLocalization.text("타임라인 트랙 메뉴에서 잠금을 해제할 수 있어요.")
            : cue.kind == "original" ? FrameLocalization.text("영상과 함께 이동 · 분할 · 속도 변경")
            : FrameLocalization.text("클립 꾹 누르고 좌우: 위치 이동 · 양끝 손잡이: 길이 조절"))
            .alert(FrameLocalization.text("오디오 편집"), isPresented: Binding(
                get: { audioEditMessage != nil && !showTimelineManager },
                set: { if !$0 && !showTimelineManager { audioEditMessage = nil } }
            )) {
                Button(FrameLocalization.text("확인"), role: .cancel) { audioEditMessage = nil }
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
        pausePlayback()
        audioSpeedDraft = nil
        audioFadeDraft = nil
        if tool == .speed, let cue = selectedAudioCue {
            guard !project.isLinkedOriginalAudio(cue.id) else { return }
            guard let range = audioRange(cue) else {
                audioEditMessage = "오디오 길이를 불러온 후 속도를 변경할 수 있어요."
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
            audioQuickButton("분할", icon: "scissors") { splitAudioCue(cue) }
                .disabled(linked || locked || audioBusy || !canSplitAudio(cue))
                .accessibilityHint(linked ? FrameLocalization.text("영상과 연결된 원본 소리는 영상에서 분할하세요.") : FrameLocalization.text("재생 위치가 오디오 트랙 안에 있을 때 분할할 수 있습니다."))
            audioQuickButton("속도", icon: "speedometer") { toggleAudioTimelineTool(.speed) }
                .disabled(linked || locked || audioBusy)
            audioQuickButton("음량", icon: "speaker.wave.2") { toggleAudioTimelineTool(.volume) }
                .disabled(locked || audioBusy)
            audioQuickButton("페이드", icon: "waveform.path") { toggleAudioTimelineTool(.fade) }
                .disabled(locked || audioBusy)
            audioQuickButton("복제", icon: "plus.square.on.square") { duplicateAudioCue(cue) }
                .disabled(linked || locked || audioBusy)
                .accessibilityHint(linked ? FrameLocalization.text("원본 소리를 연결 해제한 후 복제하세요.") : FrameLocalization.text("같은 트랙에서 선택한 오디오 바로 뒤에 복제하며 겹치는 뒤 클립만 이동합니다."))
            if linked {
                audioQuickButton("연결 해제", icon: "link", selected: true) { detachOriginalAudio(cue) }
                    .disabled(locked || audioBusy)
            } else if let owner = project.detachedOriginalOwner(for: cue) {
                audioQuickButton("재연결", icon: "link.badge.plus") { requestOriginalAudioReconnect(clipID: owner, preferredCueID: cue.id) }
                    .disabled(locked || audioBusy || project.detachedOriginalAudio(for: owner).contains(where: { $0.locked == true }))
            }
            if !linked {
                audioQuickButton("음성·소음", icon: "mic") { toggleAudioTimelineTool(.voice) }
                    .disabled(locked || audioBusy)
                audioQuickButton("재생 위치 맞추기", icon: "arrow.left.arrow.right") { moveAudioCueToPlayhead(cue) }
                    .disabled(locked || audioBusy)
                    .accessibilityLabel(FrameLocalization.text("재생 위치에 맞추기"))
                    .accessibilityHint(FrameLocalization.text("오디오 시작점을 현재 재생 위치에 맞춥니다."))
            }
            audioQuickButton("삭제", icon: "trash", destructive: true) { deleteAudioCue(cue) }
                .disabled(locked || audioBusy)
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
    }

    func audioLegacyTimelinePanel(_ file: String) -> some View {
        VStack(spacing: 4) {
            audioTrackHeader("배경 음악", subtitle: "이전 버전 오디오")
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
                    .accessibilityLabel(wantsPlayback ? FrameLocalization.text("프로젝트 일시정지") : FrameLocalization.text("프로젝트에서 듣기"))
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

    @ViewBuilder
    func audioCueControls(_ cue: AudioCue, tool: AudioEditTool) -> some View {
        switch tool {
        case .volume:
            VStack(alignment: .leading, spacing: 12) {
                AudioValueSlider(title: "클립 음량", value: Double(cue.volume), bounds: 0...1, step: 0.01,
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
                    Toggle(FrameLocalization.text("음악 자동 감소"), isOn: Binding(
                        get: { project.audioCue(id: cue.id)?.duckUnderVoice == true },
                        set: { enabled in updateAudioCue(cue.id) { $0.duckUnderVoice = enabled } }
                    )).tint(AppTheme.accent)
                    Text(FrameLocalization.text("내레이션이 재생되는 동안 이 음악의 음량을 자동으로 낮춥니다."))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Toggle(FrameLocalization.text("전체 적용"), isOn: $audioVolumeApplyAll).tint(AppTheme.accent)
                Text(verbatim: audioVolumeApplyAll ? (project.isLinkedOriginalAudio(cue.id) ? FrameLocalization.text("모든 연결된 메인 영상 원본 소리 (잠긴 클립 제외)") : FrameLocalization.text("같은 오디오 트랙의 모든 클립 (잠긴 클립 제외)")) : FrameLocalization.text("현재 클립만 적용"))
                    .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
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
                Text(FrameLocalization.text("오디오 길이를 불러온 후 조절할 수 있어요.")).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        case .speed:
            if let draft = audioSpeedDraft, let range = audioRange(cue) {
                if draft.matches(cue: cue, range: range) {
                    AudioSpeedSettings(draft: draft, maximumDuration: audioSpeedMaximumDuration(cue)) { value in
                        audioSpeedDraft?.selectRate(value)
                    }
                } else {
                    Text(FrameLocalization.text("오디오 구간이 변경되었어요. 속도 설정을 다시 열어 주세요."))
                        .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                }
            } else {
                Text(FrameLocalization.text("오디오 길이를 불러온 후 조절할 수 있어요.")).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        case .voice:
            VStack(alignment: .leading, spacing: 10) {
                Text(FrameLocalization.text("음성 변조")).font(.system(size: 12, weight: .semibold))
                audioChoiceRow([("낮게 −8", -8), ("낮게 −4", -4), ("원본", 0), ("높게 +4", 4), ("높게 +8", 8)],
                               current: cue.pitchSemitones ?? 0) { applyPitch(to: cue, semitones: $0) }
                Text(FrameLocalization.text("소음 완화")).font(.system(size: 12, weight: .semibold))
                audioChoiceRow([("끄기", 0), ("약하게", 0.35), ("보통", 0.65), ("강하게", 1)],
                               current: cue.noiseReduction ?? 0) { applyNoiseReduction(to: cue, amount: $0) }
                Text(FrameLocalization.text("원본을 보존하는 기존 오프라인 오디오 처리 기능이에요.")).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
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
            audioEditMessage = "오디오 길이를 불러온 후 복제할 수 있어요."
            return
        }
        guard audioLaneBounds(cue, range: range) != nil else {
            audioEditMessage = "같은 트랙의 클립 범위를 확인할 수 없거나 서로 겹쳐 있어요."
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
            audioEditMessage = "이 위치에는 클립 전체가 들어갈 공간이 없어요. 재생 위치를 같은 트랙의 빈 구간으로 옮겨 주세요."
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
        let candidates = audioVolumeApplyAll ? editorAudioCues.filter {
            linked ? project.isLinkedOriginalAudio($0.id) :
                (!project.isLinkedOriginalAudio($0.id) && $0.laneID == current.laneID)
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

    func audioKeyframeHistoryButtons(_ cue: AudioCue) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button { changeAudioKeyframeHistory(cue, undo: true) } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44).contentShape(Rectangle())
            }.disabled(audioKeyframeHistory.undoStack.isEmpty || audioBusy || cue.locked == true)
                .accessibilityLabel(FrameLocalization.text("오디오 키프레임 실행 취소")).keyboardShortcut("z", modifiers: .command)
            Button { changeAudioKeyframeHistory(cue, undo: false) } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 44,height: 44).contentShape(Rectangle())
            }.disabled(audioKeyframeHistory.redoStack.isEmpty || audioBusy || cue.locked == true)
                .accessibilityLabel(FrameLocalization.text("오디오 키프레임 다시 실행")).keyboardShortcut("z", modifiers: [.command,.shift])
        }.buttonStyle(.plain).padding(.horizontal, 8)
    }

    func audioKeyframeControls(_ cue: AudioCue) -> some View {
        let draft = audioKeyframeDraft ?? cue
        return VStack(alignment: .leading, spacing: 12) {
            if let range = audioRange(cue) {
                let inside = playhead >= range.start - AudioLaneLayout.tolerance && playhead <= range.end + AudioLaneLayout.tolerance
                let sourceTime = range.sourceStart + range.sourceLength * range.fraction(at: playhead)
                let points = (draft.volumePoints ?? []).filter {
                    $0.sourceTime >= range.sourceStart - 0.000001 && $0.sourceTime <= range.sourceStart + range.sourceLength + 0.000001
                }.sorted { $0.sourceTime < $1.sourceTime }
                let nearest = points.min { abs($0.sourceTime-sourceTime) < abs($1.sourceTime-sourceTime) }
                let key: AudioVolumePoint? = nearest.flatMap { abs($0.sourceTime-sourceTime) <= 1.0/60 ? $0 : nil }
                let previous = points.last { $0.sourceTime < sourceTime - 1.0/60 }
                let next = points.first { $0.sourceTime > sourceTime + 1.0/60 }
                let value = draft.volumeMultiplier(at: sourceTime)
                let times = points.map { range.time(at: ($0.sourceTime-range.sourceStart)/range.sourceLength) }
                standardSelectionTimeStrip(range: range.start...range.end, keys: times)
                GeometryReader { geo in
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(AppTheme.elevated)
                        Path { path in
                            for index in 0...100 {
                                let f = Double(index)/100
                                let level = draft.volumeMultiplier(at: range.sourceStart+range.sourceLength*f)
                                let p = CGPoint(x: geo.size.width*CGFloat(f), y: geo.size.height*(1-CGFloat(level)))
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
                            .position(x: geo.size.width*CGFloat(range.fraction(at: playhead)),y: geo.size.height/2)
                    }.padding(6)
                }.frame(height: 110).accessibilityLabel(FrameLocalization.text("음량 키프레임 선형 변화 그래프"))
                HStack(spacing: 5) {
                    mainClipAction("이전",icon:"backward.end.fill") {
                        if let previous { seek(to:range.time(at:(previous.sourceTime-range.sourceStart)/range.sourceLength)) }
                    }.disabled(previous == nil)
                    mainClipAction(key == nil ? "키 추가" : "키 삭제",icon:key == nil ? "diamond" : "diamond.fill",emphasized:true) {
                        editAudioKeyframeDraft(cue) {
                            if let key { $0.volumePoints?.removeAll { point in abs(point.sourceTime-key.sourceTime)<0.000001 } }
                            else { $0.setVolumePoint(at:sourceTime,value:value) }
                        }
                    }.disabled(!inside)
                    mainClipAction("다음",icon:"forward.end.fill") {
                        if let next { seek(to:range.time(at:(next.sourceTime-range.sourceStart)/range.sourceLength)) }
                    }.disabled(next == nil)
                }.padding(.top, 8)
                Toggle(FrameLocalization.text("키프레임 자동 추가"), isOn:$audioKeyframeAutoAdd).tint(AppTheme.accent)
                AudioValueSlider(title:"구간 음량",value:value,bounds:0...1,step:0.01,format:{ "\(Int(($0*100).rounded()))%" }) { next in
                    editAudioKeyframeDraft(cue, group: "volume:\(key?.sourceTime ?? sourceTime)") { $0.setVolumePoint(at:key?.sourceTime ?? sourceTime,value:next) }
                }.disabled(!inside || (!audioKeyframeAutoAdd && key == nil))
                Divider()
                let balance = draft.balance(at:sourceTime)
                let balanceKey = (draft.balancePoints ?? []).first { abs($0.sourceTime-sourceTime)<=1.0/60 }
                let balanceTimes = (draft.balancePoints ?? []).filter { $0.sourceTime >= range.sourceStart && $0.sourceTime <= range.sourceStart+range.sourceLength }
                Text(FrameLocalization.text("좌우 밸런스 키프레임")).font(.system(size:13,weight:.bold))
                standardSelectionTimeStrip(range:range.start...range.end,keys:balanceTimes.map { range.time(at:($0.sourceTime-range.sourceStart)/range.sourceLength) })
                AudioValueSlider(title:"좌우 밸런스",value:balance,bounds:-1...1,step:0.01,format:{
                    abs($0)<0.005 ? FrameLocalization.text("중앙") : ($0<0 ? "L " : "R ")+String(Int(abs($0)*100))+"%"
                }, resetValue: 0) { next in
                    editAudioKeyframeDraft(cue, group: "balance:\(balanceKey?.sourceTime ?? sourceTime)") { $0.setBalancePoint(at:balanceKey?.sourceTime ?? sourceTime,value:next) }
                }.disabled(!inside || (!audioKeyframeAutoAdd && balanceKey == nil))
                HStack {
                    Button(balanceKey == nil ? FrameLocalization.text("밸런스 키 추가") : FrameLocalization.text("밸런스 키 삭제")) {
                        editAudioKeyframeDraft(cue) {
                            if let balanceKey { $0.balancePoints?.removeAll { abs($0.sourceTime-balanceKey.sourceTime)<0.000001 } }
                            else { $0.setBalancePoint(at:sourceTime,value:balance) }
                        }
                    }.disabled(!inside)
                    Spacer()
                    Button(FrameLocalization.text("밸런스 전체 삭제"),role:.destructive) { editAudioKeyframeDraft(cue) { $0.balancePoints = nil } }
                        .disabled(draft.balancePoints?.isEmpty != false)
                }.font(.caption).buttonStyle(.bordered)
                Text(FrameLocalization.text("원본 소리를 스테레오로 준비해 좌우 채널 음량을 조정합니다. 키 변경 시 미리보기를 다시 준비합니다."))
                    .font(.caption2).foregroundStyle(AppTheme.secondaryText)
                EditorActionGrid {
                    mainClipAction("복사",icon:"doc.on.doc") { audioKeyframeCopiedValue = key?.value }.disabled(key == nil)
                    mainClipAction("붙여넣기",icon:"doc.on.clipboard") {
                        if let copied = audioKeyframeCopiedValue {
                            editAudioKeyframeDraft(cue) { $0.setVolumePoint(at:key?.sourceTime ?? sourceTime,value:copied) }
                        }
                    }.disabled(!inside || audioKeyframeCopiedValue == nil)
                    mainClipAction("전체 삭제",icon:"trash",destructive:true) {
                        editAudioKeyframeDraft(cue) { $0.volumePoints = nil }
                    }.disabled(draft.volumePoints?.isEmpty != false)
                }
                Text(FrameLocalization.text("기준 음량에 곱해지는 구간별 값입니다. 기존 선형 보간을 유지하며 완료 시 저장합니다."))
                    .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
            } else {
                Text(FrameLocalization.text("오디오 길이를 불러온 후 편집할 수 있어요.")).font(.footnote)
            }
        }
    }

    func audioLegacyMusicPanel(_ file: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(FrameLocalization.text("이전 버전의 배경 음악을 일반 오디오 트랙으로 변환하면 모든 편집 기능을 사용할 수 있어요."))
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            Button(FrameLocalization.text("오디오 트랙으로 변환")) { convertLegacyMusic(file) }
                .buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(audioBusy || audioDurations[file] == nil)
            HStack {
                Button(FrameLocalization.text("현재 위치로 이동")) {
                    pushUndo(); project.musicStart = audioAddStart; persist(); refreshPreview()
                }.buttonStyle(.bordered)
                Button(FrameLocalization.text("제거"), role: .destructive) {
                    pushUndo(); project.musicFile = nil; project.musicStart = nil; selectedTrack = nil; persist(); refreshPreview()
                }.buttonStyle(.bordered)
            }.disabled(audioBusy)
            if let duration = audioDurations[file], duration > 0 {
                let start = project.musicStart ?? 0
                let length = max(0, min(duration, project.duration - start))
                if length > 0 {
                    audioProjectWaveform(file: file, title: "배경 음악", range: AudioEditorRange(start: start, duration: length,
                                         sourceStart: audioSourceStarts[file] ?? 0, sourceLength: length))
                }
            }
        }
    }

    func convertLegacyMusic(_ file: String) {
        guard !audioBusy, project.musicFile == file, let duration = audioDurations[file], duration > 0 else { return }
        let cue = AudioCue(file: file, label: "배경 음악", start: project.musicStart ?? 0,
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
                    Text(verbatim: recorder == nil ? FrameLocalization.text("내레이션 녹음") : FrameLocalization.text("녹음 중")).font(.system(size: 15, weight: .semibold))
                    Text(FrameLocalization.format("시작 위치 %@", (recorder == nil ? playhead : recordingStart).timeLabel)).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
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
            }.frame(height: 10).accessibilityLabel(FrameLocalization.text("마이크 입력 레벨"))
            Button {
                if recorder != nil { finishRecording() }
                else { Task { await beginRecording() } }
            } label: {
                Label(recorder == nil ? FrameLocalization.text("녹음 시작") : FrameLocalization.text("녹음 완료"), systemImage: recorder == nil ? "record.circle" : "stop.circle.fill")
                    .font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.white).background(Color.red, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).disabled(preparingRecording || (recorder == nil && (audioBusy || playhead >= project.duration - 0.05)))
            Text(FrameLocalization.text("현재 재생 위치부터 녹음합니다. 영상 재생은 녹음 중 일시 정지되며, 영상 끝을 넘지 않도록 자동 종료합니다."))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
    }

    var audioImportPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(FrameLocalization.text("나만의 오디오"), systemImage: "folder").font(.system(size: 14, weight: .semibold))
            Text(FrameLocalization.text("파일 앱에서 음악이나 효과음을 선택하세요. 원본 파일은 수정하지 않습니다."))
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            audioActionTile("음악 파일 가져오기", icon: "music.note") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "music"; showMusicPicker = true
            }
            audioActionTile("효과음 파일 가져오기", icon: "waveform") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "effect"; showMusicPicker = true
            }
            Text(FrameLocalization.text("가져온 파일의 사용 권한은 사용자가 확인해야 합니다.")).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.disabled(audioBusy || recorder != nil)
    }

    var audioExtractPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(FrameLocalization.text("다른 영상에서 소리 가져오기")).font(.system(size: 14, weight: .semibold))
            Text(FrameLocalization.text("현재 프로젝트의 원본 소리는 이미 타임라인에 있어요. 그 클립을 선택하고 연결 해제하면 별도로 편집할 수 있습니다."))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            audioActionTile("기기의 다른 영상에서 추출", icon: "film") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "extracted"; showMusicPicker = true
            }.disabled(audioBusy)
        }
    }

    func videoHasOriginalAudio(_ clip: EditClip) -> Bool {
        guard !clip.isStillImage, let end = audioSourceEnds[clip.fileName] else { return false }
        return end > clip.start && (audioSourceStarts[clip.fileName] ?? 0) < clip.end
    }

    func originalAudioStatus(_ cue: AudioCue) -> String {
        let state: String
        if cue.kind == "original" { state = "영상과 연결됨" }
        else if cue.kind == "originalDetached" {
            state = project.detachedOriginalOwner(for: cue) == nil ? "분리된 원본 오디오" : "영상 연결 해제됨"
        } else { state = "오디오 클립" }
        if cue.locked == true { return FrameLocalization.text(state) + FrameLocalization.text(" · 잠김") }
        if cue.muted == true { return FrameLocalization.text(state) + FrameLocalization.text(" · 음소거") }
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
                message: "선택한 영상의 원본 소리를 다시 활성화합니다. 기존 독립 오디오나 배경 음악은 유지되며, 재생 구간이 겹치면 함께 들릴 수 있습니다.")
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
        var warnings = [FrameLocalization.text("오디오의 위치·길이·속도가 현재 영상에 맞춰집니다.")]
        if related.count > 1 {
            warnings.append(FrameLocalization.format("분리된 오디오 %@개가 하나의 원본 소리로 바뀝니다. 기준 조각의 음량·페이드 설정만 유지됩니다.", String(describing: related.count)))
        } else {
            warnings.append(FrameLocalization.text("음량과 페이드는 유지합니다."))
        }
        if hasProcessing { warnings.append(FrameLocalization.text("음성 변조·소음 완화 등 원본 연결에서 지원하지 않는 설정은 해제됩니다.")) }
        if offset == nil && chosen.volumePoints?.isEmpty == false { warnings.append(FrameLocalization.text("이전 음원의 시간축을 확인할 수 없어 일부 음량 키프레임은 유지할 수 없습니다.")) }
        return OriginalAudioReconnectRequest(clipID: clipID, preferredCueID: chosen.id, expected: expected, related: related,
            sourceOffset: offset, requiresConfirmation: related.count > 1 || !timingMatches || hasProcessing,
            message: warnings.joined(separator: "\n\n"))
    }

    func requestOriginalAudioReconnect(clipID: UUID, preferredCueID: UUID? = nil) {
        guard !audioBusy else { return }
        guard let request = makeOriginalAudioReconnectRequest(clipID: clipID, preferredCueID: preferredCueID) else {
            audioLinkError = "원본 영상이나 오디오 구간을 확인할 수 없어요. 잠긴 오디오가 있다면 먼저 잠금을 해제해 주세요."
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
        activeTool = "오디오"; inspectorOpen = true
    }

    func completeOriginalAudioReconnect(_ request: OriginalAudioReconnectRequest) {
        audioReconnectRequest = nil
        showAudioReconnectConfirmation = false
        guard !audioBusy,
              makeOriginalAudioReconnectRequest(clipID: request.clipID, preferredCueID: request.preferredCueID) == request else {
            audioLinkError = "오디오 상태가 변경되었어요. 다시 선택해 주세요."
            return
        }
        let previousOrder = studioLanes.map { $0.id.storageID }
        let originalLane = TrackKind.cue(project.id)
        let detachedLane = TrackKind.cue(request.clipID)
        let selectedRelated = request.related.contains { selectedTrack == .cue($0.id) }
        var updated = project
        guard updated.reconnectOriginalAudio(id: request.clipID, preferredCueID: request.preferredCueID,
                                             sourceOffset: request.sourceOffset) else {
            audioLinkError = "원본 오디오를 재연결하지 못했어요."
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
                detached.label = cue.label + " · 분리됨" // 기존 프로젝트 포맷의 안정적인 라벨; 표시 시 번역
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
        guard !processingPitch, cue.locked != true,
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
        Task {
            defer { processingPitch = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try AudioPitchRenderer.render(source: source, destination: destination, semitones: semitones, noiseReduction: noiseReduction)
                }.value
                guard project.id == projectID, let current = project.cues?.firstIndex(where: { $0.id == cue.id }), project.cues?[current] == cue else { throw AudioPitchError.changed }
                pushUndo(); project.cues?[current].file = outputName
                project.cues?[current].pitchOriginalFile = original; project.cues?[current].pitchSemitones = semitones == 0 ? nil : semitones
                project.cues?[current].noiseReduction = noiseReduction == 0 ? nil : noiseReduction
                persist(); refreshPreview()
            } catch {
                try? FileManager.default.removeItem(at: destination)
                importError = error.localizedDescription
            }
        }
    }

    func addCue(_ cue: AudioCue, refresh: Bool = true) {
        pushUndo()
        project.cues = (project.cues ?? []) + [cue]
        selectAddedAudio(cue)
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
            importError = "설정에서 마이크 접근을 허용해 주세요."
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
            catch { importError = FrameLocalization.format("녹음/재생 전환 실패: %@", error.localizedDescription); return }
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
                let cue = AudioCue(file: name, label: "내레이션", start: start,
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
                    importError = FrameLocalization.format("녹음은 저장했습니다. 재생 오디오 세션을 다시 준비하지 못했어요: %@", sessionError.localizedDescription)
                }
            } catch {
                // 실패한 신규 파일만 정리하고 기존 프로젝트나 원본 미디어는 보존합니다.
                try? FileManager.default.removeItem(at: url)
                importError = FrameLocalization.format("녹음 파일을 추가하지 못했습니다: %@", compositionErrorDetails(error))
            }
        }
    }
}
