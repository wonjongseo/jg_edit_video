import Foundation
import CoreMedia
import AVFoundation

// 동일 곡선을 편집 파형과 AVAudioMix에서 사용합니다. 기존 JSON의 nil은 선형입니다.
enum AudioFadeCurve: String, Codable, CaseIterable, Identifiable {
    case linear, easeIn, easeOut, smooth
    var id: String { rawValue }
    var title: String {
        switch self {
        case .linear: return AppString.linear.rawValue
        case .easeIn: return AppString.gentle.rawValue
        case .easeOut: return AppString.faster.rawValue
        case .smooth: return AppString.sCurve.rawValue
        }
    }
    func gain(_ progress: Double) -> Double {
        let t = min(1, max(0, progress.isFinite ? progress : 0))
        switch self {
        case .linear: return t
        case .easeIn: return t * t
        case .easeOut: return 1 - (1-t)*(1-t)
        case .smooth: return t*t*(3-2*t)
        }
    }
}

struct AudioFadeEnvelope: Equatable {
    let incoming: Double
    let outgoing: Double
    let duration: Double
    let inCurve: AudioFadeCurve
    let outCurve: AudioFadeCurve

    init(incoming: Double, outgoing: Double, duration: Double,
         inCurve: AudioFadeCurve = .linear, outCurve: AudioFadeCurve = .linear) {
        let length = max(0, duration.isFinite ? duration : 0)
        let a = min(length, max(0, incoming.isFinite ? incoming : 0))
        let b = min(length, max(0, outgoing.isFinite ? outgoing : 0))
        let factor = a+b > length && a+b > 0 ? length/(a+b) : 1
        self.incoming = a*factor; self.outgoing = b*factor; self.duration = length
        self.inCurve = inCurve; self.outCurve = outCurve
    }
    func gain(at seconds: Double) -> Double {
        let t = min(duration, max(0, seconds.isFinite ? seconds : 0))
        return (incoming > 0 ? inCurve.gain(t/incoming) : 1) *
            (outgoing > 0 ? outCurve.gain((duration-t)/outgoing) : 1)
    }
    // 음량 키/덕킹과 곱해진 곡선도 충분히 촘촘한 선형 램프로 근사합니다.
    var sampleTimes: [Double] {
        var times: [Double] = []
        if incoming > 0 {
            times += (0...64).map { incoming*Double($0)/64 }
        }
        if outgoing > 0 {
            times += (0...64).map { duration-outgoing+outgoing*Double($0)/64 }
        }
        return times
    }
}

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
    var neuralSpeechMode: String? = nil
    var multicamReferenceID: UUID? = nil
    var multicamReferenceAngle: Int? = nil
    // 명시적으로 한 파일로 분리한 병합 오디오의 원본 멤버. 일반 오디오와 구형 JSON은 nil입니다.
    var compoundAudioSourceIDs: [UUID]? = nil
    var compoundAudioGroupID: UUID? = nil
    var compoundAudioGroupMembers: [UUID]? = nil
    var pitchSemitones: Double? = nil
    var noiseReduction: Double? = nil
    var fadeOutDuration: Double? = nil
    var kind: String? = nil
    var volumePoints: [AudioVolumePoint]? = nil
    var balancePoints: [AudioBalancePoint]? = nil
    var muted: Bool? = nil
    var locked: Bool? = nil

    // 기존 프로젝트에서는 클립 ID 자체가 트랙 ID입니다.
    var trackID: UUID? = nil
    // 분리 음원의 시간축에서 원본 영상 시간축으로 되돌릴 때 사용하는 오프셋입니다.
    // 이전 버전의 분리 음원은 nil이며, 실제 오디오 메타데이터에서 추정합니다.
    var originalAudioSourceOffset: Double? = nil
    var fadeInCurve: AudioFadeCurve? = nil
    var fadeOutCurve: AudioFadeCurve? = nil
    var laneID: UUID { trackID ?? id }

    private static let originalLabelPrefix = "original_audio:"
    private static let detachedStorageSuffix = ":detached"
    private static let detachedLabelSuffixes = Set([AppString.detachedSuffix.legacyKey, detachedStorageSuffix]
        + FrameLocalization.supportedLanguages.map { AppString.detachedSuffix.localized(language: $0) })
        .sorted { $0.count > $1.count }

    static func originalLabel(index: Int) -> String { originalLabelPrefix + String(index) }

    static func detachedLabel(_ label: String) -> String { label + detachedStorageSuffix }

    var isLegacyNarration: Bool {
        FrameLocalization.canonicalKey(for: label) == AppString.narration.rawValue
    }

    // 기존 분리 음원의 한국어 조합/이전 번역 접미사와 신규 안정적인 ID를 모두 처리합니다.
    private var originalBaseLabel: String {
        var raw = label
        if kind == "originalDetached",
           let suffix = Self.detachedLabelSuffixes.first(where: { raw.hasSuffix($0) }) {
            raw = String(raw.dropLast(suffix.count))
        }
        return raw
    }

    private var originalIndex: Int? {
        let raw = originalBaseLabel
        if raw.hasPrefix(Self.originalLabelPrefix) {
            return Int(raw.dropFirst(Self.originalLabelPrefix.count))
        }
        // 예전 프로젝트의 정해진 한국어 저장 포맷. 번역 리소스에서 포맷을 읽습니다.
        let parts = AppString.originalVideoAudio.legacyKey.components(separatedBy: "%@")
        guard parts.count == 2, raw.hasPrefix(parts[0]), raw.hasSuffix(parts[1]),
              raw.count >= parts[0].count + parts[1].count else { return nil }
        return Int(raw.dropFirst(parts[0].count).dropLast(parts[1].count))
    }

    func displayLabel(language: String? = nil) -> String {
        let requested = language ?? FrameLocalization.currentLanguage
        if (kind == "music" || kind == "effect"), let entry = AudioCatalog.byFileName[file] {
            return entry.displayTitle(language: requested)
        }
        if kind == "original" || kind == "originalDetached" {
            if let index = originalIndex, index > 0 {
                let title = AppString.originalVideoAudio.format(String(index), language: requested)
                return kind == "originalDetached" ? title + AppString.detachedSuffix.localized(language: requested) : title
            }
            // 사용자 정의/알 수 없는 구버전 라벨은 잃지 않습니다.
            let title = FrameLocalization.text(originalBaseLabel, language: requested)
            return kind == "originalDetached" ? title + AppString.detachedSuffix.localized(language: requested) : title
        }
        let key = FrameLocalization.canonicalKey(for: label)
        if [AppString.p1MulticamReference.rawValue, AppString.p1AINoise.rawValue, AppString.p1SpeechResidual.rawValue, AppString.compoundAudio.rawValue].contains(key) {
            return FrameLocalization.text(key, language: requested)
        }
        if kind == "voice", key == AppString.voiceNarration.rawValue || key == AppString.narration.rawValue {
            return FrameLocalization.text(key, language: requested)
        }
        if kind == "music", key == AppString.backgroundMusic.rawValue {
            return AppString.backgroundMusic.localized(language: requested)
        }
        return label
    }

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

    func balance(at sourceTime: Double) -> Double {
        AudioBalancePoint.value((balancePoints ?? []).filter { $0.sourceTime.isFinite && $0.value.isFinite }.sorted { $0.sourceTime < $1.sourceTime }, at: sourceTime)
    }

    mutating func setBalancePoint(at sourceTime: Double, value: Double) {
        guard sourceTime.isFinite, value.isFinite else { return }
        var points = (balancePoints ?? []).filter { abs($0.sourceTime - sourceTime) > 1.0 / 60 }
        points.append(AudioBalancePoint(sourceTime: sourceTime, value: min(1,max(-1,value))))
        balancePoints = points.sorted { $0.sourceTime < $1.sourceTime }
    }

    // 일반 화면의 마름모는 현재 시각의 음량/밸런스 표식을 함께 다룹니다.
    mutating func toggleTimelineKey(at global: Double, range: AudioEditorRange, frameDuration: Double) {
        guard global.isFinite, global >= range.start, global <= range.end else { return }
        if let key = range.keyframe(at: global, cue: self, frameDuration: frameDuration) {
            volumePoints?.removeAll { abs($0.sourceTime - key) <= 0.000001 }
            balancePoints?.removeAll { abs($0.sourceTime - key) <= 0.000001 }
            if volumePoints?.isEmpty == true { volumePoints = nil }
            if balancePoints?.isEmpty == true { balancePoints = nil }
        } else {
            let source = range.sourceStart + range.sourceLength * range.fraction(at: global)
            let value = volumeMultiplier(at: source)
            guard source.isFinite, value.isFinite else { return }
            var points = volumePoints ?? []
            points.append(AudioVolumePoint(sourceTime: source, value: min(1, max(0, value))))
            volumePoints = points.sorted { $0.sourceTime < $1.sourceTime }
        }
    }

    func fadeEnvelope(for duration: Double) -> AudioFadeEnvelope {
        AudioFadeEnvelope(incoming: fadeInDuration ?? 0, outgoing: fadeOutDuration ?? 0, duration: duration,
                          inCurve: fadeInCurve ?? .linear, outCurve: fadeOutCurve ?? .linear)
    }

    func fadeDurations(for duration: Double) -> (Double, Double) {
        let envelope = fadeEnvelope(for: duration)
        return (envelope.incoming, envelope.outgoing)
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
        left.fadeOutDuration = nil; left.fadeOutCurve = nil
        var right = self
        right.trackID = laneID
        right.id = UUID()
        right.start = time
        right.sourceStart += offset
        right.length = originalLength - offset
        right.fadeInDuration = nil; right.fadeInCurve = nil
        return (left, right)
    }
}

// 오디오의 시간 구간은 영상에서 파생하고 음량 조절 정보만 따로 저장합니다.
struct LinkedOriginalAudioSettings: Codable, Equatable {
    var fadeInDuration: Double?
    var fadeOutDuration: Double?
    var fadeInCurve: AudioFadeCurve?
    var fadeOutCurve: AudioFadeCurve?
    var volumePoints: [AudioVolumePoint]?
    var balancePoints: [AudioBalancePoint]?
    var muted: Bool?
    var locked: Bool?

    init(cue: AudioCue) {
        fadeInDuration = cue.fadeInDuration
        fadeOutDuration = cue.fadeOutDuration
        fadeInCurve = cue.fadeInCurve; fadeOutCurve = cue.fadeOutCurve
        volumePoints = cue.volumePoints
        balancePoints = cue.balancePoints
        muted = cue.muted == true ? true : nil
        locked = cue.locked == true ? true : nil
    }

    var isEmpty: Bool {
        fadeInDuration == nil && fadeOutDuration == nil && fadeInCurve == nil && fadeOutCurve == nil && volumePoints?.isEmpty != false && balancePoints?.isEmpty != false &&
        muted != true && locked != true
    }

    func apply(to cue: inout AudioCue) {
        cue.fadeInDuration = fadeInDuration
        cue.fadeOutDuration = fadeOutDuration
        cue.fadeInCurve = fadeInCurve; cue.fadeOutCurve = fadeOutCurve
        cue.volumePoints = volumePoints
        cue.balancePoints = balancePoints
        cue.muted = muted
        cue.locked = locked
    }
}

struct AudioVolumePoint: Codable, Equatable {
    var sourceTime: Double
    var value: Double
}


struct AudioBalancePoint: Codable, Equatable, Sendable {
    var sourceTime: Double
    var value: Double

    // Callers that render many samples sort once before evaluation.
    static func value(_ points: [Self], at time: Double) -> Double {
        guard time.isFinite, let first = points.first, let last = points.last else { return 0 }
        func bound(_ x: Double) -> Double { min(1, max(-1, x.isFinite ? x : 0)) }
        if time <= first.sourceTime { return bound(first.value) }
        if time >= last.sourceTime { return bound(last.value) }
        var low = 0, high = points.count - 1
        while high-low > 1 {
            let mid = (low+high)/2
            if points[mid].sourceTime <= time { low = mid } else { high = mid }
        }
        let a = points[low], b = points[high]
        let f = (time-a.sourceTime)/max(0.000001,b.sourceTime-a.sourceTime)
        return bound(a.value+(b.value-a.value)*f)
    }

    static func gains(_ balance: Double) -> (Float, Float) {
        let value = min(1,max(-1,balance.isFinite ? balance : 0))
        return (Float(1-max(0,value)), Float(1+min(0,value)))
    }
}

// 연속 PCM 표본은 같은 두 키 사이에 있으므로 매 샘플 이진 검색을 반복하지 않습니다.
struct AudioBalanceSampler {
    let points: [AudioBalancePoint] // 시간 오름차순
    private var index = 0
    init(points: [AudioBalancePoint]) { self.points = points }

    mutating func value(at time: Double) -> Double {
        guard time.isFinite, let first = points.first, let last = points.last else { return 0 }
        func bound(_ value: Double) -> Double { min(1,max(-1,value.isFinite ? value : 0)) }
        if time <= first.sourceTime { index = 0; return bound(first.value) }
        if time >= last.sourceTime { index = max(0,points.count-2); return bound(last.value) }
        if index >= points.count-1 || time < points[index].sourceTime { index = 0 }
        while index+1 < points.count-1, points[index+1].sourceTime <= time { index += 1 }
        let a = points[index], b = points[index+1]
        let f = (time-a.sourceTime)/max(0.000001,b.sourceTime-a.sourceTime)
        return bound(a.value+(b.value-a.value)*f)
    }
}
