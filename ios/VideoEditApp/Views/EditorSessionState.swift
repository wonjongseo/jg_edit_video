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

enum MainClipTool: String {
    case actions = "영상 편집"
    case speed = "속도"
    case rotation = "회전 · 반전"
    case more = "더보기"

    var parent: MainClipTool? {
        switch self {
        case .actions: return nil
        case .more, .speed, .rotation: return .actions
        }
    }
}

// 전역 편집 화면에 들어가기 직전의 메뉴와 선택 상태를 기억합니다.
struct EditorToolReturnRoute {
    let activeTool: String
    let mainTool: MainClipTool?
    let clipID: UUID?
    let track: TrackKind?
    let overlayID: UUID?
    let pipID: UUID?
    let inspectorOpen: Bool
}

struct OriginalAudioReconnectRequest: Equatable {
    let clipID: UUID
    let preferredCueID: UUID?
    let expected: AudioCue
    let related: [AudioCue]
    let sourceOffset: Double?
    let requiresConfirmation: Bool
    let message: String
    var isRestoring: Bool { related.isEmpty }
    var actionTitle: String { isRestoring ? "원본 소리 복원" : "재연결" }
}

enum TrackKind: Hashable {
    case overlay(UUID), pip(UUID), cue(UUID), music

    var storageID: String {
        switch self {
        case .overlay(let id): return "overlay:" + id.uuidString
        case .pip(let id): return "pip:" + id.uuidString
        case .cue(let id): return "cue:" + id.uuidString
        case .music: return "music"
        }
    }
}
struct StudioTrack: Identifiable {
    var id: TrackKind
    var title: String
    var icon: String
    var color: Color
    var start: Double
    var end: Double
    var editableEdges: Bool
    var laneID: TrackKind? = nil
    var rowID: TrackKind { laneID ?? id }
}

// 타임라인 행과 실제 편집 대상 클립을 구분합니다.
struct StudioLane: Identifiable {
    let id: TrackKind
    let clips: [StudioTrack]
    var title: String { clips.first?.title ?? "" }
    var icon: String { clips.first?.icon ?? "waveform" }
    var color: Color { clips.first?.color ?? AppTheme.audio }
}
enum TimelineAudioLaneHeight: Int, CaseIterable {
    case compact, standard, expanded

    var points: CGFloat {
        switch self {
        case .compact: return 50
        case .standard: return 68
        case .expanded: return 104
        }
    }

    var title: String {
        switch self {
        case .compact: return "작게"
        case .standard: return "기본"
        case .expanded: return "크게"
        }
    }

    var next: Self { Self(rawValue: (rawValue + 1) % Self.allCases.count) ?? .standard }
}

struct TimelineAudioMedia {
    let file: String
    let range: AudioEditorRange
    let cue: AudioCue?
}

// 세로 정렬 드래그는 시간 이동 드래그와 별개의 상태입니다.
struct TrackRowDrag {
    let id: TrackKind
    let order: [String]
    let rowPitches: [CGFloat]
    let startIndex: Int
    var targetIndex: Int
}

enum TimelinePanTrim {
    case main(EditClip, Bool)
    case track(StudioTrack, Bool)
}

// 트림 중 손가락의 실제 변위와 연속 스크롤로 얻은 추가 변위를 분리합니다.
struct TimelineTrimScrollSession {
    let id = UUID()
    let width: CGFloat
    let pps: CGFloat
    private(set) var fingerTranslation: CGFloat = 0
    private(set) var scrollTranslation: CGFloat = 0
    private(set) var pointerX: CGFloat?
    private(set) var blockedDirection: Double = 0

    init(width: CGFloat, pps: CGFloat) {
        self.width = width
        self.pps = pps
    }

    var effectiveTranslation: CGFloat { fingerTranslation + scrollTranslation }

    mutating func recordFinger(translation: CGFloat, x: CGFloat) {
        guard translation.isFinite, x.isFinite else { return }
        let pointerChanged = pointerX.map { abs($0 - x) > 0.001 } ?? true
        if abs(translation - fingerTranslation) > 0.001 || pointerChanged {
            blockedDirection = 0
        }
        fingerTranslation = translation
        pointerX = x
    }

    func nextStep(elapsed: Double) -> CGFloat? {
        guard let pointerX, width.isFinite, width > 0, pps.isFinite, pps > 0 else { return nil }
        let direction = TimelineWorkspaceMath.edgeDirection(x: pointerX, frame: CGRect(x: 0, y: 0, width: width, height: 1))
        guard direction != 0, direction * blockedDirection <= 0 else { return nil }
        let step = CGFloat(TimelineWorkspaceMath.edgeScrollSeconds(direction: direction, pps: pps, elapsed: elapsed)) * pps
        return abs(step) > 0.001 ? step : nil
    }

    // 원본/프로젝트/최소 길이/오디오 간격 한계에 의해 실제 반영된 변위만 누적합니다.
    // 제한에 걸린 방향은 다음 실제 손가락 이동 전까지 반복 갱신하지 않습니다.
    mutating func accept(step: CGFloat, actual: CGFloat) {
        guard step.isFinite, actual.isFinite, step != 0 else { return }
        let accepted = step > 0 ? max(0, min(step, actual)) : min(0, max(step, actual))
        scrollTranslation += accepted
        if abs(accepted - step) > 0.001 { blockedDirection = step > 0 ? 1 : -1 }
    }
}

enum TimelineTextDropTarget: Equatable {
    case existing(TrackKind)
    case new(before: TrackKind?)
}

// 실제 측정된 행의 중앙은 기존 행, 경계는 새 행 생성의 드롭 영역입니다.
enum TimelineTextDropLayout {
    static let boundaryBand: CGFloat = 8
    static let footerHeight: CGFloat = 44

    static func target(y: CGFloat, order: [TrackKind], frames: [TrackKind: CGRect],
                       allowed: Set<TrackKind>, spacing: CGFloat) -> TimelineTextDropTarget? {
        guard y.isFinite else { return nil }
        for id in order {
            guard let frame = frames[id] else { continue }
            if abs(y - frame.minY) <= boundaryBand {
                return .new(before: id)
            }
        }
        if let last = order.last, let frame = frames[last],
           y >= frame.maxY - boundaryBand, y <= frame.maxY + spacing + footerHeight {
            return .new(before: nil)
        }
        for id in order where allowed.contains(id) {
            guard let frame = frames[id] else { continue }
            if y >= frame.minY, y <= frame.maxY { return .existing(id) }
        }
        return nil
    }
}

// 화면에서 움직인 손가락과 세로 스크롤된 콘텐츠의 이동량은 다른 값입니다.
struct TimelineHoldMovement {
    let finger: CGPoint
    let scrollDelta: CGFloat
    var viewportPosition: CGPoint? = nil
    var content: CGPoint { CGPoint(x: finger.x, y: finger.y + scrollDelta) }
}

struct TimelineHeldClip {
    enum Target {
        case main(UUID)
        case track(StudioTrack)
    }
    let target: Target
    let anchor: CGPoint
    let viewportOffset: Double
    var vertical: Bool? = nil
    var textMove: TimelineTextTimeMove? = nil

    // 초기 손떨림을 무시하고 실제 이동 방향이 확인될 때만 축을 고정합니다.
    static func movementAxis(_ delta: CGPoint, allowsVertical: Bool) -> Bool? {
        guard delta.x.isFinite, delta.y.isFinite else { return nil }
        if allowsVertical && abs(delta.y) > 1.35 * abs(delta.x) && abs(delta.y) >= 10 { return true }
        if abs(delta.x) >= 6 && abs(delta.x) >= abs(delta.y) * 0.75 { return false }
        return nil
    }

    // 텍스트 행 이동은 세로 의도가 명확할 때 시작합니다. 초반에 세로로
    // 판정되더라도 손가락이 명확히 가로로 전환되면 시간 이동으로 교정합니다.
    static func textMovementAxis(_ delta: CGPoint, previous: Bool?) -> Bool? {
        guard delta.x.isFinite, delta.y.isFinite else { return previous }
        let x = abs(delta.x), y = abs(delta.y)
        if previous == false { return false }
        if x >= 6, x >= y * (previous == true ? 1.15 : 0.8) { return false }
        if y >= 10, y > 1.6 * x { return true }
        return previous
    }
}

// 홀드 시작 시 실제 텍스트 구간과 표시 좌표를 고정합니다. 오디오 상세
// 도구 상태나 SwiftUI 표시용 TrackDrag를 저장의 전제 조건으로 사용하지 않습니다.
struct TimelineTextTimeMove {
    let id: UUID
    let original: ClosedRange<Double>
    let duration: Double
    let pps: CGFloat
    let viewportWidth: CGFloat
    let initialCenter: Double
    var fingerX: CGFloat = 0

    var hasRoom: Bool { duration - (original.upperBound - original.lowerBound) > 0.000001 }

    func range(fingerX: CGFloat, center: Double) -> ClosedRange<Double> {
        guard pps.isFinite, pps > 0, duration.isFinite, duration > 0 else { return original }
        return TimelineMath.movedRange(start: original.lowerBound, end: original.upperBound,
            delta: Double(fingerX / pps) + center - initialCenter, within: 0...duration)
    }

    func previewDrag(center: Double) -> TrackDrag {
        let target = range(fingerX: fingerX, center: center)
        return TrackDrag(id: .overlay(id), start: original.lowerBound, end: original.upperBound,
                         leading: nil, delta: target.lowerBound - original.lowerBound)
    }

    func matches(_ item: CanvasOverlay, duration: Double) -> Bool {
        guard item.id == id, item.text != nil, item.locked != true,
              abs(duration - self.duration) < 0.000001 else { return false }
        let live = item.interval(duration: duration)
        return abs(live.lowerBound - original.lowerBound) < 0.000001 &&
            abs(live.upperBound - original.upperBound) < 0.000001
    }

    func applying(to item: CanvasOverlay, fingerX: CGFloat, center: Double, duration: Double) -> CanvasOverlay? {
        guard matches(item, duration: duration), hasRoom else { return nil }
        let target = range(fingerX: fingerX, center: center)
        guard abs(target.lowerBound - original.lowerBound) > 0.000001 else { return nil }
        return item.applyingTimelineRange(target, movingFrom: original.lowerBound)
    }
}

struct TrackDrag {
    var id: TrackKind
    var start: Double
    var end: Double
    var leading: Bool? = nil
    var delta: Double = 0

    // 오디오 이외의 막대와 오버레이 미리보기가 동일한 이동/트림 경계를 사용합니다.
    func displayRange(duration: Double) -> ClosedRange<Double> {
        if let leading {
            return TimelineMath.trimmed(start: start, end: end, delta: delta, leading: leading, duration: duration)
        }
        return TimelineMath.movedRange(start: start, end: end, delta: delta, within: 0...duration)
    }
}

// 메인 액터의 제스처/프레임 작업에서만 접근합니다.
// 큐 자체는 표시 상태가 아니므로 SwiftUI 전체 레이아웃을 매번 무효화하지 않습니다.
final class TimelineScrubFrameState {
    var queue = PreviewScrubQueue()
    var task: Task<Void, Never>?
    var generation = UUID()
    var usedDecoder = false
}


// 프로젝트 내용 revision 또는 원본 메타데이터가 바뀔 때만 다시 구성되는 읽기 전용 타임라인 색인.
// playhead / 스크럽 / 화면 스크롤은 이 캐시를 무효화하지 않습니다.
// MainActor에서만 기록합니다. Observable 상태를 프레임마다 갱신하지 않습니다.
final class EditorInteractionMetrics {
    var scrub = PerformanceLatencyHistogram()
    var seek = PerformanceLatencyHistogram()

    func reset() { scrub = PerformanceLatencyHistogram(); seek = PerformanceLatencyHistogram() }
    func summary(project: EditProject) -> String {
        let memory = ExportBenchmark.currentMemory().map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .memory) } ?? "측정 불가"
        return """
        편집 성능 · \(project.duration.timeLabel) · 메인 \(project.clips.count)개 · PIP \((project.videoLayers ?? []).count)개 · 오버레이 \(project.canvasOverlays.count)개 · 오디오 \((project.cues ?? []).count)개
        스크럽 프레임 렌더: \(scrub.summary)
        정밀 seek 완료: \(seek.summary)
        현재 메모리: \(memory) · 발열 상태: \(ProcessInfo.processInfo.thermalState.rawValue)
        지연은 완료된 요청의 관측 시간이며 화면 표시 FPS 또는 입력-디스플레이 지연이 아닙니다.
        """
    }
}

final class TimelineReadCache {
    var state: EditorProjectState?
    var audioStarts: [String: Double] = [:]
    var audioEnds: [String: Double] = [:]
    var audioDurations: [String: Double] = [:]
    var tracks: [StudioTrack] = []
    var rowByID: [TrackKind: StudioTrack] = [:]
    var lanes: [StudioLane] = []
    var cues: [AudioCue] = []
    var cueByID: [UUID: AudioCue] = [:]
    var mainSegments: [TimelineMainSegment] = []
    var mainIndices: [UUID: Int] = [:]
    var mainIndex = FrameIntervalIndex<TimelineMainSegment>([]) { ($0.start, $0.start+$0.clip.duration) }
    var laneIndexes: [TrackKind: FrameIntervalIndex<StudioTrack>] = [:]
    var duration: Double = 0
}
