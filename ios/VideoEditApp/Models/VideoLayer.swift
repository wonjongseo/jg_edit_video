import Foundation
import CoreMedia
import AVFoundation

struct VideoLayer: Codable, Identifiable, Equatable {
    var id: UUID { clip.id }
    var clip: EditClip
    var start: Double
    var motion: [MotionPoint]? = nil
    var scaleMotion: [MotionPoint]? = nil
    var rotationMotion: [MotionPoint]? = nil
    var opacityMotion: [MotionPoint]? = nil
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
    var opacity: Double? = nil
    var layoutIndex: Int? = nil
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
        motion = MotionPoint.slice(motion, from: from, to: to)
        scaleMotion = MotionPoint.slice(scaleMotion, from: from, to: to)
        rotationMotion = MotionPoint.slice(rotationMotion, from: from, to: to)
        opacityMotion = MotionPoint.slice(opacityMotion, from: from, to: to)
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

    func fittedSize(in canvas: CGSize, source: CGSize) -> CGSize {
        let content = ClipCropGeometry.contentSize(source: source, clip: clip)
        guard content.width > 0, content.height > 0 else { return .zero }
        let factor = min(canvas.width * 0.29 / content.width, canvas.height * 0.26 / content.height) * safeScale
        return CGSize(width: content.width * factor, height: content.height * factor)
    }
    func defaultPosition(index: Int, in canvas: CGSize, size: CGSize) -> CGPoint {
        let slot = max(0, layoutIndex ?? index)
        return CGPoint(x: x ?? (0.04 + Double(slot % 3) * 0.315 + size.width / max(1, canvas.width) / 2),
                       y: y ?? (0.04 + Double((slot / 3) % 3) * 0.29 + size.height / max(1, canvas.height) / 2))
    }
    func position(index: Int, in canvas: CGSize, size: CGSize, at time: Double) -> CGPoint {
        MotionPoint.position(motion, at: time - start, fallback: defaultPosition(index: index, in: canvas, size: size))
    }
}
