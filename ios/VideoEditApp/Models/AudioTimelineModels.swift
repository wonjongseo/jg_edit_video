import Foundation
import CoreMedia
import AVFoundation

// 미리보기와 파형 표시에서 사용할 원본 오디오 및 프로젝트 구간의 대응입니다.
struct AudioEditorRange: Equatable {
    let start: Double
    let duration: Double
    let sourceStart: Double
    let sourceLength: Double
    var end: Double { start + duration }

    static func make(cue: AudioCue, sourceEnd: Double?, sourceBeginning: Double = 0, projectDuration: Double) -> AudioEditorRange? {
        guard cue.start.isFinite, cue.start >= 0, cue.sourceStart.isFinite, cue.sourceStart >= 0,
              cue.speed.isFinite, cue.speed > 0, sourceBeginning.isFinite, sourceEnd?.isFinite != false,
              cue.length?.isFinite != false, projectDuration.isFinite, projectDuration > 0 else { return nil }
        let rate = cue.speed
        let from = max(sourceBeginning, cue.sourceStart)
        let delay = max(0, from - cue.sourceStart) / rate
        let start = max(0, cue.start + delay)
        let available = sourceEnd.map { max(0, $0 - from) } ?? cue.length.map { max(0, $0 - (from - cue.sourceStart)) } ?? 0
        let requested = cue.length.map { max(0, $0 - (from - cue.sourceStart)) } ?? available
        let length = min(min(available, requested), max(0, projectDuration - start) * rate)
        guard start.isFinite, length.isFinite, length > 0 else { return nil }
        return AudioEditorRange(start: start, duration: length / rate, sourceStart: from, sourceLength: length)
    }

    func fraction(at time: Double) -> Double {
        guard duration > 0, time.isFinite else { return 0 }
        return min(1, max(0, (time - start) / duration))
    }

    func time(at fraction: Double) -> Double {
        start + duration * min(1, max(0, fraction.isFinite ? fraction : 0))
    }

    func keyframeSourceTimes(for cue: AudioCue) -> [Double] {
        let times = (cue.volumePoints ?? []).map(\.sourceTime) + (cue.balancePoints ?? []).map(\.sourceTime)
        return Array(Set(times.filter { $0.isFinite && $0 >= sourceStart && $0 <= sourceStart + sourceLength })).sorted()
    }

    func keyframeTimes(for cue: AudioCue) -> [Double] {
        keyframeSourceTimes(for: cue).map { time(at: ($0 - sourceStart) / sourceLength) }
    }

    func keyframe(at global: Double, cue: AudioCue, frameDuration: Double) -> Double? {
        guard global.isFinite, global >= start, global <= end, sourceLength > 0 else { return nil }
        let source = sourceStart + sourceLength * fraction(at: global)
        return keyframeSourceTimes(for: cue).min(by: { abs($0 - source) < abs($1 - source) }).flatMap {
            abs(time(at: ($0 - sourceStart) / sourceLength) - global) < frameDuration / 2 ? $0 : nil
        }
    }
}


// 같은 오디오 트랙 내 클립의 실제 재생 범위입니다. 다른 트랙과의 혼합은 허용합니다.
struct AudioLaneSpan: Equatable {
    let id: UUID
    let laneID: UUID
    let start: Double
    let end: Double
}

enum AudioLaneLayout {
    static let tolerance = 0.000001

    // 이동/트림은 현재 클립 양쪽의 인접한 클립 사이에서만 허용합니다.
    static func bounds(for clip: AudioLaneSpan, in spans: [AudioLaneSpan], duration: Double) -> ClosedRange<Double>? {
        var lower = 0.0
        var upper = duration
        for other in spans where other.laneID == clip.laneID && other.id != clip.id {
            if other.end <= clip.start + tolerance {
                lower = max(lower, other.end)
            } else if other.start >= clip.end - tolerance {
                upper = min(upper, other.start)
            } else {
                // 기존 프로젝트의 겹침을 자동으로 수정하거나 삭제하지 않습니다.
                return nil
            }
        }
        guard lower <= upper, lower <= clip.start + tolerance, upper >= clip.end - tolerance else { return nil }
        return lower...upper
    }

    // 선택한 클립 뒤에서 전체 길이가 들어가는 첫 빈 구간을 찾습니다.
    static func firstFreeStart(after time: Double, length: Double, laneID: UUID,
                               in spans: [AudioLaneSpan], duration: Double) -> Double? {
        guard length.isFinite, length > 0, time.isFinite, duration.isFinite else { return nil }
        var candidate = max(0, time)
        for other in spans.filter({ $0.laneID == laneID }).sorted(by: { $0.start < $1.start }) {
            if other.end <= candidate { continue }
            if candidate + length <= other.start + tolerance { break }
            candidate = max(candidate, other.end)
        }
        return candidate + length <= duration + tolerance ? candidate : nil
    }
}


// 속도 설정을 열었을 때의 소스 구간과 재생 길이를 완료할 때까지 유지합니다.
struct AudioSpeedDraft: Equatable {
    let cueID: UUID
    let originalRate: Double
    let originalRange: AudioEditorRange
    private(set) var rate: Double

    init(cue: AudioCue, range: AudioEditorRange) {
        cueID = cue.id
        originalRate = cue.speed
        originalRange = range
        rate = min(2, max(0.25, cue.speed))
    }

    var originalDuration: Double { originalRange.duration }
    var proposedDuration: Double { originalRange.sourceLength / rate }
    var hasChanges: Bool { abs(rate - originalRate) > 0.000001 }

    mutating func selectRate(_ value: Double) {
        guard value.isFinite else { return }
        rate = min(2, max(0.25, value))
    }

    func fits(maximumDuration: Double) -> Bool {
        !hasChanges || proposedDuration <= maximumDuration + AudioLaneLayout.tolerance
    }

    func matches(cue: AudioCue, range: AudioEditorRange) -> Bool {
        cue.id == cueID && abs(cue.speed - originalRate) <= AudioLaneLayout.tolerance &&
        abs(range.start - originalRange.start) <= AudioLaneLayout.tolerance &&
        abs(range.sourceStart - originalRange.sourceStart) <= AudioLaneLayout.tolerance &&
        abs(range.sourceLength - originalRange.sourceLength) <= AudioLaneLayout.tolerance
    }
}


// 오디오 타임라인은 화면에 보이는 부분만 그립니다. 원본 구간 매핑은 전체 클립 기준입니다.
struct TimelineAudioSlice: Equatable {
    let x: CGFloat
    let width: CGFloat
    let startFraction: Double
    let endFraction: Double
    let showsStart: Bool
    let showsEnd: Bool

    static func make(start: Double, end: Double, center: Double, pixelsPerSecond: CGFloat, viewportWidth: CGFloat) -> TimelineAudioSlice? {
        guard start.isFinite, end.isFinite, center.isFinite, end > start,
              pixelsPerSecond.isFinite, pixelsPerSecond > 0, viewportWidth.isFinite, viewportWidth > 0 else { return nil }
        let origin = viewportWidth / 2 + CGFloat(start - center) * pixelsPerSecond
        let fullWidth = CGFloat(end - start) * pixelsPerSecond
        guard fullWidth.isFinite, fullWidth > 0, origin.isFinite else { return nil }
        let right = origin + fullWidth
        let leftVisible = max(0, origin)
        let rightVisible = min(viewportWidth, right)
        guard rightVisible > leftVisible else { return nil }
        return TimelineAudioSlice(x: leftVisible, width: rightVisible - leftVisible,
                                  startFraction: min(1, max(0, Double((leftVisible - origin) / fullWidth))),
                                  endFraction: min(1, max(0, Double((rightVisible - origin) / fullWidth))),
                                  showsStart: origin >= 0, showsEnd: right <= viewportWidth)
    }

    func fraction(at localX: CGFloat) -> Double {
        startFraction + (endFraction - startFraction) * Double(min(1, max(0, localX / width)))
    }

    // 렌더링과 터치 판정에 동일한 좌표를 사용합니다. 보이는 구간만 기준으로 계산합니다.
    func markerCenter(_ marker: TimelineAudioMarker, in size: CGSize) -> CGPoint {
        let span = max(Double.leastNonzeroMagnitude, endFraction - startFraction)
        let x = size.width * CGFloat((marker.fraction - startFraction) / span)
        let top: CGFloat = 4
        let bottom = max(top, size.height - 4)
        return CGPoint(x: min(max(0, size.width - 4), max(4, x)),
                       y: bottom - CGFloat(marker.value) * (bottom - top))
    }
}

struct TimelineAudioMarker: Equatable {
    let fraction: Double
    let value: Double
}

struct TimelineAudioAnnotations {
    let fadeInFraction: Double
    let fadeOutFraction: Double
    let keyframes: [TimelineAudioMarker]

    init(cue: AudioCue?, range: AudioEditorRange) {
        let fades = cue?.fadeDurations(for: range.duration) ?? (0, 0)
        fadeInFraction = range.duration > 0 ? fades.0 / range.duration : 0
        fadeOutFraction = range.duration > 0 ? fades.1 / range.duration : 0
        let volumeKeys = cue?.volumePoints ?? []
        let balanceKeys = (cue?.balancePoints ?? []).filter { balance in
            !volumeKeys.contains { abs($0.sourceTime - balance.sourceTime) < 0.000001 }
        }.map { AudioVolumePoint(sourceTime: $0.sourceTime, value: ($0.value + 1) / 2) }
        keyframes = (volumeKeys + balanceKeys).compactMap { point -> TimelineAudioMarker? in
            guard range.sourceLength > 0, point.sourceTime.isFinite, point.value.isFinite else { return nil }
            let fraction = (point.sourceTime - range.sourceStart) / range.sourceLength
            guard fraction >= -AudioLaneLayout.tolerance, fraction <= 1 + AudioLaneLayout.tolerance else { return nil }
            return TimelineAudioMarker(fraction: min(1, max(0, fraction)), value: min(1, max(0, point.value)))
        }.sorted { $0.fraction < $1.fraction }
    }

    // 표식 근처(9pt)만 명시적인 키프레임 선택으로 인정합니다.
    func keyframe(at location: CGPoint, in slice: TimelineAudioSlice, size: CGSize) -> TimelineAudioMarker? {
        guard slice.endFraction > slice.startFraction, size.width > 0, size.height > 0 else { return nil }
        func distanceSquared(_ marker: TimelineAudioMarker) -> CGFloat {
            let center = slice.markerCenter(marker, in: size)
            let dx = center.x - location.x, dy = center.y - location.y
            return dx * dx + dy * dy
        }
        return keyframes
            .filter { $0.fraction >= slice.startFraction && $0.fraction <= slice.endFraction }
            .filter { distanceSquared($0) <= 81 }
            .min { distanceSquared($0) < distanceSquared($1) }
    }

    func fadeLevel(at fraction: Double) -> Double {
        let position = min(1, max(0, fraction))
        let incoming = fadeInFraction > 0 ? min(1, position / fadeInFraction) : 1
        let outgoing = fadeOutFraction > 0 ? min(1, (1 - position) / fadeOutFraction) : 1
        return max(0, min(incoming, outgoing))
    }
}
