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
    // Non-destructive contiguous timeline groups and source-time analysis.
    var compoundGroupID: UUID? = nil
    var subjectMosaic: SubjectMotionAnalysis? = nil
    var subjectReframe: SubjectMotionAnalysis? = nil
    var stabilization: CameraMotionAnalysis? = nil
    var interpolationOriginalFile: String? = nil
    var multicam: MulticamClipSettings? = nil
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


// All rectangles use normalized, unrotated, bottom-left source coordinates.
// Source time (not timeline time) preserves alignment after trimming and speed changes.
struct SubjectMotionSample: Codable, Equatable, Sendable {
    var time: Double
    var boxes: [CGRect]
}

struct SubjectMotionAnalysis: Codable, Equatable, Sendable {
    var sourceFile: String
    var samples: [SubjectMotionSample]
    var strength: Double
    var padding: Double
    var blur: Bool

    // Binary search avoids scanning a long analysis on each playback/export frame.
    func neighbors(at time: Double) -> (SubjectMotionSample, SubjectMotionSample)? {
        guard let first = samples.first, let last = samples.last,
              time.isFinite, time >= first.time - 0.025, time <= last.time + 0.025 else { return nil }
        var low = 0, high = samples.count - 1
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].time < time { low = mid + 1 } else { high = mid }
        }
        return (samples[max(0, low - 1)], samples[low])
    }

    // Fail closed outside the analyzed range, on a lost detection, or a gap.
    // Cover both bounding boxes around the frame rather than assuming identity or order.
    func privacyBoxes(at time: Double) -> [CGRect]? {
        guard let (a, b) = neighbors(at: time), !a.boxes.isEmpty, !b.boxes.isEmpty,
              b.time - a.time <= 0.2, a.boxes.count == b.boxes.count else { return nil }
        if a.boxes.count == 1 { return [a.boxes[0].union(b.boxes[0])] }
        return a.boxes.map { box in
            let candidate = b.boxes.max { left, right in
                box.intersection(left).area < box.intersection(right).area
            }
            // Conservative sweep for matched subjects; never drop unmatched detections.
            return candidate.map { box.intersects($0) ? box.union($0) : box } ?? box
        } + b.boxes
    }

    func center(at time: Double) -> CGPoint? {
        guard let (a, b) = neighbors(at: time), let first = a.boxes.first, let second = b.boxes.first,
              b.time - a.time <= 0.2 else { return nil }
        let t = CGFloat(min(1, max(0, (time - a.time) / max(0.0001, b.time - a.time))))
        return CGPoint(x: first.midX + (second.midX - first.midX) * t,
                       y: first.midY + (second.midY - first.midY) * t)
    }
}

private extension CGRect {
    var area: CGFloat { isNull || isEmpty ? 0 : width * height }
}

struct CameraMotionSample: Codable, Equatable, Sendable {
    var time: Double
    // Normalized raw-source correction (bottom-left coordinates).
    var x: Double
    var y: Double
}

struct CameraMotionAnalysis: Codable, Equatable, Sendable {
    var sourceFile: String
    var samples: [CameraMotionSample]
    var strength: Double
    var zoom: Double

    func correction(at time: Double) -> CGPoint {
        guard let first = samples.first, let last = samples.last,
              time >= first.time - 0.025, time <= last.time + 0.025 else { return .zero }
        var low = 0, high = samples.count - 1
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].time < time { low = mid + 1 } else { high = mid }
        }
        let a = samples[max(0, low - 1)], b = samples[low]
        guard b.time - a.time <= 0.3 else { return .zero }
        let t = min(1, max(0, (time - a.time) / max(0.0001, b.time - a.time)))
        return CGPoint(x: (a.x + (b.x - a.x) * t) * strength,
                       y: (a.y + (b.y - a.y) * t) * strength)
    }
}

extension EditProject {
    func compoundMembers(for group: UUID) -> [EditClip] {
        clips.filter { $0.compoundGroupID == group }
    }

    // Grouping cannot include intervening unselected clips or half of another group.
    func compoundSelectionRange(_ ids: Set<UUID>) -> ClosedRange<Int>? {
        let indices = clips.indices.filter { ids.contains(clips[$0].id) }
        guard indices.count >= 2, indices.count == ids.count, let first = indices.first,
              let last = indices.last, last - first + 1 == indices.count else { return nil }
        for index in indices {
            if let group = clips[index].compoundGroupID,
               !compoundMembers(for: group).allSatisfy({ ids.contains($0.id) }) { return nil }
        }
        return first...last
    }

    mutating func groupMainClips(_ ids: Set<UUID>) -> UUID? {
        guard let range = compoundSelectionRange(ids) else { return nil }
        let group = UUID()
        for index in range { clips[index].compoundGroupID = group }
        return group
    }

    mutating func ungroupMainClips(_ group: UUID) {
        for index in clips.indices where clips[index].compoundGroupID == group {
            clips[index].compoundGroupID = nil
        }
    }

    // Inserting or independently moving a member must not leave disconnected groups.
    // Disband invalid runs rather than silently grouping unrelated footage.
    mutating func normalizeCompoundGroups() {
        let groups = Set(clips.compactMap(\.compoundGroupID))
        for group in groups {
            let members = clips.indices.filter { clips[$0].compoundGroupID == group }
            if members.count < 2 || members.last! - members.first! + 1 != members.count {
                ungroupMainClips(group)
            }
        }
    }

    mutating func moveCompoundGroup(_ group: UUID, direction: Int) -> Bool {
        let indices = clips.indices.filter { clips[$0].compoundGroupID == group }
        guard let first = indices.first, let last = indices.last, indices.count >= 2,
              last - first + 1 == indices.count, direction != 0 else { return false }
        let adjacent = direction < 0 ? first - 1 : last + 1
        guard clips.indices.contains(adjacent) else { return false }
        let otherGroup = clips[adjacent].compoundGroupID
        let other = otherGroup.map { id in clips.indices.filter { clips[$0].compoundGroupID == id } } ?? [adjacent]
        guard let otherFirst = other.first, let otherLast = other.last,
              otherLast - otherFirst + 1 == other.count else { return false }
        let affected = min(first, otherFirst)...max(last, otherLast)
        guard !clips[affected].contains(where: { $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true }) else { return false }
        let members = Array(clips[first...last]), others = Array(clips[otherFirst...otherLast])
        clips.replaceSubrange(affected, with: direction < 0 ? members + others : others + members)
        return true
    }
}

// All angle starts correspond to the same synchronized instant. A clip keeps
// the selected angle's source times so the ordinary timeline/render/export
// pipeline can render camera cuts without a second project format.
struct MulticamAngle: Codable, Equatable, Sendable {
    let file: String
    let start: Double
    let end: Double
    let sourceDuration: Double
}

struct MulticamClipSettings: Codable, Equatable, Sendable {
    let id: UUID
    let angles: [MulticamAngle]
    var active: Int

    func switching(_ clip: EditClip, to index: Int) -> EditClip? {
        guard angles.indices.contains(active), angles.indices.contains(index),
              index != active, clip.fileName == angles[active].file,
              clip.subjectMosaic == nil, clip.subjectReframe == nil,
              clip.stabilization == nil, clip.mainMotion?.isEmpty != false,
              clip.interpolationOriginalFile == nil, clip.mainPanRange == nil else { return nil }
        let old = angles[active], next = angles[index]
        let start = next.start + clip.start - old.start
        let end = next.start + clip.end - old.start
        guard start >= next.start - 0.001, end <= next.end + 0.001, end > start else { return nil }
        var result = clip
        result.fileName = next.file
        result.start = max(next.start, start); result.end = min(next.end, end)
        result.sourceStart = next.start; result.sourceDuration = next.end
        result.multicam?.active = index
        return result
    }
}

extension EditClip {
    var canBecomeMulticamAngle: Bool {
        guard !isStillImage, compoundGroupID == nil, multicam == nil, speed == 1,
              duration > 0.3 else { return false }
        var original = EditClip(id: id, fileName: fileName, sourceDuration: sourceDuration,
                                start: start, end: end, speed: speed, stillImage: stillImage)
        original.sourceStart = sourceStart
        return original == self
    }
}
