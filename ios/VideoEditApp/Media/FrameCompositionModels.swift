import AVFoundation
import CoreImage
import UIKit

enum LayerMask {
    static func make(for layer: VideoLayer) -> CIImage? {
        if let settings = layer.clip.advancedMask { return make(settings: settings) }
        guard let shape = layer.maskShape ?? (layer.circleMask == true ? "circle" : nil), shape != "none" else { return nil }
        return make(settings: AdvancedMask(shape: shape, scale: layer.maskScale ?? 1, x: layer.maskX ?? 0.5,
                                           y: layer.maskY ?? 0.5, feather: layer.maskFeather ?? 0,
                                           inverted: layer.maskInverted == true))
    }

    static func make(settings: AdvancedMask) -> CIImage? {
        let shape = settings.shape
        guard shape != "none" else { return nil }
        let dimension = 256
        guard let context = CGContext(data: nil, width: dimension, height: dimension, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
        context.setFillColor(gray: 0, alpha: 1); context.fill(rect)
        context.setFillColor(gray: 1, alpha: 1)
        let scale = min(1, max(0.1, settings.scale))
        let centerX = min(1, max(0, settings.x)) * Double(dimension)
        let centerY = (1 - min(1, max(0, settings.y))) * Double(dimension)
        let side = (Double(dimension) - 2) * scale
        let inner = CGRect(x: centerX - side / 2, y: centerY - side / 2, width: side, height: side)
        switch shape {
        case "circle", "ellipse": context.fillEllipse(in: inner)
        case "rectangle": context.fill(inner.insetBy(dx: 24 * scale, dy: 24 * scale))
        case "rounded": context.addPath(CGPath(roundedRect: inner.insetBy(dx: 12 * scale, dy: 12 * scale), cornerWidth: 38 * scale, cornerHeight: 38 * scale, transform: nil)); context.fillPath()
        case "diamond":
            context.move(to: CGPoint(x: inner.midX, y: inner.maxY)); context.addLine(to: CGPoint(x: inner.maxX, y: inner.midY))
            context.addLine(to: CGPoint(x: inner.midX, y: inner.minY)); context.addLine(to: CGPoint(x: inner.minX, y: inner.midY))
            context.closePath(); context.fillPath()
        case "star":
            for i in 0..<10 {
                let angle = Double(i) * .pi / 5 + .pi / 2
                let radius = side * (i % 2 == 0 ? 0.49 : 0.22)
                let point = CGPoint(x: inner.midX + cos(angle)*radius, y: inner.midY + sin(angle)*radius)
                if i == 0 { context.move(to: point) } else { context.addLine(to: point) }
            }
            context.closePath(); context.fillPath()
        case "heart":
            let path = CGMutablePath()
            path.move(to: CGPoint(x: inner.midX, y: inner.minY))
            path.addCurve(to: CGPoint(x: inner.midX, y: inner.midY + side*0.24),
                          control1: CGPoint(x: inner.minX-side*0.35, y: inner.midY+side*0.13),
                          control2: CGPoint(x: inner.minX+side*0.13, y: inner.maxY+side*0.25))
            path.addCurve(to: CGPoint(x: inner.midX, y: inner.minY),
                          control1: CGPoint(x: inner.maxX-side*0.13, y: inner.maxY+side*0.25),
                          control2: CGPoint(x: inner.maxX+side*0.35, y: inner.midY+side*0.13))
            path.closeSubpath(); context.addPath(path); context.fillPath()
        case "horizontal":
            context.fill(CGRect(x:0,y:centerY-side*0.25,width:Double(dimension),height:side*0.5))
        case "vertical":
            context.fill(CGRect(x:centerX-side*0.25,y:0,width:side*0.5,height:Double(dimension)))
        default: return nil
        }
        guard let cg = context.makeImage() else { return nil }
        var image = CIImage(cgImage: cg)
        let feather = min(0.2, max(0, settings.feather)) * Double(dimension)
        if feather > 0 { image = image.clampedToExtent().applyingGaussianBlur(sigma: feather).cropped(to: rect) }
        if settings.inverted { image = image.applyingFilter("CIColorInvert").cropped(to: rect) }
        return image
    }
}

struct FramePlane {
    let track: CMPersistentTrackID
    let transform: CGAffineTransform
    let clip: EditClip
    let start: Double
    let sourceURL: URL
    let sourceRange: CMTimeRange
    let sourceSize: CGSize
    var pip: VideoLayer?
    var chromaData: Data? = nil
    var maskImage: CIImage? = nil
    // 캔버스 좌상단 기준으로 실제 잘라낼 위치와 크기입니다.
    var cropPlacement: CGRect? = nil
    var backgroundImage: CIImage? = nil
    var lut: CubeLUT? = nil
    var rgbCurveData: Data? = nil
    var hslData: Data? = nil
    var sourcePlaybackRate: Double? = nil
    var effectLocalTime: Double? = nil
}

struct TransitionTrackMedia {
    let source: AVAssetTrack
    let plane: FramePlane
    let range: CMTimeRange
}

struct FrameTransition {
    let range: CMTimeRange
    let other: FramePlane
    let heldFrame: CGImage
    let kind: String
    let primaryIsIncoming: Bool
    let progressFrom: Double
    let progressTo: Double

    func progress(at time: Double) -> Double {
        let fraction = min(1,max(0,(time-range.start.seconds)/max(0.001,range.duration.seconds)))
        return progressFrom + (progressTo-progressFrom)*fraction
    }
}

struct FrameArtwork {
    let overlay: CanvasOverlay
    let image: CIImage
    let frames: [(CGImage, Double)]
    var opacityVariants: [CIImage] = []

    func image(at time: Double) -> CIImage {
        guard opacityVariants.count == 4 else { return image }
        let value = overlay.motionValue(at: time)
        let fill = value.scalar(.textFillOpacity), background = value.scalar(.textBackgroundOpacity)
        func blend(_ a: CIImage, _ b: CIImage, _ fraction: Double) -> CIImage {
            if fraction <= 0 { return a }; if fraction >= 1 { return b }
            return a.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: b, kCIInputTimeKey: fraction
            ]).cropped(to: a.extent)
        }
        return blend(blend(opacityVariants[0], opacityVariants[1], fill),
                     blend(opacityVariants[2], opacityVariants[3], fill), background)
    }
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let planes: [FramePlane]
    let artwork: [FrameArtwork]
    let duration: Double
    var enablePostProcessing: Bool { true }
    var containsTweening: Bool { true }
    var passthroughTrackID: CMPersistentTrackID { kCMPersistentTrackID_Invalid }
    let transition: FrameTransition?
    var allPlanes: [FramePlane] { planes + (transition.map { [$0.other] } ?? []) }
    // 정지 경계 이미지는 별도 AVFoundation 소스 트랙을 요구하지 않습니다.
    var requiredSourceTrackIDs: [NSValue]? { planes.map { NSNumber(value: $0.track) } }
    init(range: CMTimeRange, planes: [FramePlane], artwork: [FrameArtwork], duration: Double,
         transition: FrameTransition? = nil) {
        timeRange = range
        self.planes = planes
        self.artwork = artwork
        self.duration = duration
        self.transition = transition
    }
}
