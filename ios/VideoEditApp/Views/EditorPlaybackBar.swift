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
        let contextual = !showFullPreview && advancedVisualDraft == nil ? contextualMotionDraft : nil
        let audioKeyframeEntry = !showFullPreview && !audioMode && motionDraft == nil && audioTimelineTool == nil && selectedAudioCue?.locked != true ? selectedAudioCue : nil
        let compact = contextual != nil || audioKeyframeEntry != nil
        let controlWidth: CGFloat = compact ? 36 : 44
        return HStack(spacing: compact ? 3 : 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "%02d:%02d.%02d", Int(playhead) / 60, Int(playhead) % 60, Int(playhead * 30) % 30))
                    .font(.system(size: compact ? 12 : 14, weight: .semibold, design: .monospaced)).foregroundStyle(AppTheme.primaryText)
                Text(" / " + project.duration.timeLabel).font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
            }.accessibilityLabel("현재 \(playhead.timeLabel), 전체 \(project.duration.timeLabel)")
            Spacer(minLength: 2)
            Button { seek(by: -1.0 / 30.0) } label: { Image(systemName: "backward.frame.fill").frame(width: controlWidth, height: 44).contentShape(Rectangle()) }.accessibilityLabel("이전 프레임")
            Button { togglePlayback() } label: {
                Image(systemName: wantsPlayback ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .semibold))
                    .frame(width: compact ? 44 : 48, height: 44).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }.disabled(previewLoading || previewError != nil || player.currentItem == nil).accessibilityLabel(wantsPlayback ? "일시정지" : "재생").accessibilityIdentifier("editor.playPause")
            Button { pausePlayback(); seek(to: 0) } label: { Image(systemName: "stop.fill").frame(width: controlWidth, height: 44).contentShape(Rectangle()) }.accessibilityLabel("정지 및 처음으로")
            Button { seek(by: 1.0 / 30.0) } label: { Image(systemName: "forward.frame.fill").frame(width: controlWidth, height: 44).contentShape(Rectangle()) }.accessibilityLabel("다음 프레임")
            Spacer(minLength: 2)
            if let contextual { contextualMotionButton(contextual) }
            else if let cue = audioKeyframeEntry {
                Button { toggleAudioTimelineTool(.keyframe) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "diamond").font(.system(size: 20, weight: .semibold))
                        Text("키프레임").font(.system(size: 9, weight: .semibold))
                    }.frame(width: 54, height: 44)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain)
                    .disabled(audioBusy || previewLoading || previewError != nil || audioRange(cue) == nil)
                    .accessibilityLabel("음량 키프레임 편집 열기")
            }
        }.font(.system(size: 14)).foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, compact ? 8 : 12).padding(.vertical, 5)
            .background(AppTheme.surface)
    }
}
