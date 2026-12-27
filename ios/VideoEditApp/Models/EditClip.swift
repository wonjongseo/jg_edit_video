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

struct PhotoLibraryVideoSource: Codable, Equatable {
    let localIdentifier: String
    let deviceIdentifier: String
}

enum PhotoOriginalExportPolicy {
    static func identifiers(project: EditProject, library: [EditProject], device: String) -> [String] {
        let clips = project.clips + (project.videoLayers ?? []).map(\.clip)
        let protected = library.filter { $0.id != project.id }.flatMap {
            $0.clips + ($0.videoLayers ?? []).map(\.clip)
        }.compactMap(\.photoLibrarySource).filter { $0.deviceIdentifier == device }
        let blocked = Set(protected.map(\.localIdentifier))
        return Array(Set(clips.compactMap { clip -> String? in
            guard !clip.isStillImage, clip.multicam == nil,
                  let source = clip.photoLibrarySource, source.deviceIdentifier == device,
                  !blocked.contains(source.localIdentifier) else { return nil }
            return source.localIdentifier
        })).sorted()
    }
}

struct EditClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var fileName: String
    // A Photos identifier is only actionable on the device that originally imported it.
    var photoLibrarySource: PhotoLibraryVideoSource? = nil
    // Optional for projects created before split provenance was recorded.
    var splitFragment: Bool? = nil
    var suppressOriginalDeletionForFragment: Bool {
        splitFragment == true || start > (sourceStart ?? 0) + 0.001 || end < sourceDuration - 0.001 || (sourceStart ?? 0) > 0.001
    }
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
    // 복합 클립 전체 합성에만 적용하는 설정. Undo/백업 구형 JSON과 호환되는 선택 필드.
    var compoundAppearance: CompoundAppearance? = nil
    var compoundPlaybackRate: Double? = nil
    var compoundAudioGain: Double? = nil
    var compoundAudioMuted: Bool? = nil

    var groupRate: Double { compoundPlaybackRate ?? 1 }
    var groupGain: Double { compoundAudioGain ?? 1 }
    var hasCompoundAdjustments: Bool { compoundAppearance?.isEmpty == false || groupRate != 1 || groupGain != 1 || compoundAudioMuted == true }

    // Keep the editor's source-volume values independent from the group fader.
    func applyingCompoundGain(to original: AudioCue) -> AudioCue {
        var cue = original
        let gain = min(1, max(0, groupGain))
        cue.volume *= Float(gain)
        if compoundAudioMuted == true { cue.muted = true }
        return cue
    }

    mutating func bakeCompoundGain() {
        if originalAudioDetached != true, !isStillImage, groupGain != 1 {
            let gain = groupGain
            volume = (volume ?? 1) * Float(gain)
        }
        if originalAudioDetached != true, !isStillImage, compoundAudioMuted == true {
            var cue = AudioCue(file: fileName, label: "", start: 0)
            originalAudioSettings?.apply(to: &cue)
            cue.muted = true
            originalAudioSettings = LinkedOriginalAudioSettings(cue: cue)
        }
        compoundAudioGain = nil
        compoundAudioMuted = nil
        compoundPlaybackRate = nil
    }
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
    // 구형 분석의 빈 상자는 여전히 미확인(전체 보호)으로 읽는다.
    var verifiedEmpty: Bool? = nil
    var discontinuity: Bool? = nil
    // 유효 얼굴 일부와 불완전한 관측을 동시에 보존합니다.
    var incomplete: Bool? = nil
    var estimated: Bool? = nil
    var sceneCut: Bool? = nil
}

struct SubjectMotionAnalysis: Codable, Equatable, Sendable {
    var sourceFile: String
    var samples: [SubjectMotionSample]
    var strength: Double
    var padding: Double
    var blur: Bool
    // 수동 구도는 원본시간의 전체 키프레임 경로이며 자동 추적은 삭제하지 않는다.
    var centerKeys: [MotionPoint]? = nil
    // 개별 대상의 스타일·원본 시간 및 독립 추적. 구형 저장은 nil.
    var mosaicTracks: MosaicTrackSet? = nil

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
        if let mosaicTracks {
            let coverage = mosaicTracks.coverage(at:time)
            return coverage.uncertain ? nil : coverage.regions.map(\.box)
        }
        guard let (a, b) = neighbors(at: time) else { return nil }
        return Self.privacyBoxes(between: a, and: b)
    }

    private static func privacyBoxes(between a: SubjectMotionSample, and b: SubjectMotionSample) -> [CGRect]? {
        guard a.incomplete != true,b.incomplete != true,b.time - a.time <= 0.2,
              !(b.discontinuity == true && b.time > a.time) else { return nil }
        if a.boxes.isEmpty, b.boxes.isEmpty, a.verifiedEmpty == true, b.verifiedEmpty == true { return [] }
        guard !a.boxes.isEmpty, !b.boxes.isEmpty, a.boxes.count == b.boxes.count else { return nil }
        if a.boxes.count == 1 { return [a.boxes[0].union(b.boxes[0])] }
        guard a.boxes.allSatisfy({ box in b.boxes.contains { box.intersects($0) } }),
              b.boxes.allSatisfy({ box in a.boxes.contains { box.intersects($0) } }) else { return nil }
        return a.boxes.map { box in
            let candidate = b.boxes.max { left, right in
                box.intersection(left).area < box.intersection(right).area
            }
            // Conservative sweep for matched subjects; never drop unmatched detections.
            return candidate.map { box.intersects($0) ? box.union($0) : box } ?? box
        } + b.boxes
    }

    // 재분석 시작 전에는 확인된 이전 샘플을 보존하고 새 구간만 교체한다.
    func replacingTail(with updated: Self, from time: Double) -> Self {
        guard updated.sourceFile == sourceFile, time.isFinite else { return self }
        var next = updated
        next.samples = samples.filter { $0.time < time - 0.000001 } + updated.samples
        next.strength = strength
        next.padding = padding
        next.centerKeys = centerKeys
        return next
    }

    func reviewGaps(in range: ClosedRange<Double>) -> [ClosedRange<Double>] {
        guard range.lowerBound.isFinite, range.upperBound.isFinite else { return [] }
        if let mosaicTracks { return mosaicTracks.unreviewedGaps.compactMap { span in
            let a = max(range.lowerBound,span.start), b = min(range.upperBound,span.end)
            return a <= b ? a...b : nil
        } }
        var gaps: [ClosedRange<Double>] = []
        func append(_ lower: Double, _ upper: Double) {
            let a = max(range.lowerBound, lower), b = min(range.upperBound, upper)
            guard a <= b else { return }
            if let last = gaps.last, a <= last.upperBound + 0.001 {
                gaps[gaps.count - 1] = last.lowerBound...max(b, last.upperBound)
            } else { gaps.append(a...b) }
        }
        guard let first = samples.first, let last = samples.last else { return [range] }
        if samples.count == 1 && first.boxes.isEmpty && first.verifiedEmpty != true { return [range] }
        if first.time > range.lowerBound { append(range.lowerBound, first.time) }
        for (a,b) in zip(samples, samples.dropFirst()) {
            if Self.privacyBoxes(between: a, and: b) == nil { append(a.time,b.time) }
        }
        if last.time < range.upperBound { append(last.time,range.upperBound) }
        return gaps
    }

    mutating func setCenterKey(at time: Double, point: CGPoint) {
        guard time.isFinite, point.x.isFinite, point.y.isFinite else { return }
        var keys = centerKeys ?? []
        let easing=keys.first { abs($0.time-time)<0.000001 }?.easing ?? "linear"
        keys.removeAll { abs($0.time-time) < 0.000001 }
        keys.append(MotionPoint(time: time, x: min(1,max(0,point.x)), y: min(1,max(0,point.y)), easing: easing))
        centerKeys = keys.sorted { $0.time < $1.time }
    }

    func center(at time: Double) -> CGPoint? {
        if centerKeys?.isEmpty == false {
            return MotionPoint.position(centerKeys, at: time, fallback: CGPoint(x:0.5,y:0.5))
        }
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

// 좌하/우하/우상/좌상 순서의 원본 정규화 변위와 행별 곡률.
// 원근/롤링셔터는 관측 가능한 영상 운동으로 추정하며 센서 readout을 가정하지 않는다.
struct CameraWarp: Codable, Equatable, Sendable {
    var corners: [CGPoint] = Array(repeating: .zero,count:4)
    var row = CGPoint.zero
    static let zero = CameraWarp()

    private func corner(_ index: Int) -> CGPoint {
        guard corners.indices.contains(index), corners[index].x.isFinite, corners[index].y.isFinite else { return .zero }
        return corners[index]
    }

    func adding(_ other: Self, factor: Double = 1) -> Self {
        let values = (0..<4).map { index in
            let a = corner(index), b = other.corner(index)
            return CGPoint(x:a.x+b.x*factor,y:a.y+b.y*factor)
        }
        return Self(corners: values,row: CGPoint(x:row.x+other.row.x*factor,y:row.y+other.row.y*factor))
    }

    func scaled(_ factor: Double) -> Self { Self.zero.adding(self,factor:factor) }

    func limited(_ limit: Double = 0.045) -> Self {
        func clamp(_ v: CGFloat) -> CGFloat { v.isFinite ? min(limit,max(-limit,v)) : 0 }
        return Self(corners:(0..<4).map { CGPoint(x:clamp(corner($0).x),y:clamp(corner($0).y)) },
                    row:CGPoint(x:clamp(row.x),y:clamp(row.y)))
    }

    var magnitude: Double {
        max(abs(row.x),abs(row.y),(0..<4).reduce(0.0) { max($0,abs(corner($1).x),abs(corner($1).y)) })
    }

    // 모든 모서리가 원래 영역 바깥에 있도록 확대 후 투영한다.
    var targetCorners: [CGPoint] {
        let amount = magnitude
        let scale = 1 + 4*amount
        let base = [CGPoint(x:0,y:0),CGPoint(x:1,y:0),CGPoint(x:1,y:1),CGPoint(x:0,y:1)]
        return base.enumerated().map { index,p in
            let delta = corner(index)
            return CGPoint(x:(p.x-0.5)*scale+0.5+delta.x,y:(p.y-0.5)*scale+0.5+delta.y)
        }
    }

    func mapped(_ source: CGPoint) -> CGPoint {
        let u = source.x, v = source.y
        let factor = 1 - pow(2*min(1,max(0,v))-1,2)
        let x = u + row.x*factor, y = v + row.y*factor
        let p = targetCorners
        let dx1 = p[1].x-p[2].x, dx2 = p[3].x-p[2].x
        let dy1 = p[1].y-p[2].y, dy2 = p[3].y-p[2].y
        let dx3 = p[0].x-p[1].x+p[2].x-p[3].x, dy3 = p[0].y-p[1].y+p[2].y-p[3].y
        let det = dx1*dy2-dx2*dy1
        guard abs(det) > 1e-9 else { return source }
        let g = (dx3*dy2-dx2*dy3)/det, h = (dx1*dy3-dx3*dy1)/det
        let denominator = g*x+h*y+1
        guard denominator.isFinite, abs(denominator)>1e-6 else { return source }
        let a = p[1].x-p[0].x+g*p[1].x, b = p[3].x-p[0].x+h*p[3].x
        let d = p[1].y-p[0].y+g*p[1].y, e = p[3].y-p[0].y+h*p[3].y
        return CGPoint(x:(a*x+b*y+p[0].x)/denominator,y:(d*x+e*y+p[0].y)/denominator)
    }
}

struct CameraMotionSample: Codable, Equatable, Sendable {
    var time: Double
    // Normalized raw-source correction (bottom-left coordinates).
    var x: Double
    var y: Double
    // Optional for older projects. Radians in raw source coordinates.
    var rotation: Double? = nil
    var shape: CameraWarp? = nil
}

struct CameraMotionAnalysis: Codable, Equatable, Sendable {
    var sourceFile: String
    var samples: [CameraMotionSample]
    var strength: Double
    var zoom: Double
    var enabled: Bool? = nil
    var perspectiveEnabled: Bool? = nil
    var rollingShutterEnabled: Bool? = nil

    private func interpolated(at time: Double) -> CameraMotionSample? {
        guard let first = samples.first, let last = samples.last,
              time.isFinite, time >= first.time - 0.025, time <= last.time + 0.025 else { return nil }
        var low = 0, high = samples.count - 1
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].time < time { low = mid + 1 } else { high = mid }
        }
        let a = samples[max(0, low - 1)], b = samples[low]
        guard b.time - a.time <= 0.3 else { return nil }
        let t = min(1, max(0, (time - a.time) / max(0.0001, b.time - a.time)))
        return CameraMotionSample(time: time, x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t,
                                  rotation: (a.rotation ?? 0) + ((b.rotation ?? 0) - (a.rotation ?? 0)) * t,
                                  shape: (a.shape ?? .zero).scaled(1-t).adding(b.shape ?? .zero,factor:t))
    }

    func correction(at time: Double) -> CGPoint {
        guard let sample = interpolated(at: time) else { return .zero }
        return CGPoint(x: sample.x * strength, y: sample.y * strength)
    }

    func rotation(at time: Double) -> Double {
        min(0.08, max(-0.08, (interpolated(at: time)?.rotation ?? 0) * strength))
    }
    func warp(at time: Double) -> CameraWarp? {
        guard enabled != false, strength > 0, let sample = interpolated(at: time), var shape = sample.shape else { return nil }
        shape = shape.scaled(strength).limited()
        if perspectiveEnabled == false { shape.corners = CameraWarp.zero.corners }
        if rollingShutterEnabled == false { shape.row = .zero }
        return shape.magnitude > 0.00001 ? shape : nil
    }
}

// 그룹 내 시간은 0...1의 정규화 좌표로 저장한다. 이동/복제/자르기 시
// 내부 미디어 소스 시간에 종속되지 않고 그룹 전체의 애니메이션을 유지한다.
struct CompoundAppearance: Codable, Equatable {
    var effect: String? = nil
    var intensity: Double = 1
    var camcorder: CamcorderVHSSettings? = nil
    var motion = VisualMotionTracks()
    var baseMotion: VisualMotionValue? = nil
    var panRange: VisualPanRange? = nil
    var motionWindowStart: Double? = nil
    var motionWindowEnd: Double? = nil
    var effectWindowStart: Double? = nil
    var effectWindowEnd: Double? = nil

    private func window(_ start: Double?, _ end: Double?) -> ClosedRange<Double> {
        guard let start, let end, start.isFinite, end.isFinite,
              start >= 0, end <= 1, start < end else { return 0...1 }
        return start...end
    }
    var motionWindow: ClosedRange<Double> { window(motionWindowStart, motionWindowEnd) }
    var effectWindow: ClosedRange<Double> { window(effectWindowStart, effectWindowEnd) }

    func portion(_ from: Double, _ to: Double) -> Self {
        var result = self
        let m = motionWindow, e = effectWindow
        result.motionWindowStart = m.lowerBound + (m.upperBound-m.lowerBound)*from
        result.motionWindowEnd = m.lowerBound + (m.upperBound-m.lowerBound)*to
        result.effectWindowStart = e.lowerBound + (e.upperBound-e.lowerBound)*from
        result.effectWindowEnd = e.lowerBound + (e.upperBound-e.lowerBound)*to
        return result
    }

    var isEmpty: Bool { effect == nil && motion.isEmpty && (baseMotion ?? VisualMotionValue()) == VisualMotionValue() }

    func value(at progress: Double) -> VisualMotionValue {
        let window = motionWindow
        return motion.value(at: window.lowerBound + (window.upperBound-window.lowerBound)*min(1,max(0,progress)), fallback: baseMotion ?? VisualMotionValue())
    }

    mutating func addKey(at progress: Double, value: VisualMotionValue, easing: String) {
        guard progress.isFinite, (0...1).contains(progress) else { return }
        motion.add(at: progress, value: value, anchor: 0, fallback: baseMotion ?? VisualMotionValue())
        motion.setEasing(easing, at: progress)
    }

    mutating func removeKey(at progress: Double) {
        for channel in VisualMotionChannel.allCases {
            motion[channel] = motion[channel]?.filter { abs($0.time-progress) > 0.000001 }
        }
    }
}

struct CompoundRenderSpan {
    let id: UUID
    let start: Double
    let duration: Double
    let appearance: CompoundAppearance

    func progress(at time: Double) -> Double { min(1,max(0,(time-start)/max(0.001,duration))) }

    static func make(_ clips: [EditClip]) -> [UUID: Self] {
        var spans: [UUID: Self] = [:], cursor = 0.0
        for clip in clips {
            if let id = clip.compoundGroupID {
                let style = clip.compoundAppearance ?? CompoundAppearance()
                if let current = spans[id] {
                    spans[id] = Self(id: id, start: current.start, duration: cursor + clip.duration - current.start, appearance: current.appearance)
                } else {
                    spans[id] = Self(id: id, start: cursor, duration: clip.duration, appearance: style)
                }
            }
            cursor += clip.duration
        }
        return spans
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
            // 서로 다른 그룹의 합성 설정을 묵시적으로 없애지 않는다.
            if clips[index].compoundAppearance?.isEmpty == false { return nil }
        }
        return first...last
    }

    mutating func groupMainClips(_ ids: Set<UUID>) -> UUID? {
        guard let range = compoundSelectionRange(ids) else { return nil }
        let group = UUID()
        for index in range {
            clips[index].bakeCompoundGain()
            clips[index].compoundGroupID = group; clips[index].compoundAppearance = nil
        }
        return group
    }

    mutating func ungroupMainClips(_ group: UUID) {
        for index in clips.indices where clips[index].compoundGroupID == group {
            clips[index].bakeCompoundGain()
            clips[index].compoundGroupID = nil; clips[index].compoundAppearance = nil
        }
    }

    // Inserting or independently moving a member must not leave disconnected groups.
    // Disband invalid runs rather than silently grouping unrelated footage.
    mutating func normalizeCompoundGroups() {
        let groups = Set(clips.compactMap(\.compoundGroupID))
        for group in groups {
            let members = clips.indices.filter { clips[$0].compoundGroupID == group }
            if members.last! - members.first! + 1 != members.count ||
               (members.count < 2 && !clips[members[0]].hasCompoundAdjustments) {
                ungroupMainClips(group)
            } else {
                let style = members.compactMap { clips[$0].compoundAppearance }.first
                let rate = clips[members[0]].compoundPlaybackRate
                let gain = clips[members[0]].compoundAudioGain
                let muted = clips[members[0]].compoundAudioMuted
                for index in members {
                    clips[index].compoundAppearance = style?.isEmpty == false ? style : nil
                    clips[index].compoundPlaybackRate = rate
                    clips[index].compoundAudioGain = gain
                    clips[index].compoundAudioMuted = muted
                }
            }
        }
    }

    mutating func setCompoundAppearance(_ group: UUID, appearance: CompoundAppearance) -> Bool {
        let indices = clips.indices.filter { clips[$0].compoundGroupID == group }
        guard let first = indices.first, let last = indices.last, last-first+1 == indices.count else { return false }
        let style = appearance.isEmpty ? nil : appearance
        guard indices.contains(where: { clips[$0].compoundAppearance != style }) else { return false }
        for index in indices { clips[index].compoundAppearance = style }
        normalizeCompoundGroups()
        return true
    }

    func compoundRateRange(_ group: UUID) -> ClosedRange<Double>? {
        let members = compoundMembers(for: group)
        guard let first = members.first, first.groupRate.isFinite, first.groupRate > 0 else { return nil }
        let rates = members.map { min(10, max(0.25, $0.speed)) / first.groupRate }
        guard let fastest = rates.max(), let slowest = rates.min() else { return nil }
        let lower = max(0.25, 0.25 / slowest), upper = min(10, 10 / fastest)
        return lower <= upper ? lower...upper : nil
    }

    func canAdjustCompound(_ group: UUID) -> Bool {
        let members = compoundMembers(for: group)
        return !members.isEmpty && !members.contains {
            $0.originalAudioDetached != true && $0.originalAudioSettings?.locked == true
        }
    }

    mutating func setCompoundRate(_ group: UUID, rate: Double) -> Bool {
        guard canAdjustCompound(group), rate.isFinite, let range = compoundRateRange(group),
              range.contains(rate) else { return false }
        let indices = clips.indices.filter { clips[$0].compoundGroupID == group }
        guard let last = indices.last, let first = indices.first,
              last-first+1 == indices.count else { return false }
        let original = clips[first].groupRate
        guard abs(rate-original) > 0.000001 else { return false }
        let boundary = clips.prefix(last+1).reduce(0.0) { $0+$1.duration }
        let duration = indices.reduce(0.0) { $0+clips[$1].duration }
        for index in indices {
            var draft = MainClipSpeedDraft(clip: clips[index])
            draft.selectRate(clips[index].speed * rate / original)
            clips[index] = draft.renderedClip()
            clips[index].compoundPlaybackRate = rate == 1 ? nil : rate
        }
        let updated = indices.reduce(0.0) { $0+clips[$1].duration }
        shiftLayers(startingAt: boundary, by: updated-duration)
        return true
    }

    mutating func setCompoundGain(_ group: UUID, gain: Double) -> Bool {
        guard canAdjustCompound(group), gain.isFinite, (0...1).contains(gain) else { return false }
        let indices = clips.indices.filter { clips[$0].compoundGroupID == group }
        guard indices.contains(where: { abs(clips[$0].groupGain-gain) > 0.000001 }) else { return false }
        for index in indices { clips[index].compoundAudioGain = gain == 1 ? nil : gain }
        return true
    }

    // Split at a member boundary or inside a source without resetting the group animation.
    mutating func splitCompoundGroup(_ group: UUID, at time: Double) -> UUID? {
        guard canAdjustCompound(group), time.isFinite else { return nil }
        let indices = clips.indices.filter { clips[$0].compoundGroupID == group }
        guard let first = indices.first, let last = indices.last, last-first+1 == indices.count else { return nil }
        let total = indices.reduce(0.0) { $0 + clips[$1].duration }
        guard time >= 0.1, total-time >= 0.1 else { return nil }
        let rightGroup = UUID(), fraction = time/total
        var pieces: [EditClip] = [], rightID: UUID?, cursor = 0.0
        for index in indices {
            let clip = clips[index], local = time-cursor
            func append(_ source: EditClip, right: Bool) {
                var piece = source
                piece.compoundGroupID = right ? rightGroup : group
                piece.compoundAppearance = clip.compoundAppearance?.portion(right ? fraction : 0, right ? 1 : fraction)
                pieces.append(piece)
                if right && rightID == nil { rightID = piece.id }
            }
            if local <= 0.000001 { append(clip, right: true) }
            else if local >= clip.duration-0.000001 { append(clip, right: false) }
            else {
                guard local >= 0.04, clip.duration-local >= 0.04 else { return nil }
                append(DerivedClipEdit.slice(clip, from: 0, to: local, id: clip.id), right: false)
                append(DerivedClipEdit.slice(clip, from: local, to: clip.duration, id: UUID()), right: true)
            }
            cursor += clip.duration
        }
        guard let rightID else { return nil }
        clips.replaceSubrange(first...last, with: pieces)
        normalizeCompoundGroups()
        return rightID
    }

    // Trim the compound as one timeline interval while retaining child source/effect time.
    mutating func trimCompoundGroup(_ group: UUID, keeping range: ClosedRange<Double>,
                                    audioSourceEnds: [String: Double] = [:], audioSourceStarts: [String: Double] = [:]) -> Bool {
        let indices = clips.indices.filter { clips[$0].compoundGroupID == group }
        guard let first = indices.first, let last = indices.last,
              last-first+1 == indices.count, range.lowerBound.isFinite, range.upperBound.isFinite,
              !indices.contains(where: { clips[$0].originalAudioDetached != true && clips[$0].originalAudioSettings?.locked == true }) else { return false }
        let members = Array(clips[first...last])
        let total = members.reduce(0.0) { $0 + $1.duration }
        let lower = max(0, range.lowerBound), upper = min(total, range.upperBound)
        guard upper-lower >= 0.099, lower > 0.001 || upper < total-0.001 else { return false }
        var next: [EditClip] = []
        var cursor = 0.0
        for clip in members {
            let a = max(0, lower-cursor), b = min(clip.duration, upper-cursor)
            if b>a {
                if a <= 0.000001, b >= clip.duration-0.000001 {
                    next.append(clip)
                } else {
                    guard b-a >= 0.04 else { return false }
                    next.append(DerivedClipEdit.slice(clip, from: a, to: b, id: clip.id))
                }
            }
            cursor += clip.duration
        }
        guard !next.isEmpty else { return false }
        let start = clips.prefix(first).reduce(0.0) { $0 + $1.duration }
        // Tail then head retains original layer times for each ripple operation.
        if upper < total { shiftLayers(afterRemoving: (start+upper)..<(start+total), audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts) }
        if lower > 0 { shiftLayers(afterRemoving: start..<(start+lower), audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts) }
        clips.replaceSubrange(first...last, with: next)
        for index in clips.indices {
            if let target = clips[index].transitionTarget,
               index+1 >= clips.count || clips[index+1].id != target {
                clips[index].transitionOut = nil; clips[index].transitionTarget = nil
                clips[index].transitionDuration = nil; clips[index].transitionBefore = nil; clips[index].transitionAfter = nil
            }
        }
        normalizeCompoundGroups()
        return true
    }

    mutating func moveCompoundGroup(_ group: UUID, direction: Int) -> Bool {
        let indices = clips.indices.filter { clips[$0].compoundGroupID == group }
        guard let first = indices.first, let last = indices.last,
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

// 멀티캠 분석 결과는 실제 공통 원본 시간 구간만 사용하며 적용 전에는 프로젝트를 바꾸지 않습니다.
struct MulticamCreationPlan: Equatable {
    let angles: [MulticamAngle]
    let duration: Double

    static func make(clips: [EditClip], offsets: [Double]) -> Self? {
        guard (2...4).contains(clips.count), clips.count == offsets.count,
              Set(clips.map(\.fileName)).count == clips.count,
              clips.allSatisfy(\.canBecomeMulticamAngle), offsets.first == 0,
              offsets.allSatisfy({ $0.isFinite && abs($0) <= 30 }) else { return nil }
        let sharedStart = max(0, -(offsets.min() ?? 0))
        let length = zip(clips, offsets).map { $0.0.end - ($0.0.start + sharedStart + $0.1) }.min() ?? 0
        guard length.isFinite, length >= 0.3 else { return nil }
        let angles = zip(clips, offsets).map { clip, offset in
            let start = clip.start + sharedStart + offset
            return MulticamAngle(file: clip.fileName, start: start, end: start + length, sourceDuration: clip.sourceDuration)
        }
        return Self(angles: angles, duration: length)
    }
}

extension EditProject {
    func multicamSelectionIssue(_ ids: Set<UUID>) -> AppString? {
        guard let range = compoundSelectionRange(ids), (2...4).contains(range.count) else { return .multicamSelectTwoFour }
        let selected = Array(clips[range])
        guard Set(selected.map(\.fileName)).count == selected.count else { return .multicamSameSource }
        guard selected.allSatisfy(\.canBecomeMulticamAngle) else { return .multicamUneditedSources }
        return nil
    }
}

// 접힌 병합 클립의 편집 범위. 외부 UI는 멤버를 선택하지 않고 이 시간축을 사용합니다.
struct CompoundEditScope: Equatable {
    let group: UUID
    let members: [EditClip]

    struct Segment: Equatable {
        let clip: EditClip
        let offset: Double
        var end: Double { offset + clip.duration }
        var rate: Double { min(10, max(0.25, clip.speed)) }
        func sourceTime(_ local: Double) -> Double { clip.start + (local-offset)*rate }
        func localTime(_ source: Double) -> Double { offset + (source-clip.start)/rate }
    }

    var segments: [Segment] {
        var offset = 0.0
        return members.map { clip in
            defer { offset += clip.duration }
            return Segment(clip: clip, offset: offset)
        }
    }
    var duration: Double { members.reduce(0) { $0 + $1.duration } }
    func segment(at time: Double) -> Segment? {
        guard time.isFinite, time >= 0, time <= duration else { return nil }
        return segments.first { time < $0.end } ?? segments.last
    }
    // 하나의 연속 곡선을 각 원본 PTS에 투영합니다. 멤버마다 곡선을 재시작하지 않습니다.
    func curveSegments(_ curve: SpeedCurve, for segment: Segment) -> [SpeedCurve.Segment] {
        var cursor = 0.0
        return curve.segments(from: 0, to: duration).compactMap { part in
            let a = max(part.sourceStart, segment.offset), b = min(part.sourceEnd, segment.end)
            guard b > a else { return nil }
            let value = SpeedCurve.Segment(sourceStart: segment.sourceTime(a), sourceEnd: segment.sourceTime(b),
                rate: part.rate * segment.rate, outputStart: cursor)
            cursor += value.length
            return value
        }
    }

    // 옵션/그래프는 실제 그룹 시간으로 표시하며 이 값은 파일을 읽는 데 사용하지 않습니다.
    var displayClip: EditClip {
        var clip = members[0]
        clip.start = 0; clip.end = duration; clip.sourceStart = nil; clip.sourceDuration = duration
        clip.speed = 1; clip.stillImage = false
        return clip
    }
}

extension EditProject {
    func compoundEditScope(_ group: UUID) -> CompoundEditScope? {
        let indices = clips.indices.filter { clips[$0].compoundGroupID == group }
        guard let first = indices.first, let last = indices.last, last-first+1 == indices.count,
              indices.allSatisfy({ clips[$0].duration.isFinite && clips[$0].duration > 0 }) else { return nil }
        return CompoundEditScope(group: group, members: Array(clips[first...last]))
    }

    // 모든 원본이 그대로 존재하는 상태에서만 일괄 변경합니다. 한 멤버만 커밋하지 않습니다.
    mutating func editCompound(_ scope: CompoundEditScope, change: (inout EditClip) -> Void) -> Bool {
        guard compoundEditScope(scope.group) == scope else { return false }
        var changed = false
        for index in clips.indices where clips[index].compoundGroupID == scope.group {
            let original = clips[index]
            change(&clips[index])
            changed = changed || clips[index] != original
        }
        return changed
    }

    // 파생 영상은 모든 구간 처리 후 한 번에 교체하고 뒤쪽 레이어만 리플합니다.
    mutating func replaceCompound(_ scope: CompoundEditScope, with replacements: [EditClip]) -> Bool {
        guard compoundEditScope(scope.group) == scope, canAdjustCompound(scope.group),
              !replacements.isEmpty, Set(replacements.map(\.id)).count == replacements.count,
              replacements.allSatisfy({ $0.duration.isFinite && $0.duration > 0.02 && $0.compoundGroupID == scope.group }),
              let first = clips.firstIndex(of: scope.members[0]) else { return false }
        let last = first + scope.members.count - 1
        let outsideIDs = Set(clips.prefix(first).map(\.id) + clips.suffix(from:last+1).map(\.id))
        guard replacements.allSatisfy({ !outsideIDs.contains($0.id) }) else { return false }
        let boundary = clips.prefix(last+1).reduce(0.0) { $0 + $1.duration }
        let newDuration = replacements.reduce(0.0) { $0 + $1.duration }
        clips.replaceSubrange(first...last, with: replacements)
        // 외부 인접 전환의 대상이 바뀌면 정확한 새 경계로 연결합니다.
        if first > 0, clips[first-1].transitionTarget == scope.members.first?.id {
            clips[first-1].transitionTarget = replacements.first?.id
        }
        for index in clips.indices where clips[index].transitionTarget != nil {
            if index+1 >= clips.count || clips[index].transitionTarget != clips[index+1].id {
                clips[index].transitionOut = nil; clips[index].transitionTarget = nil
                clips[index].transitionDuration = nil; clips[index].transitionBefore = nil; clips[index].transitionAfter = nil
            }
        }
        shiftLayers(startingAt: boundary, by: newDuration-scope.duration)
        normalizeCompoundGroups()
        return true
    }
}
