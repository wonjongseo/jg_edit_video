import Foundation
import CoreGraphics

// 편집 곡선은 원본 시간축 위의 다섯 제어점입니다. AVFoundation에 짧은 구간으로 변환합니다.
struct SpeedCurve: Equatable {
    var rates: [Double] = Array(repeating: 1, count: 5)
    static let presets: [(String, [Double])] = [
        (AppString.uniform.rawValue, [1,1,1,1,1]), (AppString.montage.rawValue, [1,2.5,0.45,2.5,1]),
        (AppString.hero.rawValue, [2,1,0.35,1,2]), (AppString.easeIn.rawValue, [0.5,0.8,1.2,2,3]),
        (AppString.easeOut.rawValue, [3,2,1.2,0.8,0.5]), (AppString.pulse.rawValue, [1,3,1,3,1])
    ]
    struct Segment: Equatable {
        let sourceStart: Double
        let sourceEnd: Double
        let rate: Double
        let outputStart: Double
        var length: Double { (sourceEnd-sourceStart)/rate }
    }
    func rate(at fraction: Double) -> Double {
        let values = rates.count == 5 ? rates.map { $0.isFinite ? min(4,max(0.1,$0)) : 1 } : Array(repeating: 1, count: 5)
        let x = min(1,max(0,fraction.isFinite ? fraction : 0))*4
        let index = min(3,Int(x))
        let t = x-Double(index)
        // 제어점 사이를 부드럽게 연결합니다.
        let eased = t*t*(3-2*t)
        return values[index]+(values[index+1]-values[index])*eased
    }
    func segments(from start: Double, to end: Double) -> [Segment] {
        guard start.isFinite, end.isFinite, end > start else { return [] }
        let length = end-start
        let count = Int(min(80,max(1,ceil(length*8))))
        var cursor = 0.0
        return (0..<count).map { index in
            let a = start+length*Double(index)/Double(count)
            let b = start+length*Double(index+1)/Double(count)
            let speed = rate(at:(Double(index)+0.5)/Double(count))
            let segment = Segment(sourceStart:a,sourceEnd:b,rate:speed,outputStart:cursor)
            cursor += segment.length
            return segment
        }
    }
    func duration(from start: Double, to end: Double) -> Double {
        segments(from:start,to:end).reduce(0) { $0+$1.length }
    }
    static func outputTime(_ time: Double, segments: [Segment]) -> Double {
        guard let first = segments.first, let last = segments.last else { return 0 }
        let t = min(last.sourceEnd,max(first.sourceStart,time))
        let segment = segments.first { t <= $0.sourceEnd } ?? last
        return segment.outputStart+(t-segment.sourceStart)/segment.rate
    }
}

struct AdvancedMask: Codable, Equatable {
    var shape: String = "ellipse"
    var scale: Double = 1
    var x: Double = 0.5
    var y: Double = 0.5
    var feather: Double = 0
    var inverted = false
    static let shapes: [(String,String,String)] = [
        ("none",AppString.none.rawValue,"nosign"), ("ellipse",AppString.ellipse.rawValue,"oval"), ("rectangle",AppString.rectangle.rawValue,"rectangle"),
        ("rounded",AppString.roundedRectangle.rawValue,"rectangle"), ("diamond",AppString.diamondShape.rawValue,"diamond"),
        ("heart",AppString.heart.rawValue,"heart"), ("star",AppString.star.rawValue,"star"), ("horizontal",AppString.horizontalSplit.rawValue,"rectangle.split.1x2"),
        ("vertical",AppString.verticalSplit.rawValue,"rectangle.split.2x1")
    ]
}

struct AdvancedChroma: Codable, Equatable {
    var red: Double = 0
    var green: Double = 1
    var blue: Double = 0
    var tolerance: Double = 0.36
    var softness: Double = 0.16
    var spill: Double = 0.35

    // 색의 밝기가 아니라 RGB 채널 비율을 비교해 조명에 따른 오차를 줄입니다.
    func alphaAndColor(red r: Float, green g: Float, blue b: Float) -> (Float,Float,Float,Float) {
        let kr = Float(red), kg = Float(green), kb = Float(blue)
        let saturation = max(kr,kg,kb)-min(kr,kg,kb)
        let keySum = max(0.001,kr+kg+kb), sum = max(0.001,r+g+b)
        let dr: Float, dg: Float, db: Float
        if saturation < 0.12 {
            dr = kr-r; dg = kg-g; db = kb-b
        } else {
            dr = kr/keySum-r/sum; dg = kg/keySum-g/sum; db = kb/keySum-b/sum
        }
        let distance = sqrt(dr*dr+dg*dg+db*db)
        let limit = Float(min(0.8,max(0.01,tolerance)))
        let edge = Float(min(0.5,max(0.005,softness)))
        let t = min(1,max(0,(distance-limit+edge/2)/edge))
        let alpha = t*t*(3-2*t)
        var rgb = [r,g,b]
        let removal = Float(min(1,max(0,spill)))*(1-t)
        if saturation >= 0.12 {
            if kr >= kg && kr >= kb { rgb[0] -= max(0,r-max(g,b))*removal }
            else if kg >= kb { rgb[1] -= max(0,g-max(r,b))*removal }
            else { rgb[2] -= max(0,b-max(r,g))*removal }
        }
        return (rgb[0]*alpha,rgb[1]*alpha,rgb[2]*alpha,alpha)
    }

    func cube() -> Data {
        var data: [Float] = []
        data.reserveCapacity(32*32*32*4)
        for b in 0..<32 { for g in 0..<32 { for r in 0..<32 {
            let value = alphaAndColor(red:Float(r)/31,green:Float(g)/31,blue:Float(b)/31)
            data.append(contentsOf:[value.0,value.1,value.2,value.3])
        } } }
        return data.withUnsafeBytes { Data($0) }
    }
}

enum AdvancedBlendMode {
    static let options: [(String,String,String?)] = [
        ("normal",AppString.general.rawValue,nil), ("multiply",AppString.multiply.rawValue,"CIMultiplyBlendMode"),
        ("screen",AppString.screen.rawValue,"CIScreenBlendMode"), ("overlay",AppString.overlay.rawValue,"CIOverlayBlendMode"),
        ("softLight",AppString.softLight.rawValue,"CISoftLightBlendMode"), ("hardLight",AppString.hardLight.rawValue,"CIHardLightBlendMode"),
        ("darken",AppString.darken.rawValue,"CIDarkenBlendMode"), ("lighten",AppString.lighten.rawValue,"CILightenBlendMode"),
        ("difference",AppString.difference.rawValue,"CIDifferenceBlendMode"), ("exclusion",AppString.exclusion.rawValue,"CIExclusionBlendMode"),
        ("colorDodge",AppString.colorDodge.rawValue,"CIColorDodgeBlendMode"), ("colorBurn",AppString.colorBurn.rawValue,"CIColorBurnBlendMode"),
        ("hue",AppString.hue.rawValue,"CIHueBlendMode"), ("saturation",AppString.saturation.rawValue,"CISaturationBlendMode"),
        ("color",AppString.color.rawValue,"CIColorBlendMode"), ("luminosity",AppString.luminosity.rawValue,"CILuminosityBlendMode")
    ]
    static func filter(_ id: String?) -> String? { options.first(where:{ $0.0 == id })?.2 }
}

// 프리셋도 기존 키프레임과 같은 데이터에 저장합니다.
enum ClipAnimationPreset: String, CaseIterable, Identifiable {
    case none, fade, fadeOut, zoomIn, zoomOut
    case slideLeft, slideRight, slideUp, pop
    case spin, pulse, pan, breathe
    case slideDown, diagonalInLeft, diagonalInRight
    case bounceIn, unfoldX, unfoldY
    case shrinkOut, growOut, exitLeft, exitRight
    case exitUp, exitDown, spinOut
    case foldX, foldY
    case swayX, swayY, shake, rock, float, jump
    var titleKey: AppString {
        switch self {
        case .none: return .none
        case .fade: return .fadeIn_225400
        case .fadeOut: return .fadeOut_70ff15
        case .zoomIn: return .zoomIn_195e42
        case .zoomOut: return .zoomOut_8160cd
        case .slideLeft: return .fromLeft
        case .slideRight: return .fromRight
        case .slideUp: return .fromBottom
        case .pop: return .pop
        case .spin: return .spinIn
        case .pulse: return .heartbeat_9af0e2
        case .pan: return .panZoom_f34671
        case .breathe: return .breathing
        case .slideDown: return .fromTop
        case .diagonalInLeft: return .fromTopLeft
        case .diagonalInRight: return .fromBottomRight
        case .bounceIn: return .bounceIn
        case .unfoldX: return .unfoldHorizontally
        case .unfoldY: return .unfoldVertically
        case .shrinkOut: return .shrinkOut
        case .growOut: return .growOut
        case .exitLeft: return .exitLeft
        case .exitRight: return .exitRight
        case .exitUp: return .exitUp
        case .exitDown: return .exitDown
        case .spinOut: return .spinOut
        case .foldX: return .foldHorizontally
        case .foldY: return .foldVertically
        case .swayX: return .horizontalMovement
        case .swayY: return .moveUpAndDown
        case .shake: return .shake_8b4519
        case .rock: return .rock
        case .float: return .float_816159
        case .jump: return .jump
        }
    }
    var displayKey: String { titleKey.rawValue }
    var id: String { rawValue }

    // 기존 저장/템플릿 이름은 유지하고 사용자에게는 움직임과 적용 시점을 명시합니다.
    var menuTitle: String {
        switch self {
        case .none: return AppString.none.rawValue
        case .fade: return AppString.fadeIn_0578c1.rawValue
        case .fadeOut: return AppString.fadeOut_a5a233.rawValue
        case .zoomIn: return AppString.zoomInEntrance.rawValue
        case .zoomOut: return AppString.zoomOutEntrance.rawValue
        case .slideLeft: return AppString.slideInFromLeft.rawValue
        case .slideRight: return AppString.slideInFromRight.rawValue
        case .slideUp: return AppString.slideInFromBottom.rawValue
        case .pop: return AppString.popIn.rawValue
        case .spin: return AppString.spinIn.rawValue
        case .pulse: return AppString.heartbeat_9af0e2.rawValue
        case .breathe: return AppString.breathing.rawValue
        case .pan: return AppString.slowZoomAndPan.rawValue
        case .slideDown: return AppString.slideInFromTop.rawValue
        case .diagonalInLeft: return AppString.slideInFromTopLeft.rawValue
        case .diagonalInRight: return AppString.slideInFromBottomRight.rawValue
        case .bounceIn, .unfoldX, .unfoldY, .shrinkOut, .growOut, .exitLeft, .exitRight,
             .exitUp, .exitDown, .spinOut, .foldX, .foldY, .swayX, .swayY, .shake, .rock, .float, .jump:
            return displayKey
        }
    }

    static func menuSections(isLayer: Bool) -> [(String, [ClipAnimationPreset])] {
        var sections: [(String, [ClipAnimationPreset])] = [
            (AppString.start.rawValue, [.fade, .zoomIn, .zoomOut, .slideLeft, .slideRight, .slideUp, .slideDown,
                      .diagonalInLeft, .diagonalInRight, .pop, .spin, .bounceIn, .unfoldX, .unfoldY]),
            (AppString.end.rawValue, [.fadeOut, .shrinkOut, .growOut, .exitLeft, .exitRight, .exitUp, .exitDown, .spinOut, .foldX, .foldY]),
            (AppString.loop.rawValue, [.pulse, .breathe, .swayX, .swayY, .shake, .rock, .float, .jump])
        ]
        // 메인 영상에는 별도의 Pan & Zoom A/B 편집이 있으므로 중복 프리셋을 숨깁니다.
        if isLayer { sections.append((AppString.entireSegment.rawValue, [.pan])) }
        return sections
    }

    var usesLength: Bool { self != .none && self != .pan }

    var isEntrance: Bool {
        switch self {
        case .fade, .zoomIn, .zoomOut, .slideLeft, .slideRight, .slideUp, .pop, .spin,
             .slideDown, .diagonalInLeft, .diagonalInRight, .bounceIn, .unfoldX, .unfoldY: return true
        default: return false
        }
    }

    var isExit: Bool {
        switch self {
        case .fadeOut, .shrinkOut, .growOut, .exitLeft, .exitRight, .exitUp, .exitDown, .spinOut, .foldX, .foldY: return true
        default: return false
        }
    }

    // 프리셋은 미리보기의 시작점만 결정합니다. 종료 효과는 사라지기 시작하는 시점,
    // 나머지는 클립 시작에서 실제 프로젝트 재생을 이어갑니다.
    func previewStartOffset(duration: Double, length: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        let span = min(duration, max(0.001, length.isFinite ? length : 0.8))
        return isExit ? duration - span : 0
    }

    func tracks(start: Double, end: Double, length: Double, base: VisualMotionValue = VisualMotionValue()) -> VisualMotionTracks? {
        guard self != .none, end > start else { return nil }
        let span = min(end-start,max(0.001,length))
        let a = start, b = start+span
        var result = VisualMotionTracks()
        var points: [(Double,VisualMotionValue)] = []
        var first = base, middle = base, last = base
        switch self {
        case .none: return nil
        case .fade: first.opacity = 0; points = [(a,first),(b,last)]
        case .fadeOut: last.opacity = 0; points = [(a,base),(end-span,base),(end,last)]
        case .zoomIn: first.scale *= 0.55; first.opacity = 0; points = [(a,first),(b,last)]
        case .zoomOut: first.scale *= 1.45; first.opacity = 0; points = [(a,first),(b,last)]
        case .slideLeft: first.position.x -= 1; points = [(a,first),(b,last)]
        case .slideRight: first.position.x += 1; points = [(a,first),(b,last)]
        case .slideUp: first.position.y += 1; points = [(a,first),(b,last)]
        case .slideDown: first.position.y -= 1; points = [(a,first),(b,last)]
        case .diagonalInLeft:
            first.position.x -= 1; first.position.y -= 1; points = [(a,first),(b,last)]
        case .diagonalInRight:
            first.position.x += 1; first.position.y += 1; points = [(a,first),(b,last)]
        case .pop: first.scale *= 0.55; first.opacity = 0; middle.scale *= 1.12
            points = [(a,first),(a+span*0.72,middle),(b,last)]
        case .spin: first.rotation -= 90; first.scale *= 0.65; first.opacity = 0; points = [(a,first),(b,last)]
        case .bounceIn:
            first.position.y -= 1; middle.position.y += 0.08
            var rebound = base; rebound.position.y -= 0.035
            points = [(a,first),(a+span*0.62,middle),(a+span*0.82,rebound),(b,last)]
        case .unfoldX, .unfoldY:
            let channel: VisualMotionChannel = self == .unfoldX ? .scaleX : .scaleY
            first.colorValues[channel.rawValue] = max(0.25, base.scalar(channel)*0.25)
            first.opacity = 0
            points = [(a,first),(b,last)]
        case .shrinkOut, .growOut, .exitLeft, .exitRight, .exitUp, .exitDown, .spinOut, .foldX, .foldY:
            switch self {
            case .shrinkOut: last.scale *= 0.55
            case .growOut: last.scale *= 1.45
            case .exitLeft: last.position.x -= 1
            case .exitRight: last.position.x += 1
            case .exitUp: last.position.y -= 1
            case .exitDown: last.position.y += 1
            case .spinOut: last.rotation += 90; last.scale *= 0.65
            case .foldX: last.colorValues[VisualMotionChannel.scaleX.rawValue] = max(0.25, base.scalar(.scaleX)*0.25)
            case .foldY: last.colorValues[VisualMotionChannel.scaleY.rawValue] = max(0.25, base.scalar(.scaleY)*0.25)
            default: break
            }
            last.opacity = 0
            points = [(a,base),(end-span,base),(end,last)]
        case .pan: last.scale *= 1.35; last.position.x -= 0.06; points = [(a,base),(end,last)]
        case .pulse, .breathe, .swayX, .swayY, .shake, .rock, .float, .jump:
            var t = start
            while t < end-0.00001 && points.count < 120 {
                let finish = min(end,t+span)
                middle = base
                var opposite = base
                switch self {
                case .pulse: middle.scale *= 1.13
                case .breathe: middle.scale *= 1.06
                case .swayX: middle.position.x -= 0.045; opposite.position.x += 0.045
                case .swayY: middle.position.y -= 0.045; opposite.position.y += 0.045
                case .shake: middle.position.x -= 0.018; opposite.position.x += 0.018
                case .rock: middle.rotation -= 5; opposite.rotation += 5
                case .float: middle.position.y -= 0.025; middle.rotation -= 2
                case .jump: middle.position.y -= 0.08; middle.scale *= 1.04
                default: break
                }
                if self == .swayX || self == .swayY || self == .shake || self == .rock {
                    points += [(t,base),(t+(finish-t)*0.25,middle),(t+(finish-t)*0.75,opposite),(finish,base)]
                } else {
                    points += [(t,base),((t+finish)/2,middle),(finish,base)]
                }
                t = finish
            }
        }
        if let firstPoint = points.first, firstPoint.0 > start { points.insert((start,base),at:0) }
        if let lastPoint = points.last, lastPoint.0 < end { points.append((end,lastPoint.1)) }
        let animatedAxes = [VisualMotionChannel.scaleX, .scaleY].filter { channel in
            points.contains { abs($0.1.scalar(channel) - base.scalar(channel)) > 0.000001 }
        }
        for (time,value) in points {
            result.add(at:time,value:value,anchor:start,fallback:base)
            for channel in animatedAxes {
                result.set(channel,time:time,point:channel.point(value),anchor:start,initial:channel.point(base))
            }
            result.setEasing("easeInOut",at:time)
        }
        return result
    }
}

enum AdvancedVisualTab: String, CaseIterable, Identifiable {
    case mask, chroma, cutout, blend, animation
    case scale, rotation, position, opacity, volume, speed
    var titleKey: AppString {
        switch self {
        case .mask: return .mask
        case .chroma: return .chromaKey
        case .cutout: return .removeBackground
        case .blend: return .blend_bb07fb
        case .animation: return .animation
        case .scale: return .scale
        case .rotation: return .rotate
        case .position: return .position
        case .opacity: return .opacity
        case .volume: return .volume
        case .speed: return .speed
        }
    }
    var displayKey: String { titleKey.rawValue }
    var id: String { rawValue }
    // 시간 의존 수치 조절만 선택 구간 탐색을 유지합니다.
    var usesSelectionTimeStrip: Bool {
        switch self {
        case .mask, .chroma, .cutout, .blend, .animation: return false
        default: return true
        }
    }

    var layerOnly: Bool {
        switch self {
        case .blend, .rotation, .speed: return true
        default: return false
        }
    }
}

struct AdvancedVisualDraft: Equatable {
    let original: EditClip
    let originalLayer: VideoLayer?
    let compoundScope: CompoundEditScope?
    let compoundTab: AdvancedVisualTab?
    var clip: EditClip
    var layer: VideoLayer?
    let layerBasePosition: CGPoint
    var allClips = false
    var allLayerVolumes = false
    // 동일한 첫 원본 설정의 재선택/초기화도 다른 구성원에 적용합니다.
    var compoundTouched = false
    private(set) var animationPreset: ClipAnimationPreset?
    private(set) var animationSeconds: Double = 0.8
    init(clip: EditClip, layer: VideoLayer? = nil, layerBasePosition: CGPoint = CGPoint(x:0.5,y:0.5), compoundScope: CompoundEditScope? = nil, compoundTab: AdvancedVisualTab? = nil) {
        self.compoundScope = compoundScope; self.compoundTab = compoundTab
        self.original = clip; self.clip = compoundScope?.displayClip ?? clip
        originalLayer = layer; self.layer = layer; self.layerBasePosition = layerBasePosition
    }

    // 시작 효과는 직전 메인 영상의 편집된 마지막 최대 2초를 포함합니다.
    // 종료 효과도 다음 영상까지 끊지 않고, 모든 영상 프리셋은 프로젝트 끝까지
    // 실제 합성을 재생합니다. 원본 트림·전환·키프레임 데이터는 수정하지 않습니다.
    func animationPreviewRange(in index: MainClipTimeIndex) -> ClosedRange<Double> {
        let start = min(index.duration, max(0, layer?.start ?? index.start(of: original.id) ?? index.duration))
        let visibleDuration = min(max(0, index.duration - start), max(0, clip.duration))
        let preset = animationPreset ?? .none
        let offset = preset.previewStartOffset(duration: clip.duration, length: animationSeconds)
        // PIP의 종료 효과가 프로젝트 끝 밖에 있다면 보이는 레이어 시작부터 재생합니다.
        let lower = offset < visibleDuration ? offset : 0
        let context = layer == nil && preset.isEntrance
            ? min(2, index.precedingClip(of: original.id)?.duration ?? 0, start) : 0
        return (start + lower - context)...index.duration
    }
    var mask: AdvancedMask {
        get {
            if let value = clip.advancedMask { return value }
            if let layer, let shape = layer.maskShape ?? (layer.circleMask == true ? "circle" : nil) {
                return AdvancedMask(shape:shape == "circle" ? "ellipse" : shape,scale:layer.maskScale ?? 1,
                                    x:layer.maskX ?? 0.5,y:layer.maskY ?? 0.5,
                                    feather:layer.maskFeather ?? 0,inverted:layer.maskInverted == true)
            }
            return AdvancedMask(shape:"none")
        }
        set {
            clip.advancedMask = newValue.shape == "none" ? nil : newValue
            layer?.maskShape = nil; layer?.circleMask = false
        }
    }
    var chroma: AdvancedChroma {
        get {
            if let value = clip.advancedChroma { return value }
            switch layer?.chromaColor {
            case "red": return AdvancedChroma(red:1,green:0,blue:0)
            case "blue": return AdvancedChroma(red:0,green:0,blue:1)
            default: return AdvancedChroma()
            }
        }
        set { clip.advancedChroma = newValue; layer?.greenScreen = false }
    }
    var chromaEnabled: Bool { clip.advancedChroma != nil || layer?.greenScreen == true }
    mutating func disableChroma() { clip.advancedChroma = nil; layer?.greenScreen = false }
    mutating func animate(_ preset: ClipAnimationPreset, seconds: Double) {
        animationPreset = preset; animationSeconds = seconds
        if var value = layer {
            let base = VisualMotionValue(position: CGPoint(x:value.x ?? layerBasePosition.x,y:value.y ?? layerBasePosition.y),
                                         scale:value.safeScale,rotation:value.rotation ?? 0,opacity:value.safeOpacity)
            value.visualTracks = preset.tracks(start:0,end:clip.duration,length:seconds,base:base) ?? VisualMotionTracks()
            layer = value
        } else {
            clip.mainMotion = preset.tracks(start:clip.start,end:clip.end,length:seconds*min(10, max(0.1, clip.speed)))
            clip.mainPanRange = nil
        }
    }
    // Main video transform adjustments share the existing source-time motion representation.
    // A constant channel uses one point; animated channels are offset without changing key times.
    func adjustmentScale(at time: Double) -> Double {
        if let layer { return layer.scale(at: time) }
        return clip.visualMotion(at: time).scale
    }

    func adjustmentPosition(at time: Double) -> CGPoint {
        if let layer {
            return MotionPoint.position(layer.motion, at: time - layer.start,
                fallback: CGPoint(x: layer.x ?? layerBasePosition.x, y: layer.y ?? layerBasePosition.y))
        }
        return clip.visualMotion(at: time).position
    }

    func adjustmentOpacity(at time: Double) -> Double {
        layer?.opacity(at: time) ?? clip.visualMotion(at: time).opacity
    }

    mutating func setMainMotion(_ channel: VisualMotionChannel, point: CGPoint, localTime: Double,
                                xRange: ClosedRange<Double>, yRange: ClosedRange<Double>? = nil) {
        var tracks = clip.mainMotion ?? VisualMotionTracks()
        let sourceTime = clip.start + min(clip.duration, max(0, localTime)) * min(10, max(0.1, clip.speed))
        if channel == .position, tracks.hasIndependentPosition {
            let fallback = tracks.value(at: sourceTime, fallback: VisualMotionValue()).position
            for axis in [VisualMotionChannel.positionX, .positionY] {
                let target = CGPoint(x: axis == .positionX ? point.x : point.y, y: 0)
                let initial = CGPoint(x: axis == .positionX ? fallback.x : fallback.y, y: 0)
                let range = axis == .positionX ? xRange : (yRange ?? xRange)
                tracks[axis] = MotionPoint.offsetting(tracks[axis], at: sourceTime, to: target,
                    fallback: initial, xRange: range) ?? [MotionPoint(time: clip.start, x: target.x, y: 0)]
            }
            clip.mainMotion = tracks; clip.mainPanRange = nil
            return
        }
        let fallback = channel.point(VisualMotionValue())
        if let existing = MotionPoint.offsetting(tracks[channel], at: sourceTime, to: point, fallback: fallback, xRange: xRange, yRange: yRange),
           !existing.isEmpty {
            tracks[channel] = existing
        } else {
            tracks[channel] = [MotionPoint(time: clip.start, x: Double(point.x), y: Double(point.y))]
        }
        clip.mainMotion = tracks
        if channel == .scale || channel == .position { clip.mainPanRange = nil }
    }

    mutating func setAdjustmentScale(_ value: Double, at time: Double) {
        if layer != nil { layer?.setScale(value, at: time) }
        else { setMainMotion(.scale, point: CGPoint(x: value, y: 0), localTime: time, xRange: 0.25...4) }
    }

    mutating func setAdjustmentPosition(_ value: CGPoint, at time: Double) {
        if var layer {
            let fallback = CGPoint(x: layer.x ?? layerBasePosition.x, y: layer.y ?? layerBasePosition.y)
            layer.setMotionPosition(value, at: time, fallback: fallback)
            self.layer = layer
        } else { setMainMotion(.position, point: value, localTime: time, xRange: -1...2, yRange: -1...2) }
    }

    mutating func resetAdjustmentPosition(at time: Double) {
        if layer != nil { layer?.x = nil; layer?.y = nil; layer?.motion = nil; layer?.motionExtras?.positionX = nil; layer?.motionExtras?.positionY = nil }
        else { setAdjustmentPosition(CGPoint(x: 0.5, y: 0.5), at: time) }
    }

    mutating func setAdjustmentOpacity(_ value: Double, at time: Double) {
        if layer != nil { layer?.setOpacity(value, at: time) }
        else { setMainMotion(.opacity, point: CGPoint(x: value, y: 0), localTime: time, xRange: 0...1) }
    }

    // PIP starts muted; a missing main volume means unity.
    var adjustmentVolume: Double { Double(clip.volume ?? (layer == nil ? 1 : 0)) }

    // 배속 변경 시 기존 레이어 키프레임의 상대 시간을 함께 조정합니다.
    mutating func setLayerSpeed(_ value: Double) {
        guard var layer else { return }
        let next = min(2, max(0.1, value))
        guard next != clip.speed else { return }
        let ratio = min(10, max(0.1, clip.speed)) / next
        var tracks = layer.visualTracks
        for channel in VisualMotionChannel.allCases {
            tracks[channel] = tracks[channel]?.map { point in
                var point = point; point.time *= ratio; return point
            }
        }
        layer.visualTracks = tracks
        clip.speed = next
        layer.clip = clip
        self.layer = layer
    }

    func applying(to project: EditProject) -> EditProject {
        var result = project
        if let scope = compoundScope {
            guard result.compoundEditScope(scope.group) == scope else { return project }
            if compoundTab == .animation, let preset = animationPreset {
                var style = scope.members.first?.compoundAppearance ?? CompoundAppearance()
                var tracks = preset.tracks(start: 0, end: scope.duration, length: animationSeconds,
                    base: style.baseMotion ?? VisualMotionValue()) ?? VisualMotionTracks()
                for channel in VisualMotionChannel.allCases {
                    tracks[channel] = tracks[channel]?.map { point in
                        var point = point; point.time /= scope.duration; return point
                    }
                }
                style.motion = tracks; style.motionWindowStart = nil; style.motionWindowEnd = nil; style.panRange = nil
                _ = result.setCompoundAppearance(scope.group, appearance: style)
            } else if compoundTouched || clip != scope.displayClip {
                _ = result.editCompound(scope) { target in
                    switch compoundTab {
                    case .mask: target.advancedMask = clip.advancedMask
                    case .chroma: target.advancedChroma = clip.advancedChroma
                    case .cutout: target.automaticCutout = clip.automaticCutout
                    default: break
                    }
                }
            }
            return result
        }
        if let originalLayer, var layer,
           let index = project.videoLayers?.firstIndex(where:{ $0 == originalLayer }) {
            layer.clip = clip
            result.videoLayers?[index] = layer
            if allLayerVolumes, var layers = result.videoLayers {
                for i in layers.indices where layers[i].locked != true {
                    layers[i].clip.volume = clip.volume
                }
                result.videoLayers = layers
            }
        } else if originalLayer == nil, let index = result.clips.firstIndex(of:original) {
            result.clips[index] = clip
            if allClips {
                for i in result.clips.indices where i != index {
                    var target = result.clips[i]
                    if clip.advancedMask != original.advancedMask { target.advancedMask = clip.advancedMask }
                    if clip.advancedChroma != original.advancedChroma { target.advancedChroma = clip.advancedChroma }
                    if clip.automaticCutout != original.automaticCutout { target.automaticCutout = clip.automaticCutout }
                    if let animationPreset, clip.mainMotion != original.mainMotion || clip.mainPanRange != original.mainPanRange {
                        // 프리셋을 대상 영상의 원본 시간 범위와 배속에 맞춰 다시 생성합니다.
                        target.mainMotion = animationPreset.tracks(start: target.start, end: target.end,
                            length: animationSeconds * min(10, max(0.1, target.speed)))
                        target.mainPanRange = nil
                    }
                    result.clips[i] = target
                }
            }
        }
        return result
    }
    var hasChanges: Bool {
        clip != (compoundScope?.displayClip ?? original) || layer != originalLayer || compoundTouched || (compoundScope != nil && animationPreset != nil)
    }
}

struct EditTemplate: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let ratio: String
    let filter: String
    let transition: String
    let transitionSeconds: Double
    let animation: ClipAnimationPreset
    let title: String

    static let catalog: [EditTemplate] = [
        .init(id:"vlog",name:AppString.dailyVlog.rawValue,detail:AppString.warmColorsSmoothTransitions.rawValue,ratio:"16:9",filter:"grade_sunlit",transition:"dissolve",transitionSeconds:0.4,animation:.fade,title:"MY DAILY VLOG"),
        .init(id:"reels",name:AppString.shortFormHighlights.rawValue,detail:AppString.portraitFastZoom.rawValue,ratio:"9:16",filter:"grade_crisp",transition:"flash",transitionSeconds:0.2,animation:.pop,title:"HIGHLIGHTS"),
        .init(id:"travel",name:AppString.travelDiary_33b976.rawValue,detail:AppString.vividSceneryPanZoom.rawValue,ratio:"16:9",filter:"grade_fresh",transition:"slide_left",transitionSeconds:0.35,animation:.pan,title:"TRAVEL DIARY"),
        .init(id:"film",name:AppString.vintageFilm.rawValue,detail:AppString.fadedFilmFade.rawValue,ratio:"4:3",filter:"fade",transition:"fade_black",transitionSeconds:0.5,animation:.fade,title:"MEMORIES"),
        .init(id:"food",name:AppString.foodReels.rawValue,detail:AppString.crispFoodZoomIn.rawValue,ratio:"9:16",filter:"warm",transition:"dissolve",transitionSeconds:0.25,animation:.zoomIn,title:"TODAY'S MENU"),
        .init(id:"cinema",name:AppString.cinematic.rawValue,detail:AppString.wideCalmBlackAndWhite.rawValue,ratio:"21:9",filter:"noir",transition:"fade_black",transitionSeconds:0.55,animation:.fade,title:"A SHORT FILM"),
        .init(id:"photo",name:AppString.photoDiary_c0618e.rawValue,detail:AppString.squareAnalog.rawValue,ratio:"1:1",filter:"instant",transition:"dissolve",transitionSeconds:0.55,animation:.pan,title:"PHOTO DIARY"),
        .init(id:"night",name:AppString.night.rawValue,detail:AppString.coolTonesSlide.rawValue,ratio:"16:9",filter:"cool",transition:"slide_up",transitionSeconds:0.35,animation:.slideUp,title:"NIGHT WALK"),
        .init(id:"beauty",name:AppString.beauty.rawValue,detail:AppString.brightSoftCorrection.rawValue,ratio:"9:16",filter:"grade_airy",transition:"soft_flash",transitionSeconds:0.3,animation:.fade,title:"GET READY"),
        .init(id:"review",name:AppString.productReview.rawValue,detail:AppString.cleanColorsPop.rawValue,ratio:"9:16",filter:"grade_clean",transition:"slide_right",transitionSeconds:0.25,animation:.pop,title:"REVIEW"),
        .init(id:"memory",name:AppString.celebrations.rawValue,detail:AppString.emotiveTonesDissolve.rawValue,ratio:"16:9",filter:"grade_soft_day",transition:"dissolve",transitionSeconds:0.6,animation:.pan,title:"SPECIAL DAY"),
        .init(id:"minimal",name:AppString.minimal.rawValue,detail:AppString.naturalColorsGentleEntrance.rawValue,ratio:"1:1",filter:"grade_natural",transition:"dissolve",transitionSeconds:0.3,animation:.fade,title:"MOMENTS")
    ]

    func applying(to project: EditProject, addTitle: Bool) -> EditProject {
        var result = project
        result.canvas = ratio
        for i in result.clips.indices {
            result.clips[i].tintFilter = filter
            result.clips[i].filterIntensity = 0.85
            result.clips[i].lutFile = nil; result.clips[i].lutIntensity = nil
            result.clips[i].mainMotion = animation.tracks(start:result.clips[i].start,end:result.clips[i].end,
                length:min(result.clips[i].end-result.clips[i].start,0.75*min(10, max(0.1, result.clips[i].speed))))
            result.clips[i].mainPanRange = nil
            if i+1 < result.clips.count {
                let seconds = min(transitionSeconds,min(result.clips[i].duration,result.clips[i+1].duration)*0.45)
                result.clips[i].transitionOut = transition
                result.clips[i].transitionTarget = result.clips[i+1].id
                result.clips[i].transitionDuration = seconds
                result.clips[i].transitionBefore = seconds/2
                result.clips[i].transitionAfter = seconds/2
            } else {
                result.clips[i].transitionOut = nil; result.clips[i].transitionTarget = nil
                result.clips[i].transitionDuration = nil; result.clips[i].transitionBefore = nil; result.clips[i].transitionAfter = nil
            }
        }
        if addTitle && result.duration > 0 {
            var overlay = CanvasOverlay(text:FrameLocalization.text(title),x:0.5,y:0.22)
            overlay.visibleFrom = 0; overlay.visibleUntil = min(3,result.duration)
            overlay.textColor = "FFFFFF"; overlay.textShadow = true
            overlay.animationIn = "fade"; overlay.animationInDuration = 0.35
            result.overlays = result.canvasOverlays + [overlay]
        }
        return result
    }
}

// 프로젝트 미디어를 참조하지 않는 재사용 가능한 스타일입니다.
struct UserEditTemplate: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var ratio: String?
    var grade: ClipColorGrade
    var canvasScale: Double?
    var canvasFill: Bool?
    var canvasX: Double?
    var canvasY: Double?
    var canvasCenterX: Double?
    var canvasCenterY: Double?
    var alignment: Double?
    var backdrop: String?
    var includesBackdrop: Bool
    var motion: VisualMotionTracks?
    var panRange: VisualPanRange?
    var transitionKind: String?
    var transitionBefore: Double
    var transitionAfter: Double

    init(name: String, project: EditProject, clipID: UUID? = nil) {
        self.name = name
        let clip = project.clips.first { $0.id == clipID } ?? project.clips.first
        ratio = project.canvas
        var capturedGrade = clip.map { ClipColorGrade($0) } ?? ClipColorGrade()
        // 원본 프로젝트에 종속된 사용자 LUT 및 사진 배경은 복사하지 않습니다.
        capturedGrade.lutFile = nil; capturedGrade.lutIntensity = nil
        grade = capturedGrade
        canvasScale = clip?.canvasScale; canvasFill = clip?.canvasFill
        canvasX = clip?.canvasX; canvasY = clip?.canvasY
        canvasCenterX = clip?.canvasCenterX; canvasCenterY = clip?.canvasCenterY
        alignment = clip?.alignment
        let portableBackdrop = clip?.backgroundFile == nil && clip?.backdrop != "image"
        includesBackdrop = portableBackdrop
        backdrop = portableBackdrop ? clip?.backdrop : nil
        motion = nil; panRange = nil
        transitionKind = nil; transitionBefore = 0; transitionAfter = 0
        let timings = TransitionTiming.resolved(project.clips)
        if let index = project.clips.firstIndex(where: { $0.id == clip?.id }),
           timings.indices.contains(index), let timing = timings[index] {
            transitionKind = timing.kind; transitionBefore = timing.before; transitionAfter = timing.after
        } else if let timing = timings.compactMap({ $0 }).first {
            transitionKind = timing.kind; transitionBefore = timing.before; transitionAfter = timing.after
        }
        if let clip, clip.end > clip.start {
            let span = clip.end - clip.start
            if let source = clip.mainMotion {
                var normalized = VisualMotionTracks()
                for channel in VisualMotionChannel.allCases {
                    normalized[channel] = MotionPoint.slice(source[channel], from: clip.start, to: clip.end)?.map {
                        var point = $0; point.time = min(1, max(0, point.time / span)); return point
                    }
                }
                motion = normalized.isEmpty ? nil : normalized
            }
            if let range = clip.mainPanRange {
                panRange = VisualPanRange(start: min(1,max(0,(range.start-clip.start)/span)),
                                          end: min(1,max(0,(range.end-clip.start)/span)))
            }
        }
    }

    func applying(to project: EditProject) -> EditProject {
        var result = project
        result.canvas = ratio
        for index in result.clips.indices {
            var clip = result.clips[index]
            grade.apply(to: &clip)
            clip.canvasScale = canvasScale; clip.canvasFill = canvasFill
            clip.canvasX = canvasX; clip.canvasY = canvasY
            clip.canvasCenterX = canvasCenterX; clip.canvasCenterY = canvasCenterY; clip.alignment = alignment
            if includesBackdrop { clip.backdrop = backdrop; clip.backgroundFile = nil }
            let span = max(0, clip.end - clip.start)
            if var tracks = motion {
                for channel in VisualMotionChannel.allCases {
                    tracks[channel] = tracks[channel]?.map {
                        var point = $0; point.time = clip.start + min(1,max(0,point.time))*span; return point
                    }
                }
                clip.mainMotion = tracks
            } else { clip.mainMotion = nil }
            clip.mainPanRange = panRange.map { range in
                VisualPanRange(start: clip.start + range.start*span, end: clip.start + range.end*span)
            }
            clip.transitionOut = nil; clip.transitionTarget = nil; clip.transitionDuration = nil
            clip.transitionBefore = nil; clip.transitionAfter = nil
            if index+1 < result.clips.count, let kind = transitionKind, TransitionCatalog.byID[kind] != nil {
                let next = result.clips[index+1]
                let before = TransitionTiming.safe(transitionBefore, maximum: clip.duration*0.45)
                let after = TransitionTiming.safe(transitionAfter, maximum: next.duration*0.45)
                if before+after > 0.001 {
                    clip.transitionOut = kind; clip.transitionTarget = next.id
                    clip.transitionBefore = before; clip.transitionAfter = after; clip.transitionDuration = before+after
                }
            }
            result.clips[index] = clip
        }
        return result
    }
}

// 홈, 편집, 설정에서 같은 카탈로그와 선택 ID를 사용합니다.
enum ProjectTemplateChoice: Identifiable, Equatable {
    case basic
    case builtIn(EditTemplate)
    case user(UserEditTemplate)

    static let askID = "ask"
    static let basicID = "basic"
    static let defaultKey = "defaultEditingTemplateID"
    static let titleKey = "defaultEditingTemplateAddTitle"
    static let userTemplatesKey = "userEditingTemplates"

    var id: String {
        switch self {
        case .basic: return Self.basicID
        case .builtIn(let item): return item.id
        case .user(let item): return "user:" + item.id.uuidString
        }
    }
    var name: String {
        switch self { case .basic: return AppString.basicEditing.rawValue; case .builtIn(let item): return item.name; case .user(let item): return item.name }
    }
    // 사용자 템플릿 이름은 번역 키로 해석하지 않습니다.
    func displayName(language: String? = nil) -> String {
        if case .user(let item) = self { return item.name }
        return FrameLocalization.text(name, language: language)
    }
    var detail: String {
        switch self {
        case .basic: return AppString.editFreelyWithoutAPresetStyle.rawValue
        case .builtIn(let item): return item.detail
        case .user: return AppString.savedCanvasColorsTransitionsAndMotion.rawValue
        }
    }
    var ratioLabel: String {
        switch self { case .basic: return AppString.original.rawValue; case .builtIn(let item): return item.ratio; case .user(let item): return item.ratio ?? AppString.original.rawValue }
    }
    var grade: ClipColorGrade {
        switch self {
        case .basic: return ClipColorGrade()
        case .builtIn(let item):
            var result = ClipColorGrade(); result.tintFilter = item.filter; result.filterIntensity = 0.85; return result
        case .user(let item): return item.grade
        }
    }
    var supportsIntro: Bool { if case .builtIn = self { return true }; return false }
    static func decodeUsers(_ data: Data) -> [UserEditTemplate] {
        (try? JSONDecoder().decode([UserEditTemplate].self, from: data)) ?? []
    }
    static func encodeUsers(_ values: [UserEditTemplate]) -> Data? { try? JSONEncoder().encode(values) }
    static func choices(users: [UserEditTemplate]) -> [ProjectTemplateChoice] {
        [ProjectTemplateChoice.basic] + EditTemplate.catalog.map { .builtIn($0) } + users.map { .user($0) }
    }
    static func resolve(_ id: String, users: [UserEditTemplate]) -> ProjectTemplateChoice? {
        choices(users: users).first { $0.id == id }
    }

    func applying(to project: EditProject, addTitle: Bool, isNew: Bool = false) -> EditProject {
        var result = project
        switch self {
        case .basic:
            if !isNew {
                // 기본 편집으로 바꿀 때 템플릿이 다루는 스타일만 초기화하고 원본/레이어는 보존합니다.
                result.canvas = nil
                for i in result.clips.indices {
                    result.clips[i].tintFilter = nil; result.clips[i].filterIntensity = nil
                    result.clips[i].lutFile = nil; result.clips[i].lutIntensity = nil
                    result.clips[i].mainMotion = nil; result.clips[i].mainPanRange = nil
                    result.clips[i].transitionOut = nil; result.clips[i].transitionTarget = nil
                    result.clips[i].transitionBefore = nil; result.clips[i].transitionAfter = nil
                    result.clips[i].transitionDuration = nil
                }
            }
        case .builtIn(let item): result = item.applying(to: project, addTitle: addTitle)
        case .user(let item): result = item.applying(to: project)
        }
        result.recentTemplateID = id
        return result
    }
}

enum DerivedClipEdit {
    static func retimed(_ original: EditClip, file: String, duration: Double, type: AdvancedTimeAction,
                        timeMap: (Double) -> Double, silent: Bool = false) -> EditClip {
        var result = original
        result.fileName = file; result.sourceDuration = duration; result.sourceStart = nil; result.stillImage = nil
        result.start = 0; result.end = duration; result.speed = 1; result.derivedEditType = type
        let oldRate = min(10, max(0.1, original.speed))
        func mapped(_ value: Double) -> Double { min(duration,max(0,timeMap(value))) }
        if var tracks = original.mainMotion {
            for channel in VisualMotionChannel.allCases {
                guard let points = tracks[channel], !points.isEmpty else { continue }
                let sampleTimes = ([original.start,original.end]+points.map(\.time).filter{ $0 >= original.start && $0 <= original.end }).sorted()
                tracks[channel] = sampleTimes.map { t in
                    let p = MotionPoint.position(points,at:t,fallback:.zero)
                    return MotionPoint(time:mapped(t),x:p.x,y:p.y,easing:"easeInOut")
                }
            }
            result.mainMotion = tracks
        }
        if let pan = original.mainPanRange {
            let a = mapped(pan.start), b = mapped(pan.end)
            result.mainPanRange = VisualPanRange(start:min(a,b),end:max(a,b))
        }
        func effect(_ value: ClipEffect) -> ClipEffect? {
            var next = value
            let a = mapped(original.start + value.start*oldRate), b = mapped(original.start + value.end*oldRate)
            next.start = min(a,b); next.end = max(a,b)
            return next.end > next.start ? next : nil
        }
        if let kind = original.visualEffect, let next = effect(ClipEffect(kind:kind,start:original.effectStart ?? 0,end:original.effectEnd ?? original.duration)) {
            result.effectStart = next.start; result.effectEnd = next.end
        } else { result.visualEffect = nil; result.effectStart = nil; result.effectEnd = nil }
        result.additionalEffects = original.additionalEffects?.compactMap(effect)
        result.originalAudioSettings?.volumePoints = original.originalAudioSettings?.volumePoints?.map {
            AudioVolumePoint(sourceTime:mapped($0.sourceTime),value:$0.value)
        }.sorted { $0.sourceTime < $1.sourceTime }
        result.originalAudioSettings?.balancePoints = original.originalAudioSettings?.balancePoints?.map {
            AudioBalancePoint(sourceTime:mapped($0.sourceTime),value:$0.value)
        }.sorted { $0.sourceTime < $1.sourceTime }
        if silent { result.originalAudioDetached = true; result.originalAudioSettings = nil; result.volume = 0 }
        return result
    }

    static func slice(_ clip: EditClip, from start: Double, to end: Double, id: UUID) -> EditClip {
        var result = clip; result.id = id
        if start > 0 || end < clip.duration { result.splitFragment = true }
        let speed = min(10, max(0.1, clip.speed))
        result.start = clip.start+start*speed; result.end = clip.start+end*speed
        if start > 0 { result.fadeIn = nil; result.originalAudioSettings?.fadeInDuration = nil; result.originalAudioSettings?.fadeInCurve = nil }
        if end < clip.duration { result.transitionOut = nil; result.transitionTarget = nil
            result.transitionDuration = nil; result.transitionBefore = nil; result.transitionAfter = nil
            result.originalAudioSettings?.fadeOutDuration = nil; result.originalAudioSettings?.fadeOutCurve = nil
        }
        if let kind = clip.visualEffect {
            if let next = ClipEffect(kind:kind,start:clip.effectStart ?? 0,end:clip.effectEnd ?? clip.duration).slice(start..<end) {
                result.effectStart = next.start; result.effectEnd = next.end
            } else { result.visualEffect = nil; result.effectStart = nil; result.effectEnd = nil }
        }
        result.additionalEffects = clip.additionalEffects?.compactMap { $0.slice(start..<end) }
        return result
    }

    static func freeze(_ clip: EditClip, file: String, seconds: Double, duration: Double) -> EditClip {
        let source = clip.start+seconds*min(10, max(0.1, clip.speed))
        var result = retimed(clip,file:file,duration:duration,type:.freeze,timeMap:{ _ in 0 },silent:true)
        result.id = UUID(); result.stillImage = true
        result.photoLibrarySource = nil; result.splitFragment = nil
        result.visualEffect = nil; result.additionalEffects = nil; result.fadeIn = nil
        result.transitionOut = nil; result.transitionTarget = nil; result.transitionDuration = nil
        result.transitionBefore = nil; result.transitionAfter = nil; result.mainPanRange = nil
        if let tracks = clip.mainMotion {
            var staticTracks = VisualMotionTracks()
            let value = tracks.value(at:source,fallback:VisualMotionValue(colorValues: clip.motionPropertyFallback))
            staticTracks.add(at:0,value:value,anchor:0,fallback:value)
            for channel in VisualMotionChannel.colorChannels + VisualMotionChannel.propertyChannels where tracks[channel]?.isEmpty == false {
                let point = channel.point(value)
                staticTracks.set(channel, time: 0, point: point, anchor: 0, initial: point)
            }
            result.mainMotion = staticTracks
        }
        return result
    }
}

extension EditProject {
    @discardableResult
    mutating func replaceRetime(original: EditClip, updated: EditClip) -> Bool {
        guard let index = clips.firstIndex(of:original), updated.id == original.id,
              updated.duration.isFinite, updated.duration > 0.02 else { return false }
        let boundary = clips.prefix(index).reduce(0.0) { $0+$1.duration }+original.duration
        clips[index] = updated
        shiftLayers(startingAt:boundary,by:updated.duration-original.duration)
        return true
    }

    @discardableResult
    mutating func insertFreeze(original: EditClip, frozen: EditClip, at local: Double) -> Bool {
        guard let index = clips.firstIndex(of:original), local.isFinite, frozen.duration > 0.02 else { return false }
        let length = original.duration
        var position = min(length,max(0,local))
        // 너무 짧은 영상 조각은 만들지 않습니다.
        if position < 0.04 { position = 0 }
        if length-position < 0.04 { position = length }
        let boundary = clips.prefix(index).reduce(0.0) { $0+$1.duration }+position
        var pieces: [EditClip] = []
        if position > 0 {
            var left = DerivedClipEdit.slice(original,from:0,to:position,id:original.id)
            left.transitionOut = nil; left.transitionTarget = nil; left.transitionDuration = nil
            left.transitionBefore = nil; left.transitionAfter = nil
            pieces.append(left)
        }
        var still = frozen
        if position == length {
            still.transitionOut = original.transitionOut; still.transitionTarget = original.transitionTarget
            still.transitionDuration = original.transitionDuration; still.transitionBefore = original.transitionBefore
            still.transitionAfter = original.transitionAfter
        }
        pieces.append(still)
        if position < length {
            pieces.append(DerivedClipEdit.slice(original,from:position,to:length,id:position == 0 ? original.id : UUID()))
        }
        if position == 0, index > 0, clips[index-1].transitionTarget == original.id {
            clips[index-1].transitionTarget = still.id
        }
        clips.replaceSubrange(index...index,with:pieces)
        shiftLayers(startingAt:boundary,by:frozen.duration)
        return true
    }
}
