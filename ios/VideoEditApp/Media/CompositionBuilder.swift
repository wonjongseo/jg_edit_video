import AVFoundation
import CoreImage
import UIKit
import CryptoKit
import ImageIO


struct CompositionResult {
    let composition: AVMutableComposition
    let audioMix: AVAudioMix
    let videoComposition: AVMutableVideoComposition
}

// 비디오/오디오 전용 합성은 동일한 원본 범위와 출력 길이를 계산합니다.
struct CompositionClipTiming {
    let sourceRange: CMTimeRange
    let outputDuration: CMTime

    static func main(_ clip: EditClip, available: CMTimeRange) throws -> Self {
        let requestedStart = CMTime(seconds: clip.start, preferredTimescale: 600)
        let requestedEnd = CMTime(seconds: clip.end, preferredTimescale: 600)
        let start = clip.isStillImage ? available.start : CMTimeMaximum(available.start, requestedStart)
        let end = clip.isStillImage ? available.end : CMTimeMinimum(available.end, requestedEnd)
        let range = CMTimeRange(start: start, end: end)
        guard range.isValid, range.duration.seconds.isFinite, range.duration.seconds > 0,
              (clip.isStillImage || (requestedStart.seconds >= available.start.seconds - 0.02 &&
               requestedEnd.seconds <= available.end.seconds + 0.02)) else {
            throw CompositionError.invalidClipRange(clip.fileName)
        }
        let speed = min(10, max(0.25, clip.speed))
        let duration = clip.isStillImage ? CMTime(seconds: clip.duration, preferredTimescale: 60000)
            : speed == 1 ? range.duration : CMTime(seconds: range.duration.seconds / speed, preferredTimescale: 60000)
        guard duration.isNumeric, duration > .zero else { throw CompositionError.invalidClipRange(clip.fileName) }
        return Self(sourceRange: range, outputDuration: duration)
    }

    static func pip(_ clip: EditClip, available: CMTimeRange, remaining: CMTime) throws -> Self {
        let requestedStart = CMTime(seconds: clip.start, preferredTimescale: 600)
        let requestedEnd = CMTime(seconds: clip.end, preferredTimescale: 600)
        guard clip.isStillImage || (requestedStart.seconds >= available.start.seconds - 0.02 &&
                                    requestedEnd.seconds <= available.end.seconds + 0.02) else {
            throw CompositionError.invalidClipRange(clip.fileName)
        }
        let start = clip.isStillImage ? available.start : CMTimeMaximum(available.start, requestedStart)
        let end = clip.isStillImage ? available.end : CMTimeMinimum(available.end, requestedEnd)
        let speed = min(10, max(0.25, clip.speed))
        let sourceDuration = clip.isStillImage ? available.duration
            : CMTimeMinimum(end - start, CMTimeMultiplyByFloat64(remaining, multiplier: speed))
        guard sourceDuration.isNumeric, sourceDuration > .zero else { throw CompositionError.invalidClipRange(clip.fileName) }
        let duration = clip.isStillImage ? CMTimeMinimum(remaining, CMTime(seconds: clip.duration, preferredTimescale: 60000))
            : CMTimeMinimum(remaining, CMTimeMultiplyByFloat64(sourceDuration, multiplier: 1 / speed))
        guard duration.isNumeric, duration > .zero else { throw CompositionError.invalidClipRange(clip.fileName) }
        return Self(sourceRange: CMTimeRange(start: start, duration: sourceDuration), outputDuration: duration)
    }

    func mainAudio(_ clip: EditClip, cursor: CMTime, projectID: UUID, hasAudio: Bool) -> AudioCompositionInput? {
        guard hasAudio, let cue = clip.linkedOriginalCue(at: cursor.seconds, laneID: projectID,
            sourceStart: sourceRange.start.seconds, sourceEnd: sourceRange.end.seconds) else { return nil }
        return AudioCompositionInput(cue: clip.applyingCompoundGain(to: cue), destination: cursor, limit: cursor + outputDuration, requestedSource: sourceRange)
    }

    func pipAudio(_ clip: EditClip, start: CMTime, hasAudio: Bool) -> AudioCompositionInput? {
        guard hasAudio, !clip.isStillImage, let volume = clip.volume, volume.isFinite, volume > 0 else { return nil }
        let cue = AudioCue(file: clip.fileName, label: AppString.videoLayerOriginalAudio.rawValue,
            start: start.seconds, sourceStart: sourceRange.start.seconds, length: sourceRange.duration.seconds,
            speed: min(10, max(0.25, clip.speed)), volume: volume, kind: "pip")
        return AudioCompositionInput(cue: cue, destination: start, limit: start + outputDuration, requestedSource: sourceRange)
    }
}

struct AudioOnlyCompositionResult {
    let composition: AVMutableComposition
    let audioMix: AVAudioMix
    let duration: CMTime
    let audibleRanges: [Range<Double>]

    func hasAudio(in window: Range<Double>) -> Bool {
        audibleRanges.contains { $0.lowerBound < window.upperBound && window.lowerBound < $0.upperBound }
    }
}

// 같은 원본을 반복 분할하면 메타데이터가 캐시에서 동기적으로 반환됩니다.
// 그 경우에도 길고 많은 합성 명령을 한 번에 메인 액터에서 처리하지 않습니다.
struct CompositionPreparationCadence {
    private var lastYield = ProcessInfo.processInfo.systemUptime
    private var lastProgress = -Double.infinity

    @MainActor
    mutating func checkpoint() async throws {
        try Task.checkCancellation()
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastYield >= 0.008 {
            await Task.yield()
            lastYield = ProcessInfo.processInfo.systemUptime
            try Task.checkCancellation()
        }
    }

    mutating func shouldPublish(index: Int, count: Int, at time: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard time.isFinite else { return false }
        if index == 0 || index + 1 == count || time - lastProgress >= 0.1 {
            lastProgress = time
            return true
        }
        return false
    }
}

enum CompositionBuilder {
    struct SourceMetadata {
        let asset: AVURLAsset
        let tracks: [AVAssetTrack]
        let video: AVAssetTrack
        let range: CMTimeRange
        let size: CGSize
        let transform: CGAffineTransform
        let hdr: Bool
    }

    // 내보내기 화면 수명 안에서 완료한 원본 메타데이터만 제한적으로 재사용한다.
    @MainActor final class SourceCache {
        struct Stamp: Equatable {
            let size: Int
            let modified: Date
            let identifier: AnyHashable
        }
        private var entries: [URL: (Stamp, SourceMetadata)] = [:]

        func stamp(for url: URL) -> Stamp? {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey]),
                  let size = values.fileSize, let modified = values.contentModificationDate,
                  let identifier = values.fileResourceIdentifier as? AnyHashable else { return nil }
            return Stamp(size: size, modified: modified, identifier: identifier)
        }

        func lookup(_ url: URL, stamp: Stamp) -> SourceMetadata? {
            guard let entry = entries[url], entry.0 == stamp else { return nil }
            return entry.1
        }

        func store(_ value: SourceMetadata, for url: URL, stamp: Stamp) {
            guard entries.count < 64 || entries[url] != nil else { return }
            entries[url] = (stamp, value)
        }
    }

    // 홈 커버와 실제 합성이 동일한 회전·크롭·캔버스 좌표를 사용합니다.
    static func mainFrameGeometry(clip: EditClip, naturalSize: CGSize, preferredTransform: CGAffineTransform,
                                  renderSize: CGSize) throws -> (CGAffineTransform, CGRect?) {
        let transformedBounds = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform).standardized
        let clipWidth = abs(transformedBounds.width)
        let clipHeight = abs(transformedBounds.height)
        guard clipWidth.isFinite, clipHeight.isFinite, clipWidth > 0, clipHeight > 0 else {
            throw CompositionError.invalidDimensions(clip.fileName)
        }

        // 크롭은 회전/반전과 각도 보정 후의 영상 좌표에서 실행됩니다.
        // 선택 영역을 캔버스에 배치하고, 합성 시 영역 밖 픽셀을 제거합니다.
        let oriented = CGSize(width: clipWidth, height: clipHeight)
        let stage = ClipCropGeometry.stageSize(source: oriented, degrees: clip.rotationDegrees ?? 0)
        let crop = clip.crop?.normalized
        let region = crop?.rect(in: stage) ?? CGRect(origin: .zero, size: stage)
        let placement = CanvasPlacement.rect(source: region.size, canvas: renderSize, clip: clip)
        let scale = placement.width / region.width
        let transform = preferredTransform
            .concatenating(CGAffineTransform(translationX: -transformedBounds.minX, y: -transformedBounds.minY))
            .concatenating(ClipCropGeometry.stageTransform(source: oriented, degrees: clip.rotationDegrees ?? 0,
                                                        mirrored: clip.mirrored == true, straighten: crop?.straighten ?? 0))
            .concatenating(CGAffineTransform(translationX: -region.minX, y: -region.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: placement.minX, y: placement.minY))

        return (transform, crop == nil ? nil : placement)
    }

    // 전환 상대 영상은 기존 사양대로 잘라낸 구간 밖을 노출하지 않는 경계 정지 프레임입니다.
    // 단일 프레임을 AVMutableCompositionTrack에서 긴 구간으로 늘리면
    // 일부 코덱/짧은 클립에서 AVFoundation이 해당 트랙의 프레임을 공급하지 못할 수 있습니다.
    // 대신 원본 경계 이미지를 한 번 디코드해 실제 영상 트랙과 독립적으로 합성합니다.
    @MainActor
    private static func makeTransitionSpans(media: [TransitionTrackMedia],
                                           timings: [TransitionTiming?], renderSize: CGSize, rasterStore: FrameRasterStore, preparationProgress: ((String) -> Void)? = nil) async throws -> [FrameTransition] {
        var result: [FrameTransition] = []
        var previousEnd = CMTime.zero
        var cadence = CompositionPreparationCadence()
        for (index, timing) in timings.enumerated() {
            try await cadence.checkpoint()
            guard let timing, timing.duration > 0.001, index + 1 < media.count else { continue }
            if cadence.shouldPublish(index: index, count: timings.count) {
                preparationProgress?(AppString.preparingTransitionsValueValue.format( String(describing: index + 1), String(describing: timings.count)))
            }
            let left = media[index], right = media[index + 1], cut = right.range.start
            let from = CMTimeMaximum(previousEnd, CMTimeMaximum(left.range.start, cut - CMTime(seconds: timing.before, preferredTimescale: 600)))
            let to = CMTimeMinimum(right.range.end, cut + CMTime(seconds: timing.after, preferredTimescale: 600))
            let hasBefore = from < cut, hasAfter = cut < to
            if hasBefore {
                let range = CMTimeRange(start: from, end: cut)
                let (other, image) = try await heldTransitionPlane(right, at: range, first: true, renderSize: renderSize)
                result.append(FrameTransition(range: range, other: other, heldFrame: try await rasterStore.write(image), kind: timing.kind,
                                              primaryIsIncoming: false, progressFrom: 0, progressTo: hasAfter ? 0.5 : 1))
            }
            if hasAfter {
                let range = CMTimeRange(start: cut, end: to)
                let (other, image) = try await heldTransitionPlane(left, at: range, first: false, renderSize: renderSize)
                result.append(FrameTransition(range: range, other: other, heldFrame: try await rasterStore.write(image), kind: timing.kind,
                                              primaryIsIncoming: true, progressFrom: hasBefore ? 0.5 : 0, progressTo: 1))
            }
            if hasBefore || hasAfter { previousEnd = to }
        }
        return result
    }

    @MainActor
    private static func heldTransitionPlane(_ media: TransitionTrackMedia, at range: CMTimeRange, first: Bool,
                                            renderSize: CGSize) async throws -> (FramePlane, CGImage) {
        let base = media.plane
        let frame = (try? await media.source.load(.minFrameDuration)) ?? CMTime(value: 1, timescale: 30)
        let nativeFrame = frame.seconds.isFinite && frame.seconds > 0 ? frame : CMTime(value: 1, timescale: 30)
        let amount = CMTimeMinimum(base.sourceRange.duration, nativeFrame)
        let start = first ? base.sourceRange.start : base.sourceRange.end - amount
        let source = CMTimeRange(start: start, duration: amount)
        // 마지막 샘플의 끝 경계가 아니라 유효한 프레임 내부를 요청합니다.
        let target = start + CMTimeMultiplyByFloat64(amount, multiplier: 0.5)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: base.sourceURL))
        generator.appliesPreferredTrackTransform = false
        let longEdge = max(renderSize.width, renderSize.height)
        generator.maximumSize = CGSize(width: longEdge, height: longEdge)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image: CGImage
        do {
            image = try await generator.image(at: target).0
        } catch {
            try Task.checkCancellation()
            // VFR/HEVC에서 정확한 요청이 실패하면 잘라낸 소스 범위 안에서만 근접 프레임을 허용합니다.
            generator.requestedTimeToleranceBefore = CMTimeMinimum(target - base.sourceRange.start, nativeFrame)
            generator.requestedTimeToleranceAfter = CMTimeMinimum(base.sourceRange.end - target, nativeFrame)
            image = try await generator.image(at: target).0
        }
        try Task.checkCancellation()
        let plane = FramePlane(track: base.track, transform: base.transform, clip: base.clip, start: range.start.seconds,
                          sourceURL: base.sourceURL, sourceRange: source, sourceSize: base.sourceSize,
                          chromaData: base.chromaData, maskImage: base.maskImage,
                          cropPlacement: base.cropPlacement, backgroundImage: base.backgroundImage, lut: base.lut, rgbCurveData: base.rgbCurveData, hslData: base.hslData,
                          effectLocalTime: first ? 0 : max(0, base.clip.duration - 1.0 / 600))
        return (plane, image)
    }

    static func validatedClips(_ clips: [EditClip]) throws -> [EditClip] {
        guard !clips.isEmpty else { throw ExportError.noClips }
        for clip in clips {
            guard clip.start.isFinite, clip.end.isFinite, clip.speed.isFinite,
                  clip.sourceDuration.isFinite, clip.start >= 0, clip.end <= clip.sourceDuration + 0.02,
                  clip.end > clip.start, clip.duration.isFinite, clip.duration > 0.02 else {
                throw CompositionError.invalidClipRange(clip.fileName)
            }
        }
        return clips
    }
    static func rotatedBounds(size: CGSize, degrees: Double) -> CGRect {
        CGRect(origin: .zero, size: size)
            .applying(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            .standardized
    }

    // 같은 원본의 비연속 구간을 한 디코더 트랙에서 반복 탐색하지 않습니다.
    // 프로젝트 모델만 읽는 순수 판정이므로 메인 액터에 격리하지 않습니다.
    static func requiresAlternatingMainVideoTracks(_ clips: [EditClip]) -> Bool {
        zip(clips, clips.dropFirst()).contains { left, right in
            left.fileName == right.fileName && abs(left.end - right.start) > 1.0 / 600.0
        }
    }

    // 프로젝트 라이브러리와 UIKit 글꼴/오버레이 준비는 메인 액터에서 수행합니다.
    // 실제 프레임 합성은 FrameCompositor / EditorPausedFrameRenderer의 기존 경로에 남깁니다.
    @MainActor
    static func make(project: EditProject, library: ProjectLibrary, quality: ExportQuality, includeOverlays: Bool = false, frameRate: Int = 30, forceCustomVideoComposition: Bool = false, usePreviewProxies: Bool = false,
                     soloAudioCueID: UUID? = nil, preparationProgress: ((String) -> Void)? = nil,
                     exportTelemetry: ExportRenderTelemetry? = nil, exportColor: ExportColorMode? = nil, outputPlan: ExportPlan? = nil, sharedSources: SourceCache? = nil) async throws -> CompositionResult {
        try Task.checkCancellation()
        guard outputPlan != nil || [24, 25, 30, 50, 60].contains(frameRate) else { throw ExportError.unsupportedFrameRate }
        let usableClips = try validatedClips(project.clips)
        guard let firstClip = usableClips.first else { throw ExportError.noClips }

        let firstURL = library.mediaURL(for: firstClip, projectID: project.id)
        guard FileManager.default.fileExists(atPath: firstURL.path) else {
            throw CompositionError.missingMedia(firstClip.fileName)
        }
        // 합성 한 번에 같은 원본의 트랙/메타데이터를 한 번만 준비합니다.
        var sourceCache: [URL: SourceMetadata] = [:]
        func metadata(_ url: URL, file: String) async throws -> SourceMetadata {
            if let cached = sourceCache[url] { return cached }
            try Task.checkCancellation()
            let stamp = sharedSources?.stamp(for: url)
            if let stamp, let value = sharedSources?.lookup(url, stamp: stamp) {
                sourceCache[url] = value
                return value
            }
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.load(.tracks)
            guard let video = tracks.first(where: { $0.mediaType == .video }) else {
                throw CompositionError.noVideoTrack(file)
            }
            let range = try await video.load(.timeRange)
            let size = try await video.load(.naturalSize)
            let transform = try await video.load(.preferredTransform)
            let hdr = (try? await video.load(.mediaCharacteristics))?.contains(.containsHDRVideo) == true
            try Task.checkCancellation()
            let value = SourceMetadata(asset: asset, tracks: tracks, video: video, range: range, size: size, transform: transform, hdr:hdr)
            sourceCache[url] = value
            if let stamp { sharedSources?.store(value, for: url, stamp: stamp) }
            return value
        }
        var checkedProxies = Set<URL>()
        var proxyURLs: [URL: URL] = [:]
        func proxy(for url: URL, source: AVAssetTrack) async -> URL? {
            if checkedProxies.contains(url) { return proxyURLs[url] }
            let result = await PreviewProxyCache.cachedURL(for: url, source: source)
            checkedProxies.insert(url)
            proxyURLs[url] = result
            return result
        }
        let rasterStore = try FrameRasterStore()
        let first = try await metadata(firstURL, file: firstClip.fileName)
        let firstSize = first.size
        let firstTransform = first.transform
        let firstBounds = CGRect(origin: .zero, size: firstSize).applying(firstTransform).standardized
        let sourceWidth = abs(firstBounds.width)
        let sourceHeight = abs(firstBounds.height)
        guard sourceWidth.isFinite, sourceHeight.isFinite, sourceWidth > 0, sourceHeight > 0 else {
            throw CompositionError.invalidDimensions(firstClip.fileName)
        }

        guard let calculated = ExportGeometry.size(source: CGSize(width: sourceWidth, height: sourceHeight),
            rotation: firstClip.rotationDegrees ?? 0, canvas: project.canvas, quality: quality) else {
            throw CompositionError.invalidDimensions(firstClip.fileName)
        }
        let renderSize = outputPlan?.size ?? calculated

        let composition = AVMutableComposition()
        guard let primaryVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportError.cannotCreateTrack
        }

        let secondaryVideoTrack: AVMutableCompositionTrack?
        if requiresAlternatingMainVideoTracks(usableClips) {
            guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw ExportError.cannotCreateTrack
            }
            secondaryVideoTrack = track
        } else {
            secondaryVideoTrack = nil
        }

        var planes: [CMPersistentTrackID: [FramePlane]] = [:]
        var transitionMedia: [TransitionTrackMedia] = []
        var videoAudio: [AudioCompositionInput] = []
        var cursor = CMTime.zero
        var instructions: [AVMutableVideoCompositionInstruction] = []

        var cadence = CompositionPreparationCadence()
        for (index, clip) in usableClips.enumerated() {
            try await cadence.checkpoint()
            if cadence.shouldPublish(index: index, count: usableClips.count) {
                preparationProgress?(AppString.preparingVideoCompositionValueValue.format( String(describing: index + 1), String(describing: usableClips.count)))
            }
            let videoTrack = index.isMultiple(of: 2) ? primaryVideoTrack : (secondaryVideoTrack ?? primaryVideoTrack)
            let url = library.mediaURL(for: clip, projectID: project.id)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CompositionError.missingMedia(clip.fileName)
            }

            let original = try await metadata(url, file: clip.fileName)
            var source = original
            var renderURL = url
            if usePreviewProxies, !includeOverlays, !clip.isStillImage,
               let proxyURL = await proxy(for: url, source: original.video),
               let proxy = try? await metadata(proxyURL, file: clip.fileName) {
                source = proxy; renderURL = proxyURL
            }
            let tracks = original.tracks // 오디오는 항상 원본을 사용합니다.
            let sourceVideo = source.video

            let timing = try CompositionClipTiming.main(clip, available: source.range)
            let sourceRange = timing.sourceRange
            let outputDuration = timing.outputDuration
            try videoTrack.insertTimeRange(sourceRange, of: sourceVideo, at: cursor)
            if outputDuration != sourceRange.duration {
                videoTrack.scaleTimeRange(CMTimeRange(start: cursor, duration: sourceRange.duration), toDuration: outputDuration)
            }

            let naturalSize = source.size
            let preferredTransform = source.transform
            let (transform, cropPlacement) = try mainFrameGeometry(clip: clip, naturalSize: naturalSize,
                preferredTransform: preferredTransform, renderSize: renderSize)

            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            var backgroundImage: CIImage?
            if clip.backdrop == "image", let name = clip.backgroundFile {
                let url = library.projectFile(name, projectID: project.id)
                guard FileManager.default.fileExists(atPath: url.path),
                      let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                    throw CompositionError.missingMedia(name)
                }
                backgroundImage = image
            }
            let lut = try clip.lutFile.map { name in
                let url = library.projectFile(name, projectID: project.id)
                guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(name) }
                return try CubeLUT.parse(Data(contentsOf: url))
            }
            let chromaData: Data? = clip.advancedChroma?.cube()
            let maskImage: CIImage? = clip.advancedMask.flatMap { settings in
                LayerMask.make(settings: settings)
            }
            let rgbCurveData: Data? = clip.rgbCurves?.cube()
            let hslData: Data? = clip.hslAdjustments?.cube()
            let plane = FramePlane(track: videoTrack.trackID, transform: transform, clip: clip,
                                   start: cursor.seconds, sourceURL: renderURL, sourceRange: sourceRange, sourceSize: naturalSize,
                                   chromaData: chromaData, maskImage: maskImage, cropPlacement: cropPlacement,
                                   backgroundImage: backgroundImage, lut: lut, rgbCurveData: rgbCurveData, hslData: hslData,
                                   sourceIsHDR: source.hdr)
            planes[videoTrack.trackID, default: []].append(plane)
            transitionMedia.append(TransitionTrackMedia(source: sourceVideo, plane: plane,
                                                        range: CMTimeRange(start: cursor, duration: outputDuration)))
            layerInstruction.setTransform(transform, at: cursor)
            let tint: CGColor?
            switch clip.tintFilter {
            case "warm": tint = CGColor(red: 0.86, green: 0.43, blue: 0.18, alpha: 1)
            case "cool": tint = CGColor(red: 0.20, green: 0.43, blue: 0.84, alpha: 1)
            default: tint = nil
            }
            let opacity: Float = tint == nil ? 1 : 0.85
            layerInstruction.setOpacity(opacity, at: cursor)
            if clip.fadeIn == true {
                let fadeDuration = CMTimeMinimum(outputDuration, CMTime(value: 300, timescale: 600))
                layerInstruction.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: opacity,
                                                timeRange: CMTimeRange(start: cursor, duration: fadeDuration))
            }
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: cursor, duration: outputDuration)
            instruction.backgroundColor = tint ?? CGColor(gray: 0, alpha: 1)
            instruction.layerInstructions = [layerInstruction]
            instructions.append(instruction)

            if let input = timing.mainAudio(clip, cursor: cursor, projectID: project.id,
                hasAudio: tracks.contains(where: { $0.mediaType == .audio })) {
                videoAudio.append(input)
            }

            cursor = CMTimeAdd(cursor, outputDuration)
        }

        let transitionSpans = try await makeTransitionSpans(media: transitionMedia,
            timings: TransitionTiming.resolved(usableClips), renderSize: renderSize, rasterStore: rasterStore, preparationProgress: preparationProgress)
        var pipVideoTracks: [AVMutableCompositionTrack] = []
        var pipVideoSlots = CompositionTrackSlots()
        var pipLayers: [(range: CMTimeRange, instruction: AVMutableVideoCompositionLayerInstruction, order: Int)] = []
        // 삽입 순서는 시간 기준, 합성 순서는 기존 프로젝트 배열 기준입니다.
        let orderedPIP = (project.videoLayers ?? []).enumerated().sorted {
            let a = $0.element.start.isFinite ? $0.element.start : 0
            let b = $1.element.start.isFinite ? $1.element.start : 0
            return a == b ? $0.offset < $1.offset : a < b
        }
        cadence = CompositionPreparationCadence()
        for (ordinal, entry) in orderedPIP.enumerated() {
            let (index, layer) = entry
            try await cadence.checkpoint()
            if cadence.shouldPublish(index: ordinal, count: orderedPIP.count) {
                preparationProgress?(AppString.preparingVideoLayersValueValue.format( String(describing: ordinal + 1), String(describing: orderedPIP.count)))
            }
            if layer.hidden == true { continue }
            guard layer.start.isFinite, layer.clip.start.isFinite, layer.clip.end.isFinite,
                  layer.clip.speed.isFinite, layer.clip.end > layer.clip.start else {
                throw CompositionError.invalidClipRange(layer.clip.fileName)
            }
            let start = CMTime(seconds: max(0, layer.start), preferredTimescale: 600)
            guard start < cursor else { continue }
            let layerURL = library.mediaURL(for: layer.clip, projectID: project.id)
            guard FileManager.default.fileExists(atPath: layerURL.path) else { throw CompositionError.missingMedia(layer.clip.fileName) }
            let original = try await metadata(layerURL, file: layer.clip.fileName)
            var video = original
            var renderURL = layerURL
            if usePreviewProxies, !includeOverlays, !layer.clip.isStillImage,
               let proxyURL = await proxy(for: layerURL, source: original.video),
               let proxy = try? await metadata(proxyURL, file: layer.clip.fileName) {
                video = proxy; renderURL = proxyURL
            }
            let source = video.video
            let timing = try CompositionClipTiming.pip(layer.clip, available: video.range, remaining: cursor - start)
            let sourceStart = timing.sourceRange.start
            let sourceDuration = timing.sourceRange.duration
            let duration = timing.outputDuration
            let slot = pipVideoSlots.reserve(start: start, end: start + duration)
            if slot == pipVideoTracks.count {
                guard let newTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw ExportError.cannotCreateTrack
                }
                pipVideoTracks.append(newTrack)
            }
            let track = pipVideoTracks[slot]
            try track.insertTimeRange(CMTimeRange(start: sourceStart, duration: sourceDuration), of: source, at: start)
            if duration != sourceDuration {
                track.scaleTimeRange(CMTimeRange(start: start, duration: sourceDuration), toDuration: duration)
            }
            // PIP와 메인 원본, 추가 음원을 동일한 오디오 시간/믹스 경로로 처리합니다.
            if let input = timing.pipAudio(layer.clip, start: start,
                hasAudio: original.tracks.contains(where: { $0.mediaType == .audio })) {
                videoAudio.append(input)
            }
            let native = video.transform
            let naturalSize = video.size
            let bounds = CGRect(origin: .zero, size: naturalSize).applying(native).standardized
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let stage = ClipCropGeometry.stageSize(source: bounds.size, degrees: layer.clip.rotationDegrees ?? 0)
            let crop = layer.resolvedCrop(in:renderSize,source:bounds.size)
            let region = crop?.rect(in: stage) ?? CGRect(origin: .zero, size: stage)
            guard region.width > 0, region.height > 0 else { continue }
            let fitted = layer.fittedSize(in: renderSize, source: bounds.size)
            let scale = fitted.width / region.width
            let center = layer.defaultPosition(index: index, in: renderSize, size: fitted)
            let x = center.x * renderSize.width - fitted.width / 2
            let y = center.y * renderSize.height - fitted.height / 2
            let instruction = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            let placement = native
                .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                .concatenating(ClipCropGeometry.stageTransform(source: bounds.size, degrees: layer.clip.rotationDegrees ?? 0,
                    mirrored: layer.clip.mirrored == true, straighten: crop?.straighten ?? 0))
                .concatenating(CGAffineTransform(translationX: -region.minX, y: -region.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: x, y: y))
            instruction.setTransform(placement, at: start)
            let sourceRange = CMTimeRange(start: sourceStart, duration: sourceDuration)
            let chromaData: Data? = layer.clip.advancedChroma?.cube() ?? (layer.greenScreen == true ? layer.chromaCube() : nil)
            let maskImage: CIImage? = LayerMask.make(for: layer)
            let plane = FramePlane(track: track.trackID, transform: placement, clip: layer.clip,
                                   start: start.seconds, sourceURL: renderURL, sourceRange: sourceRange,
                                   sourceSize: naturalSize, pip: layer, chromaData: chromaData, maskImage: maskImage,
                                   cropPlacement: crop == nil ? nil : CGRect(x: x, y: y, width: fitted.width, height: fitted.height),
                                   sourceIsHDR: video.hdr)
            planes[track.trackID, default: []].append(plane)
            pipLayers.append((CMTimeRange(start: start, duration: duration), instruction, index))
        }

        if !pipLayers.isEmpty {
            let ordered = pipLayers.sorted { $0.order < $1.order }
            let pipIndex = FrameIntervalIndex(ordered) { ($0.range.start.seconds, $0.range.end.seconds) }
            var expanded: [AVMutableVideoCompositionInstruction] = []
            for base in instructions {
                try await cadence.checkpoint()
                let start = base.timeRange.start
                let end = CMTimeRangeGetEnd(base.timeRange)
                let nearby = pipIndex.overlapping(from: start.seconds, to: end.seconds)
                let edges = ([start, end] + nearby.flatMap { [$0.range.start, CMTimeRangeGetEnd($0.range)] })
                    .filter { $0 >= start && $0 <= end }.sorted()
                for (from, to) in zip(edges, edges.dropFirst()) where from < to {
                    try await cadence.checkpoint()
                    let part = AVMutableVideoCompositionInstruction()
                    part.timeRange = CMTimeRange(start: from, end: to)
                    part.backgroundColor = base.backgroundColor
                    part.layerInstructions = pipIndex.at(from.seconds).reversed().map(\.instruction) + base.layerInstructions
                    expanded.append(part)
                }
            }
            instructions = expanded
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = outputPlan?.frameDuration ?? CMTime(value: 1, timescale: Int32(frameRate))
        // 편집 미리보기는 원본 방향/HDR 여부와 무관하게 고정 SDR 규격을 사용합니다.
        // 명시적 내보내기 색상 및 기존 출력 경로는 그대로 유지합니다.
        let previewSDR = exportColor == nil && !includeOverlays
        if previewSDR {
            videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        }
        if let exportColor {
            let hdr = exportColor.isHDR
            videoComposition.colorPrimaries = hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2
            videoComposition.colorTransferFunction = exportColor.transferFunction
            videoComposition.colorYCbCrMatrix = hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2
        }
        // 내보내기에서는 미리보기와 동일한 텍스트/스티커 이미지를 합성합니다.
        let artwork: [FrameArtwork]
        if includeOverlays {
            artwork = try await makeArtwork(project: project, library: library, renderSize: renderSize, rasterStore: rasterStore, preparationProgress: preparationProgress)
        } else {
            artwork = []
        }
        let hasMainMotion = usableClips.contains { $0.mainMotion?.isEmpty == false }
        let hasClipEffects = usableClips.contains(where: requiresCustomClipRendering)
        let hasPIP = !pipLayers.isEmpty
        let compoundSpans = CompoundRenderSpan.make(usableClips)
        let needsToneMap = exportColor?.isHDR != true && sourceCache.values.contains { $0.hdr }
        let needsEffects = needsToneMap || exportColor?.isHDR == true || !compoundSpans.isEmpty || !transitionSpans.isEmpty || hasMainMotion || forceCustomVideoComposition
            || !artwork.isEmpty || hasPIP || hasClipEffects
        if needsEffects {
            let artworkIndex = FrameIntervalIndex(artwork) { art in
                let interval = art.overlay.interval(duration: cursor.seconds)
                return (interval.lowerBound, interval.upperBound)
            }
            let transitionIndex = FrameIntervalIndex(transitionSpans) { ($0.range.start.seconds, $0.range.end.seconds) }
            // 같은 트랙을 사용하는 구간들은 시간 오름차순으로 삽입했습니다.
            func planeAt(_ track: CMPersistentTrackID, _ time: Double) -> FramePlane? {
                guard let values = planes[track], !values.isEmpty else { return nil }
                var lo = 0, hi = values.count
                while lo < hi {
                    let mid = lo + (hi-lo)/2
                    if values[mid].start <= time + 0.0000001 { lo = mid+1 } else { hi = mid }
                }
                return lo > 0 ? values[lo-1] : nil
            }
            switch exportColor {
            case .hdrPQ?: videoComposition.customVideoCompositorClass = PQFrameCompositor.self
            case .hdrHLG?: videoComposition.customVideoCompositorClass = HDRFrameCompositor.self
            default: videoComposition.customVideoCompositorClass = needsToneMap ? ToneMappedSDRFrameCompositor.self : FrameCompositor.self
            }
            var expanded: [FrameInstruction] = []
            for part in instructions {
                try await cadence.checkpoint()
                let range = part.timeRange
                let nearby = transitionIndex.overlapping(from: range.start.seconds, to: range.end.seconds)
                let edges = ([range.start, range.end] + nearby.flatMap { [$0.range.start, $0.range.end] })
                    .filter { $0 >= range.start && $0 <= range.end }.sorted()
                for (from, to) in zip(edges, edges.dropFirst()) where from < to {
                    try await cadence.checkpoint()
                    let start = from.seconds
                    let active = part.layerInstructions.reversed().compactMap { layer in
                        planeAt(layer.trackID, start)
                    }
                    guard active.contains(where: { $0.pip == nil }) else {
                        throw CompositionError.missingCompositionFrame(start)
                    }
                    let transition = transitionIndex.at(start).first
                    expanded.append(FrameInstruction(range: CMTimeRange(start: from, end: to), planes: active,
                                            artwork: artworkIndex, duration: cursor.seconds, transition: transition, exportTelemetry: exportTelemetry, compounds: compoundSpans, previewSDR: previewSDR))
                }
            }
            videoComposition.instructions = expanded
        } else {
            videoComposition.instructions = instructions
        }
        preparationProgress?(AppString.preparingAudioMix.rawValue)
        let mix = try await AudioCompositionBuilder.make(project: project, library: library,
            composition: composition, cursor: cursor, videoAudio: videoAudio, soloCueID: soloAudioCueID, preparationProgress: preparationProgress)
        return CompositionResult(composition: composition, audioMix: mix, videoComposition: videoComposition)
    }

    // 자막/비트 분석 전용 오디오 합성. 비디오 트랙, 필터/LUT, 그래픽 및 전환 렌더링을 만들지 않습니다.
    @MainActor
    static func makeAudioOnly(project: EditProject, library: ProjectLibrary,
                              preparationProgress: ((String) -> Void)? = nil) async throws -> AudioOnlyCompositionResult {
        let clips = try validatedClips(project.clips)
        var metadata: [URL: (range: CMTimeRange, hasAudio: Bool)] = [:]
        func source(_ clip: EditClip) async throws -> (range: CMTimeRange, hasAudio: Bool) {
            let url = library.mediaURL(for: clip, projectID: project.id)
            if let cached = metadata[url] { return cached }
            guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(clip.fileName) }
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let tracks = try await asset.load(.tracks)
            guard let video = tracks.first(where: { $0.mediaType == .video }) else {
                throw CompositionError.invalidClipRange(clip.fileName)
            }
            let range = try await video.load(.timeRange)
            let info = (range: range, hasAudio: tracks.contains(where: { $0.mediaType == .audio }))
            metadata[url] = info
            return info
        }

        var cursor = CMTime.zero
        var inputs: [AudioCompositionInput] = []
        var cadence = CompositionPreparationCadence()
        for clip in clips {
            try await cadence.checkpoint()
            if clip.isStillImage {
                cursor = cursor + CMTime(seconds: clip.duration, preferredTimescale: 60000)
                continue
            }
            let info = try await source(clip)
            let timing = try CompositionClipTiming.main(clip, available: info.range)
            if let input = timing.mainAudio(clip, cursor: cursor, projectID: project.id, hasAudio: info.hasAudio) { inputs.append(input) }
            cursor = cursor + timing.outputDuration
        }
        let orderedPIP = (project.videoLayers ?? []).enumerated().sorted {
            let a = $0.element.start.isFinite ? $0.element.start : 0
            let b = $1.element.start.isFinite ? $1.element.start : 0
            return a == b ? $0.offset < $1.offset : a < b
        }
        for (_, layer) in orderedPIP {
            try await cadence.checkpoint()
            if layer.hidden == true || layer.clip.isStillImage { continue }
            guard layer.start.isFinite, layer.clip.start.isFinite, layer.clip.end.isFinite,
                  layer.clip.speed.isFinite, layer.clip.end > layer.clip.start else {
                throw CompositionError.invalidClipRange(layer.clip.fileName)
            }
            let start = CMTime(seconds: max(0, layer.start), preferredTimescale: 600)
            guard start < cursor, let volume = layer.clip.volume, volume.isFinite, volume > 0 else { continue }
            let info = try await source(layer.clip)
            let timing = try CompositionClipTiming.pip(layer.clip, available: info.range, remaining: cursor - start)
            if let input = timing.pipAudio(layer.clip, start: start, hasAudio: info.hasAudio) { inputs.append(input) }
        }
        let composition = AVMutableComposition()
        let mix = try await AudioCompositionBuilder.make(project: project, library: library,
            composition: composition, cursor: cursor, videoAudio: inputs, preparationProgress: preparationProgress)
        // 연속된 마지막 무음 구간도 프로젝트 절대 시간의 일부입니다.
        if composition.duration < cursor {
            // composition-level insertion may discard trailing empty edits when there is no
            // video track. Preserve the project clock explicitly on the longest audio track.
            let tracks = composition.tracks(withMediaType: .audio)
            let clockTrack: AVMutableCompositionTrack
            if let existing = tracks.max(by: { $0.timeRange.end < $1.timeRange.end }) {
                clockTrack = existing
            } else {
                guard let empty = composition.addMutableTrack(withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid) else { throw ExportError.exportFailed }
                clockTrack = empty
            }
            let segments = clockTrack.segments ?? []
            let end = segments.last?.timeMapping.target.end ?? .zero
            if end < cursor {
                clockTrack.segments = segments + [AVCompositionTrackSegment(
                    timeRange: CMTimeRange(start: end, end: cursor))]
            }
        }
        let audibleRanges = composition.tracks(withMediaType: .audio).flatMap { track in
            track.segments.compactMap { segment -> Range<Double>? in
                guard !segment.isEmpty else { return nil }
                let target = segment.timeMapping.target
                let start = target.start.seconds, end = target.end.seconds
                return start.isFinite && end.isFinite && end > start ? start..<end : nil
            }
        }
        return AudioOnlyCompositionResult(composition: composition, audioMix: mix, duration: cursor, audibleRanges: audibleRanges)
    }

    // 큰 옵셔널 비교식을 작은 판정으로 나눠 Swift 컴파일러의 타입 추론 부담을 줄입니다.
    static func requiresCustomClipRendering(_ clip: EditClip) -> Bool {
        if clip.subjectMosaic != nil || clip.subjectReframe != nil || clip.stabilization != nil || clip.compoundAppearance?.isEmpty == false { return true }
        if clip.advancedMask != nil || clip.advancedChroma != nil || clip.automaticCutout != nil {
            return true
        }
        if clip.crop != nil || clip.visualEffect != nil || clip.additionalEffects?.isEmpty == false {
            return true
        }
        if clip.backdrop != nil || clip.tintFilter != nil || clip.lutFile != nil {
            return true
        }
        if clip.rgbCurves != nil || clip.hslAdjustments != nil || clip.advancedColor != nil {
            return true
        }
        if clip.brightness != nil || clip.contrast != nil || clip.saturation != nil || clip.exposure != nil {
            return true
        }
        if clip.warmth != nil || clip.hue != nil || clip.sharpness != nil || clip.vignetteAmount != nil {
            return true
        }
        return clip.highlights != nil || clip.shadows != nil
    }

    @MainActor
    private static func makeArtwork(project: EditProject, library: ProjectLibrary,
                                    renderSize: CGSize, rasterStore: FrameRasterStore, preparationProgress: ((String) -> Void)? = nil) async throws -> [FrameArtwork] {
        var artwork: [FrameArtwork] = []
        let duration = project.duration
        let visible = project.canvasOverlays.filter { $0.hidden != true }
        var cadence = CompositionPreparationCadence()
        for (index, item) in visible.enumerated() {
            try await cadence.checkpoint()
            if cadence.shouldPublish(index: index, count: visible.count) {
                preparationProgress?(AppString.preparingTextAndStickersValueValue.format( String(describing: index + 1), String(describing: visible.count)))
            }
            let interval = item.interval(duration: duration)
            guard interval.upperBound > interval.lowerBound else { continue }
            if let file = item.fontFile {
                _ = try ProjectFont.register(library.projectFile(file, projectID: project.id))
            }
            let layout = OverlayArtwork.layout(for: item, in: renderSize)
            if let drawing = item.drawing {
                guard let image = DrawingArtworkRenderer.image(drawing,size:layout.size,cached:false) else {
                    throw ExportError.rasterStorageFailed
                }
                let raster = try await rasterStore.write(image)
                artwork.append(FrameArtwork(overlay:item,raster:raster,drawingRenderSize:layout.size))
                continue
            }
            if let name = item.gifFile, item.text == nil {
                let url = library.stickerMediaURL(name, projectID: project.id)
                let style = LazyGIFArtwork.Style(flipX: item.stickerFlipX == true,
                    flipY: item.stickerFlipY == true, shadow: item.stickerShadow == true, settings: item.stickerShadowSettings)
                let size = layout.size
                let job = Task.detached(priority: .userInitiated) {
                    try LazyGIFArtwork(url: url, size: size, style: style)
                }
                let animation = try await withTaskCancellationHandler(operation: { try await job.value },
                                                                     onCancel: { job.cancel() })
                artwork.append(FrameArtwork(overlay: item, raster: nil, animation: animation))
                continue
            }
            guard let cgImage = autoreleasepool(invoking: {
                OverlayArtwork.image(for: item, size: layout.size, fontSize: layout.fontSize).cgImage
            }) else { throw ExportError.exportFailed }
            let raster = try await rasterStore.write(cgImage)
            var variants: [FrameRaster] = []
            let tracks = item.visualTracks
            if item.text != nil, VisualMotionChannel.textPropertyChannels.contains(where: { tracks[$0]?.isEmpty == false }) {
                // 각 끝점을 독립적으로 저장하고, 실제 렌더러는 필요한 끝점만 디코딩합니다.
                for background in [0.0, 1.0] {
                    for fill in [0.0, 1.0] {
                        try Task.checkCancellation()
                        var variant = item
                        if tracks[.textBackgroundOpacity]?.isEmpty == false { variant.textBackgroundOpacity = background }
                        if tracks[.textFillOpacity]?.isEmpty == false { variant.animatedFillOpacity = fill }
                        guard let cg = autoreleasepool(invoking: {
                            OverlayArtwork.image(for: variant, size: layout.size, fontSize: layout.fontSize).cgImage
                        }) else { throw ExportError.exportFailed }
                        variants.append(try await rasterStore.write(cg))
                    }
                }
            }
            artwork.append(FrameArtwork(overlay: item, raster: raster, opacityVariants: variants))
        }
        return artwork
    }

    private static func evenDimension(_ value: CGFloat) -> CGFloat {
        max(2, CGFloat(Int(value.rounded()) & ~1))
    }
}


// 커서에 가까운 원본을 먼저 확보하고 같은 원본의 분할/복제는 한 번만 준비합니다.
enum ProxyPreparationOrder {
    static func prioritized(_ candidates: [(URL, Double)]) -> [URL] {
        var closest: [URL: Double] = [:]
        for (url, distance) in candidates {
            let value = distance.isFinite ? max(0, distance) : Double.greatestFiniteMagnitude
            closest[url] = min(closest[url] ?? value, value)
        }
        return closest.sorted {
            $0.value == $1.value ? $0.key.path < $1.key.path : $0.value < $1.value
        }.map(\.key)
    }
}

// 재생용 프록시는 원본과 독립된 재생 가능 캐시이며 프로젝트나 Undo에 기록하지 않습니다.
// 원본 타임라인과 영상 방향을 검증할 수 없으면 자동으로 원본을 사용합니다.
@MainActor
enum PreviewProxyCache {
    static let byteLimit = 1_073_741_824

    private static func directory() throws -> URL {
        let dir = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
            .appendingPathComponent("FRAME-PreviewProxy-v1", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func key(_ url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let input = url.standardizedFileURL.path + "|" + String(values.fileSize ?? 0) + "|" +
            String(values.contentModificationDate?.timeIntervalSince1970 ?? 0)
        return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func dimensions(_ track: AVAssetTrack) async throws -> CGSize {
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        return CGRect(origin: .zero, size: size).applying(transform).standardized.size
    }

    private static func validated(_ proxy: URL, source: AVAssetTrack) async throws -> Bool {
        let asset = AVURLAsset(url: proxy)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return false }
        let a = try await source.load(.timeRange), b = try await track.load(.timeRange)
        let size = try await dimensions(source), small = try await dimensions(track)
        let fps = try await source.load(.nominalFrameRate), proxyFPS = try await track.load(.nominalFrameRate)
        guard size.width > 0, size.height > 0, small.width > 0, small.height > 0,
              abs(size.width / size.height - small.width / small.height) < 0.015,
              max(small.width, small.height) < max(size.width, size.height),
              abs(a.start.seconds - b.start.seconds) < 0.002,
              abs(a.end.seconds - b.end.seconds) < 0.02,
              fps.isFinite, proxyFPS.isFinite, abs(fps-proxyFPS) < 0.5 else { return false }
        return true
    }

    static func cachedURL(for original: URL, source: AVAssetTrack) async -> URL? {
        guard let dir = try? directory(), let key = try? key(original) else { return nil }
        let url = dir.appendingPathComponent(key).appendingPathExtension("mp4")
        guard FileManager.default.fileExists(atPath: url.path),
              (try? await validated(url, source: source)) == true else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    static func prepare(_ original: URL, preserving protected: Set<URL> = []) async throws -> Bool {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: original)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return false }
        let size = try await dimensions(track)
        guard max(size.width, size.height) >= 1920 else { return false }
        // HDR 및 비표준 원본은 프록시 색/시간의 동등성을 보장할 수 없어 원본을 사용합니다.
        let formats = try await track.load(.formatDescriptions)
        for description in formats {
            if let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String,
               transfer.contains("2084") || transfer.contains("HLG") || transfer.contains("2100") { return false }
        }
        if await cachedURL(for: original, source: track) != nil { return true }
        let dir = try directory()
        let originalKey = try key(original)
        let final = dir.appendingPathComponent(originalKey).appendingPathExtension("mp4")
        let temporary = dir.appendingPathComponent("building-" + UUID().uuidString).appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let manager = FileManager.default
        let protectedPaths = Set(protected.compactMap { try? key($0) })
        let entries = try manager.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
            .filter { !$0.lastPathComponent.hasPrefix("building-") && $0 != final && $0.pathExtension == "mp4" }
            .compactMap { url -> (URL, Int, Date)? in
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
                return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
            }.sorted { $0.2 < $1.2 }
        let protectedBytes = entries.filter { protectedPaths.contains($0.0.deletingPathExtension().lastPathComponent) }
            .reduce(0) { $0 + $1.1 }
        let budget = max(0, byteLimit - protectedBytes)
        guard budget > 0 else { return false }
        let reserve: Int64 = 128 * 1024 * 1024
        try VideoExporter.checkAvailableSpace(dir, minimum: reserve)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset960x540),
              exporter.supportedFileTypes.contains(.mp4) else { return false }
        exporter.outputURL = temporary
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = false
        let estimate = exporter.estimatedOutputFileLength
        // 추정치만으로 적합한 프록시를 누락시키지 않습니다. 실제 임시 파일과 여유 공간을 감시합니다.
        if estimate > 0, let free = VideoExporter.availableSpace(dir), estimate > max(0, free - reserve) {
            return false
        }
        let watcher = Task { @MainActor in
            while !Task.isCancelled, exporter.status != .completed, exporter.status != .failed, exporter.status != .cancelled {
                let bytes = (try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if bytes > budget || (VideoExporter.availableSpace(dir).map { $0 < reserve } ?? false) {
                    exporter.cancelExport()
                    return
                }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
        defer { watcher.cancel() }
        try await MainActorAssetExportOperation(exporter).run()
        watcher.cancel()
        try Task.checkCancellation()
        guard exporter.status == .completed, try key(original) == originalKey,
              try await validated(temporary, source: track) else { return false }
        let sizeBytes = (try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard sizeBytes > 0, sizeBytes <= budget else { return false }
        // 현재 준비 세션에서 먼저 만든/재사용한 프록시를 뒤의 먼 영상 때문에 다시 삭제하지 않습니다.
        var total = sizeBytes + entries.reduce(0) { $0 + $1.1 }
        for entry in entries where total > byteLimit && !protectedPaths.contains(entry.0.deletingPathExtension().lastPathComponent) {
            if manager.fileExists(atPath: entry.0.path) { try manager.removeItem(at: entry.0) }
            total -= entry.1
        }
        guard total <= byteLimit else { return false }
        if manager.fileExists(atPath: final.path) { try manager.removeItem(at: final) }
        try manager.moveItem(at: temporary, to: final)
        return true
    }
}
