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
    func editOverlay(_ item: CanvasOverlay, change: (inout CanvasOverlay) -> Void) {
        guard item.locked != true else { return }
        var overlays = project.canvasOverlays
        guard let index = overlays.firstIndex(where: { $0.id == item.id }) else { return }
        pausePlayback()
        pushUndo()
        change(&overlays[index])
        project.overlays = overlays
        persist()
    }

    func editClip(_ clip: EditClip, change: (inout EditClip) -> Void) {
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        var next = project
        change(&next.clips[index])
        guard next.clips != project.clips, commitEditorChange(next) else { return }
        refreshPreview()
    }

    var selectedClip: EditClip? { editorProject.mainClipIndex.clip(id: selectedClipID) }

    func updateClip(_ id: UUID, mutation: (inout EditClip) -> Void) {
        guard let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
        mutation(&project.clips[index]); persist()
    }

    func snapshot() -> EditorSnapshot { EditorSnapshot(clips: project.clips, canvas: project.canvas, titleOverlay: project.titleOverlay, sparkleOverlay: project.sparkleOverlay, cues: project.cues, musicStart: project.musicStart, musicFile: project.musicFile, overlays: project.overlays, videoLayers: project.videoLayers, timelineTrackOrder: project.timelineTrackOrder, timelineTrackNames: project.timelineTrackNames, recentTemplateID: project.recentTemplateID, name: project.name) }
    func pushUndo(_ state: EditorSnapshot? = nil) { history.append(state ?? snapshot()); if history.count > 50 { history.removeFirst() }; redoHistory.removeAll() }
    func undo() { cancelCompoundSelection(); let priorProject = project, priorUndo = history, priorRedo = redoHistory; guard let state = history.popLast() else { return }; let current = snapshot(); discardMainClipRotationDraft(); discardMainClipSpeedDraft(); redoHistory.append(current); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; project.timelineTrackNames = state.timelineTrackNames; project.recentTemplateID = state.recentTemplateID; audioTimelineTool = nil; audioSpeedDraft = nil; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; reconcileCompoundWorkspace(); guard persist() else { project = priorProject; history = priorUndo; redoHistory = priorRedo; reconcileCompoundWorkspace(); refreshPreview(); showEditorSnackbar(AppString.saveFailedRetry.rawValue, icon: "exclamationmark.triangle"); return }; refreshPreview(); showEditorSnackbar(EditorOperationFeedback.localizedHistoryMessage(before: state, after: current, undo: true), icon: "arrow.uturn.backward") }
    func redo() { cancelCompoundSelection(); let priorProject = project, priorUndo = history, priorRedo = redoHistory; guard let state = redoHistory.popLast() else { return }; let current = snapshot(); discardMainClipRotationDraft(); discardMainClipSpeedDraft(); history.append(current); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; project.timelineTrackNames = state.timelineTrackNames; project.recentTemplateID = state.recentTemplateID; audioTimelineTool = nil; audioSpeedDraft = nil; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; reconcileCompoundWorkspace(); guard persist() else { project = priorProject; history = priorUndo; redoHistory = priorRedo; reconcileCompoundWorkspace(); refreshPreview(); showEditorSnackbar(AppString.saveFailedRetry.rawValue, icon: "exclamationmark.triangle"); return }; refreshPreview(); showEditorSnackbar(EditorOperationFeedback.localizedHistoryMessage(before: current, after: state, undo: false), icon: "arrow.uturn.forward") }

    func splitSelected() {
        if let group = selectedCompoundGroup { splitCompound(group); return }
        guard let clip = selectedClip else { return }
        guard let local = localTime(global: playhead, clipID: clip.id), canCut(clip, margin: 0.12),
              let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        // 실제 배속 제한을 적용한 원본 시간으로 계산하며, 두 조각의 ID/효과/전환 정책은 기존 규약을 유지합니다.
        pushUndo(); var left = clip; left.end = local; left.transitionOut = nil; left.transitionTarget = nil; left.transitionDuration = nil; left.transitionBefore = nil; left.transitionAfter = nil; var right = clip; right.id = UUID(); right.start = local; right.fadeIn = nil
        left.originalAudioSettings?.fadeOutDuration = nil
        right.originalAudioSettings?.fadeInDuration = nil
        if clip.visualEffect != nil {
            let boundary = left.duration
            if let range = clip.effectRange(in: 0..<boundary) { left.effectStart = range.lowerBound; left.effectEnd = range.upperBound }
            else { left.visualEffect = nil; left.effectStart = nil; left.effectEnd = nil }
            if let range = clip.effectRange(in: boundary..<clip.duration) { right.effectStart = range.lowerBound; right.effectEnd = range.upperBound }
            else { right.visualEffect = nil; right.effectStart = nil; right.effectEnd = nil }
        }
        if let effects = clip.additionalEffects {
            let boundary = left.duration
            left.additionalEffects = effects.compactMap { $0.slice(0..<boundary) }
            right.additionalEffects = effects.compactMap { $0.slice(boundary..<clip.duration) }
        }
        project.clips.replaceSubrange(index...index, with: [left, right])
        selectedClipID = right.id
        persist()
        // 단순 분할은 재생 구간을 바꾸지 않으므로 준비된 미리보기를 계속 씁니다.
        let incomingTransition = index > 0 && project.clips[index - 1].transitionOut != nil && project.clips[index - 1].transitionTarget == left.id
        if previewLoading || player.currentItem == nil || clip.subjectMosaic != nil || clip.subjectReframe != nil || clip.stabilization != nil || clip.compoundAppearance?.isEmpty == false || clip.mainMotion?.isEmpty == false || clip.originalAudioSettings != nil || clip.fadeIn == true || clip.visualEffect != nil || clip.additionalEffects?.isEmpty == false || clip.transitionOut != nil || incomingTransition { refreshPreview() }
    }

    func clipStart(_ clip: EditClip) -> Double {
        editorProject.mainClipIndex.start(of: clip.id) ?? editorProject.mainClipIndex.duration
    }

    func localTime(global: Double, clipID: UUID) -> Double? {
        guard let clip = project.clips.first(where: { $0.id == clipID }) else { return nil }
        let elapsed = global - clipStart(clip)
        guard elapsed >= 0, elapsed <= clip.duration else { return nil }
        return clip.start + elapsed * min(10, max(0.25, clip.speed))
    }

    func canCut(_ clip: EditClip, margin: Double) -> Bool {
        guard let time = localTime(global: playhead, clipID: clip.id) else { return false }
        return time > clip.start + margin && time < clip.end - margin
    }

    func openMainMediaPicker(before rightID: UUID? = nil) {
        guard prepareMainMediaInsertion(before: rightID) else { return }
        presentAddMediaSource()
    }

    @discardableResult
    func prepareMainMediaInsertion(before rightID: UUID?) -> Bool {
        guard !compoundSelecting, !importing, !audioBusy, motionDraft == nil, advancedVisualDraft == nil, !textMode else { return false }
        finishMotionEditor(save: true)
        pausePlayback()
        addingVideoLayer = false
        pendingVideoLayout = .free; videoLayoutInsertionTime = nil
        if let group = compoundInternalGroup, rightID == nil,
           let last = project.clips.lastIndex(where: { $0.compoundGroupID == group }), last + 1 < project.clips.count {
            mainInsertionBeforeID = project.clips[last + 1].id
        } else {
            mainInsertionBeforeID = rightID
        }
        return true
    }

    func openMainMediaPickerAtPlayhead() {
        openMainMediaPicker(before: mainMediaInsertionBeforeIDAtPlayhead())
    }

    func mainMediaInsertionBeforeIDAtPlayhead() -> UUID? {
        var index = project.mainMediaInsertionIndex(at: playhead)
        if compoundInternalGroup == nil, index > 0, index < project.clips.count,
           let group = project.clips[index - 1].compoundGroupID, project.clips[index].compoundGroupID == group {
            while index > 0 && project.clips[index - 1].compoundGroupID == group { index -= 1 }
        }
        return index < project.clips.count ? project.clips[index].id : nil
    }

    func openVideoLayerPicker(_ preset: VideoLayoutPreset = .free) {
        guard !importing,!audioBusy,project.duration-playhead > 0.02 else { return }
        pausePlayback()
        addingVideoLayer = true; pendingVideoLayout = preset; pendingVideoLayoutRatio = 0.5
        videoLayoutInsertionTime = min(playhead,max(0,project.duration-0.021))
        mainInsertionBeforeID = nil
        presentAddMediaSource()
    }

    func presentAddMediaSource() {
        if EditorPlatformUI.usesFileMediaPicker { showMacAddSource = true }
        else { showAddPicker = true }
    }

    func resetMacMediaInsertion() {
        addingVideoLayer = false; pendingVideoLayout = .free
        videoLayoutInsertionTime = nil; mainInsertionBeforeID = nil
    }

    func appendFileMedia(_ urls: [URL]) async {
        let revision = editorProject
        let projectID = revision.project.id
        defer { importing = false; resetMacMediaInsertion() }
        var imported: [EditClip] = []
        var accepted = false
        defer {
            if !accepted {
                for clip in imported { try? FileManager.default.removeItem(at: library.mediaURL(for: clip, projectID: projectID)) }
            }
        }
        do {
            if addingVideoLayer, let count = pendingVideoLayout.requiredMediaCount, urls.count != count {
                importError = AppString.checkTheMediaCountRequiredForTheLayout.rawValue
                return
            }
            imported = try await library.importClips(from: urls, projectID: projectID)
            try Task.checkCancellation()
            guard editorProject == revision else {
                importError = AppString.theInsertionPositionChangedPleaseSelectItAgain.localized
                return
            }
            if addingVideoLayer {
                guard insertVideoLayers(imported) else { return }
            } else {
                var updated = project
                guard let time = updated.insertMainMedia(imported, before: mainInsertionBeforeID, internalGroup: compoundInternalGroup) else {
                    importError = AppString.theInsertionPositionChangedPleaseSelectItAgain.rawValue
                    return
                }
                pushUndo(); project = updated
                timelineViewportOffset = 0; selectedClipID = imported.first?.id
                selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                mainClipTool = .actions; mainClipSpeedDraft = nil
                activeTool = .trim; playhead = time
            }
            accepted = true; persist(); refreshPreview()
        } catch is CancellationError { }
        catch { importError = error.localizedDescription }
    }

    private func insertVideoLayers(_ clips: [EditClip]) -> Bool {
        let start = videoLayoutInsertionTime ?? min(playhead,max(0,project.duration-0.1))
        guard let layers = pendingVideoLayout.layers(from:clips,start:start,projectDuration:project.duration,splitRatio:pendingVideoLayoutRatio),
              let first = layers.first else {
            importError = AppString.checkTheMediaCountAndInsertionTimeRequiredForTheLayout.rawValue
            return false
        }
        pushUndo()
        project.videoLayers = (project.videoLayers ?? []) + layers
        activeTool = .videoLayer; inspectorOpen = true
        pipSelection = first.id; selectedTrack = .pip(first.id); overlaySelection = nil
        contextualMoreTrack = nil
        return true
    }

    func appendAssets(_ assets: [PHAsset]) async {
        defer { importing = false; addingVideoLayer = false; pendingVideoLayout = .free; videoLayoutInsertionTime = nil; mainInsertionBeforeID = nil }
        do {
            let clips = try await library.importClips(fromAssets: assets, projectID: project.id)
            guard !clips.isEmpty else { return }
            if addingVideoLayer {
                guard insertVideoLayers(clips) else { return }
            } else {
                var updated = project
                guard let insertionTime = updated.insertMainMedia(clips, before: mainInsertionBeforeID, internalGroup: compoundInternalGroup) else {
                    importError = AppString.theInsertionPositionChangedPleaseSelectItAgain.rawValue; return
                }
                pushUndo(); project = updated
                timelineViewportOffset = 0
                selectedClipID = clips.first?.id
                selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                mainClipTool = .actions; mainClipSpeedDraft = nil
                activeTool = .trim; playhead = insertionTime
            }
            persist(); refreshPreview()
        } catch { importError = error.localizedDescription }
    }

    func appendMedia(_ items: [PhotosPickerItem]) async {
        defer { importing = false; addItems = []; addingVideoLayer = false; pendingVideoLayout = .free; videoLayoutInsertionTime = nil; mainInsertionBeforeID = nil }
        do {
            let clips = try await library.importClips(from: items, projectID: project.id)
            guard !clips.isEmpty else { return }
            if addingVideoLayer {
                guard insertVideoLayers(clips) else { return }
                persist()
                refreshPreview()
                return
            }
            var updated = project
            guard let insertionTime = updated.insertMainMedia(clips, before: mainInsertionBeforeID, internalGroup: compoundInternalGroup) else {
                importError = AppString.theInsertionPositionChangedPleaseSelectItAgain.rawValue; return
            }
            pushUndo(); project = updated
            timelineViewportOffset = 0
            selectedClipID = clips.first?.id
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            mainClipTool = .actions; mainClipSpeedDraft = nil
            activeTool = .trim
            playhead = insertionTime
            persist()
            refreshPreview()
        } catch {
            importError = error.localizedDescription
        }
    }

    func duplicateClip(_ clip: EditClip) {
        var updated = project
        guard let copy = updated.duplicateMainClip(id: clip.id) else { return }
        pausePlayback()
        pushUndo()
        mainClipRotationDraft = nil
        if mainClipTool == .rotation { mainClipTool = .actions }
        discardMainClipSpeedDraft()
        project = updated
        selectedClipID = copy.id
        selectedTrack = nil; pipSelection = nil; overlaySelection = nil
        timelineViewportOffset = 0
        playhead = clipStart(copy)
        persist()
        refreshPreview()
    }

    func removeClip(_ clip: EditClip) {
        guard !importing, project.clips.count > 1,
              let current = project.clips.first(where: { $0.id == clip.id }) else { return }
        if let group = compoundInternalGroup, project.compoundMembers(for: group).count <= 2 { return }
        if !isTutorialPractice, current.compoundGroupID == nil,
           let identifier = library.photoSourceIdentifier(for: current, projectID: project.id) {
            let others = project.clips.filter { $0.id != current.id } + (project.videoLayers ?? []).map(\.clip)
            // A split or duplicated source still used by this project must remain protected.
            if !others.contains(where: { $0.fileName == current.fileName ||
                library.photoSourceIdentifier(for: $0, projectID: project.id) == identifier }) {
                pausePlayback()
                photoDeletionRequest = current
                return
            }
        }
        removeClipFromProjectOnly(current)
    }

    func deleteClipAndPhotoSource(_ clip: EditClip) {
        guard !importing, !isTutorialPractice, project.clips.count > 1,
              let current = project.clips.first(where: { $0.id == clip.id }), current == clip,
              current.compoundGroupID == nil,
              let identifier = library.photoSourceIdentifier(for: current, projectID: project.id) else { return }
        let others = project.clips.filter { $0.id != current.id } + (project.videoLayers ?? []).map(\.clip)
        guard !others.contains(where: { $0.fileName == current.fileName ||
            library.photoSourceIdentifier(for: $0, projectID: project.id) == identifier }) else { return }
        pausePlayback()
        let projectID = project.id
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do {
                try await library.deletePhotoSource(for: current, projectID: projectID)
                guard project.id == projectID, project.clips.contains(current) else { return }
                removeClipFromProjectOnly(current)
            } catch {
                // Permission denial, cancellation and PhotoKit errors preserve the project clip.
                showEditorSnackbar(AppString.photoSourceDeleteFailed.rawValue, icon: "exclamationmark.triangle")
            }
        }
    }

    func removeClipFromProjectOnly(_ clip: EditClip) {
        guard project.clips.count > 1 else { return }
        if let group = compoundInternalGroup, project.compoundMembers(for: group).count <= 2 { return }
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        var next = project
        let removedStart = clipStart(clip)
        next.shiftLayers(afterRemoving: removedStart..<(removedStart + clip.duration), audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts)
        next.clips.remove(at: index)
        guard commitEditorChange(next) else { return }
        let nextIndex = min(index, project.clips.count - 1)
        let nextClip = compoundInternalGroup.flatMap { group in project.compoundMembers(for: group).first } ?? project.clips[nextIndex]
        browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: clip.id))
        browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: nextClip.id))
        selectedClipID = nextClip.id
        selectedTrack = nil; pipSelection = nil; overlaySelection = nil
        timelineViewportOffset = 0
        playhead = clipStart(nextClip)
        checkpointEditorCursor(force: true)
        refreshPreview()
    }

    func moveSelectedClip(direction: Int) {
        guard !audioBusy, !importing, selectedTrack == nil,
              let id = selectedClipID, let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
        let destination = min(project.clips.count - 1, max(0, index + direction))
        guard destination != index else { return }
        pausePlayback()
        pushUndo(); let clip = project.clips.remove(at: index); project.clips.insert(clip, at: destination); persist(); refreshPreview()
    }
}
