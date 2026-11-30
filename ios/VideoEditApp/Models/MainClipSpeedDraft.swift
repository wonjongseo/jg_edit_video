import Foundation
import CoreMedia
import AVFoundation

// 영상 속도를 미리 계산하고 완료할 때만 실제 프로젝트를 변경합니다.
struct MainClipSpeedDraft: Equatable {
    let original: EditClip
    private(set) var rate: Double
    static let allowedRates: ClosedRange<Double> = 0.25...10
    static let rateStep: Double = 0.05

    // 트랙의 양 끝과 배속의 양 끝을 동일하게 대응시키고 0.05배 단위로 반올림합니다.
    static func rate(atNormalizedPosition position: Double) -> Double {
        let fraction = position.isFinite ? min(1, max(0, position)) : 0
        // 왼쪽 절반은 일반 배속, 오른쪽 절반은 고배속을 조절합니다.
        let raw = fraction <= 0.5 ? 0.25 + fraction * 3.5 : 2 + (fraction - 0.5) * 16
        let value = (raw / rateStep).rounded() * rateStep
        return clamped((value * 100).rounded() / 100)
    }

    static func normalizedPosition(forRate rate: Double) -> Double {
        let value = clamped(rate)
        return value <= 2 ? (value - 0.25) / 3.5 : 0.5 + (value - 2) / 16
    }

    init(clip: EditClip) {
        original = clip
        rate = Self.clamped(clip.speed)
    }

    private static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(allowedRates.upperBound, max(allowedRates.lowerBound, value))
    }

    var originalDuration: Double { original.duration }
    var proposedDuration: Double { max(0, original.end - original.start) / rate }
    var hasChanges: Bool { abs(original.speed - rate) > 0.000001 }

    mutating func selectRate(_ value: Double) {
        guard value.isFinite else { return }
        rate = Self.clamped(value)
    }

    func renderedClip() -> EditClip {
        guard hasChanges else { return original }
        var clip = original
        let factor = Self.clamped(original.speed) / rate
        if let start = clip.effectStart { clip.effectStart = start * factor }
        if let end = clip.effectEnd { clip.effectEnd = end * factor }
        clip.additionalEffects = clip.additionalEffects?.map { effect in
            var result = effect
            result.start *= factor
            result.end *= factor
            return result
        }
        clip.speed = rate
        return clip
    }
}
