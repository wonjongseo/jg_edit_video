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

enum MainClipDeletionPreference {
    static let key = "editor.deletePhotoOriginalByDefault"
}

private struct MainClipDeletionSheet: View {
    let originalAvailable: Bool
    @State var deleteOriginal: Bool
    @State private var remember = false
    let cancel: () -> Void
    let confirm: (Bool, Bool) -> Void

    init(originalAvailable: Bool, deleteOriginal: Bool, cancel: @escaping () -> Void,
         confirm: @escaping (Bool, Bool) -> Void) {
        self.originalAvailable = originalAvailable
        _deleteOriginal = State(initialValue: deleteOriginal)
        self.cancel = cancel
        self.confirm = confirm
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(AppString.deletePhotoOriginalAlso.localized, isOn: $deleteOriginal)
                        .disabled(!originalAvailable)
                    Toggle(AppString.useDeletionChoiceAsDefault.localized, isOn: $remember)
                        .disabled(!originalAvailable)
                } footer: {
                    Text((originalAvailable ? AppString.deletePhotoOriginalWarning : AppString.deletePhotoOriginalUnavailable).localized)
                }
                Section {
                    Button(AppString.delete.localized, role: .destructive) {
                        confirm(originalAvailable && deleteOriginal, originalAvailable && remember)
                    }.frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(AppString.deleteClip.localized)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppString.cancel.localized, action: cancel)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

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

    func snapshot() -> EditorSnapshot { EditorSnapshot(clips: project.clips, canvas: project.canvas, titleOverlay: project.titleOverlay, sparkleOverlay: project.sparkleOverlay, cues: project.cues, musicStart: project.musicStart, musicFile: project.musicFile, overlays: project.overlays, videoLayers: project.videoLayers, timelineTrackOrder: project.timelineTrackOrder, timelineTrackNames: project.timelineTrackNames, recentTemplateID: project.recentTemplateID, defaultTextPosition: project.defaultTextPosition, name: project.name) }
    func pushUndo(_ state: EditorSnapshot? = nil) { history.append(state ?? snapshot()); if history.count > 50 { history.removeFirst() }; redoHistory.removeAll() }
    func undo() { cancelCompoundSelection(); let priorProject = project, priorUndo = history, priorRedo = redoHistory; guard let state = history.popLast() else { return }; let current = snapshot(); discardMainClipRotationDraft(); discardMainClipSpeedDraft(); redoHistory.append(current); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; project.timelineTrackNames = state.timelineTrackNames; project.recentTemplateID = state.recentTemplateID; project.defaultTextPosition = state.defaultTextPosition; audioTimelineTool = nil; audioSpeedDraft = nil; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; reconcileCompoundWorkspace(); guard persist() else { project = priorProject; history = priorUndo; redoHistory = priorRedo; reconcileCompoundWorkspace(); refreshPreview(); showEditorSnackbar(AppString.saveFailedRetry.rawValue, icon: "exclamationmark.triangle"); return }; refreshPreview(); showEditorSnackbar(EditorOperationFeedback.localizedHistoryMessage(before: state, after: current, undo: true), icon: "arrow.uturn.backward") }
    func redo() { cancelCompoundSelection(); let priorProject = project, priorUndo = history, priorRedo = redoHistory; guard let state = redoHistory.popLast() else { return }; let current = snapshot(); discardMainClipRotationDraft(); discardMainClipSpeedDraft(); history.append(current); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; project.timelineTrackNames = state.timelineTrackNames; project.recentTemplateID = state.recentTemplateID; project.defaultTextPosition = state.defaultTextPosition; audioTimelineTool = nil; audioSpeedDraft = nil; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; reconcileCompoundWorkspace(); guard persist() else { project = priorProject; history = priorUndo; redoHistory = priorRedo; reconcileCompoundWorkspace(); refreshPreview(); showEditorSnackbar(AppString.saveFailedRetry.rawValue, icon: "exclamationmark.triangle"); return }; refreshPreview(); showEditorSnackbar(EditorOperationFeedback.localizedHistoryMessage(before: current, after: state, undo: false), icon: "arrow.uturn.forward") }

    func splitSelected() {
        if let group = selectedCompoundGroup { splitCompound(group); return }
        guard let clip = selectedClip else { return }
        guard let local = localTime(global: playhead, clipID: clip.id), canCut(clip, margin: 0.12),
              let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        // 실제 배속 제한을 적용한 원본 시간으로 계산하며, 두 조각의 ID/효과/전환 정책은 기존 규약을 유지합니다.
        var left = clip; left.end = local; left.transitionOut = nil; left.transitionTarget = nil; left.transitionDuration = nil; left.transitionBefore = nil; left.transitionAfter = nil; var right = clip; right.id = UUID(); right.start = local; right.fadeIn = nil
        left.splitFragment = true; right.splitFragment = true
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
        var next = project
        next.clips.replaceSubrange(index...index, with: [left, right])
        guard commitEditorChange(next) else { return }
        selectedClipID = right.id
        // A split changes logical clip IDs even when continuous source ranges can be coalesced.
        // Rebuild the graph rather than retaining the pre-split preview mapping.
        trimPausedBoundary = nil
        cancelMotionWarmup()
        cancelPreviewStill(clear: true)
        refreshPreview()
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
        guard project.clips.count > 1, project.clips.contains(where: { $0.id == clip.id }) else { return }
        if let group = compoundInternalGroup, project.compoundMembers(for: group).count <= 2 { return }
        guard pendingMainClipDeletion == nil, confirmedMainClipDeletion == nil, !overlayDraftMode else { return }
        if isTutorialPractice || clip.suppressOriginalDeletionForFragment ||
            project.clips.contains(where: { $0.id != clip.id && ($0.fileName == clip.fileName ||
                (clip.photoLibrarySource != nil && $0.photoLibrarySource == clip.photoLibrarySource)) }) {
            _ = removeMainClipFromProject(clip); return
        }
        pausePlayback()
        pendingMainClipDeletion = clip
    }

    func mainClipDeletionSheet(_ clip: EditClip) -> some View {
        let available = canDeletePhotoOriginal(for: clip)
        return MainClipDeletionSheet(originalAvailable: available,
            deleteOriginal: available && deletePhotoOriginalByDefault,
            cancel: { pendingMainClipDeletion = nil },
            confirm: { original, remember in
                if remember { deletePhotoOriginalByDefault = original }
                confirmedMainClipDeletion = (clip, original)
                pendingMainClipDeletion = nil
            })
    }

    func canDeletePhotoOriginal(for clip: EditClip) -> Bool {
        guard !isTutorialPractice, !library.indexLoadFailed, !clip.isStillImage, !clip.suppressOriginalDeletionForFragment,
              clip.multicam == nil, let source = clip.photoLibrarySource,
              source.deviceIdentifier == UIDevice.current.identifierForVendor?.uuidString else { return false }
        // Imported copies and split clips can share a source. Never delete while another
        // locally known project or PIP still references that source.
        let allProjects = library.projects.filter { $0.id != project.id } + [project]
        for value in allProjects {
            let references = value.clips.filter { value.id != project.id || $0.id != clip.id } +
                (value.videoLayers ?? []).map(\.clip)
            if references.contains(where: { other in
                other.photoLibrarySource == source ||
                    (value.id == project.id && other.fileName == clip.fileName)
            }) { return false }
        }
        return true
    }

    func finishMainClipDeletion() {
        guard let request = confirmedMainClipDeletion else { return }
        confirmedMainClipDeletion = nil
        guard let clip = project.clips.first(where: { $0.id == request.clip.id }), clip == request.clip else { return }
        let shouldDelete = request.original && canDeletePhotoOriginal(for: clip)
        // Commit the undoable project edit first. Do not touch Photos if saving failed.
        guard removeMainClipFromProject(clip) else { return }
        guard request.original else { return }
        guard shouldDelete, let source = clip.photoLibrarySource else {
            showEditorSnackbar(AppString.deletePhotoOriginalNotDeleted.rawValue, icon: "exclamationmark.triangle")
            return
        }
        Task { @MainActor in
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            let granted = status == .notDetermined ? await PHPhotoLibrary.requestAuthorization(for: .readWrite) : status
            guard (granted == .authorized || granted == .limited), canDeletePhotoOriginal(for: clip),
                  !project.clips.contains(where: { $0.id == clip.id }),
                  let asset = PHAsset.fetchAssets(withLocalIdentifiers: [source.localIdentifier], options: nil).firstObject,
                  asset.mediaType == .video else {
                showEditorSnackbar(AppString.deletePhotoOriginalNotDeleted.rawValue, icon: "exclamationmark.triangle")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets([asset] as NSArray)
                }
            } catch {
                showEditorSnackbar(AppString.deletePhotoOriginalNotDeleted.rawValue, icon: "exclamationmark.triangle")
            }
        }
    }

    @discardableResult
    private func removeMainClipFromProject(_ clip: EditClip) -> Bool {
        guard project.clips.count > 1 else { return false }
        if let group = compoundInternalGroup, project.compoundMembers(for: group).count <= 2 { return false }
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return false }
        pausePlayback()
        let removedStart = clipStart(clip)
        var next = project
        next.shiftLayers(afterRemoving: removedStart..<(removedStart + clip.duration), audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts)
        next.clips.remove(at: index)
        // A transition belongs to a specific adjacent pair; never carry it across a removed clip.
        for i in next.clips.indices where next.clips[i].transitionTarget != nil {
            if i + 1 >= next.clips.count || next.clips[i].transitionTarget != next.clips[i + 1].id {
                next.clips[i].transitionOut = nil; next.clips[i].transitionTarget = nil
                next.clips[i].transitionDuration = nil; next.clips[i].transitionBefore = nil; next.clips[i].transitionAfter = nil
            }
        }
        next.followDrawingFrames(from: project.clips, oldOverlays: project.overlays)
        let nextIndex = min(index, next.clips.count - 1)
        let nextClip = compoundInternalGroup.flatMap { group in next.compoundMembers(for: group).first } ?? next.clips[nextIndex]
        guard commitEditorChange(next) else { return false }
        browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: clip.id))
        browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: nextClip.id))
        selectedClipID = nextClip.id
        selectedTrack = nil; pipSelection = nil; overlaySelection = nil
        timelineViewportOffset = 0
        playhead = next.clips.prefix { $0.id != nextClip.id }.reduce(0) { $0 + $1.duration }
        // Invalidate the paused frame and in-flight seek tied to the removed composition.
        trimPausedBoundary = nil
        cancelMotionWarmup()
        cancelPreviewStill(clear: true)
        refreshPreview()
        return true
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
