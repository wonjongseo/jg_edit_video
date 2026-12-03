import AVFoundation
import CoreImage
import UIKit

// 일반 정지/내보내기와 달리 스크럽은 가까운 프레임 및 작은 미리보기를 허용합니다.
enum PreviewFrameQuality: Equatable, Sendable {
    case precise
    case scrub

    var sourceMaxDimension: CGFloat { self == .scrub ? 640 : 1280 }
}

// 원본 디코더에서 프레임을 가져와 실제 효과 합성 함수를 직접 실행합니다.
// AVPlayer/커스텀 비디오 합성의 정지 seek 또는 이미지 생성 성공 여부에 의존하지 않습니다.
actor EditorPausedFrameRenderer {
    static let shared = EditorPausedFrameRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let sourceCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 16
        return cache
    }()

    // 스크럽에서 허용한 근접 프레임이 정밀 프레임 캐시에 섞이지 않게 분리합니다.
    private let scrubSourceCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.countLimit = 12
        return cache
    }()

    private var activeScrubSession: UUID?
    private var scrubCompositionGenerator: (asset: AVAsset, composition: AVVideoComposition, generator: AVAssetImageGenerator)?
    private var scrubSourceGenerators: [URL: AVAssetImageGenerator] = [:]

    func releaseCaches() {
        sourceCache.removeAllObjects()
        scrubSourceCache.removeAllObjects()
        scrubCompositionGenerator = nil
        scrubSourceGenerators.removeAll()
        context.clearCaches()
    }

    func endScrubSession(_ session: UUID) {
        guard activeScrubSession == session else { return }
        activeScrubSession = nil
        scrubCompositionGenerator = nil
        scrubSourceGenerators.removeAll()
    }

    private func prepareScrubSession(_ session: UUID?) {
        guard let session, activeScrubSession != session else { return }
        activeScrubSession = session
        scrubCompositionGenerator = nil
        scrubSourceGenerators.removeAll()
    }

    private func compositionGenerator(asset: AVAsset, composition: AVVideoComposition,
                                      quality: PreviewFrameQuality, session: UUID?) -> AVAssetImageGenerator {
        let reusable = quality == .scrub && session != nil && activeScrubSession == session
        if reusable, let cached = scrubCompositionGenerator,
           cached.asset === asset, cached.composition === composition { return cached.generator }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = composition
        if quality == .scrub {
            generator.maximumSize = CGSize(width: quality.sourceMaxDimension, height: quality.sourceMaxDimension)
        }
        if reusable { scrubCompositionGenerator = (asset, composition, generator) }
        return generator
    }

    private func sourceGenerator(url: URL, quality: PreviewFrameQuality, session: UUID?) -> AVAssetImageGenerator {
        let reusable = quality == .scrub && session != nil && activeScrubSession == session
        if reusable, let cached = scrubSourceGenerators[url] { return cached }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = false
        // 작은 디코드 프레임도 원본과 같은 좌표계로 정규화됩니다.
        generator.maximumSize = CGSize(width: quality.sourceMaxDimension, height: quality.sourceMaxDimension)
        if reusable {
            // 많은 PIP/전환 클립을 지나가도 디코더를 무한정 보유하지 않습니다.
            if scrubSourceGenerators.count >= 4, let first = scrubSourceGenerators.keys.first {
                scrubSourceGenerators.removeValue(forKey: first)
            }
            scrubSourceGenerators[url] = generator
        }
        return generator
    }

    func frame(asset: AVAsset, videoComposition: AVVideoComposition, time: Double,
               colorOverrides: [UUID: PreviewColorOverride] = [:], canvasOverrides: [UUID: EditClip] = [:], pipOverrides: [UUID: VideoLayer] = [:], motionPreviewTime: Double? = nil,
               quality: PreviewFrameQuality = .precise, scrubSession: UUID? = nil) async throws -> CGImage {
        try Task.checkCancellation()
        guard time.isFinite else { throw CompositionError.missingCompositionFrame(time) }
        let target = CMTime(seconds: max(0, time), preferredTimescale: 600)
        if quality == .scrub { prepareScrubSession(scrubSession) }
        if videoComposition.customVideoCompositorClass == nil {
            let generator = compositionGenerator(asset: asset, composition: videoComposition,
                                                 quality: quality, session: scrubSession)
            let image = try await decode(generator, at: target, quality: quality)
            try Task.checkCancellation()
            guard quality == .scrub, CGFloat(max(image.width, image.height)) > quality.sourceMaxDimension else { return image }
            // 일부 구성에서 생성기의 최대 크기 제한이 적용되지 않아도 스크럽 출력은 제한합니다.
            let source = CIImage(cgImage: image)
            return try makeFrame(source, bounds: source.extent, quality: quality, time: time)
        }
        // Instructions are disjoint, sorted half-open time ranges. Find one without
        // allocating or scanning every section for each scrub frame.
        let instructions = videoComposition.instructions
        var low = 0, high = instructions.count
        while low < high {
            let middle = low+(high-low)/2
            if instructions[middle].timeRange.start <= target { low = middle+1 }
            else { high = middle }
        }
        guard low > 0, let scene = instructions[low-1] as? FrameInstruction,
              CMTimeRangeContainsTime(scene.timeRange, time: target) else {
            throw CompositionError.missingCompositionFrame(time)
        }
        var sources: [CMPersistentTrackID: CGImage] = [:]
        let cache = quality == .scrub ? scrubSourceCache : sourceCache
        for plane in scene.planes {
            try Task.checkCancellation()
            let elapsed = max(0, target.seconds - plane.start)
            let speed = plane.sourcePlaybackRate ?? min(10, max(0.25, plane.clip.speed))
            let duration = plane.sourceRange.duration.seconds
            let sourceSeconds = plane.sourceRange.start.seconds + (plane.clip.isStillImage || plane.effectLocalTime != nil ? 0 : min(max(0, duration - 1.0 / 600), elapsed * speed))
            let sourceTime = CMTime(seconds: sourceSeconds, preferredTimescale: 600)
            let key = "\(plane.sourceURL.path)|\(sourceTime.value)" as NSString
            let frame: CGImage
            if let cached = cache.object(forKey: key) {
                frame = cached
            } else {
                let generator = sourceGenerator(url: plane.sourceURL, quality: quality, session: scrubSession)
                frame = try await decode(generator, at: sourceTime, quality: quality)
                try Task.checkCancellation()
                cache.setObject(frame, forKey: key, cost: frame.bytesPerRow * frame.height)
            }
            sources[plane.track] = frame
        }
        try Task.checkCancellation()
        let bounds = CGRect(origin: .zero, size: videoComposition.renderSize)
        var resolved: [UUID: ResolvedPreviewColor] = [:]
        for plane in scene.allPlanes {
            if let override = colorOverrides[plane.clip.id] { resolved[plane.clip.id] = try ResolvedPreviewColor(override) }
        }
        let result = try FrameRenderPipeline.render(scene: scene, time: target.seconds, bounds: bounds, colorOverrides: resolved, canvasOverrides: canvasOverrides, pipOverrides: pipOverrides, motionPreviewTime:motionPreviewTime) { plane in
            sources[plane.track].map { CIImage(cgImage: $0) }
        }
        return try makeFrame(result, bounds: bounds, quality: quality, time: time)
    }

    private func makeFrame(_ image: CIImage, bounds: CGRect, quality: PreviewFrameQuality, time: Double) throws -> CGImage {
        // 전체 합성 좌표계/효과 타이밍은 유지한 채 표시용 출력만 줄입니다.
        var output = image
        var outputBounds = bounds
        if max(bounds.width, bounds.height) > quality.sourceMaxDimension {
            let factor = quality.sourceMaxDimension / max(bounds.width, bounds.height)
            let width = max(1, min(quality.sourceMaxDimension, (bounds.width * factor).rounded()))
            let height = max(1, min(quality.sourceMaxDimension, (bounds.height * factor).rounded()))
            outputBounds = CGRect(x: 0, y: 0, width: width, height: height)
            output = image.transformed(by: CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                .transformed(by: CGAffineTransform(scaleX: width / bounds.width, y: height / bounds.height))
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let frame = context.createCGImage(output, from: outputBounds, format: .RGBA8, colorSpace: colorSpace) else {
            throw CompositionError.missingCompositionFrame(time)
        }
        try Task.checkCancellation()
        return frame
    }

    private func decode(_ generator: AVAssetImageGenerator, at time: CMTime, quality: PreviewFrameQuality) async throws -> CGImage {
        let initialTolerance: CMTime = quality == .scrub ? CMTime(value: 1, timescale: 12) : .zero
        generator.requestedTimeToleranceBefore = initialTolerance
        generator.requestedTimeToleranceAfter = initialTolerance
        return try await withTaskCancellationHandler(operation: {
            do {
                try Task.checkCancellation()
                let (image, _) = try await generator.image(at: time)
                return image
            } catch {
                try Task.checkCancellation()
                // 스크럽은 이미 근접 프레임을 허용하므로 같은 실패를 반복하지 않습니다.
                guard quality == .precise else { throw error }
                // VFR/HEVC 등에서 정확한 시점의 디코딩 요청이 실패하면 인접 프레임을 허용합니다.
                let tolerance = CMTime(value: 1, timescale: 15)
                generator.requestedTimeToleranceBefore = tolerance
                generator.requestedTimeToleranceAfter = tolerance
                let (image, _) = try await generator.image(at: time)
                try Task.checkCancellation()
                return image
            }
        }, onCancel: {
            generator.cancelAllCGImageGeneration()
        })
    }
}
