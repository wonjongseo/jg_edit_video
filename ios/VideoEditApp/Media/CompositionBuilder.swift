import AVFoundation
import CoreImage
import UIKit

struct CompositionResult {
    let composition: AVMutableComposition
    let audioMix: AVAudioMix
    let videoComposition: AVMutableVideoComposition
}

enum CompositionBuilder {
    @MainActor
    static func make(project: EditProject, library: ProjectLibrary, quality: ExportQuality, includeOverlays: Bool = false) async throws -> CompositionResult {
        let usableClips = project.clips.filter { $0.duration.isFinite && $0.duration > 0.02 }
        guard let firstClip = usableClips.first else { throw ExportError.noClips }

        let firstURL = library.mediaURL(for: firstClip, projectID: project.id)
        guard FileManager.default.fileExists(atPath: firstURL.path) else {
            throw CompositionError.missingMedia(firstClip.fileName)
        }
        let firstAsset = AVURLAsset(url: firstURL)
        guard let firstVideo = try await firstAsset.loadTracks(withMediaType: .video).first else {
            throw CompositionError.noVideoTrack(firstClip.fileName)
        }
        let firstSize = try await firstVideo.load(.naturalSize)
        let firstTransform = try await firstVideo.load(.preferredTransform)
        let firstBounds = CGRect(origin: .zero, size: firstSize).applying(firstTransform).standardized
        let sourceWidth = abs(firstBounds.width)
        let sourceHeight = abs(firstBounds.height)
        guard sourceWidth.isFinite, sourceHeight.isFinite, sourceWidth > 0, sourceHeight > 0 else {
            throw CompositionError.invalidDimensions(firstClip.fileName)
        }

        let aspectRatio: CGFloat
        switch project.canvas {
        case "9:16": aspectRatio = 9.0 / 16
        case "16:9": aspectRatio = 16.0 / 9
        case "1:1": aspectRatio = 1
        case "4:5": aspectRatio = 4.0 / 5
        case "4:3": aspectRatio = 4.0 / 3
        case "3:4": aspectRatio = 3.0 / 4
        default: aspectRatio = sourceWidth / sourceHeight
        }
        let longEdge = CGFloat(quality.longEdge)
        let rawSize = aspectRatio >= 1
            ? CGSize(width: longEdge, height: longEdge / aspectRatio)
            : CGSize(width: longEdge * aspectRatio, height: longEdge)
        let renderSize = CGSize(width: evenDimension(rawSize.width), height: evenDimension(rawSize.height))

        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportError.cannotCreateTrack
        }

        let audioParameters = AVMutableAudioMixInputParameters(track: audioTrack)
        var planes: [CMPersistentTrackID: [FramePlane]] = [:]
        var cursor = CMTime.zero
        var instructions: [AVMutableVideoCompositionInstruction] = []

        for (clipIndex, clip) in usableClips.enumerated() {
            let url = library.mediaURL(for: clip, projectID: project.id)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CompositionError.missingMedia(clip.fileName)
            }

            let asset = AVURLAsset(url: url)
            let tracks = try await asset.load(.tracks)
            guard let sourceVideo = tracks.first(where: { $0.mediaType == .video }) else {
                throw CompositionError.noVideoTrack(clip.fileName)
            }

            let videoTimeRange = try await sourceVideo.load(.timeRange)
            // 600 타임스케일 변환으로 생기는 한 틱의 오차는 실제 원본 범위에 맞춥니다.
            let requestedStart = CMTime(seconds: clip.start, preferredTimescale: 600)
            let requestedEnd = CMTime(seconds: clip.end, preferredTimescale: 600)
            let sourceStart = CMTimeMaximum(videoTimeRange.start, requestedStart)
            let sourceEnd = CMTimeMinimum(videoTimeRange.end, requestedEnd)
            let sourceRange = CMTimeRange(start: sourceStart, end: sourceEnd)
            guard sourceRange.isValid, sourceRange.duration.seconds.isFinite,
                  sourceRange.duration.seconds > 0,
                  requestedStart.seconds >= videoTimeRange.start.seconds - 0.02,
                  requestedEnd.seconds <= videoTimeRange.end.seconds + 0.02 else {
                throw CompositionError.invalidClipRange(clip.fileName)
            }

            let speed = min(2, max(0.25, clip.speed))
            let outputDuration = CMTime(seconds: sourceRange.duration.seconds / speed, preferredTimescale: 600)
            try videoTrack.insertTimeRange(sourceRange, of: sourceVideo, at: cursor)
            if abs(speed - 1) > 0.001 {
                videoTrack.scaleTimeRange(CMTimeRange(start: cursor, duration: sourceRange.duration), toDuration: outputDuration)
            }

            let naturalSize = try await sourceVideo.load(.naturalSize)
            let preferredTransform = try await sourceVideo.load(.preferredTransform)
            let transformedBounds = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform).standardized
            let clipWidth = abs(transformedBounds.width)
            let clipHeight = abs(transformedBounds.height)
            guard clipWidth.isFinite, clipHeight.isFinite, clipWidth > 0, clipHeight > 0 else {
                throw CompositionError.invalidDimensions(clip.fileName)
            }

            // 크기와 방향이 다른 영상은 첫 영상의 캔버스 가운데에 비율을 유지해 배치합니다.
            let scale = min(renderSize.width / clipWidth, renderSize.height / clipHeight) * min(3, max(0.3, clip.canvasScale ?? 1))
            let displayedWidth = clipWidth * scale
            let displayedHeight = clipHeight * scale
            let offsetX = (renderSize.width - displayedWidth) * (clip.canvasX ?? clip.alignment ?? 0.5)
            let offsetY = (renderSize.height - displayedHeight) * (clip.canvasY ?? clip.alignment ?? 0.5)
            let angle = (clip.rotationDegrees ?? 0) * .pi / 180
            let transform = preferredTransform
                .concatenating(CGAffineTransform(translationX: -transformedBounds.minX, y: -transformedBounds.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
                .concatenating(CGAffineTransform(translationX: -renderSize.width / 2, y: -renderSize.height / 2))
                .concatenating(CGAffineTransform(scaleX: clip.mirrored == true ? -1 : 1, y: 1))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: renderSize.width / 2, y: renderSize.height / 2))

            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            let previous = clipIndex > 0 ? usableClips[clipIndex - 1] : nil
            let incoming = previous?.transitionTarget == clip.id ? previous?.transitionOut : nil
            let next = clipIndex + 1 < usableClips.count ? usableClips[clipIndex + 1] : nil
            let outgoing = clip.transitionTarget == next?.id ? clip.transitionOut : nil
            let inDuration = incoming == nil ? 0 : min(max(0, previous?.transitionAfter ?? (min(previous?.transitionDuration ?? 0.6, clip.duration, previous?.duration ?? 0) / 2)), clip.duration)
            let outDuration = outgoing == nil ? 0 : min(max(0, clip.transitionBefore ?? (min(clip.transitionDuration ?? 0.6, clip.duration, next?.duration ?? 0) / 2)), clip.duration)
            let backgroundImage = clip.backgroundFile.flatMap { name in CIImage(contentsOf: library.projectFile(name, projectID: project.id), options: [.applyOrientationProperty: true]) }
            planes[videoTrack.trackID, default: []].append(FramePlane(track: videoTrack.trackID, transform: transform, clip: clip, start: cursor.seconds, backgroundImage: backgroundImage, incomingTransition: incoming, outgoingTransition: outgoing, inDuration: inDuration, outDuration: outDuration))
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

            if let sourceAudio = tracks.first(where: { $0.mediaType == .audio }) {
                let audioTimeRange = try await sourceAudio.load(.timeRange)
                let audioStart = CMTimeMaximum(sourceStart, audioTimeRange.start)
                let audioEnd = CMTimeMinimum(sourceEnd, CMTimeRangeGetEnd(audioTimeRange))
                if CMTimeCompare(audioEnd, audioStart) > 0 {
                    let audioRange = CMTimeRange(start: audioStart, end: audioEnd)
                    let sourceOffset = CMTimeSubtract(audioStart, sourceStart)
                    let destinationStart = CMTimeAdd(cursor, CMTimeMultiplyByFloat64(sourceOffset, multiplier: 1 / speed))
                    audioParameters.setVolume(clip.volume ?? 1, at: destinationStart)
                    try audioTrack.insertTimeRange(audioRange, of: sourceAudio, at: destinationStart)
                    if abs(speed - 1) > 0.001 {
                        let insertedDuration = CMTimeMultiplyByFloat64(audioRange.duration, multiplier: 1 / speed)
                        audioTrack.scaleTimeRange(CMTimeRange(start: destinationStart, duration: audioRange.duration), toDuration: insertedDuration)
                    }
                }
            }

            cursor = CMTimeAdd(cursor, outputDuration)
        }

        var pipAudio: [AVAudioMixInputParameters] = []
        var pipLayers: [(range: CMTimeRange, instruction: AVMutableVideoCompositionLayerInstruction)] = []
        for (index, layer) in (project.videoLayers ?? []).enumerated() {
            let start = CMTime(seconds: max(0, layer.start), preferredTimescale: 600)
            guard start < cursor else { continue }
            let asset = AVURLAsset(url: library.mediaURL(for: layer.clip, projectID: project.id))
            guard let source = try await asset.loadTracks(withMediaType: .video).first,
                  let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw ExportError.cannotCreateTrack
            }
            let available = try await source.load(.timeRange)
            let sourceStart = CMTimeMaximum(available.start, CMTime(seconds: layer.clip.start, preferredTimescale: 600))
            let sourceEnd = CMTimeMinimum(CMTimeRangeGetEnd(available), CMTime(seconds: layer.clip.end, preferredTimescale: 600))
            let speed = min(2, max(0.25, layer.clip.speed))
            let sourceDuration = CMTimeMinimum(sourceEnd - sourceStart, CMTimeMultiplyByFloat64(cursor - start, multiplier: speed))
            guard sourceDuration > .zero else { continue }
            let duration = CMTimeMinimum(cursor - start, CMTimeMultiplyByFloat64(sourceDuration, multiplier: 1 / speed))
            try track.insertTimeRange(CMTimeRange(start: sourceStart, duration: sourceDuration), of: source, at: start)
            if abs(speed - 1) > 0.001 {
                track.scaleTimeRange(CMTimeRange(start: start, duration: sourceDuration), toDuration: duration)
            }
            // PIP 오디오도 독립된 트랙으로 믹스합니다. 새 PIP는 기본 음소거합니다.
            if let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first,
               let volume = layer.clip.volume, volume > 0 {
                let available = try await sourceAudio.load(.timeRange)
                let a = CMTimeMaximum(sourceStart, available.start)
                let b = CMTimeMinimum(sourceStart + sourceDuration, available.end)
                if b > a, let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    let destination = start + CMTimeMultiplyByFloat64(a - sourceStart, multiplier: 1 / speed)
                    try audio.insertTimeRange(CMTimeRange(start: a, end: b), of: sourceAudio, at: destination)
                    if abs(speed - 1) > 0.001 {
                        audio.scaleTimeRange(CMTimeRange(start: destination, duration: b - a), toDuration: CMTimeMultiplyByFloat64(b - a, multiplier: 1 / speed))
                    }
                    let params = AVMutableAudioMixInputParameters(track: audio)
                    params.setVolume(volume, at: destination)
                    pipAudio.append(params)
                }
            }
            let native = try await source.load(.preferredTransform)
            let naturalSize = try await source.load(.naturalSize)
            let bounds = CGRect(origin: .zero, size: naturalSize).applying(native).standardized
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let fitted = layer.fittedSize(in: renderSize, source: bounds.size)
            let scale = fitted.width / bounds.width
            let center = layer.defaultPosition(index: index, in: renderSize, size: fitted)
            let x = center.x * renderSize.width - fitted.width / 2
            let y = center.y * renderSize.height - fitted.height / 2
            let instruction = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            let placement = native
                .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: x, y: y))
            instruction.setTransform(placement, at: start)
            planes[track.trackID] = [FramePlane(track: track.trackID, transform: placement, clip: layer.clip, start: start.seconds, pip: layer)]
            pipLayers.append((CMTimeRange(start: start, duration: duration), instruction))
        }

        if !pipLayers.isEmpty {
            instructions = instructions.flatMap { base -> [AVMutableVideoCompositionInstruction] in
                let start = base.timeRange.start
                let end = CMTimeRangeGetEnd(base.timeRange)
                let edges = ([start, end] + pipLayers.flatMap { [$0.range.start, CMTimeRangeGetEnd($0.range)] })
                    .filter { $0 >= start && $0 <= end }.sorted()
                return zip(edges, edges.dropFirst()).compactMap { from, to in
                    guard from < to else { return nil }
                    let part = AVMutableVideoCompositionInstruction()
                    part.timeRange = CMTimeRange(start: from, end: to)
                    part.backgroundColor = base.backgroundColor
                    part.layerInstructions = pipLayers.reversed()
                        .filter { CMTimeRangeContainsTime($0.range, time: from) }.map(\.instruction) + base.layerInstructions
                    return part
                }
            }
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        // 내보내기에서는 미리보기와 동일한 텍스트/스티커 이미지를 합성합니다.
        let artwork: [FrameArtwork] = includeOverlays ? project.canvasOverlays.compactMap { item in
            let image = OverlayArtwork.image(for: item, size: item.size(in: renderSize))
            guard let cgImage = image.cgImage else { return nil }
            let frames = item.gifFile.map { GIFFrames.load(library.projectFile($0, projectID: project.id)) } ?? []
            return FrameArtwork(overlay: item, image: CIImage(cgImage: cgImage), frames: frames)
        } : []
        let needsEffects = !artwork.isEmpty || !(project.videoLayers ?? []).isEmpty || usableClips.contains { $0.visualEffect != nil || $0.backdrop != nil || $0.tintFilter != nil || $0.transitionOut != nil }
            || (project.videoLayers ?? []).contains { $0.circleMask == true || $0.greenScreen == true || $0.motion != nil }
        if needsEffects {
            videoComposition.customVideoCompositorClass = FrameCompositor.self
            videoComposition.instructions = instructions.map { part in
                FrameInstruction(range: part.timeRange, planes: part.layerInstructions.reversed().compactMap { layer in planes[layer.trackID]?.last(where: { $0.start <= part.timeRange.start.seconds }) }, artwork: artwork, duration: cursor.seconds)
            }
        } else {
            videoComposition.instructions = instructions
        }
        let mix = AVMutableAudioMix()
        var inputs: [AVAudioMixInputParameters] = [audioParameters] + pipAudio
        let musicStart = CMTime(seconds: max(0, project.musicStart ?? 0), preferredTimescale: 600)
        if let filename = project.musicFile, musicStart < cursor {
            let asset = AVURLAsset(url: library.projectFile(filename, projectID: project.id))
            guard let source = try await asset.loadTracks(withMediaType: .audio).first,
                  let musicTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw ExportError.cannotCreateTrack
            }
            let range = try await source.load(.timeRange)
            try musicTrack.insertTimeRange(CMTimeRange(start: range.start, duration: CMTimeMinimum(cursor - musicStart, range.duration)),
                                           of: source, at: musicStart)
            let parameters = AVMutableAudioMixInputParameters(track: musicTrack)
            parameters.setVolume(0.25, at: .zero)
            inputs.append(parameters)
        }
        for cue in project.cues ?? [] {
            let destination = CMTime(seconds: cue.start, preferredTimescale: 600)
            guard destination < cursor else { continue }
            let asset = AVURLAsset(url: library.projectFile(cue.file, projectID: project.id))
            guard let source = try await asset.loadTracks(withMediaType: .audio).first,
                  let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw ExportError.cannotCreateTrack
            }
            let available = try await source.load(.timeRange)
            let start = max(cue.sourceStart, available.start.seconds)
            let delay = (start - cue.sourceStart) / cue.speed
            let length = min(available.end.seconds - start, (cue.length ?? available.duration.seconds) - (start - cue.sourceStart),
                             (cursor.seconds - cue.start - delay) * cue.speed)
            guard length > 0 else { continue }
            let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                    duration: CMTime(seconds: length, preferredTimescale: 600))
            let insertAt = destination + CMTime(seconds: delay, preferredTimescale: 600)
            try track.insertTimeRange(range, of: source, at: insertAt)
            track.scaleTimeRange(CMTimeRange(start: insertAt, duration: range.duration),
                                 toDuration: CMTime(seconds: length / cue.speed, preferredTimescale: 600))
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(cue.volume, at: insertAt)
            inputs.append(parameters)
        }
        mix.inputParameters = inputs
        return CompositionResult(composition: composition, audioMix: mix, videoComposition: videoComposition)
    }

    private static func evenDimension(_ value: CGFloat) -> CGFloat {
        max(2, CGFloat(Int(value.rounded()) & ~1))
    }
}

enum ExportError: LocalizedError {
    case cannotCreateTrack
    case exportFailed
    case unsupportedQuality(String)
    case noClips

    var errorDescription: String? {
        switch self {
        case .cannotCreateTrack: "영상 또는 오디오 트랙을 만들지 못했습니다."
        case .exportFailed: "영상 내보내기에 실패했습니다."
        case .unsupportedQuality(let quality): "이 기기에서 \(quality) MP4 출력을 지원하지 않습니다. 다른 해상도를 선택해 주세요."
        case .noClips: "내보낼 영상 클립이 없습니다."
        }
    }
}

enum CompositionError: LocalizedError {
    case missingMedia(String)
    case noVideoTrack(String)
    case invalidClipRange(String)
    case invalidDimensions(String)

    var errorDescription: String? {
        switch self {
        case .missingMedia(let file): "원본 영상 파일을 찾을 수 없습니다: \(file)"
        case .noVideoTrack(let file): "영상 트랙을 읽을 수 없습니다: \(file)"
        case .invalidClipRange(let file): "클립의 시작/종료 구간이 원본 영상 범위를 벗어났습니다: \(file)"
        case .invalidDimensions(let file): "영상 크기 정보를 읽을 수 없습니다: \(file)"
        }
    }
}

private struct FramePlane {
    let track: CMPersistentTrackID
    let transform: CGAffineTransform
    let clip: EditClip
    let start: Double
    var pip: VideoLayer?
    var backgroundImage: CIImage? = nil
    var incomingTransition: String? = nil
    var outgoingTransition: String? = nil
    var inDuration: Double = 0
    var outDuration: Double = 0
}

private struct FrameArtwork {
    let overlay: CanvasOverlay
    let image: CIImage
    let frames: [(CGImage, Double)]
}

private final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let planes: [FramePlane]
    let artwork: [FrameArtwork]
    let duration: Double
    var enablePostProcessing: Bool { true }
    var containsTweening: Bool { true }
    var passthroughTrackID: CMPersistentTrackID { kCMPersistentTrackID_Invalid }
    var requiredSourceTrackIDs: [NSValue]? { planes.map { NSNumber(value: $0.track) } }
    init(range: CMTimeRange, planes: [FramePlane], artwork: [FrameArtwork], duration: Double) {
        timeRange = range
        self.planes = planes
        self.artwork = artwork
        self.duration = duration
    }
}

@objc(FrameVideoCompositor) private final class FrameCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext(options: [.cacheIntermediates: false])
    var sourcePixelBufferAttributes: [String: Any]? { [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA] }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] { sourcePixelBufferAttributes! }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        autoreleasepool {
            guard let scene = request.videoCompositionInstruction as? FrameInstruction,
                  let buffer = request.renderContext.newPixelBuffer() else {
                request.finish(with: ExportError.cannotCreateTrack)
                return
            }
            let bounds = CGRect(origin: .zero, size: request.renderContext.size)
            let time = request.compositionTime.seconds
            var output = CIImage(color: .black).cropped(to: bounds)
            for plane in scene.planes {
                guard let source = request.sourceFrame(byTrackID: plane.track) else { continue }
                var image = CIImage(cvPixelBuffer: source)
                let sourceBounds = image.extent
                if plane.pip?.greenScreen == true {
                    image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": Self.greenKey])
                }
                let presets = ["warm":"CIPhotoEffectTransfer", "cool":"CIPhotoEffectProcess",
                               "mono":"CIPhotoEffectMono", "noir":"CIPhotoEffectNoir",
                               "fade":"CIPhotoEffectFade", "chrome":"CIPhotoEffectChrome",
                               "instant":"CIPhotoEffectInstant", "tonal":"CIPhotoEffectTonal"]
                if let filter = presets[plane.clip.tintFilter ?? ""] { image = image.applyingFilter(filter) }
                if plane.clip.visualEffect == "noise" || plane.clip.visualEffect == "retro" {
                    let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
                        .transformed(by: CGAffineTransform(translationX: floor(time * 30), y: 0))
                        .cropped(to: sourceBounds).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: 0.12)])
                    image = noise.composited(over: image)
                    if plane.clip.visualEffect == "retro" { image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(2,sourceBounds.width / 320)]).cropped(to: sourceBounds) }
                }
                if plane.clip.visualEffect == "glitch", Int(time * 12) % 5 == 0 {
                    image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
                        .clampedToExtent().transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.015, y: 0)).cropped(to: sourceBounds)
                }
                if plane.clip.visualEffect == "beat" {
                    image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.55 * pow(max(0, cos(time * 4 * .pi)), 6)])
                }
                // 모든 효과는 원본 프레임을 보존하고 미리보기와 출력에서 같은 시점에 계산합니다.
                let localTime = max(0, time - plane.start)
                let effect = plane.clip.visualEffect ?? ""
                switch effect {
                case "mono": image = image.applyingFilter("CIPhotoEffectMono")
                case "noir": image = image.applyingFilter("CIPhotoEffectNoir")
                case "fade": image = image.applyingFilter("CIPhotoEffectFade")
                case "warm": image = image.applyingFilter("CIPhotoEffectTransfer")
                case "cool": image = image.applyingFilter("CIPhotoEffectProcess")
                case "sepia": image = image.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.85])
                case "vignette": image = image.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 1.4, kCIInputRadiusKey: max(sourceBounds.width, sourceBounds.height) * 0.7])
                case "vivid": image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.55, kCIInputContrastKey: 1.1])
                case "dream": image = image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(2, sourceBounds.width * 0.015), kCIInputIntensityKey: 0.55])
                case "bloom": image = image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(2, sourceBounds.width * 0.02), kCIInputIntensityKey: 0.9])
                case "invert": image = image.applyingFilter("CIColorInvert")
                case "poster": image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
                case "mosaic": image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(8, sourceBounds.width / 45)])
                case "blur": image = image.clampedToExtent().applyingGaussianBlur(sigma: max(2, sourceBounds.width / 150))
                case "motion_blur": image = image.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: max(4, sourceBounds.width / 100), kCIInputAngleKey: 0])
                case "crystal": image = image.applyingFilter("CICrystallize", parameters: [kCIInputRadiusKey: max(5, sourceBounds.width / 70)])
                case "comic": image = image.applyingFilter("CIComicEffect")
                case "edges": image = image.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2.5])
                case "flash": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: pow(max(0, cos(localTime * 2 * .pi)), 18) * 2])
                case "flicker": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: sin(localTime * 31) * 0.14 + sin(localTime * 17) * 0.12])
                case "mirror":
                    image = image.transformed(by: CGAffineTransform(translationX: sourceBounds.minX + sourceBounds.maxX, y: 0).scaledBy(x: -1, y: 1))
                case "zoom_in", "zoom_out", "pulse_zoom", "shake":
                    let progress = min(1, localTime / max(0.1, plane.clip.duration))
                    let zoom = effect == "zoom_in" ? 1 + 0.2 * progress : effect == "zoom_out" ? 1.2 - 0.2 * progress : effect == "pulse_zoom" ? 1 + 0.08 * pow(max(0, cos(localTime * 4 * .pi)), 6) : 1.04
                    let dx = effect == "shake" ? sourceBounds.width * 0.012 * sin(localTime * 37) : 0
                    let dy = effect == "shake" ? sourceBounds.height * 0.012 * cos(localTime * 29) : 0
                    image = image.transformed(by: CGAffineTransform(translationX: -sourceBounds.midX, y: -sourceBounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: sourceBounds.midX + dx, y: sourceBounds.midY + dy))
                default: break
                }
                image = image.cropped(to: sourceBounds)
                let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
                let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
                image = image.transformed(by: flipSource.concatenating(plane.transform).concatenating(flipCanvas))
                if let pip = plane.pip {
                    let box = image.extent
                    let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
                    let pos = MotionPoint.position(pip.motion, at: time - pip.start, fallback: normalized)
                    if pip.circleMask == true, let mask = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: box.midX,y: box.midY), "inputRadius0": max(0, min(box.width,box.height)/2-1), "inputRadius1": min(box.width,box.height)/2, "inputColor0": CIColor.white, "inputColor1": CIColor.black])?.outputImage {
                        image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage.empty()]).cropped(to: box)
                    }
                    image = image.transformed(by: CGAffineTransform(translationX: pos.x * bounds.width - box.midX, y: (1-pos.y)*bounds.height-box.midY))
                    if pip.safeOpacity < 1 {
                        let alpha = CGFloat(pip.safeOpacity)
                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
                    }
                } else if plane.clip.backdrop == "image", let background = plane.backgroundImage, background.extent.width > 0, background.extent.height > 0 {
                    let rect = background.extent
                    let factor = max(bounds.width / rect.width, bounds.height / rect.height)
                    output = background.transformed(by: CGAffineTransform(translationX: -rect.midX, y: -rect.midY).scaledThenCentered(factor, bounds)).cropped(to: bounds)
                } else if plane.clip.backdrop == "blur" {
                    let box = image.extent
                    let factor = max(bounds.width/box.width, bounds.height/box.height)
                    output = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
                        .scaledThenCentered(factor, bounds)).clampedToExtent().applyingGaussianBlur(sigma: bounds.width/40).cropped(to: bounds)
                } else if let background = plane.clip.backdrop {
                    let color: CIColor = background == "cream" ? CIColor(red: 1, green: 0.94, blue: 0.79)
                        : background == "blue" ? CIColor(red: 0.28, green: 0.45, blue: 0.74)
                        : background == "pink" ? CIColor(red: 0.94, green: 0.68, blue: 0.74)
                        : background == "black" ? .black : .white
                    output = CIImage(color: color).cropped(to: bounds)
                }
                if plane.pip == nil {
                    let local = max(0, time - plane.start)
                    let remaining = max(0, plane.clip.duration - local)
                    let isIncoming = plane.inDuration > 0 && local < plane.inDuration
                    let isOutgoing = plane.outDuration > 0 && remaining < plane.outDuration
                    let kind = isIncoming ? plane.incomingTransition : (isOutgoing ? plane.outgoingTransition : nil)
                    let progress = isIncoming ? min(1, local / max(0.001, plane.inDuration)) : min(1, remaining / max(0.001, plane.outDuration))
                    if let kind {
                        switch kind {
                        case "fade_black", "fade_white":
                            output = CIImage(color: kind == "fade_white" ? .white : .black).cropped(to: bounds)
                            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
                        case "slide_left", "slide_right":
                            let sign: CGFloat = kind == "slide_left" ? -1 : 1
                            let direction: CGFloat = isIncoming ? -sign : sign
                            image = image.transformed(by: CGAffineTransform(translationX: direction * bounds.width * (1 - progress), y: 0))
                        case "zoom":
                            let zoom = isIncoming ? 0.65 + 0.35 * progress : 1 + 0.35 * (1 - progress)
                            image = image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: bounds.midX, y: bounds.midY))
                            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
                        default: break
                        }
                    }
                }
                if plane.clip.fadeIn == true && plane.pip == nil {
                    let alpha = min(1,max(0,(time-plane.start)/min(0.5,plane.clip.duration)))
                    image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: alpha)])
                }
                output = image.composited(over: output)
            }
            for art in scene.artwork {
                let item = art.overlay
                let interval = item.interval(duration: scene.duration)
                guard time >= interval.lowerBound && time < interval.upperBound else { continue }
                let pos = MotionPoint.position(item.motion, at: time, fallback: CGPoint(x: item.x, y: item.y))
                let sourceImage: CIImage
                if let frame = GIFFrames.frame(art.frames, at: time - interval.lowerBound) {
                    let raw = CIImage(cgImage: frame)
                    let target = item.size(in: bounds.size)
                    let factor = min(target.width / max(1, raw.extent.width), target.height / max(1, raw.extent.height))
                    sourceImage = raw.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
                } else { sourceImage = art.image }
                let animation = OverlayAnimationState.value(for: item, time: time, duration: scene.duration)
                let imageBounds = sourceImage.extent
                var image = sourceImage.transformed(by: CGAffineTransform(translationX: -imageBounds.midX, y: -imageBounds.midY)
                    .concatenating(CGAffineTransform(scaleX: animation.scale, y: animation.scale))
                    .concatenating(CGAffineTransform(rotationAngle: -item.safeRotation * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: (pos.x + animation.x) * bounds.width, y: (1 - pos.y - animation.y) * bounds.height)))
                let opacity = item.safeOpacity * animation.opacity
                if opacity < 1 {
                    image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
                }
                output = image.composited(over: output)
            }
            context.render(output.cropped(to: bounds), to: buffer, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            request.finish(withComposedVideoFrame: buffer)
        }
    }
    private static let greenKey: Data = {
        var values: [Float] = []
        values.reserveCapacity(32 * 32 * 32 * 4)
        for blue in 0..<32 {
            for green in 0..<32 {
                for red in 0..<32 {
                    let r = Float(red)/31, g = Float(green)/31, b = Float(blue)/31
                    let alpha = 1 - min(1, max(0, (g - max(r,b) - 0.05) / 0.23))
                    values.append(contentsOf: [r*alpha, g*alpha, b*alpha, alpha])
                }
            }
        }
        return values.withUnsafeBytes { Data($0) }
    }()
}

private extension CGAffineTransform {
    func scaledThenCentered(_ factor: CGFloat, _ bounds: CGRect) -> CGAffineTransform {
        concatenating(CGAffineTransform(scaleX: factor, y: factor)).concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY))
    }
}
