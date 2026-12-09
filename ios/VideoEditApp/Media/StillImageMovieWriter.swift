import AVFoundation
import CoreVideo
import CoreImage
import ImageIO
import UIKit

enum StillImageMovieWriter {
    static let stillDuration: Double = 3
    private static let frameRate: Int32 = 30

    static func write(imageData: Data, to url: URL, duration: Double = 3, maximumDimension: Int = 1920) async throws -> Double {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: min(3840,max(2,maximumDimension))
                ] as CFDictionary
              ) else {
            throw StillImageError.invalidImage
        }

        return try await write(frame: image, to: url, duration: duration, maximumDimension:maximumDimension)
    }

    // 이미 방향이 적용된 CGImage를 추가 반전 없이 영상 픽셀 버퍼에 렌더링합니다.
    static func write(frame image: CGImage, to url: URL, duration: Double = 3, maximumDimension:Int = 1920) async throws -> Double {
        let targetDuration = duration.isFinite ? min(30,max(0.1,duration)) : stillDuration
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let maxEdge=CGFloat(min(3840,max(2,maximumDimension)))
        let size = aspect >= 1
            ? CGSize(width: maxEdge, height: maxEdge / aspect)
            : CGSize(width: maxEdge * aspect, height: maxEdge)
        let width = max(2, Int(size.width.rounded()) & ~1)
        let height = max(2, Int(size.height.rounded()) & ~1)

        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: url, fileType: .mp4) }
        catch { throw StillImageError.writer(error.localizedDescription) }

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
            ]
        )
        guard writer.canAdd(input) else { throw StillImageError.cannotCreateVideo }
        writer.add(input)
        guard writer.startWriting() else { throw StillImageError.writer(writer.error?.localizedDescription ?? AppString.unknownError.rawValue) }
        writer.startSession(atSourceTime: .zero)

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let scale = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let scaled = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let centered = scaled.transformed(by: CGAffineTransform(
            translationX: (bounds.width - scaled.extent.width) / 2,
            y: (bounds.height - scaled.extent.height) / 2))
        let rendered = centered.composited(over: CIImage(color: .black).cropped(to: bounds)).cropped(to: bounds)
        let renderContext = CIContext(options: [.cacheIntermediates: false])
        let frameCount = max(1,Int((targetDuration * Double(frameRate)).rounded()))
        let queue = DispatchQueue(label: "com.frame.still-image-encoding") // l10n-ignore: 인코딩 큐 식별자
        let state = StillWriterState(writer: writer, input: input, adaptor: adaptor)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var frame = 0
            var completed = false
            state.input.requestMediaDataWhenReady(on: queue) {
                guard !completed else { return }
                while state.input.isReadyForMoreMediaData && frame < frameCount {
                    guard let pixelBuffer = makePixelBuffer(image: rendered, context: renderContext, bounds: bounds, adaptor: state.adaptor),
                          state.adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(frame), timescale: frameRate)) else {
                        completed = true
                        state.input.markAsFinished()
                        state.writer.cancelWriting()
                        continuation.resume(throwing: StillImageError.writer(state.writer.error?.localizedDescription ?? AppString.couldNotWriteVideoFrame.rawValue))
                        return
                    }
                    frame += 1
                }
                guard frame == frameCount else { return }
                completed = true
                state.input.markAsFinished()
                state.writer.endSession(atSourceTime:CMTime(value:Int64(frameCount),timescale:frameRate))
                state.writer.finishWriting {
                    if state.writer.status == .completed {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: StillImageError.writer(state.writer.error?.localizedDescription ?? AppString.couldNotFinalizeTheVideoFile.rawValue))
                    }
                }
            }
        }
        return Double(frameCount) / Double(frameRate)
    }

    private static func makePixelBuffer(image: CIImage, context: CIContext, bounds: CGRect,
                                        adaptor: AVAssetWriterInputPixelBufferAdaptor) -> CVPixelBuffer? {
        guard let pool = adaptor.pixelBufferPool else { return nil }
        var optionalBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &optionalBuffer) == kCVReturnSuccess,
              let buffer = optionalBuffer else { return nil }
        context.render(image, to: buffer, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return buffer
    }
}

// AVAssetWriter는 전용 직렬 큐에서만 접근합니다. 콜백 경계의 Swift 동시성 경고를 제한합니다.
private final class StillWriterState: @unchecked Sendable {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor

    init(writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor) {
        self.writer = writer
        self.input = input
        self.adaptor = adaptor
    }
}

enum StillImageError: LocalizedError {
    case invalidImage
    case cannotCreateVideo
    case writer(String)

    var errorDescription: String? {
        switch self {
        case .invalidImage: AppString.cannotReadTheSelectedPhoto.localized
        case .cannotCreateVideo: AppString.cannotCreatePhotoClip.localized
        case .writer(let message): AppString.couldNotCreatePhotoClipValue.format( message)
        }
    }
}
