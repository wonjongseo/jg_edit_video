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
    var playbackBar: some View {
        playbackControls()
    }

    // 이전/다음 프레임 및 재생/일시정지. 별도 처음으로 이동 버튼은 표시하지 않습니다.
    func playbackControls(precision: Bool = true, showKeyframe: Bool = true, extraDisabled: Bool = false, compact: Bool = false, showTimelineSettings: Bool = false) -> some View {
        let movingStart: Double? = {
            guard showTimelineSettings, let drag = trackDrag, drag.leading == nil,
                  let row = studioTracks.first(where: { $0.id == drag.id }) else { return nil }
            return displayRange(row).lowerBound
        }()
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(movingStart?.timeLabel ?? playhead.timeLabel).font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.primaryText)
                if !showTimelineSettings {
                    Text("/ " + project.duration.timeLabel).font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }.lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(movingStart == nil ? "현재 \(playhead.timeLabel), 전체 \(project.duration.timeLabel)" : "클립 시작 위치 \(movingStart?.timeLabel ?? playhead.timeLabel)")
            if precision {
                Button { seek(by: -1.0 / 30.0) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: 44, height: 44)
                }.disabled(extraDisabled || previewLoading || previewError != nil || player.currentItem == nil)
                    .accessibilityLabel("이전 프레임")
            }
            Button { togglePlayback() } label: {
                Image(systemName: wantsPlayback ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44).foregroundStyle(AppTheme.primaryText)
                    .contentShape(Rectangle())
            }.disabled(extraDisabled || previewLoading || previewError != nil || player.currentItem == nil)
                .accessibilityLabel(wantsPlayback ? "일시정지" : "재생").accessibilityIdentifier("editor.playPause")
            if precision {
                Button { seek(by: 1.0 / 30.0) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: 44, height: 44)
                }.disabled(extraDisabled || previewLoading || previewError != nil || player.currentItem == nil)
                    .accessibilityLabel("다음 프레임")
            }
            Group {
                if showKeyframe { contextualKeyframeControl }
            }.frame(maxWidth: .infinity, alignment: .trailing)
            if showTimelineSettings { timelineSettingsMenu }
        }.buttonStyle(.plain).font(.system(size: 14)).foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, 8).padding(.vertical, compact ? 0 : 2)
            .background(AppTheme.surface)
    }

    var hasContextualKeyframeControl: Bool {
        guard !showFullPreview, advancedVisualDraft == nil, !textMode else { return false }
        return contextualMotionDraft != nil || (!audioMode && motionDraft == nil && audioTimelineTool == nil &&
            selectedAudioCue != nil && selectedAudioCue?.locked != true)
    }

    @ViewBuilder
    var contextualKeyframeControl: some View {
        if !showFullPreview && advancedVisualDraft == nil && !textMode {
            if let contextual = contextualMotionDraft {
                contextualMotionButton(contextual)
            } else if !audioMode, motionDraft == nil, audioTimelineTool == nil,
                      let cue = selectedAudioCue, cue.locked != true {
                Button { toggleAudioTimelineTool(.keyframe) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "diamond").font(.system(size: 17, weight: .semibold))
                        Text("키프레임").font(.system(size: 9, weight: .semibold))
                    }.frame(width: 54, height: 44)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain)
                    .disabled(audioBusy || previewLoading || previewError != nil || audioRange(cue) == nil)
                    .accessibilityLabel("음량 키프레임 편집 열기")
            }
        }
    }
}
