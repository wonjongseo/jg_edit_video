import Foundation
import CoreMedia
import AVFoundation

// 프로젝트 revision마다 한 번 구성합니다. 수천 클립에서 커서 탐색/ID 조회가 선형·제곱으로 증가하지 않습니다.
struct MainClipTimeIndex {
    private let clips: [EditClip]
    private let ends: [Double]
    private let offsets: [UUID: Double]
    private let indexes: [UUID: Int]
    private let compoundRepresentatives: [UUID: UUID]
    private let repeatBoundaries: [(time: Double, nextDuration: Double)]
    let duration: Double

    init(clips: [EditClip]) {
        self.clips = clips
        var cursor = 0.0
        var ends: [Double] = []
        var offsets: [UUID: Double] = [:]
        var indexes: [UUID: Int] = [:]
        var boundaries: [(Double, Double)] = []
        var representatives: [UUID: UUID] = [:]
        for (index, clip) in clips.enumerated() {
            if offsets[clip.id] == nil { offsets[clip.id] = cursor; indexes[clip.id] = index }
            if index > 0 {
                let left = clips[index - 1]
                if PreviewFrameTime.needsBoundaryInset(left: left, right: clip) {
                    boundaries.append((cursor, clip.duration))
                }
            }
            if let group = clip.compoundGroupID, representatives[group] == nil { representatives[group] = clip.id }
            cursor += clip.duration
            ends.append(cursor)
        }
        self.ends = ends; self.offsets = offsets; self.indexes = indexes
        compoundRepresentatives = representatives
        repeatBoundaries = boundaries; duration = cursor
    }

    func start(of id: UUID) -> Double? { offsets[id] }
    func index(of id: UUID) -> Int? { indexes[id] }
    func clip(id: UUID?) -> EditClip? { id.flatMap { indexes[$0] }.map { clips[$0] } }
    func precedingClip(of id: UUID) -> EditClip? {
        guard let index = indexes[id], index > 0 else { return nil }
        return clips[index - 1]
    }

    func clip(at time: Double) -> EditClip? {
        guard time.isFinite, time >= 0, time < duration else { return nil }
        var lo = 0, hi = ends.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if ends[mid] <= time { lo = mid + 1 } else { hi = mid }
        }
        return clips.indices.contains(lo) ? clips[lo] : nil
    }

    // 사용자 탐색에서만 호출합니다. 접힌 그룹은 대표 클립으로 선택하며 끝점은 마지막 유효 클립입니다.
    func cursorSelectionID(at time: Double, preserving current: UUID?) -> UUID? {
        guard time.isFinite, duration.isFinite, duration > 0, time >= 0, time <= duration,
              let target = clip(at: min(time, duration.nextDown)) else { return nil }
        guard let group = target.compoundGroupID else { return target.id }
        if clip(id: current)?.compoundGroupID == group { return current }
        return compoundRepresentatives[group] ?? target.id
    }

    func decodeBoundary(_ time: Double, frameDuration: Double) -> Double {
        guard time.isFinite else { return time }
        let tolerance = 0.000001
        var lo = 0, hi = repeatBoundaries.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if repeatBoundaries[mid].time <= time - tolerance { lo = mid + 1 } else { hi = mid }
        }
        guard repeatBoundaries.indices.contains(lo), abs(repeatBoundaries[lo].time - time) < tolerance else { return time }
        let boundary = repeatBoundaries[lo]
        let frame = frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30
        return boundary.time + min(frame / 2, boundary.nextDuration / 2)
    }
}

// 논리적인 커서는 끝점에 놓일 수 있지만 디코더에는 유효한 마지막 프레임 시점을 전달합니다.
enum PreviewFrameTime {
    static func needsBoundaryInset(left: EditClip, right: EditClip) -> Bool {
        if left.fileName == right.fileName { return abs(left.end - right.start) > 1.0 / 600.0 }
        return right.start > 0.001 && right.suppressOriginalDeletionForFragment
    }
    // 반복된 원본/앞부분이 제거된 원본의 접점에서는 합성 타임스케일 반올림을 피해 다음 구간 안에서 디코딩합니다.
    // 표시되는 커서 시간 자체는 바꾸지 않습니다.
    static func repeatedSourceBoundary(_ time: Double, clips: [EditClip], frameDuration: Double) -> Double {
        guard clips.count > 1, time.isFinite else { return time }
        let frame = frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30.0
        var boundary = 0.0
        for (left, right) in zip(clips, clips.dropFirst()) {
            boundary += left.duration
            guard abs(time - boundary) < 0.000001, needsBoundaryInset(left: left, right: right) else { continue }
            return boundary + min(frame / 2, right.duration / 2)
        }
        return time
    }

    static func decodable(_ time: Double, duration: Double, frameDuration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        let frame = frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30.0
        let last = max(0, duration - min(frame, duration))
        return min(last, max(0, time.isFinite ? time : 0))
    }
}

// 스크럽 중에는 진행 중인 한 프레임과 최신 대기 프레임만 유지합니다.
struct PreviewScrubQueue: Equatable {
    private(set) var pending: Double?
    private(set) var inFlight: Double?
    private(set) var lastRendered: Double?
    private let minimumDelta = 1.0 / 60.0

    mutating func request(_ time: Double) {
        guard time.isFinite else { return }
        let target = max(0, time)
        // 방향을 되돌려 현재 렌더 중인 프레임으로 돌아왔다면 이전 대기 요청은 버립니다.
        if let inFlight, abs(inFlight - target) < minimumDelta {
            pending = nil
            return
        }
        if inFlight == nil, let lastRendered, abs(lastRendered - target) < minimumDelta {
            pending = nil
            return
        }
        pending = target
    }

    mutating func takeNext() -> Double? {
        guard inFlight == nil, let pending else { return nil }
        inFlight = pending
        self.pending = nil
        return pending
    }

    mutating func finish(rendered: Bool) {
        if rendered { lastRendered = inFlight }
        inFlight = nil
    }
}


// 새 설정의 저장 키와 기본값을 홈·편집기에서 반드시 공유합니다.
enum CursorClipSelectionPreference {
    static let key = "editor.clip.followsCursor"
    static let defaultEnabled = true
}
