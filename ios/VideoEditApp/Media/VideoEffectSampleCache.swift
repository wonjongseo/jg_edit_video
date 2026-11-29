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
