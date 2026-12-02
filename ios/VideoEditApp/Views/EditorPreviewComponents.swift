import SwiftUI
import UIKit
import AVKit
import PhotosUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import Speech
import Translation
import AudioToolbox
import Vision

// 하나의 편집 화면에서 동시 디코더 수를 제한합니다. FIFO 대기 중 취소는 즉시 제거합니다.
actor TimelineDecodeGate {
    static let thumbnails = TimelineDecodeGate(limit:2)
    static let waveforms = TimelineDecodeGate(limit:1)
    static let gifs = TimelineDecodeGate(limit:2)
    private var available: Int
    init(limit: Int) { available = max(1,limit) }
    private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []

    private func acquire() async throws {
        try Task.checkCancellation()
        if available > 0 { available -= 1; return }
        let id = UUID()
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                else { waiters.append((id, continuation)) }
            }
        }, onCancel: {
            Task { await self.remove(id) }
        })
    }

    private func remove(_ id: UUID) {
        if let index = waiters.firstIndex(where: { $0.0 == id }) {
            waiters.remove(at: index).1.resume(throwing: CancellationError())
        }
    }

    private func release() {
        if waiters.isEmpty { available += 1 }
        else { waiters.removeFirst().1.resume(returning: ()) }
    }

    func run<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }
}

// 스크럽 중 소수점 변화마다 새 썸네일 요청을 하지 않습니다. 확대 수준과
// 대략적인 소스 시간 버킷을 유지하고, 편집 시간/키프레임 판정 자체에는 사용하지 않습니다.
struct TimelineThumbnailWindow: Hashable, Sendable {
    let start: Double
    let end: Double
    init(start: Double, end: Double, clipStart: Double, clipEnd: Double) {
        let length = max(0.5,end-start)
        let bucket = pow(2,ceil(log2(length)))
        let boundary = floor(start/bucket)*bucket
        self.start = max(clipStart,boundary)
        self.end = min(clipEnd,boundary+2*bucket)
    }
    var key: String { "\(start)|\(end)" }
}

struct TimelineWaveformWindow: Hashable, Sendable {
    let start: Double
    let end: Double
    static func visible(start: Double, length: Double) -> Self? {
        guard start.isFinite, length.isFinite, start >= 0, length > 0, length <= 120 else { return nil }
        let bucket = max(15,pow(2,ceil(log2(length))))
        let lower = floor(start/bucket)*bucket
        return Self(start: lower, end: lower+2*bucket)
    }
    var range: Range<Double> { start..<end }
    var key: String { "\(start)|\(end)" }
}

@MainActor
enum TimelineThumbnailCache {
    static let images: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 120
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    static func thumbnails(url: URL, window: TimelineThumbnailWindow) async -> [UIImage] {
        guard window.end > window.start else { return [] }
        let key = (url.path + "|" + window.key) as NSString
        if let cached = images.object(forKey: key) as? [UIImage] { return cached }
        do {
            let decoded = try await TimelineDecodeGate.thumbnails.run {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url:url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width:120,height:120)
                generator.requestedTimeToleranceBefore = CMTime(value:1,timescale:2)
                generator.requestedTimeToleranceAfter = CMTime(value:1,timescale:2)
                return try await withTaskCancellationHandler(operation: {
                    var frames: [CGImage] = []
                    for index in 0..<4 {
                        try Task.checkCancellation()
                        let time = window.start + (window.end-window.start)*(Double(index)+0.5)/4
                        if let (image, _) = try? await generator.image(at:CMTime(seconds:time,preferredTimescale:600)) {
                            frames.append(image)
                        }
                    }
                    try Task.checkCancellation()
                    return frames
                }, onCancel: { generator.cancelAllCGImageGeneration() })
            }
            guard !Task.isCancelled else { return [] }
            let result = decoded.map { UIImage(cgImage:$0) }
            if !result.isEmpty {
                let cost = decoded.reduce(0) { $0+$1.bytesPerRow*$1.height }
                images.setObject(result as NSArray,forKey:key,cost:cost)
            }
            return result
        } catch { return [] }
    }
}

final class WaveformBox: NSObject {
    let value: AudioWaveform
    init(_ value: AudioWaveform) { self.value = value }
}

@MainActor
enum TimelineWaveformCache {
    static let values: NSCache<NSString, WaveformBox> = {
        let cache = NSCache<NSString, WaveformBox>()
        cache.countLimit = 80
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private struct Entry {
        let id: UUID
        let task: Task<AudioWaveform?, Never>
        var waiters: Set<UUID>
    }
    private static var pending: [String: Entry] = [:]

    // 같은 원본의 분할 구간은 요청을 공유하고, 모든 표시 뷰가 없어지면 읽기를 취소합니다.
    static func waveform(for url: URL, window: TimelineWaveformWindow?) async -> AudioWaveform? {
        let cacheID = url.path + "|" + (window?.key ?? "all")
        let key = cacheID as NSString
        if let cached = values.object(forKey: key) { return cached.value }
        let ticket = UUID()
        let entry: Entry
        if var current = pending[cacheID] {
            current.waiters.insert(ticket); pending[cacheID] = current; entry = current
        } else {
            let task = Task.detached(priority: .utility) {
                try? await TimelineDecodeGate.waveforms.run { try await AudioWaveform.read(url: url, sourceRange: window?.range) }
            }
            entry = Entry(id:UUID(),task:task,waiters:[ticket])
            pending[cacheID] = entry
        }
        let result = await withTaskCancellationHandler(operation: {
            await entry.task.value
        }, onCancel: { Task { @MainActor in release(cacheID, id: entry.id, ticket: ticket) } })
        if pending[cacheID]?.id == entry.id, let result {
            values.setObject(WaveformBox(result), forKey: key, cost: result.cacheByteCount)
        }
        release(cacheID, id: entry.id, ticket:ticket)
        return Task.isCancelled ? nil : result
    }

    private static func release(_ cacheID: String, id: UUID, ticket: UUID) {
        guard var current = pending[cacheID], current.id == id else { return }
        current.waiters.remove(ticket)
        if current.waiters.isEmpty { current.task.cancel(); pending[cacheID] = nil }
        else { pending[cacheID] = current }
    }
}

struct AudioWaveformView: View {
    let url: URL
    let sourceStart: Double
    let sourceLength: Double
    var progress: Double? = nil
    var showsStatus = false
    var tint: Color? = nil
    var barSpacing: CGFloat = 3
    @State private var waveform: AudioWaveform?
    @State private var loadedURL: URL?
    @State private var failed = false

    var body: some View {
        Canvas { context, size in
            guard loadedURL == url, let waveform, !waveform.peaks.isEmpty, waveform.duration > 0, sourceLength > 0, size.width > 1 else { return }
            let count = max(1, min(640, Int(size.width / max(1, barSpacing))))
            var path = Path()
            var played = Path()
            for index in 0..<count {
                let lower = sourceStart + sourceLength * Double(index) / Double(count)
                let upper = sourceStart + sourceLength * Double(index + 1) / Double(count)
                let peak = waveform.peak(from: lower, to: upper)
                let height = max(1, CGFloat(sqrt(max(0, peak))) * max(1, size.height - 6))
                let x = (CGFloat(index) + 0.5) * size.width / CGFloat(count)
                path.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                path.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                if let progress, Double(x / size.width) <= progress {
                    played.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                    played.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                }
            }
            let color = tint ?? (showsStatus ? AppTheme.secondaryText.opacity(0.55) : .white.opacity(0.28))
            context.stroke(path, with: .color(color), lineWidth: min(1.5, barSpacing * 0.7))
            context.stroke(played, with: .color(AppTheme.audio), lineWidth: 1.5)
        }
        .overlay {
            if showsStatus && waveform == nil {
                Text(failed ? "표시할 음성이 없습니다" : "파형 불러오는 중…").font(.system(size: 11))
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }
        .allowsHitTesting(false)
        .task(id: url.path + "|" + (TimelineWaveformWindow.visible(start: sourceStart,length: sourceLength)?.key ?? "all")) {
            failed = false
            if loadedURL != url { waveform = nil }
            let value = await TimelineWaveformCache.waveform(for: url, window: TimelineWaveformWindow.visible(start: sourceStart,length: sourceLength))
            guard !Task.isCancelled else { return }
            guard let value else { failed = true; return }
            waveform = value
            loadedURL = url
        }
    }
}

struct ClipThumbnailStrip: View {
    let url: URL
    let start: Double
    let end: Double
    let viewportStart: Double
    let viewportWidth: CGFloat
    @State private var images: [UIImage] = []
    @State private var loadedWindow: TimelineThumbnailWindow?
    @State private var loadedURL: URL?

    var body: some View {
        GeometryReader { geometry in
            let width = max(1,Double(geometry.size.width))
            let duration = max(0.000001,end-start)
            let left = min(1,max(0,viewportStart/width))
            let right = min(1,max(left,(viewportStart+Double(viewportWidth))/width))
            let window = TimelineThumbnailWindow(start:start+duration*left,end:start+duration*right,clipStart:start,clipEnd:end)
            ZStack(alignment: .leading) {
                if let loaded = loadedWindow, loadedURL == url, !images.isEmpty {
                    let origin = (loaded.start-start)/duration*width
                    let cell = (loaded.end-loaded.start)/duration*width/Double(images.count)
                    ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width:max(1,CGFloat(cell)),height:geometry.size.height)
                            .clipped()
                            .offset(x:CGFloat(origin+Double(index)*cell))
                    }
                }
            }.frame(width:geometry.size.width,height:geometry.size.height,alignment:.leading)
            .task(id:url.path+"|"+window.key) {
                guard right > left else { return }
                let result = await TimelineThumbnailCache.thumbnails(url:url,window:window)
                guard !Task.isCancelled, !result.isEmpty else { return }
                loadedURL = url; loadedWindow = window; images = result
            }
        }.clipped().clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

// AVPlayerLayer는 시스템 재생 버튼과 편집기 재생 버튼의 충돌을 방지합니다.
final class EditorPlayerSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
struct EditorPlayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> EditorPlayerSurface {
        let view = EditorPlayerSurface()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }
    func updateUIView(_ view: EditorPlayerSurface, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

// Read GIF timing metadata once and decode only the frame currently needed.
final class GIFPreviewSource: @unchecked Sendable {
    let url: URL
    let timing: FrameAnimationTiming
    private let source: CGImageSource
    private let size: Int
    private let lock = NSLock()
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 32
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    init?(url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        self.url = url; self.source = source
        size = GIFFrames.maximumPixelSize(frameCount: count)
        timing = FrameAnimationTiming(delays: (0..<count).map { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source,index,nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
        })
    }

    static func clearMemory() { cache.removeAllObjects() }

    func frame(_ index: Int) -> CGImage? {
        let key = "\(url.path)|\(index)" as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        lock.lock(); defer { lock.unlock() }
        if let cached = Self.cache.object(forKey: key) { return cached }
        guard let image = GIFFrames.thumbnail(source,index:index,maximumPixelSize:size) else { return nil }
        Self.cache.setObject(image,forKey:key,cost:image.bytesPerRow*image.height)
        return image
    }
}

struct ArtworkPreview: View {
    let item: CanvasOverlay
    let size: CGSize
    let fontSize: CGFloat?
    let gifURL: URL?
    let time: Double
    @State private var source: GIFPreviewSource?
    @State private var loadedGIFURL: URL?
    @State private var frame: CGImage?
    @State private var frameIndex: Int?
    private var requestedFrame: Int? { source?.url == gifURL ? source?.timing.index(at:time) : nil }
    private var renderSize: CGSize {
        let width = max(64, (size.width * 2 / 64).rounded(.up) * 64)
        let aspect = size.width > 0 ? size.height / size.width : 1
        return CGSize(width: width, height: max(1, (width * aspect).rounded()))
    }

    var body: some View {
        Color.clear.overlay {
            if let gifURL {
                if loadedGIFURL == gifURL, let frame, let frameIndex {
                    Image(uiImage: OverlayArtwork.previewImage(for:item,size:renderSize,fontSize:nil,
                                                                importedFrame:frame,frameIndex:frameIndex))
                        .resizable().scaledToFit()
                } else if loadedGIFURL == gifURL && source == nil {
                    Image(systemName:"exclamationmark.triangle").foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white)
                }
            } else {
                Image(uiImage: OverlayArtwork.previewImage(
                    for: item, size: renderSize,
                    fontSize: fontSize.map { $0 * renderSize.width / max(1, size.width) }
                )).resizable().scaledToFit()
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: gifURL) {
            source = nil; loadedGIFURL = nil; frame = nil; frameIndex = nil
            guard let gifURL else { return }
            let result = try? await TimelineDecodeGate.gifs.run {
                await Task.detached(priority:.userInitiated) { GIFPreviewSource(url:gifURL) }.value
            }
            guard !Task.isCancelled else { return }
            source = result ?? nil; loadedGIFURL = gifURL
        }
        .task(id: "\(gifURL?.path ?? "")|\(requestedFrame ?? -1)") {
            guard let source, source.url == gifURL, let index = requestedFrame else { return }
            let result = try? await TimelineDecodeGate.gifs.run {
                await Task.detached(priority:.userInitiated) { source.frame(index) }.value
            }
            guard !Task.isCancelled else { return }
            frame = result ?? nil; frameIndex = index
        }
    }
}

struct EditingPreviewSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0 && next.height > 0 { value = next }
    }
}


// 선택 표시는 편집기의 오버레이일 뿐이며 아트워크 및 출력에는 들어가지 않습니다.
enum PreviewSelectionPolicy {
    enum Mode: Equatable { case hidden, corners, resize }

    static func mode(selected: Bool, playing: Bool, fullScreen: Bool, animating: Bool,
                     tab: String?, moving: Bool, canResize: Bool) -> Mode {
        guard selected, !playing, !fullScreen, !animating else { return .hidden }
        if moving { return canResize && (tab == "배치" || tab == nil) ? .resize : .corners }
        // 서식 조절 중에는 결과물 자체만 확인할 수 있도록 가이드를 숨깁니다.
        if let tab, tab != "입력", tab != "배치", tab != "조절" { return .hidden }
        if canResize && (tab == "배치" || tab == nil) { return .resize }
        return .corners
    }
}

// 배경 테두리와 혼동하지 않도록 네 모서리만 표시합니다.
// 작은 대상은 모서리 길이를 제한하고 배경의 명암과 무관하게 대비를 유지합니다.
struct PreviewSelectionCorners: View {
    var color: Color = AppTheme.accent

    var body: some View {
        PreviewSelectionCornerShape()
            .stroke(Color.black.opacity(0.8), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            .overlay {
                PreviewSelectionCornerShape()
                    .stroke(color, style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct PreviewSelectionCornerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let bounds = rect.insetBy(dx: 1.75, dy: 1.75)
        guard bounds.width > 0, bounds.height > 0 else { return Path() }
        let length = min(10, min(bounds.width * 0.22, bounds.height * 0.22))
        let x0 = bounds.minX, x1 = bounds.maxX, y0 = bounds.minY, y1 = bounds.maxY
        var path = Path()
        path.move(to: CGPoint(x: x0, y: y0+length)); path.addLine(to: CGPoint(x: x0, y: y0)); path.addLine(to: CGPoint(x: x0+length, y: y0))
        path.move(to: CGPoint(x: x1-length, y: y0)); path.addLine(to: CGPoint(x: x1, y: y0)); path.addLine(to: CGPoint(x: x1, y: y0+length))
        path.move(to: CGPoint(x: x0, y: y1-length)); path.addLine(to: CGPoint(x: x0, y: y1)); path.addLine(to: CGPoint(x: x0+length, y: y1))
        path.move(to: CGPoint(x: x1-length, y: y1)); path.addLine(to: CGPoint(x: x1, y: y1)); path.addLine(to: CGPoint(x: x1, y: y1-length))
        return path
    }
}
