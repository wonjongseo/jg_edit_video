import AVFoundation
import CoreImage
import UIKit
import ImageIO
import UniformTypeIdentifiers

enum LayerMask {
    static func make(for layer: VideoLayer) -> CIImage? {
        if let settings = layer.clip.advancedMask { return make(settings: settings) }
        guard let shape = layer.maskShape ?? (layer.circleMask == true ? "circle" : nil), shape != "none" else { return nil }
        return make(settings: AdvancedMask(shape: shape, scale: layer.maskScale ?? 1, x: layer.maskX ?? 0.5,
                                           y: layer.maskY ?? 0.5, feather: layer.maskFeather ?? 0,
                                           inverted: layer.maskInverted == true))
    }

    static func make(settings: AdvancedMask) -> CIImage? {
        let shape = settings.shape
        guard shape != "none" else { return nil }
        let dimension = 256
        guard let context = CGContext(data: nil, width: dimension, height: dimension, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
        context.setFillColor(gray: 0, alpha: 1); context.fill(rect)
        context.setFillColor(gray: 1, alpha: 1)
        let scale = min(1, max(0.1, settings.scale))
        let centerX = min(1, max(0, settings.x)) * Double(dimension)
        let centerY = (1 - min(1, max(0, settings.y))) * Double(dimension)
        let side = (Double(dimension) - 2) * scale
        let inner = CGRect(x: centerX - side / 2, y: centerY - side / 2, width: side, height: side)
        switch shape {
        case "circle", "ellipse": context.fillEllipse(in: inner)
        case "rectangle": context.fill(inner.insetBy(dx: 24 * scale, dy: 24 * scale))
        case "rounded": context.addPath(CGPath(roundedRect: inner.insetBy(dx: 12 * scale, dy: 12 * scale), cornerWidth: 38 * scale, cornerHeight: 38 * scale, transform: nil)); context.fillPath()
        case "diamond":
            context.move(to: CGPoint(x: inner.midX, y: inner.maxY)); context.addLine(to: CGPoint(x: inner.maxX, y: inner.midY))
            context.addLine(to: CGPoint(x: inner.midX, y: inner.minY)); context.addLine(to: CGPoint(x: inner.minX, y: inner.midY))
            context.closePath(); context.fillPath()
        case "star":
            for i in 0..<10 {
                let angle = Double(i) * .pi / 5 + .pi / 2
                let radius = side * (i % 2 == 0 ? 0.49 : 0.22)
                let point = CGPoint(x: inner.midX + cos(angle)*radius, y: inner.midY + sin(angle)*radius)
                if i == 0 { context.move(to: point) } else { context.addLine(to: point) }
            }
            context.closePath(); context.fillPath()
        case "heart":
            let path = CGMutablePath()
            path.move(to: CGPoint(x: inner.midX, y: inner.minY))
            path.addCurve(to: CGPoint(x: inner.midX, y: inner.midY + side*0.24),
                          control1: CGPoint(x: inner.minX-side*0.35, y: inner.midY+side*0.13),
                          control2: CGPoint(x: inner.minX+side*0.13, y: inner.maxY+side*0.25))
            path.addCurve(to: CGPoint(x: inner.midX, y: inner.minY),
                          control1: CGPoint(x: inner.maxX-side*0.13, y: inner.maxY+side*0.25),
                          control2: CGPoint(x: inner.maxX+side*0.35, y: inner.midY+side*0.13))
            path.closeSubpath(); context.addPath(path); context.fillPath()
        case "horizontal":
            context.fill(CGRect(x:0,y:centerY-side*0.25,width:Double(dimension),height:side*0.5))
        case "vertical":
            context.fill(CGRect(x:centerX-side*0.25,y:0,width:side*0.5,height:Double(dimension)))
        default: return nil
        }
        guard let cg = context.makeImage() else { return nil }
        var image = CIImage(cgImage: cg)
        let feather = min(0.2, max(0, settings.feather)) * Double(dimension)
        if feather > 0 { image = image.clampedToExtent().applyingGaussianBlur(sigma: feather).cropped(to: rect) }
        if settings.inverted { image = image.applyingFilter("CIColorInvert").cropped(to: rect) }
        return image
    }
}

struct FramePlane {
    let track: CMPersistentTrackID
    let transform: CGAffineTransform
    let clip: EditClip
    let start: Double
    let sourceURL: URL
    let sourceRange: CMTimeRange
    let sourceSize: CGSize
    var pip: VideoLayer?
    var chromaData: Data? = nil
    var maskImage: CIImage? = nil
    // 캔버스 좌상단 기준으로 실제 잘라낼 위치와 크기입니다.
    var cropPlacement: CGRect? = nil
    var backgroundImage: CIImage? = nil
    var lut: CubeLUT? = nil
    var rgbCurveData: Data? = nil
    var hslData: Data? = nil
    var sourcePlaybackRate: Double? = nil
    var effectLocalTime: Double? = nil
    var sourceIsHDR: Bool = false

    // 원본 방향·배치·색공간은 동일하게 처리하며 동적 필터/모션 평가만 생략합니다.
    var canUsePlainMainRendering: Bool {
        pip == nil && !CompositionBuilder.requiresCustomClipRendering(clip) &&
            clip.mainMotion?.isEmpty != false && clip.fadeIn != true &&
            chromaData == nil && maskImage == nil && cropPlacement == nil &&
            backgroundImage == nil && lut == nil && rgbCurveData == nil && hslData == nil
    }
}

struct TransitionTrackMedia {
    let source: AVAssetTrack
    let plane: FramePlane
    let range: CMTimeRange
}

struct FrameTransition {
    let range: CMTimeRange
    let other: FramePlane
    let heldFrame: FrameRaster
    let kind: String
    let primaryIsIncoming: Bool
    let progressFrom: Double
    let progressTo: Double

    func progress(at time: Double) -> Double {
        let fraction = min(1,max(0,(time-range.start.seconds)/max(0.001,range.duration.seconds)))
        return progressFrom + (progressTo-progressFrom)*fraction
    }
}

// GIF 준비 단계에서 전체 프레임을 디코딩하거나 PNG로 복사하지 않습니다.
final class LazyGIFArtwork: @unchecked Sendable {
    struct Style: Sendable {
        let flipX: Bool
        let flipY: Bool
        let shadow: Bool
        var settings: StickerShadowSettings? = nil
    }
    private let id = UUID().uuidString
    private let source: CGImageSource
    private let size: CGSize
    private let pixelLimit: Int
    private let style: Style
    let timing: FrameAnimationTiming
    private let lock = NSLock()
    private static let cache: NSCache<NSString, CGImage> = {
        let value = NSCache<NSString, CGImage>()
        value.countLimit = 48
        value.totalCostLimit = 48 * 1024 * 1024
        return value
    }()

    init(url: URL, size: CGSize, style: Style) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw CompositionError.missingMedia(url.lastPathComponent)
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw CompositionError.missingMedia(url.lastPathComponent) }
        self.source = source
        self.style = style
        pixelLimit = GIFFrames.maximumPixelSize(frameCount: count)
        let side = min(CGFloat(pixelLimit), max(1, min(size.width, size.height)))
        self.size = CGSize(width: side, height: side)
        var delays: [Double] = []
        delays.reserveCapacity(count)
        for index in 0..<count {
            try Task.checkCancellation()
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            delays.append((gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ??
                          (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1)
        }
        timing = FrameAnimationTiming(delays: delays)
    }

    static func clearMemory() { cache.removeAllObjects() }

    func frame(at time: Double) throws -> CGImage {
        guard let index = timing.index(at: time) else { throw ExportError.rasterStorageFailed }
        let key = "\(id)|\(index)" as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        lock.lock(); defer { lock.unlock() }
        if let cached = Self.cache.object(forKey: key) { return cached }
        let image = try autoreleasepool { () throws -> CGImage in
            guard let raw = GIFFrames.thumbnail(source, index: index, maximumPixelSize: pixelLimit),
                  let styled = Self.render(raw, size: size, style: style) else { throw ExportError.rasterStorageFailed }
            return styled
        }
        let cost = image.bytesPerRow * image.height
        if cost <= 48 * 1024 * 1024 { Self.cache.setObject(image, forKey: key, cost: cost) }
        return image
    }

    // UIKit/View 없이 합성 큐에서 실행 가능. 미리보기의 가져온 GIF도 같은 렌더 함수를 사용합니다.
    static func render(_ image: CGImage, size: CGSize, style: Style) -> CGImage? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= 8192, size.height <= 8192,
              let context = CGContext(data: nil, width: Int(ceil(size.width)), height: Int(ceil(size.height)),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(origin: .zero, size: size)
        let edge = min(size.width, size.height)
        let settings = style.settings ?? StickerShadowSettings()
        if style.shadow {
            context.setShadow(offset: settings.offset(edge: edge, yUp: true),
                blur: edge * CGFloat(settings.safeBlur), color: settings.cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: style.flipX ? -1 : 1, y: style.flipY ? -1 : 1)
        context.translateBy(x: -rect.midX, y: -rect.midY)
        let inset = edge * CGFloat(0.1 + settings.extraInset)
        let area = style.shadow ? rect.insetBy(dx: inset, dy: inset) : rect
        let factor = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
        let width = CGFloat(image.width) * factor, height = CGFloat(image.height) * factor
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height))
        if style.shadow { context.endTransparencyLayer() }
        return context.makeImage()
    }
}

struct FrameArtwork {
    let overlay: CanvasOverlay
    let raster: FrameRaster?
    var animation: LazyGIFArtwork? = nil
    var opacityVariants: [FrameRaster] = []
    var drawingRenderSize: CGSize? = nil

    func animatedFrame(at time: Double) throws -> CGImage? {
        try animation?.frame(at: time)
    }

    func image(at time: Double, pose: VisualMotionValue? = nil) throws -> CIImage {
        if let size = drawingRenderSize, let drawing = overlay.drawing {
            let progress = overlay.drawingProgress(at:time)
            if progress < 1 {
                guard let cg = DrawingArtworkRenderer.image(drawing,size:size,progress:progress) else { throw ExportError.rasterStorageFailed }
                return CIImage(cgImage:cg)
            }
        }
        guard opacityVariants.count == 4 else {
            guard let raster else { throw ExportError.rasterStorageFailed }
            return CIImage(cgImage: try raster.image())
        }
        let value = pose ?? overlay.motionValue(at: time)
        let fill = value.scalar(.textFillOpacity), background = value.scalar(.textBackgroundOpacity)
        // 필요한 끝점만 로드합니다. 최종 alpha 보간식은 기존과 같습니다.
        func row(_ base: Int) throws -> CIImage {
            if fill <= 0 { return CIImage(cgImage: try opacityVariants[base].image()) }
            if fill >= 1 { return CIImage(cgImage: try opacityVariants[base+1].image()) }
            return blend(CIImage(cgImage: try opacityVariants[base].image()), CIImage(cgImage: try opacityVariants[base+1].image()), fill)
        }
        func blend(_ a: CIImage, _ b: CIImage, _ fraction: Double) -> CIImage {
            if fraction <= 0 { return a }; if fraction >= 1 { return b }
            return a.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: b, kCIInputTimeKey: fraction
            ]).cropped(to: a.extent)
        }
        if background <= 0 { return try row(0) }
        if background >= 1 { return try row(2) }
        return blend(try row(0), try row(2), background)
    }
}

// 고정 버킷으로 장시간 내보내기에서도 샘플 개수에 따라 메모리가 증가하지 않습니다.
struct PerformanceLatencyHistogram {
    private static let bounds: [Double] = [1,2,4,8,12,16.7,24,33.4,50,67,100,150,250,500,1000,2000,5000]
    private var buckets = Array(repeating: 0, count: PerformanceLatencyHistogram.bounds.count + 1)
    private(set) var count = 0
    private(set) var maximum = 0.0

    mutating func record(seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let ms = seconds * 1000
        guard ms.isFinite else { return }
        let index = Self.bounds.firstIndex { ms <= $0 } ?? Self.bounds.count
        buckets[index] += 1
        count += 1
        maximum = max(maximum, ms)
    }

    func percentile(_ fraction: Double) -> Double {
        guard count > 0, fraction.isFinite else { return 0 }
        let target = max(1, Int(ceil(Double(count) * min(1, max(0,fraction)))))
        var accumulated = 0
        for (index, value) in buckets.enumerated() {
            accumulated += value
            if accumulated >= target {
                return index < Self.bounds.count ? min(maximum, Self.bounds[index]) : maximum
            }
        }
        return maximum
    }

    var summary: String {
        count == 0 ? AppString.noMeasurements.localized : AppString.valueCallsP50ValueMsP95ValueMsMaxValueMs.format( count, percentile(0.5), percentile(0.95), maximum)
    }
}

// AVAssetExportSession 진행률이 아직 0이어도 커스텀 합성 요청은 실제로 완료될 수 있습니다.
final class ExportRenderTelemetry: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var latestTime: Double = 0
    private var renderSeconds = 0.0
    private var longestRender = 0.0
    private var latency = PerformanceLatencyHistogram()

    func record(time: Double, renderDuration: Double = 0) {
        lock.lock(); defer { lock.unlock() }
        count += 1
        if time.isFinite { latestTime = max(latestTime, time) }
        if renderDuration.isFinite, renderDuration >= 0 {
            renderSeconds += renderDuration
            longestRender = max(longestRender, renderDuration)
            latency.record(seconds: renderDuration)
        }
    }

    func snapshot() -> (count: Int, time: Double, meanRenderSeconds: Double, longestRenderSeconds: Double, p50MS: Double, p95MS: Double) {
        lock.lock(); defer { lock.unlock() }
        return (count, latestTime, count > 0 ? renderSeconds / Double(count) : 0, longestRender,
                latency.percentile(0.5), latency.percentile(0.95))
    }
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let planes: [FramePlane]
    let artwork: FrameIntervalIndex<FrameArtwork>
    let duration: Double
    var enablePostProcessing: Bool { true }
    var containsTweening: Bool { true }
    var passthroughTrackID: CMPersistentTrackID { kCMPersistentTrackID_Invalid }
    let transition: FrameTransition?
    let exportTelemetry: ExportRenderTelemetry?
    let previewSDR: Bool
    let mainPlane: FramePlane?
    let plainMain: FramePlane?
    let pipPlanes: [FramePlane]
    let mainCompound: CompoundRenderSpan?
    let otherCompound: CompoundRenderSpan?
    var allPlanes: [FramePlane] { planes + (transition.map { [$0.other] } ?? []) }
    // 정지 경계 이미지는 별도 AVFoundation 소스 트랙을 요구하지 않습니다.
    // 프레임마다 트랙 ID를 브리지하지 않고 명령 생성 시 한 번 준비합니다.
    private let sourceTrackIDs: [NSValue]
    var requiredSourceTrackIDs: [NSValue]? { sourceTrackIDs }
    init(range: CMTimeRange, planes: [FramePlane], artwork: FrameIntervalIndex<FrameArtwork>, duration: Double,
         transition: FrameTransition? = nil, exportTelemetry: ExportRenderTelemetry? = nil,
         compounds: [UUID: CompoundRenderSpan] = [:], previewSDR: Bool = false) {
        timeRange = range
        self.planes = planes
        sourceTrackIDs = planes.map { NSNumber(value: $0.track) }
        self.artwork = artwork
        self.duration = duration
        self.transition = transition
        self.exportTelemetry = exportTelemetry
        self.previewSDR = previewSDR
        let main = planes.first { $0.pip == nil }
        mainPlane = main
        mainCompound = main.flatMap { $0.clip.compoundGroupID }.flatMap { compounds[$0] }
        otherCompound = transition.flatMap { $0.other.clip.compoundGroupID }.flatMap { compounds[$0] }
        plainMain = main.flatMap { $0.canUsePlainMainRendering ? $0 : nil }
        pipPlanes = planes.filter { $0.pip != nil }
    }
}

// 시간 범위 색인: 원래 합성 순서는 유지하면서 무관한 구간을 트리 단위로 건너뜁니다.
// 끝 시각은 다음 구간 소유(half-open)이며 경계 프레임 중복을 만들지 않습니다.
struct FrameIntervalIndex<Value> {
    private struct Entry {
        let start: Double
        let end: Double
        let order: Int
        let value: Value
    }
    private let entries: [Entry]
    private let maximumEnds: [Double]

    init(_ values: [Value], range: (Value) -> (Double, Double)) {
        let sorted = values.enumerated().compactMap { index, value -> Entry? in
            let (start, end) = range(value)
            guard start.isFinite, end.isFinite, end > start else { return nil }
            return Entry(start: start, end: end, order: index, value: value)
        }.sorted { $0.start == $1.start ? $0.order < $1.order : $0.start < $1.start }
        entries = sorted
        var ends = Array(repeating: -Double.infinity, count: max(2, sorted.count * 4))
        func build(_ node: Int, _ lo: Int, _ hi: Int) -> Double {
            if hi-lo == 1 { ends[node] = sorted[lo].end; return ends[node] }
            let mid = lo + (hi-lo)/2
            let left = build(node*2, lo, mid)
            let right = build(node*2+1, mid, hi)
            ends[node] = max(left,right)
            return ends[node]
        }
        if !sorted.isEmpty { _ = build(1,0,sorted.count) }
        maximumEnds = ends
    }

    func overlapping(from: Double, to: Double) -> [Value] {
        guard from.isFinite, to.isFinite, from < to, !entries.isEmpty,
              maximumEnds[1] > from, entries[0].start < to else { return [] }
        if entries.count == 1 { return [entries[0].value] }
        var matches: [Entry] = []
        func search(_ node: Int, _ lo: Int, _ hi: Int) {
            guard maximumEnds[node] > from, entries[lo].start < to else { return }
            if hi-lo == 1 { matches.append(entries[lo]); return }
            let mid = lo + (hi-lo)/2
            search(node*2,lo,mid); search(node*2+1,mid,hi)
        }
        search(1,0,entries.count)
        if matches.count <= 1 { return matches.map(\.value) }
        return matches.sorted { $0.order < $1.order }.map(\.value)
    }

    func at(_ time: Double) -> [Value] {
        guard time.isFinite else { return [] }
        return overlapping(from: time, to: time.nextUp)
    }
}

// 이전 구간이 끝난 물리 트랙에만 새 구간을 넣습니다. 같은 시간에 겹치는 트랙은
// 반드시 별도 슬롯을 사용하며, 뒤에 이미 삽입한 구간을 이동시키지 않습니다.
struct CompositionTrackSlots {
    private(set) var ends: [CMTime] = []
    mutating func reserve(start: CMTime, end: CMTime, compatible: (Int) -> Bool = { _ in true }) -> Int {
        if let index = ends.indices.filter({ ends[$0] <= start && compatible($0) }).max(by: { ends[$0] < ends[$1] }) {
            ends[index] = end
            return index
        }
        ends.append(end)
        return ends.count-1
    }
}

// UI에서 이미 만들어진 래스터를 무손실 파일로 보관합니다. 영상 길이/전환 수/GIF
// 프레임 수와 비례하여 CGImage를 유지하지 않습니다. 합성 명령이 소유하는 동안만 파일 유지.
final class FrameRasterStore: @unchecked Sendable {
    private let directory: URL
    private let lock = NSLock()
    private let memoryBudget: Int
    private var retainedBytes = 0

    private func reserveMemory(_ cost: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard cost >= 0, cost <= memoryBudget - retainedBytes else { return false }
        retainedBytes += cost
        return true
    }
    private static let activeCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    private static let cleanAbandonedStores: Void = {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("FRAME-Raster-v2", isDirectory: true)
        let cutoff = Date().addingTimeInterval(-86400)
        for entry in (try? FileManager.default.contentsOfDirectory(at:base,includingPropertiesForKeys:[.contentModificationDateKey])) ?? [] {
            if let date = try? entry.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate, date < cutoff {
                try? FileManager.default.removeItem(at:entry)
            }
        }
    }()

    init(memoryBudget: Int = 48 * 1024 * 1024) throws {
        self.memoryBudget = max(0,memoryBudget)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("FRAME-Raster-v2", isDirectory: true)
        directory = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    static func clearMemory() { activeCache.removeAllObjects() }

    func write(_ image: CGImage) async throws -> FrameRaster {
        try Task.checkCancellation()
        let cost = image.bytesPerRow * image.height
        if reserveMemory(cost) {
            return FrameRaster(store:self,url:nil,inMemory:image)
        }
        let job = Task.detached(priority: .userInitiated) { [self] in
            try Task.checkCancellation()
            _ = Self.cleanAbandonedStores
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try VideoExporter.checkAvailableSpace(directory,minimum:32 * 1024 * 1024)
            let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
            try autoreleasepool {
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    throw ExportError.rasterStorageFailed
                }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else { throw ExportError.rasterStorageFailed }
            }
            try Task.checkCancellation()
            return FrameRaster(store: self, url: url, inMemory:nil)
        }
        return try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
    }

    fileprivate func image(_ url: URL) throws -> CGImage {
        let key = url.path as NSString
        if let cached = Self.activeCache.object(forKey: key) { return cached }
        // 동일 파일의 동시 디코더 중복 방지; 캐시 자체는 thread-safe입니다.
        lock.lock()
        defer { lock.unlock() }
        if let cached = Self.activeCache.object(forKey: key) { return cached }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            throw ExportError.rasterStorageFailed
        }
        let cost = image.bytesPerRow * image.height
        if cost <= 64 * 1024 * 1024 { Self.activeCache.setObject(image, forKey: key, cost: cost) }
        return image
    }
}

struct FrameRaster: Sendable {
    fileprivate let store: FrameRasterStore
    fileprivate let url: URL?
    fileprivate let inMemory: CGImage?
    var isDiskBacked: Bool { url != nil }
    func image() throws -> CGImage {
        if let inMemory { return inMemory }
        guard let url else { throw ExportError.rasterStorageFailed }
        return try store.image(url)
    }
}

// 누적 프레임 종료 시간과 이진 탐색으로 긴 GIF의 프레임 선택 비용을 일정하게 유지합니다.
struct FrameAnimationTiming {
    private let ends: [Double]
    init(delays: [Double]) {
        var total = 0.0
        ends = delays.map { delay in
            total += delay.isFinite ? max(0.02,delay) : 0.1
            return total
        }
    }
    func index(at time: Double) -> Int? {
        guard let duration = ends.last, duration > 0 else { return nil }
        let elapsed = (time.isFinite ? max(0,time) : 0).truncatingRemainder(dividingBy: duration)
        var low = 0, high = ends.count
        while low < high {
            let middle = low+(high-low)/2
            if elapsed < ends[middle] { high = middle } else { low = middle+1 }
        }
        return min(ends.count-1,low)
    }
}
