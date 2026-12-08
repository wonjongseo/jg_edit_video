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
import CryptoKit

private struct TimelineMediaSuspendedKey: EnvironmentKey {
    static let defaultValue = false
}
private struct TimelineMediaPlaybackKey: EnvironmentKey {
    static let defaultValue = false
}
private struct TimelineThumbnailBusyKey: EnvironmentKey {
    static let defaultValue = false
}
private struct TimelineThumbnailResourceLimitedKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var timelineMediaSuspended: Bool {
        get { self[TimelineMediaSuspendedKey.self] }
        set { self[TimelineMediaSuspendedKey.self] = newValue }
    }
    var timelineMediaPlaybackActive: Bool {
        get { self[TimelineMediaPlaybackKey.self] }
        set { self[TimelineMediaPlaybackKey.self] = newValue }
    }
    var timelineThumbnailBusy: Bool {
        get { self[TimelineThumbnailBusyKey.self] }
        set { self[TimelineThumbnailBusyKey.self] = newValue }
    }
    var timelineThumbnailResourceLimited: Bool {
        get { self[TimelineThumbnailResourceLimitedKey.self] }
        set { self[TimelineThumbnailResourceLimitedKey.self] = newValue }
    }
}

// 하나의 편집 화면에서 동시 디코더 수를 제한합니다. FIFO 대기 중 취소는 즉시 제거합니다.
actor TimelineDecodeGate {
    // 미디어 플레이어와 동시에 여러 원본 디코더가 CPU/GPU를 점유하지 않게 합니다.
    static let thumbnails = TimelineDecodeGate(limit:1)
    static let thumbnailMetadata = TimelineDecodeGate(limit:1)
    static let waveforms = TimelineDecodeGate(limit:1)
    static let gifs = TimelineDecodeGate(limit:2)
    private var available: Int
    private var lastCompletion: Double = -.infinity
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

    func run<T: Sendable>(minimumRest: Double = 0, _ operation: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        var began = false
        defer {
            if began { lastCompletion = ProcessInfo.processInfo.systemUptime }
            release()
        }
        try Task.checkCancellation()
        let delay = minimumRest - (ProcessInfo.processInfo.systemUptime - lastCompletion)
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        try Task.checkCancellation()
        began = true
        return try await operation()
    }
}

// 재생/조작 상태는 프레임 생성을 차단하지 않고 작업 사이 휴지 시간에만 사용합니다.
// 같은 셀의 작업 ID는 재생 상태가 바뀌어도 유지됩니다.
struct TimelineThumbnailWorkPolicy: Equatable, Sendable {
    let busy: Bool
    let limited: Bool
    var headerDelay: Int { limited ? 70 : busy ? 40 : 0 }
    var frameDelay: Int { limited ? 100 : busy ? 60 : 16 }
    var minimumRest: Double { limited ? 0.14 : busy ? 0.09 : 0.035 }
    static let retryDelays = [250, 750, 1500]
}

// 원본 메타데이터만으로 부하를 추정합니다. 원본 전체 읽기/변환은 하지 않습니다.
struct TimelineThumbnailPolicy: Equatable, Sendable {
    let spacing: Double
    static let normal = Self(spacing: 100)
    static let unknown = Self(spacing: 125)
    static func source(width: Double, height: Double, fps: Double, duration: Double, bytes: Int64) -> Self {
        let pixels = max(0, width) * max(0, height)
        let longEdge = max(width, height)
        let gigabyte: Int64 = 1024 * 1024 * 1024
        if longEdge >= 7680 || pixels >= 30_000_000 || duration >= 3600 || bytes >= 4 * gigabyte ||
            (pixels >= 8_000_000 && fps >= 50) { return Self(spacing: 150) }
        if longEdge >= 3840 || pixels >= 8_000_000 || duration >= 1800 || bytes >= gigabyte ||
            (pixels >= 2_000_000 && fps >= 50) { return Self(spacing: 125) }
        return pixels.isFinite && pixels > 0 && duration.isFinite && duration > 0 ? .normal : .unknown
    }
    func adjusted(limited: Bool) -> Self { limited ? Self(spacing: max(150, spacing * 1.2)) : self }
    static var deviceLimited: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }
}

// 가로 화면 폭과 원본 부하에 맞춘 밀도. 시간 셀은 원본 시작에 고정되어
// 재생/스크럽 중에는 새로 보이는 셀만 생성하며 확대 시에만 격자가 바뀝니다.
struct TimelineThumbnailGrid {
    struct Cell: Identifiable, Hashable, Sendable {
        let index: Int
        let start: Double
        let end: Double
        var id: String { "\(start)|\(end)" }
        var sample: Double { start + (end - start) / 2 }
        var tolerance: Double { min(1.5, (end - start) / 4) }
        // 확대/밀도 변경 중 같은 원본의 이전 대표 프레임을 재사용하되,
        // 그 프레임의 허용 시간 범위 전체가 현재 셀 안에 있는 경우만 표시합니다.
        func containsRepresentative(of cached: Cell) -> Bool {
            cached.sample - cached.tolerance >= start && cached.sample + cached.tolerance <= end
        }
    }

    static func visible(start: Double, end: Double, width: Double,
                        viewportStart: Double, viewportWidth: Double, densityViewportWidth: Double? = nil,
                        policy: TimelineThumbnailPolicy = .normal, prefetchCells: Int = 1) -> [Cell] {
        let duration = end - start
        guard start.isFinite, end.isFinite, duration.isFinite, duration > 0, width.isFinite, width > 0,
              viewportStart.isFinite, viewportWidth.isFinite, viewportWidth > 0 else { return [] }
        let lower = max(0, viewportStart)
        let upper = min(width, viewportStart + viewportWidth)
        guard upper > lower else { return [] }
        // 동일 확대 배율에서 큰 원본의 셀이 실제로 넓어지도록 부하별 배율을 분리합니다.
        // 매우 넓은 창에서도 생성 요청 수는 제한합니다.
        let desired = max(100, (densityViewportWidth ?? viewportWidth) / 32)
        let step = pow(2, (log2(duration / width * desired)).rounded()) * (policy.spacing / 100)
        guard step.isFinite, step > 0, duration / step < Double(Int.max / 2) else { return [] }
        let margin = min(2, max(0, prefetchCells))
        let first = max(0, Int(floor(lower / width * duration / step)) - margin)
        let last = min(Int(ceil(duration / step)), Int(ceil(upper / width * duration / step)) + margin)
        guard first < last else { return [] }
        return (first..<last).compactMap { index in
            let a = start + Double(index) * step
            let b = min(end, start + Double(index + 1) * step)
            return b > a ? Cell(index: index, start: a, end: b) : nil
        }
    }

    // 인접 셀은 같은 원본 경계에서 같은 물리 픽셀로 반올림합니다.
    static func pixelSpan(cell: Cell, start: Double, duration: Double, width: Double,
                          viewportStart: Double, scale: Double) -> Range<Double> {
        let scale = max(1, scale)
        let a = ((cell.start - start) / duration * width - viewportStart) * scale
        let b = ((cell.end - start) / duration * width - viewportStart) * scale
        let lower = a.rounded() / scale
        return lower..<max(lower, b.rounded() / scale)
    }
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
    // 고정 원본 시간 타일. 스크롤로 다음 타일이 필요해도 기존 타일은 다시 분석하지 않습니다.
    // 전체 보기도 가시 소스 범위에 맞춰 해상도를 낮추고 원본 전체를 불필요하게 읽지 않습니다.
    static func tiles(start: Double, length: Double) -> [Self] {
        guard start.isFinite, length.isFinite, start >= 0, length > 0,
              (start + length).isFinite else { return [] }
        let bucket = max(15, pow(2, ceil(log2(length / 3))))
        guard bucket.isFinite, bucket > 0 else { return [] }
        var lower = floor(start / bucket) * bucket
        var result: [Self] = []
        // 넓은 전체 보기에서도 최대 4개 시간 타일로 먼저 보이는 부분부터 공개합니다.
        for _ in 0..<4 {
            let upper = lower + bucket
            guard upper.isFinite, upper > lower else { return [] }
            result.append(Self(start: lower, end: upper))
            if upper >= start + length { return result }
            lower = upper
        }
        return result
    }
    var range: Range<Double> { start..<end }
    var key: String { "\(start)|\(end)" }
}

// 메타데이터는 밀도 조절 전용입니다. 이 객체가 없어도 URL에서 바로 썸네일을 생성합니다.
final class TimelineThumbnailSource: @unchecked Sendable {
    let url: URL
    let policy: TimelineThumbnailPolicy

    private init(url: URL, policy: TimelineThumbnailPolicy) {
        self.url = url; self.policy = policy
    }

    // 디스크 캐시 식별에 영상 헤더 로딩/AVAsset이 필요하지 않습니다.
    static func diskIdentity(_ url: URL) -> String? {
        let values = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (values?[.size] as? NSNumber)?.int64Value ?? 0
        guard let date = values?[.modificationDate] as? Date, bytes > 0 else { return nil }
        let fileNumber = (values?[.systemFileNumber] as? NSNumber)?.stringValue ?? "-"
        return url.path + "|" + fileNumber + "|" + String(bytes) + "|" + String(date.timeIntervalSince1970)
    }

    static func read(_ url: URL) async -> TimelineThumbnailSource {
        let values = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (values?[.size] as? NSNumber)?.int64Value ?? 0
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let track = try? await asset.loadTracks(withMediaType: .video).first
        var size = CGSize.zero, fps: Float = 0
        if let track, !Task.isCancelled {
            size = (try? await track.load(.naturalSize)) ?? .zero
            fps = (try? await track.load(.nominalFrameRate)) ?? 0
        }
        let policy = TimelineThumbnailPolicy.source(width: Double(size.width), height: Double(size.height),
            fps: Double(fps), duration: duration, bytes: bytes)
        return TimelineThumbnailSource(url: url, policy: policy)
    }
}

// 파생 JPEG만 Caches에 보관합니다. 원본 경로/크기/수정시각/시간 셀의 해시로
// 구분하며 디스크 작업은 이 actor에서 수행합니다. 실패 시 원본 디코딩으로 폴백.
actor TimelineThumbnailDiskCache {
    static let shared = TimelineThumbnailDiskCache()
    private struct Item { var bytes: Int; var used: Date }
    private let directory: URL?
    private let byteLimit: Int
    private let countLimit: Int
    private var items: [URL: Item]?
    private var total = 0

    init(directory: URL? = nil, byteLimit: Int = 64 * 1024 * 1024, countLimit: Int = 3000) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("FrameTimelineThumbnails-v1", isDirectory: true)
        self.byteLimit = max(0, byteLimit); self.countLimit = max(0, countLimit)
    }

    private func prepare() -> Bool {
        if items != nil { return true }
        guard let directory else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
            var index: [URL: Item] = [:]
            for file in files where file.pathExtension == "jpg" {
                if let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true {
                    index[file.standardizedFileURL] = Item(bytes: values.fileSize ?? 0, used: values.contentModificationDate ?? .distantPast)
                }
            }
            items = index; total = index.values.reduce(0) { $0 + $1.bytes }; prune()
            return true
        } catch { return false }
    }

    private func file(_ key: String) -> URL? {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent(digest + ".jpg").standardizedFileURL
    }

    private func remove(_ file: URL) {
        do { try FileManager.default.removeItem(at: file) }
        catch { guard !FileManager.default.fileExists(atPath: file.path) else { return } }
        if let item = items?.removeValue(forKey: file) { total -= item.bytes }
    }

    private func prune(reservingBytes: Int = 0, reservingCount: Int = 0) {
        guard let items, total + reservingBytes > byteLimit || items.count + reservingCount > countLimit else { return }
        for (file, _) in items.sorted(by: { $0.value.used < $1.value.used }) {
            guard total + reservingBytes > byteLimit || (self.items?.count ?? 0) + reservingCount > countLimit else { break }
            remove(file)
        }
    }

    func read(_ key: String) -> CGImage? {
        guard !Task.isCancelled, prepare(), let url = file(key), var item = items?[url] else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 160, kCGImageSourceShouldCacheImmediately: true]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            remove(url); return nil
        }
        let now = Date()
        if now.timeIntervalSince(item.used) > 60 {
            item.used = now; items?[url] = item
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        }
        return Task.isCancelled ? nil : image
    }

    func store(_ image: CGImage, key: String) {
        guard !Task.isCancelled, prepare(), let url = file(key), items?[url] == nil else { return }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(destination), data.length <= byteLimit, !Task.isCancelled else { return }
        prune(reservingBytes: data.length, reservingCount: 1)
        guard total + data.length <= byteLimit, (items?.count ?? 0) < countLimit, !Task.isCancelled else { return }
        do {
            try (data as Data).write(to: url, options: .atomic)
            items?[url] = Item(bytes: data.length, used: Date()); total += data.length
        } catch { /* 캐시 실패는 편집에 영향을 주지 않습니다. */ }
    }
}

@MainActor
enum TimelineThumbnailCache {
    static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 512
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    private struct Entry {
        let id: UUID
        let task: Task<CGImage?, Never>
        var tickets: Set<UUID>
    }
    private static var pending: [String: Entry] = [:]

    private struct SourceEntry {
        let id: UUID
        let task: Task<TimelineThumbnailSource?, Never>
        var tickets: Set<UUID>
    }
    private static let sources: NSCache<NSString, TimelineThumbnailSource> = {
        let cache = NSCache<NSString, TimelineThumbnailSource>()
        cache.countLimit = 8
        return cache
    }()
    private static var pendingSources: [String: SourceEntry] = [:]
    private final class SampleIndex {
        var samples: [(key: String, cell: TimelineThumbnailGrid.Cell)] = []
    }
    private static let sampleIndices: NSCache<NSString, SampleIndex> = {
        let cache = NSCache<NSString, SampleIndex>()
        cache.countLimit = 8
        return cache
    }()

    static func cachedSource(_ url: URL) -> TimelineThumbnailSource? { sources.object(forKey: url.path as NSString) }

    nonisolated static func key(url: URL, cell: TimelineThumbnailGrid.Cell, still: Bool) -> String {
        // 편집 세션의 원본 URL은 불변이며 세션 종료 시 메모리 캐시를 비웁니다.
        url.path + "|" + (still ? "still" : cell.id)
    }

    static func cached(url: URL, cell: TimelineThumbnailGrid.Cell, still: Bool) -> UIImage? {
        images.object(forKey: key(url: url, cell: cell, still: still) as NSString)
    }

    static func cachedRepresentative(url: URL, cell: TimelineThumbnailGrid.Cell) -> UIImage? {
        guard let index = sampleIndices.object(forKey: url.path as NSString) else { return nil }
        var best: UIImage? = nil
        var distance = Double.infinity
        for sample in index.samples.reversed() where cell.containsRepresentative(of: sample.cell) {
            let delta = abs(cell.sample - sample.cell.sample)
            if delta < distance, let image = images.object(forKey: sample.key as NSString) {
                best = image; distance = delta
            }
        }
        return best
    }

    struct DisplaySample: Identifiable {
        var id: String { cell.id }
        let cell: TimelineThumbnailGrid.Cell
        let image: UIImage
    }

    // 이전 배율의 실제 프레임은 원래 그 프레임이 대표하던 구간에만 배경으로 표시합니다.
    // 확대 시 좁은 셀을 다른 시각 이미지로 복제하지 않습니다.
    static func cachedOverlapping(url: URL, start: Double, end: Double,
                                  visibleStart: Double, visibleEnd: Double, excluding: Set<String>) -> [DisplaySample] {
        guard let index = sampleIndices.object(forKey: url.path as NSString) else { return [] }
        return index.samples.compactMap { sample -> DisplaySample? in
            guard !excluding.contains(sample.cell.id),
                  sample.cell.end > visibleStart, sample.cell.start < visibleEnd,
                  sample.cell.sample - sample.cell.tolerance >= start,
                  sample.cell.sample + sample.cell.tolerance <= end,
                  let image = images.object(forKey: sample.key as NSString) else { return nil }
            return DisplaySample(cell: sample.cell, image: image)
        }.sorted {
            let a = $0.cell.end - $0.cell.start, b = $1.cell.end - $1.cell.start
            return a == b ? $0.cell.start < $1.cell.start : a > b
        }
    }

    private static func rememberRepresentative(url: URL, key: String, cell: TimelineThumbnailGrid.Cell) {
        let sourceKey = url.path as NSString
        let index = sampleIndices.object(forKey: sourceKey) ?? SampleIndex()
        index.samples.removeAll { $0.key == key }
        index.samples.append((key, cell))
        if index.samples.count > 64 { index.samples.removeFirst(index.samples.count - 64) }
        sampleIndices.setObject(index, forKey: sourceKey)
    }

    static func source(_ url: URL) async -> TimelineThumbnailSource? {
        if let cached = cachedSource(url) { return cached }
        let key = url.path, ticket = UUID()
        let entry: SourceEntry
        if var current = pendingSources[key] {
            current.tickets.insert(ticket); pendingSources[key] = current; entry = current
        } else {
            let task = Task.detached(priority: .utility) {
                try? await TimelineDecodeGate.thumbnailMetadata.run { await TimelineThumbnailSource.read(url) }
            }
            entry = SourceEntry(id: UUID(), task: task, tickets: [ticket]); pendingSources[key] = entry
        }
        let result = await withTaskCancellationHandler(operation: { await entry.task.value }, onCancel: {
            Task { @MainActor in releaseSource(key, id: entry.id, ticket: ticket) }
        })
        if pendingSources[key]?.id == entry.id, let result { sources.setObject(result, forKey: key as NSString) }
        releaseSource(key, id: entry.id, ticket: ticket)
        return Task.isCancelled ? nil : result
    }

    private static func releaseSource(_ key: String, id: UUID, ticket: UUID) {
        guard var current = pendingSources[key], current.id == id else { return }
        current.tickets.remove(ticket)
        if current.tickets.isEmpty { current.task.cancel(); pendingSources[key] = nil }
        else { pendingSources[key] = current }
    }

    static func clearMemory() {
        for entry in pending.values { entry.task.cancel() }
        for entry in pendingSources.values { entry.task.cancel() }
        pending.removeAll(); pendingSources.removeAll()
        images.removeAllObjects(); sources.removeAllObjects(); sampleIndices.removeAllObjects()
    }

    static func thumbnail(url: URL, cell: TimelineThumbnailGrid.Cell, still: Bool,
                          work: TimelineThumbnailWorkPolicy) async -> UIImage? {
        let cacheID = key(url: url, cell: cell, still: still)
        let key = cacheID as NSString
        if let cached = images.object(forKey: key) { return cached }
        let ticket = UUID()
        let entry: Entry
        if var current = pending[cacheID] {
            current.tickets.insert(ticket); pending[cacheID] = current; entry = current
        } else {
            let task = Task.detached(priority: .utility) { () -> CGImage? in
                let diskID = TimelineThumbnailSource.diskIdentity(url).map { $0 + "|" + (still ? "still" : cell.id) }
                if let diskID, let cached = await TimelineThumbnailDiskCache.shared.read(diskID) { return cached }
                guard !Task.isCancelled else { return nil }
                // v1.1.92의 직접 URL 디코딩을 복원합니다. 헤더 작업이나 공유 generator가
                // 실패하더라도 다음 셀은 독립 생성하며 동시 디코딩은 1개로 제한합니다.
                let decoded = try? await TimelineDecodeGate.thumbnails.run(minimumRest: work.minimumRest) {
                    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: 160, height: 160)
                    let delta = CMTime(seconds: still ? 0 : min(0.25, cell.tolerance), preferredTimescale: 60000)
                    generator.requestedTimeToleranceBefore = delta
                    generator.requestedTimeToleranceAfter = delta
                    return try await withTaskCancellationHandler(operation: {
                        try Task.checkCancellation()
                        let result = try await generator.image(at: CMTime(seconds: still ? 0 : cell.sample, preferredTimescale: 60000))
                        try Task.checkCancellation()
                        return result.image
                    }, onCancel: { generator.cancelAllCGImageGeneration() })
                }
                guard let image = decoded, !Task.isCancelled else { return nil }
                if let diskID { Task { await TimelineThumbnailDiskCache.shared.store(image, key: diskID) } }
                return Task.isCancelled ? nil : image
            }
            entry = Entry(id: UUID(), task: task, tickets: [ticket])
            pending[cacheID] = entry
        }
        let decoded = await withTaskCancellationHandler(operation: { await entry.task.value },
            onCancel: { Task { @MainActor in release(cacheID, id: entry.id, ticket: ticket) } })
        let result = decoded.map { UIImage(cgImage: $0) }
        if pending[cacheID]?.id == entry.id, let result, let decoded {
            images.setObject(result, forKey: key, cost: decoded.bytesPerRow * decoded.height)
            if !still { rememberRepresentative(url: url, key: cacheID, cell: cell) }
        }
        release(cacheID, id: entry.id, ticket: ticket)
        return Task.isCancelled ? nil : result
    }

    private static func release(_ cacheID: String, id: UUID, ticket: UUID) {
        guard var current = pending[cacheID], current.id == id else { return }
        current.tickets.remove(ticket)
        if current.tickets.isEmpty { current.task.cancel(); pending[cacheID] = nil }
        else { pending[cacheID] = current }
    }

}

// 파형은 원본에서 계산한 표시용 데이터입니다. 긴 원본을 앱 재진입마다
// 처음부터 읽지 않도록 완전히 분석된 결과만 기기 캐시에 보존합니다.
actor TimelineWaveformDiskCache {
    static let shared = TimelineWaveformDiskCache()
    private struct Record: Codable {
        let key: String
        let start: Double
        let duration: Double
        let peaks: [Float]
    }
    private let directory: URL?
    private let byteLimit: Int
    private let countLimit: Int
    private let maximumFileBytes = 2 * 1024 * 1024

    init(directory: URL? = nil, byteLimit: Int = 64 * 1024 * 1024, countLimit: Int = 512) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("FrameTimelineWaveforms-v1", isDirectory: true)
        self.byteLimit = max(0, byteLimit)
        self.countLimit = max(0, countLimit)
    }

    private func file(_ key: String) -> URL? {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent(digest + ".plist")
    }

    func read(_ key: String) -> AudioWaveform? {
        guard !Task.isCancelled, let url = file(key),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= maximumFileBytes else { return nil }
        guard let data = try? Data(contentsOf: url), data.count <= maximumFileBytes,
              let record = try? PropertyListDecoder().decode(Record.self, from: data),
              record.key == key, record.start.isFinite, record.duration.isFinite, record.duration > 0,
              (record.start + record.duration).isFinite, !record.peaks.isEmpty, record.peaks.count <= 48_000,
              record.peaks.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        let now = Date()
        if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           now.timeIntervalSince(modified) > 60 {
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        }
        return Task.isCancelled ? nil : AudioWaveform(start: record.start, duration: record.duration, peaks: record.peaks)
    }

    func store(_ value: AudioWaveform, key: String) {
        guard !Task.isCancelled, let directory, let url = file(key),
              countLimit > 0, value.start.isFinite, value.duration.isFinite, value.duration > 0,
              !value.peaks.isEmpty, value.peaks.count <= 48_000,
              value.peaks.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(Record(key: key, start: value.start, duration: value.duration, peaks: value.peaks))
            guard data.count <= min(byteLimit, maximumFileBytes) else { return }
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            let entries = files.compactMap { candidate -> (URL, Int, Date)? in
                guard candidate.pathExtension == "plist", candidate != url,
                      let info = try? candidate.resourceValues(forKeys: keys), info.isRegularFile == true else { return nil }
                return (candidate, info.fileSize ?? 0, info.contentModificationDate ?? .distantPast)
            }.sorted { $0.2 < $1.2 }
            var bytes = entries.reduce(data.count) { $0 + $1.1 }
            var count = entries.count + 1
            for (candidate, size, _) in entries where count > countLimit || bytes > byteLimit {
                if (try? FileManager.default.removeItem(at: candidate)) != nil { bytes -= size; count -= 1 }
            }
            guard count <= countLimit, bytes <= byteLimit, !Task.isCancelled else { return }
            try data.write(to: url, options: .atomic)
        } catch { /* 파생 캐시의 실패는 실제 편집과 원본에 영향을 주지 않습니다. */ }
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
        var waiters: [UUID: (AudioWaveform) -> Void]
        var latest: AudioWaveform?
    }
    private static var pending: [String: Entry] = [:]
    private final class RecentKeys: NSObject {
        var keys: [String] = []
    }
    private static let recent: NSCache<NSString, RecentKeys> = {
        let cache = NSCache<NSString, RecentKeys>(); cache.countLimit = 80; return cache
    }()
    // 표시 기능만 중단합니다. 분석 기능과 디스크 타일 캐시는 유지합니다.
    static func cancelDisplayWork() {
        let active = pending.values.map(\.task)
        pending.removeAll()
        active.forEach { $0.cancel() }
        values.removeAllObjects()
        recent.removeAllObjects()
    }

    static func sourceKey(_ url: URL) -> String { TimelineThumbnailSource.diskIdentity(url) ?? url.path }

    private static func cacheKey(source: String, window: TimelineWaveformWindow?) -> String {
        source + "|display-v2|" + (window?.key ?? "all")
    }
    static func cached(for url: URL, window: TimelineWaveformWindow?) -> AudioWaveform? {
        values.object(forKey: cacheKey(source: sourceKey(url), window: window) as NSString)?.value
    }
    static func cachedCoverage(source: String, start: Double, end: Double) -> [AudioWaveform] {
        (recent.object(forKey: source as NSString)?.keys ?? []).compactMap {
            guard let wave = values.object(forKey: $0 as NSString)?.value,
                  wave.start < end, wave.start + wave.duration > start else { return nil }
            return wave
        }
    }

    // 같은 원본의 분할 구간은 요청을 공유하고, 모든 표시 뷰가 없어지면 읽기를 취소합니다.
    static func waveform(for url: URL, window: TimelineWaveformWindow?,
                         onPartial: @escaping (AudioWaveform) -> Void = { _ in }) async -> AudioWaveform? {
        guard !Task.isCancelled else { return nil }
        let identity = TimelineThumbnailSource.diskIdentity(url)
        let source = identity ?? url.path
        let cacheID = cacheKey(source: source, window: window)
        let key = cacheID as NSString
        if let cached = values.object(forKey: key) { return cached.value }
        let ticket = UUID()
        let entry: Entry
        if var current = pending[cacheID] {
            current.waiters[ticket] = onPartial
            pending[cacheID] = current; entry = current
            if let latest = current.latest { onPartial(latest) }
        } else {
            let id = UUID()
            let task = Task.detached(priority: .utility) { () -> AudioWaveform? in
                guard !Task.isCancelled else { return nil }
                if identity != nil, let cached = await TimelineWaveformDiskCache.shared.read(cacheID) {
                    return Task.isCancelled ? nil : cached
                }
                guard !Task.isCancelled else { return nil }
                let value = try? await TimelineDecodeGate.waveforms.run {
                    try await AudioWaveform.read(url: url, sourceRange: window?.range, timelineDisplay: true, onPartial: { value in
                        await Self.publishPartial(value, cacheID: cacheID, id: id)
                    })
                }
                // 캐시 기록은 표시를 지연시키지 않고 변경된 원본의 결과를 저장하지 않습니다.
                if let value, let identity, !Task.isCancelled, TimelineThumbnailSource.diskIdentity(url) == identity {
                    Task.detached(priority: .utility) { await TimelineWaveformDiskCache.shared.store(value, key: cacheID) }
                }
                return value
            }
            entry = Entry(id: id, task: task, waiters: [ticket: onPartial], latest: nil)
            pending[cacheID] = entry
        }
        let result = await withTaskCancellationHandler(operation: {
            await entry.task.value
        }, onCancel: { Task { @MainActor in release(cacheID, id: entry.id, ticket: ticket) } })
        if !Task.isCancelled, pending[cacheID]?.id == entry.id, let result, TimelineThumbnailSource.diskIdentity(url) == identity {
            values.setObject(WaveformBox(result), forKey: key, cost: result.cacheByteCount)
            let index = recent.object(forKey: source as NSString) ?? RecentKeys()
            index.keys.removeAll { $0 == cacheID }
            index.keys.append(cacheID)
            if index.keys.count > 12 { index.keys.removeFirst(index.keys.count - 12) }
            recent.setObject(index, forKey: source as NSString)
        }
        let stillActive = pending[cacheID]?.id == entry.id
        release(cacheID, id: entry.id, ticket:ticket)
        return Task.isCancelled || !stillActive ? nil : result
    }

    private static func publishPartial(_ waveform: AudioWaveform, cacheID: String, id: UUID) {
        guard var current = pending[cacheID], current.id == id else { return }
        current.latest = waveform
        pending[cacheID] = current
        for callback in current.waiters.values { callback(waveform) }
    }

    private static func release(_ cacheID: String, id: UUID, ticket: UUID) {
        guard var current = pending[cacheID], current.id == id else { return }
        current.waiters.removeValue(forKey: ticket)
        if current.waiters.isEmpty { current.task.cancel(); pending[cacheID] = nil }
        else { pending[cacheID] = current }
    }
}

// 짧은 정밀 타일과 이전 넓은 범위/부분 분석을 함께 유지합니다. 0은 실제 무음,
// nil은 아직 읽지 않은 영역입니다. 새 분석이 기존 정상 범위를 지우지 않습니다.
struct TimelineWaveformCoverage: Sendable {
    private(set) var waves: [AudioWaveform] = []
    static let limit = 6
    static let byteLimit = 768 * 1024
    private static func resolution(_ wave: AudioWaveform) -> Double { wave.duration / Double(wave.peaks.count) }

    mutating func insert(_ wave: AudioWaveform, visible: Range<Double>) {
        guard !wave.peaks.isEmpty, wave.start.isFinite, wave.duration.isFinite, wave.duration > 0 else { return }
        let resolution = Self.resolution(wave)
        // 같은 창의 완료 prefix가 더 짧게 재시작해도 이전 데이터가 우선합니다.
        if waves.contains(where: { abs($0.start-wave.start) < 0.000001 &&
            abs(Self.resolution($0)-resolution) < 0.000001 * max(1, resolution) &&
            $0.duration >= wave.duration }) { return }
        waves.removeAll { abs($0.start-wave.start) < 0.000001 &&
            abs(Self.resolution($0)-resolution) < 0.000001 * max(1, resolution) && $0.duration <= wave.duration }
        waves.append(wave)
        if waves.count > Self.limit || waves.reduce(0, { $0+$1.cacheByteCount }) > Self.byteLimit {
            let center = visible.lowerBound + (visible.upperBound-visible.lowerBound)/2
            waves.sort { a, b in
                func distance(_ w: AudioWaveform) -> Double {
                    max(0, max(w.start-visible.upperBound, visible.lowerBound-(w.start+w.duration)))
                }
                let da = distance(a), db = distance(b)
                if da != db { return da < db }
                let ra = Self.resolution(a), rb = Self.resolution(b)
                if ra != rb { return ra < rb }
                return abs(a.start+a.duration/2-center) < abs(b.start+b.duration/2-center)
            }
            var retained: [AudioWaveform] = []
            var bytes = 0
            for item in waves where retained.count < Self.limit && bytes + item.cacheByteCount <= Self.byteLimit {
                retained.append(item)
                bytes += item.cacheByteCount
            }
            waves = retained
        }
        waves.sort { Self.resolution($0) < Self.resolution($1) }
    }

    func peak(from lower: Double, to upper: Double) -> Float? {
        guard upper > lower else { return nil }
        guard let finest = waves.first(where: { $0.start < upper && $0.start+$0.duration > lower }) else { return nil }
        if finest.start <= lower && finest.start + finest.duration >= upper {
            return finest.peak(from: lower, to: upper)
        }
        let overlapping = waves.filter { $0.start < upper && $0.start+$0.duration > lower }
        // 경계가 겹칠 때 가장 정밀한 관측이 있는 구간은 저해상도 값으로 덮지 않습니다.
        let cuts = ([lower, upper] + overlapping.flatMap {
            [max(lower, $0.start), min(upper, $0.start+$0.duration)]
        }).sorted()
        var peak: Float?
        for (a, b) in zip(cuts, cuts.dropFirst()) where b > a {
            let mid = a+(b-a)/2
            if let wave = overlapping.first(where: { $0.start <= mid && $0.start+$0.duration > mid }) {
                peak = max(peak ?? 0, wave.peak(from: a, to: b))
            }
        }
        return peak
    }
}

struct TimelineWaveformBars {
    let step: Double
    let first: Double
    let count: Int
    let spacing: CGFloat
    init(start: Double, length: Double, width: CGFloat, spacing requested: CGFloat) {
        let spacing = max(1, max(requested, width / 2048))
        let step = length / Double(width) * Double(spacing)
        self.spacing = spacing
        guard step.isFinite, step > 0, start.isFinite, length.isFinite, width > 1 else {
            self.step = 1; first = 0; count = 0; return
        }
        self.step = step
        let anchor = floor(start / step) * step
        guard anchor.isFinite else { first = 0; count = 0; return }
        first = anchor
        let required = ceil((start+length-first)/step)
        count = Int(min(2050, max(0, required.isFinite ? required : 0)))
    }

    func bounds(_ index: Int, start: Double, length: Double) -> Range<Double>? {
        let lower = max(start, first + Double(index)*step)
        let upper = min(start+length, first + Double(index+1)*step)
        return upper > lower ? lower..<upper : nil
    }
}

struct AudioWaveformView: View {
    @AppStorage(TimelineWaveformDisplay.preferenceKey) private var waveformDisplayEnabled = TimelineWaveformDisplay.defaultEnabled
    let url: URL
    let sourceStart: Double
    let sourceLength: Double
    var progress: Double? = nil
    var showsStatus = false
    var tint: Color? = nil
    var barSpacing: CGFloat = 3
    var gain: ((Double) -> Double)? = nil
    var showsOriginalWithGain = true

    var body: some View {
        if waveformDisplayEnabled {
            AudioWaveformRenderer(url: url, sourceStart: sourceStart, sourceLength: sourceLength,
                progress: progress, showsStatus: showsStatus, tint: tint, barSpacing: barSpacing,
                gain: gain, showsOriginalWithGain: showsOriginalWithGain)
        } else {
            // 탐색 커서/제스처는 호출자가 유지하며 가림막을 렌더링하지 않습니다.
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct AudioWaveformRenderer: View {
    @Environment(\.locale) private var frameDisplayLocale
    @Environment(\.timelineMediaSuspended) private var mediaSuspended
    @Environment(\.timelineMediaPlaybackActive) private var playbackActive
    let url: URL
    let sourceStart: Double
    let sourceLength: Double
    var progress: Double? = nil
    var showsStatus = false
    var tint: Color? = nil
    var barSpacing: CGFloat = 3
    var gain: ((Double) -> Double)? = nil
    var showsOriginalWithGain = true
    @State private var coverage = TimelineWaveformCoverage()
    @State private var loadedSource: String?
    @State private var loadedURL: URL?
    @State private var failed = false
    @State private var requestID = UUID()

    var body: some View {
        let _ = frameDisplayLocale
        Canvas(rendersAsynchronously: gain == nil) { context, size in
            guard loadedURL == url, !mediaSuspended, sourceLength > 0, size.width > 1 else { return }
            let bars = TimelineWaveformBars(start: sourceStart, length: sourceLength, width: size.width, spacing: barSpacing)
            var path = Path()
            var played = Path()
            var processed = Path()
            var pendingPath = Path()
            for index in 0..<bars.count {
                guard let interval = bars.bounds(index, start: sourceStart, length: sourceLength) else { continue }
                let x = CGFloat(((interval.lowerBound+interval.upperBound)/2-sourceStart)/sourceLength) * size.width
                guard let peak = coverage.peak(from: interval.lowerBound, to: interval.upperBound) else {
                    // 미분석 영역은 중립색의 얇은 점선으로만 구분합니다. 가짜 파형/무음을 그리지 않습니다.
                    pendingPath.move(to: CGPoint(x: x, y: size.height/2-1.5))
                    pendingPath.addLine(to: CGPoint(x: x, y: size.height/2-0.5))
                    continue
                }
                let height = max(1, CGFloat(sqrt(max(0, peak))) * max(1, size.height - 6))
                path.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                path.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                if let gain {
                    let level = max(0, min(1, gain(Double(x / size.width))))
                    let h = level == 0 ? 0.5 : max(0.5, height * CGFloat(level))
                    processed.move(to: CGPoint(x: x, y: (size.height - h) / 2))
                    processed.addLine(to: CGPoint(x: x, y: (size.height + h) / 2))
                } else if let progress, Double(x / size.width) <= progress {
                    played.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                    played.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                }
            }
            let color = tint ?? (showsStatus ? AppTheme.secondaryText.opacity(0.55) : .white.opacity(0.28))
            let strokeWidth = min(2, bars.spacing * 0.82)
            if gain == nil || showsOriginalWithGain {
                context.stroke(path, with: .color(color), lineWidth: strokeWidth)
            }
            context.stroke(played, with: .color(AppTheme.audio), lineWidth: strokeWidth)
            context.stroke(processed, with: .color(showsOriginalWithGain ? AppTheme.audio : color), lineWidth: strokeWidth)
            context.stroke(pendingPath, with: .color(AppTheme.secondaryText.opacity(0.18)), lineWidth: 0.5)
        }
        .overlay {
            if showsStatus && (coverage.waves.isEmpty || failed) && !mediaSuspended {
                Text(verbatim: failed ? AppString.couldNotLoadWaveform.localized : AppString.loadingWaveform.localized).font(.system(size: 11))
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }
        .allowsHitTesting(false)
        .task(id: url.path + "|" + TimelineWaveformWindow.tiles(start: sourceStart, length: sourceLength)
            .map(\.key).joined(separator: ";") + "|" + String(mediaSuspended)) {
            guard !Task.isCancelled else { return }
            let token = UUID()
            requestID = token
            failed = false
            let source = TimelineWaveformCache.sourceKey(url)
            if loadedSource != source || mediaSuspended { coverage = TimelineWaveformCoverage() }
            loadedSource = source
            loadedURL = url
            guard !mediaSuspended else { return }
            let windows = TimelineWaveformWindow.tiles(start: sourceStart, length: sourceLength)
            guard !windows.isEmpty else { return }
            let visible = sourceStart..<(sourceStart+sourceLength)
            for prior in TimelineWaveformCache.cachedCoverage(source: source, start: visible.lowerBound, end: visible.upperBound) {
                coverage.insert(prior, visible: visible)
            }
            // 캐시가 있는 타일을 먼저 모두 표시하고 누락 타일만 읽습니다.
            let missing = windows.filter { window in
                if let cached = TimelineWaveformCache.cached(for: url, window: window) {
                    coverage.insert(cached, visible: visible)
                    return false
                }
                return true
            }
            guard !missing.isEmpty else { return }
            if playbackActive { try? await Task.sleep(for: .milliseconds(120)) }
            for window in missing.sorted(by: {
                min($0.end, visible.upperBound)-max($0.start, visible.lowerBound) >
                min($1.end, visible.upperBound)-max($1.start, visible.lowerBound)
            }) {
                guard !Task.isCancelled, requestID == token else { return }
                var success = false
                for attempt in 0..<3 {
                    let value = await TimelineWaveformCache.waveform(for: url, window: window, onPartial: { partial in
                        guard requestID == token else { return }
                        coverage.insert(partial, visible: visible)
                    })
                    guard !Task.isCancelled, requestID == token else { return }
                    if let value {
                        coverage.insert(value, visible: visible)
                        success = true
                        break
                    }
                    if attempt < 2 { try? await Task.sleep(for: .milliseconds(250 * (attempt + 1))) }
                    guard !Task.isCancelled, requestID == token else { return }
                }
                // 한 타일의 오류가 나머지 가시 타일의 정상 분석을 막지 않습니다.
                if !success { failed = true }
            }
        }
    }
}

struct ClipThumbnailStrip: View {
    @Environment(\.timelineMediaSuspended) private var mediaSuspended
    @Environment(\.timelineThumbnailBusy) private var busy
    @Environment(\.timelineThumbnailResourceLimited) private var limited
    @Environment(\.displayScale) private var displayScale
    let url: URL
    let start: Double
    let end: Double
    let viewportStart: Double
    let fullClipWidth: CGFloat
    let densityViewportWidth: CGFloat
    var still = false
    var rotation: Double = 0
    var mirrored: Bool = false
    @State private var source: TimelineThumbnailSource?

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, Double(fullClipWidth))
            let duration = max(0.000001, end - start)
            ZStack(alignment: .leading) {
                if !mediaSuspended {
                    let sourcePolicy = source?.url == url ? source?.policy : TimelineThumbnailCache.cachedSource(url)?.policy
                    let policy = (still ? TimelineThumbnailPolicy.normal : (sourcePolicy ?? .unknown)).adjusted(limited: limited)
                    let cells = TimelineThumbnailGrid.visible(start: start, end: end, width: width,
                        viewportStart: viewportStart, viewportWidth: Double(geometry.size.width),
                        densityViewportWidth: Double(densityViewportWidth), policy: policy, prefetchCells: limited ? 1 : 2)
                    let visibleStart = start + max(0, viewportStart)/width*duration
                    let visibleEnd = start + min(width, viewportStart+Double(geometry.size.width))/width*duration
                    AppTheme.elevated
                    if !still {
                        let previous = TimelineThumbnailCache.cachedOverlapping(url: url, start: start, end: end,
                            visibleStart: visibleStart, visibleEnd: visibleEnd, excluding: Set(cells.map(\.id)))
                        ForEach(previous) { sample in
                            let span = TimelineThumbnailGrid.pixelSpan(cell: sample.cell, start: start, duration: duration,
                                width: width, viewportStart: viewportStart, scale: Double(displayScale))
                            if span.upperBound > span.lowerBound {
                                TimelineThumbnailImage(image: sample.image, rotation: rotation, mirrored: mirrored,
                                    size: CGSize(width: CGFloat(span.upperBound-span.lowerBound), height: geometry.size.height))
                                    .offset(x: CGFloat(span.lowerBound))
                            }
                        }
                    }
                    ForEach(cells) { cell in
                        let span = TimelineThumbnailGrid.pixelSpan(cell: cell, start: start, duration: duration,
                            width: width, viewportStart: viewportStart, scale: Double(displayScale))
                        if span.upperBound > span.lowerBound {
                            TimelineThumbnailCell(url: url, cell: cell, still: still, rotation: rotation, mirrored: mirrored,
                                size: CGSize(width: CGFloat(span.upperBound-span.lowerBound), height: geometry.size.height),
                                prefetch: cell.end <= visibleStart || cell.start >= visibleEnd)
                                .offset(x: CGFloat(span.lowerBound))
                        }
                    }
                }
            }.frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
        }.clipped().clipShape(RoundedRectangle(cornerRadius: 7))
        .task(id: url.path + "|" + String(mediaSuspended)) {
            guard !mediaSuspended, !still else { source = nil; return }
            if source?.url == url { return }
            source = TimelineThumbnailCache.cachedSource(url)
            guard source == nil else { return }
            let requestedURL = url
            let work = TimelineThumbnailWorkPolicy(busy: busy, limited: limited)
            // 가시 영역이 유지되면 재생 중에도 헤더를 읽습니다. 화면 밖 요청만 취소합니다.
            if work.headerDelay > 0 {
                do { try await Task.sleep(for: .milliseconds(work.headerDelay)) } catch { return }
            }
            for attempt in 0...TimelineThumbnailWorkPolicy.retryDelays.count {
                guard !Task.isCancelled else { return }
                let resolved = await TimelineThumbnailCache.source(requestedURL)
                guard !Task.isCancelled, requestedURL == url else { return }
                if let resolved { source = resolved; return }
                if attempt < TimelineThumbnailWorkPolicy.retryDelays.count {
                    do { try await Task.sleep(for: .milliseconds(TimelineThumbnailWorkPolicy.retryDelays[attempt])) } catch { return }
                }
            }
        }
    }
}

private struct TimelineThumbnailImage: View {
    let image: UIImage
    let rotation: Double
    let mirrored: Bool
    let size: CGSize

    var body: some View {
        // 원본 방향은 디코딩에서 적용되고 편집 중 회전/반전만 추가합니다.
        let angle = ClipCropGeometry.angle(rotation)
        let radians = angle * .pi / 180
        let w = abs(cos(radians)) * size.width + abs(sin(radians)) * size.height
        let h = abs(sin(radians)) * size.width + abs(cos(radians)) * size.height
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: w, height: h).clipped()
            .rotationEffect(.degrees(angle))
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            .frame(width: size.width, height: size.height).clipped()
    }
}

private struct TimelineThumbnailCell: View {
    @Environment(\.timelineMediaSuspended) private var mediaSuspended
    @Environment(\.timelineThumbnailBusy) private var busy
    @Environment(\.timelineThumbnailResourceLimited) private var limited
    let url: URL
    let cell: TimelineThumbnailGrid.Cell
    let still: Bool
    let rotation: Double
    let mirrored: Bool
    let size: CGSize
    let prefetch: Bool
    @State private var image: UIImage?
    @State private var loadedKey: String?
    @State private var representative: UIImage?
    @State private var representativeKey: String?
    private var key: String { TimelineThumbnailCache.key(url: url, cell: cell, still: still) }

    var body: some View {
        ZStack {
            // 투명한 미준비 셀은 이전 배율의 유효한 실제 프레임을 덮지 않습니다.
            if let image = (loadedKey == key ? image : (representativeKey == key ? representative : nil))
                ?? TimelineThumbnailCache.cached(url: url, cell: cell, still: still) {
                TimelineThumbnailImage(image: image, rotation: rotation, mirrored: mirrored, size: size)
            }
        }.frame(width: size.width, height: size.height).clipped()
        .task(id: key + "|" + String(mediaSuspended)) {
            guard !mediaSuspended else { image = nil; loadedKey = nil; representative = nil; representativeKey = nil; return }
            let request = key
            if loadedKey == request, image != nil { return }
            if let cached = TimelineThumbnailCache.cached(url: url, cell: cell, still: still) {
                image = cached; loadedKey = request; representative = nil; representativeKey = nil; return
            }
            // 같은 원본/시간 범위에서 이미 준비된 대표 프레임을 먼저 유지하고 실제 셀은 계속 준비합니다.
            representative = still ? nil : TimelineThumbnailCache.cachedRepresentative(url: url, cell: cell)
            representativeKey = representative == nil ? nil : request
            let work = TimelineThumbnailWorkPolicy(busy: busy, limited: limited)
            // 가시 셀이 먼저 단일 디코더를 획득하고 양쪽 두 셀만 미리 준비합니다.
            do { try await Task.sleep(for: .milliseconds(work.frameDelay + (prefetch ? 160 : 0))) } catch { return }
            for attempt in 0...TimelineThumbnailWorkPolicy.retryDelays.count {
                guard !Task.isCancelled else { return }
                let result = await TimelineThumbnailCache.thumbnail(url: url, cell: cell, still: still, work: work)
                guard !Task.isCancelled, request == key else { return }
                if let result { image = result; loadedKey = request; representative = nil; representativeKey = nil; return }
                if attempt < TimelineThumbnailWorkPolicy.retryDelays.count {
                    do { try await Task.sleep(for: .milliseconds(TimelineThumbnailWorkPolicy.retryDelays[attempt])) } catch { return }
                }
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
    @Environment(\.timelineMediaSuspended) private var mediaSuspended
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
            if let drawing = item.drawing {
                if let cg = DrawingArtworkRenderer.image(drawing,size:renderSize,progress:item.drawingProgress(at:time+(item.visibleFrom ?? 0))) {
                    Image(decorative:cg,scale:1).resizable().scaledToFit()
                } else { Image(systemName:"exclamationmark.triangle").foregroundStyle(.white) }
            } else if let gifURL {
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
        .task(id: (gifURL?.path ?? "") + "|" + String(mediaSuspended)) {
            source = nil; loadedGIFURL = nil; frame = nil; frameIndex = nil
            guard !mediaSuspended, let gifURL else { return }
            let result = try? await TimelineDecodeGate.gifs.run {
                await Task.detached(priority:.userInitiated) { GIFPreviewSource(url:gifURL) }.value
            }
            guard !Task.isCancelled else { return }
            source = result ?? nil; loadedGIFURL = gifURL
        }
        .task(id: "\(gifURL?.path ?? "")|\(requestedFrame ?? -1)") {
            guard !mediaSuspended, let source, source.url == gifURL, let index = requestedFrame else { return }
            let result = try? await TimelineDecodeGate.gifs.run {
                await Task.detached(priority:.userInitiated) { source.frame(index) }.value
            }
            guard !Task.isCancelled else { return }
            // 순간적인 디코드 실패는 이전 정상 GIF 프레임을 유지합니다.
            if let decoded = result ?? nil { frame = decoded; frameIndex = index }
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


// 텍스트/스티커의 저장 좌표는 변경하지 않고 실제 영상 경계에서만 픽셀과 터치 영역을 제한합니다.
struct EditorCanvasViewport: ViewModifier {
    let size: CGSize

    func body(content: Content) -> some View {
        content.frame(width: size.width, height: size.height)
            .clipped()
    }
}

// 선택 표시는 편집기의 오버레이일 뿐이며 아트워크 및 출력에는 들어가지 않습니다.
enum PreviewSelectionPolicy {
    enum Mode: Equatable { case hidden, corners, resize }

    static func mode(selected: Bool, playing: Bool, fullScreen: Bool, animating: Bool,
                     tab: EditorPanelTab?, moving: Bool, canResize: Bool) -> Mode {
        guard selected, !playing, !fullScreen, !animating else { return .hidden }
        if moving { return canResize && (tab == .textBox || tab == .stickerAdjust || tab == nil) ? .resize : .corners }
        // 서식 조절 중에는 결과물 자체만 확인할 수 있도록 가이드를 숨깁니다.
        if let tab, tab != .input, tab != .textBox, tab != .stickerAdjust { return .hidden }
        if canResize && (tab == .textBox || tab == .stickerAdjust || tab == nil) { return .resize }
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
        let inset = PreviewObjectGeometry.selectionInset(size:rect.size)
        let bounds = rect.insetBy(dx: inset, dy: inset)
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


// 미리보기의 회전·앵커·비균등 배율과 동일한 좌표계에서 손잡이 위치 및 드래그 방향을 계산합니다.
enum PreviewResizeEdge: String, CaseIterable {
    case leading, trailing, top, bottom
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    static let sides: [Self] = [.leading, .trailing, .top, .bottom]
    static let corners: [Self] = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]

    var cornerSigns: CGPoint? {
        switch self {
        case .topLeading: return CGPoint(x: -1, y: -1)
        case .topTrailing: return CGPoint(x: 1, y: -1)
        case .bottomLeading: return CGPoint(x: -1, y: 1)
        case .bottomTrailing: return CGPoint(x: 1, y: 1)
        default: return nil
        }
    }
    var isCorner: Bool { cornerSigns != nil }
    var horizontal: Bool { self == .leading || self == .trailing }
    var sign: CGFloat { self == .leading || self == .top ? -1 : 1 }
    var title: String {
        switch self {
        case .leading: return AppString.left.rawValue
        case .trailing: return AppString.right.rawValue
        case .top: return AppString.top_1b27b0.rawValue
        case .bottom: return AppString.bottom_f0ae03.rawValue
        case .topLeading: return AppString.topLeftCorner.rawValue
        case .topTrailing: return AppString.topRightCorner.rawValue
        case .bottomLeading: return AppString.bottomLeftCorner.rawValue
        case .bottomTrailing: return AppString.bottomRightCorner.rawValue
        }
    }
}

struct PreviewObjectGeometry {
    let center: CGPoint
    let size: CGSize
    let anchor: CGPoint
    let scaleX: CGFloat
    let scaleY: CGFloat
    let degrees: Double

    static func selectionInset(size: CGSize) -> CGFloat {
        // 아주 작은 대상도 L자 가이드와 그 사이의 이동 영역을 잃지 않도록 합니다.
        max(0,min(1.75,min(size.width,size.height)*0.125))
    }

    private func rotate(_ point: CGPoint) -> CGPoint {
        let angle = CGFloat(degrees * .pi / 180)
        return CGPoint(x: point.x * cos(angle) - point.y * sin(angle),
                       y: point.x * sin(angle) + point.y * cos(angle))
    }

    func normal(_ edge: PreviewResizeEdge) -> CGPoint {
        rotate(CGPoint(x: edge.horizontal ? edge.sign : 0, y: edge.horizontal ? 0 : edge.sign))
    }

    func point(_ edge: PreviewResizeEdge) -> CGPoint {
        let x: CGFloat = edge.cornerSigns.map { ($0.x + 1) / 2 } ?? (edge.horizontal ? (edge.sign < 0 ? 0 : 1) : 0.5)
        let y: CGFloat = edge.cornerSigns.map { ($0.y + 1) / 2 } ?? (edge.horizontal ? 0.5 : (edge.sign < 0 ? 0 : 1))
        let pivot = CGPoint(x: center.x + (anchor.x - 0.5) * size.width,
                            y: center.y + (anchor.y - 0.5) * size.height)
        let vector = rotate(CGPoint(x: (x-anchor.x)*size.width*scaleX,
                                    y: (y-anchor.y)*size.height*scaleY))
        return CGPoint(x:pivot.x+vector.x,y:pivot.y+vector.y)
    }

    func guidePoint(_ edge: PreviewResizeEdge) -> CGPoint {
        let outer = point(edge)
        guard let signs = edge.cornerSigns else { return outer }
        let inset = Self.selectionInset(size:size)
        let offset = rotate(CGPoint(x:-signs.x*inset*scaleX,y:-signs.y*inset*scaleY))
        return CGPoint(x:outer.x+offset.x,y:outer.y+offset.y)
    }

    // 드래그는 화면 좌표이므로 회전된 손잡이의 법선에 투영합니다.
    func factor(_ edge: PreviewResizeEdge, translation: CGSize) -> Double {
        if let signs = edge.cornerSigns {
            // 두 축을 함께 확대하는 대각선 조작. 회전된 실제 모서리의 방향을 사용하되
            // 매우 작은 대상이나 앵커와 겹치는 모서리에서는 중앙 기준 대각선을 사용합니다.
            let corner = point(edge)
            var vector = CGPoint(x:corner.x-center.x,y:corner.y-center.y)
            if hypot(vector.x,vector.y) < 1 {
                vector = rotate(CGPoint(x:signs.x*size.width*scaleX/2,y:signs.y*size.height*scaleY/2))
            }
            let length = hypot(vector.x,vector.y)
            guard length.isFinite, length > 0 else { return 1 }
            let projected = (translation.width*vector.x + translation.height*vector.y)/length
            guard projected.isFinite else { return 1 }
            return max(0.05,Double(1 + projected/max(12,length)))
        }
        let direction = normal(edge)
        let projected = translation.width*direction.x + translation.height*direction.y
        let fraction = edge.horizontal ? anchor.x : anchor.y
        let distance = edge.sign < 0 ? fraction : 1-fraction
        let length = edge.horizontal ? size.width*scaleX : size.height*scaleY
        guard projected.isFinite, length.isFinite, length > 0 else { return 1 }
        return max(0.05, Double(1 + projected/max(12,length*max(0.1,distance))))
    }

    // 비율 잠금이 해제된 스티커 모서리는 회전된 가로/세로 축을 독립적으로 조절합니다.
    func cornerAxisFactors(_ edge: PreviewResizeEdge, translation: CGSize) -> CGSize {
        guard let signs = edge.cornerSigns else { return CGSize(width:1,height:1) }
        let horizontal = rotate(CGPoint(x:signs.x,y:0))
        let vertical = rotate(CGPoint(x:0,y:signs.y))
        let dx = translation.width*horizontal.x + translation.height*horizontal.y
        let dy = translation.width*vertical.x + translation.height*vertical.y
        let width = size.width*scaleX/2, height = size.height*scaleY/2
        guard dx.isFinite, dy.isFinite, width.isFinite, height.isFinite, width > 0, height > 0 else {
            return CGSize(width:1,height:1)
        }
        return CGSize(width:max(0.05,1+dx/max(12,width)),height:max(0.05,1+dy/max(12,height)))
    }

    var handleTouchSize: CGFloat {
        // 작은 스티커에서는 이웃 손잡이가 중심 이동 영역을 가리지 않도록 합니다.
        min(44,max(20,min(size.width*scaleX,size.height*scaleY)*0.66))
    }

    var cornerTouchSize: CGFloat {
        // 모서리의 시각적 선보다 넓게 잡되 작은 대상의 내부 이동 영역은 남깁니다.
        let inset = Self.selectionInset(size:size)
        let width = (size.width-2*inset)*scaleX
        let height = (size.height-2*inset)*scaleY
        return max(1,min(44,min(width,height)*0.66))
    }
}

struct PreviewObjectResizeHandles: View {
    let geometry: PreviewObjectGeometry
    var cornersOnly: Bool = false
    let onChange: (PreviewResizeEdge, CGSize) -> Void
    let onEnd: (PreviewResizeEdge) -> Void
    let onCancel: (PreviewResizeEdge) -> Void

    var body: some View {
        ZStack(alignment:.topLeading) {
            ForEach(cornersOnly ? PreviewResizeEdge.corners : PreviewResizeEdge.sides, id:\.self) { edge in
                PreviewObjectResizeHandle(edge:edge, touchSize:edge.isCorner ? geometry.cornerTouchSize : geometry.handleTouchSize,
                    onChange:{ onChange(edge,$0) }, onEnd:{ onEnd(edge) }, onCancel:{ onCancel(edge) })
                    .position(geometry.guidePoint(edge))
            }
        }
    }
}

private struct PreviewObjectResizeHandle: View {
    @Environment(\.locale) private var frameDisplayLocale
    let edge: PreviewResizeEdge
    let touchSize: CGFloat
    let onChange: (CGSize) -> Void
    let onEnd: () -> Void
    let onCancel: () -> Void
    @GestureState private var active = false

    var body: some View {
        let _ = frameDisplayLocale
        ZStack {
            if edge.isCorner {
                // L자 가이드 자체를 잡습니다. 별도의 원형 표시는 그리지 않습니다.
                Color.clear
            } else {
                Circle().fill(AppTheme.accent)
                    .overlay { Circle().stroke(Color.black.opacity(0.85),lineWidth:1.5) }
                    .frame(width:11,height:11)
            }
        }
            .frame(width:touchSize,height:touchSize)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                .updating($active) { _,state,transaction in state = true; transaction.disablesAnimations = true }
                .onChanged { onChange($0.translation) }
                .onEnded { _ in onEnd() })
            .onChange(of:active) { _,value in
                if !value { DispatchQueue.main.async { if !active { onCancel() } } }
            }
            .onDisappear { onCancel() }
            .accessibilityLabel(AppString.resizeValue.format( FrameLocalization.text(edge.title)))
            .accessibilityHint(AppString.dragToResize.localized)
    }
}

enum PreviewObjectOperation: Equatable {
    case move, resize(PreviewResizeEdge), transform
}

// 원본은 제스처 중 변경하지 않으며 최신 초안만 렌더링합니다.
struct PreviewObjectDraft {
    let target: TrackKind
    let operation: PreviewObjectOperation
    let time: Double
    let canvas: CGSize
    let geometry: PreviewObjectGeometry
    let pose: VisualMotionValue
    let aspectLocked: Bool
    let originalPIP: VideoLayer?
    let originalOverlay: CanvasOverlay?
    var pip: VideoLayer?
    var overlay: CanvasOverlay?
    var pinchFactor: Double = 1
    var rotationDelta: Double = 0

    init(target: TrackKind, operation: PreviewObjectOperation, time: Double, canvas: CGSize,
         geometry: PreviewObjectGeometry, pose: VisualMotionValue, aspectLocked: Bool,
         pip: VideoLayer? = nil, overlay: CanvasOverlay? = nil) {
        self.target = target; self.operation = operation; self.time = time; self.canvas = canvas
        self.geometry = geometry; self.pose = pose; self.aspectLocked = aspectLocked
        self.originalPIP = pip; self.originalOverlay = overlay
        self.pip = pip; self.overlay = overlay
    }

    var changed: Bool { pip != originalPIP || overlay != originalOverlay }

    mutating func move(to point: CGPoint) {
        guard hypot(point.x-pose.position.x,point.y-pose.position.y) > 0.000001 else { pip = originalPIP; overlay = originalOverlay; return }
        if var layer = originalPIP {
            layer.setMotionPosition(point,at:time,fallback:pose.position); pip = layer
        }
        if var item = originalOverlay {
            item.setStaticPosition(point,at:time); overlay = item
        }
    }

    mutating func resize(edge: PreviewResizeEdge, translation: CGSize) {
        let factor = geometry.factor(edge,translation:translation)
        if edge.isCorner {
            // 일반 텍스트 크기(글자와 상자를 함께) 조절은 상자 폭/높이 조절과 구분합니다.
            // 비율 고정과 텍스트는 기존 핀치와 동일한 스케일/키프레임 경로를 사용합니다.
            if aspectLocked || originalOverlay?.text != nil {
                applyTransform(factor:factor,degrees:0)
            } else if var item = originalOverlay {
                let factors = geometry.cornerAxisFactors(edge,translation:translation)
                let x = min(4,max(0.25,Double(pose.axisScale.width*factors.width)))
                let y = min(4,max(0.25,Double(pose.axisScale.height*factors.height)))
                if abs(x-Double(pose.axisScale.width)) > 0.000001 { item.setDirectAxisScale(x,horizontal:true,at:time) }
                if abs(y-Double(pose.axisScale.height)) > 0.000001 { item.setDirectAxisScale(y,horizontal:false,at:time) }
                overlay = item
            }
            return
        }
        guard abs(factor-1) > 0.000001 else { pip = originalPIP; overlay = originalOverlay; return }
        if var item = originalOverlay, item.text != nil {
            // 텍스트는 글자 왜곡 대신 상자 너비/높이를 조절합니다.
            let reference = edge.horizontal ? canvas.width : canvas.height
            let measured = edge.horizontal ? geometry.size.width : geometry.size.height
            let initial = Double(measured / max(1,reference) / item.safeScale)
            if edge.horizontal {
                item.textBoxWidth = min(1,max(0.15,initial*factor))
                item.textDesign?.autoWidth = false
            } else { item.textBoxHeight = min(1,max(0.05,initial*factor)) }
            overlay = item
            return
        }
        if aspectLocked { applyTransform(factor:factor, degrees:0); return }
        let old = edge.horizontal ? pose.axisScale.width : pose.axisScale.height
        let value = min(4,max(0.25,Double(old)*factor))
        guard abs(value-Double(old)) > 0.000001 else { pip = originalPIP; overlay = originalOverlay; return }
        if var layer = originalPIP {
            layer.setDirectAxisScale(value,horizontal:edge.horizontal,at:time); pip = layer
        }
        if var item = originalOverlay {
            item.setDirectAxisScale(value,horizontal:edge.horizontal,at:time); overlay = item
        }
    }

    mutating func applyTransform(factor: Double, degrees: Double) {
        guard factor.isFinite, factor > 0, degrees.isFinite else { return }
        if var layer = originalPIP {
            let scale = min(3,max(0.4,pose.scale*factor))
            if abs(scale-pose.scale) > 0.000001 {
                layer.setScale(scale,at:time)
                // 자동 배치 중심은 정적 크기에 의존하므로 현재 중심을 보존합니다.
                if layer.x == nil { layer.x = pose.position.x }
                if layer.y == nil { layer.y = pose.position.y }
            }
            if abs(degrees) > 0.000001 { layer.setRotation(pose.rotation+degrees,at:time) }
            pip = layer
        }
        if var item = originalOverlay {
            let scale = min(2,max(0.35,pose.scale*factor))
            if abs(scale-pose.scale) > 0.000001 { item.setScale(scale,at:time) }
            if abs(degrees) > 0.000001 { item.setRotation(pose.rotation+degrees,at:time) }
            overlay = item
        }
    }
}
