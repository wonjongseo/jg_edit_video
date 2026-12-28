import AVFoundation
import CoreImage
import CoreVideo
import Vision
import VideoToolbox
import simd
import UIKit
import CryptoKit
import ImageIO

enum AdvancedMediaError: LocalizedError {
    case unavailable, invalidDuration, reverseLimit, encoding, reverseSettingsUnsupported, noSubject, blendUnsupported, multicamSync, subjectAnalysisStalled
    var errorDescription: String? {
        switch self {
        case .subjectAnalysisStalled: return AppString.p1MosaicStalled.localized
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


    func speedCurve(url: URL, clip: EditClip, curve: SpeedCurve, output: URL, mappedSegments: [SpeedCurve.Segment]? = nil) async throws -> Double {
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
        let segments = mappedSegments ?? curve.segments(from:clip.start,to:clip.end)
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
        let rate = min(10, max(0.1, clip.speed))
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
        guard duration.isFinite, (0.5...60).contains(duration) else { throw AdvancedMediaError.invalidDuration }
        generator.maximumSize = CGSize(width:3840,height:3840)
        generator.requestedTimeToleranceBefore = CMTime(seconds:0.04,preferredTimescale:600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        let time = min(max(clip.start,clip.end-1.0/30),clip.start+max(0,local)*min(10, max(0.1, clip.speed)))
        let (frame,_) = try await generator.image(at:CMTime(seconds:time,preferredTimescale:600))
        try Task.checkCancellation()
        // The short carrier is looped by the still-image composition path.
        _ = try await StillImageMovieWriter.write(frame:frame,to:output,duration:3,maximumDimension:min(3840,max(frame.width,frame.height)))
        try Task.checkCancellation()
        _ = try await Self.videoDuration(output)
        return duration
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

// 순차 디코딩은 원본 PTS를 유지하고 작은 구간별로 실패/재개를 격리한다.
struct FaceMosaicAnalysisProgress: Sendable {
    enum Phase: Sendable, Equatable { case resuming, analyzing, retrying, finishing }
    let phase: Phase
    let fraction: Double
    let elapsed: Double
    let remaining: Double?
}

enum FaceMosaicSampling {
    static let chunkSeconds = 20.0
    static let sampleInterval = 1.0 / 15.0
    static let stallSeconds = 30.0

    static func range(start: Double, end: Double, index: Int) -> Range<Double>? {
        guard start.isFinite, end.isFinite, start < end, index >= 0 else { return nil }
        let lower = start + Double(index) * chunkSeconds
        guard lower < end else { return nil }
        return lower..<min(end, lower + chunkSeconds)
    }

    static func mustDetect(elapsed: Double, motion: Double, hasTracks: Bool, reliable: Bool) -> Bool {
        !hasTracks || !reliable || motion > 8 || elapsed >= 0.25
    }

    // 연속된 실제 음성 검출 3회만 부재로 확정합니다. 실패/시간 누락은 연결하지 않습니다.
    // 마지막 복제 경계는 실제 검출 횟수에 포함하지 않습니다.
    static func confirmNegativeRuns(_ input:[SubjectMotionSample],rangeEnd:Double?)->[SubjectMotionSample] {
        var output=input
        var start=0
        while start<output.count {
            guard output[start].boxes.isEmpty,output[start].verifiedEmpty != nil,
                  output[start].incomplete != true else{start+=1;continue}
            var end=start+1
            while end<output.count,output[end].boxes.isEmpty,output[end].verifiedEmpty != nil,
                  output[end].incomplete != true,output[end].time-output[end-1].time<=0.2 {end+=1}
            let actual=end-start-(rangeEnd==output[end-1].time ? 1:0)
            for i in start..<end {output[i].verifiedEmpty=actual>=3}
            start=end
        }
        return output
    }

    // 실제 디코딩/검출은 성공했으나 1~2회만 얼굴을 놓친 경우의 좁은 보수적 가림.
    // 장면 전환, 불완전 검출, 얼굴 수/대응 불일치, 장시간 공백은 건드리지 않습니다.
    static func recoverShortMisses(_ input:[SubjectMotionSample])->[SubjectMotionSample] {
        var output=input,i=1
        while i<output.count-1 {
            guard output[i].boxes.isEmpty,output[i].verifiedEmpty==false,output[i].sceneCut==false,
                  output[i].incomplete != true else{i+=1;continue}
            let start=i
            while i<output.count,output[i].boxes.isEmpty,output[i].verifiedEmpty==false,
                  output[i].sceneCut==false,output[i].incomplete != true {i+=1}
            guard i<output.count,i-start<=2,output[i].sceneCut==false,
                  output[i].time-output[start-1].time<=0.201 else{continue}
            let a=output[start-1],b=output[i]
            guard a.estimated != true,b.estimated != true,a.incomplete != true,b.incomplete != true,
                  !a.boxes.isEmpty,a.boxes.count==b.boxes.count else{continue}
            var used=Set<Int>(),boxes:[CGRect]=[]
            for old in a.boxes {
                let matches=b.boxes.enumerated().compactMap{ j,box in
                    MosaicGeometry.recoveryEnvelope(old,box).map{(j,$0)}
                }
                guard matches.count==1,let match=matches.first,!used.contains(match.0) else{break}
                used.insert(match.0);boxes.append(match.1)
            }
            guard boxes.count==a.boxes.count else{continue}
            for n in start..<i {output[n].boxes=boxes;output[n].verifiedEmpty=nil;output[n].estimated=true}
        }
        return output
    }

    static func isStalled(lastActivity: Double, now: Double) -> Bool {
        now-lastActivity > stallSeconds
    }

    // 시뮬레이터는 Neural Engine/GPU Vision 경로를 보장하지 않습니다.
    // 실제 기기는 기존 하드웨어 경로 우선, 정체/오류 재시도에만 CPU를 사용합니다.
    static func facePixelFormat(attempt: Int) -> OSType {
#if targetEnvironment(simulator)
        // 소프트웨어 디코더의 BGRA 우선, 동일 실패면 NV12 대체.
        return attempt == 0 ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
#else
        return attempt == 0 ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_32BGRA
#endif
    }
    static func cpuVision(attempt: Int) -> Bool {
#if targetEnvironment(simulator)
        return true
#else
        return attempt > 0
#endif
    }

    static func orientation(_ transform: CGAffineTransform) -> CGImagePropertyOrientation? {
        // AVFoundation 상단 원점의 회전/반사 행렬을 EXIF 방향으로 변환.
        let x = hypot(transform.a, transform.b), y = hypot(transform.c, transform.d)
        guard x > 0, y > 0 else { return nil }
        let a = transform.a/x, b = transform.b/x, c = transform.c/y, d = transform.d/y
        let candidates: [(CGImagePropertyOrientation, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (.up,1,0,0,1), (.upMirrored,-1,0,0,1), (.down,-1,0,0,-1), (.downMirrored,1,0,0,-1),
            (.leftMirrored,0,1,1,0), (.right,0,1,-1,0), (.rightMirrored,0,-1,-1,0), (.left,0,-1,1,0)
        ]
        return candidates.first { abs(a-$0.1)+abs(b-$0.2)+abs(c-$0.3)+abs(d-$0.4) < 0.02 }?.0
    }
}

// 워커의 동기 AVAssetReader/Vision 호출이 정체되어도 UI/actor의 감시 루프는 독립적으로 실행된다.
final class MosaicChunkJob<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var reader: AVAssetReader?
    private var visionRequests: [VNRequest] = []
    private var stage = "asset"
    private var cancelled = false
    private var result: Result<Value, Error>?
    private var lastActivity = ProcessInfo.processInfo.systemUptime
    private var position: Double
    init(start: Double) { position = start }

    func snapshot() -> (Result<Value, Error>?, Double, Double) {
        lock.lock(); defer { lock.unlock() }
        return (result, lastActivity, position)
    }
    func check() throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { throw CancellationError() }
    }
    func install(_ value: AVAssetReader) throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { throw CancellationError() }
        reader = value; lastActivity = ProcessInfo.processInfo.systemUptime
    }
    func heartbeat(_ time: Double) {
        lock.lock(); defer { lock.unlock() }
        if time > position+0.000001 { position = time }
        lastActivity = ProcessInfo.processInfo.systemUptime
    }
    func noteStage(_ value: String) {
        lock.lock(); stage = value; lock.unlock()
    }
    func currentStage() -> String {
        lock.lock(); defer { lock.unlock() }; return stage
    }
    // 실제 요청만 등록하고 완료/취소를 동일 경계에서 해제합니다.
    func performVision<T>(_ requests: [VNRequest], at time: Double, _ work: () throws -> T) throws -> T {
        lock.lock()
        if cancelled { lock.unlock(); throw CancellationError() }
        visionRequests = requests
        stage = "vision"
        lock.unlock()
        defer {
            lock.lock(); visionRequests = []; lock.unlock()
            heartbeat(time)
        }
        let result = try work()
        try check()
        return result
    }
    func finish(_ value: Result<Value, Error>) {
        lock.lock(); defer { lock.unlock() }
        result = value; reader = nil; visionRequests = []
    }
    func cancel() {
        lock.lock()
        let shouldCancel = !cancelled
        cancelled = true
        let requests = visionRequests
        let current = reader
        lock.unlock()
        if shouldCancel {
            // 한 OS 취소 API가 멈춰도 다른 취소 경로를 막지 않습니다.
            DispatchQueue.global(qos: .utility).async { current?.cancelReading() }
            DispatchQueue.global(qos: .utility).async { requests.forEach { $0.cancel() } }
        }
    }
}

private typealias FaceMosaicChunkJob = MosaicChunkJob<[SubjectMotionSample]>

struct FaceMosaicCheckpoint: Codable {
    let start: Double
    let end: Double
    let samples: [SubjectMotionSample]

    func validated(for range: Range<Double>) -> [SubjectMotionSample]? {
        guard start == range.lowerBound, end == range.upperBound, !samples.isEmpty,
              samples.count <= 1000 else { return nil }
        var previous = -Double.infinity
        for sample in samples {
            guard sample.time.isFinite, sample.time >= start, sample.time <= end,
                  sample.time > previous, sample.boxes.allSatisfy({
                    !$0.isNull && !$0.isEmpty && $0.minX.isFinite && $0.minY.isFinite &&
                    $0.maxX.isFinite && $0.maxY.isFinite && $0.minX >= 0 && $0.minY >= 0 &&
                    $0.maxX <= 1.000001 && $0.maxY <= 1.000001
                  }), !(sample.verifiedEmpty == true && !sample.boxes.isEmpty) else { return nil }
            previous = sample.time
        }
        return samples
    }
}

private enum FaceMosaicSequentialDecoder {
    static func read(url: URL, range: Range<Double>, final: Bool, pixelFormat: OSType,
                     job: FaceMosaicChunkJob, context: CIContext, cpuVision: Bool,detailed:Bool=false) async throws -> [SubjectMotionSample] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw AdvancedMediaError.unavailable }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let oriented = CGRect(origin: .zero, size: size).applying(transform).standardized
        guard size.width > 0, size.height > 0, oriented.width > 0, oriented.height > 0,
              let orientation = FaceMosaicSampling.orientation(transform) else { throw AdvancedMediaError.unavailable }

        func rawBox(_ box: CGRect) -> CGRect {
            let display = CGRect(x: oriented.minX + box.minX * oriented.width,
                                 y: oriented.minY + (1-box.maxY)*oriented.height,
                                 width: box.width * oriented.width, height: box.height * oriented.height)
            let raw = display.applying(transform.inverted()).standardized
            return CGRect(x: raw.minX/size.width, y: 1-raw.maxY/size.height,
                          width: raw.width/size.width, height: raw.height/size.height)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw AdvancedMediaError.unavailable }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 60000),
            end: CMTime(seconds: range.upperBound, preferredTimescale: 60000))
        try job.install(reader)
        defer { if reader.status == .reading { reader.cancelReading() } }
        job.noteStage("reader.start")
        guard reader.startReading() else { throw reader.error ?? AdvancedMediaError.unavailable }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let detector = VNDetectFaceRectanglesRequest()
        detector.usesCPUOnly = cpuVision
        var sequence = VNSequenceRequestHandler()
        var tracks: [VNTrackObjectRequest] = []
        var lastDetection = -Double.infinity
        var priorSignature: [UInt8]?
        var lastSampleTime = -Double.infinity
        var negativeCount = 0
        var samples: [SubjectMotionSample] = []
        var nextTime = range.lowerBound
        var lastPTS = range.lowerBound
        var processed = 0
        var pending: CMSampleBuffer?
        var pendingPTS = -Double.infinity
        var lastDecodedEnd = range.lowerBound

        func signature(_ frame: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating: 0, count: 256)
            let valid = data.withUnsafeMutableBytes { bytes -> Bool in
                guard let cg = CGContext(data: bytes.baseAddress, width: 16, height: 16, bitsPerComponent: 8,
                    bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                cg.draw(frame, in: CGRect(x: 0,y: 0,width: 16,height: 16))
                return true
            }
            return valid ? data : nil
        }

        func resetTracking(_ boxes: [CGRect]) {
            sequence = VNSequenceRequestHandler()
            // 많은 얼굴은 잘라 버리지 않고 모든 샘플에서 전체 감지한다.
            tracks = boxes.count <= 12 ? boxes.map { box in
                let request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: box))
                request.trackingLevel = .fast
                request.usesCPUOnly = cpuVision
                return request
            } : []
        }

        func analyze(_ frame: CGImage, time: Double) -> SubjectMotionSample {
            let current = signature(frame)
            let motion: Double
            if let current, let priorSignature {
                motion = Double(zip(current, priorSignature).reduce(0) { $0 + abs(Int($1.0)-Int($1.1)) }) / 256
            } else { motion = 255 }
            priorSignature = current
            let cut = lastSampleTime.isFinite && (motion > 45 || time-lastSampleTime > 0.2)
            if cut { resetTracking([]); negativeCount = 0 }
            defer { lastSampleTime = time }
            var tracked: [CGRect] = []
            var reliable = !tracks.isEmpty
            if !detailed && reliable && !FaceMosaicSampling.mustDetect(elapsed: time-lastDetection, motion: motion, hasTracks: true, reliable: true) {
                do {
                    try job.performVision(tracks, at: time) { try sequence.perform(tracks, on: frame) }
                    for request in tracks {
                        guard let observation = request.results?.first as? VNDetectedObjectObservation,
                              observation.confidence >= 0.65,
                              !observation.boundingBox.isEmpty else { reliable = false; break }
                        tracked.append(observation.boundingBox)
                        request.inputObservation = observation
                    }
                    if tracked.count != tracks.count { reliable = false }
                } catch { reliable = false }
                if reliable {
                    negativeCount = 0
                    let boxes = tracked.map(rawBox).filter { !$0.isNull && !$0.isEmpty }
                    if boxes.count == tracked.count {
                        return SubjectMotionSample(time: time, boxes: boxes,sceneCut:cut)
                    }
                    reliable = false
                }
            }

            // 움직임·장면 전환·추적 신뢰도 저하 시 즉시 검출. 얼굴이 없을 때도 검출을 생략하지 않는다.
            let handler = VNImageRequestHandler(cgImage: frame, options: [:])
            do {
                try job.performVision([detector], at: time) { try handler.perform([detector]) }
                lastDetection = time
                let observations = detector.results ?? []
                let detected = observations.map(\.boundingBox)
                let validDetections=detected.filter{MosaicGeometry.valid(rawBox($0)) != nil}
                let boxes=validDetections.compactMap{MosaicGeometry.valid(rawBox($0))}
                let hadTracks = !tracks.isEmpty
                resetTracking(detailed ? []:validDetections)
                if !tracks.isEmpty {
                    do {
                        try job.performVision(tracks, at: time) { try sequence.perform(tracks, on: frame) }
                        for request in tracks {
                            if let observation = request.results?.first as? VNDetectedObjectObservation {
                                request.inputObservation = observation
                            }
                        }
                    } catch { resetTracking([]) }
                }
                if boxes.count != detected.count {
                    negativeCount = 0
                    return SubjectMotionSample(time: time, boxes: boxes, discontinuity: true,incomplete:true,sceneCut:cut)
                }
                if !boxes.isEmpty {
                    negativeCount = 0
                    return SubjectMotionSample(time: time, boxes: boxes, discontinuity: cut ? true : nil,sceneCut:cut)
                }
                // 추적이 끊긴 직후에는 음성(얼굴 없음) 검출을 신뢰하지 않는다.
                negativeCount = (hadTracks || cut) ? 1 : negativeCount+1
                return SubjectMotionSample(time: time, boxes: [], verifiedEmpty: negativeCount >= 3,
                    discontinuity: (cut || hadTracks) ? true : nil,sceneCut:cut)
            } catch {
                resetTracking([]); negativeCount = 0
                return SubjectMotionSample(time: time, boxes: [], discontinuity: true)
            }
        }

        func process(_ sample: CMSampleBuffer, time: Double) {
            lastPTS = time
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else {
                samples.append(SubjectMotionSample(time: time, boxes: [], discontinuity: true))
                lastSampleTime = time; resetTracking([]); negativeCount = 0
                return
            }
            job.noteStage("frame.render")
            let image = CIImage(cvPixelBuffer: buffer).oriented(orientation)
            let scale = min(1, (detailed ? 1440:960)/max(image.extent.width,image.extent.height))
            let resized = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let rect = resized.extent.integral
            guard rect.width > 0, rect.height > 0,
                  let frame = context.createCGImage(resized, from: rect, format: .RGBA8, colorSpace: colorSpace) else {
                samples.append(SubjectMotionSample(time: time, boxes: [], discontinuity: true))
                lastSampleTime = time; resetTracking([]); negativeCount = 0
                return
            }
            let result = analyze(frame, time: time)
            samples.append(result)
            processed += 1
            job.heartbeat(time)
        }

        while true {
            try job.check()
            let hasSample: Bool = autoreleasepool {
                job.noteStage("reader.next")
                guard let sample = output.copyNextSampleBuffer() else { return false }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard pts.isFinite, pts >= range.lowerBound-0.000001, pts < range.upperBound else { return true }
                job.heartbeat(pts)
                let frameDuration = CMSampleBufferGetDuration(sample).seconds
                lastDecodedEnd = max(lastDecodedEnd, pts + (frameDuration.isFinite && frameDuration > 0 ? min(0.2, frameDuration) : 0))
                guard pts > lastSampleTime+0.000001 else { return true }
                let time = max(range.lowerBound, pts)
                guard time >= nextTime-0.000001 else {
                    if time > pendingPTS { pending = sample; pendingPTS = time }
                    return true
                }
                pending = nil; pendingPTS = -Double.infinity
                // 목표 격자는 누적 프레임 반올림 드리프트를 피하고 실제 검출은 PTS로 저장한다.
                let interval=detailed ? 1.0/30.0:FaceMosaicSampling.sampleInterval
                nextTime = range.lowerBound + (floor((time-range.lowerBound)/interval)+1)*interval
                process(sample, time: time)
                return true
            }
            if !hasSample { break }
        }
        try job.check()
        guard reader.status == .completed else { throw reader.error ?? AdvancedMediaError.unavailable }
        if let pending, pendingPTS > lastSampleTime+0.000001 {
            autoreleasepool { process(pending, time: pendingPTS) }
        }
        guard processed > 0 else { throw AdvancedMediaError.unavailable }
        // 실제 프레임이 없는 원본 경계는 미확인으로 남긴다.
        if samples.first.map({ $0.time-range.lowerBound > 0.025 }) == true {
            samples.insert(SubjectMotionSample(time: range.lowerBound, boxes: [], discontinuity: true), at: 0)
        }
        if final, range.upperBound-lastPTS > 0.000001 {
            if let last = samples.last, lastDecodedEnd >= range.upperBound-0.005, range.upperBound-last.time <= 0.2 {
                samples.append(SubjectMotionSample(time: range.upperBound, boxes: last.boxes, verifiedEmpty: last.verifiedEmpty,incomplete:last.incomplete))
            } else {
                samples.append(SubjectMotionSample(time: range.upperBound, boxes: [], discontinuity: true))
            }
        }
        return samples
    }
}


// Source analysis is on-device and never modifies the original media.
actor AdvancedSubjectAnalyzer {
    static let shared = AdvancedSubjectAnalyzer()
    private var activeFaceJob: FaceMosaicChunkJob?
    private var faceAnalysisRunning = false
    private let faceRenderContext = CIContext(options: [.cacheIntermediates: false])

    // 원본 경로/크기/수정 시각/앞뒤 콘텐츠와 분석 구간/엔진 버전으로 캐시를 격리한다.
    private func faceCheckpointDirectory(url: URL, clip: EditClip,detailed:Bool) throws -> URL {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard let size = values.fileSize, size > 0 else { throw AdvancedMediaError.unavailable }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let first = try handle.read(upToCount: 65536) ?? Data()
        try handle.seek(toOffset: UInt64(max(0, size-65536)))
        let last = try handle.read(upToCount: 65536) ?? Data()
        var hash = SHA256()
        hash.update(data: Data("face-mosaic-v6|\(detailed)|\(url.standardizedFileURL.path)|\(size)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(clip.start)|\(clip.end)".utf8))
        hash.update(data: first); hash.update(data: last)
        let name = hash.finalize().map { String(format: "%02x", $0) }.joined()
        let root = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FRAME-FaceMosaic-v6", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let directory = root.appendingPathComponent(name, isDirectory: true)
        // 오래된 분석을 제거하고 가장 최근 분석을 우선 보존한다. 원본/프로젝트 파일에는 접근하지 않는다.
        let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        let now = Date()
        let ordered = entries.filter { $0 != directory }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        var retainedBytes = 0
        for (index, entry) in ordered.enumerated() {
            let changed = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let children = (try? FileManager.default.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            let bytes = children.reduce(0) { total, child in
                total + ((try? child.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            if index >= 7 || now.timeIntervalSince(changed) > 7*86400 || retainedBytes+bytes > 128*1024*1024 {
                try? FileManager.default.removeItem(at: entry)
            } else { retainedBytes += bytes }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func automaticFaces(url: URL, clip: EditClip, blur: Bool,retryUnresolved:Bool,detailed:Bool,
                                progress: @Sendable (Double) async -> Void,
                                detail: (@Sendable (FaceMosaicAnalysisProgress) async -> Void)?) async throws -> SubjectMotionAnalysis {
        guard !faceAnalysisRunning, activeFaceJob?.snapshot().0 != nil || activeFaceJob == nil else {
            throw AdvancedMediaError.subjectAnalysisStalled
        }
        guard !clip.isStillImage, clip.start.isFinite, clip.end.isFinite,
              clip.start >= 0, clip.end > clip.start else { throw AdvancedMediaError.invalidDuration }
        faceAnalysisRunning = true
        defer { faceAnalysisRunning = false }
        let started = ProcessInfo.processInfo.systemUptime
        let directory = try faceCheckpointDirectory(url: url, clip: clip,detailed:detailed)
        let duration = clip.end-clip.start
        var samples: [SubjectMotionSample] = []
        var index = 0
        var resumedThrough = clip.start
        var cachedUnresolved=false
        var published = 0.0

        func report(_ phase: FaceMosaicAnalysisProgress.Phase, position: Double) async {
            let fraction = min(0.99, max(published, (position-clip.start)/duration*0.99))
            published = fraction
            let elapsed = ProcessInfo.processInfo.systemUptime-started
            let processed = max(0, position-resumedThrough)
            let remaining = processed > 0.25 && elapsed > 1 ?
                max(0, (clip.end-position)*elapsed/processed) : nil
            await progress(fraction)
            await detail?(FaceMosaicAnalysisProgress(phase: phase, fraction: fraction, elapsed: elapsed, remaining: remaining))
        }

        // 캐시가 연속적일 때만 재개. 손상 구간 및 뒤쪽은 다시 분석한다.
        await report(.resuming, position: clip.start)
        while let range = FaceMosaicSampling.range(start: clip.start, end: clip.end, index: index) {
            try Task.checkCancellation()
            let file = directory.appendingPathComponent("\(index).json")
            guard let data = try? Data(contentsOf: file),
                  let saved = try? JSONDecoder().decode(FaceMosaicCheckpoint.self, from: data),
                  let checked = saved.validated(for: range),
                  samples.last.map({ $0.time < checked[0].time }) ?? true else { break }
            if retryUnresolved {
                let checkedRuns=FaceMosaicSampling.confirmNegativeRuns(checked,rangeEnd:range.upperBound==clip.end ? clip.end:nil)
                if checkedRuns.contains(where:{$0.incomplete==true || ($0.boxes.isEmpty && $0.verifiedEmpty != true)}) ||
                    zip(checkedRuns,checkedRuns.dropFirst()).contains(where:{$0.1.time-$0.0.time>0.2}) ||
                    (samples.last.map{checkedRuns[0].time-$0.time>0.2} ?? false) {cachedUnresolved=true;break}
            }
            samples.append(contentsOf: checked)
            index += 1; resumedThrough = range.upperBound
            if index % 8 == 0 { await report(.resuming, position: resumedThrough) }
        }
        await report(.resuming, position: resumedThrough)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            if let savedIndex = Int(file.deletingPathExtension().lastPathComponent), savedIndex >= index {
                try? FileManager.default.removeItem(at: file)
            }
        }
        while let range = FaceMosaicSampling.range(start: clip.start, end: clip.end, index: index) {
            try Task.checkCancellation()
            var completed: [SubjectMotionSample]?
            var lastError: Error = AdvancedMediaError.unavailable
            // 첫 디코딩 실패 시 BGRA로 동일 구간 재시도. 진행 중 멈추면 취소하고 종료된 워커만 교체한다.
            for attempt in 0..<2 {
                try Task.checkCancellation()
                let job = FaceMosaicChunkJob(start: range.lowerBound)
                activeFaceJob = job
                // 처음 검사하는 정밀 창은 하드웨어 우선; 미확인 캐시의 재시도만 대체 경로 우선.
                let path = cachedUnresolved ? 1-attempt:attempt
                let format = FaceMosaicSampling.facePixelFormat(attempt: path)
                let final = range.upperBound == clip.end
                let cpuVision = FaceMosaicSampling.cpuVision(attempt: path)
                let hardwareContext = faceRenderContext
                Task.detached(priority: .utility) {
                    do {
                        job.noteStage("context")
                        let context = cpuVision ? CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true]) : hardwareContext
                        let result = try await FaceMosaicSequentialDecoder.read(url: url, range: range,
                            final: final, pixelFormat: format, job: job, context: context, cpuVision: cpuVision,detailed:detailed)
                        job.finish(.success(result))
                    } catch { job.finish(.failure(error)) }
                }
                do {
                    while true {
                        try Task.checkCancellation()
                        let (result, heartbeat, position) = job.snapshot()
                        if let result {
                            completed = try result.get()
                            break
                        }
                        if FaceMosaicSampling.isStalled(lastActivity: heartbeat, now: ProcessInfo.processInfo.systemUptime) {
                            print("Face mosaic stalled at \(job.currentStage()) / PTS \(position), attempt \(attempt)") // l10n-ignore: 내부 개발 로그
                            throw AdvancedMediaError.subjectAnalysisStalled
                        }
                        await report(attempt == 0 ? .analyzing : .retrying, position: min(range.upperBound, position))
                        try await Task.sleep(for: .milliseconds(200))
                    }
                } catch is CancellationError {
                    job.cancel()
                    throw CancellationError()
                } catch {
                    lastError = error
                    job.cancel()
                    // 현재 호출이 OS 내부에서 돌아오지 않으면 새 디코더를 계속 만들지 않는다.
                    for _ in 0..<12 where job.snapshot().0 == nil {
                        try await Task.sleep(for: .milliseconds(250))
                    }
                    guard job.snapshot().0 != nil else { throw AdvancedMediaError.subjectAnalysisStalled }
                }
                activeFaceJob = nil
                if completed != nil { break }
            }
            guard let completed else { throw lastError }
            try Task.checkCancellation()
            let saved = FaceMosaicCheckpoint(start: range.lowerBound, end: range.upperBound, samples: completed)
            guard let checked = saved.validated(for: range),
                  samples.last.map({ $0.time < checked[0].time }) ?? true else { throw AdvancedMediaError.unavailable }
            // 먼저 원자적으로 체크포인트 기록, 이후 메모리/진행률 확정.
            let file = directory.appendingPathComponent("\(index).json")
            try JSONEncoder().encode(saved).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            samples.append(contentsOf: checked)
            index += 1
            await report(.analyzing, position: range.upperBound)
        }
        try Task.checkCancellation()
        samples=FaceMosaicSampling.recoverShortMisses(FaceMosaicSampling.confirmNegativeRuns(samples,rangeEnd:clip.end))
        // 실제 검출 실패만 존재해도 무얼굴 성공과 섞지 않고 미확인 구간을 반환합니다.
        guard !samples.isEmpty else {throw AdvancedMediaError.unavailable}
        await report(.finishing, position: clip.end)
        guard try faceCheckpointDirectory(url: url, clip: clip,detailed:detailed) == directory else { throw AdvancedMediaError.unavailable }
        // 전체 시간 범위가 확정된 이후에만 프로젝트에 적용된다.
        return SubjectMotionAnalysis(sourceFile: clip.fileName, samples: samples, strength: 0.9, padding: 0.35, blur: blur)
    }

    private func generator(for asset: AVURLAsset, oriented: Bool, maximum: CGFloat) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = oriented
        generator.maximumSize = CGSize(width: maximum, height: maximum)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    func rawCenter(url: URL, displayBox: CGRect) async throws -> CGPoint {
        let asset = AVURLAsset(url:url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw AdvancedMediaError.unavailable }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let oriented = CGRect(origin: .zero,size:size).applying(transform).standardized
        guard size.width > 0, size.height > 0, oriented.width > 0, oriented.height > 0 else { throw AdvancedMediaError.unavailable }
        let display = CGPoint(x:oriented.minX + displayBox.midX*oriented.width,
                              y:oriented.minY + (1-displayBox.midY)*oriented.height)
        let raw = display.applying(transform.inverted())
        return CGPoint(x:min(1,max(0,raw.x/size.width)), y:min(1,max(0,1-raw.y/size.height)))
    }

    func subjects(url: URL, clip: EditClip, facesOnly: Bool, blur: Bool, seed: CGRect? = nil, seeds: [CGRect] = [],
                  progress: @Sendable (Double) async -> Void,
                  detail: (@Sendable (FaceMosaicAnalysisProgress) async -> Void)? = nil,retryUnresolved:Bool=false,detailed:Bool=false) async throws -> SubjectMotionAnalysis {
        if facesOnly, seed == nil, seeds.isEmpty {
            return try await automaticFaces(url: url, clip: clip, blur: blur,retryUnresolved:retryUnresolved,detailed:detailed, progress: progress, detail: detail)
        }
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
        var previousSignature: [UInt8]?
        func signature(_ frame: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating:0,count:256)
            let read = data.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data:bytes.baseAddress,width:16,height:16,bitsPerComponent:8,
                     bytesPerRow:16,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return false }
                context.draw(frame,in:CGRect(x:0,y:0,width:16,height:16))
                return true
            }
            return read ? data : nil
        }
        let initial = seeds.isEmpty ? seed.map { [$0] } ?? [] : Array(seeds.prefix(8))
        let sequences = initial.map { _ in VNSequenceRequestHandler() }
        var tracking: [VNTrackObjectRequest?] = initial.map {
            let request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: $0))
            request.trackingLevel = .accurate
            return request
        }
        for index in 0...count {
            try Task.checkCancellation()
            let time = clip.start + (clip.end - clip.start) * Double(index) / Double(count)
            let decodeTime = min(time, max(clip.start, clip.end - 0.002))
            var boxes: [CGRect] = []
            if let (frame, _) = try? await decoder.image(at: CMTime(seconds: decodeTime, preferredTimescale: 60000)) {
                if let current = signature(frame) {
                    if let old = previousSignature {
                        let distance = zip(old,current).reduce(0) { $0 + abs(Int($1.0)-Int($1.1)) }
                        if distance > 256*55 {
                            previous = nil
                            if !initial.isEmpty { tracking = tracking.map { _ in nil } }
                        }
                    }
                    previousSignature = current
                }
                if !initial.isEmpty {
                    if index == 0 {
                        boxes = initial.map(rawBox)
                        for i in tracking.indices {
                            guard let request = tracking[i], (try? sequences[i].perform([request], on: frame)) != nil else {
                                tracking[i] = nil; continue
                            }
                            request.inputObservation = request.results?.first as? VNDetectedObjectObservation ?? request.inputObservation
                        }
                    } else {
                        for i in tracking.indices {
                            guard let request = tracking[i],
                                  (try? sequences[i].perform([request], on: frame)) != nil,
                                  let observation = request.results?.first as? VNDetectedObjectObservation,
                                  observation.confidence >= 0.55 else {
                                tracking[i] = nil
                                continue
                            }
                            boxes.append(rawBox(observation.boundingBox))
                            request.inputObservation = observation
                        }
                        // 하나라도 잃으면 모자이크의 모든 개별 대상 추적을 신뢰하지 않는다.
                        if boxes.count != initial.count { boxes = [] }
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
            } else if !initial.isEmpty { tracking = tracking.map { _ in nil } }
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
        var rotation = 0.0
        var shape = CameraWarp.zero
        func rowMotion(_ a:CGImage,_ b:CGImage) -> CGPoint? {
            guard a.width == b.width, a.height == b.height, a.height >= 72 else { return nil }
            let band = max(24,a.height/3)
            let positions = [0,(a.height-band)/2,a.height-band]
            var shifts: [CGPoint] = []
            for y in positions {
                let rect = CGRect(x:0,y:y,width:a.width,height:band)
                guard let first = a.cropping(to:rect), let second = b.cropping(to:rect) else { return nil }
                let request = VNTranslationalImageRegistrationRequest(targetedCGImage:second,options:[:])
                guard (try? VNImageRequestHandler(cgImage:first,options:[:]).perform([request])) != nil,
                      let t = request.results?.first?.alignmentTransform else { return nil }
                let point = CGPoint(x:t.tx/CGFloat(a.width),y:t.ty/CGFloat(a.height))
                guard point.x.isFinite,point.y.isFinite,abs(point.x)<0.12,abs(point.y)<0.12 else { return nil }
                shifts.append(point)
            }
            let point = CGPoint(x:shifts[1].x-(shifts[0].x+shifts[2].x)/2,
                                y:shifts[1].y-(shifts[0].y+shifts[2].y)/2)
            return abs(point.x)<0.04 && abs(point.y)<0.04 ? point : nil
        }
        func residualShape(_ matrix:simd_float3x3, width:Int,height:Int,angle:Double) -> CameraWarp? {
            let w=Double(width),h=Double(height)
            func project(_ point:CGPoint) -> CGPoint? {
                let value = matrix * SIMD3<Float>(Float(point.x*w),Float(point.y*h),1)
                guard value.x.isFinite,value.y.isFinite,value.z.isFinite,abs(value.z)>0.000001 else { return nil }
                return CGPoint(x:Double(value.x/value.z)/w,y:Double(value.y/value.z)/h)
            }
            guard let center = project(CGPoint(x:0.5,y:0.5)) else { return nil }
            let points = [CGPoint(x:0,y:0),CGPoint(x:1,y:0),CGPoint(x:1,y:1),CGPoint(x:0,y:1)]
            var corners: [CGPoint] = []
            for point in points {
                guard let p = project(point) else { return nil }
                let x=(point.x-0.5)*w,y=(point.y-0.5)*h
                let rigid = CGPoint(x:center.x+(cos(angle)*x-sin(angle)*y)/w,
                                    y:center.y+(sin(angle)*x+cos(angle)*y)/h)
                let delta = CGPoint(x:p.x-rigid.x,y:p.y-rigid.y)
                guard abs(delta.x)<0.06,abs(delta.y)<0.06 else { return nil }
                corners.append(delta)
            }
            return CameraWarp(corners:corners)
        }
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
                        // Estimate rotational motion through image registration, rejecting
                        // excessive rotation/perspective rather than trusting a bad warp.
                        let homography = VNHomographicImageRegistrationRequest(targetedCGImage: frame, options: [:])
                        if (try? VNImageRequestHandler(cgImage: prior, options: [:]).perform([homography])) != nil,
                           let matrix = homography.results?.first?.warpTransform {
                            let a = Double(matrix.columns.0.x), b = Double(matrix.columns.0.y)
                            let c = Double(matrix.columns.1.x), d = Double(matrix.columns.1.y)
                            let angle = atan2(b-c, a+d)
                            if angle.isFinite, abs(angle) < 0.12, abs(a*d-b*c-1) < 0.15 {
                                rotation += angle
                                if var residual = residualShape(matrix,width:frame.width,height:frame.height,angle:angle) {
                                    residual.row = rowMotion(prior,frame) ?? .zero
                                    shape = shape.adding(residual)
                                }
                            }
                        }
                        aligned = true; validPairs += 1
                    }
                }
            }
            if !aligned && index > 0 {
                runs.append(runStart..<index)
                runStart = index; position = .zero; rotation = 0; shape = .zero
            }
            trajectory.append(CameraMotionSample(time: time, x: Double(position.x), y: Double(position.y), rotation: rotation, shape:shape))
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
                let averageRotation = window.reduce(0.0) { $0 + (trajectory[$1].rotation ?? 0) } / Double(window.count)
                corrections[index].rotation = min(0.08, max(-0.08, (trajectory[index].rotation ?? 0) - averageRotation))
                let averageShape = window.reduce(CameraWarp.zero) { $0.adding(trajectory[$1].shape ?? .zero,factor:1/Double(window.count)) }
                corrections[index].shape = (trajectory[index].shape ?? .zero).adding(averageShape,factor:-1).limited()
            }
        }
        let maxShift = corrections.reduce(0.0) { max($0, max(abs($1.x), abs($1.y))) }
        return CameraMotionAnalysis(sourceFile: clip.fileName, samples: corrections,
                                    strength: 0.85, zoom: 1 + 2.2 * maxShift)
    }
}

// 실제 인접 PTS로 보간한다. 일반 블렌드와 선택적 Vision 광류 워핑을 구분한다.
// 광류 신뢰도가 낮으면 블렌드, 장면 전환에서는 이전 프레임을 유지한다.
extension AdvancedMediaProcessor {
    func blendFrames(url: URL, output: URL, targetFPS: Int = 60, opticalFlow: Bool = false,
                     progress: @Sendable (Double) async -> Void) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw AdvancedMediaError.unavailable }
        let range = try await track.load(.timeRange)
        let nominal = Double(try await track.load(.nominalFrameRate))
        let sourceSize = try await track.load(.naturalSize)
        let orientation = try await track.load(.preferredTransform)
        let fps = Double(targetFPS)
        guard [48, 50, 60, 120].contains(targetFPS), range.duration.seconds.isFinite, range.duration.seconds > 0,
              abs(range.start.seconds) < 0.001, nominal > 0, nominal < fps - 0.5,
              sourceSize.width >= 2, sourceSize.height >= 2,
              sourceSize.width <= 4096, sourceSize.height <= 4096 else { throw AdvancedMediaError.blendUnsupported }
        // HLG/PQ BT.2020은 10비트 HEVC로 유지. 지원하지 않는 혼합/다른 HDR은 거부한다.
        var modes: Set<ExportColorMode> = []
        for format in try await track.load(.formatDescriptions) {
            let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            let primaries = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String
            let matrix = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String
            if transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String,
               primaries == kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String,
               matrix == kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String {
                modes.insert(.hdrHLG)
            } else if transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String, primaries == kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String, matrix == kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String {
                modes.insert(.hdrPQ)
            } else if (transfer == nil || transfer == kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String),
                      (primaries == nil || primaries == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String),
                      (matrix == nil || matrix == kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String) {
                modes.insert(.sdr)
            } else { throw AdvancedMediaError.blendUnsupported }
        }
        guard modes.count == 1, let mode = modes.first else { throw AdvancedMediaError.blendUnsupported }
        let hdr = mode.isHDR
        let pixelFormat = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let renderContext: CIContext
        if hdr {
            guard let space = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020) else { throw AdvancedMediaError.blendUnsupported }
            renderContext = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: space, .workingFormat: CIFormat.RGBAh.rawValue])
        } else { renderContext = context }
        let width = Int(sourceSize.width), height = Int(sourceSize.height)
        guard width % 2 == 0, height % 2 == 0 else { throw AdvancedMediaError.blendUnsupported }
        let bitrate = Int(min(120_000_000, max(2_000_000, Double(width * height) * fps * 0.12)))
        let bytes = Int64(range.duration.seconds * Double(bitrate) / 8)
        try VideoExporter.checkAvailableSpace(output.deletingLastPathComponent(), minimum: bytes * 2 + 128 * 1024 * 1024)
        let temporary = output.deletingLastPathComponent().appendingPathComponent("blend_temp_\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let flowKernel = opticalFlow ? CIKernel(source: Self.flowWarpSource) : nil
        let mergeKernel = opticalFlow ? CIColorKernel(source: Self.flowMergeSource) : nil
        if opticalFlow && (flowKernel == nil || mergeKernel == nil) { throw AdvancedMediaError.blendUnsupported }
        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat
        ])
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else { throw AdvancedMediaError.encoding }
        reader.add(readerOutput)
        guard reader.startReading() else { throw reader.error ?? AdvancedMediaError.encoding }
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mov)
        var compression: [String: Any] = [AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: targetFPS]
        if hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
        let settings: [String: Any] = [AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: mode.transferFunction,
                AVVideoYCbCrMatrixKey: hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: compression]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw AdvancedMediaError.blendUnsupported }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = orientation
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        guard writer.canAdd(input) else { throw AdvancedMediaError.encoding }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? AdvancedMediaError.encoding }
        writer.startSession(atSourceTime: .zero)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let colorSpace = CGColorSpace(name: mode == .hdrPQ ? CGColorSpace.itur_2100_PQ : hdr ? CGColorSpace.itur_2100_HLG : CGColorSpace.sRGB)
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
            var fields: MotionFields? = nil
            var flowAttempted = false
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
                    fields = nil; flowAttempted = false
                }
                let weight = min(1, max(0, (time - leftTime) / max(0.00001, rightTime - leftTime)))
                let image: CIImage
                if let right, !sceneChange, weight > 0 {
                    if let flowKernel, !flowAttempted {
                        fields = try makeMotionFields(left: left, right: right, bounds: bounds, kernel: flowKernel)
                        flowAttempted = true
                    }
                    let a: CIImage, b: CIImage
                    if let fields, let flowKernel {
                        a = try warpMotion(left, field: fields.left, fraction: weight, bounds: bounds, kernel: flowKernel)
                        b = try warpMotion(right, field: fields.right, fraction: 1-weight, bounds: bounds, kernel: flowKernel)
                    } else { a = left; b = right }
                    if fields != nil, let mergeKernel,
                       let merged=mergeKernel.apply(extent:bounds,arguments:[a,b,weight]) {
                        image=merged.cropped(to:bounds)
                    } else {
                        image = a.applyingFilter("CIDissolveTransition", parameters: [
                            "inputTargetImage": b, "inputTime": weight
                        ]).cropped(to: bounds)
                    }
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
                    if hdr {
                        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
                        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, mode == .hdrPQ ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ : kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
                        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
                    }
                    renderContext.render(image, to: buffer, bounds: bounds, colorSpace: colorSpace)
                    return adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: Int32(targetFPS)))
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
            let intersection = audioRange.intersection(range)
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
        if hdr {
            let descriptions = try await actual.load(.formatDescriptions)
            guard !descriptions.isEmpty, descriptions.allSatisfy({ format in
                CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String == mode.formatTransfer &&
                CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String == kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String &&
                CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC
            }) else { throw AdvancedMediaError.encoding }
        }
        await progress(1)
    }
}

// 광류는 480px 이하에서만 계산하고 원본 픽셀을 워핑하여 메모리/속도를 제한한다.
// 두 방향의 끝점 오차를 비교해 좌표 부호 및 방향을 선택하고, 오차 개선이 없는 경우 블렌드한다.
extension AdvancedMediaProcessor {
    private struct MotionField {
        let image: CIImage
        let scaleX: Double
        let scaleY: Double
    }
    private struct MotionFields {
        let left: MotionField
        let right: MotionField
    }

    private static let flowMergeSource = """
    kernel vec4 flowMerge(__sample a, __sample b, float t) {
        float delta = length(a.rgb-b.rgb)/max(0.25,max(length(a.rgb),length(b.rgb)));
        float confidence = 1.0-smoothstep(0.15,0.55,delta);
        float nearer = smoothstep(0.42,0.58,t);
        return mix(a,b,mix(nearer,t,confidence));
    }
    """

    private static let flowWarpSource = """
    kernel vec4 flowWarp(sampler source, sampler flow, float fraction, float sx, float sy) {
        vec2 p = destCoord();
        vec2 delta = (sample(flow, samplerTransform(flow, p)).rg - vec2(0.5)) * vec2(sx, sy);
        return sample(source, samplerTransform(source, p + fraction * delta));
    }
    """

    private func warpMotion(_ source: CIImage, field: MotionField, fraction: Double,
                            bounds: CGRect, kernel: CIKernel) throws -> CIImage {
        let scaled = field.image.transformed(by: CGAffineTransform(scaleX: bounds.width/field.image.extent.width,
                                                                    y: bounds.height/field.image.extent.height))
        let sx = field.scaleX * Double(bounds.width / field.image.extent.width)
        let sy = field.scaleY * Double(bounds.height / field.image.extent.height)
        let margin = CGFloat(max(abs(sx),abs(sy))/2)
        guard let result = kernel.apply(extent: bounds, roiCallback: { index, rect in
            index == 0 ? rect.insetBy(dx: -margin, dy: -margin) : rect
        }, arguments: [source.clampedToExtent(), scaled.clampedToExtent(), fraction, sx, sy]) else {
            throw AdvancedMediaError.encoding
        }
        return result.cropped(to: bounds)
    }

    private func makeMotionFields(left: CIImage, right: CIImage, bounds: CGRect, kernel: CIKernel) throws -> MotionFields? {
        let scale = min(1, 480/max(bounds.width,bounds.height))
        let size = CGSize(width: max(2, floor(bounds.width*scale)), height: max(2, floor(bounds.height*scale)))
        let small = CGRect(origin: .zero, size: size)
        let a = left.transformed(by: CGAffineTransform(scaleX: size.width/bounds.width, y: size.height/bounds.height))
        let b = right.transformed(by: CGAffineTransform(scaleX: size.width/bounds.width, y: size.height/bounds.height))
        guard let ca = context.createCGImage(a, from: small, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)),
              let cb = context.createCGImage(b, from: small, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else {
            throw AdvancedMediaError.encoding
        }
        func flow(_ source: CGImage, _ target: CGImage) throws -> CIImage {
            let request = VNGenerateOpticalFlowRequest(targetedCGImage: target, options: [:])
            request.computationAccuracy = .medium
            request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
            try VNImageRequestHandler(cgImage: source, options: [:]).perform([request])
            guard let buffer = request.results?.first?.pixelBuffer,
                  CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_TwoComponent32Float,
                  CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw AdvancedMediaError.encoding }
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            let row = CVPixelBufferGetBytesPerRow(buffer)
            guard width == Int(size.width), height == Int(size.height),
                  let base = CVPixelBufferGetBaseAddress(buffer) else { throw AdvancedMediaError.encoding }
            var rgba = [Float](repeating: 1, count: width*height*4)
            for y in 0..<height {
                let values = base.advanced(by: y*row).assumingMemoryBound(to: Float.self)
                for x in 0..<width {
                    let i = (y*width+x)*4
                    let dx = values[x*2], dy = values[x*2+1]
                    rgba[i] = 0.5 + (dx.isFinite ? max(-64,min(64,dx))/128 : 0)
                    rgba[i+1] = 0.5 + (dy.isFinite ? max(-64,min(64,dy))/128 : 0)
                    rgba[i+2] = 0
                }
            }
            let pixels = rgba.withUnsafeBytes { Data($0) }
            return CIImage(bitmapData: pixels, bytesPerRow: width*16, size: size, format: .RGBAf, colorSpace: nil)
        }
        try Task.checkCancellation()
        let first = try flow(ca,cb)
        try Task.checkCancellation()
        let second = try flow(cb,ca)
        func difference(_ image: CIImage, _ target: CIImage) -> Double {
            let diff = image.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: target])
                .cropped(to: small).applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: small)])
            var pixels = [Float](repeating: 0, count: 4)
            pixels.withUnsafeMutableBytes { bytes in
                if let address = bytes.baseAddress {
                    context.render(diff, toBitmap: address, rowBytes: 16, bounds: CGRect(x: 0,y: 0,width: 1,height: 1), format: .RGBAf, colorSpace: nil)
                }
            }
            return pixels.prefix(3).reduce(0.0) { $0 + abs(Double($1)) }
        }
        let baseline = difference(a,b)
        guard baseline.isFinite, baseline > 0.001 else { return nil }
        func best(_ source: CIImage, _ target: CIImage) throws -> MotionField? {
            var winner: MotionField? = nil, score = baseline * 0.98
            for raw in [first,second] {
                for fieldImage in [raw, raw.transformed(by: CGAffineTransform(a: 1,b: 0,c: 0,d: -1,tx: 0,ty: size.height))] {
                    for sx in [-128.0,128.0] {
                        for sy in [-128.0,128.0] {
                            try Task.checkCancellation()
                            let field = MotionField(image: fieldImage, scaleX: sx, scaleY: sy)
                            let warped = try warpMotion(source, field: field, fraction: 1, bounds: small, kernel: kernel)
                            let error = difference(warped,target)
                            if error.isFinite, error < score { winner = field; score = error }
                        }
                    }
                }
            }
            return winner
        }
        guard let forward = try best(a,b), let backward = try best(b,a) else { return nil }
        return MotionFields(left: forward, right: backward)
    }
}
