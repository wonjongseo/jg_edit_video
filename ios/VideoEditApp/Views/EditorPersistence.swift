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
    // 재생 위치는 프로젝트 내용/Undo와 별도이며, 재생 중 매 프레임 저장하지 않습니다.
    func checkpointEditorCursor(force: Bool = false) {
        guard compoundInternalGroup == nil, editorCursorRestored, trimDragClipID == nil, trackDrag == nil,
              force || Date().timeIntervalSince(lastCursorCheckpoint) >= 1 else { return }
        // 임시 효과 샘플 위치는 일반 편집 위치로 덮어쓰지 않습니다.
        let current = panZoomReturnPosition?.time ?? effectReturnPosition?.time ?? colorReturnPosition?.time ?? transitionReturnPosition?.time ?? advancedVisualReturn?.time ?? playhead
        library.saveEditorCursor(current, for: project)
        lastCursorCheckpoint = .now
    }
    // 실제 확대/축소 조작만 저장하고 화면 크기에 따른 임시 보정은 저장하지 않습니다.
    func checkpointTimelineZoom() {
        guard compoundInternalGroup == nil else { return }
        guard timelineZoomDirty else { return }
        library.saveEditorTimelineZoom(EditorTimelineZoomPreference(zoom: Double(timelineZoom), fitActive: timelineFitActive), for: project)
        timelineZoomDirty = false
    }

    func resetClipDrag() { clipDragID = nil; mainReorderPlan = nil }
    func reorderClip(_ id: UUID, delta: Double) {
        defer { resetClipDrag() }
        ensureTimelineReadCache()
        guard let source = timelineReadCache.mainIndices[id],
              let plan = TimelineMainReorderPlan.make(segments: timelineReadCache.mainSegments, source: source, delta: delta, internalGroup: compoundInternalGroup) else { return }
        let target = plan.target
        guard target != plan.source else { return }
        // 연결 음성은 메인 클립에 저장되어 순서에서 자동으로 재배치됩니다.
        // 독립 음원·PIP·텍스트의 시간은 변경하지 않습니다.
        let affected = min(plan.source,target)...max(plan.sourceEnd,target + plan.movingRange.count - 1)
        guard !affected.contains(where: { project.clips[$0].originalAudioDetached != true && project.clips[$0].originalAudioSettings?.locked == true }) else {
            showEditorSnackbar(AppString.cannotMoveBecauseLinkedAudioIsLocked.rawValue, icon: "lock")
            return
        }
        pushUndo()
        var next = project
        let items = Array(next.clips[plan.movingRange])
        next.clips.removeSubrange(plan.movingRange)
        next.clips.insert(contentsOf: items, at: target)
        project = next
        let saved = persist()
        advanceTutorialGesture(.reorder, changed: saved)
        refreshPreview()
    }

    @discardableResult
    func persist() -> Bool {
        if project.clips.contains(where: { $0.compoundGroupID != nil }) {
            var normalized = project
            normalized.normalizeCompoundGroups()
            if normalized.clips != project.clips { project = normalized }
        }
        if stickerMode || overlayMotionFromSticker == true {
            var original = project
            original.overlays = stickerModeOriginal
            return library.save(original, history: EditorHistory(undo: stickerModeHistory, redo: stickerModeRedo))
        } else if textMode || overlayMotionFromSticker == false {
            var original = project
            original.overlays = textModeOriginal
            return library.save(original, history: EditorHistory(undo: textModeHistory, redo: textModeRedo))
        } else {
            let saved = library.save(project, history: EditorHistory(undo: history, redo: redoHistory))
            advanceTutorialAfterSave(saved)
            return saved
        }
    }
}
