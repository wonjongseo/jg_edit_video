import AVFoundation
import CoreVideo
import CoreImage
import UIKit

// Xcode 26 SDK의 AVVideoCompositing은 Sendable 속성 값을 요구합니다.
// 이전 SDK에는 기존 Any 계약을 유지하며, 두 경우 실제 BGRA/Metal/IOSurface 값은 동일합니다.
#if compiler(>=6.2)
typealias FramePixelBufferAttribute = any Sendable
#else
typealias FramePixelBufferAttribute = Any
#endif

@objc(FrameVideoCompositor) class FrameCompositor: NSObject, AVVideoCompositing {
    var usesHDR: Bool { false }
    var usesPQ: Bool { false }
    var toneMapsHDR: Bool { false }
    var supportsHDRSourceFrames: Bool { usesHDR || toneMapsHDR }
    var supportsWideColorSourceFrames: Bool { usesHDR || toneMapsHDR }
    // 선형 상대 휘도에서 부드러운 shoulder를 적용하고 SDR gamut 범위로 제한한다.
    // 0.75 이하 신호는 유지하며 높은 HDR 하이라이트만 압축한다.
    private static let hdrToSDR = CIColorKernel(source: """
    kernel vec4 hdrToSDR(__sample pixel) {
        vec4 s = unpremultiply(pixel);
        vec3 rgb = max(s.rgb,vec3(0.0));
        float y = dot(rgb,vec3(0.2126,0.7152,0.0722));
        float shoulder = y <= 0.75 ? y : 0.75 + 0.25*(1.0-exp(-(y-0.75)/0.25));
        rgb *= shoulder/max(y,0.000001);
        float maximum = max(rgb.r,max(rgb.g,rgb.b));
        rgb /= max(1.0,maximum);
        return premultiply(vec4(rgb,s.a));
    }
    """)
    // 정지 프레임과 실시간 합성에서 같은 선형 HDR shoulder를 재사용합니다.
    static func toneMappedHDRImage(_ image: CIImage) -> CIImage? {
        hdrToSDR?.apply(extent: image.extent, arguments: [image])
    }

    private lazy var context: CIContext = {
        if usesHDR, let space = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020) {
            return CIContext(options: [.cacheIntermediates: false, .workingColorSpace: space, .workingFormat: CIFormat.RGBAh.rawValue])
        }
        if toneMapsHDR, let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) {
            return CIContext(options: [.cacheIntermediates: false, .workingColorSpace: space, .workingFormat: CIFormat.RGBAh.rawValue])
        }
        return CIContext(options: [.cacheIntermediates: false])
    }()
    private var pixelFormat: OSType { usesHDR ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA }
    // 4K BGRA는 프레임 한 장당 32MiB일 수 있으므로 동일 compositor의 GPU 작업을
    // 직렬 처리합니다. seek/취소 후 묵은 프레임은 현재 요청보다 앞서 렌더링하지 않습니다.
    private let renderingQueue = DispatchQueue(label: "FRAME.VideoCompositor", qos: .userInitiated) // l10n-ignore: 디코더 큐 식별자
    private let queueKey = DispatchSpecificKey<Bool>()
    private var memoryObserver: NSObjectProtocol?
    override init() {
        super.init()
        renderingQueue.setSpecific(key: queueKey, value: true)
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.renderingQueue.async { [weak self] in self?.context.clearCaches() }
        }
    }

    deinit {
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
    }
    private let generationLock = NSLock()
    private var generation: UInt64 = 0
    private var currentGeneration: UInt64 {
        generationLock.lock(); defer { generationLock.unlock() }
        return generation
    }
    // 단일 BGRA 입력 계약으로 기기/코덱에 따른 YUV 버퍼 협상 차이를 줄입니다.
    var sourcePixelBufferAttributes: [String: FramePixelBufferAttribute]? {
        [kCVPixelBufferPixelFormatTypeKey as String: toneMapsHDR ? [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_32BGRA] : [pixelFormat],
         kCVPixelBufferMetalCompatibilityKey as String: true,
         kCVPixelBufferIOSurfacePropertiesKey as String: [String: Bool]()]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: FramePixelBufferAttribute] {
        [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
         kCVPixelBufferMetalCompatibilityKey as String: true,
         kCVPixelBufferIOSurfacePropertiesKey as String: [String: Bool]()]
    }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        renderingQueue.async { [self] in context.clearCaches() }
    }

    func cancelAllPendingVideoCompositionRequests() {
        generationLock.lock()
        generation &+= 1
        generationLock.unlock()
        // AVFoundation 취소 경계의 모든 기존 큐 요청은 완료/취소 처리 후 반환합니다.
        if DispatchQueue.getSpecific(key: queueKey) == nil { renderingQueue.sync {} }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        generationLock.lock()
        let token = generation
        renderingQueue.async { [self] in
            autoreleasepool {
                guard token == currentGeneration else { request.finishCancelledRequest(); return }
                guard let scene = request.videoCompositionInstruction as? FrameInstruction,
                      let buffer = request.renderContext.newPixelBuffer() else {
                    request.finish(with: ExportError.cannotCreateTrack)
                    return
                }
                let bounds = CGRect(origin: .zero, size: request.renderContext.size)
                let renderStart = ProcessInfo.processInfo.systemUptime
                do {
                    if toneMapsHDR && Self.hdrToSDR == nil { throw ExportError.unsupportedVideoSettings }
                    let output = try FrameRenderPipeline.render(scene: scene, time: request.compositionTime.seconds, bounds: bounds) { plane in
                        guard let buffer=request.sourceFrame(byTrackID:plane.track) else { return nil }
                        let image=CIImage(cvPixelBuffer:buffer)
                        guard toneMapsHDR,
                              let transfer=CVBufferCopyAttachment(buffer,kCVImageBufferTransferFunctionKey,nil) as? String,
                              transfer == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String ||
                              transfer == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String else { return image }
                        return Self.toneMappedHDRImage(image)
                    }
                    guard token == currentGeneration else { request.finishCancelledRequest(); return }
                    if usesHDR {
                        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                              let colorSpace = CGColorSpace(name: usesPQ ? CGColorSpace.itur_2100_PQ : CGColorSpace.itur_2100_HLG) else {
                            throw ExportError.unsupportedVideoSettings
                        }
                        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
                        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, usesPQ ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ : kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
                        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
                        context.render(output, to: buffer, bounds: bounds, colorSpace: colorSpace)
                    } else if scene.previewSDR {
                        guard let colorSpace = CGColorSpace(name: CGColorSpace.itur_709) else {
                            throw ExportError.unsupportedVideoSettings
                        }
                        // Reused pixel buffers must not retain HDR tags from earlier frames.
                        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
                        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
                        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
                        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
                        context.render(output, to: buffer, bounds: bounds, colorSpace: colorSpace)
                    } else {
                        context.render(output, to: buffer, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                    }
                    if token == currentGeneration {
                        scene.exportTelemetry?.record(time: request.compositionTime.seconds,
                            renderDuration: ProcessInfo.processInfo.systemUptime - renderStart)
                        request.finish(withComposedVideoFrame: buffer)
                    }
                    else { request.finishCancelledRequest() }
                } catch {
                    if token == currentGeneration { request.finish(with: error) }
                    else { request.finishCancelledRequest() }
                }
            }
        }
        generationLock.unlock()
    }
}

// 출력에서만 사용합니다. 기존 SDR 프리뷰와 8비트 합성 계약은 변경하지 않습니다.
@objc(FrameHDRVideoCompositor) final class HDRFrameCompositor: FrameCompositor {
    override var usesHDR: Bool { true }
}

@objc(FrameToneMappedSDRVideoCompositor) final class ToneMappedSDRFrameCompositor: FrameCompositor {
    override var toneMapsHDR: Bool { true }
}

@objc(FramePQVideoCompositor) final class PQFrameCompositor: FrameCompositor {
    override var usesHDR: Bool { true }
    override var usesPQ: Bool { true }
}

extension CGAffineTransform {
    func scaledThenCentered(_ factor: CGFloat, _ bounds: CGRect) -> CGAffineTransform {
        concatenating(CGAffineTransform(scaleX: factor, y: factor)).concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY))
    }
}
