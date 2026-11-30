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
    func resetClipDrag() { clipDragID = nil; clipDragOffset = .zero }
    func reorderClip(_ id: UUID, translation: CGFloat) {
        defer { resetClipDrag() }
        guard let source = project.clips.firstIndex(where: { $0.id == id }),
              let clip = project.clips.first(where: { $0.id == id }) else { return }
        let proposedCenter = clipStart(clip) + clip.duration / 2 + Double(translation / (60 * timelineZoom))
        var cursor = 0.0
        var target = 0
        for other in project.clips {
            if other.id != id && proposedCenter > cursor + other.duration / 2 { target += 1 }
            cursor += other.duration
        }
        guard target != source else { return }
        pushUndo()
        let item = project.clips.remove(at: source)
        project.clips.insert(item, at: target)
        persist()
        refreshPreview()
    }

    func persist() {
        if stickerMode {
            var original = project
            original.overlays = stickerModeOriginal
            library.save(original, history: EditorHistory(undo: stickerModeHistory, redo: stickerModeRedo))
        } else {
            library.save(project, history: EditorHistory(undo: history, redo: redoHistory))
        }
    }
}
