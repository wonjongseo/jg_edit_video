import AVFoundation
import CoreImage
import CoreVideo
import Vision
import UIKit

enum AdvancedMediaError: LocalizedError {
    case unavailable, invalidDuration, reverseLimit, encoding, reverseSettingsUnsupported
    var errorDescription: String? {
        switch self {
        case .unavailable: return AppString.cannotReadOriginalVideoTrack.localized
        case .invalidDuration: return AppString.generatedVideoDurationIsInvalid.localized
        case .reverseLimit: return AppString.reverseIsLimitedTo30SecondsPerOperationToProtectMemoryAndPro_a51b61.localized
        case .encoding: return AppString.couldNotCreateTheNewEditedVideo.localized
        case .reverseSettingsUnsupported: return AppString.selectedReverseResolutionOrFrameRateIsUnsupportedChangeSetti_8108d5.localized
        }
    }
}

// 서버를 사용하지 않고 편집 확정 시에만 파생 파일을 생성합니다. 원본 파일은 그대로 보존합니다.
actor AdvancedMediaProcessor {
    static let shared = AdvancedMediaProcessor()
    private let context = CIContext(options:[.cacheIntermediates:false])
    // 배속 변환별 AVAssetExportSession을 이 actor 안에 보관합니다.
    // 이전 요청의 취소가 새 요청의 세션에 전달되지 않도록 작업 ID로 구분합니다.
    private var speedExports: [UUID: AVAssetExportSession] = [:]

    private func cancelSpeedExport(_ id: UUID) {
        speedExports[id]?.cancelExport()
    }


    func speedCurve(url: URL, clip: EditClip, curve: SpeedCurve, output: URL) async throws -> Double {
        let asset = AVURLAsset(url:url)
        guard let source = try await asset.loadTracks(withMediaType:.video).first else { throw AdvancedMediaError.unavailable }
        let available = try await source.load(.timeRange)
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw AdvancedMediaError.encoding }
        video.preferredTransform = try await source.load(.preferredTransform)
        let sourceAudio: AVAssetTrack?
        if clip.originalAudioDetached == true { sourceAudio = nil }
        else { sourceAudio = try await asset.loadTracks(withMediaType:.audio).first }
        let audio = sourceAudio == nil ? nil : composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid)
        let audioRange: CMTimeRange?
        if let sourceAudio { audioRange = try await sourceAudio.load(.timeRange) } else { audioRange = nil }
        let segments = curve.segments(from:clip.start,to:clip.end)
        var cursor = CMTime.zero
        for segment in segments {
            try Task.checkCancellation()
            let a = CMTimeMaximum(CMTime(seconds:segment.sourceStart,preferredTimescale:60000),available.start)
            let b = CMTimeMinimum(CMTime(seconds:segment.sourceEnd,preferredTimescale:60000),available.end)
            let range = CMTimeRange(start:a,end:b)
            guard range.duration > .zero else { continue }
            let out = CMTimeMultiplyByFloat64(range.duration,multiplier:1/segment.rate)
            try video.insertTimeRange(range,of:source,at:cursor)
            if abs(segment.rate-1) > 0.000001 {
                video.scaleTimeRange(CMTimeRange(start:cursor,duration:range.duration),toDuration:out)
            }
            if let sourceAudio, let audio, let audioRange {
                let from = CMTimeMaximum(a,audioRange.start), to = CMTimeMinimum(b,audioRange.end)
                if to > from {
                    let destination = cursor+CMTimeMultiplyByFloat64(from-a,multiplier:1/segment.rate)
                    let duration = to-from
                    try audio.insertTimeRange(CMTimeRange(start:from,duration:duration),of:sourceAudio,at:destination)
                    audio.scaleTimeRange(CMTimeRange(start:destination,duration:duration),
                                         toDuration:CMTimeMultiplyByFloat64(duration,multiplier:1/segment.rate))
                }
            }
            cursor = cursor+out
        }
        guard cursor.seconds.isFinite, cursor.seconds > 0,
              let export = AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetHighestQuality),
              export.supportedFileTypes.contains(.mp4) else { throw AdvancedMediaError.encoding }
        export.outputURL = output; export.outputFileType = .mp4; export.shouldOptimizeForNetworkUse = true
        if let audio {
            let mix = AVMutableAudioMix()
            let input = AVMutableAudioMixInputParameters(track:audio)
            input.audioTimePitchAlgorithm = .spectral
            mix.inputParameters = [input]; export.audioMix = mix
        }
        let exportID = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            speedExports[exportID] = export
            defer { speedExports.removeValue(forKey: exportID) }
            await withCheckedContinuation { (completion: CheckedContinuation<Void, Never>) in
                export.exportAsynchronously { completion.resume() }
            }
            try Task.checkCancellation()
        } onCancel: {
            Task { await self.cancelSpeedExport(exportID) }
        }
        try Task.checkCancellation()
        guard export.status == .completed else { throw export.error ?? AdvancedMediaError.encoding }
        return try await Self.videoDuration(output)
    }

    // 프레임 한 장씩만 읽고 기록하여 전체 영상을 메모리에 쌓지 않습니다.
    func reverse(url: URL, clip: EditClip, settings: ReverseVideoSettings, output: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> Double {
        guard clip.duration.isFinite, clip.duration > 0.04 else { throw AdvancedMediaError.invalidDuration }
        guard clip.duration <= 30.0001 else { throw AdvancedMediaError.reverseLimit }
        let asset = AVURLAsset(url:url)
        guard let track = try await asset.loadTracks(withMediaType:.video).first else { throw AdvancedMediaError.unavailable }
        let sourceSize = try await track.load(.naturalSize)
        let orientation = try await track.load(.preferredTransform)
        let size = CGRect(origin:.zero,size:sourceSize).applying(orientation).standardized.size
        let nominalFPS = Double(try await track.load(.nominalFrameRate))
        guard let selectedSize = settings.outputSize(for: size),
              let fps = settings.outputFPS(sourceFPS: nominalFPS) else { throw AdvancedMediaError.reverseSettingsUnsupported }
        let width = Int(selectedSize.width), height = Int(selectedSize.height)
        // 끝 프레임을 패딩하여 컨테이너의 프레임 양자화로 원래 구간이 짧아지지 않도록 합니다.
        let count = max(1,Int(ceil(clip.duration*fps)))+1
        let rate = min(10, max(0.25, clip.speed))
        let bitrate = Int(min(160_000_000, max(1_000_000, Double(width)*Double(height)*fps*0.12)))
        let reserve: Int64 = 128 * 1024 * 1024
        try VideoExporter.checkAvailableSpace(output.deletingLastPathComponent(), minimum: reserve + Int64(Double(count)/fps*Double(bitrate)/8))
        let generator = AVAssetImageGenerator(asset:asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width:width,height:height)
        // 60fps에서 기존 ±40ms 허용은 다른 프레임을 중복 선택할 수 있습니다.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let writer = try AVAssetWriter(outputURL:output,fileType:.mp4)
        let videoSettings: [String: Any] = [AVVideoCodecKey:AVVideoCodecType.h264,
            AVVideoWidthKey:width, AVVideoHeightKey:height,
            AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:bitrate,AVVideoExpectedSourceFrameRateKey:fps]]
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else { throw AdvancedMediaError.reverseSettingsUnsupported }
        let input = AVAssetWriterInput(mediaType:.video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height,
            kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]
        ])
        guard writer.canAdd(input) else { throw AdvancedMediaError.encoding }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? AdvancedMediaError.encoding }
        writer.startSession(atSourceTime:.zero)
        do {
            for index in 0..<count {
                try Task.checkCancellation()
                if index % 30 == 0 {
                    try VideoExporter.checkAvailableSpace(output.deletingLastPathComponent(), minimum: reserve)
                }
                let seconds = max(clip.start,min(clip.end-1.0/60000,clip.end-(Double(index)+0.5)/fps*rate))
                let (image,_) = try await generator.image(at:CMTime(seconds:seconds,preferredTimescale:60000))
                while !input.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    guard writer.status == .writing else { throw writer.error ?? AdvancedMediaError.encoding }
                    try await Task.sleep(for:.milliseconds(8))
                }
                let ok = autoreleasepool { () -> Bool in
                    guard let pool = adaptor.pixelBufferPool else { return false }
                    var buffer: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,pool,&buffer) == kCVReturnSuccess,
                          let buffer else { return false }
                    let source = CIImage(cgImage:image)
                    let target = CGRect(x:0,y:0,width:width,height:height)
                    let transformed = source.transformed(by:CGAffineTransform(scaleX:target.width/source.extent.width,y:target.height/source.extent.height))
                    context.render(transformed,to:buffer,bounds:target,colorSpace:CGColorSpace(name:CGColorSpace.sRGB))
                    return adaptor.append(buffer,withPresentationTime:CMTime(seconds:Double(index)/fps,preferredTimescale:60000))
                }
                guard ok else { throw writer.error ?? AdvancedMediaError.encoding }
                if index % 5 == 0 || index == count-1 { await progress(Double(index+1)/Double(count)) }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime:CMTime(seconds:Double(count)/fps,preferredTimescale:60000))
            await withCheckedContinuation { (continuation: CheckedContinuation<Void,Never>) in
                writer.finishWriting { continuation.resume() }
            }
            try Task.checkCancellation()
            guard writer.status == .completed else { throw writer.error ?? AdvancedMediaError.encoding }
            let result = AVURLAsset(url: output)
            guard let video = try await result.loadTracks(withMediaType: .video).first else { throw AdvancedMediaError.encoding }
            let actualSize = try await video.load(.naturalSize)
            let actualFPS = Double(try await video.load(.nominalFrameRate))
            let duration = try await video.load(.timeRange).duration.seconds
            guard abs(actualSize.width - selectedSize.width) <= 1, abs(actualSize.height - selectedSize.height) <= 1,
                  actualFPS.isFinite, abs(actualFPS-fps) <= 0.5,
                  duration.isFinite, duration >= clip.duration, abs(duration-Double(count)/fps) <= max(0.02,2/fps) else {
                throw AdvancedMediaError.reverseSettingsUnsupported
            }
            return duration
        } catch {
            generator.cancelAllCGImageGeneration()
            writer.cancelWriting()
            throw error
        }
    }

    func freeze(url: URL, clip: EditClip, at local: Double, duration: Double, output: URL) async throws -> Double {
        let generator = AVAssetImageGenerator(asset:AVURLAsset(url:url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width:1920,height:1920)
        generator.requestedTimeToleranceBefore = CMTime(seconds:0.04,preferredTimescale:600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        let time = min(max(clip.start,clip.end-1.0/30),clip.start+max(0,local)*min(10, max(0.25, clip.speed)))
        let (frame,_) = try await generator.image(at:CMTime(seconds:time,preferredTimescale:600))
        try Task.checkCancellation()
        _ = try await StillImageMovieWriter.write(frame:frame,to:output,duration:duration)
        try Task.checkCancellation()
        return try await Self.videoDuration(output)
    }

    private static func videoDuration(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url:url)
        guard let track = try await asset.loadTracks(withMediaType:.video).first else { throw AdvancedMediaError.unavailable }
        let time = try await track.load(.timeRange).duration.seconds
        guard time.isFinite, time > 0.02 else { throw AdvancedMediaError.invalidDuration }
        return time
    }
}

enum AutomaticCutoutRenderer {
    enum Quality: Equatable, Sendable {
        case playback, cover
        var analysisLimit: CGFloat { self == .cover ? 768 : 384 }
    }
    enum Status: Equatable { case applied, noSubject, failed }
    struct Outcome {
        let image: CIImage
        let status: Status
    }

    // 작은 커버에서는 고품질 분석을 먼저 실행하고, 처리 실패/미검출 시 기존 재생 분석도 시도합니다.
    // 실제 피사체가 없으면 원본을 보존하며, 처리 오류로 인한 원본 복귀는 캐시하지 않습니다.
    static func apply(_ image: CIImage, mode: String, quality: Quality = .playback) -> CIImage {
        outcome(image, mode: mode, quality: quality).image
    }

    static func outcome(_ image: CIImage, mode: String, quality: Quality) -> Outcome {
        let box = image.extent
        guard !box.isInfinite, box.width.isFinite, box.height.isFinite, box.width > 1, box.height > 1 else {
            return Outcome(image: image, status: .failed)
        }
        let attempts: [Quality] = quality == .cover ? [.cover, .playback] : [.playback]
        var hadFailure = false
        for attempt in attempts {
            do {
                if let raw = try subjectMask(image, mode: mode, quality: attempt) {
                    return Outcome(image: applyingMask(raw, to: image), status: .applied)
                }
            } catch {
                // 기기/모델 리소스 등의 일시적 실패는 다음 품질 경로에서 다시 처리할 수 있습니다.
                hadFailure = true
                continue
            }
        }
        return Outcome(image: image, status: hadFailure ? .failed : .noSubject)
    }

    private static func subjectMask(_ image: CIImage, mode: String, quality: Quality) throws -> CIImage? {
        let box = image.extent
        let scale = min(1, quality.analysisLimit / max(box.width, box.height))
        let source = image.transformed(by: CGAffineTransform(translationX: -box.minX, y: -box.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let handler = VNImageRequestHandler(ciImage: source, options: [:])
        let buffer: CVPixelBuffer
        if mode == "foreground" {
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            guard let result = request.results?.first, !result.allInstances.isEmpty else { return nil }
            buffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
        } else {
            let request = VNGeneratePersonSegmentationRequest()
            request.qualityLevel = quality == .cover ? .accurate : .fast
            request.outputPixelFormat = kCVPixelFormatType_OneComponent8
            try handler.perform([request])
            guard let result = request.results?.first else { return nil }
            buffer = result.pixelBuffer
            guard containsPerson(buffer) else { return nil }
        }
        return CIImage(cvPixelBuffer: buffer)
    }

    // 실제 Vision 마스크와 시험용 마스크가 같은 알파 합성 경로를 사용합니다.
    static func applyingMask(_ raw: CIImage, to image: CIImage) -> CIImage {
        let box = image.extent
        guard raw.extent.width > 0, raw.extent.height > 0, !raw.extent.isInfinite else { return image }
        let mask = raw.transformed(by: CGAffineTransform(translationX: -raw.extent.minX, y: -raw.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: box.width / raw.extent.width, y: box.height / raw.extent.height))
            .transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY))
            .cropped(to: box)
        return image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: box), kCIInputMaskImageKey: mask
        ]).cropped(to: box)
    }

    private static func containsPerson(_ buffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 else { return true }
        guard CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else { return true }
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { return true }
        let pixels = address.assumingMemoryBound(to:UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in Swift.stride(from:0,to:CVPixelBufferGetHeight(buffer),by:4) {
            for x in Swift.stride(from:0,to:CVPixelBufferGetWidth(buffer),by:4) {
                if pixels[y*stride+x] > 32 { return true }
            }
        }
        return false
    }

}
