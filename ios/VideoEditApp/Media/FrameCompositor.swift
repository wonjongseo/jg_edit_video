import AVFoundation
import CoreImage
import UIKit

@objc(FrameVideoCompositor) final class FrameCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext(options: [.cacheIntermediates: false])
    // 단일 BGRA 입력 계약으로 기기/코덱에 따른 YUV 버퍼 협상 차이를 줄입니다.
    var sourcePixelBufferAttributes: [String: Any]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [NSNumber(value: kCVPixelFormatType_32BGRA)],
         kCVPixelBufferMetalCompatibilityKey as String: true,
         kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] {
        [kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA),
         kCVPixelBufferMetalCompatibilityKey as String: true,
         kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
    }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        autoreleasepool {
            guard let scene = request.videoCompositionInstruction as? FrameInstruction,
                  let buffer = request.renderContext.newPixelBuffer() else {
                request.finish(with: ExportError.cannotCreateTrack)
                return
            }
            let bounds = CGRect(origin: .zero, size: request.renderContext.size)
            do {
                let output = try FrameRenderPipeline.render(scene: scene, time: request.compositionTime.seconds, bounds: bounds) { plane in
                    request.sourceFrame(byTrackID: plane.track).map { CIImage(cvPixelBuffer: $0) }
                }
                context.render(output, to: buffer, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                request.finish(withComposedVideoFrame: buffer)
            } catch {
                request.finish(with: error)
            }
        }
    }
}

extension CGAffineTransform {
    func scaledThenCentered(_ factor: CGFloat, _ bounds: CGRect) -> CGAffineTransform {
        concatenating(CGAffineTransform(scaleX: factor, y: factor)).concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY))
    }
}
