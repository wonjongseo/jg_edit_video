import Foundation
import CoreMedia
import AVFoundation

struct CanvasOverlay: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String?
    var x: Double
    var y: Double

    var motion: [MotionPoint]? = nil
    var visibleFrom: Double? = nil
    var visibleUntil: Double? = nil
    // 선택형 필드로 기존 프로젝트 JSON을 그대로 읽을 수 있습니다.
    var scale: Double? = nil
    var rotation: Double? = nil
    var opacity: Double? = nil
    var style: String? = nil
    var sticker: String? = nil
    var gifFile: String? = nil
    var textColor: String? = nil
    var fontName: String? = nil
    var textAlignment: String? = nil
    var letterSpacing: Double? = nil
    var isItalic: Bool? = nil
    var isUnderlined: Bool? = nil
    var outline: Bool? = nil
    var animationIn: String? = nil
    var animationOut: String? = nil
    var animationLoop: String? = nil

    var safeScale: Double { min(2, max(0.35, scale ?? 1)) }
    var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }
    var safeRotation: Double { rotation ?? 0 }
    var label: String { text ?? sticker ?? "반짝이" }

    func interval(duration: Double) -> ClosedRange<Double> {
        let lower = min(duration, max(0, visibleFrom ?? 0))
        return lower...max(lower, min(duration, visibleUntil ?? duration))
    }

    func size(in canvas: CGSize) -> CGSize {
        let edge = min(canvas.width, canvas.height)
        let w = text == nil ? edge * 0.27 : min(canvas.width * 0.86, edge * 0.84)
        let h = text == nil ? edge * 0.27 : edge * 0.16
        return CGSize(width: min(canvas.width, w * safeScale), height: min(canvas.height, h * safeScale))
    }
}

// 미리보기와 출력에서 동일한 시간 기반 애니메이션을 사용합니다.
struct OverlayAnimationState {
    var opacity: Double = 1
    var scale: Double = 1
    var x: Double = 0
    var y: Double = 0

    static func value(for item: CanvasOverlay, time: Double, duration: Double) -> OverlayAnimationState {
        let interval = item.interval(duration: duration)
        let length = max(0.001, interval.upperBound - interval.lowerBound)
        let span = min(0.5, length / 2)
        let incoming = min(1, max(0, (time - interval.lowerBound) / span))
        let outgoing = min(1, max(0, (interval.upperBound - time) / span))
        var result = OverlayAnimationState()
        func apply(_ kind: String?, _ progress: Double) {
            switch kind {
            case "fade": result.opacity *= progress
            case "zoom": result.scale *= 0.3 + 0.7 * progress
            case "left": result.x -= 0.18 * (1 - progress)
            case "right": result.x += 0.18 * (1 - progress)
            case "up": result.y -= 0.18 * (1 - progress)
            case "down": result.y += 0.18 * (1 - progress)
            default: break
            }
        }
        apply(item.animationIn, incoming)
        apply(item.animationOut, outgoing)
        let phase = max(0, time - interval.lowerBound) * 2 * Double.pi
        switch item.animationLoop {
        case "pulse": result.scale *= 1 + 0.1 * sin(phase)
        case "float": result.y += 0.025 * sin(phase)
        case "blink": result.opacity *= 0.65 + 0.35 * sin(phase)
        default: break
        }
        return result
    }
}

struct VideoLayer: Codable, Identifiable, Equatable {
    var id: UUID { clip.id }
    var clip: EditClip
    var start: Double
    var motion: [MotionPoint]? = nil
    var greenScreen: Bool? = nil
    var circleMask: Bool? = nil
    var x: Double? = nil
    var y: Double? = nil
    var scale: Double? = nil
    var opacity: Double? = nil

    var safeScale: Double { min(3, max(0.4, scale ?? 1)) }
    var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }

    func fittedSize(in canvas: CGSize, source: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return .zero }
        let factor = min(canvas.width * 0.29 / source.width, canvas.height * 0.26 / source.height) * safeScale
        return CGSize(width: source.width * factor, height: source.height * factor)
    }
    func defaultPosition(index: Int, in canvas: CGSize, size: CGSize) -> CGPoint {
        CGPoint(x: x ?? (0.04 + Double(index % 3) * 0.315 + size.width / max(1, canvas.width) / 2),
                y: y ?? (0.04 + Double((index / 3) % 3) * 0.29 + size.height / max(1, canvas.height) / 2))
    }
    func position(index: Int, in canvas: CGSize, size: CGSize, at time: Double) -> CGPoint {
        MotionPoint.position(motion, at: time - start, fallback: defaultPosition(index: index, in: canvas, size: size))
    }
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
    var backdrop: String? = nil
    var alignment: Double? = nil
    var canvasScale: Double? = nil
    var canvasX: Double? = nil
    var canvasY: Double? = nil
    var backgroundFile: String? = nil
    var tintFilter: String? = nil
    var rotationDegrees: Double? = nil
    var mirrored: Bool? = nil
    var transitionOut: String? = nil
    var transitionTarget: UUID? = nil
    var transitionDuration: Double? = nil
    // 클립 경계 앞과 뒤에 적용할 전환 시간입니다.
    var transitionBefore: Double? = nil
    var transitionAfter: Double? = nil

    var duration: Double { max(0, end - start) / min(2, max(speed, 0.25)) }
    var sourceDuration: Double
    var sourceStart: Double? = nil

    init(id: UUID = UUID(), fileName: String, sourceDuration: Double, start: Double = 0, end: Double, speed: Double = 1) {
        self.id = id; self.fileName = fileName; self.sourceDuration = sourceDuration
        self.start = start; self.end = end; self.speed = speed; self.sourceStart = start > 0 ? start : nil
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
}

struct EditProject: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var schemaVersion: Int = 1
    var name: String
    var createdAt: Date = .now
    var modifiedAt: Date = .now
    var clips: [EditClip]
    var canvas: String? = nil
    var titleOverlay: String? = nil
    var sparkleOverlay: Bool? = nil
    var cues: [AudioCue]? = nil
    var musicStart: Double? = nil
    var musicFile: String? = nil
    var overlays: [CanvasOverlay]? = nil
    var videoLayers: [VideoLayer]? = nil

    var canvasOverlays: [CanvasOverlay] {
        if let overlays { return overlays }
        var legacy: [CanvasOverlay] = []
        if let titleOverlay, !titleOverlay.isEmpty { legacy.append(CanvasOverlay(text: titleOverlay, x: 0.5, y: 0.87)) }
        if sparkleOverlay == true { legacy.append(CanvasOverlay(text: nil, x: 0.82, y: 0.17)) }
        return legacy
    }

    var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    static func == (lhs: EditProject, rhs: EditProject) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct EditorSnapshot: Codable, Equatable {
    var clips: [EditClip]
    var canvas: String? = nil
    var titleOverlay: String? = nil
    var sparkleOverlay: Bool? = nil
    var cues: [AudioCue]? = nil
    var musicStart: Double? = nil
    var musicFile: String? = nil
    var overlays: [CanvasOverlay]? = nil
    var videoLayers: [VideoLayer]? = nil
    var name: String
}

struct EditorHistory: Codable, Equatable {
    var undo: [EditorSnapshot] = []
    var redo: [EditorSnapshot] = []
}

enum ExportQuality: String, CaseIterable, Identifiable {
    case p720, p1080, p4K
    var id: String { rawValue }
    var title: String {
        switch self { case .p720: "720p"; case .p1080: "1080p"; case .p4K: "4K" }
    }
    var presetName: String {
        switch self {
        case .p720: AVAssetExportPreset1280x720
        case .p1080: AVAssetExportPreset1920x1080
        case .p4K: AVAssetExportPreset3840x2160
        }
    }

    var longEdge: Int {
        switch self {
        case .p720: 1280
        case .p1080: 1920
        case .p4K: 3840
        }
    }
}

struct MotionPoint: Codable, Equatable {
    var time: Double
    var x: Double
    var y: Double

    static func position(_ points: [MotionPoint]?, at time: Double, fallback: CGPoint) -> CGPoint {
        guard let points, let first = points.first, let last = points.last else { return fallback }
        if time <= first.time { return CGPoint(x: first.x, y: first.y) }
        for (a, b) in zip(points, points.dropFirst()) where time <= b.time {
            let t = (time - a.time) / max(0.00001, b.time - a.time)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        return CGPoint(x: last.x, y: last.y)
    }

    static func setting(_ points: [MotionPoint]?, time: Double, position: CGPoint) -> [MotionPoint] {
        var result = (points ?? []).filter { abs($0.time - time) > 1.0 / 60 }
        result.append(MotionPoint(time: time, x: position.x, y: position.y))
        return result.sorted { $0.time < $1.time }
    }
}

// 타임라인 이동 시 길이는 유지하고 프로젝트 범위를 벗어나지 않습니다.
enum TimelineMath {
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
