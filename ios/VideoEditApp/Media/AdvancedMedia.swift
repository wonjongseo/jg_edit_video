import AVFoundation
import CoreImage
import CoreVideo
import Vision
import UIKit

enum AdvancedMediaError: LocalizedError {
    case unavailable, invalidDuration, reverseLimit, encoding, reverseSettingsUnsupported, noSubject, blendUnsupported, multicamSync
    var errorDescription: String? {
        switch self {
        case .multicamSync: return AppString.p1SyncFailed.localized
        case .blendUnsupported: return AppString.p1BlendUnsupported.localized
        case .noSubject: return AppString.p1NoSubject.localized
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

// Source analysis is on-device and never modifies the original media.
actor AdvancedSubjectAnalyzer {
    static let shared = AdvancedSubjectAnalyzer()

    private func generator(for asset: AVURLAsset, oriented: Bool, maximum: CGFloat) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = oriented
        generator.maximumSize = CGSize(width: maximum, height: maximum)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    func subjects(url: URL, clip: EditClip, facesOnly: Bool, blur: Bool, seed: CGRect? = nil,
                  progress: @Sendable (Double) async -> Void) async throws -> SubjectMotionAnalysis {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              clip.end > clip.start, !clip.isStillImage else { throw AdvancedMediaError.unavailable }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let oriented = CGRect(origin: .zero, size: size).applying(transform).standardized
        guard size.width > 0, size.height > 0, oriented.width > 0, oriented.height > 0 else {
            throw AdvancedMediaError.unavailable
        }
        // Vision display coordinates -> unrotated source coordinates.
        func rawBox(_ box: CGRect) -> CGRect {
            let display = CGRect(x: oriented.minX + box.minX * oriented.width,
                                 y: oriented.minY + (1 - box.maxY) * oriented.height,
                                 width: box.width * oriented.width, height: box.height * oriented.height)
            let raw = display.applying(transform.inverted()).standardized
            return CGRect(x: raw.minX / size.width, y: 1 - raw.maxY / size.height,
                          width: raw.width / size.width, height: raw.height / size.height)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let decoder = generator(for: asset, oriented: true, maximum: 960)
        let interval = facesOnly ? 1.0 / 15.0 : 1.0 / 10.0
        let count = max(1, Int(ceil((clip.end - clip.start) / interval)))
        var samples: [SubjectMotionSample] = []
        var previous: CGRect?
        let sequence = VNSequenceRequestHandler()
        var tracking = seed.map { VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: $0)) }
        tracking?.trackingLevel = .accurate
        for index in 0...count {
            try Task.checkCancellation()
            let time = clip.start + (clip.end - clip.start) * Double(index) / Double(count)
            let decodeTime = min(time, max(clip.start, clip.end - 0.002))
            var boxes: [CGRect] = []
            if let (frame, _) = try? await decoder.image(at: CMTime(seconds: decodeTime, preferredTimescale: 60000)) {
                if seed != nil {
                    // Initialize on the exact source frame chosen in the target picker.
                    // Never reattach to an unrelated object after tracking is lost.
                    if let request = tracking,
                       (try? sequence.perform([request], on: frame)) != nil,
                       let observation = request.results?.first as? VNDetectedObjectObservation,
                       observation.confidence >= 0.55 {
                        boxes = [rawBox(observation.boundingBox)]
                        request.inputObservation = observation
                    } else {
                        tracking = nil
                    }
                } else {
                let handler = VNImageRequestHandler(cgImage: frame, options: [:])
                let faces = VNDetectFaceRectanglesRequest()
                if (try? handler.perform([faces])) != nil {
                    boxes = (faces.results ?? []).filter { $0.confidence >= 0.45 }.map { rawBox($0.boundingBox) }
                }
                if !facesOnly && boxes.isEmpty {
                    let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
                    if (try? handler.perform([saliency])) != nil {
                        boxes = (saliency.results?.first?.salientObjects ?? []).map { rawBox($0.boundingBox) }
                    }
                }
                boxes = boxes.filter { !$0.isNull && !$0.isEmpty }
                if !facesOnly, !boxes.isEmpty {
                    let picked = boxes.max { a, b in
                        func score(_ rect: CGRect) -> CGFloat {
                            let area = rect.width * rect.height
                            guard let previous else { return area }
                            let overlap = previous.intersection(rect)
                            let distance = hypot(previous.midX - rect.midX, previous.midY - rect.midY)
                            return (overlap.isNull ? 0 : overlap.width * overlap.height * 4) + area - distance * 0.4
                        }
                        return score(a) < score(b)
                    }!
                    let smoothed: CGRect
                    if let previous, hypot(previous.midX - picked.midX, previous.midY - picked.midY) < 0.3 {
                        smoothed = CGRect(x: previous.minX * 0.72 + picked.minX * 0.28,
                                          y: previous.minY * 0.72 + picked.minY * 0.28,
                                          width: previous.width * 0.72 + picked.width * 0.28,
                                          height: previous.height * 0.72 + picked.height * 0.28)
                    } else { smoothed = picked }
                    previous = smoothed; boxes = [smoothed]
                } else if boxes.isEmpty { previous = nil }
                }
            } else if seed != nil { tracking = nil }
            boxes = boxes.filter { !$0.isNull && !$0.isEmpty }
            samples.append(SubjectMotionSample(time: time, boxes: boxes))
            if index % 5 == 0 || index == count { await progress(Double(index) / Double(count)) }
        }
        try Task.checkCancellation()
        guard samples.contains(where: { !$0.boxes.isEmpty }) else { throw AdvancedMediaError.noSubject }
        return SubjectMotionAnalysis(sourceFile: clip.fileName, samples: samples,
                                     strength: 0.9, padding: 0.35, blur: blur)
    }

    func stabilize(url: URL, clip: EditClip,
                   progress: @Sendable (Double) async -> Void) async throws -> CameraMotionAnalysis {
        let asset = AVURLAsset(url: url)
        guard clip.end > clip.start, !clip.isStillImage,
              !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
            throw AdvancedMediaError.unavailable
        }
        let decoder = generator(for: asset, oriented: false, maximum: 480)
        let count = max(1, Int(ceil((clip.end - clip.start) * 15)))
        var trajectory: [CameraMotionSample] = []
        var prior: CGImage?
        var position = CGPoint.zero
        var runStart = 0
        var runs: [Range<Int>] = []
        var validPairs = 0
        for index in 0...count {
            try Task.checkCancellation()
            let time = clip.start + (clip.end - clip.start) * Double(index) / Double(count)
            let decodeTime = min(time, max(clip.start, clip.end - 0.002))
            let frame = (try? await decoder.image(at: CMTime(seconds: decodeTime, preferredTimescale: 60000)))?.0
            var aligned = false
            if let frame, let prior {
                let request = VNTranslationalImageRegistrationRequest(targetedCGImage: frame, options: [:])
                if (try? VNImageRequestHandler(cgImage: prior, options: [:]).perform([request])) != nil,
                   let result = request.results?.first {
                    let t = result.alignmentTransform
                    let dx = t.tx / CGFloat(frame.width), dy = t.ty / CGFloat(frame.height)
                    if dx.isFinite && dy.isFinite && abs(dx) < 0.12 && abs(dy) < 0.12 {
                        position.x += dx; position.y += dy
                        aligned = true; validPairs += 1
                    }
                }
            }
            if !aligned && index > 0 {
                runs.append(runStart..<index)
                runStart = index; position = .zero
            }
            trajectory.append(CameraMotionSample(time: time, x: Double(position.x), y: Double(position.y)))
            prior = frame
            if index % 5 == 0 || index == count { await progress(Double(index) / Double(count)) }
        }
        runs.append(runStart..<trajectory.count)
        try Task.checkCancellation()
        guard validPairs >= 2 else { throw AdvancedMediaError.unavailable }
        var corrections = trajectory
        for run in runs {
            for index in run {
                let window = max(run.lowerBound, index - 7)...min(run.upperBound - 1, index + 7)
                let averageX = window.reduce(0.0) { $0 + trajectory[$1].x } / Double(window.count)
                let averageY = window.reduce(0.0) { $0 + trajectory[$1].y } / Double(window.count)
                corrections[index].x = min(0.08, max(-0.08, trajectory[index].x - averageX))
                corrections[index].y = min(0.08, max(-0.08, trajectory[index].y - averageY))
            }
        }
        let maxShift = corrections.reduce(0.0) { max($0, max(abs($1.x), abs($1.y))) }
        return CameraMotionAnalysis(sourceFile: clip.fileName, samples: corrections,
                                    strength: 0.85, zoom: 1 + 2.2 * maxShift)
    }
}

// Temporal interpolation using actual adjacent decoded samples (not frame duplication).
// The blend mode is explicitly named; it is not optical flow or AI interpolation.
extension AdvancedMediaProcessor {
    func blendFrames(url: URL, output: URL,
                     progress: @Sendable (Double) async -> Void) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw AdvancedMediaError.unavailable }
        let range = try await track.load(.timeRange)
        let nominal = Double(try await track.load(.nominalFrameRate))
        let sourceSize = try await track.load(.naturalSize)
        let orientation = try await track.load(.preferredTransform)
        let fps = 60.0
        guard range.duration.seconds.isFinite, range.duration.seconds > 0,
              abs(range.start.seconds) < 0.001, nominal > 0, nominal < 59,
              sourceSize.width >= 2, sourceSize.height >= 2,
              sourceSize.width <= 4096, sourceSize.height <= 4096 else { throw AdvancedMediaError.blendUnsupported }
        // Never silently downgrade wide-gamut/HDR footage to 8-bit SDR.
        for format in try await track.load(.formatDescriptions) {
            let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            let primaries = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String
            guard (transfer == nil || transfer == kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String),
                  (primaries == nil || primaries == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String) else {
                throw AdvancedMediaError.blendUnsupported
            }
        }
        let width = Int(sourceSize.width), height = Int(sourceSize.height)
        guard width % 2 == 0, height % 2 == 0 else { throw AdvancedMediaError.blendUnsupported }
        let bitrate = Int(min(120_000_000, max(2_000_000, Double(width * height) * fps * 0.12)))
        let bytes = Int64(range.duration.seconds * Double(bitrate) / 8)
        try VideoExporter.checkAvailableSpace(output.deletingLastPathComponent(), minimum: bytes * 2 + 128 * 1024 * 1024)
        let temporary = output.deletingLastPathComponent().appendingPathComponent("blend_temp_\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else { throw AdvancedMediaError.encoding }
        reader.add(readerOutput)
        guard reader.startReading() else { throw reader.error ?? AdvancedMediaError.encoding }
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mov)
        let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: fps]]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw AdvancedMediaError.blendUnsupported }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = orientation
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        guard writer.canAdd(input) else { throw AdvancedMediaError.encoding }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? AdvancedMediaError.encoding }
        writer.startSession(atSourceTime: .zero)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        func frame(_ sample: CMSampleBuffer) throws -> CIImage {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { throw AdvancedMediaError.encoding }
            return FrameRenderPipeline.normalize(CIImage(cvPixelBuffer: buffer), to: bounds.size)
        }
        func cut(_ left: CIImage, _ right: CIImage) -> Bool {
            let diff = left.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: right])
                .applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: bounds)])
            var pixel = [UInt8](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes {
                if let address = $0.baseAddress {
                    context.render(diff, toBitmap: address, rowBytes: 4,
                                   bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: colorSpace)
                }
            }
            return pixel.prefix(3).reduce(0) { $0 + Int($1) } > 175
        }
        do {
            guard let first = readerOutput.copyNextSampleBuffer() else { throw AdvancedMediaError.encoding }
            var left = try frame(first), leftTime = CMSampleBufferGetPresentationTimeStamp(first).seconds
            var rightSample = readerOutput.copyNextSampleBuffer()
            var right = try rightSample.map { try frame($0) }
            var rightTime = rightSample.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? leftTime
            var sceneChange = right.map { cut(left, $0) } ?? true
            let count = max(1, Int(ceil(range.duration.seconds * fps)))
            for index in 0..<count {
                try Task.checkCancellation()
                let time = Double(index) / fps
                while let next = right, rightTime <= time {
                    left = next; leftTime = rightTime
                    rightSample = readerOutput.copyNextSampleBuffer()
                    right = try rightSample.map { try frame($0) }
                    rightTime = rightSample.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? leftTime
                    sceneChange = right.map { cut(left, $0) } ?? true
                }
                let weight = min(1, max(0, (time - leftTime) / max(0.00001, rightTime - leftTime)))
                let image: CIImage
                if let right, !sceneChange, weight > 0 {
                    image = left.applyingFilter("CIDissolveTransition", parameters: [
                        "inputTargetImage": right, "inputTime": weight
                    ]).cropped(to: bounds)
                } else { image = left }
                while !input.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    guard writer.status == .writing else { throw writer.error ?? AdvancedMediaError.encoding }
                    try await Task.sleep(for: .milliseconds(8))
                }
                let ok = autoreleasepool { () -> Bool in
                    guard let pool = adaptor.pixelBufferPool else { return false }
                    var value: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &value) == kCVReturnSuccess,
                          let buffer = value else { return false }
                    context.render(image, to: buffer, bounds: bounds, colorSpace: colorSpace)
                    return adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 60))
                }
                guard ok else { throw writer.error ?? AdvancedMediaError.encoding }
                if index % 30 == 0 {
                    try VideoExporter.checkAvailableSpace(output.deletingLastPathComponent(), minimum: 128 * 1024 * 1024)
                    await progress(0.85 * Double(index) / Double(count))
                }
            }
            guard reader.status != .failed else { throw reader.error ?? AdvancedMediaError.encoding }
            input.markAsFinished()
            writer.endSession(atSourceTime: range.duration)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                writer.finishWriting { continuation.resume() }
            }
            try Task.checkCancellation()
            guard writer.status == .completed else { throw writer.error ?? AdvancedMediaError.encoding }
        } catch {
            reader.cancelReading(); writer.cancelWriting(); throw error
        }
        reader.cancelReading()
        // Remux the original sound without changing source-time coordinates.
        let blended = AVURLAsset(url: temporary)
        let composition = AVMutableComposition()
        guard let video = try await blended.loadTracks(withMediaType: .video).first,
              let destination = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw AdvancedMediaError.encoding
        }
        let available = try await video.load(.timeRange)
        guard available.duration.seconds >= range.duration.seconds - 1.0 / fps else { throw AdvancedMediaError.encoding }
        try destination.insertTimeRange(available, of: video, at: .zero)
        destination.preferredTransform = orientation
        for audio in try await asset.loadTracks(withMediaType: .audio) {
            let audioRange = try await audio.load(.timeRange)
            let intersection = CMTimeRangeGetIntersection(audioRange, range)
            if intersection.duration > .zero {
                guard let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw AdvancedMediaError.encoding
                }
                try target.insertTimeRange(intersection, of: audio, at: intersection.start)
            }
        }
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
              exporter.supportedFileTypes.contains(.mov) else { throw AdvancedMediaError.encoding }
        exporter.outputURL = output; exporter.outputFileType = .mov
        let exportID = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            speedExports[exportID] = exporter
            defer { speedExports.removeValue(forKey: exportID) }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { continuation.resume() }
            }
            try Task.checkCancellation()
        } onCancel: { Task { await self.cancelSpeedExport(exportID) } }
        guard exporter.status == .completed else { throw exporter.error ?? AdvancedMediaError.encoding }
        let result = AVURLAsset(url: output)
        guard let actual = try await result.loadTracks(withMediaType: .video).first,
              abs(Double(try await actual.load(.nominalFrameRate)) - fps) < 0.5,
              abs(try await actual.load(.timeRange).duration.seconds - range.duration.seconds) <= 2 / fps else {
            throw AdvancedMediaError.encoding
        }
        await progress(1)
    }
}
