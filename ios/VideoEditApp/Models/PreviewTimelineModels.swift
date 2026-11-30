import Foundation
import CoreMedia
import AVFoundation

// 논리적인 커서는 끝점에 놓일 수 있지만 디코더에는 유효한 마지막 프레임 시점을 전달합니다.
enum PreviewFrameTime {
    // 반복된 원본의 접점에서는 실제 합성 타임스케일 반올림을 피해 다음 구간 안에서 디코딩합니다.
    // 표시되는 커서 시간 자체는 바꾸지 않습니다.
    static func repeatedSourceBoundary(_ time: Double, clips: [EditClip], frameDuration: Double) -> Double {
        guard clips.count > 1, time.isFinite else { return time }
        let frame = frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30.0
        var boundary = 0.0
        for (left, right) in zip(clips, clips.dropFirst()) {
            boundary += left.duration
            guard abs(time - boundary) < 0.000001, left.fileName == right.fileName,
                  abs(left.end - right.start) > 1.0 / 600.0 else { continue }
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
