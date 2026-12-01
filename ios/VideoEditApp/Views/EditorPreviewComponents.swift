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

@MainActor
enum TimelineThumbnailCache {
    static let images: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 120
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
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
    private static var pending: [URL: Task<AudioWaveform?, Never>] = [:]

    // 분할된 여러 클립이 같은 원본을 표시할 때 디코딩 작업을 공유합니다.
    static func waveform(for url: URL) async -> AudioWaveform? {
        let key = url.path as NSString
        if let cached = values.object(forKey: key) { return cached.value }
        if let task = pending[url] { return await task.value }
        let task = Task.detached(priority: .utility) { try? await AudioWaveform.read(url: url) }
        pending[url] = task
        let result = await task.value
        pending[url] = nil
        if let result {
            values.setObject(WaveformBox(result), forKey: key, cost: result.peaks.count * MemoryLayout<Float>.size)
        }
        return result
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
    @State private var failed = false

    var body: some View {
        Canvas { context, size in
            guard let waveform, !waveform.peaks.isEmpty, waveform.duration > 0, sourceLength > 0, size.width > 1 else { return }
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
        .task(id: url) {
            waveform = nil
            failed = false
            let value = await TimelineWaveformCache.waveform(for: url)
            guard !Task.isCancelled else { return }
            guard let value else { failed = true; return }
            waveform = value
        }
    }
}

struct ClipThumbnailStrip: View {
    let url: URL
    let start: Double
    let end: Double
    @State private var images: [UIImage] = []

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width / CGFloat(max(images.count, 1)), height: geometry.size.height)
                        .clipped()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .task(id: "\(url.path)-\(start)-\(end)") {
            let key = "\(url.path)-\(start)-\(end)" as NSString
            if let cached = TimelineThumbnailCache.images.object(forKey: key) as? [UIImage] {
                images = cached
                return
            }
            images = []
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 120, height: 120)
            var decoded: [UIImage] = []
            for index in 0..<4 {
                if Task.isCancelled { return }
                let seconds = start + (end - start) * (Double(index) + 0.5) / 4
                if let (image, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)), !Task.isCancelled {
                    decoded.append(UIImage(cgImage: image))
                }
            }
            if !Task.isCancelled && !decoded.isEmpty {
                images = decoded
                let cost = decoded.reduce(0) { total, image in total + (image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0) }
                TimelineThumbnailCache.images.setObject(decoded as NSArray, forKey: key, cost: cost)
            }
        }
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

struct ArtworkPreview: View {
    let item: CanvasOverlay
    let size: CGSize
    let fontSize: CGFloat?
    let gifURL: URL?
    let time: Double
    @State private var frames: [(CGImage, Double)] = []
    @State private var loadedGIFURL: URL?
    // 드래그 중 같은 래스터를 재사용하고, 서식 변경 시 이전 이미지가 남지 않도록 합니다.
    private var renderSize: CGSize {
        let width = max(64, (size.width * 2 / 64).rounded(.up) * 64)
        let aspect = size.width > 0 ? size.height / size.width : 1
        return CGSize(width: width, height: max(1, (width * aspect).rounded()))
    }

    var body: some View {
        Color.clear.overlay {
            if let gifURL {
                if loadedGIFURL == gifURL, let index = GIFFrames.frameIndex(frames, at: time) {
                    Image(uiImage: OverlayArtwork.previewImage(for: item, size: renderSize, fontSize: nil,
                                                                importedFrame: frames[index].0, frameIndex: index))
                        .resizable().scaledToFit()
                } else if loadedGIFURL == gifURL {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white)
                }
            } else {
                // 비동기 @State 이미지 대신 현재 값에 대응하는 래스터를 즉시 표시합니다.
                Image(uiImage: OverlayArtwork.previewImage(
                    for: item, size: renderSize,
                    fontSize: fontSize.map { $0 * renderSize.width / max(1, size.width) }
                )).resizable().scaledToFit()
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: gifURL) {
            guard let gifURL else { frames = []; loadedGIFURL = nil; return }
            // 파일 프레임 디코딩은 UI 스레드 밖에서 수행합니다.
            let decoded = await Task.detached(priority: .userInitiated) { GIFFrames.load(gifURL) }.value
            guard !Task.isCancelled else { return }
            frames = decoded
            loadedGIFURL = gifURL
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
