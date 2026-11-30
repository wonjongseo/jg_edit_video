import AVFoundation
import CoreVideo
import ImageIO
import UIKit

enum StillImageMovieWriter {
    static let stillDuration: Double = 3
    private static let frameRate: Int32 = 30

    static func write(imageData: Data, to url: URL, duration: Double = 3) async throws -> Double {
        let targetDuration = duration.isFinite ? min(30,max(0.1,duration)) : stillDuration
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1920
                ] as CFDictionary
              ) else {
            throw StillImageError.invalidImage
        }

        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let size = aspect >= 1
            ? CGSize(width: 1920, height: 1920 / aspect)
            : CGSize(width: 1920 * aspect, height: 1920)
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
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
        )
        guard writer.canAdd(input) else { throw StillImageError.cannotCreateVideo }
        writer.add(input)
        guard writer.startWriting() else { throw StillImageError.writer(writer.error?.localizedDescription ?? "알 수 없는 오류") }
        writer.startSession(atSourceTime: .zero)

        let frameCount = max(1,Int((targetDuration * Double(frameRate)).rounded()))
        let queue = DispatchQueue(label: "com.frame.still-image-encoding")
        let state = StillWriterState(writer: writer, input: input, adaptor: adaptor)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var frame = 0
            var completed = false
            state.input.requestMediaDataWhenReady(on: queue) {
                guard !completed else { return }
                while state.input.isReadyForMoreMediaData && frame < frameCount {
                    guard let pixelBuffer = makePixelBuffer(image: image, width: width, height: height, adaptor: state.adaptor),
                          state.adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(frame), timescale: frameRate)) else {
                        completed = true
                        state.input.markAsFinished()
                        state.writer.cancelWriting()
                        continuation.resume(throwing: StillImageError.writer(state.writer.error?.localizedDescription ?? "영상 프레임을 기록하지 못했습니다."))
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
                        continuation.resume(throwing: StillImageError.writer(state.writer.error?.localizedDescription ?? "영상 파일을 마무리하지 못했습니다."))
                    }
                }
            }
        }
        return Double(frameCount) / Double(frameRate)
    }

    private static func makePixelBuffer(image: CGImage, width: Int, height: Int, adaptor: AVAssetWriterInputPixelBufferAdaptor) -> CVPixelBuffer? {
        guard let pool = adaptor.pixelBufferPool else { return nil }
        var optionalBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &optionalBuffer) == kCVReturnSuccess,
              let buffer = optionalBuffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
              ) else { return nil }

        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let drawWidth = CGFloat(image.width) * scale
        let drawHeight = CGFloat(image.height) * scale
        let drawRect = CGRect(x: (CGFloat(width) - drawWidth) / 2, y: (CGFloat(height) - drawHeight) / 2, width: drawWidth, height: drawHeight)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: drawRect)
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
        case .invalidImage: "선택한 사진을 읽을 수 없습니다."
        case .cannotCreateVideo: "사진 클립을 만들 수 없습니다."
        case .writer(let message): "사진 클립 생성 실패: \(message)"
        }
    }
}
