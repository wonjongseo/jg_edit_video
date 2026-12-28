import Foundation
import CoreMedia
import AVFoundation

// 기기별 표시 설정입니다. 프로젝트의 편집 값·오디오 분석·내보내기는 변경하지 않습니다.
enum TimelineWaveformDisplay {
    static let preferenceKey = "editor.waveformDisplayEnabled"
    static let defaultEnabled = false
}

// 타임라인 이동 시 길이는 유지하고 프로젝트 범위를 벗어나지 않습니다.
// 합성 결과가 달라질 수 있는 경계는 미리보기에서도 보존합니다.
enum PreviewClipOptimizer {
    static func coalesced(_ clips: [EditClip]) -> [EditClip] {
        clips.reduce(into: []) { result, clip in
            if let previous = result.last,
               !(result.count > 1 && result[result.count - 2].transitionOut != nil && result[result.count - 2].transitionTarget == previous.id),
               previous.fileName == clip.fileName,
               previous.isStillImage == clip.isStillImage,
               previous.end == clip.start,
               previous.speed == clip.speed,
               previous.transitionOut == nil, clip.transitionOut == nil,
               previous.visualEffect == nil, clip.visualEffect == nil,
               previous.mainMotion?.isEmpty != false, clip.mainMotion?.isEmpty != false,
               previous.additionalEffects?.isEmpty != false, clip.additionalEffects?.isEmpty != false,
               previous.backdrop == clip.backdrop, previous.alignment == clip.alignment,
               previous.rotationDegrees == clip.rotationDegrees, previous.mirrored == clip.mirrored, previous.crop == clip.crop,
               previous.advancedMask == clip.advancedMask, previous.advancedChroma == clip.advancedChroma,
               previous.automaticCutout == clip.automaticCutout,
               previous.subjectMosaic == clip.subjectMosaic, previous.subjectReframe == clip.subjectReframe,
               previous.stabilization == clip.stabilization, previous.multicam == clip.multicam,
               previous.compoundGroupID == clip.compoundGroupID, previous.compoundAppearance == clip.compoundAppearance,
               previous.groupGain == clip.groupGain, previous.groupRate == clip.groupRate,
               previous.compoundAudioMuted == clip.compoundAudioMuted,
               previous.interpolationOriginalFile == clip.interpolationOriginalFile,
               previous.canvasScale == clip.canvasScale, previous.canvasFill == clip.canvasFill, previous.canvasX == clip.canvasX,
               previous.canvasY == clip.canvasY, previous.canvasCenterX == clip.canvasCenterX,
               previous.canvasCenterY == clip.canvasCenterY, previous.backgroundFile == clip.backgroundFile,
               previous.originalAudioSettings == nil, clip.originalAudioSettings == nil,
               (previous.originalAudioDetached == true) == (clip.originalAudioDetached == true),
               previous.volume == clip.volume, previous.tintFilter == clip.tintFilter, previous.filterIntensity == clip.filterIntensity,
               previous.lutFile == clip.lutFile, previous.lutIntensity == clip.lutIntensity, previous.rgbCurves == clip.rgbCurves, previous.hslAdjustments == clip.hslAdjustments,
               previous.brightness == clip.brightness, previous.contrast == clip.contrast, previous.saturation == clip.saturation,
               previous.exposure == clip.exposure, previous.warmth == clip.warmth, previous.hue == clip.hue,
               previous.sharpness == clip.sharpness, previous.vignetteAmount == clip.vignetteAmount,
               previous.highlights == clip.highlights, previous.shadows == clip.shadows, previous.advancedColor == clip.advancedColor,
               previous.fadeIn != true, clip.fadeIn != true {
                result[result.count - 1].end = clip.end
            } else {
                result.append(clip)
            }
        }
    }
}

enum TimelineMath {
    // 클립의 양쪽 경계를 같은 시간만큼 이동하고, 같은 행의 인접 클립 또는 프로젝트 끝을 넘지 않습니다.
    static func movedRange(start: Double, end: Double, delta: Double, within bounds: ClosedRange<Double>) -> ClosedRange<Double> {
        guard start.isFinite, end.isFinite, end >= start else { return bounds }
        guard delta.isFinite, bounds.lowerBound.isFinite, bounds.upperBound.isFinite else { return start...end }
        let length = end - start
        let room = bounds.upperBound - bounds.lowerBound
        guard length <= room + 0.000001 else { return start...end }
        let lastStart = max(bounds.lowerBound, bounds.upperBound - length)
        let moved = max(bounds.lowerBound, min(lastStart, start + delta))
        return moved...(moved + length)
    }

    static func moved(start: Double, length: Double, delta: Double, duration: Double) -> Double {
        min(max(0, duration - max(0, length)), max(0, start + delta))
    }
    static func trimmed(start: Double, end: Double, delta: Double, leading: Bool, duration: Double) -> ClosedRange<Double> {
        let low = min(max(0, start), max(0, duration))
        let high = min(max(low, end), max(0, duration))
        let gap = min(0.1, high - low)
        if leading { return min(high - gap, max(0, low + delta))...high }
        return low...max(low + gap, min(duration, high + delta))
    }
}

// Trim handles use a frozen original edge and feasible time anchors.
enum TimelineTrimSnapPolicy {
    static func anchors(_ values: [Double], lower: Double, upper: Double) -> [Double] {
        guard lower.isFinite, upper.isFinite, lower <= upper else { return [] }
        return Array(Set(values.filter { $0.isFinite && $0 >= lower && $0 <= upper })).sorted()
    }
}

enum TimelineKeyframeSnapStrength: String, CaseIterable, Identifiable, Hashable {
    case weak, normal, strong
    static let preferenceKey = "editor.timeline.keyframeSnapStrength"
    static let defaultValue: Self = .weak
    var id: String { rawValue }
    var title: String {
        switch self {
        case .weak: return AppString.weak_04e36f.rawValue
        case .normal: return AppString.normal_666599.rawValue
        case .strong: return AppString.strong_779b81.rawValue
        }
    }
    var factor: Double {
        switch self {
        case .weak: return 0.5
        case .normal: return 1
        case .strong: return 1.5
        }
    }
}

// 수동 탐색 전용. 선택 키는 기존 8/16pt, 다른 트랙은 더 작은 자석 영역을 사용합니다.
// 시간 배율과 무관한 실제 입력 좌표의 이동량으로 드래그 속도를 판단합니다.
struct TimelineKeyframeSnap {
    // 홈 설정과 편집기의 동일한 저장 키. 새 설치/미설정 상태는 ON이며
    // 사용자가 명시적으로 끈 저장값은 덮어쓰지 않습니다.
    static let preferenceKey = "editor.timeline.keyframeSnap"
    static let defaultEnabled = true
    static let enterDistance = 8.0
    static let releaseDistance = 16.0
    static let fastVelocity = 600.0
    static let resumeVelocity = 350.0
    private(set) var keys: [Double]
    private let preferredKeys: [Double]
    private let preferredSet: Set<Double>
    private let otherKeys: [Double]
    private let preferredEnter: Double
    private let preferredRelease: Double
    private let otherEnter: Double
    private let otherRelease: Double
    private let correctSparseSamples: Bool
    private(set) var latched: Double?
    private var lastSample: (raw: Double, position: Double?, time: Double)?
    private var lastIntervalWasSlow = false
    private var fast = false

    // 상세 시간축(keys만 전달)은 모든 키를 선택 대상으로 취급합니다.
    // 넓은 타임라인에서 다른 행의 표식은 실제 8pt 범위에서도 놓치지 않도록 합니다.
    init(keys: [Double] = [], preferredKeys: [Double]? = nil, wideViewport: Bool = false,
         correctSparseSamples: Bool = false, strength: TimelineKeyframeSnapStrength = .normal) {
        let preferred = Set((preferredKeys ?? keys).filter(\.isFinite))
        let all = Set((keys + (preferredKeys ?? [])).filter(\.isFinite))
        self.preferredSet = preferred
        self.preferredKeys = preferred.sorted()
        self.otherKeys = all.subtracting(preferred).sorted()
        self.keys = all.sorted()
        preferredEnter = Self.enterDistance * strength.factor
        preferredRelease = Self.releaseDistance * strength.factor
        otherEnter = (wideViewport ? 8 : 4) * strength.factor
        otherRelease = (wideViewport ? 10 : 6) * strength.factor
        self.correctSparseSamples = correctSparseSamples || wideViewport
    }

    // iPhone/iPad는 창 폭/방향과 무관하게 동일한 터치 스냅. Catalyst만 기존
    // 넓은 화면의 보조 자석과 저속 희소 표본 보정을 유지합니다.
    static var usesDesktopInputProfile: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }

    static func editor(keys: [Double], preferredKeys: [Double]? = nil,
                       viewportWidth: Double? = nil,
                       desktopInput: Bool = TimelineKeyframeSnap.usesDesktopInputProfile,
                       strength: TimelineKeyframeSnapStrength = .defaultValue) -> TimelineKeyframeSnap {
        TimelineKeyframeSnap(keys: keys, preferredKeys: preferredKeys,
                             wideViewport: desktopInput && (viewportWidth ?? 0) >= 680,
                             correctSparseSamples: desktopInput, strength: strength)
    }

    mutating func resolve(_ raw: Double, pixelsPerSecond: Double, enabled: Bool,
                          velocity: Double? = nil, sampleTime: Double? = nil,
                          samplePosition: Double? = nil, isEnding: Bool = false) -> Double {
        guard enabled, raw.isFinite, pixelsPerSecond.isFinite, pixelsPerSecond > 0 else {
            latched = nil
            lastSample = nil
            lastIntervalWasSlow = false
            fast = false
            return raw
        }
        let nativeSpeed = velocity.flatMap { $0.isFinite ? abs($0) : nil }
        var speed = nativeSpeed
        var canResume = !isEnding
        var slowCrossingStart: Double?
        if let time = sampleTime, time.isFinite {
            let position = samplePosition.flatMap { $0.isFinite ? $0 : nil }
            if let previous = lastSample {
                let elapsed = time - previous.time
                let travel: Double
                if let position, let priorPosition = previous.position {
                    travel = abs(position - priorPosition)
                } else {
                    travel = abs(raw - previous.raw) * pixelsPerSecond
                }
                if elapsed > 0 {
                    lastSample = (raw, position, time)
                    if travel > 0.0001 {
                        // 콜백 간격이 길어도 짧은 급가속을 저속으로 오인하지 않습니다.
                        let measured = travel / min(elapsed, 0.12)
                        // UIKit 단독 속도는 초기/불규칙 이벤트에서 튈 수 있습니다.
                        // 실제 이동이 저속인 경우에는 측정값을 우선하고, 중간/고속에서는
                        // 네이티브 고속 신호도 반영하여 빠른 드래그 자석을 차단합니다.
                        speed = measured
                        if let nativeSpeed, nativeSpeed >= Self.fastVelocity, isEnding || measured > Self.resumeVelocity {
                            speed = max(measured, nativeSpeed)
                        }
                        if correctSparseSamples, measured <= Self.resumeVelocity, lastIntervalWasSlow, !isEnding {
                            slowCrossingStart = previous.raw
                        }
                        lastIntervalWasSlow = speed.map { $0 <= Self.resumeVelocity } == true
                    } else {
                        // 손을 떼거나 멈춘 이벤트의 0 속도로 빠른 상태를 해제하지 않습니다.
                        speed = nil
                        canResume = false
                        lastIntervalWasSlow = false
                    }
                } else {
                    // 같은 시간에 들어온 중복 이벤트의 변위는 다음 정상 표본에 합칩니다.
                    if travel > 0.0001 {
                        latched = nil
                        return raw
                    }
                    speed = nil
                    canResume = false
                }
            } else {
                lastSample = (raw, position, time)
                if speed == nil && !isEnding { return raw }
                // 첫 표본의 네이티브 속도는 빠른 상태 진입에만 사용합니다.
                canResume = false
            }
        }
        if let speed, speed.isFinite {
            if speed >= Self.fastVelocity { fast = true }
            else if canResume && speed <= Self.resumeVelocity { fast = false }
        }
        if fast { latched = nil; return raw }

        func distance(_ key: Double) -> Double { abs(raw - key) * pixelsPerSecond }
        func lowerBound(in sorted: [Double]) -> Int {
            var lo = 0, hi = sorted.count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if sorted[mid] < raw { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }
        func nearest(in sorted: [Double]) -> Double? {
            let lo = lowerBound(in: sorted)
            let previous = lo > 0 ? sorted[lo - 1] : nil
            let next = lo < sorted.count ? sorted[lo] : nil
            if let previous, let next { return distance(previous) <= distance(next) ? previous : next }
            return previous ?? next
        }
        func crossed(in sorted: [Double], release: Double) -> Double? {
            guard let from = slowCrossingStart, from != raw else { return nil }
            let step = abs(raw - from) * pixelsPerSecond
            // 느린 연속 표본 사이에서만 좁은 자석 범위를 건너뛴 키를 보완합니다.
            // 먼 거리 점프/빠른 이동/종료 이벤트에서는 교차 스냅을 하지 않습니다.
            guard step <= 2 * preferredRelease else { return nil }
            let index = lowerBound(in: sorted)
            let key: Double?
            if from < raw {
                key = index < sorted.count && sorted[index] == raw ? sorted[index] :
                    (index > 0 ? sorted[index - 1] : nil)
            } else {
                key = index < sorted.count ? sorted[index] : nil
            }
            guard let key, key >= min(from, raw), key <= max(from, raw), distance(key) <= release else { return nil }
            return key
        }
        let preferred = nearest(in: preferredKeys).flatMap { distance($0) <= preferredEnter ? $0 : nil }
        let other = nearest(in: otherKeys).flatMap { distance($0) <= otherEnter ? $0 : nil }
        // 예전 선택 키의 부착 우선권을 보존하고, 나머지 표식은 보조 자석으로 동작합니다.
        let candidate = preferred ?? crossed(in: preferredKeys, release: preferredRelease) ??
            other ?? crossed(in: otherKeys, release: otherRelease)
        if let old = latched {
            let selected = preferredSet.contains(old)
            let release = selected ? preferredRelease : otherRelease
            if distance(old) <= release {
                if let candidate, candidate != old {
                    let candidateSelected = preferredSet.contains(candidate)
                    if (!selected && candidateSelected) ||
                        (selected == candidateSelected && distance(candidate) + 0.5 < distance(old)) {
                        latched = candidate
                    }
                }
                return latched ?? raw
            }
        }
        latched = candidate
        return candidate ?? raw
    }
}

// 저장 시각을 한 번만 프로젝트 시각으로 변환해 표식과 스냅에 같은 값을 제공합니다.
enum TimelineVisualKeyTimes {
    static func main(_ clip: EditClip, start: Double) -> [Double] {
        guard let tracks = clip.mainMotion, clip.start.isFinite, clip.end.isFinite,
              clip.end >= clip.start else { return [] }
        let rate = min(10, max(0.1, clip.speed))
        return tracks.times(in: clip.start...clip.end).map {
            $0 == clip.end ? start + clip.duration : start + ($0 - clip.start) / rate
        }
    }

    static func pip(_ layer: VideoLayer, projectDuration: Double) -> [Double] {
        let duration = min(layer.clip.duration, projectDuration - layer.start)
        guard duration.isFinite, duration >= 0 else { return [] }
        return layer.visualTracks.times(in: 0...duration).map {
            $0 == duration ? min(projectDuration, layer.start + layer.clip.duration) : layer.start + $0
        }
    }

    static func overlay(_ item: CanvasOverlay, projectDuration: Double) -> [Double] {
        (item.convertedAnimationTracks(duration: projectDuration) ?? item.visualTracks).times(in: item.interval(duration: projectDuration))
    }

    // tracks.times(in:)에서 정렬된 키를 받습니다. 화면 안의 키만 탐색하고
    // 기존 1us 경계 허용 오차 및 정확한 시각은 유지합니다.
    static func markers(in times: [Double], range: ClosedRange<Double>) -> ArraySlice<Double> {
        let lower = range.lowerBound - 0.000001
        let upper = range.upperBound + 0.000001
        var lo = 0, hi = times.count
        while lo < hi {
            let mid = lo + (hi-lo)/2
            if times[mid] < lower { lo = mid+1 } else { hi = mid }
        }
        let first = lo
        hi = times.count
        while lo < hi {
            let mid = lo + (hi-lo)/2
            if times[mid] <= upper { lo = mid+1 } else { hi = mid }
        }
        return times[first..<lo]
    }

    // 반복 효과의 촘촘한 키도 보이는 해상도만큼만 그립니다. 실제 키·이동·스냅 목록은 변경하지 않습니다.
    static func displayMarkers(_ times: [Double], pointsPerSecond: CGFloat, preferred: [Double]) -> [Double] {
        guard times.count > 1, pointsPerSecond > 0, pointsPerSecond.isFinite else { return times }
        let spacing = 6 / Double(pointsPerSecond)
        var displayed: [Double] = []
        for time in times {
            if let last = displayed.last, time - last < spacing {
                let candidateDistance = preferred.map { abs($0 - time) }.min() ?? .infinity
                let lastDistance = preferred.map { abs($0 - last) }.min() ?? .infinity
                if candidateDistance < lastDistance && candidateDistance < spacing / 2 {
                    displayed[displayed.count - 1] = time
                }
            } else { displayed.append(time) }
        }
        return displayed
    }

    static func x(time: Double, start: Double, pointsPerSecond: CGFloat) -> CGFloat {
        CGFloat(time - start) * pointsPerSecond
    }
}

// 정규화 좌표(0...1)의 중앙을 미리보기 화면 포인트 기준으로 스냅합니다.
// 진입/이탈 문턱을 다르게 두어 중앙 근처에서 가이드가 깜빡이지 않게 합니다.
enum CanvasCenterSnap {
    struct Axes: Equatable {
        var x = false
        var y = false
    }
    struct Result: Equatable {
        var point: CGPoint
        var axes: Axes
    }

    static func resolve(raw: CGPoint, canvas: CGSize, inset: CGPoint = .zero,
                        previous: Axes = Axes(), enter: CGFloat = 8, release: CGFloat = 15,
                        allowOffCanvas: Bool = false) -> Result {
        func axis(_ value: CGFloat, dimension: CGFloat, margin: CGFloat, latched: Bool) -> (CGFloat, Bool) {
            guard value.isFinite, dimension.isFinite, dimension > 0 else { return (0.5, false) }
            let safeInset = min(0.5, max(0, margin.isFinite ? margin : 0))
            let threshold = latched ? release : enter
            if abs(value - 0.5) * dimension <= threshold { return (0.5, true) }
            if allowOffCanvas { return (min(2, max(-1, value)), false) }
            return (min(1 - safeInset, max(safeInset, value)), false)
        }
        let x = axis(raw.x, dimension: canvas.width, margin: inset.x, latched: previous.x)
        let y = axis(raw.y, dimension: canvas.height, margin: inset.y, latched: previous.y)
        return Result(point: CGPoint(x: x.0, y: y.0), axes: Axes(x: x.1, y: y.1))
    }
}

// 메인 영상(V1)은 이 목록에 포함하지 않습니다. 삭제된 ID는 무시하고 새 트랙은 끝에 추가합니다.
enum TimelineTrackOrder {
    static func resolved(stored: [String]?, available: [String]) -> [String] {
        let valid = Set(available)
        var seen = Set<String>()
        return ((stored ?? []) + available).filter { valid.contains($0) && seen.insert($0).inserted }
    }

    // 연결 해제로 행 ID가 변경되어도 기존 표시 순서를 기준으로 같은 위치를 유지합니다.
    // 다른 연결 클립이 남아 있으면 새 독립 행만 바로 아래에 삽입합니다.
    static func detaching(_ detachedID: String, from originalID: String,
                          keepingOriginal: Bool, in order: [String]) -> [String] {
        guard detachedID != originalID else { return order }
        var result = order.filter { $0 != detachedID }
        guard let index = result.firstIndex(of: originalID) else {
            return result + [detachedID]
        }
        if keepingOriginal {
            result.insert(detachedID, at: index + 1)
        } else {
            result[index] = detachedID
        }
        return result
    }

    // 이미 연결된 원본 행이 있으면 그대로 유지합니다. 없다면 분리된 행 자리에서 되살립니다.
    // 다른 행의 상대적인 위아래 순서를 변경하지 않습니다.
    static func reconnecting(_ detachedID: String, to originalID: String, in order: [String]) -> [String] {
        guard detachedID != originalID else { return order }
        if order.contains(originalID) { return order.filter { $0 != detachedID } }
        if order.contains(detachedID) { return order.map { $0 == detachedID ? originalID : $0 } }
        return [originalID] + order
    }

    static func moving(_ id: String, to destination: Int, in order: [String]) -> [String] {
        guard let source = order.firstIndex(of: id) else { return order }
        let target = min(order.count - 1, max(0, destination))
        guard source != target else { return order }
        var result = order
        result.remove(at: source)
        result.insert(id, at: target)
        return result
    }

    // 높이가 다른 행 사이에서도 화면상의 실제 행 중심을 기준으로 순서를 이동합니다.
    static func targetIndex(start: Int, translation: CGFloat, rowPitches: [CGFloat]) -> Int {
        guard !rowPitches.isEmpty else { return 0 }
        let safeStart = min(rowPitches.count - 1, max(0, start))
        guard translation.isFinite, rowPitches.allSatisfy({ $0.isFinite && $0 > 0 }) else { return safeStart }
        var cursor: CGFloat = 0
        let centers = rowPitches.map { pitch -> CGFloat in
            let center = cursor + pitch / 2
            cursor += pitch
            return center
        }
        let target = centers[safeStart] + translation
        return centers.indices.min(by: { abs(centers[$0] - target) < abs(centers[$1] - target) }) ?? safeStart
    }

    static func targetIndex(start: Int, translation: CGFloat, rowPitch: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let safeStart = min(count - 1, max(0, start))
        guard translation.isFinite, rowPitch.isFinite, rowPitch > 0 else { return safeStart }
        let proposed = CGFloat(safeStart) + (translation / rowPitch).rounded()
        return Int(min(CGFloat(count - 1), max(0, proposed)))
    }
}


// 시간축 표시 전용 계산입니다. 프로젝트 데이터나 재생 위치는 변경하지 않습니다.
// 긴 클립은 논리 좌표를 보존하고 화면 + 손잡이 여유 범위만 실제 View로 만듭니다.
// 예: 15분 × 60pt/s = 54,000pt. 이 폭으로 clipShape/마스크를 렌더하지 않습니다.
struct TimelineMainClipSlice: Equatable {
    let x: CGFloat
    let width: CGFloat
    let localOffset: CGFloat
    let fullWidth: CGFloat
    let showsStart: Bool
    let showsEnd: Bool

    static func make(start: Double, duration: Double, center: Double, pps: CGFloat, viewport: CGFloat,
                     overscan: CGFloat = 44, visualWidth: CGFloat? = nil) -> Self? {
        guard start.isFinite, duration.isFinite, (duration > 0 || (duration == 0 && visualWidth != nil)), center.isFinite,
              pps.isFinite, pps > 0, viewport.isFinite, viewport > 0,
              overscan.isFinite, overscan >= 0 else { return nil }
        let origin = viewport / 2 + CGFloat(start - center) * pps
        let full = visualWidth ?? max(1, CGFloat(duration) * pps)
        guard origin.isFinite, full.isFinite, full > 0, (origin + full).isFinite else { return nil }
        let left = max(-overscan, origin)
        let right = min(viewport + overscan, origin + full)
        guard right > left else { return nil }
        return Self(x: left, width: right - left, localOffset: left - origin, fullWidth: full,
                    showsStart: left == origin, showsEnd: right == origin + full)
    }

    static func standard(start: Double, end: Double, center: Double, pps: CGFloat,
                         viewport: CGFloat, grouped: Bool) -> Self? {
        let duration = end - start
        return make(start: start, duration: duration, center: center, pps: pps, viewport: viewport,
                    visualWidth: TimelineWorkspaceMath.standardClipWidth(duration: duration, pps: pps, grouped: grouped))
    }

    // 일반 레이어 마름모는 원래 pt/s 좌표를 사용합니다(짧은 막대 최소 폭과 독립).
    func visibleMarkerTime(start: Double, end: Double, pps: CGFloat) -> ClosedRange<Double> {
        let lower = showsStart ? start : min(end, start + Double(localOffset / pps))
        let upper = showsEnd ? end : min(end, start + Double((localOffset + width) / pps))
        return lower...max(lower, upper)
    }

    func visibleTime(start: Double, duration: Double) -> ClosedRange<Double> {
        let lower = start + duration * Double(localOffset / fullWidth)
        let upper = start + duration * Double(min(fullWidth, localOffset + width) / fullWidth)
        return lower...max(lower, upper)
    }
}

enum TimelineWorkspaceMath {
    // 방향이 모호한 대각선 제스처는 트랙 탐색을 우선합니다.
    static func prefersHorizontalPan(dx: CGFloat, dy: CGFloat) -> Bool {
        guard dx.isFinite, dy.isFinite else { return false }
        return abs(dx) > 0 && abs(dx) > abs(dy) * 1.15
    }

    // 렌더링과 홀드 판정이 동일한 시간축 원점과 실제 막대 폭을 사용합니다.
    static func clipStartX(time: Double, center: Double, width: CGFloat, pps: CGFloat) -> CGFloat {
        width / 2 + CGFloat(time - center) * pps
    }

    static func standardClipWidth(duration: Double, pps: CGFloat, grouped: Bool) -> CGFloat {
        let actual = CGFloat(duration) * pps
        return grouped && actual > 0 ? max(1, actual - 1) : max(12, actual)
    }

    // 실제 막대 히트가 최소 터치 영역과 겹칠 때 우선할 수 있도록 거리를 반환합니다.
    static func clipHitDistance(x: CGFloat, start: CGFloat, width: CGFloat, minimumHitWidth: CGFloat) -> CGFloat? {
        guard x.isFinite, start.isFinite, width.isFinite, width > 0, minimumHitWidth.isFinite else { return nil }
        let distance = max(0, max(start - x, x - (start + width)))
        let margin = max(0, (minimumHitWidth - width) / 2)
        return distance <= margin ? distance : nil
    }

    // 짧은 막대의 시간 표시 폭은 늘리지 않고 양끝 손잡이만 바깥으로 분리합니다.
    static func trimHandleOffset(width: CGFloat, leading: Bool) -> CGFloat {
        guard width.isFinite, width > 0, width < 48 else { return 0 }
        return leading ? -14 : 14
    }

    static func trimHandleHit(x: CGFloat, start: CGFloat, width: CGFloat) -> Bool? {
        guard x.isFinite, start.isFinite, width.isFinite, width > 0 else { return nil }
        let end = start + width
        if width < 48 {
            let left = x >= start - 14 && x <= start + 4
            let right = x >= end - 4 && x <= end + 14
            if left && right { return x <= start + width / 2 }
            if left { return true }
            if right { return false }
            return nil
        }
        if x >= start, x <= start + 18 { return true }
        if x >= end - 18, x <= end { return false }
        return nil
    }

    static func isVisible(_ range: ClosedRange<Double>, center: Double, width: CGFloat, pps: CGFloat) -> Bool {
        guard center.isFinite, width.isFinite, pps.isFinite, pps > 0 else { return true }
        let half = Double((max(0, width) / 2 + 80) / pps)
        return range.upperBound >= center - half && range.lowerBound <= center + half
    }

    static func edgeDirection(x: CGFloat, frame: CGRect) -> Double {
        guard x.isFinite, frame.width.isFinite, frame.width > 0 else { return 0 }
        let threshold = min(44, frame.width / 4)
        if x < frame.minX + threshold {
            return -Double(min(1, max(0, (frame.minX + threshold - x) / threshold)))
        }
        if x > frame.maxX - threshold {
            return Double(min(1, max(0, (x - frame.maxX + threshold) / threshold)))
        }
        return 0
    }

    // 화면 픽셀 속도 기준으로 확대/축소와 긴 프로젝트에서도 같은 조작감을 유지합니다.
    static func edgeScrollSeconds(direction: Double, pps: CGFloat, elapsed: Double) -> Double {
        guard direction.isFinite, pps.isFinite, pps > 0, elapsed.isFinite, elapsed > 0 else { return 0 }
        let d = min(1, max(-1, direction))
        return d * (180 + 1020 * abs(d)) * min(elapsed, 0.08) / Double(pps)
    }
}

// 트랙 헤더 조작은 표시 행 ID와 실제 저장 대상 ID를 분리합니다.
enum TimelineManagedTrackTarget: Hashable {
    case overlay(UUID), pip(UUID), cue(UUID), compoundAudio(UUID)
}

enum TimelineManagedTrackProperty: Equatable {
    case locked, hidden
}

struct TimelineManagedTrackState {
    let count: Int
    let lockedCount: Int
    let hiddenCount: Int

    var allLocked: Bool { count > 0 && lockedCount == count }
    var allHidden: Bool { count > 0 && hiddenCount == count }
    var canChangeVisibility: Bool { count > 0 && lockedCount == 0 }
}

extension EditProject {
    // 원본 연결 오디오의 메타데이터는 기존 storeAudioCueSettings 경로를 사용합니다.
    // 병합 음원은 접힌 그룹 전체가 대상이며 내부 클립/분리 음원은 별도 대상입니다.
    func applyingTimelineTrackState(_ targets: [TimelineManagedTrackTarget],
                                    property: TimelineManagedTrackProperty, enabled: Bool) -> EditProject? {
        guard !targets.isEmpty else { return nil }
        var next = self
        let audio = Dictionary((linkedOriginalAudioCues + (cues ?? [])).map { ($0.id, $0) },
                               uniquingKeysWith: { _, latest in latest })
        // 연결 오디오 상태 저장 시 선택하지 않은 원본 음량의 nil/명시값도 그대로 보존합니다.
        func storeFlags(_ cue: AudioCue, in project: inout EditProject) {
            if let index = project.clips.firstIndex(where: { $0.id == cue.id && $0.originalAudioDetached != true }),
               project.cues?.contains(where: { $0.id == cue.id }) != true {
                let volume = project.clips[index].volume
                project.storeAudioCueSettings(cue)
                project.clips[index].volume = volume
            } else {
                project.storeAudioCueSettings(cue)
            }
        }
        let unique = Set(targets)
        for target in unique {
            if case .compoundAudio(let group) = target,
               clips.contains(where: { $0.compoundGroupID == group && unique.contains(.cue($0.id)) }) { return nil }
        }
        for target in unique {
            switch target {
            case .overlay(let id):
                var items = next.canvasOverlays
                guard let i = items.firstIndex(where: { $0.id == id }),
                      property == .locked || items[i].locked != true else { return nil }
                if property == .locked { items[i].locked = enabled ? true : nil }
                else { items[i].hidden = enabled ? true : nil }
                next.overlays = items
            case .pip(let id):
                guard let i = next.videoLayers?.firstIndex(where: { $0.id == id }),
                      property == .locked || next.videoLayers?[i].locked != true else { return nil }
                if property == .locked { next.videoLayers?[i].locked = enabled ? true : nil }
                else { next.videoLayers?[i].hidden = enabled ? true : nil }
            case .cue(let id):
                guard var cue = audio[id], property == .locked || cue.locked != true else { return nil }
                if property == .locked { cue.locked = enabled ? true : nil }
                else { cue.muted = enabled ? true : nil }
                storeFlags(cue, in: &next)
            case .compoundAudio(let group):
                let members = clips.filter { $0.compoundGroupID == group }
                let linked = members.compactMap { member -> AudioCue? in
                    guard member.originalAudioDetached != true, !member.isStillImage else { return nil }
                    return audio[member.id]
                }
                guard !linked.isEmpty, property == .locked || !linked.contains(where: { $0.locked == true }) else { return nil }
                if property == .hidden {
                    for i in next.clips.indices where next.clips[i].compoundGroupID == group {
                        next.clips[i].compoundAudioMuted = enabled ? true : nil
                    }
                }
                // 전체 음소거 해제는 해당 그룹의 연결 소리만 해제합니다. 음량·페이드·키는 보존합니다.
                if property == .locked || !enabled {
                    for var cue in linked {
                        if property == .locked { cue.locked = enabled ? true : nil }
                        else { cue.muted = nil }
                        if let original = audio[cue.id], cue != original { storeFlags(cue, in: &next) }
                    }
                }
            }
        }
        // EditProject equality is deliberately UUID-only (navigation identity).
        // The operation may mutate only these persisted collections. Compare their contents
        // rather than discarding every legitimate mutation of the same project.
        let unchanged = next.clips == clips && next.overlays == overlays &&
            next.videoLayers == videoLayers && next.cues == cues
        return unchanged ? nil : next
    }
}
