import Foundation
import CoreMedia
import AVFoundation

struct EditClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var fileName: String
    var start: Double = 0
    var end: Double
    var speed: Double = 1
    var volume: Float? = nil
    var fadeIn: Bool? = nil
    var visualEffect: String? = nil
    var additionalEffects: [ClipEffect]? = nil
    var effectStart: Double? = nil
    var effectEnd: Double? = nil
    var effectIntensity: Double? = nil
    var backdrop: String? = nil
    var alignment: Double? = nil
    var mainMotion: VisualMotionTracks? = nil
    var mainPanRange: VisualPanRange? = nil
    var canvasScale: Double? = nil
    var canvasFill: Bool? = nil
    var canvasX: Double? = nil
    var canvasY: Double? = nil
    var canvasCenterX: Double? = nil
    var canvasCenterY: Double? = nil
    var backgroundFile: String? = nil
    var tintFilter: String? = nil
    var rgbCurves: RGBCurves? = nil
    var hslAdjustments: HSLAdjustments? = nil
    var lutFile: String? = nil
    var lutIntensity: Double? = nil
    var filterIntensity: Double? = nil
    var brightness: Double? = nil
    var contrast: Double? = nil
    var saturation: Double? = nil
    var exposure: Double? = nil
    var warmth: Double? = nil
    var hue: Double? = nil
    var sharpness: Double? = nil
    var vignetteAmount: Double? = nil
    var advancedColor: AdvancedColorGrade? = nil
    var highlights: Double? = nil
    var shadows: Double? = nil
    var rotationDegrees: Double? = nil
    var mirrored: Bool? = nil
    var crop: ClipCrop? = nil
    var advancedMask: AdvancedMask? = nil
    var advancedChroma: AdvancedChroma? = nil
    var automaticCutout: String? = nil
    var derivedEditLabel: String? = nil
    var transitionOut: String? = nil
    var transitionTarget: UUID? = nil
    var transitionDuration: Double? = nil
    // 클립 경계 앞과 뒤에 적용할 전환 시간입니다.
    var transitionBefore: Double? = nil
    var transitionAfter: Double? = nil

    var duration: Double { max(0, end - start) / min(10, max(speed, 0.25)) }
    var sourceDuration: Double
    var sourceStart: Double? = nil
    // 연결된 원본 소리의 편집값만 저장합니다. 기존 프로젝트에서는 모두 nil입니다.
    var originalAudioSettings: LinkedOriginalAudioSettings? = nil
    var originalAudioDetached: Bool? = nil

    func linkedOriginalCue(at timelineStart: Double, laneID: UUID, label: String = "원본 소리",
                           sourceStart: Double? = nil, sourceEnd: Double? = nil) -> AudioCue? {
        let from = sourceStart ?? start
        let to = sourceEnd ?? end
        guard originalAudioDetached != true, to > from else { return nil }
        var cue = AudioCue(id: id, file: fileName, label: label, start: timelineStart,
                           sourceStart: from, length: to - from, speed: min(10, max(0.25, speed)),
                           volume: volume ?? 1, kind: "original", trackID: laneID)
        originalAudioSettings?.apply(to: &cue)
        return cue
    }

    init(id: UUID = UUID(), fileName: String, sourceDuration: Double, start: Double = 0, end: Double, speed: Double = 1) {
        self.id = id; self.fileName = fileName; self.sourceDuration = sourceDuration
        self.start = start; self.end = end; self.speed = speed; self.sourceStart = start > 0 ? start : nil
    }

    var allEffects: [ClipEffect] {
        var effects: [ClipEffect] = []
        if let kind = visualEffect {
            effects.append(ClipEffect(kind: kind, start: effectStart ?? 0, end: effectEnd ?? duration, intensity: effectIntensity ?? 1))
        }
        effects.append(contentsOf: additionalEffects ?? [])
        return effects
    }

    func effectRange(in segment: Range<Double>) -> ClosedRange<Double>? {
        guard visualEffect != nil, segment.upperBound > segment.lowerBound else { return nil }
        let start = min(duration, max(0, effectStart ?? 0))
        let end = min(duration, max(start, effectEnd ?? duration))
        let lower = max(start, segment.lowerBound)
        let upper = min(end, segment.upperBound)
        guard upper > lower else { return nil }
        return (lower - segment.lowerBound)...(upper - segment.lowerBound)
    }
}
