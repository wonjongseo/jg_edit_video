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
import Observation

// 전체 도구의 명령 ID는 UI 문구에 의존하지 않습니다.
enum EditorPrimaryTool: String, CaseIterable, Hashable {
    case trim, audio, text, sticker, videoLayer, filters, effects, canvas, guides, capture, drawing

    var titleKey: AppString {
        switch self {
        case .trim: return .trim
        case .audio: return .audio
        case .text: return .text
        case .sticker: return .sticker
        case .videoLayer: return .videoLayer
        case .filters: return .filters
        case .effects: return .effects
        case .canvas: return .canvas
        case .guides: return .guides
        case .capture: return .frameCapture
        case .drawing: return .freehandDrawing
        }
    }
}

// 편집 탭의 상태는 화면 이름이 아닌 안정적인 명령 타입으로 비교합니다.
enum EditorPanelTab: String, Hashable {
    case properties, keyframes, curve, transition, duration, ratio, scaleAndPosition, background, solid, gradient, blur, pattern, photos, filters, colorAdjust, myFilters, collection, stickerAdjust, color, animation, importText, input, style, font, spacing, outline, shadow, textBox, advanced, transform, alignment, entrance, exit, loop, textColor, backgroundColor, fill, border

    var titleKey: AppString {
        switch self {
        case .properties: return .adjustProperties
        case .keyframes: return .keyframes
        case .curve: return .curve
        case .transition: return .transition_e63f12
        case .duration: return .duration
        case .ratio: return .aspectRatio_4f2b88
        case .scaleAndPosition: return .scaleAndPosition
        case .background: return .background_d643b2
        case .solid: return .solidColor
        case .gradient: return .gradient
        case .blur: return .blur_e1b407
        case .pattern: return .pattern
        case .photos: return .photos
        case .filters: return .filters
        case .colorAdjust: return .adjust_b9d9b2
        case .myFilters: return .myFilters
        case .collection: return .collection
        case .stickerAdjust: return .adjust_bdb0be
        case .color: return .color
        case .animation: return .animation
        case .importText: return .importText
        case .input: return .input
        case .style: return .style
        case .font: return .font
        case .spacing: return .spacing
        case .outline: return .outline
        case .shadow: return .shadow
        case .textBox: return .textBox
        case .advanced: return .advanced
        case .transform: return .transform
        case .alignment: return .sort
        case .entrance: return .animationIn
        case .exit: return .animationOut
        case .loop: return .animationLoop
        case .textColor: return .textColor_04b9d4
        case .backgroundColor: return .backgroundColor
        case .fill: return .fill
        case .border: return .border
        }
    }
    var displayKey: String { titleKey.rawValue }
}

enum MainClipTool: String {
    case actions
    case speed
    case rotation
    case more
    var titleKey: AppString {
        switch self {
        case .actions: return .editVideo
        case .speed: return .speed
        case .rotation: return .rotateFlip
        case .more: return .more_6e50be
        }
    }
    var displayKey: String { titleKey.rawValue }

    var parent: MainClipTool? {
        switch self {
        case .actions: return nil
        case .more, .speed, .rotation: return .actions
        }
    }
}

// 전역 편집 화면에 들어가기 직전의 메뉴와 선택 상태를 기억합니다.
struct EditorToolReturnRoute {
    let activeTool: EditorPrimaryTool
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
    var actionTitle: String { isRestoring ? AppString.restoreOriginalAudio.rawValue : AppString.relink.rawValue }
}

enum TrackKind: Hashable {
    case overlay(UUID), pip(UUID), cue(UUID), music

    // 추적 준비에서는 대상 위치만 이동합니다. 크기/회전 키를 만들지 않습니다.
    func allowsSubjectTrackingOperation(_ operation: PreviewObjectOperation) -> Bool {
        guard operation == .move else { return false }
        switch self {
        case .overlay, .pip: return true
        default: return false
        }
    }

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
        case .compact: return AppString.small.rawValue
        case .standard: return AppString.basic.rawValue
        case .expanded: return AppString.large.rawValue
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
    case compound(UUID, Bool)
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
// 플레이어의 경계 검사와 실제 영상 FPS는 유지하고 비싼 편집기 UI 갱신만 제한합니다.
// 메인 큐가 밀린 뒤에도 놓친 표시 프레임을 재실행하지 않습니다.
struct EditorPlaybackCadence {
    static let normalUIInterval = 1.0 / 30.0
    static let constrainedUIInterval = 1.0 / 15.0
    private(set) var lastPublication: Double?
    private var constrainedUntil: Double = -.infinity

    mutating func shouldPublish(at time: Double, gap: Double? = nil, largeProject: Bool = false) -> Bool {
        guard time.isFinite else { return false }
        // 장시간 클립 또는 메인 큐 지연이 관측된 경우에만 표시 갱신을 줄입니다.
        // 재생 프레임과 상세 편집의 실제 스크럽/트림 경로는 바꾸지 않습니다.
        if let gap, gap > 0.09 { constrainedUntil = time + 2 }
        let interval = largeProject || time < constrainedUntil ? Self.constrainedUIInterval : Self.normalUIInterval
        if let lastPublication, time >= lastPublication,
           time - lastPublication < interval - 0.003 { return false }
        lastPublication = time
        return true
    }

    mutating func reset() { lastPublication = nil; constrainedUntil = -.infinity }
}

// 편집기 전체 상태와 별개로 실제 프리뷰 오버레이는 매 플레이어 샘플을 구독합니다.
// 장시간 프로젝트에서 타임라인 표시 빈도가 줄어도 자막 경계·GIF·키프레임 애니메이션은 유지합니다.
@Observable final class EditorPlaybackPreviewClock {
    var time: Double = 0
}

// 독립적인 낮은 우선순위 타이머에서 메인 큐까지의 대기 시간을 측정합니다.
// 메인 큐가 몇 초 막혀도 한 개만 예약해 측정 자체가 지연을 악화시키지 않습니다.
final class EditorMainQueueProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var pending = false
    private var generation = UUID()
    private var samples = PerformanceLatencyHistogram()

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        source.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100), leeway: .milliseconds(20))
        source.setEventHandler { [weak self] in self?.enqueue() }
        timer = source
        source.resume()
    }

    func stop() {
        lock.lock()
        let source = timer
        timer = nil
        lock.unlock()
        source?.cancel()
    }

    private func enqueue() {
        lock.lock()
        guard timer != nil, !pending else { lock.unlock(); return }
        pending = true
        let token = generation
        let started = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            if self.generation == token {
                self.samples.record(seconds: ProcessInfo.processInfo.systemUptime - started)
            }
            self.pending = false
        }
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        generation = UUID(); samples = PerformanceLatencyHistogram()
    }

    var summary: String {
        lock.lock(); defer { lock.unlock() }
        return samples.summary
    }

    deinit { timer?.cancel() }
}

final class EditorInteractionMetrics {
    var scrub = PerformanceLatencyHistogram()
    var seek = PerformanceLatencyHistogram()
    var pauseCall = PerformanceLatencyHistogram()
    var pauseState = PerformanceLatencyHistogram()
    var observerGap = PerformanceLatencyHistogram()
    var playbackCadence = EditorPlaybackCadence()
    let mainQueue = EditorMainQueueProbe()
    private var lastObserver: Double?
    private var pauseRequestedAt: Double?

    func beginPause(at time: Double, observesState: Bool) {
        pauseRequestedAt = observesState ? time : nil
        resetPlaybackClock()
    }

    func observePlaybackState(playing: Bool, at time: Double) {
        #if FRAME_DEBUG_DIAGNOSTICS
        if playing { mainQueue.start() }
        else { mainQueue.stop() }
        #endif
        if !playing, let requested = pauseRequestedAt { pauseState.record(seconds: time - requested) }
        pauseRequestedAt = nil
    }

    func observePlaybackTick(at time: Double, largeProject: Bool) -> Bool {
        let gap = lastObserver.map { time - $0 }
        if let gap { observerGap.record(seconds: gap) }
        lastObserver = time
        return playbackCadence.shouldPublish(at: time, gap: gap, largeProject: largeProject)
    }

    func resetPlaybackClock() { lastObserver = nil; playbackCadence.reset() }

    func reset() {
        scrub = PerformanceLatencyHistogram(); seek = PerformanceLatencyHistogram()
        pauseCall = PerformanceLatencyHistogram(); pauseState = PerformanceLatencyHistogram()
        observerGap = PerformanceLatencyHistogram(); pauseRequestedAt = nil; resetPlaybackClock(); mainQueue.reset()
    }
    func summary(project: EditProject) -> String {
        let memory = ExportBenchmark.currentMemory().map { FrameLocalization.byteCount($0, style: .memory) } ?? AppString.unavailable.localized
        return [
            AppString.editingPerformanceValueMainValuePipValueOverlaysValueAudioValue.format(
                project.duration.timeLabel, String(project.clips.count), String((project.videoLayers ?? []).count),
                String(project.canvasOverlays.count), String((project.cues ?? []).count)),
            AppString.scrubFrameRenderValue.format( scrub.summary),
            AppString.preciseSeekCompletedValue.format( seek.summary),
            AppString.avplayerPauseReturnedValue.format( pauseCall.summary),
            AppString.pauseRequestSwiftuiStateObservedValue.format( pauseState.summary),
            AppString.playbackTimeCallbackIntervalValue.format( observerGap.summary),
            AppString.mainQueueSchedulingDelayValue.format( mainQueue.summary),
            AppString.currentMemoryValueThermalStateValue.format( memory, String(ProcessInfo.processInfo.thermalState.rawValue)),
            AppString.latencyIsMeasuredWithinTheAppPhysicalInputToCallbackDelayAct_43e844.localized
        ].joined(separator: "\n")
    }
}

final class TimelineReadCache {
    var internalGroup: UUID?
    var compoundAudioRows: [UUID: [StudioTrack]] = [:]
    var compoundAudioLeaders: [UUID: UUID] = [:]
    var compoundAudioStates: [UUID: TimelineManagedTrackState] = [:]
    var state: EditorProjectState?
    var localeIdentifier = ""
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
    var lanePositions: [TrackKind: Int] = [:]
    var duration: Double = 0
}

struct CompoundAdjustmentDraft {
    let group: UUID
    let isSpeed: Bool
    let original: [EditClip]
    let range: ClosedRange<Double>
    var value: Double
}

struct CompoundTimelineTrimDraft {
    let group: UUID
    let original: EditProject
    let undo: EditorSnapshot
    let selection: UUID?
    let start: Double
    let total: Double
    let cursor: Double
    let offset: Double
    var retained: ClosedRange<Double>
}
