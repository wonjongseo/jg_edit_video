import Foundation
import CoreMedia
import AVFoundation

struct AudioCue: Identifiable, Codable, Equatable {
    var id = UUID()
    var file: String
    var label: String
    var start: Double
    var sourceStart: Double = 0
    var length: Double? = nil
    var speed: Double = 1
    var volume: Float = 1
    var fadeInDuration: Double? = nil
    var duckUnderVoice: Bool? = nil
    var pitchOriginalFile: String? = nil
    var pitchSemitones: Double? = nil
    var noiseReduction: Double? = nil
    var fadeOutDuration: Double? = nil
    var kind: String? = nil
    var volumePoints: [AudioVolumePoint]? = nil
    var muted: Bool? = nil
    var locked: Bool? = nil

    // 기존 프로젝트에서는 클립 ID 자체가 트랙 ID입니다.
    var trackID: UUID? = nil
    // 분리 음원의 시간축에서 원본 영상 시간축으로 되돌릴 때 사용하는 오프셋입니다.
    // 이전 버전의 분리 음원은 nil이며, 실제 오디오 메타데이터에서 추정합니다.
    var originalAudioSourceOffset: Double? = nil
    var laneID: UUID { trackID ?? id }

    func volumeMultiplier(at sourceTime: Double) -> Double {
        let points = (volumePoints ?? []).filter { $0.sourceTime.isFinite && $0.value.isFinite }.sorted { $0.sourceTime < $1.sourceTime }
        guard let first = points.first, let last = points.last else { return 1 }
        if sourceTime <= first.sourceTime { return min(1, max(0, first.value)) }
        for (a, b) in zip(points, points.dropFirst()) where sourceTime <= b.sourceTime {
            let fraction = (sourceTime - a.sourceTime) / max(0.000001, b.sourceTime - a.sourceTime)
            return min(1, max(0, a.value + (b.value - a.value) * fraction))
        }
        return min(1, max(0, last.value))
    }

    mutating func setVolumePoint(at sourceTime: Double, value: Double) {
        guard sourceTime.isFinite, value.isFinite else { return }
        var points = (volumePoints ?? []).filter { abs($0.sourceTime - sourceTime) > 1.0 / 60 }
        points.append(AudioVolumePoint(sourceTime: sourceTime, value: min(1, max(0, value))))
        volumePoints = points.sorted { $0.sourceTime < $1.sourceTime }
    }

    func fadeDurations(for duration: Double) -> (Double, Double) {
        let half = max(0, duration) / 2
        let incoming = fadeInDuration ?? 0
        let outgoing = fadeOutDuration ?? 0
        return (incoming.isFinite ? min(half, max(0, incoming)) : 0,
                outgoing.isFinite ? min(half, max(0, outgoing)) : 0)
    }

    // 이동은 실제 재생 구간을 그대로 보존합니다. 일반적인 음원은 시작 시간만 변경합니다.
    func moved(to target: Double, visible range: AudioEditorRange, sourceEnd: Double?,
               sourceBeginning: Double, projectDuration: Double) -> AudioCue {
        var result = self
        result.start += target - range.start
        if let next = AudioEditorRange.make(cue: result, sourceEnd: sourceEnd,
                                            sourceBeginning: sourceBeginning, projectDuration: projectDuration),
           abs(next.start - target) < 0.000001,
           abs(next.sourceStart - range.sourceStart) < 0.000001,
           abs(next.sourceLength - range.sourceLength) < 0.000001 {
            return result
        }
        // 영상 끝에서 잘려 있었거나 오디오 원본의 시작에 지연이 있으면
        // 화면에 표시되던 실제 음원 구간만 명시해 이동 후 숨은 부분이 갑자기 재생되지 않게 합니다.
        result.start = target
        result.sourceStart = range.sourceStart
        result.length = range.sourceLength
        return result
    }

    // 원본을 보존하면서 타임라인 손잡이의 위치를 오디오 원본 구간으로 변환합니다.
    func trimmed(to range: ClosedRange<Double>, leading: Bool, sourceEnd: Double) -> AudioCue {
        var result = self
        let rate = max(0.25, speed)
        let available = max(0, sourceEnd - sourceStart)
        let originalLength = min(max(0, length ?? available), available)
        if leading {
            let end = sourceStart + originalLength
            let newStart = min(end, max(0, sourceStart + (range.lowerBound - start) * rate))
            result.start = start + (newStart - sourceStart) / rate
            result.sourceStart = newStart
            result.length = end - newStart
        } else {
            result.length = min(available, max(0, (range.upperBound - start) * rate))
        }
        return result
    }

    func split(at time: Double, sourceEnd: Double) -> (AudioCue, AudioCue)? {
        let rate = max(0.25, speed)
        let available = max(0, sourceEnd - sourceStart)
        let originalLength = min(max(0, length ?? available), available)
        let offset = (time - start) * rate
        guard offset > 0.05 * rate, originalLength - offset > 0.05 * rate else { return nil }
        var left = self
        left.trackID = laneID
        left.length = offset
        left.fadeOutDuration = nil
        var right = self
        right.trackID = laneID
        right.id = UUID()
        right.start = time
        right.sourceStart += offset
        right.length = originalLength - offset
        right.fadeInDuration = nil
        return (left, right)
    }
}

// 오디오의 시간 구간은 영상에서 파생하고 음량 조절 정보만 따로 저장합니다.
struct LinkedOriginalAudioSettings: Codable, Equatable {
    var fadeInDuration: Double?
    var fadeOutDuration: Double?
    var volumePoints: [AudioVolumePoint]?
    var muted: Bool?
    var locked: Bool?

    init(cue: AudioCue) {
        fadeInDuration = cue.fadeInDuration
        fadeOutDuration = cue.fadeOutDuration
        volumePoints = cue.volumePoints
        muted = cue.muted == true ? true : nil
        locked = cue.locked == true ? true : nil
    }

    var isEmpty: Bool {
        fadeInDuration == nil && fadeOutDuration == nil && volumePoints?.isEmpty != false &&
        muted != true && locked != true
    }

    func apply(to cue: inout AudioCue) {
        cue.fadeInDuration = fadeInDuration
        cue.fadeOutDuration = fadeOutDuration
        cue.volumePoints = volumePoints
        cue.muted = muted
        cue.locked = locked
    }
}

struct AudioVolumePoint: Codable, Equatable {
    var sourceTime: Double
    var value: Double
}
