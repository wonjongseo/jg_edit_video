import Foundation
import CoreMedia
import AVFoundation

enum AdvancedTimeAction: String, Codable, Identifiable, CaseIterable {
    case curve, reverse, freeze
    var titleKey: AppString {
        switch self {
        case .curve: return .speedCurve
        case .reverse: return .reverse
        case .freeze: return .freezeFrame
        }
    }
    var displayKey: String { titleKey.rawValue }
    var id:String {rawValue}
}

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
    // 이전 프로젝트의 한국어/구 표시 키와 신규 ASCII ID를 모두 읽습니다.
    var derivedEditType: AdvancedTimeAction? {
        get {
            guard let value = derivedEditLabel else { return nil }
            if let action = AdvancedTimeAction(rawValue: value) { return action }
            let key = FrameLocalization.canonicalKey(for: value)
            return AdvancedTimeAction.allCases.first { $0.displayKey == key }
        }
        set { derivedEditLabel = newValue?.rawValue }
    }
    func displayDerivedEditLabel(language: String? = nil) -> String? {
        if let action = derivedEditType { return action.titleKey.localized(language: language) }
        return derivedEditLabel.map { FrameLocalization.text($0, language: language) }
    }
    var transitionOut: String? = nil
    var transitionTarget: UUID? = nil
    var transitionDuration: Double? = nil
    // 클립 경계 앞과 뒤에 적용할 전환 시간입니다.
    var transitionBefore: Double? = nil
    var transitionAfter: Double? = nil

    var duration: Double { max(0, end - start) / min(10, max(speed, 0.25)) }
    var sourceDuration: Double
    // 사진의 논리 편집 시간과 짧은 영상 캐리어의 물리 시간을 분리합니다.
    // 이전 JSON에서 nil은 일반 영상으로 유지합니다.
    var stillImage: Bool? = nil
    var isStillImage: Bool { stillImage == true }

    static func photo(fileName: String, duration: Double) -> EditClip {
        var clip = EditClip(fileName: fileName, sourceDuration: duration, end: duration)
        clip.stillImage = true
        return clip
    }

    mutating func setTrimEnd(_ proposed: Double, minimum: Double = 0.1) {
        guard proposed.isFinite, start.isFinite, minimum.isFinite, minimum > 0 else { return }
        let next = max(start + minimum, proposed)
        guard next < Double(Int64.max) / 60_000 else { return }
        if isStillImage {
            // 고정 3초 상한을 사용하지 않습니다. 원본 파일은 그대로 유지합니다.
            end = next
            sourceDuration = max(sourceDuration, next)
        } else {
            end = min(sourceDuration, next)
        }
    }

    // 표시 시간은 편집 시간입니다. 사진의 물리 캐리어 길이는 상한이 아닙니다.
    func settingPhotoDuration(_ seconds: Double) -> EditClip? {
        guard isStillImage, seconds.isFinite, seconds >= 0.1,
              start.isFinite, speed.isFinite else { return nil }
        let rate = min(10, max(0.25, speed))
        let endpoint = start + seconds * rate
        guard endpoint.isFinite, endpoint < Double(Int64.max) / 60_000 else { return nil }
        var edited = self
        edited.setTrimEnd(endpoint, minimum: 0.1 * rate)
        return edited
    }

    func physicalSampleTime(_ time: Double) -> Double { isStillImage ? 0 : time }
    var sourceStart: Double? = nil
    // 연결된 원본 소리의 편집값만 저장합니다. 기존 프로젝트에서는 모두 nil입니다.
    var originalAudioSettings: LinkedOriginalAudioSettings? = nil
    var originalAudioDetached: Bool? = nil

    func linkedOriginalCue(at timelineStart: Double, laneID: UUID, label: String = AppString.originalAudio_dcb39d.rawValue,
                           sourceStart: Double? = nil, sourceEnd: Double? = nil) -> AudioCue? {
        let from = sourceStart ?? start
        let to = sourceEnd ?? end
        guard !isStillImage, originalAudioDetached != true, to > from else { return nil }
        var cue = AudioCue(id: id, file: fileName, label: label, start: timelineStart,
                           sourceStart: from, length: to - from, speed: min(10, max(0.25, speed)),
                           volume: volume ?? 1, kind: "original", trackID: laneID)
        originalAudioSettings?.apply(to: &cue)
        return cue
    }

    init(id: UUID = UUID(), fileName: String, sourceDuration: Double, start: Double = 0, end: Double, speed: Double = 1, stillImage: Bool? = nil) {
        self.id = id; self.fileName = fileName; self.sourceDuration = sourceDuration
        self.start = start; self.end = end; self.speed = speed; self.sourceStart = start > 0 ? start : nil
        self.stillImage = stillImage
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
