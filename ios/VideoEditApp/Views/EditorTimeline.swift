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
    private var canHandleTimelineKeyboard: Bool {
        !textMode && !textFocused && !previewLoading && previewError == nil &&
        player.currentItem != nil && previewObjectDraft == nil && advancedVisualDraft == nil &&
        timelineRenameID == nil && !importing && !audioBusy && !generatingCaptions &&
        captionReview == nil && !showSubtitleTranslation && !showSubtitleGroups && advancedTask == nil && !showExport
    }

    var mediaMetadataKey: String { editorProject.mediaMetadataKey }

    // 화면 접근 순서대로 작업을 제출하고 동시에 세 원본까지만 메타데이터를 읽습니다.
    // 재생 시작/정지와 독립적으로 타임라인의 원본 소리 행을 준비합니다.
    nonisolated static func readTimelineAudioMetadata(_ url: URL) async -> (start: Double?, end: Double?, silent: Bool) {
        for attempt in 0..<2 {
            if Task.isCancelled { break }
            do {
                let asset = AVURLAsset(url: url)
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                    return (nil, nil, true)
                }
                let range = try await track.load(.timeRange)
                guard range.start.seconds.isFinite, range.end.seconds.isFinite, range.duration.seconds > 0 else { continue }
                return (max(0, range.start.seconds), max(0, range.end.seconds), false)
            } catch {
                if attempt == 0 { try? await Task.sleep(for: .milliseconds(250)) }
            }
        }
        return (nil, nil, false)
    }

    @MainActor
    func loadTrackMetadata() async {
        guard !Task.isCancelled else { return }
        let metadataProject = project
        var offset = 0.0
        var ordered: [(file: String, distance: Double)] = []
        for clip in metadataProject.clips {
            let end = offset + clip.duration
            ordered.append((clip.fileName, max(0, max(offset - playhead, playhead - end))))
            offset = end
        }
        for cue in metadataProject.cues ?? [] { ordered.append((cue.file, abs(cue.start - playhead))) }
        for layer in metadataProject.videoLayers ?? [] { ordered.append((layer.clip.fileName, abs(layer.start - playhead))) }
        if let music = metadataProject.musicFile { ordered.append((music, abs((metadataProject.musicStart ?? 0) - playhead))) }
        var seen = Set<String>()
        let files = ordered.sorted { $0.distance < $1.distance }.map { $0.file }.filter {
            audioDurations[$0] == nil && !audioFilesWithoutSound.contains($0) && seen.insert($0).inserted
        }
        let urls = files.map { (file: $0, url: library.projectFile($0, projectID: metadataProject.id)) }
        await withTaskGroup(of: (String, Double?, Double?, Bool).self) { group in
            var next = min(3, urls.count)
            for item in urls.prefix(next) {
                group.addTask(priority: .utility) {
                    let result = await Self.readTimelineAudioMetadata(item.url)
                    return (item.file, result.start, result.end, result.silent)
                }
            }
            var pending: [(String, Double?, Double?, Bool)] = []
            var lastPublish = 0.0
            func publish() {
                guard !Task.isCancelled, !pending.isEmpty, !showExport, scenePhase != .background else { return }
                var starts = audioSourceStarts, ends = audioSourceEnds, durations = audioDurations
                var silentFiles = audioFilesWithoutSound
                for (file,start,end,silent) in pending {
                    if silent { silentFiles.insert(file) }
                    else if let start, let end, end > start {
                        starts[file] = start; ends[file] = end; durations[file] = end-start
                    }
                }
                audioSourceStarts = starts; audioSourceEnds = ends; audioDurations = durations
                audioFilesWithoutSound = silentFiles
                pending.removeAll(keepingCapacity: true)
                lastPublish = ProcessInfo.processInfo.systemUptime
            }
            while let (file, start, end, silent) = await group.next() {
                if Task.isCancelled { group.cancelAll(); return }
                pending.append((file,start,end,silent))
                if pending.count >= 6 || ProcessInfo.processInfo.systemUptime-lastPublish >= 0.08 { publish() }
                if next < urls.count {
                    let item = urls[next]; next += 1
                    group.addTask(priority: .utility) {
                        let result = await Self.readTimelineAudioMetadata(item.url)
                        return (item.file, result.start, result.end, result.silent)
                    }
                }
            }
            if !Task.isCancelled { publish() }
        }
        for layer in metadataProject.videoLayers ?? [] where pipSizes[layer.id] == nil {
            guard !Task.isCancelled, !showExport, scenePhase != .background else { return }
            let asset = AVURLAsset(url: library.mediaURL(for: layer.clip, projectID: metadataProject.id))
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform), !Task.isCancelled,
               !showExport, scenePhase != .background,
               project.videoLayers?.contains(where: { $0.id == layer.id && $0.clip.fileName == layer.clip.fileName }) == true {
                pipSizes[layer.id] = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            }
        }
    }

    // Revision identity is O(1); metadata dictionaries only change after actual loading.
    func ensureTimelineReadCache() {
        let cache = timelineReadCache
        if cache.state == editorProject, cache.internalGroup == compoundInternalGroup, cache.localeIdentifier == editorLocale.identifier, cache.audioStarts == audioSourceStarts,
           cache.audioEnds == audioSourceEnds, cache.audioDurations == audioDurations { return }
        let duration = editorDuration
        let projectChanged = cache.state != editorProject
        cache.duration = duration
        cache.state = editorProject
        cache.internalGroup = compoundInternalGroup
        cache.localeIdentifier = editorLocale.identifier
        cache.audioStarts = audioSourceStarts
        cache.audioEnds = audioSourceEnds
        cache.audioDurations = audioDurations
        func cueRange(_ cue: AudioCue) -> AudioEditorRange? {
            AudioEditorRange.make(cue: cue, sourceEnd: audioSourceEnds[cue.file],
                sourceBeginning: audioSourceStarts[cue.file] ?? 0, projectDuration: duration)
        }
        cache.cues = project.linkedOriginalAudioCues.filter {
            audioSourceEnds[$0.file] != nil && cueRange($0) != nil
        } + (project.cues ?? [])
        cache.cueByID = Dictionary(cache.cues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // 오디오 메타데이터의 개별 완료는 메인 클립의 배치/색인을 다시 만들지 않습니다.
        if projectChanged {
            var cursor = 0.0
            cache.mainSegments = project.clips.map { clip in
                defer { cursor += clip.duration }
                return TimelineMainSegment(clip: clip, start: cursor)
            }
            cache.mainIndex = FrameIntervalIndex(cache.mainSegments) { ($0.start, $0.start+$0.clip.duration) }
            cache.mainIndices = Dictionary(cache.mainSegments.enumerated().map { ($0.element.id,$0.offset) }, uniquingKeysWith: { first, _ in first })
        }
        var rows: [StudioTrack] = []
        let pipRows = project.pipTimelineRows
        for (index, layer) in (project.videoLayers ?? []).enumerated() {
            rows.append(StudioTrack(id: .pip(layer.id), title: AppString.videoValue_423d48.format( String(describing: index + 2)), icon: "rectangle.on.rectangle",
                                    color: AppTheme.video, start: layer.start, end: min(duration, layer.start + layer.clip.duration), editableEdges: true,
                                    laneID: pipRows[layer.id].map { .pip($0) }))
        }
        let textRows = project.overlayTimelineRows
        for item in project.canvasOverlays {
            let interval = item.interval(duration: duration)
            rows.append(StudioTrack(id: .overlay(item.id), title: item.displayLabel(language: editorLocale.identifier), icon: item.drawing != nil ? "pencil.tip" : item.text == nil ? "star.fill" : "textformat",
                                    color: item.drawing != nil ? AppTheme.accent : item.text == nil ? AppTheme.sticker : AppTheme.text,
                                    start: interval.lowerBound, end: interval.upperBound, editableEdges: true,
                                    laneID: textRows[item.id].map { .overlay($0) }))
        }
        if let file = project.musicFile {
            let start = project.musicStart ?? 0
            rows.append(StudioTrack(id: .music, title: AppString.backgroundMusic.localized, icon: "music.note", color: AppTheme.audio,
                                    start: start, end: min(duration, start + (audioDurations[file] ?? 0)), editableEdges: false))
        }
        for cue in cache.cues {
            let range = cueRange(cue)
            let start = range?.start ?? min(duration, max(0, cue.start))
            rows.append(StudioTrack(id: .cue(cue.id), title: cue.displayLabel(language: editorLocale.identifier), icon: cue.kind == "original" ? "link" : cue.kind == "originalDetached" ? "link.badge.plus" : cue.kind == "music" ? "music.note" : "waveform", color: AppTheme.audio,
                                    start: start, end: range?.end ?? start,
                                    editableEdges: cue.kind != "original" && audioSourceEnds[cue.file] != nil && range != nil, laneID: .cue(cue.laneID)))
        }
        // 병합 영상과 연결된 원본 오디오만 표시 단위로 묶습니다.
        // 실제 cue, 원본 파일, 믹스 및 ID는 변경하지 않습니다.
        cache.compoundAudioRows = [:]
        cache.compoundAudioLeaders = [:]
        cache.compoundAudioStates = [:]
        if let internalGroup = compoundInternalGroup {
            let members = Set(project.compoundMembers(for: internalGroup).map(\.id))
            rows = rows.filter { row in
                guard case .cue(let id) = row.id, members.contains(id) else { return false }
                return cache.cueByID[id]?.kind == "original"
            }
        } else {
            let grouped = Dictionary(grouping: cache.mainSegments.filter { $0.clip.compoundGroupID != nil }) {
                $0.clip.compoundGroupID!
            }
            let groupByMember = Dictionary(cache.mainSegments.compactMap { segment in
                segment.clip.compoundGroupID.map { (segment.id, $0) }
            }, uniquingKeysWith: { first, _ in first })
            var displayed: [StudioTrack] = []
            for row in rows {
                if case .cue(let id) = row.id, cache.cueByID[id]?.kind == "original",
                   let group = groupByMember[id] {
                    cache.compoundAudioRows[group, default: []].append(row)
                } else { displayed.append(row) }
            }
            for (group, children) in cache.compoundAudioRows {
                guard let members = grouped[group], let first = members.first, let last = members.last,
                      !children.isEmpty else { continue }
                cache.compoundAudioLeaders[group] = first.id
                let linked = members.map(\.clip).filter { $0.originalAudioDetached != true && !$0.isStillImage }
                cache.compoundAudioStates[group] = TimelineManagedTrackState(count: linked.count,
                    lockedCount: linked.filter { $0.originalAudioSettings?.locked == true }.count,
                    hiddenCount: linked.filter { $0.compoundAudioMuted == true || $0.originalAudioSettings?.muted == true }.count)
                displayed.append(StudioTrack(id: .cue(group), title: AppString.compoundAudio.localized,
                    icon: "link", color: AppTheme.audio, start: first.start,
                    end: last.start + last.clip.duration, editableEdges: false, laneID: .cue(project.id)))
            }
            rows = displayed
        }
        cache.tracks = rows
        cache.rowByID = Dictionary(rows.map { ($0.id,$0) }, uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(grouping: rows, by: { $0.rowID })
        let originalKey = TrackKind.cue(project.id).storageID
        let stored = project.timelineTrackOrder ?? []
        let preferred = stored.contains(originalKey) ? stored : [originalKey] + stored
        let order = TimelineTrackOrder.resolved(stored: preferred, available: rows.map { $0.rowID.storageID })
        let ids = Dictionary(rows.map { ($0.rowID.storageID, $0.rowID) }, uniquingKeysWith: { first, _ in first })
        cache.lanes = order.compactMap { key in
            guard let id = ids[key], let clips = groups[id] else { return nil }
            return StudioLane(id: id, clips: clips.sorted { $0.start < $1.start })
        }
        cache.lanePositions = Dictionary(cache.lanes.enumerated().map { ($0.element.id, $0.offset) },
                                         uniquingKeysWith: { first, _ in first })
        cache.laneIndexes = cache.lanes.reduce(into: [:]) { result, lane in
            result[lane.id] = FrameIntervalIndex(lane.clips) { ($0.start,$0.end) }
        }
    }

    var editorAudioCues: [AudioCue] { ensureTimelineReadCache(); return timelineReadCache.cues }
    func audioCue(id: UUID) -> AudioCue? { ensureTimelineReadCache(); return timelineReadCache.cueByID[id] }
    func isLinkedOriginalTrack(_ id: TrackKind) -> Bool {
        guard case .cue(let cueID) = id else { return false }
        ensureTimelineReadCache()
        if timelineReadCache.compoundAudioRows[cueID] != nil { return true }
        guard let index = timelineReadCache.mainIndices[cueID] else { return false }
        return project.clips[index].originalAudioDetached != true
    }
    var studioTracks: [StudioTrack] { ensureTimelineReadCache(); return timelineReadCache.tracks }
    var studioLanes: [StudioLane] { ensureTimelineReadCache(); return timelineReadCache.lanes }

    // 렌더링은 비동기로 전달되는 global frame이 아니라 현재 GeometryReader의 폭을 사용합니다.
    func timelineRenderCenter(width: CGFloat, pps: CGFloat) -> Double {
        timelineScopeStart + TimelineZoomLayout.center(playhead: playhead - timelineScopeStart, offset: timelineViewportOffset,
            duration: timelineScopeDuration, width: width, zoom: pps / 60,
            overviewPinned: timelineOverviewPinned)
    }

    func visibleMainSegments(width: CGFloat, pps: CGFloat) -> [TimelineMainSegment] {
        ensureTimelineReadCache()
        guard width > 0, pps > 0 else { return [] }
        let half = Double(width / (2*pps))
        let center = timelineRenderCenter(width: width, pps: pps)
        var segments = timelineReadCache.mainIndex.overlapping(from: center-half, to: center+half)
        if let plan = mainReorderPlan, plan.neighborShift != 0 {
            let shifted = timelineReadCache.mainIndex.overlapping(from: center-half-plan.neighborShift, to: center+half-plan.neighborShift)
            var ids = Set(segments.map(\.id))
            segments += shifted.filter { ids.insert($0.id).inserted }
        }
        // A held/trimmed clip must keep its identity even as edge autoscroll moves its original range offscreen.
        for id in [selectedClipID, clipDragID, trimDragClipID].compactMap({ $0 }) {
            if !segments.contains(where: { $0.clip.id == id }),
               let segment = timelineReadCache.mainSegments.first(where: { $0.clip.id == id }) {
                segments.append(segment)
            }
        }
        return segments
    }

    func visibleMainLaneEntries(width: CGFloat, pps: CGFloat) -> [TimelineMainLaneEntry] {
        let segments = visibleMainSegments(width: width, pps: pps).filter { compoundInternalGroup == nil || $0.clip.compoundGroupID == compoundInternalGroup }
        var groups: Set<UUID> = []
        return segments.compactMap { segment in
            guard let group = segment.clip.compoundGroupID, compoundInternalGroup != group else {
                return TimelineMainLaneEntry(id: segment.id, members: [segment], collapsed: false)
            }
            guard groups.insert(group).inserted, let index = timelineReadCache.mainIndices[segment.id] else { return nil }
            let all = timelineReadCache.mainSegments
            var first = index, last = index
            while first > 0 && all[first-1].clip.compoundGroupID == group { first -= 1 }
            while last+1 < all.count && all[last+1].clip.compoundGroupID == group { last += 1 }
            return TimelineMainLaneEntry(id: group, members: Array(all[first...last]), collapsed: true)
        }
    }

    func mainDragShift(_ id: UUID) -> Double {
        guard let index = timelineReadCache.mainIndices[id], let plan = mainReorderPlan else { return 0 }
        return plan.offset(index: index)
    }

    func updateMainReorderPlan(_ id: UUID, delta: Double) {
        ensureTimelineReadCache()
        guard let source = timelineReadCache.mainIndices[id] else { return }
        mainReorderPlan = TimelineMainReorderPlan.make(segments: timelineReadCache.mainSegments, source: source, delta: delta, internalGroup: compoundInternalGroup)
    }

    func visibleLaneClips(_ lane: StudioLane, width: CGFloat, pps: CGFloat) -> [StudioTrack] {
        ensureTimelineReadCache()
        guard width > 0, pps > 0 else { return [] }
        let half = Double(width / (2*pps))
        let center = timelineRenderCenter(width: width, pps: pps)
        var clips = timelineReadCache.laneIndexes[lane.id]?.overlapping(from: center-half,to: center+half) ?? []
        if let plan = mainReorderPlan {
            var ids = Set(clips.map(\.id))
            if plan.neighborShift != 0 {
                let shifted = timelineReadCache.laneIndexes[lane.id]?.overlapping(from:center-half-plan.neighborShift,to:center+half-plan.neighborShift) ?? []
                clips += shifted.filter { isLinkedOriginalTrack($0.id) && ids.insert($0.id).inserted }
            }
            if let id = clipDragID,
               let row = timelineReadCache.rowByID[.cue(id)] ?? timelineReadCache.rowByID[.cue(project.clips.first(where: { $0.id == id })?.compoundGroupID ?? id)], row.rowID == lane.id,
               isLinkedOriginalTrack(row.id), ids.insert(row.id).inserted { clips.append(row) }
        }
        // 드래그 대상으로 선택된 클립의 동일 뷰와 제스처를 유지합니다.
        for id in [trackDrag?.id, selectedTrack].compactMap({ $0 }) {
            if let row = timelineReadCache.rowByID[id], row.rowID == lane.id,
               !clips.contains(where: { $0.id == row.id }) { clips.append(row) }
        }
        return clips
    }

    @inline(never)
    func timelineContent(compact: Bool, streamlined: Bool = false) -> AnyView {
        var content = timelineContentBase(compact: compact, streamlined: streamlined)
        content = timelineKeyboardContent(content)
        content = timelineSettingsContent(content)
        content = timelineMoveTask(content)
        content = timelineTrimTask(content)
        content = timelineScrubLifecycle(content)
        return content
    }

    @inline(never)
    private func timelineContentBase(compact: Bool, streamlined: Bool) -> AnyView {
        AnyView(
        VStack(spacing: 0) {
            if !streamlined {
            HStack(spacing: 4) {
                if !compact { Text(AppString.timeline.localized).lineLimit(1).font(.system(size: 12, weight: .bold)) }
                if let drag = trackDrag, drag.leading == nil,
                   let row = studioTracks.first(where: { $0.id == drag.id }) {
                    Text(AppString.valueS_ea3f2f.format( displayRange(row).lowerBound))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                        .accessibilityLabel(AppString.clipStart.localized)
                } else {
                    Text(verbatim: timelineCollapsedGroups.isEmpty ? AppString.valueTracks.format( String(describing: studioLanes.count + 1)) : AppString.valueValue_a8af9c.format( String(describing: visibleStudioLanes.count + 1), String(describing: studioLanes.count + 1))).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
                Menu {
                    ForEach(TimelineAudioLaneHeight.allCases, id: \.self) { value in
                        Button { setTimelineDensity(value) } label: {
                            Label(FrameLocalization.text(value.title), systemImage: timelineDensity == value ? "checkmark" : "arrow.up.and.down")
                        }
                    }
                    if compact {
                        Button { zoomTimeline(by: 1, fit: true) } label: {
                            Label(AppString.fitTimeline.localized, systemImage: "arrow.left.and.right")
                        }
                    }
                    Button { pausePlayback(); showTimelineManager = true } label: {
                        Label(AppString.manageTracks.localized, systemImage: "list.bullet")
                    }
                    Section(AppString.showGroups.localized) {
                        ForEach(TimelineLaneGroup.allCases, id: \.self) { group in
                            Button { toggleTimelineGroup(group) } label: {
                                Label(group.titleKey.localized, systemImage: timelineCollapsedGroups.contains(group) ? "chevron.right" : "chevron.down")
                            }
                        }
                    }
                } label: { Image(systemName: "slider.horizontal.3").frame(width: 34, height: 44) }
                    .accessibilityLabel(AppString.timelineAndTrackSettings.localized)
                Button { zoomTimeline(by: 1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 40, height: 44) }.accessibilityLabel(AppString.zoomOutTimeline.localized)
                Button { zoomTimeline(by: 1.5) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 40, height: 44) }.accessibilityLabel(AppString.zoomInTimeline.localized)
                Button {
                    finishMotionEditor(save:true)
                    openMainMediaPicker()
                } label: {
                    Group {
                        if compact { Image(systemName: "plus").frame(width: 32, height: 32) }
                        else { Label(AppString.videosAndPhotos.localized, systemImage: "plus").padding(.horizontal, 10).frame(height: 32) }
                    }.font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.disabled(importing).accessibilityLabel(AppString.addMainVideoOrPhoto.localized).accessibilityIdentifier("editor.addTrack")
            }.padding(.horizontal, 8).foregroundStyle(AppTheme.primaryText)
                .frame(height: compact ? EditorAdaptiveLayout.compactTimelineHeaderHeight : 44)
            }
            timelineContentGeometry(compact: compact, streamlined: streamlined)
            if !compact && !streamlined {
                HStack {
                    Text("\((playhead - timelineScopeStart).timeLabel) / \(timelineScopeDuration.timeLabel)").monospacedDigit()
                    Spacer()
                    Button { zoomTimeline(by: 1, fit: true) } label: { Label(AppString.fitTimeline.localized, systemImage: "arrow.left.and.right").frame(minHeight: 30) }
                }.font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
            }
        }.padding(.top, compact ? EditorAdaptiveLayout.compactTimelineTopPadding : 3).background(AppTheme.surface).accessibilityIdentifier("editor.timeline")
            .tutorialHighlight(tutorialStep == .scrub || tutorialStep == .zoom || tutorialStep == .reorder ||
                tutorialStep == .secondKey || tutorialTip == .timeline ||
                (compoundSelecting && (tutorialStep == .merge || tutorialStep == .multicam)), priority: -1)
        )
    }

    @inline(never)
    private func timelineContentGeometry(compact: Bool, streamlined: Bool) -> AnyView {
        AnyView(
            GeometryReader { proxy in
                let rulerHeight: CGFloat = compact || streamlined ? EditorAdaptiveLayout.compactTimelineRulerHeight : 26
                let header = TimelineTrackHeaderLayout(available: proxy.size.width, compact: compact, preference: timelineHeaderExpandedPreference)
                let labelWidth = header.width
                let width = max(1, proxy.size.width - labelWidth)
                let zoom = (timelineHeldClip != nil || timelinePanTrim != nil) ? timelineZoom :
                    TimelineZoomLayout.resolvedZoom(duration: timelineScopeDuration, width: width,
                                                    requested: timelineZoom, fitActive: timelineFitActive)
                let pps = timelineScrubPPS ?? (60 * zoom)
                let center = timelineRenderCenter(width: width, pps: pps)
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        timelineHeaderOptions(header: header, available: proxy.size.width).frame(width: labelWidth)
                        studioRuler(width: width, pps: pps)
                    }.frame(height: rulerHeight)
                    ZStack(alignment: .topLeading) {
                        timelineLanes(width: width, labelWidth: labelWidth, pps: pps)
                            .frame(height: max(0, proxy.size.height - rulerHeight))
                            .background(GeometryReader { geometry in
                                Color.clear
                                    .onAppear { updateTimelineViewport(geometry.frame(in: .global), labelWidth: labelWidth) }
                                    .onChange(of: geometry.frame(in: .global)) { _, frame in
                                        updateTimelineViewport(frame, labelWidth: labelWidth)
                                    }
                                    .onChange(of: labelWidth) { _, next in
                                        updateTimelineViewport(geometry.frame(in: .global), labelWidth: next)
                                    }
                            })
                        let cursorWidth: CGFloat = timelineKeyframeSnap.latched == nil && timelineLayerSnap.latched == nil ? 2 : 4
                        Rectangle().fill(AppTheme.accent).frame(width: cursorWidth)
                            .frame(maxHeight: .infinity).offset(x: labelWidth + width / 2 - cursorWidth / 2 - CGFloat(center - playhead) * pps)
                            .transaction { $0.animation = nil; $0.disablesAnimations = true }
                            .allowsHitTesting(false)
                        if timelineSnapIsEnabled, let guide = trimMagneticGuideTime {
                            let x = labelWidth + width / 2 - CGFloat(center - guide) * pps
                            if x >= labelWidth && x <= labelWidth + width {
                                Rectangle().fill(AppTheme.accent).frame(width: 3)
                                    .frame(maxHeight: .infinity).offset(x: x - 1.5)
                                    .transaction { $0.animation = nil; $0.disablesAnimations = true }
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(MagnificationGesture().updating($timelineZoomGestureActive) { _, active, _ in
                    active = true
                }.onChanged { scale in
                    guard timelineHeldClip == nil, timelinePanTrim == nil, trackRowDrag == nil, scrubStart == nil else { return }
                    guard scale.isFinite, scale > 0 else { return }
                    timelineFitActive = false
                    timelineZoom = min(TimelineZoomLayout.maximum, max(TimelineZoomLayout.minimum(duration: timelineScopeDuration, width: width), lastScale * scale))
                    timelineZoomDirty = true
                }.onEnded { _ in
                    let changed = abs(lastScale - timelineZoom) > 0.001
                    lastScale = timelineZoom
                    checkpointTimelineZoom()
                    advanceTutorialGesture(.zoom, changed: changed)
                })
            }
        )
    }

    @inline(never)
    private func timelineKeyboardContent(_ content: AnyView) -> AnyView {
        let focused = AnyView(content
        // Keyboard transport is scoped to the focused timeline, not global shortcuts that
        // would steal Space or arrows from title, caption, numeric and other text inputs.
        .focusable(!textMode && !textFocused)
        .onKeyPress(keys: Set<KeyEquivalent>([EditorShortcutHint.playPause.key]), phases: KeyPress.Phases.down) { (_: KeyPress) -> KeyPress.Result in
            guard canHandleTimelineKeyboard else { return .ignored }
            togglePlayback()
            return .handled
        }
        .onKeyPress(keys: Set<KeyEquivalent>([EditorShortcutHint.previousFrame.key, EditorShortcutHint.nextFrame.key]), phases: [.down, .repeat]) { (key: KeyPress) -> KeyPress.Result in
            guard canHandleTimelineKeyboard else { return .ignored }
            let lower = detailPlaybackRange?.lowerBound ?? 0
            let upper = max(lower, detailPlaybackRange?.upperBound ?? editorDuration)
            let target = TimelineKeyboardPolicy.steppedTime(playhead, direction: key.key == EditorShortcutHint.previousFrame.key ? -1 : 1,
                frameDuration: motionFrameDuration, bounds: lower...upper)
            seek(to: target, followCursorSelection: true)
            advanceTutorialAfterScrub(target)
            return .handled
        }
        )
        #if targetEnvironment(macCatalyst)
        return AnyView(focused.onKeyPress(phases: .down) { (key: KeyPress) -> KeyPress.Result in
            handleMacTimelineKey(key)
        })
        #else
        return focused
        #endif
    }

    @inline(never)
    private func timelineSettingsContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .alert(AppString.renameTrack.localized, isPresented: Binding(get: { timelineRenameID != nil && !showTimelineManager },
            set: { if !$0 && !showTimelineManager { timelineRenameID = nil } })) {
            TextField(AppString.trackName.localized, text: $timelineRenameDraft)
            Button(AppString.cancel.localized, role: .cancel) { timelineRenameID = nil }
            Button(AppString.save.localized) { saveTimelineTrackName(); timelineRenameID = nil }
        } message: { Text(AppString.aBlankNameRestoresTheDefault.localized) }
        .onChange(of: timelineZoomGestureActive) { _, active in
            if !active, timelineZoomDirty {
                lastScale = timelineZoom
                checkpointTimelineZoom()
            }
        }
        .onChange(of: editorDuration) { _, duration in
            guard timelineFitActive, timelineHeldClip == nil, timelinePanTrim == nil, timelineViewportFrame.width > 0 else { return }
            timelineZoom = TimelineZoomLayout.fit(duration: duration, width: timelineViewportFrame.width)
            lastScale = timelineZoom
        }
        )
    }

    @inline(never)
    private func timelineMoveTask(_ content: AnyView) -> AnyView {
        AnyView(content
        .task(id: timelineMovingID) {
            guard let id = timelineMovingID else { return }
            var previousTick = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled, timelineMovingID == id {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                let elapsed = now - previousTick
                previousTick = now
                guard timelineMovingID == id, timelineEdgeDirection != 0 else { continue }
                if let hold = timelineHeldClip, hold.vertical == false, let move = hold.textMove {
                    guard !timelineOverviewPinned || !TimelineZoomLayout.fits(duration: move.duration, width: move.viewportWidth, zoom: move.pps / 60) else { continue }
                    let center = timelineRenderCenter(width: move.viewportWidth, pps: move.pps)
                    let step = TimelineWorkspaceMath.edgeScrollSeconds(direction: timelineEdgeDirection, pps: move.pps, elapsed: elapsed)
                    let next = min(move.duration, max(0, center + step))
                    guard next != center else { continue }
                    timelineViewportOffset = next - playhead
                    trackDrag = snappedLayerDrag(move.previewDrag(center: next), pps: move.pps)
                    continue
                }
                let pps = 60 * timelineZoom
                let center = timelineRenderCenter(width: timelineViewportFrame.width, pps: pps)
                let step = TimelineWorkspaceMath.edgeScrollSeconds(direction: timelineEdgeDirection, pps: pps, elapsed: elapsed)
                let next = min(editorDuration, max(0, center + step))
                let delta = next - center
                guard !timelineOverviewPinned || !TimelineZoomLayout.fits(duration: timelineScopeDuration, width: timelineViewportFrame.width, zoom: timelineZoom) else { continue }
                guard abs(delta) > 0.0000001 else { continue }
                timelineViewportOffset = next - playhead
                timelineEdgeOffset += delta
                if let id = clipDragID {
                    updateMainReorderPlan(id, delta: timelineMoveTranslation + timelineEdgeOffset)
                } else {
                    if var drag = trackDrag {
                    drag.delta = timelineMoveTranslation + timelineEdgeOffset
                    trackDrag = snappedLayerDrag(drag, pps: pps)
                }
                }
            }
        }
        )
    }

    @inline(never)
    private func timelineTrimTask(_ content: AnyView) -> AnyView {
        AnyView(content
        .task(id: timelineTrimScroll?.id) {
            guard let id = timelineTrimScroll?.id else { return }
            var previousTick = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled, timelineTrimScroll?.id == id {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                let elapsed = now - previousTick
                previousTick = now
                guard !Task.isCancelled, timelineTrimScroll?.id == id else { return }
                advanceTimelineTrimEdge(elapsed: elapsed)
            }
        }
        )
    }

    @inline(never)
    private func timelineScrubLifecycle(_ content: AnyView) -> AnyView {
        AnyView(content
        .onChange(of: timelineScrubActive) { _, active in
            guard !active else { return }
            timelineScrubDirectionRejected = false
            DispatchQueue.main.async {
                // 시스템이 제스처를 취소해도 마지막 커서에 정확한 프레임을 준비합니다.
                if !timelineScrubActive, scrubStart != nil, trackDrag?.leading == nil { finishTimelineScrub(at: playhead) }
            }
        }
        )
    }

    @inline(never)
    func timelineInteractionBridge(width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> TimelineTrackHeaderHoldBridge {
        var bridge = TimelineTrackHeaderHoldBridge(labelWidth: labelWidth,
            canBegin: { point in
                (canBeginTrackHeaderReorder && trackHeaderRow(at: point, labelWidth: labelWidth) != nil) ||
                timelineHoldTarget(at: point, labelWidth: labelWidth, width: width, pps: pps) != nil
            },
            isActive: { trackRowGestureActive || timelineHeldClip != nil },
            onBegin: { point in
                if let row = trackHeaderRow(at: point, labelWidth: labelWidth) {
                    return beginTrackHeaderReorder(row)
                }
                guard let target = timelineHoldTarget(at: point, labelWidth: labelWidth, width: width, pps: pps) else { return false }
                pausePlayback()
                // 고정된 렌더링 스케일에서 손가락 이동량을 시간으로 변환합니다.
                timelineZoom = pps / 60
                lastScale = timelineZoom
                var held = TimelineHeldClip(target: target, anchor: point, viewportOffset: timelineViewportOffset)
                if case .track(let row) = target, case .overlay(let id) = row.id,
                   let item = project.canvasOverlays.first(where: { $0.id == id && $0.text != nil && $0.locked != true }) {
                    let range = item.interval(duration: editorDuration)
                    if range.upperBound > range.lowerBound {
                        held.textMove = TimelineTextTimeMove(id: id, original: range, duration: editorDuration,
                            pps: pps, viewportWidth: width, initialCenter: timelineRenderCenter(width: width, pps: pps))
                    }
                }
                timelineHeldClip = held
                resetTimelineMoveEdge()
                UISelectionFeedbackGenerator().selectionChanged()
                return true
            },
            onChange: { movement in
                if trackRowGestureActive { updateTrackHeaderReorder(translation: movement.content) }
                else { updateHeldTimelineClip(movement, labelWidth: labelWidth, pps: pps) }
            },
            onFinish: { movement, cancelled in
                if trackRowGestureActive { finishTrackHeaderReorder(translation: movement.content, cancelled: cancelled) }
                else {
                    if !cancelled, max(abs(movement.finger.x), abs(movement.finger.y)) >= 6 {
                        updateHeldTimelineClip(movement, labelWidth: labelWidth, pps: pps)
                    }
                    finishHeldTimelineClip(movement.finger, cancelled: cancelled, pps: pps)
                }
            },
            canStart: { delta in
                trackRowGestureActive ? TimelineTrackHeaderHoldBridge.canStartReorder(delta) :
                    max(abs(delta.x), abs(delta.y)) >= 6
            },
            allowsEdgeScroll: { trackRowGestureActive || timelineHeldClip?.vertical == true },
            canBeginPan: { canBeginTimelineContentScrub(pps: pps) },
            onPanBegin: { point in
                guard canBeginTimelineContentScrub(pps: pps) else { return false }
                timelineZoom = pps / 60
                lastScale = timelineZoom
                timelinePanTrim = timelineTrimTarget(at: point, labelWidth: labelWidth, width: width, pps: pps)
                if timelinePanTrim != nil {
                    trimBoundarySnap = TimelineKeyframeSnap()
                    trimSnapCursor = playhead
                    timelineTrimScroll = TimelineTrimScrollSession(width: width, pps: pps)
                } else {
                    beginTimelineScrub(width: width, pps: pps, includeOtherTracks: true)
                }
                return true
            },
            onPanChange: { translation, velocity, sampleTime, pointerX in
                if let target = timelinePanTrim, var session = timelineTrimScroll {
                    session.recordFinger(translation: translation, x: pointerX)
                    timelineTrimScroll = session
                    updateTimelineTrim(target, translation: session.effectiveTranslation, width: session.width, pps: session.pps, velocity: velocity, sampleTime: sampleTime)
                } else if let start = scrubStart {
                    let target = snappedTimelineDrag(start: start, translation: translation, pps: pps, velocity: velocity, sampleTime: sampleTime)
                    updateTimelineContentScrub(target, translation: translation, pps: pps)
                    requestScrubPreview()
                }
            },
            onPanFinish: { translation, velocity, sampleTime, cancelled in
                if let target = timelinePanTrim, let session = timelineTrimScroll {
                    if cancelled {
                        cancelActiveTimelineTrim()
                    } else {
                        // 마지막 이벤트의 실제 변위에 이미 확정된 스크롤 변위만 합산합니다.
                        let effective = translation + session.scrollTranslation
                        timelineTrimScroll = nil
                        timelinePanTrim = nil
                        let aligned = updateTimelineTrim(target, translation: effective, width: session.width, pps: session.pps, velocity: velocity, sampleTime: sampleTime, isEnding: true)
                        defer { trimBoundarySnap = TimelineKeyframeSnap() }
                        switch target {
                        case .main(let clip, let leading):
                            finishMainTrim(clip: clip, leading: leading)
                        case .compound(_, let leading):
                            finishCompoundTimelineTrim(leading: leading)
                        case .track(let row, let leading):
                            finishTrackTrim(row, leading: leading, translation: aligned, pps: session.pps)
                        }
                    }
                } else if let start = scrubStart {
                    if !cancelled {
                        let target = snappedTimelineDrag(start: start, translation: translation, pps: pps, velocity: velocity, sampleTime: sampleTime, isEnding: true)
                        updateTimelineContentScrub(target, translation: translation, pps: pps)
                    }
                    finishTimelineScrub(at: playhead)
                }
            })
        #if targetEnvironment(macCatalyst)
        bridge.snapModifierChanged = { held in timelineSnapModifierHeld = held }
        bridge.macScroll = MacTimelineScrollHandlers(
            canBegin: { macCanEditTimeline && !compoundSelecting },
            begin: { zoom in macBeginWheel(zoom: zoom, width: width, pps: pps) },
            change: { delta, zoom in macChangeWheel(delta, zoom: zoom, width: width, pps: pps) },
            finish: { zoom in macFinishWheel(zoom: zoom) })
        #endif
        return bridge
    }

    @discardableResult
    func updateTimelineTrim(_ target: TimelinePanTrim, translation rawTranslation: CGFloat, width: CGFloat, pps: CGFloat,
                            velocity: CGFloat? = nil, sampleTime: Double? = nil, isEnding: Bool = false) -> CGFloat {
        guard rawTranslation.isFinite, pps.isFinite, pps > 0 else { return rawTranslation }
        let translation = snappedTrimTranslation(target, translation: rawTranslation, pps: pps,
                                                 velocity: velocity, sampleTime: sampleTime, isEnding: isEnding)
        switch target {
        case .main(let clip, let leading):
            updateMainTrim(clip: clip, leading: leading, timelineWidth: width, translation: translation)
        case .compound(let group, let leading):
            updateCompoundTimelineTrim(group, leading: leading, translation: translation, width: width, pps: pps)
        case .track(let row, let leading):
            updateTrackTrim(row, leading: leading, translation: translation, pps: pps, width: width)
        }
        return translation
    }

    private func snappedTrimTranslation(_ target: TimelinePanTrim, translation: CGFloat, pps: CGFloat,
                                        velocity: CGFloat?, sampleTime: Double?, isEnding: Bool) -> CGFloat {
        guard timelineSnapIsEnabled else { trimBoundarySnap = TimelineKeyframeSnap(); return translation }
        let edge: Double
        let keys: [Double]
        switch target {
        case .main(let clip, let leading):
            let rate = min(10, max(0.1, clip.speed))
            edge = (leading ? clip.start : clip.end) / rate
            let minimum = min(0.1, clip.end - clip.start)
            let lower = (leading ? (clip.sourceStart ?? 0) : clip.start + minimum) / rate
            let upper = leading ? (clip.end - minimum) / rate :
                (clip.isStillImage ? Double.greatestFiniteMagnitude : clip.sourceDuration / rate)
            let candidates = leading ? [(clip.sourceStart ?? 0) / rate] :
                (clip.isStillImage ? [] : [clip.sourceDuration / rate])
            // Main clips ripple. Their original source endpoints, not their moving neighbour, are fixed targets.
            keys = TimelineTrimSnapPolicy.anchors(candidates, lower: lower, upper: upper)
        case .compound(let group, let leading):
            let members = compoundTrimDraft?.original.compoundMembers(for: group) ?? project.compoundMembers(for: group)
            var sum = 0.0
            let boundaries = [0.0] + members.map { member in sum += member.duration; return sum }
            edge = leading ? 0 : sum
            keys = TimelineTrimSnapPolicy.anchors(boundaries, lower: leading ? 0 : 0.1,
                                                 upper: leading ? sum - 0.1 : sum)
        case .track(let row, let leading):
            let start = trackDrag?.start ?? max(0, row.start)
            let end = trackDrag?.end ?? min(editorDuration, row.end)
            edge = leading ? start : end
            let minimum = min(0.05, max(0, end-start))
            let boundaries = timelineMainSegments.flatMap { [$0.start, $0.start + $0.clip.duration] }
            var lower = leading ? 0.0 : start + minimum
            var upper = leading ? end - minimum : editorDuration
            var sourceLimits: [Double] = []
            if case .cue(let id) = row.id {
                guard let cue = audioCue(id: id), let actual = audioRange(cue),
                      let gap = audioLaneBounds(cue, range: actual), let sourceEnd = audioSourceEnds[cue.file] else { return translation }
                let rate = max(0.25, cue.speed)
                let earliest = actual.start - (actual.sourceStart - (audioSourceStarts[cue.file] ?? 0)) / rate
                let latest = actual.start + max(0, sourceEnd - actual.sourceStart) / rate
                if leading { lower = max(lower, max(gap.lowerBound, earliest)); sourceLimits = [lower] }
                else { upper = min(upper, min(gap.upperBound, latest)); sourceLimits = [upper] }
            } else if case .pip(let id) = row.id, let layer = project.videoLayers?.first(where: { $0.id == id }) {
                let rate = min(10, max(0.1, layer.clip.speed))
                if leading {
                    lower = max(lower, start - (layer.clip.start - (layer.clip.sourceStart ?? 0)) / rate)
                    sourceLimits = [lower]
                } else if !layer.clip.isStillImage {
                    upper = min(upper, start + (layer.clip.sourceDuration - layer.clip.start) / rate)
                    sourceLimits = [upper]
                }
            }
            keys = TimelineTrimSnapPolicy.anchors([0, editorDuration, trimSnapCursor] + boundaries + sourceLimits,
                                                 lower: lower, upper: upper)
        }
        var snap = trimBoundarySnap
        if snap.keys != keys { snap = TimelineKeyframeSnap(keys: keys, strength: keyframeSnapStrength) }
        let previous = snap.latched
        let raw = edge + Double(translation / pps)
        let aligned = snap.resolve(raw, pixelsPerSecond: Double(pps), enabled: true,
                                   velocity: velocity.map { Double($0) }, sampleTime: sampleTime ?? ProcessInfo.processInfo.systemUptime,
                                   samplePosition: Double(translation), isEnding: isEnding)
        trimBoundarySnap = snap
        if snap.latched != nil, previous != snap.latched { UISelectionFeedbackGenerator().selectionChanged() }
        return CGFloat(aligned-edge) * pps
    }

    // 메인 원본 트림은 배속을 반영한 시간, 그 외 레이어는 프로젝트 시간으로 비교합니다.
    private var trimMagneticGuideTime: Double? {
        guard trimBoundarySnap.latched != nil, let target = timelinePanTrim else { return nil }
        switch target {
        case .track:
            return trimBoundarySnap.latched
        case .main(let clip, let leading):
            guard let live = project.clips.first(where: { $0.id == clip.id }) else { return nil }
            return clipStart(live) + (leading ? 0 : live.duration)
        case .compound(_, let leading):
            guard let draft = compoundTrimDraft else { return nil }
            return draft.start + (leading ? 0 : draft.retained.upperBound - draft.retained.lowerBound)
        }
    }

    func activeTrimBoundary(_ target: TimelinePanTrim) -> Double? {
        switch target {
        case .main(let clip, let leading):
            guard trimDragClipID == clip.id, let live = project.clips.first(where: { $0.id == clip.id }) else { return nil }
            return (leading ? live.start : live.end) / min(10, max(0.1, live.speed))
        case .compound(_, let leading):
            guard let draft = compoundTrimDraft else { return nil }
            return leading ? draft.retained.lowerBound : draft.retained.upperBound
        case .track(let row, let leading):
            guard trackDrag?.id == row.id, trackDrag?.leading == leading else { return nil }
            let range = displayRange(row)
            return leading ? range.lowerBound : range.upperBound
        }
    }

    func advanceTimelineTrimEdge(elapsed: Double) {
        guard let target = timelinePanTrim, var session = timelineTrimScroll,
              (!timelineOverviewPinned || !TimelineZoomLayout.fits(duration: timelineScopeDuration, width: session.width, zoom: session.pps / 60)),
              let step = session.nextStep(elapsed: elapsed),
              let before = activeTrimBoundary(target) else { return }
        updateTimelineTrim(target, translation: session.effectiveTranslation + step, width: session.width, pps: session.pps, velocity: step > 0 ? 1200 : -1200)
        guard let after = activeTrimBoundary(target) else { return }
        session.accept(step: step, actual: CGFloat(after - before) * session.pps)
        timelineTrimScroll = session
    }

    func cancelActiveTimelineTrim() {
        trimBoundarySnap = TimelineKeyframeSnap()
        timelineTrimScroll = nil
        timelinePanTrim = nil
        let hadMainTrim = trimDragClipID != nil
        if compoundTrimDraft != nil { cancelCompoundTimelineTrim() } else { cancelMainTrim() }
        cancelTrackTrim()
        if hadMainTrim, !previewLoading { seekPreview(immediateStill: true) }
    }

    @ViewBuilder
    func timelineZoomActions() -> some View {
        Button { zoomTimeline(by: 1 / 1.5) } label: { Label(AppString.zoomOut_69d1c5.localized, systemImage: "minus.magnifyingglass") }
        Button { zoomTimeline(by: 1.5) } label: { Label(AppString.zoomIn_11c2e8.localized, systemImage: "plus.magnifyingglass") }
        Button { zoomTimeline(by: 1, fit: true) } label: { Label(AppString.fitTimeline.localized, systemImage: "arrow.left.and.right") }
    }

    @inline(never)
    func timelineHeaderOptions(header: TimelineTrackHeaderLayout, available: CGFloat) -> AnyView {
        AnyView(Menu {
            Button { timelineHeaderExpandedPreference = !header.expanded } label: {
                Label(header.expanded ? AppString.collapseTrackControls.localized : AppString.expandTrackControls.localized,
                      systemImage: header.expanded ? "sidebar.left" : "sidebar.right")
            }.disabled(available < TimelineTrackHeaderLayout.expandedWidth + TimelineTrackHeaderLayout.expandedMinimumViewport || timelineHeaderInteractionBlocked)
            Button { pausePlayback(); showTimelineManager = true } label: {
                Label(AppString.manageTracks.localized, systemImage: "list.bullet")
            }.disabled(timelineHeaderInteractionBlocked)
        } label: {
            Image(systemName: header.expanded ? "sidebar.left" : "sidebar.right")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(AppString.trackControls.localized)
            .accessibilityValue(header.expanded ? AppString.on.localized : AppString.off.localized)
            .accessibilityIdentifier("editor.timeline.trackControls"))
    }

    @inline(never)
    func timelineZoomMenu(buttonWidth: CGFloat = 44, buttonHeight: CGFloat = 44) -> AnyView {
        AnyView(Menu { timelineZoomActions() } label: {
            Image(systemName: "arrow.left.and.right").font(.system(size: min(buttonHeight > 44 ? 20 : 18, max(1, buttonWidth * 0.65)), weight: .semibold))
                .frame(width: buttonWidth, height: buttonHeight).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(AppString.timelineZoomControls.localized)
            .accessibilityIdentifier("editor.timeline.zoom")
            .editorPointerHelp(AppString.timelineZoomControls.rawValue))
    }

    @inline(never)
    func timelineSettingsMenu(showZoom: Bool, buttonWidth: CGFloat = 44, buttonHeight: CGFloat = 44) -> AnyView {
        AnyView(Menu {
            Section(AppString.timelineDisplaySettings.localized) {
                Toggle(isOn: $waveformDisplayEnabled) {
                    Label(AppString.waveformDisplay.localized, systemImage: "waveform")
                }.accessibilityIdentifier("editor.timeline.waveformDisplay")

                Menu {
                    ForEach(TimelineAudioLaneHeight.allCases, id: \.self) { value in
                        Button { setTimelineDensity(value) } label: {
                            Label(FrameLocalization.text(value.title), systemImage: timelineDensity == value ? "checkmark" : "arrow.up.and.down")
                        }
                    }
                } label: {
                    Label(AppString.timelineTrackHeight.localized, systemImage: "arrow.up.and.down")
                }
                Menu {
                    ForEach(TimelineLaneGroup.allCases, id: \.self) { group in
                        Button { toggleTimelineGroup(group) } label: {
                            Label(group.titleKey.localized, systemImage: timelineCollapsedGroups.contains(group) ? "chevron.right" : "chevron.down")
                        }
                    }
                    Text(AppString.collapsedGroupsAreHiddenOnlyOnTheTimelineCompositionAndExpor_787b70.localized)
                } label: {
                    Label(AppString.timelineGroupDisplay.localized, systemImage: "square.stack")
                }
            }
            // 별도 줌 버튼이 숨겨져도 확대·축소·전체 맞춤에 접근할 수 있습니다.
            if showZoom { timelineZoomActions() }
        } label: {
            Image(systemName: "slider.horizontal.3").font(.system(size: min(buttonHeight > 44 ? 20 : 18, max(1, buttonWidth * 0.65)), weight: .semibold))
                .frame(width: buttonWidth, height: buttonHeight).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(AppString.timelineDisplaySettings.localized)
            .editorPointerHelp(AppString.timelineDisplaySettings.rawValue))
    }

    // 실제 반환 타입과 호출 스택을 모두 제한합니다. LazyVStack의 ID/레이아웃,
    // preference, 네이티브 제스처 및 자동 스크롤 task의 등록 순서를 유지합니다.
    @inline(never)
    func timelineLanes(width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> AnyView {
        AnyView(ScrollViewReader { scrollProxy in
            var content = timelineLaneScrollView(width: width, labelWidth: labelWidth, pps: pps)
            content = timelineLaneKnownRows(content, scrollProxy: scrollProxy)
            content = timelineLaneSelection(content, scrollProxy: scrollProxy)
            content = timelineLaneMotion(content, scrollProxy: scrollProxy)
            content = timelineLaneAudioReveal(content, scrollProxy: scrollProxy)
            return content
        })
    }

    @inline(never)
    private func timelineLaneScrollView(width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> AnyView {
        AnyView(ScrollView(.vertical) {
            var content = timelineLaneStack(width: width, labelWidth: labelWidth, pps: pps)
            content = timelineLanePreferences(content)
            let bridge = timelineLaneBridgeView(width: width, labelWidth: labelWidth, pps: pps)
            content = timelineLaneBackground(content, bridge: bridge)
            return content
        }.scrollIndicators(.visible)
            .scrollBounceBehavior(.basedOnSize, axes: .vertical)
            .frame(maxHeight: .infinity))
    }

    @inline(never)
    private func timelineLaneStack(width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> AnyView {
        let center = timelineRenderCenter(width: width, pps: pps)
        let allRows = studioLanes
        let rows = allRows.filter { !timelineCollapsedGroups.contains(timelineGroup($0)) }
        let rowIndices = timelineReadCache.lanePositions
        return AnyView(LazyVStack(spacing: trackLaneSpacing) {
            timelineMainLane(width: width, labelWidth: labelWidth, pps: pps, center: center)
                .id("motion-main-lane")
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                timelineAuxiliaryLane(row, index: index, headerIndex: rowIndices[row.id] ?? index,
                                      count: allRows.count, width: width, labelWidth: labelWidth, pps: pps)
                    .id(row.id)
            }
            if isDraggingTextBetweenRows {
                timelineNewLaneFooter(labelWidth: labelWidth)
            }
        }.padding(.bottom, 4)
            .coordinateSpace(name: "timeline.trackContent"))
    }

    @inline(never)
    private func timelineMainLane(width: CGFloat, labelWidth: CGFloat, pps: CGFloat, center: Double) -> AnyView {
        AnyView(
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                AnyView(mainTrackHeader(width: labelWidth))
                ZStack(alignment: .leading) {
                    AppTheme.elevated.opacity(0.6)
                        .contentShape(Rectangle())
                        .onTapGesture { clearTimelineSelection() }
                    // Keep the original clip coordinate system; only cull offscreen content.
                    ForEach(visibleMainLaneEntries(width: width, pps: pps)) { entry in
                        if entry.collapsed, let first = entry.members.first, let last = entry.members.last {
                            let start = first.start + mainDragShift(first.id)
                            let duration = last.start + last.clip.duration - first.start
                            if let slice = TimelineMainClipSlice.make(start: start, duration: duration, center: center, pps: pps, viewport: width) {
                                AnyView(compoundTimelineTile(entry, width: width, slice: slice, center: center, pps: pps))
                                    .frame(width: slice.width).offset(x: slice.x).transition(.identity)
                                    .zIndex(selectedCompoundGroup == entry.id ? 3 : 0)
                            }
                        } else if let segment = entry.members.first {
                            let clip = segment.clip
                            let displayStart = segment.start + mainDragShift(clip.id)
                            if let slice = TimelineMainClipSlice.make(start: displayStart, duration: clip.duration,
                                                                       center: center, pps: pps, viewport: width) {
                                AnyView(clipTile(clip, timelineWidth: width, slice: slice, segmentStart: displayStart, pps: pps))
                                    .frame(width: slice.width)
                                    .offset(x: slice.x)
                                    .transition(.identity)
                                    .zIndex((selectedClipID == clip.id && selectedTrack == nil) ? 3 : 0)
                            }
                        }
                    }
                    if !compoundSelecting && motionDraft == nil && trimDragClipID == nil && clipDragID == nil &&
                        trackDrag == nil && trackRowDrag == nil && timelineHeldClip == nil && timelinePanTrim == nil {
                        AnyView(mediaBoundaryOverlay(width: width, pps: pps))
                            .zIndex(10)
                    }
                }.frame(width: width, height: mainTimelineLaneHeight, alignment: .leading).clipped()
                    // 탐색/메타데이터 변경에 따른 클립의 삽입·이동을 애니메이션하지 않습니다.
                    .transaction { $0.animation = nil; $0.disablesAnimations = true }
                    .contentShape(Rectangle())
            }
        }
        )
    }

    @inline(never)
    private func timelineAuxiliaryLane(_ row: StudioLane, index: Int, headerIndex: Int, count: Int,
                                       width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> AnyView {
        AnyView(
        HStack(spacing: 0) {
            AnyView(trackOrderHandle(row, index: headerIndex, count: count, width: labelWidth))
                .allowsHitTesting(motionDraft == nil)
            AnyView(timelineRow(row, width: width, pps: pps))
        }
        .background(trackRowDrag?.id == row.id || timelineTextDropTarget == .existing(row.id) ? AppTheme.accent.opacity(0.16) : .clear)
        .overlay(alignment: .top) {
            if timelineTextDropTarget == .new(before: row.id) {
                timelineNewTextRowIndicator
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let drag = trackRowDrag, drag.targetIndex == index, drag.startIndex != index {
                Rectangle().fill(AppTheme.accent).frame(height: 2)
                    .frame(maxHeight: .infinity, alignment: index < drag.startIndex ? .top : .bottom)
                    .allowsHitTesting(false)
            }
        }
        )
    }

    @inline(never)
    private func timelineNewLaneFooter(labelWidth: CGFloat) -> AnyView {
        AnyView(
        HStack(spacing: 0) {
            Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                .frame(width: labelWidth)
            Text(AppString.newTextTrack.localized).font(.system(size: 10, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(timelineTextDropTarget == .new(before: nil) ? AppTheme.accent : AppTheme.secondaryText)
        .frame(height: TimelineTextDropLayout.footerHeight)
        .background(AppTheme.elevated.opacity(0.4))
        .overlay {
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(timelineTextDropTarget == .new(before: nil) ? AppTheme.accent : AppTheme.secondaryText.opacity(0.4),
                              style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        )
    }

    @inline(never)
    private func timelineLanePreferences(_ content: AnyView) -> AnyView {
        AnyView(content
        .onPreferenceChange(TimelineTrackHeaderFramesKey.self) { frames in
            if timelineHeaderFrames != frames { timelineHeaderFrames = frames }
        }
        .onPreferenceChange(TimelineTextClipFramesKey.self) { frames in
            if timelineHeldClip == nil && timelinePanTrim == nil && timelineTextClipFrames != frames {
                timelineTextClipFrames = frames
            }
        }
        )
    }

    @inline(never)
    private func timelineLaneBridgeView(width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> AnyView {
        let bridge = timelineInteractionBridge(width: width, labelWidth: labelWidth, pps: pps)
        return AnyView(bridge.frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true))
    }

    @inline(never)
    private func timelineLaneBackground(_ content: AnyView, bridge: AnyView) -> AnyView {
        AnyView(content.background(alignment: .topLeading) { bridge })
    }

    @inline(never)
    private func timelineLaneKnownRows(_ content: AnyView, scrollProxy: ScrollViewProxy) -> AnyView {
        AnyView(content
        .onChange(of: studioLanes.map(\.id), initial: true) { _, next in
            let old = timelineKnownLaneIDs
            timelineKnownLaneIDs = Set(next)
            // 메타데이터가 늦게 도착해 원본 소리 행이 나타나는 경우에는 사용자의 스크롤을 빼앗지 않습니다.
            guard let old, let selectedTrack, let lane = studioLanes.first(where: {
                !old.contains($0.id) && $0.clips.contains(where: { $0.id == selectedTrack })
            }) else { return }
            timelineCollapsedGroups.remove(timelineGroup(lane))
            Task { @MainActor in
                await Task.yield()
                guard self.selectedTrack == selectedTrack else { return }
                scrollProxy.scrollTo(lane.id)
            }
        }
        )
    }

    @inline(never)
    private func timelineLaneSelection(_ content: AnyView, scrollProxy: ScrollViewProxy) -> AnyView {
        AnyView(content
        .task(id: selectedTrack?.storageID ?? selectedClipID?.uuidString) {
            guard motionDraft == nil, trackDrag == nil, trimDragClipID == nil, trackRowDrag == nil, timelineHeldClip == nil else { return }
            let target = selectedTrack
            if let target, let lane = studioLanes.first(where: { $0.clips.contains(where: { $0.id == target }) }) {
                timelineCollapsedGroups.remove(timelineGroup(lane))
                await Task.yield()
                guard !Task.isCancelled, selectedTrack == target else { return }
                // 앵커를 강제하지 않아 이미 보이는 행은 그대로 둡니다.
                scrollProxy.scrollTo(lane.id)
            } else if target == nil, let clipID = selectedClipID {
                // 커서 자동 선택은 수직 스크롤 위치를 강제로 이동하지 않습니다.
                guard cursorAutoSelectedClipID != clipID else { return }
                await Task.yield()
                guard !Task.isCancelled, selectedTrack == nil, selectedClipID == clipID else { return }
                scrollProxy.scrollTo("motion-main-lane")
            }
        }
        )
    }

    @inline(never)
    private func timelineLaneMotion(_ content: AnyView, scrollProxy: ScrollViewProxy) -> AnyView {
        AnyView(content
        .task(id: motionDraft?.target) {
            guard let target = motionDraft?.target else { return }
            await Task.yield()
            guard !Task.isCancelled, motionDraft?.target == target else { return }
            switch target {
            case .main: scrollProxy.scrollTo("motion-main-lane", anchor: .top)
            case .overlay(let id):
                if let lane = studioLanes.first(where: { $0.clips.contains(where: { $0.id == .overlay(id) }) }) {
                    timelineCollapsedGroups.remove(timelineGroup(lane))
                    await Task.yield()
                    scrollProxy.scrollTo(lane.id, anchor: .center)
                }
            case .pip(let id):
                timelineCollapsedGroups.remove(.video)
                await Task.yield()
                if let lane = studioLanes.first(where: { $0.clips.contains(where: { $0.id == .pip(id) }) }) {
                    scrollProxy.scrollTo(lane.id, anchor: .center)
                }
            }
        }
        )
    }

    @inline(never)
    private func timelineLaneAudioReveal(_ content: AnyView, scrollProxy: ScrollViewProxy) -> AnyView {
        AnyView(content
        .task(id: audioRevealTrackID) {
            guard let id = audioRevealTrackID else { return }
            await Task.yield()
            guard !Task.isCancelled, audioRevealTrackID == id, selectedTrack == .cue(id) else { return }
            if trackDrag == nil, let cue = audioCue(id: id) {
                timelineCollapsedGroups.remove(.audio)
                await Task.yield()
                scrollProxy.scrollTo(TrackKind.cue(cue.laneID), anchor: .bottom)
            }
            audioRevealTrackID = nil
        }
        )
    }

    // 실제 메인 클립 경계의 세로 중앙에 표시합니다. 시간축 간격을 추가하지 않습니다.
    // 선택된 클립의 트림 손잡이는 중앙 아이콘 주변에서 계속 조작할 수 있습니다.
    func mediaBoundaryIcon(active: Bool, count: Int = 1, trimAdjacent: Bool = false) -> some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? AppTheme.accentForeground : AppTheme.primaryText)
                .frame(width: 22, height: 22)
                .background(active ? AppTheme.accent : AppTheme.elevated, in: Circle())
            if count > 1 {
                Text("\(count)").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(AppTheme.primaryText)
                    .padding(2).background(AppTheme.surface, in: Capsule())
                    .offset(x: 6, y: -5)
            }
        }.frame(width: trimAdjacent ? 26 : 40, height: trimAdjacent ? 26 : min(40, mainTimelineLaneHeight))
            .contentShape(Rectangle())
    }

    @ViewBuilder
    func mediaBoundaryActions(_ boundary: TimelineMediaBoundary) -> some View {
        Button { openMainMediaPicker(before: boundary.rightID) } label: {
            Label(AppString.addMedia_43d62a.localized, systemImage: "plus.rectangle")
        }
        if let leftID = boundary.leftID, let rightID = boundary.rightID {
            Button { beginTransitionEditor(leftID: leftID, rightID: rightID) } label: {
                Label(AppString.transition_18062f.localized, systemImage: "arrow.left.arrow.right")
            }
        }
    }

    @inline(never)
    func mediaBoundaryOverlay(width: CGFloat, pps: CGFloat) -> some View {
        let groups = TimelineMediaBoundary.groups(in: project.clips, center: timelineRenderCenter(width: width, pps: pps),
                                                  width: width, pixelsPerSecond: pps, internalGroup: compoundInternalGroup)
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(groups) { group in
                let trimAdjacent = selectedTrack == nil && selectedClipID != nil &&
                    group.boundaries.contains { boundary in
                        boundary.leftID == selectedClipID || boundary.rightID == selectedClipID ||
                        selectedCompoundGroup.map { selected in
                            project.compoundMembers(for: selected).contains { $0.id == boundary.leftID || $0.id == boundary.rightID }
                        } == true
                    }
                Group {
                    if group.boundaries.count == 1, let boundary = group.boundaries.first, !boundary.isInterior {
                        Button { openMainMediaPicker(before: boundary.rightID) } label: {
                            mediaBoundaryIcon(active: false, trimAdjacent: trimAdjacent)
                        }.buttonStyle(.plain)
                            .accessibilityLabel(AppString.addMediaAtValue.format( FrameLocalization.text(boundary.title)))
                            .accessibilityIdentifier(boundary.leftID == nil ? "editor.prependMedia" : "editor.appendMedia")
                    } else {
                        Menu {
                            if group.boundaries.count == 1, let boundary = group.boundaries.first {
                                mediaBoundaryActions(boundary)
                            } else {
                                ForEach(group.boundaries) { boundary in
                                    Section(FrameLocalization.text(boundary.title)) { mediaBoundaryActions(boundary) }
                                }
                            }
                        } label: {
                            mediaBoundaryIcon(active: group.boundaries.contains(where: { $0.hasTransition }),
                                              count: group.boundaries.count, trimAdjacent: trimAdjacent)
                        }.buttonStyle(.plain)
                            .accessibilityLabel(group.boundaries.count == 1 ? AppString.clipBoundaryActions.localized : AppString.valueClipBoundaryActions.format( String(describing: group.boundaries.count)))
                            .accessibilityIdentifier("editor.mediaBoundary.\(group.id)")
                    }
                }.disabled(importing || audioBusy)
                    .position(x: group.x, y: mainTimelineLaneHeight / 2)
            }
        }.frame(width: width, height: mainTimelineLaneHeight)
            .clipped()
    }

    func selectLane(_ lane: StudioLane) {
        if let clip = lane.clips.first(where: { $0.id == selectedTrack }) ??
                      lane.clips.first(where: { playhead >= $0.start && playhead < $0.end }) ?? lane.clips.first {
            selectTrack(clip)
        }
    }

    @inline(never)
    func trackOrderHandle(_ row: StudioLane, index: Int, count: Int, width: CGFloat) -> some View {
        let height = laneHeight(row)
        return VStack(spacing: 0) {
            trackOrderButton(row, index: index, count: count, width: width,
                             height: waveformDisplayEnabled && isAudioLane(row.id) && width < TimelineTrackHeaderLayout.expandedWidth ? height - 25 : height)
            if waveformDisplayEnabled && isAudioLane(row.id) && width < TimelineTrackHeaderLayout.expandedWidth {
                let value = audioLaneHeights[row.id] ?? timelineDensity
                Button {
                    setAudioLaneHeight(value.next, lane: row)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.and.down").font(.system(size: 10, weight: .semibold))
                        Text(FrameLocalization.text(value.title)).font(.system(size: 9, weight: .medium))
                    }.foregroundStyle(AppTheme.accent)
                        .frame(width: width, height: 25).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .disabled(trackRowDrag != nil || trackDrag != nil || scrubStart != nil)
                    .accessibilityLabel(AppString.audioTrackHeightValue.format( FrameLocalization.text(value.title)))
                    .accessibilityHint(AppString.tapToCycleSmallDefaultAndLargeSizes.localized)
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment:
                            if let next = TimelineAudioLaneHeight(rawValue: value.rawValue + 1) {
                                setAudioLaneHeight(next, lane: row)
                            }
                        case .decrement:
                            if let previous = TimelineAudioLaneHeight(rawValue: value.rawValue - 1) {
                                setAudioLaneHeight(previous, lane: row)
                            }
                        @unknown default: break
                        }
                    }
            }
        }.frame(width: width, height: height)
            .background(AppTheme.background.opacity(0.55))
    }

    @inline(never)
    func trackOrderButton(_ row: StudioLane, index: Int, count: Int, width: CGFloat, height: CGFloat) -> AnyView {
        let expanded = width >= TimelineTrackHeaderLayout.expandedWidth
        let state = managedTrackState(row.clips.map(\.id))
        let name = timelineTrackName(row.id.storageID, fallback: row.title)
        return AnyView(HStack(spacing: 0) {
            Button { selectLane(row) } label: {
                VStack(spacing: 2) {
                    HStack(spacing: 3) {
                        Image(systemName: row.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(row.color)
                        if !expanded {
                            if state.lockedCount > 0 { Image(systemName: "lock.fill").font(.system(size: 9)) }
                            if state.hiddenCount > 0 { Image(systemName: isAudioLane(row.id) ? "speaker.slash" : "eye.slash").font(.system(size: 9)) }
                            if count > 1 { Image(systemName: "line.3.horizontal").font(.system(size: 10)) }
                        }
                    }.foregroundStyle(AppTheme.secondaryText)
                    Text(verbatim: name).font(.system(size: 9, weight: .medium)).lineLimit(1)
                }.frame(width: TimelineTrackHeaderLayout.selectionWidth(headerWidth: width), height: height)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(AppString.selectTrackValue.format(name))
                .accessibilityHint(AppString.swipeVerticallyToScrollHoldAndMoveToReorder.localized)
                .accessibilityAction(named: Text(AppString.moveUp.localized)) { if !timelineHeaderInteractionBlocked { moveTrackRow(row.id, to: index - 1) } }
                .accessibilityAction(named: Text(AppString.moveDown.localized)) { if !timelineHeaderInteractionBlocked { moveTrackRow(row.id, to: index + 1) } }
            if expanded {
                if state.count > 0 {
                    trackHeaderStateButtons(row, state: state, height: height)
                } else {
                    Color.clear.frame(width: 88, height: height).accessibilityHidden(true)
                }
            }
            Menu {
                trackHeaderMenu(row, index: index, count: count, showState: !expanded)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                    .frame(width: expanded ? 44 : 28, height: height).contentShape(Rectangle())
            }.accessibilityLabel(AppString.manageValueTrack.format(name))
                .disabled(timelineHeaderInteractionBlocked)
        }.frame(width: width, height: height)
            .background(AppTheme.background.opacity(0.55))
            .background(GeometryReader { proxy in
                Color.clear.preference(key: TimelineTrackHeaderFramesKey.self,
                    value: [row.id: proxy.frame(in: .named("timeline.trackContent"))])
            }))
    }

    @inline(never)
    func trackHeaderStateButtons(_ row: StudioLane, state: TimelineManagedTrackState, height: CGFloat) -> AnyView {
        let ids = row.clips.map(\.id)
        let audio = isAudioLane(row.id)
        let lockLabel = state.allLocked ? AppString.unlockTrack : AppString.lockTrack
        let visibilityLabel = audio ? (state.allHidden ? AppString.unmuteTrack : AppString.muteTrack)
                                    : (state.allHidden ? AppString.showTrackContent : AppString.hideTrackContent)
        return AnyView(HStack(spacing: 0) {
            Button { changeManagedTrackState(ids, property: .locked, enabled: !state.allLocked) } label: {
                Image(systemName: state.allLocked ? "lock.fill" : "lock.open")
                    .foregroundStyle(state.lockedCount > 0 ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(width: 44, height: height).contentShape(Rectangle())
            }.accessibilityLabel(lockLabel.localized)
                .accessibilityValue(trackStateValue(active: state.lockedCount, total: state.count))
                .accessibilityIdentifier("editor.track.lock.\(row.id.storageID)")
            Button { changeManagedTrackState(ids, property: .hidden, enabled: !state.allHidden) } label: {
                Image(systemName: audio ? (state.allHidden ? "speaker.slash" : "speaker.wave.2") : (state.allHidden ? "eye.slash" : "eye"))
                    .foregroundStyle(state.hiddenCount > 0 ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(width: 44, height: height).contentShape(Rectangle())
            }.disabled(!state.canChangeVisibility)
                .accessibilityLabel(visibilityLabel.localized)
                .accessibilityValue(trackStateValue(active: state.hiddenCount, total: state.count))
                .accessibilityIdentifier("editor.track.visibility.\(row.id.storageID)")
        }.buttonStyle(.plain).disabled(timelineHeaderInteractionBlocked))
    }

    func trackStateValue(active: Int, total: Int) -> String {
        if active == 0 { return AppString.off.localized }
        if active == total { return AppString.on.localized }
        return AppString.mixedTrackState.localized
    }

    var timelineHeaderInteractionBlocked: Bool {
        audioBusy || importing || advancedTask != nil || textMode || motionDraft != nil || advancedVisualDraft != nil || overlayDraftMode ||
            canvasMode || colorDraft != nil || transitionDraft != nil || effectDraft != nil || audioMode ||
            previewObjectDraft != nil || contextualOption != nil || mainClipTool == .speed || mainClipTool == .rotation ||
            audioTimelineTool != nil || compoundSelecting || trackRowGestureActive || trackRowDrag != nil ||
            trackDrag != nil || timelineHeldClip != nil || timelinePanTrim != nil || scrubStart != nil ||
            timelineScrubActive || timelineZoomGestureActive || trimDragClipID != nil || clipDragID != nil
    }

    var canBeginTrackHeaderReorder: Bool {
        motionDraft == nil && advancedVisualDraft == nil && !overlayDraftMode &&
        visibleStudioLanes.count > 1 && trackRowGestureID == nil && trackRowDrag == nil &&
        trackDrag == nil && trimDragClipID == nil && clipDragID == nil &&
        scrubStart == nil && !timelineScrubActive && timelineHeldClip == nil && timelinePanTrim == nil
    }

    func trackHeaderRow(at point: CGPoint, labelWidth: CGFloat) -> StudioLane? {
        guard point.x >= 0, point.x < TimelineTrackHeaderLayout.selectionWidth(headerWidth: labelWidth), point.y.isFinite else { return nil }
        // Use the real visible header frame, not the estimated heights of a
        // lazy stack. Audio lane density and collapsed groups may differ.
        return visibleStudioLanes.first { row in
            timelineHeaderFrames[row.id]?.contains(point) == true
        }
    }

    func beginTrackHeaderReorder(_ row: StudioLane) -> Bool {
        guard canBeginTrackHeaderReorder else { return false }
        let lanes = visibleStudioLanes
        let order = lanes.map { $0.id.storageID }
        guard let index = lanes.firstIndex(where: { $0.id == row.id }) else { return false }
        pausePlayback()
        trackRowGestureID = row.id
        trackRowDrag = TrackRowDrag(id: row.id, order: order,
            rowPitches: lanes.map { laneHeight($0) + trackLaneSpacing }, startIndex: index, targetIndex: index)
        UISelectionFeedbackGenerator().selectionChanged()
        return true
    }

    func updateTrackHeaderReorder(translation: CGPoint) {
        guard let drag = trackRowDrag, trackRowGestureID == drag.id,
              visibleStudioLanes.map({ $0.id.storageID }) == drag.order else { return }
        let target = TimelineTrackOrder.targetIndex(start: drag.startIndex, translation: translation.y, rowPitches: drag.rowPitches)
        if target != drag.targetIndex {
            trackRowDrag?.targetIndex = target
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    func finishTrackHeaderReorder(translation: CGPoint, cancelled: Bool) {
        let drag = trackRowDrag
        let active = trackRowGestureID != nil
        trackRowGestureID = nil; trackRowDrag = nil
        guard active, !cancelled, let drag,
              visibleStudioLanes.map({ $0.id.storageID }) == drag.order,
              abs(translation.y) >= 6 else { return }
        let target = TimelineTrackOrder.targetIndex(start: drag.startIndex, translation: translation.y, rowPitches: drag.rowPitches)
        guard target != drag.startIndex, drag.order.indices.contains(target),
              let index = studioLanes.firstIndex(where: { $0.id.storageID == drag.order[target] }) else { return }
        moveTrackRow(drag.id, to: index)
    }

    @ViewBuilder
    func trackHeaderMenu(_ row: StudioLane, index: Int, count: Int, showState: Bool = true) -> some View {
        Button { renameTimelineTrack(row.id.storageID, fallback: row.title) } label: { Label(AppString.rename.localized, systemImage: "pencil") }
        if row.clips.count == 1, let clip = row.clips.first {
            trackClipManagementMenu(clip, showState: showState)
        } else {
            // 한 행에 여러 클립이 있으면 행 전체와 개별 클립 조작을 명확히 분리합니다.
            if showState {
                managedLaneStateMenu(row)
            }
            ForEach(row.clips) { clip in
                Menu(clip.title + " · " + clip.start.timeLabel) { trackClipManagementMenu(clip) }
            }
        }
        if isAudioLane(row.id) && !showState {
            Menu(AppString.timelineTrackHeight.localized) {
                ForEach(TimelineAudioLaneHeight.allCases, id: \.self) { value in
                    Button { setAudioLaneHeight(value, lane: row) } label: {
                        Label(FrameLocalization.text(value.title), systemImage: (audioLaneHeights[row.id] ?? timelineDensity) == value ? "checkmark" : "arrow.up.and.down")
                    }
                }
            }
        }
        Section(AppString.timelineOrder.localized) {
            Button { moveTrackRow(row.id, to: index - 1) } label: { Label(AppString.moveUp.localized, systemImage: "arrow.up") }.disabled(index == 0)
            Button { moveTrackRow(row.id, to: index + 1) } label: { Label(AppString.moveDown.localized, systemImage: "arrow.down") }.disabled(index >= count - 1)
            Button { moveTrackRow(row.id, to: 0) } label: { Label(AppString.moveToFirst.localized, systemImage: "arrow.up.to.line") }.disabled(index == 0)
            Button { moveTrackRow(row.id, to: count - 1) } label: { Label(AppString.moveToLast.localized, systemImage: "arrow.down.to.line") }.disabled(index >= count - 1)
        }
    }

    @ViewBuilder
    func trackClipManagementMenu(_ row: StudioTrack, showState: Bool = true) -> some View {
        let state = managedTrackState([row.id])
        let locked = state.lockedCount > 0
        let hidden = state.allHidden
        if row.id == .music {
            Button(role: .destructive) {
                pushUndo(); project.musicFile = nil; project.musicStart = nil
                if selectedTrack == .music { clearTimelineSelection() }
                persist(); refreshPreview()
            } label: { Label(AppString.delete.localized, systemImage: "trash") }
        } else {
            if showState {
            Button { toggleManagedTrackLock(row.id) } label: { Label(state.allLocked ? AppString.unlock.localized : AppString.lock.localized, systemImage: state.allLocked ? "lock.open" : "lock") }
            Button { toggleManagedTrackVisibility(row.id) } label: {
                Label(isAudioLane(row.id) ? (hidden ? AppString.unmute.localized : AppString.mute.localized) : (hidden ? AppString.show.localized : AppString.hide.localized),
                      systemImage: isAudioLane(row.id) ? (hidden ? "speaker.wave.2" : "speaker.slash") : (hidden ? "eye" : "eye.slash"))
            }.disabled(locked)
            }
            if case .overlay(let id) = row.id,
               project.canvasOverlays.contains(where: { $0.id == id && $0.text != nil }) {
                Menu(AppString.moveTextTrack.localized) {
                    Button(AppString.newTrack.localized) { moveTextToTimelineRow(id, rowID: nil) }
                    ForEach(studioLanes.filter { lane in
                        if case .overlay = lane.id { return lane.icon == "textformat" && lane.id != row.rowID }
                        return false
                    }) { lane in
                        if case .overlay(let target) = lane.id {
                            Button(timelineTrackName(lane.id.storageID, fallback: lane.title)) {
                                overwriteTimelineRow(row, into: .overlay(target))
                            }.disabled(!canOverwriteTimelineRow(row, into: lane))
                        }
                    }
                }.disabled(locked)
            }
            if !isLinkedOriginalTrack(row.id) {
                Button { duplicateManagedTrack(row.id) } label: { Label(AppString.duplicate.localized, systemImage: "plus.square.on.square") }.disabled(locked)
                Button(role: .destructive) { deleteManagedTrack(row.id) } label: { Label(AppString.delete.localized, systemImage: "trash") }.disabled(locked)
            }
        }
    }

    @inline(never)
    func mainTrackHeader(width: CGFloat) -> some View {
        let menuWidth: CGFloat = width >= TimelineTrackHeaderLayout.expandedWidth ? 44 : 28
        return HStack(spacing: 0) {
            laneLabel(timelineTrackName("main", fallback: AppString.mainVideo.localized), icon: "film.fill", color: AppTheme.video, width: max(0, width - menuWidth))
            Menu {
                Button { openMainMediaPickerAtPlayhead() } label: { Label(AppString.addMediaAtTheCurrentClipBoundary.localized, systemImage: "plus.rectangle") }
                Button { openMainMediaPicker() } label: { Label(AppString.addMediaAtEnd.localized, systemImage: "plus") }
                Button { renameTimelineTrack("main", fallback: AppString.mainVideo.localized) } label: { Label(AppString.rename.localized, systemImage: "pencil") }
                if compoundInternalGroup == nil, selectedCompoundGroup == nil, selectedTrack == nil, let clip = selectedClip,
                   let index = project.clips.firstIndex(where: { $0.id == clip.id }) {
                    Section(AppString.selectedVideoOrder.localized) {
                        Button { moveSelectedClip(direction: -1) } label: { Label(AppString.moveLeft.localized, systemImage: "arrow.left") }
                            .disabled(index == 0 || audioBusy || importing)
                        Button { moveSelectedClip(direction: 1) } label: { Label(AppString.moveRight.localized, systemImage: "arrow.right") }
                            .disabled(index >= project.clips.count - 1 || audioBusy || importing)
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                    .frame(width: menuWidth, height: mainTimelineLaneHeight).contentShape(Rectangle())
            }.accessibilityLabel(AppString.manageMainVideoTrack.localized).disabled(timelineHeaderInteractionBlocked)
        }.frame(width: width, height: mainTimelineLaneHeight)
            .background(AppTheme.background.opacity(0.55))
    }

    func moveTrackRow(_ id: TrackKind, to index: Int) {
        let order = studioLanes.map { $0.id.storageID }
        let changed = TimelineTrackOrder.moving(id.storageID, to: index, in: order)
        guard changed != order else { return }
        pausePlayback()
        pushUndo()
        withAnimation(.easeInOut(duration: 0.18)) {
            project.timelineTrackOrder = changed
        }
        persist()
    }

    var layerManagementMenu: some View {
        mainClipAction(.manageLayers, icon: "square.3.layers.3d") {
            pausePlayback(); showLayerManagementPanel = true
        }.disabled(project.videoLayers?.isEmpty != false)
    }

    var layerManagementPanel: some View {
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: AppString.manageLayers.rawValue) {
                EditorBackButton(label: AppString.back_2df068.rawValue) { showLayerManagementPanel = false }
            } trailing: { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array((project.videoLayers ?? []).enumerated()), id: \.element.id) { index, layer in
                        EditorActionSection(title: AppString.pipValueValue.format( String(describing: index + 1), String(describing: layer.start.timeLabel))) {
                            mainClipAction(.goToStart, icon: "backward.end") { seek(to: layer.start) }
                            mainClipAction(.goToPlayhead, icon: "arrow.right.to.line") {
                                guard let i = project.videoLayers?.firstIndex(where: { $0.id == layer.id }) else { return }
                                pushUndo(); project.videoLayers?[i].start = playhead; persist(); refreshPreview()
                            }.disabled(playhead >= editorDuration)
                            mainClipAction(.delete, icon: "trash", destructive: true) {
                                guard layer.locked != true else { return }
                                pushUndo(); project.videoLayers?.removeAll { $0.id == layer.id }
                                if pipSelection == layer.id {
                                    pipSelection = nil; selectedTrack = nil; contextualMoreTrack = nil
                                }
                                persist(); refreshPreview()
                            }
                        }.disabled(layer.locked == true)
                    }
                }.padding(10)
            }.scrollIndicators(.visible)
        }.background(AppTheme.background)
    }

    func zoomTimeline(by factor: CGFloat, fit: Bool = false) {
        let before = timelineZoom
        let width = timelineViewportFrame.width
        let minimum = TimelineZoomLayout.minimum(duration: timelineScopeDuration, width: width)
        timelineZoom = fit ? TimelineZoomLayout.fit(duration: timelineScopeDuration, width: width) :
            min(TimelineZoomLayout.maximum, max(minimum, timelineZoom * factor))
        timelineFitActive = fit
        if fit {
            timelineOverviewPinned = true
            timelineViewportOffset = 0
        }
        lastScale = timelineZoom
        timelineZoomDirty = true
        checkpointTimelineZoom()
        advanceTutorialGesture(.zoom, changed: abs(before - timelineZoom) > 0.001)
    }

    func laneLabel(_ title: String, icon: String, color: Color, width: CGFloat) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
            if !title.isEmpty { Text(verbatim: title).font(.system(size: 9, weight: .bold)).lineLimit(1).padding(.horizontal, 3) }
        }.foregroundStyle(color).frame(width: width).frame(maxHeight: .infinity)
            .background(AppTheme.background.opacity(0.55))
    }

    @inline(never)
    func studioRuler(width: CGFloat, pps: CGFloat) -> AnyView {
        let center = timelineRenderCenter(width: width, pps: pps)
        return AnyView(ZStack {
            Canvas { context, size in
                let interval = TimelineZoomLayout.tickInterval(pps: pps)
                let low = max(0, center - timelineScopeStart - Double(width / 2 / pps))
                let high = min(timelineScopeDuration, center - timelineScopeStart + Double(width / 2 / pps))
                let first = Int(ceil(low / interval)), last = Int(floor(high / interval))
                guard first <= last else { return }
                for tick in first...last {
                    let time = Double(tick) * interval
                    let x = width / 2 + CGFloat(time + timelineScopeStart - center) * pps
                    context.fill(Path(CGRect(x: x, y: 16, width: 1, height: 8)), with: .color(AppTheme.secondaryText))
                    context.draw(Text(verbatim: interval < 1 ? String(format: interval < 0.1 ? "%.2fs" : "%.1fs", time) : time.timeLabel)
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(AppTheme.secondaryText),
                        at: CGPoint(x: x, y: 8))
                }
            }.allowsHitTesting(false)
            Image(systemName: "triangle.fill").rotationEffect(.degrees(180)).font(.system(size: 10))
                .foregroundStyle(AppTheme.accent).offset(x: -CGFloat(center - playhead) * pps, y: 8).allowsHitTesting(false)
        }.frame(width: width).contentShape(Rectangle())
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
            .gesture(scrubGesture(width: width, pps: pps))
            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                let raw = center + Double((event.location.x - width / 2) / pps)
                var snap = makeTimelineKeyframeSnap(includeOtherTracks: true, width: width)
                let target = snap.resolve(raw, pixelsPerSecond: Double(pps), enabled: keyframeSnapEnabled)
                if snap.latched != nil { UISelectionFeedbackGenerator().selectionChanged() }
                seek(to: target, followCursorSelection: true)
                advanceTutorialAfterScrub(target)
            }))
    }

    // 시간 눈금과 달리 행 영역의 가로 탐색은 네이티브 방향 판정 팬 하나가 담당합니다.
    func canBeginTimelineContentScrub(pps: CGFloat) -> Bool {
        pps.isFinite && pps > 0 && scrubStart == nil && !timelineScrubActive &&
            trimDragClipID == nil && clipDragID == nil && trackDrag == nil && trackRowDrag == nil &&
            timelineHeldClip == nil && timelinePanTrim == nil && !trackRowGestureActive
    }

    func scrubGesture(width: CGFloat, pps: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($timelineScrubActive) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }.onChanged { value in
            guard pps.isFinite, pps > 0, trimDragClipID == nil, clipDragID == nil,
                  trackDrag == nil, trackRowDrag == nil else { return }
            guard !timelineScrubDirectionRejected else { return }
            if scrubStart == nil {
                guard abs(value.translation.width) > abs(value.translation.height) else {
                    timelineScrubDirectionRejected = true
                    return
                }
                beginTimelineScrub(width: width, pps: pps, includeOtherTracks: true)
            }
            guard let start = scrubStart else { return }
            let target = snappedTimelineDrag(start: start, translation: value.translation.width, pps: pps, sampleTime: value.time.timeIntervalSinceReferenceDate)
            updateTimelineContentScrub(target, translation: value.translation.width, pps: pps)
            requestScrubPreview()
        }.onEnded { value in
            timelineScrubDirectionRejected = false
            guard let start = scrubStart else { return }
            let target = snappedTimelineDrag(start: start, translation: value.translation.width, pps: pps,
                sampleTime: value.time.timeIntervalSinceReferenceDate, isEnding: true)
            updateTimelineContentScrub(target, translation: value.translation.width, pps: pps)
            finishTimelineScrub(at: playhead)
        }
    }

    func clearTimelineSelection() {
        guard !compoundSelecting else { return }
        if compoundInternalGroup != nil { return }
        guard canSelectTimelineClipByTap, !audioBusy, audioTimelineTool != .keyframe else { return }
        discardMainClipRotationDraft()
        finishMotionEditor(save:true)
        contextualMoreTrack = nil
        cursorAutoSelectedClipID = nil
        selectedClipID = nil; selectedTrack = nil
        overlaySelection = nil; pipSelection = nil
        audioTimelineTool = nil; audioSpeedDraft = nil
        audioFadeDraft = nil; audioRevealTrackID = nil
        mainClipTool = nil; mainClipSpeedDraft = nil; discardCompoundAdjustment(); globalToolReturn = nil
        activeTool = .trim; inspectorOpen = false
    }

    func selectMainTimelineClip(_ clip: EditClip) {
        if compoundSelecting {
            toggleCompoundSelection(clip)
            return
        }
        if let group = compoundInternalGroup, clip.compoundGroupID != group { return }
        if audioTimelineTool == .keyframe, audioKeyframeDraft != nil { return }
        if motionDraft?.target == .main(clip.id) { return }
        finishMotionEditor(save:true)
        if !clipTapOpensTools || selectedClipID != clip.id || selectedTrack != nil || activeTool != .trim || mainClipTool == nil {
            discardMainClipRotationDraft()
            mainClipTool = (clipTapOpensTools || compoundInternalGroup != nil) ? .actions : nil
            mainClipSpeedDraft = nil; discardCompoundAdjustment()
        }
        if selectedClipID != clip.id || selectedTrack != nil {
            browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: clip.id))
            if let group = clip.compoundGroupID {
                browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: group))
            }
        }
        if wantsPlayback { pausePlayback() }
        contextualMoreTrack = nil
        cursorAutoSelectedClipID = nil
        selectedClipID = clip.id; selectedTrack = nil
        pipSelection = nil; overlaySelection = nil
        audioTimelineTool = nil; audioSpeedDraft = nil
        audioFadeDraft = nil; audioRevealTrackID = nil
        activeTool = .trim; inspectorOpen = clipTapOpensTools
    }

    func selectTrack(_ row: StudioTrack) {
        guard !compoundSelecting else { return }
        if compoundInternalGroup != nil && !isLinkedOriginalTrack(row.id) { return }
        if audioTimelineTool == .keyframe, audioKeyframeDraft != nil, selectedTrack != row.id { return }
        if motionDraft != nil && selectedTrack == row.id { return }
        discardMainClipRotationDraft()
        finishMotionEditor(save:true)
        mainClipTool = nil; mainClipSpeedDraft = nil; discardCompoundAdjustment(); globalToolReturn = nil
        if selectedTrack != row.id {
            contextualMoreTrack = nil
            audioTimelineTool = nil
            audioSpeedDraft = nil
            audioFadeDraft = nil
        }
        selectedTrack = row.id
        overlaySelection = nil; pipSelection = nil
        if case .cue(let id) = row.id, let leader = timelineReadCache.compoundAudioLeaders[id] {
            selectedClipID = leader
        }
        switch row.id {
        case .overlay(let id):
            overlaySelection = id
            activeTool = project.canvasOverlays.first(where: { $0.id == id })?.text == nil ? .sticker : .text
        case .pip(let id):
            if wantsPlayback { pausePlayback() }
            pipSelection = id
            activeTool = clipTapOpensTools ? .videoLayer : .trim
        case .cue, .music: activeTool = .audio
        }
        if case .pip = row.id { inspectorOpen = clipTapOpensTools }
        else { inspectorOpen = true }
    }

    func displayRange(_ row: StudioTrack) -> ClosedRange<Double> {
        let start = min(editorDuration, max(0, row.start)), end = max(start, min(editorDuration, row.end))
        if case .cue(let id) = row.id, isLinkedOriginalTrack(row.id), mainReorderPlan != nil {
            let offset = mainDragShift(timelineReadCache.compoundAudioLeaders[id] ?? id)
            return (start + offset)...(end + offset)
        }
        guard let drag = trackDrag, drag.id == row.id else { return start...end }
        if case .cue(let id) = row.id, let cue = audioCue(id: id) {
            guard let actual = audioRange(cue), let gap = audioLaneBounds(cue, range: actual) else { return start...end }
            let length = actual.duration
            if let leading = drag.leading {
                guard let sourceEnd = audioSourceEnds[cue.file] else { return start...end }
                let rate = max(0.25, cue.speed)
                let minimum = min(0.05, length)
                if leading {
                    let earliest = max(gap.lowerBound, actual.start - (actual.sourceStart - (audioSourceStarts[cue.file] ?? 0)) / rate)
                    let next = min(end - minimum, max(earliest, drag.start + drag.delta))
                    return min(end, next)...end
                } else {
                    let latest = min(gap.upperBound, actual.start + max(0, sourceEnd - actual.sourceStart) / rate)
                    return start...max(start, min(latest, max(start + minimum, drag.end + drag.delta)))
                }
            }
            return TimelineMath.movedRange(start: drag.start, end: drag.end, delta: drag.delta, within: gap)
        }
        if case .pip(let id) = row.id, let layer = project.videoLayers?.first(where: { $0.id == id }), let leading = drag.leading {
            let rate = max(0.1, layer.clip.speed)
            let minimum = min(0.05, max(0, end - start))
            if leading {
                let earliest = max(0, start - (layer.clip.start - (layer.clip.sourceStart ?? 0)) / rate)
                return min(end - minimum, max(earliest, drag.start + drag.delta))...end
            }
            let latest = layer.clip.isStillImage ? editorDuration : min(editorDuration, start + (layer.clip.sourceDuration - layer.clip.start) / rate)
            return start...max(start, min(latest, max(start + minimum, drag.end + drag.delta)))
        }
        return drag.displayRange(duration: editorDuration)
    }

    @inline(never)
    func timelineRow(_ lane: StudioLane, width: CGFloat, pps: CGFloat) -> some View {
        let height = laneHeight(lane)
        return ZStack(alignment: .leading) {
            AppTheme.elevated.opacity(0.48)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { _ in clearTimelineSelection() })
            ForEach(visibleLaneClips(lane, width: width, pps: pps)) { clip in
                AnyView(timelineClip(clip, width: width, pps: pps, laneHeight: height))
                    .transition(.identity)
                    .zIndex(trackDrag?.id == clip.id || (clipDragID.map { clip.id == .cue($0) } == true && isLinkedOriginalTrack(clip.id)) ? 2 : selectedTrack == clip.id ? 1 : 0)
            }
            if timelineTextDropTarget == .existing(lane.id), let hold = timelineHeldClip,
               case .track(let incoming) = hold.target,
               let slice = TimelineMainClipSlice.standard(start: incoming.start, end: incoming.end,
                   center: timelineRenderCenter(width: width, pps: pps), pps: pps, viewport: width, grouped: true) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(incoming.color.opacity(0.75))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(AppTheme.accent, style: StrokeStyle(lineWidth: 2, dash: [4, 2])) }
                    .overlay(alignment: .leading) {
                        Text(verbatim: incoming.title).font(.system(size: 10, weight: .semibold))
                            .lineLimit(1).padding(.horizontal, 5)
                    }
                    .frame(width: slice.width, height: max(22, height - 4))
                    .offset(x: slice.x).zIndex(3).allowsHitTesting(false)
            }
        }.frame(width: width, height: height, alignment: .leading).clipped()
    }

    // 트림 드래그 중에도 표시된 구간과 원본 시간의 대응 관계를 유지합니다.
    func timelineAudioMedia(_ row: StudioTrack, display: ClosedRange<Double>) -> TimelineAudioMedia? {
        let duration = display.upperBound - display.lowerBound
        guard duration.isFinite, duration > 0 else { return nil }
        switch row.id {
        case .cue(let id):
            guard let cue = audioCue(id: id), let original = audioRange(cue) else { return nil }
            let speed = max(0.25, cue.speed)
            let shift = trackDrag?.id == row.id && trackDrag?.leading == true ? (display.lowerBound - original.start) * speed : 0
            let sourceStart = max(audioSourceStarts[cue.file] ?? 0, original.sourceStart + shift)
            let range = AudioEditorRange(start: display.lowerBound, duration: duration,
                                         sourceStart: sourceStart, sourceLength: duration * speed)
            return TimelineAudioMedia(file: cue.file, range: range, cue: cue)
        case .music:
            guard let file = project.musicFile else { return nil }
            let range = AudioEditorRange(start: display.lowerBound, duration: duration,
                                         sourceStart: audioSourceStarts[file] ?? 0, sourceLength: duration)
            return TimelineAudioMedia(file: file, range: range, cue: nil)
        default:
            return nil
        }
    }

    func timelineAudioSlice(_ row: StudioTrack, range: ClosedRange<Double>, width: CGFloat, pps: CGFloat) -> TimelineAudioSlice? {
        let center = timelineRenderCenter(width: width, pps: pps)
        if let visible = TimelineAudioSlice.make(start: range.lowerBound, end: range.upperBound,
                                                  center: center, pixelsPerSecond: pps, viewportWidth: width) {
            return visible
        }
        // 활성 드래그 도중 클립이 화면 밖으로 나가도 같은 View/제스처를 유지합니다.
        guard trackDrag?.id == row.id else { return nil }
        let right = range.lowerBound >= center
        return TimelineAudioSlice(x: right ? max(0, width - 1) : 0, width: 1,
                                  startFraction: right ? 0 : 0.999, endFraction: right ? 0.001 : 1,
                                  showsStart: false, showsEnd: false)
    }

    @ViewBuilder
    func timelineClip(_ row: StudioTrack, width: CGFloat, pps: CGFloat, laneHeight: CGFloat) -> some View {
        let display = displayRange(row)
        if case .cue(let id) = row.id, let children = timelineReadCache.compoundAudioRows[id] {
            if let slice = timelineAudioSlice(row, range: display, width: width, pps: pps) {
                compoundAudioTimelineTile(row, children: children, slice: slice, width: width, pps: pps, laneHeight: laneHeight)
            }
        } else if let media = timelineAudioMedia(row, display: display) {
            if let slice = timelineAudioSlice(row, range: display, width: width, pps: pps) {
                audioTimelineClip(row, media: media, slice: slice, pps: pps, laneHeight: laneHeight)
            }
        } else {
            standardTimelineClip(row, width: width, pps: pps, laneHeight: laneHeight)
        }
    }

    @inline(never)
    func compoundAudioTimelineTile(_ row: StudioTrack, children: [StudioTrack], slice: TimelineAudioSlice,
                                   width: CGFloat, pps: CGFloat, laneHeight: CGFloat) -> some View {
        let height = max(1, laneHeight - 4)
        let header = waveformDisplayEnabled ? min(23, max(18, height * 0.4)) : height
        let selected = selectedTrack == row.id
        let paired = selectedCompoundGroup.map { row.id == .cue($0) } == true
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "link")
                Text(verbatim: row.title).lineLimit(1)
                Spacer(minLength: 0)
            }.font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 5).frame(height: header)
                .foregroundStyle(row.color).background(row.color.opacity(0.16))
            ZStack(alignment: .leading) {
                if waveformDisplayEnabled {
                ForEach(children) { child in
                    if let media = timelineAudioMedia(child, display: displayRange(child)),
                       let part = timelineAudioSlice(child, range: displayRange(child), width: width, pps: pps) {
                        let gain = AudioWaveformGain(cue: waveformDisplayCue(media.cue), range: media.range,
                            muted: media.cue?.muted == true)
                        let fraction = part.endFraction - part.startFraction
                        AudioWaveformView(url: library.projectFile(media.file, projectID: project.id),
                            sourceStart: media.range.sourceStart + media.range.sourceLength * part.startFraction,
                            sourceLength: media.range.sourceLength * fraction, tint: row.color, barSpacing: 2,
                            gain: { gain.level(at: part.startFraction + fraction * $0) }, showsOriginalWithGain: false)
                            .frame(width: part.width, height: max(1, height - header))
                            .offset(x: part.x - slice.x)
                    }
                }
                }
            }.frame(width: slice.width, height: max(0, height - header), alignment: .leading)
                .allowsHitTesting(false)
        }.frame(width: slice.width, height: height)
            .background(row.color.opacity(selected ? 0.20 : 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(selected || paired ? AppTheme.accent : row.color.opacity(0.5),
                    lineWidth: selected || paired ? 2 : 1).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { if canSelectTimelineClipByTap { selectTrack(row) } })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppString.compoundAudio.localized)
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction { selectTrack(row) }
            .offset(x: slice.x)
    }

    func audioTimelineClip(_ row: StudioTrack, media: TimelineAudioMedia, slice: TimelineAudioSlice,
                                   pps: CGFloat, laneHeight: CGFloat) -> some View {
        let moving = trackDrag?.id == row.id && trackDrag?.leading == nil
        let selected = selectedTrack == row.id || moving
        let locked = isTrackLocked(row.id)
        let muted = isTrackHidden(row.id) || media.cue?.volume == 0
        let linked = isLinkedOriginalTrack(row.id)
        let paired = linked && selectedTrack == nil && selectedClipID.map { row.id == .cue($0) } == true
        let canAdjust = !linked && !locked && audioTimelineTool != .keyframe && !(audioTimelineTool == .speed && selected)
        let height = laneHeight - 4
        let headerHeight = waveformDisplayEnabled ? min(23, max(18, height * 0.4)) : min(23, max(18, height * 0.55))
        var displayCue = media.cue
        if activeTool == .audio, audioTimelineTool == .fade, selected,
           let draft = audioFadeDraft, displayCue?.id == draft.id {
            displayCue?.fadeInDuration = draft.incoming
            displayCue?.fadeOutDuration = draft.outgoing
        }
        if audioTimelineTool == .keyframe, let draft = audioKeyframeDraft, draft.id == displayCue?.id { displayCue = draft }
        let annotations = TimelineAudioAnnotations(cue: displayCue, range: media.range)
        let draggingEdge = trackDrag?.id == row.id ? trackDrag?.leading : nil
        let audioClipWidth = CGFloat(media.range.duration) * pps
        let leadingHandle = !moving && selected && canAdjust && row.editableEdges &&
            (slice.showsStart || draggingEdge == true)
        let trailingHandle = !moving && selected && canAdjust && row.editableEdges &&
            (slice.showsEnd || draggingEdge == false)
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: moving ? "arrow.left.and.right" : locked ? "lock.fill" : muted ? "speaker.slash.fill" : row.icon)
                    .font(.system(size: 10, weight: .medium))
                Text(verbatim: row.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if slice.width > 95 {
                    Text(AppString.valueS_ea3f2f.format( media.range.duration)).font(.system(size: 9, design: .monospaced))
                        .lineLimit(1)
                }
            }
            .padding(.leading, leadingHandle ? 19 : 5)
            .padding(.trailing, trailingHandle ? 19 : 5)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: headerHeight)
            .foregroundStyle(row.color)
            .background(row.color.opacity(0.16))
            .contentShape(Rectangle())

            .simultaneousGesture(TapGesture().onEnded { _ in
                guard canSelectTimelineClipByTap else { return }
                selectTrack(row)
            })
            .accessibilityLabel(linked ? row.title : AppString.valueMoveClip.format( String(describing: row.title)))
            .accessibilityHint(linked ? AppString.tapToSelectDetachToMoveIndependently.localized : AppString.tapToSelectHoldAndDragLeftOrRightToMove.localized)
            audioTimelineWaveform(row, media: media, slice: slice, displayCue: displayCue, annotations: annotations,
                                  pps: pps, height: height - headerHeight)
                .opacity(muted ? 0.48 : 1)
        }
        .frame(width: max(1, slice.width), height: height)
        .background(row.color.opacity(moving ? 0.32 : selected ? 0.20 : 0.12))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .leading) {
            if leadingHandle {
                laneHandle(row, leading: true, pps: pps, height: height)
                    .offset(x: TimelineWorkspaceMath.trimHandleOffset(width: audioClipWidth, leading: true))
            }
        }
        .overlay(alignment: .trailing) {
            if trailingHandle {
                laneHandle(row, leading: false, pps: pps, height: height)
                    .offset(x: TimelineWorkspaceMath.trimHandleOffset(width: audioClipWidth, leading: false))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? AppTheme.accent : paired ? AppTheme.accent.opacity(0.75) : row.color.opacity(0.5), lineWidth: moving ? 2.5 : (selected || paired) ? 2 : 1)
                .allowsHitTesting(false)
        }
        .offset(x: slice.x)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(linked ? AppString.tapToSelectDetachToMoveIndependently.localized : AppString.tapToSelectHoldAndDragLeftOrRightToMove.localized)
    }

    func audioTimelineWaveform(_ row: StudioTrack, media: TimelineAudioMedia, slice: TimelineAudioSlice,
                                       displayCue: AudioCue?, annotations: TimelineAudioAnnotations, pps: CGFloat, height: CGFloat) -> some View {
        let range = media.range
        return ZStack {
            if waveformDisplayEnabled {
                let gain = AudioWaveformGain(cue: waveformDisplayCue(displayCue), range: range, muted: isTrackHidden(row.id))
                let fractionSpan = slice.endFraction - slice.startFraction
                AudioWaveformView(url: library.projectFile(media.file, projectID: project.id),
                                  sourceStart: range.sourceStart + range.sourceLength * slice.startFraction,
                                  sourceLength: range.sourceLength * fractionSpan,
                                  showsStatus: slice.width >= 110, tint: row.color.opacity(0.90), barSpacing: 2,
                                  gain: { gain.level(at: slice.startFraction + fractionSpan * $0) }, showsOriginalWithGain: false)
            }
            TimelineAudioAnnotationsView(annotations: annotations, slice: slice,
                                         activeFraction: audioTimelineTool == .keyframe && selectedTrack == row.id &&
                                            playhead >= range.start && playhead <= range.end ? range.fraction(at: playhead) : nil,
                                         snappedFraction: timelineKeyframeSnap.latched.flatMap { time in
                                            (range.start...range.end).contains(time) ? range.fraction(at: time) : nil
                                         })
        }.frame(maxWidth: .infinity).frame(height: max(1, height))
            .contentShape(Rectangle())

            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                guard canSelectTimelineClipByTap else { return }
                // 음량 키프레임 표식을 누르면 해당 오디오 편집으로 직접 진입합니다.
                if !isTrackLocked(row.id), motionDraft == nil,
                   let marker = annotations.keyframe(at: event.location, in: slice,
                                                    size: CGSize(width: max(1, slice.width), height: max(1, height))) {
                    guard audioTimelineTool == nil || (audioTimelineTool == .keyframe && selectedTrack == row.id) else { return }
                    selectTrack(row)
                    if audioTimelineTool != .keyframe { toggleAudioTimelineTool(.keyframe) }
                    seek(to: range.time(at: marker.fraction), immediateStill: true)
                } else {
                    selectTrack(row)
                }
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(waveformDisplayEnabled ? AppString.valueWaveformFromValueToValue.format(String(describing: row.title), range.start.timeLabel, range.end.timeLabel) : row.title + " · " + range.start.timeLabel + " – " + range.end.timeLabel)
            .accessibilityHint(isLinkedOriginalTrack(row.id) ? AppString.tapToSelectDragHorizontallyToSeekDetachToMoveIndependently.localized : AppString.tapToSelectDragHorizontallyToSeekHoldAndDragToMove.localized)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                selectTrack(row)
            }
    }

    @ViewBuilder
    func standardTimelineClip(_ row: StudioTrack, width: CGFloat, pps: CGFloat, laneHeight: CGFloat) -> some View {
        let range = displayRange(row)
        let moving = trackDrag?.id == row.id && trackDrag?.leading == nil
        let held = {
            if let hold = timelineHeldClip, case .track(let target) = hold.target { return target.id == row.id }
            return false
        }()
        let lifted = held || moving
        let selected = selectedTrack == row.id || lifted
        let locked = isTrackLocked(row.id)
        let canAdjust = motionDraft == nil && audioTimelineTool != .keyframe && !locked && !(audioTimelineTool == .speed && selectedTrack == row.id)
        let hidden = isTrackHidden(row.id)
        if let slice = TimelineMainClipSlice.standard(start: range.lowerBound, end: range.upperBound,
            center: timelineRenderCenter(width: width, pps: pps), pps: pps, viewport: width, grouped: row.laneID != nil) {
            let tileWidth = slice.fullWidth
            let shortClip = tileWidth < 48
            let showHandles = !lifted && selected && canAdjust && row.editableEdges
            let clipIcon = lifted ? (timelineHeldClip?.vertical == true ? "arrow.up.and.down" : "arrow.left.and.right") :
                locked ? "lock.fill" : hidden ? "eye.slash.fill" : row.icon
            HStack(spacing: 0) {
                    if showHandles && !shortClip && slice.showsStart { laneHandle(row, leading: true, pps: pps, height: max(22, laneHeight - 4)) }
                    HStack(spacing: 4) {
                        if slice.showsStart {
                            Image(systemName: clipIcon).font(.system(size: 10, weight: .medium))
                            Text(verbatim: moving && row.icon == "textformat" ? AppString.valueS_ea3f2f.format( range.lowerBound) : row.title)
                                .font(.system(size: 10, weight: .semibold)).lineLimit(1)
                        }
                    }.padding(.horizontal, shortClip ? 0 : 5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).clipped()
                    .contentShape(Rectangle())

                    .simultaneousGesture(TapGesture().onEnded { _ in
                        guard canSelectTimelineClipByTap, !overlayDraftMode else { return }
                        selectTrack(row)
                    })
                    .simultaneousGesture(TapGesture(count: 2).onEnded { _ in
                        guard canSelectTimelineClipByTap, !overlayDraftMode,
                              case .overlay(let id) = row.id,
                              let item = project.canvasOverlays.first(where: { $0.id == id && $0.text != nil }),
                              item.locked != true, item.hidden != true else { return }
                        selectTrack(row)
                        contextualMoreTrack = nil
                        beginTextMode(item, tab: .input)
                    })
                    if showHandles && !shortClip && slice.showsEnd { laneHandle(row, leading: false, pps: pps, height: max(22, laneHeight - 4)) }
                }
                .frame(width: slice.width, height: max(22, laneHeight - 4))
                .foregroundStyle(row.color)
                .background(row.color.opacity(selected ? 0.33 : 0.19), in: RoundedRectangle(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? AppTheme.accent : row.color.opacity(0.4), lineWidth: lifted ? 2.5 : selected ? 2 : 1)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .top) {
                    let viewportRange = slice.visibleMarkerTime(start: range.lowerBound, end: range.upperBound, pps: pps)
                    let draft = activeMotionDraft(for: row)
                    if let draft {
                        motionTimelineMarkers(times: draft.times.map { draft.globalTime($0) },
                            range: range, pps: pps, active: true, markerY: 7, visualTarget: draft.target, viewportRange: viewportRange)
                    } else {
                        let target = motionTarget(for: row.id)
                        let interactive = motionDraft == nil && target != nil && !locked && !hidden
                        motionTimelineMarkers(times: visualTrackKeyTimes(row), range: range, pps: pps, active: interactive, markerY: 5, visualTarget: target, viewportRange: viewportRange)
                    }
                }
                .overlay(alignment: .leading) {
                    if showHandles && shortClip && slice.showsStart {
                        laneHandle(row, leading: true, pps: pps, height: max(22, laneHeight - 4))
                            .offset(x: TimelineWorkspaceMath.trimHandleOffset(width: tileWidth, leading: true))
                    }
                }
                .overlay(alignment: .trailing) {
                    if showHandles && shortClip && slice.showsEnd {
                        laneHandle(row, leading: false, pps: pps, height: max(22, laneHeight - 4))
                            .offset(x: TimelineWorkspaceMath.trimHandleOffset(width: tileWidth, leading: false))
                    }
                }
                .background { textClipHitFrame(row) }
                .offset(x: slice.x)
                .accessibilityLabel(AppString.valueFromValueToValueValueValue.format( String(describing: row.title), String(describing: range.lowerBound.timeLabel), String(describing: range.upperBound.timeLabel), String(describing: locked ? AppString.locked_dd1785.localized : ""), String(describing: hidden ? AppString.hiddenOrMuted.localized : "")))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint(AppString.tapToSelectHoldAndDragLeftOrRightToMove.localized)
                .accessibilityIdentifier("editor.timeline.track." + row.id.storageID)
        }
    }

    @ViewBuilder
    func textClipHitFrame(_ row: StudioTrack) -> some View {
        if case .overlay = row.id {
            GeometryReader { proxy in
                Color.clear.preference(key: TimelineTextClipFramesKey.self,
                    value: [row.id: proxy.frame(in: .named("timeline.trackContent"))])
            }
        }
    }

    func activeMotionDraft(for row: StudioTrack) -> VisualMotionDraft? {
        guard let draft = motionDraft else { return nil }
        switch row.id {
        case .overlay(let id): return draft.target == .overlay(id) ? draft : nil
        case .pip(let id): return draft.target == .pip(id) ? draft : nil
        default: return nil
        }
    }

    // 선택한 클립의 마름모를 눌러 이동할 수 있습니다. 자동 키 모드 밖에서는 추가하지 않습니다.
    func motionTimelineMarkers(times: [Double], range: ClosedRange<Double>, pps: CGFloat,
                                       active: Bool, markerY: CGFloat, mainClipID: UUID? = nil, visualTarget: VisualMotionTarget? = nil,
                                       viewportRange: ClosedRange<Double>? = nil) -> some View {
        GeometryReader { geo in
            let display = viewportRange ?? range
            let keys = TimelineVisualKeyTimes.markers(in: times, range: range)
            let visible = TimelineVisualKeyTimes.markers(in: times, range: display).filter {
                $0 >= range.lowerBound-0.000001 && $0 <= range.upperBound+0.000001
            }
            if active, let first = keys.first, let last = keys.last,
               min(last, display.upperBound) > max(first, display.lowerBound) {
                Path { path in
                    let left = TimelineVisualKeyTimes.x(time: max(first, display.lowerBound), start: display.lowerBound, pointsPerSecond: pps)
                    let right = TimelineVisualKeyTimes.x(time: min(last, display.upperBound), start: display.lowerBound, pointsPerSecond: pps)
                    path.move(to:CGPoint(x:left,y:markerY+5))
                    path.addLine(to:CGPoint(x:right,y:markerY+5))
                }.stroke(AppTheme.accent.opacity(0.85),style:StrokeStyle(lineWidth:1.5,dash:[3,2]))
                    .allowsHitTesting(false)
            }
            let displayKeys = TimelineVisualKeyTimes.displayMarkers(visible, pointsPerSecond: pps,
                preferred: [playhead] + (timelineKeyframeSnap.latched.map { [$0] } ?? []))
            ForEach(displayKeys,id: \.self) { time in
                let x = TimelineVisualKeyTimes.x(time: time, start: display.lowerBound, pointsPerSecond: pps)
                let snapped = timelineKeyframeSnap.latched == time
                if active {
                    let selected = abs(playhead-time)<0.5*motionFrameDuration &&
                        ((visualTarget ?? mainClipID.map { .main($0) }).map { motionDraft?.target == $0 || (motionDraft == nil && selectedMotionTarget == $0) } ?? true)
                    Button {
                        if let mainClipID { selectMainMotionMarker(clipID: mainClipID, globalTime: time) }
                        else if let visualTarget { selectVisualMotionMarker(target: visualTarget, globalTime: time) }
                        else if let draft = motionDraft { motionSelectKey(draft.storageTime(time)) }
                        else { seek(to:time) }
                    } label: {
                        Image(systemName:"diamond.fill")
                            .font(.system(size:snapped ? 14 : 11,weight:.bold))
                            .foregroundStyle(selected || snapped ? AppTheme.accent : .white)
                            .shadow(color:.black.opacity(0.8),radius:1)
                            .frame(width: min(28,geo.size.width),height:26)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .position(x:x,y:markerY+5)
                        .accessibilityLabel(AppString.valueSKeyframe.format(time))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                } else {
                    Image(systemName:"diamond.fill").font(.system(size:snapped ? 11 : 7,weight:.bold))
                        .foregroundStyle(snapped ? AppTheme.accent : .white).shadow(radius:1)
                        .position(x:x,y:markerY).allowsHitTesting(false)
                }
            }
        }.allowsHitTesting(active)
    }

    func visualTrackKeyTimes(_ row: StudioTrack) -> [Double] {
        switch row.id {
        case .overlay(let id):
            if trackDrag?.id == row.id, let item = editorProject.overlayByID[id] {
                return TimelineVisualKeyTimes.overlay(overlayForTimelinePreview(item), projectDuration: editorDuration)
            }
            return editorProject.overlayKeyTimes[id] ?? []
        case .pip(let id):
            return editorProject.pipKeyTimes[id] ?? []
        default: return []
        }
    }

    func laneHandle(_ row: StudioTrack, leading: Bool, pps: CGFloat, height: CGFloat = 34, width: CGFloat = 18) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(trackDrag?.id == row.id && trackDrag?.leading == leading ? Color.red : AppTheme.accent).frame(width: 4, height: max(22, height - 12))
            .frame(width: width, height: height).contentShape(Rectangle())

            .accessibilityLabel(leading ? AppString.adjustStart.localized : AppString.adjustEnd.localized)
    }

    // 탭은 이동/탐색의 배타적 제스처와 독립적으로 인식합니다.
    // 이미 드래그가 진행 중이면 탭 선택으로 편집 패널을 변경하지 않습니다.
    var canSelectTimelineClipByTap: Bool {
        trackDrag == nil && timelineHeldClip == nil && timelinePanTrim == nil &&
        scrubStart == nil && !timelineScrubActive &&
        trackRowDrag == nil && trimDragClipID == nil && clipDragID == nil
    }

    func canMoveTrackClip(_ row: StudioTrack) -> Bool {
        guard motionDraft == nil, audioTimelineTool != .keyframe, !isLinkedOriginalTrack(row.id), !isTrackLocked(row.id), !audioBusy,
              row.start.isFinite, row.end.isFinite, row.end > row.start,
              !(audioTimelineTool == .speed && selectedTrack == row.id) else { return false }
        if case .cue(let id) = row.id {
            guard let cue = audioCue(id: id), let range = audioRange(cue),
                  let gap = audioLaneBounds(cue, range: range) else { return false }
            return gap.upperBound - gap.lowerBound > range.duration + 0.000001
        }
        return row.end - row.start < editorDuration - 0.000001
    }

    // Only the selected clip's actual trim handles capture a horizontal pan.
    func timelineTrimTarget(at point: CGPoint, labelWidth: CGFloat, width: CGFloat, pps: CGFloat) -> TimelinePanTrim? {
        guard !compoundSelecting, motionDraft == nil, pps > 0, point.x >= labelWidth, point.x <= labelWidth + width else { return nil }
        let x = point.x - labelWidth
        let center = timelineRenderCenter(width: width, pps: pps)
        func position(_ time: Double) -> CGFloat {
            TimelineWorkspaceMath.clipStartX(time: time, center: center, width: width, pps: pps)
        }
        if point.y >= 0, point.y <= mainTimelineLaneHeight, let group = selectedCompoundGroup,
           let first = project.compoundMembers(for: group).first,
           let last = project.compoundMembers(for: group).last {
            guard project.canAdjustCompound(group), compoundAdjustment == nil else { return nil }
            let start = clipStart(first), end = clipStart(last)+last.duration
            let extra = max(0, (44 - CGFloat(end-start)*pps)/2)
            let a = position(start) - extra, b = position(end) + extra
            if min(abs(x-a), abs(x-b)) <= 22 { return .compound(group, abs(x-a) <= abs(x-b)) }
            return nil
        }
        if point.y >= 0, point.y <= mainTimelineLaneHeight, selectedTrack == nil,
           let clip = project.clips.first(where: { $0.id == selectedClipID }) {
            let clipTime = clipStart(clip)
            // 마름모 주변의 상단 드래그는 탐색, 나머지 실제 손잡이는 트림입니다.
            if point.y <= 25, TimelineVisualKeyTimes.main(clip, start: clipTime).contains(where: { abs(x - position($0)) <= 14 }) {
                return nil
            }
            let start = position(clipTime), end = start + CGFloat(clip.duration) * pps
            let extra = max(0, (44 - (end - start)) / 2)
            let left = abs(x - (start - extra)), right = abs(x - (end + extra))
            if min(left, right) <= 22 { return .main(clip, left <= right) }
        }
        if let row = studioTracks.first(where: { $0.id == selectedTrack }), row.editableEdges,
           !isTrackLocked(row.id), !isLinkedOriginalTrack(row.id), audioTimelineTool != .keyframe,
           !(audioTimelineTool == .speed && selectedTrack == row.id),
           let frame = timelineHeaderFrames[row.rowID], point.y >= frame.minY, point.y <= frame.maxY {
            if point.y - frame.minY <= 25, visualTrackKeyTimes(row).contains(where: { abs(x - position($0)) <= 14 }) {
                return nil
            }
            if let media = timelineAudioMedia(row, display: displayRange(row)),
               let slice = timelineAudioSlice(row, range: displayRange(row), width: width, pps: pps) {
                let height = frame.height - 4
                let headerHeight = min(23, max(18, height * 0.4))
                let local = CGPoint(x: x - slice.x, y: point.y - frame.minY - 2 - headerHeight)
                let annotations = TimelineAudioAnnotations(cue: media.cue, range: media.range)
                if annotations.keyframe(at: local, in: slice,
                    size: CGSize(width: max(1, slice.width), height: max(1, height - headerHeight))) != nil {
                    return nil
                }
            }
            let start = position(row.start)
            let tileWidth = timelineAudioMedia(row, display: displayRange(row)) != nil ?
                position(row.end) - start :
                TimelineWorkspaceMath.standardClipWidth(duration: row.end - row.start, pps: pps, grouped: row.laneID != nil)
            if let leading = TimelineWorkspaceMath.trimHandleHit(x: x, start: start, width: tileWidth) {
                return .track(row, leading)
            }
        }
        return nil
    }

    // Native hold begins only after the hold duration; ordinary swipes remain scroll gestures.
    func timelineHoldTarget(at point: CGPoint, labelWidth: CGFloat, width: CGFloat, pps: CGFloat) -> TimelineHeldClip.Target? {
        guard !compoundSelecting, timelineHeldClip == nil, timelinePanTrim == nil, trackDrag == nil, clipDragID == nil,
              trimDragClipID == nil, trackRowDrag == nil, scrubStart == nil, motionDraft == nil,
              !audioBusy, !importing, !overlayDraftMode, pps > 0,
              point.x >= labelWidth, point.x <= labelWidth + width else { return nil }
        // 즉시 가로 팬은 트림, 길게 누른 뒤 이동은 클립 이동입니다. 손잡이에서도
        // 홀드를 허용해 작은 텍스트 막대가 손잡이 때문에 이동 불가가 되지 않게 합니다.
        let center = timelineRenderCenter(width: width, pps: pps)
        let time = center + Double((point.x - labelWidth - width / 2) / pps)
        if point.y >= 0, point.y <= mainTimelineLaneHeight {
            ensureTimelineReadCache()
            return timelineReadCache.mainIndex.at(time).first(where: { compoundInternalGroup == nil || $0.clip.compoundGroupID == compoundInternalGroup })
                .map { segment in .main(segment.clip.id) }
        }
        guard compoundInternalGroup == nil else { return nil }
        let lanes = visibleStudioLanes
        // 텍스트는 실제로 표시된 막대의 프레임을 우선 사용합니다. 회전/분할 창에서
        // 프레임 갱신 전에도 렌더링과 동일한 현재 폭/중심/픽셀 폭으로 보정합니다.
        let laneIDs = Set(lanes.map(\.id))
        let hitText = timelineTextClipFrames.compactMap { id, frame -> (StudioTrack, CGFloat)? in
            guard let row = timelineReadCache.rowByID[id], laneIDs.contains(row.rowID),
                  point.y >= frame.minY - 2, point.y <= frame.maxY + 2 else { return nil }
            guard let slice = TimelineMainClipSlice.standard(start: row.start, end: row.end, center: center,
                pps: pps, viewport: width, grouped: row.laneID != nil) else { return nil }
            let expectedX = labelWidth + slice.x
            let expectedWidth = slice.width
            if let header = timelineHeaderFrames[row.rowID],
               !(point.y >= header.minY && point.y <= header.maxY) { return nil }
            let measured = abs(frame.minX - expectedX) <= 2 && abs(frame.width - expectedWidth) <= 2
            let start = measured ? frame.minX : expectedX
            let tileWidth = measured ? frame.width : expectedWidth
            guard let distance = TimelineWorkspaceMath.clipHitDistance(x: point.x, start: start,
                                                                      width: tileWidth, minimumHitWidth: 16) else { return nil }
            return (row, distance)
        }.min { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            if (a.0.id == selectedTrack) != (b.0.id == selectedTrack) { return a.0.id == selectedTrack }
            return a.0.start < b.0.start
        }?.0
        let row: StudioTrack
        if let hitText { row = hitText }
        else {
            guard let lane = lanes.first(where: { lane in
                guard let frame = timelineHeaderFrames[lane.id] else { return false }
                return point.y >= frame.minY && point.y <= frame.maxY
            }) else { return nil }
            if let exact = timelineReadCache.laneIndexes[lane.id]?.at(time).first {
                row = exact
            } else {
                // 그룹에 포함된 텍스트도 짧은 막대라면 최소 16pt의 홀드 영역을 제공합니다.
                let nearby = visibleLaneClips(lane, width: width, pps: pps).compactMap { clip -> (StudioTrack, CGFloat)? in
                    guard case .overlay = clip.id else { return nil }
                    let start = labelWidth + TimelineWorkspaceMath.clipStartX(time: clip.start, center: center, width: width, pps: pps)
                    let tileWidth = TimelineWorkspaceMath.standardClipWidth(duration: clip.end - clip.start,
                                                                           pps: pps, grouped: clip.laneID != nil)
                    guard let distance = TimelineWorkspaceMath.clipHitDistance(x: point.x, start: start,
                                                                               width: tileWidth, minimumHitWidth: 16) else { return nil }
                    return (clip, distance)
                }.min { $0.1 < $1.1 }?.0
                guard let nearby else { return nil }
                row = nearby
            }
        }
        guard canMoveTrackClip(row) || canOverwriteTimelineRow(row) else { return nil }
        return .track(row)
    }

    var isDraggingTextBetweenRows: Bool {
        guard let hold = timelineHeldClip, hold.vertical == true,
              case .track(let row) = hold.target, case .overlay(let id) = row.id else { return false }
        return project.canvasOverlays.contains { $0.id == id && $0.text != nil && $0.locked != true }
    }

    var timelineNewTextRowIndicator: some View {
        HStack(spacing: 4) {
            Rectangle().fill(AppTheme.accent).frame(height: 2)
            Label(AppString.newTrack.localized, systemImage: "plus").font(.system(size: 9, weight: .semibold))
                .foregroundStyle(AppTheme.accentForeground)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(AppTheme.accent, in: Capsule())
            Rectangle().fill(AppTheme.accent).frame(height: 2)
        }.offset(y: -7)
    }

    func snappedLayerDrag(_ input: TrackDrag, pps: CGFloat, isEnding: Bool = false) -> TrackDrag {
        guard input.leading == nil, pps > 0, timelineSnapIsEnabled else { timelineLayerSnap = TimelineKeyframeSnap(); return input }
        let length = input.end - input.start
        let anchors = [playhead, playhead - length].filter { $0 >= 0 && $0 + length <= editorDuration + 0.000001 }
        let keys = Array(Set(anchors)).sorted()
        var snap = timelineLayerSnap
        if snap.keys != keys { snap = TimelineKeyframeSnap(keys: keys, strength: keyframeSnapStrength) }
        let previous = snap.latched
        let raw = input.start + input.delta
        let value = snap.resolve(raw, pixelsPerSecond: Double(pps), enabled: true,
                                 sampleTime: ProcessInfo.processInfo.systemUptime,
                                 samplePosition: input.delta * Double(pps), isEnding: isEnding)
        timelineLayerSnap = snap
        if snap.latched != nil, previous != snap.latched { UISelectionFeedbackGenerator().selectionChanged() }
        var result = input
        result.delta = value - input.start
        return result
    }

    func updateHeldTimelineClip(_ movement: TimelineHoldMovement, labelWidth: CGFloat, pps: CGFloat) {
        guard var hold = timelineHeldClip, pps > 0 else { return }
        let delta = movement.finger
        if var move = hold.textMove {
            guard let vertical = TimelineHeldClip.textMovementAxis(delta, previous: hold.vertical) else { return }
            if vertical != hold.vertical {
                timelineTextDropTarget = nil
                resetTimelineMoveEdge()
            }
            hold.vertical = vertical
            move.fingerX = delta.x
            hold.textMove = move
            timelineHeldClip = hold
            if !vertical {
                guard move.hasRoom else { return }
                let center = timelineRenderCenter(width: move.viewportWidth, pps: move.pps)
                trackDrag = snappedLayerDrag(move.previewDrag(center: center), pps: move.pps)
                let viewportX = movement.viewportPosition?.x ?? (hold.anchor.x + delta.x)
                let x = timelineViewportFrame.minX + viewportX - labelWidth
                updateTimelineMoveEdge(location: CGPoint(x: x, y: 0), translation: delta.x, pps: move.pps)
                return
            }
        } else if hold.vertical == nil {
            let allowsVertical: Bool
            if case .track(let row) = hold.target { allowsVertical = canOverwriteTimelineRow(row) }
            else { allowsVertical = false }
            guard let vertical = TimelineHeldClip.movementAxis(delta, allowsVertical: allowsVertical) else { return }
            hold.vertical = vertical
            timelineHeldClip = hold
        }
        if hold.vertical == true {
            guard case .track(let row) = hold.target, canOverwriteTimelineRow(row) else { return }
            trackDrag = nil
            let y = hold.anchor.y + movement.content.y
            let lanes = visibleStudioLanes
            let allowed = Set(lanes.filter { canOverwriteTimelineRow(row, into: $0) }.map(\.id))
            var target = TimelineTextDropLayout.target(y: y, order: lanes.map(\.id),
                frames: timelineHeaderFrames, allowed: allowed, spacing: trackLaneSpacing)
            if case .new? = target, row.icon != "textformat" {
                target = lanes.first(where: { lane in
                    guard allowed.contains(lane.id), let frame = timelineHeaderFrames[lane.id] else { return false }
                    return y >= frame.minY && y <= frame.maxY
                }).map { .existing($0.id) }
            }
            if timelineTextDropTarget != target {
                timelineTextDropTarget = target
                if target != nil { UISelectionFeedbackGenerator().selectionChanged() }
            }
            return
        }
        let viewportX = movement.viewportPosition?.x ?? (hold.anchor.x + delta.x)
        let location = CGPoint(x: timelineViewportFrame.minX + viewportX - labelWidth, y: 0)
        switch hold.target {
        case .main(let id):
            if clipDragID == nil {
                selectedClipID = id; selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                clipDragID = id
            }
            updateTimelineMoveEdge(location: location, translation: delta.x, pps: pps)
            updateMainReorderPlan(id, delta: timelineMoveTranslation + timelineEdgeOffset)
        case .track(let row):
            guard canMoveTrackClip(row) else { return }
            if trackDrag == nil { trackDrag = TrackDrag(id: row.id, start: row.start, end: row.end, leading: nil) }
            updateTimelineMoveEdge(location: location, translation: delta.x, pps: pps)
            if var drag = trackDrag {
                    drag.delta = timelineMoveTranslation + timelineEdgeOffset
                    trackDrag = snappedLayerDrag(drag, pps: pps)
                }
        }
    }

    func finishHeldTimelineClip(_ delta: CGPoint, cancelled: Bool, pps: CGFloat) {
        guard let hold = timelineHeldClip else { return }
        let destination = timelineTextDropTarget
        timelineHeldClip = nil; timelineTextDropTarget = nil
        defer { trackDrag = nil; resetClipDrag(); resetTimelineMoveEdge() }
        if cancelled { timelineViewportOffset = hold.viewportOffset; return }
        guard hold.vertical != nil, pps > 0 else { return }
        if hold.vertical == true {
            if case .track(let row) = hold.target, let destination {
                switch destination {
                case .existing(let target):
                    guard overwriteTimelineRow(row, into: target) else { return }
                case .new(let before):
                    guard case .overlay(let id) = row.id, row.icon == "textformat" else { return }
                    insertTextTimelineRow(id, before: before)
                }
                if let moved = studioTracks.first(where: { $0.id == row.id }) { selectTrack(moved) }
            }
            return
        }
        if let move = hold.textMove {
            finishHeldTextTimeMove(move, fingerX: delta.x)
            return
        }
        switch hold.target {
        case .main(let id):
            guard clipDragID == id else { return }
            reorderClip(id, delta: Double(delta.x / pps) + timelineEdgeOffset)
            discardMainClipSpeedDraft()
        case .track(let row):
            guard let drag = trackDrag, drag.id == row.id, canMoveTrackClip(row),
                  let current = studioTracks.first(where: { $0.id == row.id }),
                  abs(current.start - drag.start) < 0.000001, abs(current.end - drag.end) < 0.000001 else { return }
            var finalDrag = drag
            finalDrag.delta = Double(delta.x / pps) + timelineEdgeOffset
            trackDrag = snappedLayerDrag(finalDrag, pps: pps, isEnding: true)
            let range = displayRange(current)
            trackDrag = nil
            selectTrack(current)
            if abs(range.lowerBound - drag.start) > 0.001 { applyTrackRange(current, range: range, edge: nil) }
        }
    }

    func canOverwriteTimelineRow(_ row: StudioTrack) -> Bool {
        guard !isTrackLocked(row.id), !isTrackHidden(row.id), motionDraft == nil,
              audioTimelineTool != .keyframe, row.start.isFinite, row.end.isFinite, row.end > row.start else { return false }
        switch row.id {
        case .overlay, .pip: return true
        case .cue(let id):
            guard let cue = project.cues?.first(where: { $0.id == id }) else { return false }
            return ["music", "effect", "voice"].contains(cue.kind ?? "") &&
                cue.multicamReferenceID == nil && cue.compoundAudioSourceIDs == nil && audioRange(cue) != nil
        case .music: return false
        }
    }

    func canOverwriteTimelineRow(_ row: StudioTrack, into lane: StudioLane) -> Bool {
        guard lane.id != row.rowID, canOverwriteTimelineRow(row) else { return false }
        switch (row.id, lane.id) {
        case (.overlay, .overlay): guard row.icon == lane.icon else { return false }
        case (.pip, .pip), (.cue, .cue): break
        default: return false
        }
        return lane.clips.allSatisfy { clip in
            // Never overwrite protected or linked media. Audio lanes must be ordinary cues.
            if case .cue = row.id, !canOverwriteTimelineRow(clip) { return false }
            let overlaps = row.start < clip.end && clip.start < row.end
            return !overlaps || canOverwriteTimelineRow(clip)
        }
    }

    @discardableResult
    func overwriteTimelineRow(_ row: StudioTrack, into target: TrackKind) -> Bool {
        guard let current = studioTracks.first(where: { $0.id == row.id }),
              let lane = studioLanes.first(where: { $0.id == target }),
              current.rowID == row.rowID, current.start == row.start, current.end == row.end,
              canOverwriteTimelineRow(current, into: lane) else { return false }
        var next = project
        let changed: Bool
        switch (current.id, target) {
        case (.overlay(let id), .overlay(let dest)): changed = next.overwriteOverlayRow(id: id, toRow: dest)
        case (.cue(let id), .cue(let dest)): changed = next.overwriteAudioRow(id: id, toRow: dest, sourceStarts: audioSourceStarts, sourceEnds: audioSourceEnds)
        case (.pip(let id), .pip(let dest)): changed = next.overwritePIPRow(id: id, toRow: dest)
        default: return false
        }
        guard changed else { return false }
        pausePlayback()
        guard commitEditorChange(next) else { return false }
        refreshPreview()
        return true
    }

    func finishHeldTextTimeMove(_ move: TimelineTextTimeMove, fingerX: CGFloat) {
        var overlays = project.canvasOverlays
        guard let index = overlays.firstIndex(where: { $0.id == move.id }),
              move.matches(overlays[index], duration: editorDuration) else { return }
        guard move.hasRoom else {
            showEditorSnackbar(AppString.textSpansTheEntireVideoShortenItsDisplayTimeFirst.rawValue, icon: "arrow.left.and.right")
            return
        }
        let center = timelineRenderCenter(width: move.viewportWidth, pps: move.pps)
        var finalMove = move
        finalMove.fingerX = fingerX
        let aligned = snappedLayerDrag(finalMove.previewDrag(center: center), pps: move.pps, isEnding: true)
        let alignedFinger = CGFloat(aligned.delta - center + move.initialCenter) * move.pps
        guard let updated = move.applying(to: overlays[index], fingerX: alignedFinger, center: center, duration: editorDuration) else {
            let requested = Double(fingerX / move.pps) + center - move.initialCenter
            let atStart = move.original.lowerBound <= 0.000001 && requested < -0.000001
            let atEnd = move.original.upperBound >= move.duration - 0.000001 && requested > 0.000001
            if atStart || atEnd {
                showEditorSnackbar(AppString.thisIsTheStartOrEndOfTheProject.rawValue, icon: "arrow.left.and.right")
            }
            return
        }
        // 실제 저장할 변경이 있는 경우에만 한 번 Undo를 기록합니다.
        pushUndo()
        overlays[index] = updated
        project.overlays = overlays
        trackDrag = nil
        persist()
        if let row = studioTracks.first(where: { $0.id == .overlay(move.id) }) { selectTrack(row) }
    }

    func updateTrackTrim(_ row: StudioTrack, leading: Bool, translation: CGFloat, pps: CGFloat, width: CGFloat) {
            guard motionDraft == nil, audioTimelineTool != .keyframe, trimDragClipID == nil,
                  (scrubStart == nil || (trackDrag?.id == row.id && trackDrag?.leading == leading)),
                  clipDragID == nil, !isLinkedOriginalTrack(row.id), !isTrackLocked(row.id), trackRowDrag == nil,
                  !(audioTimelineTool == .speed && selectedTrack == row.id) else { return }
            if trackDrag == nil {
                pausePlayback(); selectTrack(row)
                trimInitialPlayhead = playhead
                trimInitialViewportOffset = timelineViewportOffset
                trackDrag = TrackDrag(id: row.id, start: min(editorDuration, max(0, row.start)), end: min(editorDuration, max(row.start, row.end)), leading: leading)
                if case .pip = row.id {} else { beginTimelineScrub() }
            }
            guard trackDrag?.id == row.id, trackDrag?.leading == leading else { return }
            trackDrag?.delta = Double(translation / pps)
            let range = displayRange(row)
            followTrimEdge(start: range.lowerBound, end: range.upperBound, leading: leading,
                           width: width, pps: pps)
            if case .pip(let id) = row.id {
                requestPIPTrimFrame(id: id, row: row, leading: leading)
            } else {
                requestScrubPreview()
            }
    }

    func finishTrackTrim(_ row: StudioTrack, leading: Bool, translation: CGFloat, pps: CGFloat) {
            guard trackDrag?.id == row.id, trackDrag?.leading == leading else { return }
            trackDrag?.delta = Double(translation / pps)
            let range = displayRange(row)
            let edge = trackDrag?.leading
            if scrubStart != nil { stopTimelineScrub() }
            trackDrag = nil
            placeTrimPlayhead(start: range.lowerBound, end: range.upperBound, leading: leading)
            if pipTrimID != nil { clearTrimFrameSession(keepImage: true) }
            guard abs(range.lowerBound - row.start) > 0.001 || abs(range.upperBound - row.end) > 0.001 else {
                seekPreview(immediateStill: true); return
            }
            applyTrackRange(row, range: range, edge: edge)
            if case .overlay = row.id { seekPreview(immediateStill: true) }
            checkpointEditorCursor(force: true)
    }

    func cancelTrackTrim(restorePreview: Bool = true) {
        guard trackDrag?.leading != nil else { return }
        trackDrag = nil
        if scrubStart != nil { stopTimelineScrub() }
        clearTrimFrameSession()
        playhead = min(editorDuration, max(0, trimInitialPlayhead))
        timelineViewportOffset = trimInitialViewportOffset
        trimPausedBoundary = nil
        if restorePreview, !previewLoading { seekPreview(immediateStill: true) }
        else { scrubNeedsResumeSeek = true }
    }

    func requestPIPTrimFrame(id: UUID, row: StudioTrack, leading: Bool) {
        if pipTrimID != id {
            clearTrimFrameSession()
            pipTrimID = id; trimPausedBoundary = nil
            trimPreviewImage = previewStillImage
            cancelPreviewStill(clear: false)
            seekGeneration = UUID()
            pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false
            player.currentItem?.cancelPendingSeeks()
        }
        let range = displayRange(row)
        let target = leading ? range.lowerBound : max(range.lowerBound, range.upperBound - 1.0 / 30.0)
        trimPreviewRequestedTime = target
        guard trimPreviewTask == nil else { return }
        trimPreviewTask = Task { @MainActor in
            var last: Double?
            while !Task.isCancelled, pipTrimID == id {
                if let time = trimPreviewRequestedTime, time != last {
                    last = time
                    do {
                        let generator: AVAssetImageGenerator
                        if time >= row.start, time < row.end, let item = player.currentItem, !previewLoading {
                            generator = AVAssetImageGenerator(asset: item.asset)
                            generator.videoComposition = item.videoComposition
                        } else {
                            // 기존 합성 범위 밖으로 늘릴 때만 임시 합성을 준비합니다. 동시 작업은 하나로 제한합니다.
                            var draft = project
                            guard let index = draft.videoLayers?.firstIndex(where: { $0.id == id }), var layer = draft.videoLayers?[index] else { return }
                            if leading {
                                let delta = time - layer.start
                                layer.clip.start = max(layer.clip.sourceStart ?? 0, layer.clip.start + delta * layer.clip.speed)
                                layer.start = time
                            } else {
                                layer.clip.setTrimEnd(layer.clip.start + (time + 1.0 / 30.0 - layer.start) * layer.clip.speed, minimum: 0.05)
                            }
                            draft.videoLayers?[index] = layer
                            let result = try await CompositionBuilder.make(project: draft, library: library, quality: .p720, forceCustomVideoComposition: true)
                            generator = AVAssetImageGenerator(asset: result.composition)
                            generator.videoComposition = result.videoComposition
                        }
                        guard !Task.isCancelled, pipTrimID == id else { return }
                        generator.maximumSize = CGSize(width: 640, height: 640)
                        generator.requestedTimeToleranceBefore = .zero
                        generator.requestedTimeToleranceAfter = .zero
                        trimCompositionGenerator = generator
                        let (frame, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
                        guard !Task.isCancelled, pipTrimID == id else { return }
                        trimPreviewImage = UIImage(cgImage: frame); trimOverlayTime = time
                    } catch { /* 정상 프레임을 유지하고 최종 확정 시 정밀 합성합니다. */ }
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    func isTrackHidden(_ track: TrackKind) -> Bool {
        switch track {
        case .overlay(let id): return editorProject.overlayByID[id]?.hidden == true
        case .pip(let id): return editorProject.pipByID[id]?.hidden == true
        case .cue(let id):
            ensureTimelineReadCache()
            if timelineReadCache.compoundAudioRows[id] != nil { return managedTrackState([track]).allHidden }
            return audioCue(id: id)?.muted == true
        case .music: return false
        }
    }

    func isTrackLocked(_ track: TrackKind) -> Bool {
        switch track {
        case .overlay(let id): return editorProject.overlayByID[id]?.locked == true
        case .pip(let id): return editorProject.pipByID[id]?.locked == true
        case .cue(let id):
            ensureTimelineReadCache()
            if timelineReadCache.compoundAudioRows[id] != nil { return managedTrackState([track]).lockedCount > 0 }
            return audioCue(id: id)?.locked == true
        case .music: return false
        }
    }

    func applyTrackRange(_ row: StudioTrack, range: ClosedRange<Double>, edge: Bool?) {
        pushUndo()
        switch row.id {
        case .overlay(let id):
            if let index = project.overlays?.firstIndex(where: { $0.id == id }),
               let item = project.overlays?[index] {
                project.overlays?[index] = item.applyingTimelineRange(range, movingFrom: edge == nil ? row.start : nil)
            }
            persist()
        case .pip(let id):
            if let index = project.videoLayers?.firstIndex(where: { $0.id == id }), var layer = project.videoLayers?[index] {
                if let edge {
                    if edge {
                        let old = layer.clip.start
                        let gap = min(0.05, layer.clip.end - old)
                        layer.clip.start = min(layer.clip.end - gap, max(layer.clip.sourceStart ?? 0, old + (range.lowerBound - row.start) * layer.clip.speed))
                        layer.start += (layer.clip.start - old) / layer.clip.speed
                        let delta = layer.start - row.start
                        func shifted(_ points: [MotionPoint]?) -> [MotionPoint]? {
                            points?.map { MotionPoint(time: $0.time - delta, x: $0.x, y: $0.y, easing: $0.easing) }
                        }
                        layer.motion = shifted(layer.motion)
                        layer.scaleMotion = shifted(layer.scaleMotion)
                        layer.rotationMotion = shifted(layer.rotationMotion)
                        layer.opacityMotion = shifted(layer.opacityMotion)
                        layer.motionExtras?.shiftTimes(by: -delta)
                    } else {
                        layer.clip.setTrimEnd(layer.clip.start + (range.upperBound - row.start) * layer.clip.speed, minimum: 0.05)
                    }
                } else { layer.move(to: range) }
                project.videoLayers?[index] = layer
                if let edge { placeTrimPlayhead(start: layer.start, end: layer.start + layer.clip.duration, leading: edge) }
            }
            persist(); refreshPreview()
        case .music:
            // 이전 버전 배경음악이 영상 끝에서 잘려 있었다면 길이가 늘어나지 않게 일반 음원으로 전환합니다.
            if edge == nil, let file = project.musicFile, let duration = audioDurations[file],
               row.end - row.start < duration - 0.000001 {
                let order = studioLanes.map { $0.id.storageID }
                let cue = AudioCue(file: file, label: AppString.backgroundMusic.rawValue, start: range.lowerBound,
                                   sourceStart: audioSourceStarts[file] ?? 0, length: range.upperBound - range.lowerBound,
                                   volume: 0.25, kind: "music")
                project.musicFile = nil; project.musicStart = nil
                project.cues = (project.cues ?? []) + [cue]
                project.timelineTrackOrder = order.map { $0 == TrackKind.music.storageID ? TrackKind.cue(cue.laneID).storageID : $0 }
                if let height = audioLaneHeights[.music] { audioLaneHeights[.cue(cue.laneID)] = height }
                selectedTrack = .cue(cue.id)
            } else {
                project.musicStart = range.lowerBound
            }
            persist(); refreshPreview()
        case .cue(let id):
            if let index = project.cues?.firstIndex(where: { $0.id == id }), let cue = project.cues?[index],
               let current = audioRange(cue) {
                let normalized = normalizedAudioCue(cue, range: current)
                if let edge, let sourceEnd = audioSourceEnds[cue.file] {
                    project.cues?[index] = normalized.trimmed(to: range, leading: edge, sourceEnd: sourceEnd)
                } else if edge == nil {
                    project.cues?[index] = cue.moved(to: range.lowerBound, visible: current,
                                                       sourceEnd: audioSourceEnds[cue.file],
                                                       sourceBeginning: audioSourceStarts[cue.file] ?? 0,
                                                       projectDuration: editorDuration)
                }
            }
            persist(); refreshPreview()
        }
    }

    @ViewBuilder
    func pipHandles(index: Int, original: VideoLayer, canvas: CGSize, time: Double) -> some View {
            let layer = previewObjectDraft?.pip?.id == original.id ? (previewObjectDraft?.pip ?? original) : original
            if layer.hidden != true && time >= layer.start && time < layer.start+layer.clip.duration,
               let source = pipSizes[layer.id] {
                let size = layer.fittedSize(in:canvas,source:source)
                let pose = layer.motionValue(at:time,position:layer.defaultPosition(index:index,in:canvas,size:size))
                let target = TrackKind.pip(layer.id)
                let geometry = PreviewObjectGeometry(center:CGPoint(x:pose.position.x*canvas.width,y:pose.position.y*canvas.height),
                    size:size,anchor:pose.anchor,scaleX:pose.scale/layer.safeScale*pose.axisScale.width,
                    scaleY:pose.scale/layer.safeScale*pose.axisScale.height,degrees:pose.rotation)
                let guide = PreviewSelectionPolicy.mode(selected:pipSelection == layer.id,playing:wantsPlayback,
                    fullScreen:showFullPreview,animating:false,tab:nil,moving:previewObjectDraft?.target == target,
                    canResize:layer.locked != true)
                ZStack(alignment:.topLeading) {
                    Color.clear
                        .overlay { if guide != .hidden { PreviewSelectionCorners() } }
                        .frame(width:size.width,height:size.height).contentShape(Rectangle())
                        .onTapGesture { selectPreviewObject(target) }
                        .gesture(directPreviewMoveGesture(target:target,geometry:geometry,pose:pose,canvas:canvas))
                        .simultaneousGesture(directPreviewTransformGesture(target:target,geometry:geometry,pose:pose,canvas:canvas))
                        .scaleEffect(x:geometry.scaleX,y:geometry.scaleY,anchor:UnitPoint(x:pose.anchor.x,y:pose.anchor.y))
                        .rotationEffect(.degrees(geometry.degrees),anchor:UnitPoint(x:pose.anchor.x,y:pose.anchor.y))
                        .position(geometry.center)
                    if guide == .resize {
                        directPreviewResizeHandles(target:target,geometry:geometry,pose:pose,canvas:canvas,cornersOnly:true)
                    }
                }.frame(width:canvas.width,height:canvas.height)
            }
    }

    func editLayer(_ layer: VideoLayer, change: (inout VideoLayer) -> Void) {
        guard layer.locked != true else { return }
        guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }), var updated = project.videoLayers?[index] else { return }
        pushUndo(); change(&updated); project.videoLayers?[index] = updated
        persist(); refreshPreview()
    }

    // SwiftUI의 큰 제네릭 표현식을 독립적인 타입 검사 경계로 분리합니다.
    @inline(never)
    func clipTile(_ clip: EditClip, timelineWidth: CGFloat, slice: TimelineMainClipSlice, segmentStart: Double, pps: CGFloat) -> some View {
        let selected: Bool = compoundSelecting ? compoundSelection.contains(clip.id) :
            (selectedCompoundGroup != nil && clip.compoundGroupID == selectedCompoundGroup) ||
            (selectedClipID == clip.id && selectedTrack == nil)
        let hasOriginalAudio: Bool = videoHasOriginalAudio(clip)
        let linked: Bool = hasOriginalAudio && clip.originalAudioDetached != true
        let paired: Bool = linked && selectedTrack == .cue(clip.id)
        let showTrim: Bool = !compoundSelecting && motionDraft == nil && (selected || trimDragClipID == clip.id)
        let groupMembers = selectedCompoundGroup.map { project.compoundMembers(for: $0) } ?? []
        let showLeadingTrim = showTrim && (groupMembers.isEmpty || groupMembers.first?.id == clip.id)
        let showTrailingTrim = showTrim && (groupMembers.isEmpty || groupMembers.last?.id == clip.id)
        let handleInset: CGFloat = max(0, (44 - slice.fullWidth) / 2)
        let handleOffset: CGFloat = 22 + handleInset

        return ZStack {
            accessibleClipTileFace(clip, timelineWidth: timelineWidth, slice: slice,
                                   selected: selected, paired: paired, linked: linked, hasOriginalAudio: hasOriginalAudio)
        }
        .overlay(alignment: .topLeading) {
            if slice.showsStart && compoundSelecting {
                Image(systemName: compoundSelection.contains(clip.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(compoundSelection.contains(clip.id) ? AppTheme.accent : .white)
                    .padding(4).background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
                    .allowsHitTesting(false)
            } else if slice.showsStart && clip.compoundGroupID != nil && compoundInternalGroup == nil {
                Image(systemName: "link").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.accent).padding(3)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            clipTileTrimHandle(clip, leading: true, timelineWidth: timelineWidth,
                               visible: slice.showsStart && showLeadingTrim, offset: -handleOffset)
        }
        .overlay(alignment: .trailing) {
            clipTileTrimHandle(clip, leading: false, timelineWidth: timelineWidth,
                               visible: slice.showsEnd && showTrailingTrim, offset: handleOffset)
        }
        .overlay(alignment: .top) {
            clipTileMotionOverlay(clip, slice: slice, segmentStart: segmentStart, pps: pps)
        }
    }

    // 접힌 복합 클립은 한 타일/접근성 요소이며 내부 썸네일은 실제 미디어를 사용한다.
    @ViewBuilder
    @inline(never)
    func compoundTimelineTile(_ entry: TimelineMainLaneEntry, width: CGFloat, slice: TimelineMainClipSlice,
                              center: Double, pps: CGFloat) -> some View {
        if let first = entry.members.first, let last = entry.members.last {
            let selected = compoundSelecting ? entry.members.allSatisfy { compoundSelection.contains($0.id) } : selectedCompoundGroup == entry.id
            let duration = last.start + last.clip.duration - first.start
            let selectable = ZStack(alignment: .leading) {
                AppTheme.elevated
                ForEach(entry.members) { member in
                    if let child = TimelineMainClipSlice.make(start: member.start + mainDragShift(member.id),
                                                               duration: member.clip.duration, center: center, pps: pps, viewport: width) {
                        clipTileThumbnails(member.clip, timelineWidth: width, slice: child)
                            .frame(width: child.width).offset(x: child.x - slice.x)
                    }
                }
            }
            .frame(width: slice.width, height: mainTimelineLaneHeight)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText, lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 3) {
                    Image(systemName: compoundSelecting ? (selected ? "checkmark.circle.fill" : "circle") : "link")
                    Text(AppString.selectedClipsValue.format(Int64(entry.members.count)))
                }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).padding(3)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    .lineLimit(1).allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                let start = first.start + mainDragShift(first.id)
                let range = start...(start + duration)
                let tracks = motionDraft?.compoundGroup == entry.id ? motionDraft?.tracks : first.clip.compoundAppearance?.motion
                let window = first.clip.compoundAppearance?.motionWindow ?? 0...1
                let times = (tracks?.times(in: window) ?? []).map { start + ($0-window.lowerBound) / max(0.000001, window.upperBound-window.lowerBound) * duration }
                if !times.isEmpty {
                    motionTimelineMarkers(times: times, range: range, pps: pps,
                        active: selected && (motionDraft == nil || motionDraft?.compoundGroup == entry.id),
                        markerY: 7, mainClipID: motionDraft?.compoundGroup == entry.id ? selectedClipID : first.id,
                        viewportRange: slice.visibleTime(start: start, duration: duration))
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(verbatim: duration.timeLabel).font(.system(size: 10,weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.white).padding(3).background(.black.opacity(0.7)).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                guard canSelectTimelineClipByTap else { return }
                selectMainTimelineClip(first.clip)
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppString.p1Compound.localized)
            .accessibilityValue(AppString.selectedClipsValue.format(Int64(entry.members.count)))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selectMainTimelineClip(first.clip) }
            selectable
                .overlay(alignment: .leading) {
                    clipTileTrimHandle(first.clip, leading: true, timelineWidth: width,
                                       visible: selected && !compoundSelecting && slice.showsStart && motionDraft == nil && compoundAdjustment == nil && project.canAdjustCompound(entry.id),
                                       offset: -22-max(0,(44-CGFloat(duration)*pps)/2))
                }
                .overlay(alignment: .trailing) {
                    clipTileTrimHandle(last.clip, leading: false, timelineWidth: width,
                                       visible: selected && !compoundSelecting && slice.showsEnd && motionDraft == nil && compoundAdjustment == nil && project.canAdjustCompound(entry.id),
                                       offset: 22+max(0,(44-CGFloat(duration)*pps)/2))
                }
        }
    }

    private func clipTileThumbnails(_ clip: EditClip, timelineWidth: CGFloat, slice: TimelineMainClipSlice) -> some View {
        let original: EditClip? = trimDragClipID == clip.id
            ? trimUndoSnapshot?.clips.first(where: { $0.id == clip.id }) : nil
        let still: Bool = clip.isStillImage
        let start: Double = still ? 0 : (original?.start ?? clip.start)
        let end: Double = still ? 0.05 : (original?.end ?? clip.end)
        let strip = ClipThumbnailStrip(url: library.mediaURL(for: clip, projectID: project.id),
                                      start: start, end: end,
                                      viewportStart: Double(slice.localOffset),
                                      fullClipWidth: slice.fullWidth, densityViewportWidth: timelineWidth,
                                      still: still, rotation: clip.rotationDegrees ?? 0, mirrored: clip.mirrored == true)
        return strip.frame(width: slice.width, height: mainTimelineLaneHeight)
    }

    private func clipTileDurationLabel(_ clip: EditClip) -> some View {
        let duration: String = clip.duration.timeLabel
        let derived: String? = clip.displayDerivedEditLabel(language: editorLocale.identifier)
        let title: String = derived.map { $0 + " · " + duration } ?? duration
        return Text(verbatim: title)
            .lineLimit(1)
            .foregroundStyle(.white)
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .padding(4)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
            .padding(5)
    }

    private func clipTileAudioBadge(linked: Bool) -> some View {
        Image(systemName: linked ? "link" : "link.badge.plus")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(linked ? Color.white : Color.orange)
            .padding(4)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
            .padding(4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func clipTileFace(_ clip: EditClip, timelineWidth: CGFloat, slice: TimelineMainClipSlice,
                              selected: Bool, paired: Bool, linked: Bool, hasOriginalAudio: Bool) -> some View {
        let border: Color = selected ? AppTheme.accent : (paired ? AppTheme.accent.opacity(0.75) : AppTheme.secondaryText.opacity(0.36))
        let borderWidth: CGFloat = selected || paired ? 2 : 1
        return ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 7).fill(AppTheme.elevated)
            clipTileThumbnails(clip, timelineWidth: timelineWidth, slice: slice)
            if slice.showsStart {
                clipTileDurationLabel(clip)
            }
        }
        .overlay(alignment: .topTrailing) {
            if slice.showsEnd && hasOriginalAudio {
                clipTileAudioBadge(linked: linked)
            }
        }
        // 썸네일 로딩 전에도 각 클립의 영역/경계를 즉시 식별할 수 있습니다.
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(border, lineWidth: borderWidth))
    }

    private func accessibleClipTileFace(_ clip: EditClip, timelineWidth: CGFloat, slice: TimelineMainClipSlice,
                                        selected: Bool, paired: Bool, linked: Bool, hasOriginalAudio: Bool) -> some View {
        let durationLabel: String = AppString.videoClipDurationValue.format(String(describing: clip.duration.timeLabel))
        let audioLabel: String = hasOriginalAudio
            ? (linked ? AppString.originalAudioLinked : AppString.originalAudioDetached).localized : ""
        let label: String = durationLabel + audioLabel
        let traits: AccessibilityTraits = selected ? [.isButton, .isSelected] : .isButton
        let face = clipTileFace(clip, timelineWidth: timelineWidth, slice: slice,
                               selected: selected, paired: paired, linked: linked, hasOriginalAudio: hasOriginalAudio)
        let selectable = face.simultaneousGesture(TapGesture().onEnded {
            guard canSelectTimelineClipByTap else { return }
            selectMainTimelineClip(clip)
        })
        let accessible = selectable
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityHint(AppString.tapToSelectAndHoldToReorder.localized)
            .accessibilityAddTraits(traits)
            .accessibilityAction {
                selectMainTimelineClip(clip)
            }
        return accessible
            .accessibilityAction(named: Text(AppString.transitionFromPreviousClip.localized)) {
                if let index = project.clips.firstIndex(where: { $0.id == clip.id }), index > 0 {
                    beginTransitionEditor(leftID: project.clips[index - 1].id, rightID: clip.id)
                }
            }
            .accessibilityAction(named: Text(AppString.transitionToNextClip.localized)) {
                if let index = project.clips.firstIndex(where: { $0.id == clip.id }), index + 1 < project.clips.count {
                    beginTransitionEditor(leftID: clip.id, rightID: project.clips[index + 1].id)
                }
            }
    }

    @ViewBuilder
    private func clipTileTrimHandle(_ clip: EditClip, leading: Bool, timelineWidth: CGFloat,
                                    visible: Bool, offset: CGFloat) -> some View {
        if visible {
            trimHandle(clip: clip, leading: leading, timelineWidth: timelineWidth)
                .frame(width: 44, height: mainTimelineLaneHeight)
                .offset(x: offset)
        }
    }

    @ViewBuilder
    private func clipTileMotionOverlay(_ clip: EditClip, slice: TimelineMainClipSlice,
                                       segmentStart: Double, pps: CGFloat) -> some View {
        let range: ClosedRange<Double> = segmentStart...(segmentStart + clip.duration)
        let viewportRange = slice.visibleTime(start: segmentStart, duration: clip.duration)
        if let draft = motionDraft, draft.target == .main(clip.id) {
            let times: [Double] = draft.times.map { draft.globalTime($0) }
            motionTimelineMarkers(times: times, range: range, pps: pps, active: true, markerY: 7,
                                  mainClipID: clip.id, viewportRange: viewportRange)
        } else if clip.mainMotion != nil {
            let keys: [Double] = editorProject.mainClipIndex.start(of: clip.id) == segmentStart
                ? (editorProject.mainKeyTimes[clip.id] ?? []) : TimelineVisualKeyTimes.main(clip, start: segmentStart)
            motionTimelineMarkers(times: keys, range: range, pps: pps, active: motionDraft == nil, markerY: 7,
                                  mainClipID: clip.id, viewportRange: viewportRange)
        }
    }

    // 원본 방향을 적용한 프레임에 편집된 회전과 좌우 반전을 추가합니다.
    func trimFrameImage(_ frame: CGImage, clip: EditClip) -> UIImage {
        let image = UIImage(cgImage: frame)
        let degrees = clip.rotationDegrees ?? 0
        guard degrees != 0 || clip.mirrored == true || clip.crop != nil else { return image }
        let size = CGSize(width: frame.width, height: frame.height)
        let stage = ClipCropGeometry.stageSize(source: size, degrees: degrees)
        let region = clip.crop?.rect(in: stage) ?? CGRect(origin: .zero, size: stage)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: region.size, format: format)
        return renderer.image { rendererContext in
            let context = rendererContext.cgContext
            let transform = ClipCropGeometry.stageTransform(source: size, degrees: degrees,
                                                             mirrored: clip.mirrored == true,
                                                             straighten: clip.crop?.normalized.straighten ?? 0)
                .concatenating(CGAffineTransform(translationX: -region.minX, y: -region.minY))
            context.concatenate(transform)
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    func beginTrimPreview(for clip: EditClip) {
        trimPreviewTask?.cancel()
        trimPreviewGenerator?.cancelAllCGImageGeneration()
        trimCompositionGenerator?.cancelAllCGImageGeneration()
        trimPreviewImage = previewStillImage
        cancelPreviewStill(clear: false)
        seekGeneration = UUID()
        pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false
        player.currentItem?.cancelPendingSeeks()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: library.mediaURL(for: clip, projectID: project.id)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        trimPreviewGenerator = generator
        let originalStart = clipStart(clip)
        let compositionGenerator = (previewLoading || previewError != nil ? nil : player.currentItem).map { item in
            let result = AVAssetImageGenerator(asset: item.asset)
            result.videoComposition = item.videoComposition
            result.maximumSize = CGSize(width: 720, height: 720)
            result.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
            result.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
            return result
        }
        trimCompositionGenerator = compositionGenerator
        trimPreviewTask = Task { @MainActor in
            var lastTime: Double?
            while !Task.isCancelled {
                if let time = trimPreviewRequestedTime, time != lastTime {
                    lastTime = time
                    let insideOriginal = time >= clip.start && time < clip.end
                    let composedTime = originalStart + (time - clip.start) / min(10, max(0.1, clip.speed))
                    if insideOriginal, let compositionGenerator,
                       let (frame, _) = try? await compositionGenerator.image(at: CMTime(seconds: composedTime, preferredTimescale: 600)), !Task.isCancelled {
                        if trimDragClipID == clip.id { trimPreviewImage = UIImage(cgImage: frame); if let edited = project.clips.first(where: { $0.id == clip.id }) { trimOverlayTime = clipStart(edited) + max(0, (time - edited.start) / min(10, max(0.1, edited.speed))) } }
                    } else if let (frame, _) = try? await generator.image(at: CMTime(seconds: clip.physicalSampleTime(time), preferredTimescale: 600)), !Task.isCancelled {
                        if trimDragClipID == clip.id {
                            trimPreviewImage = trimFrameImage(frame, clip: clip)
                            if let edited = project.clips.first(where: { $0.id == clip.id }) {
                                trimOverlayTime = clipStart(edited) + max(0, (time - edited.start) / min(10, max(0.1, edited.speed)))
                            }
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(24))
            }
        }
    }

    func clearTrimFrameSession(keepImage: Bool = false) {
        if keepImage, let image = trimPreviewImage {
            previewStillImage = image; previewStillTime = playhead
        }
        trimPreviewTask?.cancel(); trimPreviewTask = nil
        trimPreviewGenerator?.cancelAllCGImageGeneration(); trimPreviewGenerator = nil
        trimCompositionGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator = nil
        trimPreviewRequestedTime = nil; trimPreviewImage = nil; trimOverlayTime = nil
        pipTrimID = nil; trimActiveLeading = nil; trimLimitReached = false
    }

    func updateCompoundTimelineTrim(_ group: UUID, leading: Bool, translation: CGFloat, width: CGFloat, pps: CGFloat) {
        guard !audioBusy, !importing, compoundAdjustment == nil else { return }
        if compoundTrimDraft == nil {
            let members = project.compoundMembers(for: group)
            guard let first = members.first, project.canAdjustCompound(group) else { return }
            let total = members.reduce(0.0) { $0+$1.duration }
            guard total > 0.1 else { return }
            pausePlayback()
            compoundTrimDraft = CompoundTimelineTrimDraft(group: group, original: project, undo: snapshot(),
                selection: selectedClipID, start: clipStart(first), total: total, cursor: playhead,
                offset: timelineViewportOffset, retained: 0...total)
            trimDragClipID = first.id; trimActiveLeading = leading
            trimPreviewImage = previewStillImage
            cancelPreviewStill(clear: false)
            if !previewLoading, let item = player.currentItem {
                let generator = AVAssetImageGenerator(asset: item.asset)
                generator.videoComposition = item.videoComposition
                generator.maximumSize = CGSize(width: 720, height: 720)
                generator.requestedTimeToleranceBefore = CMTime(seconds: 0.025, preferredTimescale: 600)
                generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
                trimCompositionGenerator = generator
                trimPreviewTask = Task { @MainActor in
                    var last: Double?
                    while !Task.isCancelled {
                        if let time = trimPreviewRequestedTime, time != last {
                            last = time
                            if let (frame, _) = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)), !Task.isCancelled,
                               trimPreviewRequestedTime == time, compoundTrimDraft != nil {
                                trimPreviewImage = UIImage(cgImage: frame); trimOverlayTime = playhead
                            }
                        }
                        try? await Task.sleep(for: .milliseconds(24))
                    }
                }
            }
        }
        guard var draft = compoundTrimDraft, draft.group == group else { return }
        let delta = Double(translation/pps)
        let boundary = leading ? min(draft.total-0.1, max(0, delta)) : max(0.1, min(draft.total, draft.total+delta))
        // Magnetic alignment has already been resolved in updateTimelineTrim.
        let retained = leading ? boundary...draft.total : 0...boundary
        if retained != draft.retained {
            var next = draft.original
            if retained == 0...draft.total || next.trimCompoundGroup(group, keeping: retained,
                audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts) {
                let ids = Set(draft.original.compoundMembers(for: group).map(\.id))
                next.followDrawingFrames(from: draft.original.clips, oldOverlays: draft.original.overlays)
                project = next
                selectedClipID = next.clips.first(where: { ids.contains($0.id) })?.id
                draft.retained = retained; compoundTrimDraft = draft
            }
        }
        if leading { timelineViewportOffset = draft.cursor + draft.offset - playhead - draft.retained.lowerBound }
        let end = draft.start + draft.retained.upperBound-draft.retained.lowerBound
        followTrimEdge(start: draft.start, end: end, leading: leading, width: width, pps: pps)
        trimPreviewRequestedTime = draft.start + (leading ? draft.retained.lowerBound : max(draft.retained.lowerBound, draft.retained.upperBound-1/30.0))
    }

    func finishCompoundTimelineTrim(leading: Bool) {
        guard let draft = compoundTrimDraft else { return }
        compoundTrimDraft = nil; trimDragClipID = nil
        clearTrimFrameSession()
        let changed = draft.retained != 0...draft.total
        if changed {
            pushUndo(draft.undo)
            placeTrimPlayhead(start: draft.start, end: draft.start+draft.retained.upperBound-draft.retained.lowerBound, leading: leading)
            checkpointEditorCursor(force: true); persist(); refreshPreview()
        } else {
            selectedClipID = draft.selection
            playhead = draft.cursor; timelineViewportOffset = draft.offset
            seekPreview(immediateStill: true)
        }
    }

    func cancelCompoundTimelineTrim() {
        guard let draft = compoundTrimDraft else { return }
        compoundTrimDraft = nil; trimDragClipID = nil
        project = draft.original; selectedClipID = draft.selection
        playhead = draft.cursor; timelineViewportOffset = draft.offset
        clearTrimFrameSession(); trimPausedBoundary = nil
    }

    func cancelMainTrim() {
        if compoundTrimDraft != nil { cancelCompoundTimelineTrim(); timelinePanTrim = nil; timelineTrimScroll = nil; return }
        guard trimDragClipID != nil else { return }
        if let original = trimUndoSnapshot { project.clips = original.clips }
        trimUndoSnapshot = nil; trimDragClipID = nil
        playhead = min(editorDuration, max(0, trimInitialPlayhead))
        timelineViewportOffset = trimInitialViewportOffset
        clearTrimFrameSession()
        trimPausedBoundary = nil
    }

    // 위치 표시는 손잡이 경계와 즉시 일치시키되 뷰포트는 별도로 유지하여 드래그 좌표가 뛰지 않게 합니다.
    func followTrimEdge(start: Double, end: Double, leading: Bool, width: CGFloat, pps: CGFloat) {
        let center = timelineCenterTime
        let edge = min(editorDuration, max(0, leading ? start : end))
        var nextCenter = center
        if width > 0, pps > 0 {
            let x = width / 2 + CGFloat(edge - center) * pps
            let margin = min(width * 0.3, max(24, width / 2 - 1))
            nextCenter += Double((x - min(width - margin, max(margin, x))) / pps)
        }
        playhead = edge
        timelineViewportOffset = nextCenter - edge
        trimPausedBoundary = leading ? nil : (logical: edge, lower: start)
    }

    // 종료 경계는 논리 시간과 실제 디코드 시간을 분리합니다.
    func placeTrimPlayhead(start: Double, end: Double, leading: Bool) {
        timelineViewportOffset = 0
        playhead = min(editorDuration, max(0, leading ? start : end))
        trimPausedBoundary = leading ? nil : (logical: playhead, lower: start)
    }

    func trimHandle(clip: EditClip, leading: Bool, timelineWidth: CGFloat) -> some View {
        ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 6)
                .fill((trimDragClipID == clip.id || compoundTrimDraft != nil) && trimActiveLeading == leading ? Color.red : AppTheme.accent)
                .frame(width: 14, height: 48)
                .overlay {
                    Capsule().fill(.white).frame(width: 3, height: 18)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.7), lineWidth: 1)
                }
        }
            .contentShape(Rectangle())
            .frame(minWidth: 44, minHeight: 56)
            .accessibilityLabel(leading ? AppString.trimClipStart.localized : AppString.trimClipEnd.localized)
    }

    func updateMainTrim(clip: EditClip, leading: Bool, timelineWidth: CGFloat, translation: CGFloat) {
                guard pipTrimID == nil, trackDrag == nil, scrubStart == nil, clipDragID == nil, trackRowDrag == nil,
                      let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                selectedClipID = clip.id
                if trimDragClipID != clip.id {
                    pausePlayback()
                    trimDragClipID = clip.id
                    trimActiveLeading = leading
                    trimPausedBoundary = nil
                    trimDragStart = project.clips[index].start
                    trimDragEnd = project.clips[index].end
                    trimDragSecondsPerPoint = min(10, max(0.1, clip.speed)) / Double(60 * timelineZoom)
                    trimInitialViewportOffset = timelineViewportOffset
                    trimInitialPlayhead = playhead
                    trimInitialCenterTime = timelineCenterTime
                    beginTrimPreview(for: clip)
                    trimUndoSnapshot = snapshot()
                }
                let delta = Double(translation) * trimDragSecondsPerPoint
                if leading {
                    let minimum = min(0.1, max(0.000001, trimDragEnd - trimDragStart))
                    project.clips[index].start = min(trimDragEnd - minimum, max(project.clips[index].sourceStart ?? 0, trimDragStart + delta))
                    // 앞부분을 줄이면 뒤 클립의 시간도 당겨지므로 화면 중심을 함께 이동합니다.
                    timelineViewportOffset = trimInitialCenterTime - playhead - (project.clips[index].start - trimDragStart) / max(0.1, min(10, clip.speed))
                } else {
                    project.clips[index].setTrimEnd(trimDragEnd + delta, minimum: min(0.1, max(0.000001, trimDragEnd - trimDragStart)))
                }
                // 손잡이가 중앙 근처의 표시 영역을 벗어나면 타임라인을 함께 이동합니다.
                let pps = 60 * timelineZoom
                let edited = project.clips[index]
                let start = clipStart(edited)
                followTrimEdge(start: start, end: start + edited.duration, leading: leading, width: timelineWidth, pps: pps)
                let hitLimit = leading ? (edited.start <= (edited.sourceStart ?? 0) + 0.0001 || edited.start >= trimDragEnd - 0.1001) : ((!edited.isStillImage && edited.end >= edited.sourceDuration - 0.0001) || edited.end <= trimDragStart + 0.1001)
                if hitLimit && !trimLimitReached && trimBoundarySnap.latched == nil { UISelectionFeedbackGenerator().selectionChanged() }
                trimLimitReached = hitLimit
                let target = leading ? edited.start : max(edited.start, edited.end - min(10, max(0.1, edited.speed)) / 30.0)
                trimPreviewRequestedTime = target
                // 오버레이 시간은 완료된 프레임과 함께 갱신합니다.
    }

    func finishMainTrim(clip: EditClip, leading: Bool) {
                guard trimDragClipID == clip.id else { return }
                trimDragClipID = nil
                discardMainClipSpeedDraft()
                if let edited = project.clips.first(where: { $0.id == clip.id }) {
                    if (abs(edited.start - trimDragStart) > 0.000001 || abs(edited.end - trimDragEnd) > 0.000001), let original = trimUndoSnapshot {
                        pushUndo(original)
                    }
                    let originalDuration = (trimDragEnd - trimDragStart) / min(10, max(0.1, edited.speed))
                    if leading, let index = project.clips.firstIndex(where: { $0.id == clip.id }) {
                        let shift = (edited.start - trimDragStart) / min(10, max(0.1, edited.speed))
                        if edited.visualEffect != nil, edited.effectStart != nil || edited.effectEnd != nil {
                            project.clips[index].effectStart = (edited.effectStart ?? 0) - shift
                            project.clips[index].effectEnd = (edited.effectEnd ?? originalDuration) - shift
                        }
                        if let effects = edited.additionalEffects {
                            project.clips[index].additionalEffects = effects.map { effect in
                                var value = effect; value.start -= shift; value.end -= shift; return value
                            }
                        }
                    }
                    project.shiftLayers(startingAt: clipStart(edited) + originalDuration, by: edited.duration - originalDuration)
                    if let original = trimUndoSnapshot {
                        project.followDrawingFrames(from: original.clips, oldOverlays: original.overlays)
                    }
                }
                trimUndoSnapshot = nil
                if let edited = project.clips.first(where: { $0.id == clip.id }) {
                    let start = clipStart(edited)
                    placeTrimPlayhead(start: start, end: start + edited.duration, leading: leading)
                }
                clearTrimFrameSession(keepImage: true)
                checkpointEditorCursor(force: true)
                persist()
                refreshPreview()
    }

}

#if targetEnvironment(macCatalyst)
// 복사 대상은 현재 프로젝트의 안정 ID만 보유한다. 원본이 삭제되면 붙여넣기를 거절한다.
enum MacEditorOperation { case split, duplicate, delete }

enum MacEditorClipboard {
    case main(UUID), compound(UUID), overlay(UUID), pip(UUID), audio(UUID)
}

extension EditorView {
    var macCanEditTimeline: Bool {
        canHandleTimelineKeyboard && !isTutorialPractice && scenePhase == .active && !showFullPreview && !showMacShortcutGuide &&
        !showAddPicker && !showMacAddSource && !showMacAddImporter && !showTimelineManager && !showEditorPreferences &&
        !showPhotoDuration && !showEditingTemplates && !timelineScrubActive && recorder == nil && !preparingRecording &&
        !textMode && !canvasMode && !stickerMode && !audioMode && motionDraft == nil &&
        effectDraft == nil && colorDraft == nil && transitionDraft == nil &&
        mosaicWorkspace == nil && multicamCreation == nil && cropEditingClip == nil &&
        frameArtworkRequest == nil && !usesDedicatedTrackWorkspace &&
        trimDragClipID == nil && trackDrag == nil && clipDragID == nil && trackRowDrag == nil &&
        timelineHeldClip == nil && timelinePanTrim == nil && scrubStart == nil
    }

    private var macSelectedItem: MacEditorClipboard? {
        if selectedCompoundAudioGroup != nil { return nil }
        if let track = selectedTrack {
            switch track {
            case .overlay(let id): return .overlay(id)
            case .pip(let id): return .pip(id)
            case .cue(let id): return .audio(id)
            default: return nil
            }
        }
        if let group = selectedCompoundGroup { return .compound(group) }
        return selectedClip.map { .main($0.id) }
    }

    @discardableResult
    private func macPerformItem(_ item: MacEditorClipboard, operation: MacEditorOperation) -> Bool {
        guard macCanEditTimeline, !compoundSelecting else { return false }
        switch item {
        case .main(let id):
            guard let clip = project.clips.first(where: { $0.id == id }),
                  clip.compoundGroupID == compoundInternalGroup || clip.compoundGroupID == nil && compoundInternalGroup == nil else { return false }
            switch operation {
            case .split:
                guard selectedClipID == id, canUseSharedVideoTool(.split, clip: clip, layer: nil) else { return false }
                splitSelected()
            case .duplicate: guard canUseSharedVideoTool(.duplicate, clip: clip, layer: nil) else { return false }; duplicateClip(clip)
            case .delete: guard canUseSharedVideoTool(.delete, clip: clip, layer: nil), clip.originalAudioDetached == true || clip.originalAudioSettings?.locked != true else { return false }; removeClip(clip)
            }
        case .compound(let id):
            guard !project.compoundMembers(for: id).isEmpty else { return false }
            switch operation {
            case .split: guard canSplitCompound(id) else { return false }; splitCompound(id)
            case .duplicate: duplicateCompound(id)
            case .delete:
                let members = project.compoundMembers(for: id)
                guard project.clips.count > members.count, !members.contains(where: { $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true }) else { return false }
                deleteCompound(id)
            }
        case .overlay(let id):
            guard let item = project.canvasOverlays.first(where: { $0.id == id }), item.locked != true else { return false }
            switch operation {
            case .split:
                guard item.hidden != true else { return false }
                if item.text != nil { splitContextualText(item) }
                else { splitDrawingOverlay(item) }
            case .duplicate: duplicateContextualOverlay(item)
            case .delete: deleteContextualOverlay(item)
            }
        case .pip(let id):
            guard let layer = project.videoLayers?.first(where: { $0.id == id }) else { return false }
            let tool: SharedVideoTool
            switch operation {
            case .split: tool = .split
            case .duplicate: tool = .duplicate
            case .delete: tool = .delete
            }
            guard canUseSharedVideoTool(tool, clip: layer.clip, layer: layer) else { return false }
            performSharedVideoTool(tool, clip: layer.clip, layer: layer)
        case .audio(let id):
            guard let cue = audioCue(id: id), cue.locked != true else { return false }
            switch operation {
            case .split: guard canSplitAudio(cue) else { return false }; splitAudioCue(cue)
            case .duplicate: guard !project.isLinkedOriginalAudio(id) else { return false }; duplicateAudioCue(cue)
            case .delete: deleteAudioCue(cue)
            }
        }
        return true
    }

    func macPerformMediaRow(_ id: UUID, operation: MacEditorOperation) {
        guard macCanEditTimeline, !compoundSelecting,
              let clip = project.clips.first(where: { $0.id == id }) else { return }
        let item: MacEditorClipboard
        if let group = clip.compoundGroupID, compoundInternalGroup == nil {
            item = .compound(group)
        } else { item = .main(id) }
        // Right-click uses the clicked stable ID, never a cursor-derived selection.
        _ = macPerformItem(item, operation: operation)
    }

    func macImportDroppedMedia(_ urls: [URL]) -> Bool {
        guard macCanEditTimeline, !compoundSelecting, !urls.isEmpty,
              urls.allSatisfy({ url in
                  guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
                  return type.conforms(to: .movie) || type.conforms(to: .image)
              }) else { return false }
        guard prepareMainMediaInsertion(before: mainMediaInsertionBeforeIDAtPlayhead()) else { return false }
        importing = true
        Task { await appendFileMedia(urls) }
        return true
    }


    // Scroll-only input is separate from touch/press trim and never reorders clips.
    private func macBeginWheel(zoom: Bool, width: CGFloat, pps: CGFloat) -> Bool {
        guard macCanEditTimeline, !compoundSelecting, pps.isFinite, pps > 0 else { return false }
        if zoom {
            macWheelZoomStart = timelineZoom
        } else {
            beginTimelineScrub(width: width, pps: pps, includeOtherTracks: true)
            macWheelScrubActive = true
        }
        return true
    }

    private func macChangeWheel(_ delta: CGFloat, zoom: Bool, width: CGFloat, pps: CGFloat) {
        guard delta.isFinite, pps.isFinite, pps > 0, scenePhase == .active else { return }
        if zoom, let original = macWheelZoomStart {
            let factor = CGFloat(exp(Double(min(1200, max(-1200, -delta))) * 0.003))
            let minimum = TimelineZoomLayout.minimum(duration: timelineScopeDuration, width: width)
            let next = min(TimelineZoomLayout.maximum, max(minimum, original * factor))
            guard abs(next - timelineZoom) > 0.0001 else { return }
            timelineFitActive = false
            timelineZoom = next
            lastScale = next
            timelineZoomDirty = true
        } else if !zoom, macWheelScrubActive, let start = scrubStart {
            let scale = timelineScrubPPS ?? pps
            let target = snappedTimelineDrag(start: start, translation: delta, pps: scale, sampleTime: CACurrentMediaTime())
            updateTimelineContentScrub(target, translation: delta, pps: scale)
            requestScrubPreview()
        }
    }

    private func macFinishWheel(zoom: Bool) {
        if zoom {
            guard macWheelZoomStart != nil else { return }
            macWheelZoomStart = nil
            checkpointTimelineZoom()
        } else if macWheelScrubActive {
            macWheelScrubActive = false
            if scrubStart != nil { finishTimelineScrub(at: playhead) }
        }
    }

    var macMenuContext: FrameMacEditorMenuContext {
        let enabled = macCanEditTimeline && !compoundSelecting
        let item = enabled ? macSelectedItem : nil
        return FrameMacEditorMenuContext(
            enabled: enabled,
            save: { if macCanEditTimeline, !compoundSelecting, persist() { checkpointEditorCursor(force: true); checkpointTimelineZoom() } },
            importMedia: { if macCanEditTimeline && !compoundSelecting { openMainMediaPickerAtPlayhead() } },
            export: {
                guard macCanEditTimeline, !compoundSelecting else { return }
                finishMotionEditor(save: true, rebuild: false)
                guard motionDraft == nil else { return }
                tutorialTip = nil; showExport = true; suspendPreviewForExport(); offerTutorialTip(.export)
            },
            split: item.map { target in { _ = macPerformItem(target, operation: .split) } },
            duplicate: item.map { target in { _ = macPerformItem(target, operation: .duplicate) } },
            delete: item.map { target in { _ = macPerformItem(target, operation: .delete) } },
            zoomIn: { if macCanEditTimeline && !compoundSelecting { zoomTimeline(by: 1.5) } },
            zoomOut: { if macCanEditTimeline && !compoundSelecting { zoomTimeline(by: 1 / 1.5) } },
            fit: { if macCanEditTimeline && !compoundSelecting { zoomTimeline(by: 1, fit: true) } },
            guide: { if macCanEditTimeline && !compoundSelecting { pausePlayback(); showMacShortcutGuide = true } },
            settings: { if macCanEditTimeline && !compoundSelecting { pausePlayback(); showEditorPreferences = true } })
    }

    func handleMacTimelineKey(_ key: KeyPress) -> KeyPress.Result {
        guard macCanEditTimeline,
              !key.modifiers.contains(.control), !key.modifiers.contains(.option) else { return .ignored }
        let command = key.modifiers.contains(.command)
        let character = key.characters.lowercased()
        if key.key == .escape, !command {
            if compoundSelecting { cancelCompoundSelection() }
            else { clearTimelineSelection() }
            return .handled
        }
        if command && !key.modifiers.contains(.shift) {
            if character == "a" {
                guard compoundInternalGroup == nil, selectedTrack == nil, project.clips.count >= 2 else { return .ignored }
                pausePlayback()
                compoundSelecting = true
                compoundSelection = Set(project.clips.map(\.id))
                return .handled
            }
            guard !compoundSelecting else { return .ignored }
            switch character {
            case "s":
                if persist() { checkpointEditorCursor(force: true); checkpointTimelineZoom() }
                return .handled
            case "i": openMainMediaPickerAtPlayhead(); return .handled
            case "c":
                guard let item = macSelectedItem else { return .ignored }
                macClipboard = item
                return .handled
            case "v":
                guard let item = macClipboard, macPerformItem(item, operation: .duplicate) else { return .ignored }
                return .handled
            case "b", "d":
                guard let item = macSelectedItem, macPerformItem(item, operation: character == "b" ? .split : .duplicate) else { return .ignored }
                return .handled
            default: return .ignored
            }
        }
        guard !command, !compoundSelecting else { return .ignored }
        if key.key == .delete {
            guard let item = macSelectedItem, macPerformItem(item, operation: .delete) else { return .ignored }
            return .handled
        }
        switch character {
        case "+", "=": zoomTimeline(by: 1.5)
        case "-": zoomTimeline(by: 1 / 1.5)
        case "k":
            if wantsPlayback || player.timeControlStatus != .paused { togglePlayback() }
        case "l":
            if player.rate < 0 { _ = pausePlayback() }
            if !wantsPlayback && player.timeControlStatus == .paused { togglePlayback() }
        case "j":
            // Native reverse only: do not simulate reverse via forward seeks.
            guard let item = player.currentItem, item.canPlayReverse, item.status == .readyToPlay,
                  !isSeeking, detailPlaybackRange == nil, playhead > 0 else { return .ignored }
            let current = pausePlayback() ?? playhead
            playhead = min(editorDuration, max(0, current))
            guard abs(player.currentTime().seconds - playhead) <= max(0.01, motionFrameDuration) else { return .ignored }
            cancelPreviewStill(clear: true)
            macReversePlayback = true
            wantsPlayback = true
            player.rate = -1
        default: return .ignored
        }
        return .handled
    }
}
#endif
