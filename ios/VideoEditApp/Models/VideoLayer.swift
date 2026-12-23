import Foundation
import CoreMedia
import AVFoundation

// 레이아웃은 픽셀 대신 캔버스 좌상단 기준 정규화 좌표로 저장합니다.
struct VideoLayoutCell: Codable, Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let fill: Bool

    var safeWidth: Double { width.isFinite ? min(1,max(0.02,width)) : 0.29 }
    var safeHeight: Double { height.isFinite ? min(1,max(0.02,height)) : 0.26 }
    var center: CGPoint {
        CGPoint(x: x.isFinite ? min(1,max(0,x)) : 0.5, y: y.isFinite ? min(1,max(0,y)) : 0.5)
    }

    func size(in canvas: CGSize) -> CGSize {
        CGSize(width:canvas.width*safeWidth,height:canvas.height*safeHeight)
    }
}

enum VideoLayoutPreset: String, CaseIterable, Identifiable {
    case free, topLeft, topRight, bottomLeft, bottomRight, sideBySide, stacked, grid
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: return AppString.freePip.rawValue
        case .topLeft: return AppString.topLeft_5f86f2.rawValue
        case .topRight: return AppString.topRight.rawValue
        case .bottomLeft: return AppString.bottomLeft.rawValue
        case .bottomRight: return AppString.bottomRight_caf148.rawValue
        case .sideBySide: return AppString.sideBySideSplit.rawValue
        case .stacked: return AppString.topBottomSplit.rawValue
        case .grid: return AppString.fourWayCollage.rawValue
        }
    }
    var icon: String {
        switch self {
        case .free, .topLeft, .topRight, .bottomLeft, .bottomRight: return "rectangle.on.rectangle"
        case .sideBySide: return "rectangle.split.2x1"
        case .stacked: return "rectangle.split.1x2"
        case .grid: return "square.grid.2x2"
        }
    }
    var cells: [VideoLayoutCell] {
        func pip(_ x: Double, _ y: Double) -> VideoLayoutCell {
            VideoLayoutCell(x:x,y:y,width:0.29,height:0.26,fill:false)
        }
        func split(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> VideoLayoutCell {
            VideoLayoutCell(x:x,y:y,width:w,height:h,fill:true)
        }
        switch self {
        case .free: return []
        case .topLeft: return [pip(0.185,0.17)]
        case .topRight: return [pip(0.815,0.17)]
        case .bottomLeft: return [pip(0.185,0.83)]
        case .bottomRight: return [pip(0.815,0.83)]
        case .sideBySide: return [split(0.25,0.5,0.5,1),split(0.75,0.5,0.5,1)]
        case .stacked: return [split(0.5,0.25,1,0.5),split(0.5,0.75,1,0.5)]
        case .grid: return [split(0.25,0.25,0.5,0.5),split(0.75,0.25,0.5,0.5),
                            split(0.25,0.75,0.5,0.5),split(0.75,0.75,0.5,0.5)]
        }
    }
    var requiredMediaCount: Int? { self == .free ? nil : cells.count }

    func cells(splitRatio: Double) -> [VideoLayoutCell] {
        let ratio = splitRatio.isFinite ? min(0.8,max(0.2,splitRatio)) : 0.5
        switch self {
        case .sideBySide:
            return [VideoLayoutCell(x:ratio/2,y:0.5,width:ratio,height:1,fill:true),
                    VideoLayoutCell(x:(1+ratio)/2,y:0.5,width:1-ratio,height:1,fill:true)]
        case .stacked:
            return [VideoLayoutCell(x:0.5,y:ratio/2,width:1,height:ratio,fill:true),
                    VideoLayoutCell(x:0.5,y:(1+ratio)/2,width:1,height:1-ratio,fill:true)]
        default: return cells
        }
    }

    var supportsSplitRatio: Bool { self == .sideBySide || self == .stacked }

    // 프리셋은 메인 트랙과 원본 파일은 건드리지 않고 독립 편집 가능한 레이어만 생성합니다.
    // 셀 레이아웃은 같은 시작/끝 시각을 사용하여 짧은 소스가 끝났을 때 빈 칸이 생기지 않습니다.
    func layers(from clips: [EditClip], start: Double, projectDuration: Double, splitRatio: Double = 0.5) -> [VideoLayer]? {
        guard !clips.isEmpty, start.isFinite, projectDuration.isFinite, start >= 0,
              projectDuration-start > 0.02,
              clips.allSatisfy({ $0.duration.isFinite && $0.duration > 0.02 }) else { return nil }
        if let count = requiredMediaCount, count != clips.count { return nil }
        let common = min(projectDuration-start,clips.map(\.duration).min() ?? 0)
        return clips.enumerated().map { index, input in
            var clip = input
            clip.volume = 0
            if self != .free {
                clip.end = min(clip.end,clip.start + common*min(10,max(0.25,clip.speed)))
                let cell = cells(splitRatio:splitRatio)[index]
                var layer = VideoLayer(clip:clip,start:start)
                layer.layoutCell = cell
                layer.x = cell.center.x; layer.y = cell.center.y
                return layer
            }
            return VideoLayer(clip:clip,start:start)
        }
    }
}

struct VideoLayer: Codable, Identifiable, Equatable {
    var id: UUID { clip.id }
    var clip: EditClip
    var start: Double
    var timelineRowID: UUID? = nil
    var motion: [MotionPoint]? = nil
    var scaleMotion: [MotionPoint]? = nil
    var rotationMotion: [MotionPoint]? = nil
    var opacityMotion: [MotionPoint]? = nil
    var motionExtras: VisualMotionTracks? = nil
    var greenScreen: Bool? = nil
    var chromaColor: String? = nil
    var chromaStrength: Double? = nil
    var circleMask: Bool? = nil
    var maskShape: String? = nil
    var maskFeather: Double? = nil
    var maskInverted: Bool? = nil
    var maskScale: Double? = nil
    var maskX: Double? = nil
    var maskY: Double? = nil
    var blendMode: String? = nil
    var rotation: Double? = nil
    var x: Double? = nil
    var y: Double? = nil
    var scale: Double? = nil
    // 일반 편집의 비율 잠금 해제는 새 키 없이 정적 독립 배율을 저장합니다.
    var axisScaleX: Double? = nil
    var axisScaleY: Double? = nil
    var opacity: Double? = nil
    var layoutIndex: Int? = nil
    var layoutCell: VideoLayoutCell? = nil
    var hidden: Bool? = nil
    var locked: Bool? = nil

    var safeScale: Double { min(3, max(0.4, scale ?? 1)) }
    var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }

    mutating func move(to range: ClosedRange<Double>) {
        let visibleLength = range.upperBound - range.lowerBound
        // 기존 프로젝트에서 영상 끝에 가려져 있던 소스 길이가 이동하면서 늘어나지 않게 합니다.
        if clip.duration > visibleLength + 0.000001 {
            clip.end = min(clip.end, clip.start + visibleLength * min(10, max(0.25, clip.speed)))
        }
        start = range.lowerBound
        // PIP의 키프레임은 클립 상대 시간이라 별도의 시간 이동이 필요하지 않습니다.
    }

    func chromaCube() -> Data {
        let strength = min(1, max(0, chromaStrength ?? 0.5))
        let threshold = Float(0.18 - strength * 0.26)
        var values: [Float] = []
        values.reserveCapacity(32 * 32 * 32 * 4)
        for blue in 0..<32 { for green in 0..<32 { for red in 0..<32 {
            let r = Float(red) / 31, g = Float(green) / 31, b = Float(blue) / 31
            let difference: Float
            switch chromaColor {
            case "blue": difference = b - max(r, g)
            case "red": difference = r - max(g, b)
            default: difference = g - max(r, b)
            }
            let alpha = 1 - min(1, max(0, (difference - threshold) / 0.23))
            values.append(contentsOf: [r * alpha, g * alpha, b * alpha, alpha])
        } } }
        return values.withUnsafeBytes { Data($0) }
    }

    func scale(at time: Double) -> Double { min(3, max(0.4, MotionPoint.position(scaleMotion, at: time - start, fallback: CGPoint(x: safeScale, y: 0)).x)) }
    func rotation(at time: Double) -> Double { MotionPoint.position(rotationMotion, at: time - start, fallback: CGPoint(x: rotation ?? 0, y: 0)).x }
    func opacity(at time: Double) -> Double { min(1, max(0, MotionPoint.position(opacityMotion, at: time - start, fallback: CGPoint(x: safeOpacity, y: 0)).x)) }
    mutating func setScale(_ value: Double, at time: Double) {
        scaleMotion = MotionPoint.offsetting(scaleMotion,at:time-start,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeScale,y:0),xRange:0.4...3)
        scale = value
    }
    mutating func setRotation(_ value: Double, at time: Double) {
        rotationMotion = MotionPoint.offsetting(rotationMotion,at:time-start,to:CGPoint(x:value,y:0),fallback:CGPoint(x:rotation ?? 0,y:0))
        rotation = value
    }
    mutating func setOpacity(_ value: Double, at time: Double) {
        opacityMotion = MotionPoint.offsetting(opacityMotion,at:time-start,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeOpacity,y:0),xRange:0...1)
        opacity = value
    }
    mutating func sliceMotion(from: Double, to: Double) {
        var tracks = visualTracks
        tracks.sliceTimes(from: from, to: to)
        visualTracks = tracks
    }

    func canSplit(at time: Double, projectDuration: Double) -> Bool {
        guard locked != true, hidden != true, time.isFinite else { return false }
        return time - start > 0.12 && min(start + clip.duration, projectDuration) - time > 0.12
    }

    func split(at time: Double, projectDuration: Double, layoutIndex index: Int) -> (VideoLayer, VideoLayer)? {
        guard canSplit(at: time, projectDuration: projectDuration) else { return nil }
        let elapsed = time - start
        var left = self, right = self
        left.layoutIndex = layoutIndex ?? index
        right.layoutIndex = left.layoutIndex
        left.clip = DerivedClipEdit.slice(clip, from: 0, to: elapsed, id: id)
        right.clip = DerivedClipEdit.slice(clip, from: elapsed, to: clip.duration, id: UUID())
        left.sliceMotion(from: 0, to: elapsed)
        right.sliceMotion(from: elapsed, to: clip.duration)
        right.start = time
        return (left, right)
    }

    // 기본 분할 셀은 화면 비율 변경에도 중앙 채우기 크롭을 다시 계산합니다.
    // 사용자가 명시적으로 크롭한 경우에는 그 구도를 존중하고 셀 안에 맞춥니다.
    func resolvedCrop(in canvas: CGSize, source: CGSize) -> ClipCrop? {
        if let crop = clip.crop { return crop.normalized }
        guard let cell = layoutCell, cell.fill else { return nil }
        let target = cell.size(in:canvas)
        let stage = ClipCropGeometry.stageSize(source:source,degrees:clip.rotationDegrees ?? 0)
        guard target.width > 0, target.height > 0, stage.width > 0, stage.height > 0 else { return nil }
        return ClipCrop.full.fitted(aspect:target.width/target.height,in:stage)
    }

    func fittedSize(in canvas: CGSize, source: CGSize) -> CGSize {
        var placed = clip
        placed.crop = resolvedCrop(in:canvas,source:source)
        let content = ClipCropGeometry.contentSize(source: source, clip: placed)
        guard content.width > 0, content.height > 0 else { return .zero }
        let region = layoutCell?.size(in:canvas) ?? CGSize(width:canvas.width*0.29,height:canvas.height*0.26)
        let factor = min(region.width / content.width, region.height / content.height) * safeScale
        return CGSize(width: content.width * factor, height: content.height * factor)
    }
    func defaultPosition(index: Int, in canvas: CGSize, size: CGSize) -> CGPoint {
        if let cell = layoutCell { return CGPoint(x:x ?? cell.center.x,y:y ?? cell.center.y) }
        let slot = max(0, layoutIndex ?? index)
        return CGPoint(x: x ?? (0.04 + Double(slot % 3) * 0.315 + size.width / max(1, canvas.width) / 2),
                       y: y ?? (0.04 + Double((slot / 3) % 3) * 0.29 + size.height / max(1, canvas.height) / 2))
    }
    func position(index: Int, in canvas: CGSize, size: CGSize, at time: Double) -> CGPoint {
        motionValue(at: time, position: defaultPosition(index: index, in: canvas, size: size)).position
    }
}
