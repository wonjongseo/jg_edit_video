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
    // 재생 버튼의 탭은 유지하고 세로 드래그만 타임라인 높이에 반영합니다.
    func isAudioLane(_ id: TrackKind) -> Bool {
        switch id {
        case .cue, .music: return true
        default: return false
        }
    }

    func laneHeight(_ lane: StudioLane) -> CGFloat {
        isAudioLane(lane.id) ? (audioLaneHeights[lane.id] ?? timelineDensity).points : trackLaneHeight
    }

    func setAudioLaneHeight(_ value: TimelineAudioLaneHeight, lane: StudioLane) {
        guard isAudioLane(lane.id), trackRowDrag == nil, trackDrag == nil, scrubStart == nil else { return }
        audioLaneHeights[lane.id] = value
        UISelectionFeedbackGenerator().selectionChanged()
        if let selectedAudioCue, lane.id == .cue(selectedAudioCue.laneID) {
            // 변경한 행이 스크롤 영역 아래로 밀리면 다시 보이도록 합니다.
            audioRevealTrackID = selectedAudioCue.id
        }
    }

    func timelineHeight(availableHeight: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let minimum = min(availableHeight * 0.22, 158 + CGFloat(min(studioLanes.count, 1)) * 38)
        let maximum = max(minimum, availableHeight * (timelineFocused ? 0.72 : 0.60))
        let selectedAudio = activeTool == "오디오" && (selectedAudioCue != nil || selectedTrack == .music)
        // 처음 오디오 트랙을 추가했을 때 기본 타임라인에서 영상과 음원을 함께 볼 공간을 확보합니다.
        // 사용자가 직접 조정한 타임라인 높이는 그대로 존중합니다.
        let selectedLaneHeight = studioLanes.first(where: { lane in lane.clips.contains(where: { $0.id == selectedTrack }) })
            .map { laneHeight($0) } ?? TimelineAudioLaneHeight.standard.points
        let preferredAudioHeight = min(300, max(220, 158 + selectedLaneHeight))
        let hasOriginalLane = studioLanes.contains { $0.id == .cue(project.id) }
        let defaultHeight = (selectedAudio || hasOriginalLane) ? min(maximum, max(minimum, min(preferredAudioHeight, availableHeight * 0.40))) : minimum
        return min(maximum, max(minimum, (timelineFocused ? maximum : (userTimelineHeight ?? defaultHeight)) - translation))
    }

    func timelineResizeGesture(availableHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($timelineResizeTranslation) { value, state, transaction in
                transaction.animation = nil
                if abs(value.translation.height) > abs(value.translation.width) { state = value.translation.height }
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                let height = timelineHeight(availableHeight: availableHeight, translation: value.translation.height)
                timelineFocused = false
                userTimelineHeight = height
            }
    }
}


enum TimelineLaneGroup: String, CaseIterable, Hashable {
    case video = "영상", text = "텍스트 및 자막", sticker = "스티커", audio = "오디오"
}

extension EditorView {
    var mainTimelineLaneHeight: CGFloat {
        switch timelineDensity {
        case .compact: return 42
        case .standard: return 56
        case .expanded: return 82
        }
    }

    func timelineGroup(_ lane: StudioLane) -> TimelineLaneGroup {
        switch lane.id {
        case .pip: return .video
        case .cue, .music: return .audio
        case .overlay: return lane.icon == "star.fill" ? .sticker : .text
        }
    }

    var visibleStudioLanes: [StudioLane] {
        studioLanes.filter { !timelineCollapsedGroups.contains(timelineGroup($0)) }
    }

    func toggleTimelineFocus() {
        if timelineFocused {
            timelineFocused = false
            userTimelineHeight = timelineHeightBeforeFocus
        } else {
            timelineHeightBeforeFocus = userTimelineHeight
            timelineFocused = true
        }
    }

    func setTimelineDensity(_ value: TimelineAudioLaneHeight) {
        timelineDensity = value
        audioLaneHeights.removeAll()
    }

    // 이동 중에는 재생 위치를 변경하지 않고 시간축만 스크롤합니다.
    func updateTimelineMoveEdge(location: CGPoint, translation: CGFloat, pps: CGFloat) {
        guard pps > 0 else { return }
        timelineMoveTranslation = Double(translation / pps)
        let frame = timelineViewportFrame
        guard frame.width > 0 else { timelineEdgeDirection = 0; return }
        let threshold = min(44, frame.width / 4)
        if location.x < frame.minX + threshold {
            timelineEdgeDirection = -Double(min(1, max(0, (frame.minX + threshold - location.x) / threshold)))
        } else if location.x > frame.maxX - threshold {
            timelineEdgeDirection = Double(min(1, max(0, (location.x - frame.maxX + threshold) / threshold)))
        } else { timelineEdgeDirection = 0 }
    }

    func resetTimelineMoveEdge() {
        timelineEdgeDirection = 0
        timelineEdgeOffset = 0
        timelineMoveTranslation = 0
    }
}
