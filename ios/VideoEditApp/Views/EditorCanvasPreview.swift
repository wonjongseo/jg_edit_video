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
    func cancelCanvasPreviewTasks() {
        canvasTaskToken = UUID()
        canvasRefreshTask?.cancel(); canvasRefreshTask = nil
        canvasSettleTask?.cancel(); canvasSettleTask = nil
    }

    // 드래그 중에는 디코드된 프레임을 재사용하고, 입력이 멈췄을 때 플레이어 합성을 갱신합니다.
    func scheduleCanvasPreview(immediate: Bool = false) {
        guard let draft = canvasDraft else { return }
        canvasRevision = UUID()
        pausePlayback()
        if immediate || canvasPreviewRatio != draft.ratio {
            cancelCanvasPreviewTasks()
            refreshPreview()
            return
        }
        canvasSettleTask?.cancel()
        canvasSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, canvasDraft != nil else { return }
            canvasSettleTask = nil
            refreshPreview()
        }
        requestCanvasFastFrame()
    }

    func requestCanvasFastFrame() {
        guard canvasRefreshTask == nil, canvasDraft != nil else { return }
        let token = UUID(); canvasTaskToken = token
        canvasRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled, canvasTaskToken == token else { return }
            let revision = canvasRevision
            defer {
                if canvasTaskToken == token {
                    canvasRefreshTask = nil
                    if canvasRevision != revision { requestCanvasFastFrame() }
                }
            }
            guard let draft = canvasDraft, draft.ratio == canvasPreviewRatio, !previewLoading,
                  let item = player.currentItem, let composition = item.videoComposition,
                  composition.customVideoCompositorClass != nil else { return }
            let time = playhead, decodeTime = previewDecodeTime(playhead, item: item)
            let clips = draft.applying(to: project.clips).filter { draft.affects($0) }
            let overrides = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
            cancelPreviewStill(clear: false)
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                    videoComposition: composition, time: decodeTime, canvasOverrides: overrides)
                guard !Task.isCancelled, canvasTaskToken == token, canvasDraft != nil,
                      player.currentItem === item, !wantsPlayback, abs(playhead - time) < 0.025 else { return }
                previewStillImage = UIImage(cgImage: frame); previewStillTime = time; previewStillError = nil
            } catch {
                // 정지 프레임을 유지하고 입력 종료 후 정상 합성으로 복구합니다.
            }
        }
    }

    // MARK: - 필터 & 색상 보정 스튜디오
}
