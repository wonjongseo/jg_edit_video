import AVFoundation
import CoreImage
import Foundation

// 앱에 포함된 한 개의 무음 샘플 영상만 사용합니다.
// EffectSample.mp4는 해안 도시와 움직이는 전차를 코드로 그린 자체 제작 3초 일러스트 영상입니다.
// 실제 효과 렌더러를 작은 해상도에서 실행하며, 셀별 AVPlayer나 120개의 MP4를 만들지 않습니다.
actor VideoEffectSampleCache {
    static let shared = VideoEffectSampleCache()
    static let duration: Double = 3
    static let fps: Double = 12
    static let frameCount = 36
    static let posterIndex = 15
    static var sampleURL: URL? { Bundle.main.url(forResource: "EffectSample", withExtension: "mp4") }

    struct Preview: @unchecked Sendable {
        let frames: [CGImage]
        let interval: Double

        func frame(at date: Date) -> CGImage? {
            guard !frames.isEmpty else { return nil }
            guard frames.count > 1, interval > 0 else { return frames.first }
            let cycle = Double(frames.count) * interval
            let offset = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
            let index = min(frames.count - 1, max(0, Int(offset / interval)))
            return frames[index]
        }
    }

    private final class CachedPreview {
        let preview: Preview
        init(_ preview: Preview) { self.preview = preview }
    }

    private enum SampleError: Error { case missingResource, missingFrame }

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let cache = NSCache<NSString, CachedPreview>()
    private var sourceTask: Task<[CGImage], Error>?
    private var posterTask: Task<CGImage, Error>?

    init() {
        // 고해상도 프로젝트 영상과 별개로 작은 썸네일만 메모리에 캐시합니다.
        cache.totalCostLimit = 40 * 1024 * 1024
        cache.countLimit = 44
    }

    // 정지 썸네일은 영상의 한 프레임만 먼저 가져옵니다.
    private func posterSource() async throws -> CGImage {
        if let posterTask { return try await posterTask.value }
        let task = Task.detached(priority: .utility) { () async throws -> CGImage in
            guard let url = Self.sampleURL else { throw SampleError.missingResource }
            let generator = Self.generator(url)
            let (image, _) = try await generator.image(at: Self.presentationTime(Self.posterIndex))
            return image
        }
        posterTask = task
        do {
            return try await task.value
        } catch {
            posterTask = nil
            throw error
        }
    }

    // 여러 셀이 동시에 요청해도 영상은 12fps의 공통 프레임들로 한 번만 디코딩됩니다.
    private func loopSource() async throws -> [CGImage] {
        if let sourceTask { return try await sourceTask.value }
        let task = Task.detached(priority: .utility) { () async throws -> [CGImage] in
            guard let url = Self.sampleURL else { throw SampleError.missingResource }
            let generator = Self.generator(url)
            var frames: [CGImage] = []
            frames.reserveCapacity(Self.frameCount)
            for index in 0..<Self.frameCount {
                try Task.checkCancellation()
                let (image, _) = try await generator.image(at: Self.presentationTime(index))
                frames.append(image)
            }
            return frames
        }
        sourceTask = task
        do {
            return try await task.value
        } catch {
            sourceTask = nil
            throw error
        }
    }

    private static func presentationTime(_ index: Int) -> CMTime {
        // 샘플은 24fps이므로 2프레임씩 건너뛰어 정확한 디코딩 시점을 사용합니다.
        CMTime(value: Int64(index * 2), timescale: 24)
    }

    private static func generator(_ url: URL) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 384, height: 216)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    func preview(kind: String, animated: Bool) async throws -> Preview {
        let key = "\(kind):\(animated ? "loop" : "poster")" as NSString
        if let hit = cache.object(forKey: key) { return hit.preview }
        try Task.checkCancellation()
        let originals: [CGImage]
        if animated { originals = try await loopSource() }
        else { originals = [try await posterSource()] }
        try Task.checkCancellation()
        // await 사이에 다른 셀이 같은 캐시를 채웠을 수 있습니다.
        if let hit = cache.object(forKey: key) { return hit.preview }
        var images: [CGImage] = []
        images.reserveCapacity(originals.count)
        for (index, original) in originals.enumerated() {
            try Task.checkCancellation()
            let sampleIndex = animated ? index : Self.posterIndex
            let frame = try autoreleasepool {
                let source = CIImage(cgImage: original)
                let time = Double(sampleIndex) / Self.fps
                let rendered = VideoEffectRenderer.apply(kind, image: source, bounds: source.extent,
                                                          time: time, duration: Self.duration)
                // 실제 프레임과 동일한 효과이되, 화면에 표시하는 크기만 줄입니다.
                let scaled = rendered.transformed(by: CGAffineTransform(scaleX: 240 / source.extent.width,
                                                                         y: 135 / source.extent.height))
                let bounds = CGRect(x: 0, y: 0, width: 240, height: 135)
                guard let cg = context.createCGImage(scaled, from: bounds) else { throw SampleError.missingFrame }
                return cg
            }
            images.append(frame)
            // 다른 보이는 셀의 정지 썸네일과 스크롤 취소 요청에 실행 기회를 줍니다.
            await Task.yield()
        }
        try Task.checkCancellation()
        let preview = Preview(frames: images, interval: 1 / Self.fps)
        let cost = images.reduce(0) { $0 + $1.bytesPerRow * $1.height }
        cache.setObject(CachedPreview(preview), forKey: key, cost: cost)
        return preview
    }
}

// 두 개의 자체 제작 영상으로 모든 전환을 같은 렌더러에서 미리 봅니다.
actor TransitionSampleCache {
    static let shared = TransitionSampleCache()
    static let secondSampleURL = Bundle.main.url(forResource: "TransitionSampleB", withExtension: "mp4")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private final class Box {
        let preview: VideoEffectSampleCache.Preview
        init(_ preview: VideoEffectSampleCache.Preview) { self.preview = preview }
    }
    private let cache = NSCache<NSString, Box>()
    private var framesTask: Task<([CGImage],[CGImage]),Error>?
    private var stillTask: Task<([CGImage],[CGImage]),Error>?
    private enum SampleError: Error { case missingVideo, missingFrame }

    init() {
        cache.totalCostLimit = 28 * 1024 * 1024
        cache.countLimit = 35
    }

    private func originals() async throws -> ([CGImage],[CGImage]) {
        if let framesTask { return try await framesTask.value }
        let task = Task.detached(priority: .utility) { () async throws -> ([CGImage],[CGImage]) in
            guard let a = VideoEffectSampleCache.sampleURL, let b = Self.secondSampleURL else { throw SampleError.missingVideo }
            func decode(_ url: URL) async throws -> [CGImage] {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 192, height: 108)
                generator.requestedTimeToleranceBefore = CMTime(value: 1,timescale: 24)
                generator.requestedTimeToleranceAfter = CMTime(value: 1,timescale: 24)
                var frames: [CGImage] = []
                for i in 0..<24 {
                    try Task.checkCancellation()
                    let (image,_) = try await generator.image(at: CMTime(value: Int64(i*2),timescale:24))
                    frames.append(image)
                }
                return frames
            }
            return (try await decode(a), try await decode(b))
        }
        framesTask = task
        do { return try await task.value }
        catch { framesTask = nil; throw error }
    }

    // 포스터 하나를 위해 48개 프레임 전체를 먼저 디코드하지 않습니다.
    private func stillOriginals() async throws -> ([CGImage], [CGImage]) {
        if let stillTask { return try await stillTask.value }
        let task = Task.detached(priority: .utility) { () async throws -> ([CGImage], [CGImage]) in
            guard let a = VideoEffectSampleCache.sampleURL, let b = Self.secondSampleURL else { throw SampleError.missingVideo }
            func decode(_ url: URL) async throws -> CGImage {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 192, height: 108)
                generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 24)
                generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 24)
                return try await generator.image(at: CMTime(value: 22, timescale: 24)).0
            }
            let first = try await decode(a)
            let second = try await decode(b)
            return ([first], [second])
        }
        stillTask = task
        do { return try await task.value }
        catch { stillTask = nil; throw error }
    }

    func preview(kind: String, animated: Bool) async throws -> VideoEffectSampleCache.Preview {
        let key = "\(kind)|\(animated)" as NSString
        if let hit = cache.object(forKey: key) { return hit.preview }
        let (first,second) = try await (animated ? originals() : stillOriginals())
        try Task.checkCancellation()
        if let hit = cache.object(forKey: key) { return hit.preview }
        let bounds = CGRect(x: 0,y: 0,width: 192,height: 108)
        func normalized(_ frame: CGImage) -> CIImage {
            let source = CIImage(cgImage: frame)
            return source.transformed(by: CGAffineTransform(scaleX: bounds.width/source.extent.width,
                                                           y: bounds.height/source.extent.height)).cropped(to: bounds)
        }
        var images: [CGImage] = []
        for i in animated ? Array(0..<24) : [11] {
            try Task.checkCancellation()
            let progress = min(1,max(0,(Double(i)-4)/15))
            let result = try autoreleasepool {
                let index = animated ? i : 0
                let a = normalized(first[index]), b = normalized(second[index])
                let rendered = TransitionRenderer.render(kind, from: a, to: b, bounds: bounds, progress: progress)
                guard let frame = context.createCGImage(rendered, from: bounds) else { throw SampleError.missingFrame }
                return frame
            }
            images.append(result)
            await Task.yield()
        }
        try Task.checkCancellation()
        let result = VideoEffectSampleCache.Preview(frames: images, interval: 1/12)
        cache.setObject(Box(result), forKey: key, cost: images.reduce(0) { $0+$1.bytesPerRow*$1.height })
        return result
    }
}
