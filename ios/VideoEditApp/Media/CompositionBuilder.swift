import AVFoundation
import CoreImage
import UIKit

struct CompositionResult {
    let composition: AVMutableComposition
    let audioMix: AVAudioMix
    let videoComposition: AVMutableVideoComposition
}

enum CompositionBuilder {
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

    @MainActor
    static func make(project: EditProject, library: ProjectLibrary, quality: ExportQuality, includeOverlays: Bool = false, frameRate: Int = 30) async throws -> CompositionResult {
        try Task.checkCancellation()
        guard [24, 25, 30, 50, 60].contains(frameRate) else { throw ExportError.unsupportedFrameRate }
        let usableClips = try validatedClips(project.clips)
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
        if let value = CanvasAspectRatio.value(project.canvas) {
            aspectRatio = CGFloat(value)
        } else {
            let rotated = rotatedBounds(size: CGSize(width: sourceWidth, height: sourceHeight), degrees: firstClip.rotationDegrees ?? 0)
            aspectRatio = rotated.width / rotated.height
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
        var linkedOriginalAudio: [AudioCue] = []
        var cursor = CMTime.zero
        var instructions: [AVMutableVideoCompositionInstruction] = []

        for (clipIndex, clip) in usableClips.enumerated() {
            try Task.checkCancellation()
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

            // 회전된 실제 크기를 기준으로 캔버스에 맞춰 잘림을 방지합니다.
            let rotated = rotatedBounds(size: CGSize(width: clipWidth, height: clipHeight), degrees: clip.rotationDegrees ?? 0)
            let fit = min(renderSize.width / rotated.width, renderSize.height / rotated.height)
            let fill = max(renderSize.width / rotated.width, renderSize.height / rotated.height)
            let scale = (clip.canvasFill == true ? fill : fit) * min(3, max(0.3, clip.canvasScale ?? 1))
            let offsetX = (renderSize.width - rotated.width * scale) * (clip.canvasX ?? clip.alignment ?? 0.5)
            let offsetY = (renderSize.height - rotated.height * scale) * (clip.canvasY ?? clip.alignment ?? 0.5)
            let angle = (clip.rotationDegrees ?? 0) * .pi / 180
            let mirror = clip.mirrored == true
                ? CGAffineTransform(scaleX: -1, y: 1).concatenating(CGAffineTransform(translationX: rotated.width, y: 0))
                : .identity
            let transform = preferredTransform
                .concatenating(CGAffineTransform(translationX: -transformedBounds.minX, y: -transformedBounds.minY))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: -rotated.minX, y: -rotated.minY))
                .concatenating(mirror)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))

            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            let previous = clipIndex > 0 ? usableClips[clipIndex - 1] : nil
            let incoming = previous?.transitionTarget == clip.id ? previous?.transitionOut : nil
            let next = clipIndex + 1 < usableClips.count ? usableClips[clipIndex + 1] : nil
            let outgoing = clip.transitionTarget == next?.id ? clip.transitionOut : nil
            let inDuration = incoming == nil ? 0 : min(max(0, previous?.transitionAfter ?? (min(previous?.transitionDuration ?? 0.6, clip.duration, previous?.duration ?? 0) / 2)), clip.duration)
            let outDuration = outgoing == nil ? 0 : min(max(0, clip.transitionBefore ?? (min(clip.transitionDuration ?? 0.6, clip.duration, next?.duration ?? 0) / 2)), clip.duration)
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
            planes[videoTrack.trackID, default: []].append(FramePlane(track: videoTrack.trackID, transform: transform, clip: clip, start: cursor.seconds, backgroundImage: backgroundImage, lut: lut, rgbCurveData: clip.rgbCurves?.cube(), hslData: clip.hslAdjustments?.cube(), incomingTransition: incoming, outgoingTransition: outgoing, inDuration: inDuration, outDuration: outDuration))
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

            if clip.originalAudioDetached != true, let sourceAudio = tracks.first(where: { $0.mediaType == .audio }) {
                if clip.originalAudioSettings != nil {
                    // 편집된 원본 소리는 일반 오디오와 같은 페이드/키프레임 경로로 합성합니다.
                    if let cue = clip.linkedOriginalCue(at: cursor.seconds, laneID: project.id,
                                                        sourceStart: sourceStart.seconds, sourceEnd: sourceEnd.seconds) {
                        linkedOriginalAudio.append(cue)
                    }
                } else {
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
            }

            cursor = CMTimeAdd(cursor, outputDuration)
        }

        var pipAudio: [AVAudioMixInputParameters] = []
        var pipLayers: [(range: CMTimeRange, instruction: AVMutableVideoCompositionLayerInstruction)] = []
        for (index, layer) in (project.videoLayers ?? []).enumerated() {
            try Task.checkCancellation()
            if layer.hidden == true { continue }
            guard layer.start.isFinite, layer.clip.start.isFinite, layer.clip.end.isFinite,
                  layer.clip.speed.isFinite, layer.clip.end > layer.clip.start else {
                throw CompositionError.invalidClipRange(layer.clip.fileName)
            }
            let start = CMTime(seconds: max(0, layer.start), preferredTimescale: 600)
            guard start < cursor else { continue }
            let layerURL = library.mediaURL(for: layer.clip, projectID: project.id)
            guard FileManager.default.fileExists(atPath: layerURL.path) else { throw CompositionError.missingMedia(layer.clip.fileName) }
            let asset = AVURLAsset(url: layerURL)
            guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw CompositionError.noVideoTrack(layer.clip.fileName) }
            guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw ExportError.cannotCreateTrack }
            let available = try await source.load(.timeRange)
            let requestedStart = CMTime(seconds: layer.clip.start, preferredTimescale: 600)
            let requestedEnd = CMTime(seconds: layer.clip.end, preferredTimescale: 600)
            guard requestedStart.seconds >= available.start.seconds - 0.02,
                  requestedEnd.seconds <= available.end.seconds + 0.02 else {
                throw CompositionError.invalidClipRange(layer.clip.fileName)
            }
            let sourceStart = CMTimeMaximum(available.start, requestedStart)
            let sourceEnd = CMTimeMinimum(CMTimeRangeGetEnd(available), requestedEnd)
            let speed = min(2, max(0.25, layer.clip.speed))
            let sourceDuration = CMTimeMinimum(sourceEnd - sourceStart, CMTimeMultiplyByFloat64(cursor - start, multiplier: speed))
            guard sourceDuration > .zero else { throw CompositionError.invalidClipRange(layer.clip.fileName) }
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
            planes[track.trackID] = [FramePlane(track: track.trackID, transform: placement, clip: layer.clip, start: start.seconds, pip: layer, chromaData: layer.greenScreen == true ? layer.chromaCube() : nil, maskImage: LayerMask.make(for: layer))]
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
        videoComposition.frameDuration = CMTime(value: 1, timescale: Int32(frameRate))
        // 내보내기에서는 미리보기와 동일한 텍스트/스티커 이미지를 합성합니다.
        let artwork: [FrameArtwork] = try includeOverlays ? project.canvasOverlays.filter { $0.hidden != true }.map { item in
            if let file = item.fontFile { _ = try ProjectFont.register(library.projectFile(file, projectID: project.id)) }
            let layout = OverlayArtwork.layout(for: item, in: renderSize)
            let image = OverlayArtwork.image(for: item, size: layout.size, fontSize: layout.fontSize)
            guard let cgImage = image.cgImage else { throw ExportError.exportFailed }
            let sourceFrames = item.gifFile.map { GIFFrames.load(library.projectFile($0, projectID: project.id)) } ?? []
            if let name = item.gifFile, sourceFrames.isEmpty { throw CompositionError.missingMedia(name) }
            // 가져온 이미지/GIF도 동일한 스티커 렌더러로 스타일을 적용합니다.
            let limit = CGFloat(GIFFrames.maximumPixelSize(frameCount: sourceFrames.count))
            let edge = min(limit, max(1, min(layout.size.width, layout.size.height)))
            let frames: [(CGImage, Double)] = sourceFrames.compactMap { frame, delay in
                let styled = OverlayArtwork.image(for: item, size: CGSize(width: edge, height: edge), importedFrame: frame)
                guard let image = styled.cgImage else { return nil }
                return (image, delay)
            }
            if let name = item.gifFile, frames.count != sourceFrames.count { throw CompositionError.missingMedia(name) }
            return FrameArtwork(overlay: item, image: CIImage(cgImage: cgImage), frames: frames)
        } : []
        let needsEffects = !artwork.isEmpty || !(project.videoLayers ?? []).isEmpty || usableClips.contains { $0.visualEffect != nil || $0.additionalEffects?.isEmpty == false || $0.backdrop != nil || $0.tintFilter != nil || $0.lutFile != nil || $0.rgbCurves != nil || $0.hslAdjustments != nil || $0.transitionOut != nil || $0.brightness != nil || $0.contrast != nil || $0.saturation != nil || $0.exposure != nil || $0.warmth != nil || $0.hue != nil || $0.sharpness != nil || $0.vignetteAmount != nil || $0.highlights != nil || $0.shadows != nil }
            || (project.videoLayers ?? []).contains { $0.circleMask == true || $0.greenScreen == true || $0.motion != nil }
        if needsEffects {
            videoComposition.customVideoCompositorClass = FrameCompositor.self
            videoComposition.instructions = try instructions.map { part in
                let start = part.timeRange.start.seconds
                let active = part.layerInstructions.reversed().compactMap { layer in
                    planes[layer.trackID]?.last(where: { $0.start <= start + 0.0000001 })
                }
                // 커스텀 합성은 원본 영상 트랙이 반드시 있어야 합니다.
                guard active.contains(where: { $0.pip == nil }) else {
                    throw CompositionError.missingCompositionFrame(start)
                }
                return FrameInstruction(range: part.timeRange, planes: active, artwork: artwork, duration: cursor.seconds)
            }
        } else {
            videoComposition.instructions = instructions
        }
        let mix = AVMutableAudioMix()
        var inputs: [AVAudioMixInputParameters] = [audioParameters] + pipAudio
        let musicStart = CMTime(seconds: max(0, project.musicStart ?? 0), preferredTimescale: 600)
        if let filename = project.musicFile, musicStart < cursor {
            let url = library.projectFile(filename, projectID: project.id)
            guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(filename) }
            let asset = AVURLAsset(url: url)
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
        var voiceRanges: [Range<Double>] = []
        if (project.cues ?? []).contains(where: { $0.duckUnderVoice == true && $0.muted != true }) {
            for voice in project.cues ?? [] where (voice.kind == "voice" || (voice.kind == nil && voice.label == "내레이션")) && voice.muted != true {
                guard voice.start.isFinite, voice.sourceStart.isFinite, voice.speed.isFinite, voice.speed > 0 else { continue }
                let url = library.projectFile(voice.file, projectID: project.id)
                guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(voice.file) }
                let asset = AVURLAsset(url: url)
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else { continue }
                let available = try await track.load(.timeRange)
                let from = max(voice.sourceStart, available.start.seconds)
                let delay = max(0, from - voice.sourceStart) / voice.speed
                let length = min(available.end.seconds - from, (voice.length ?? available.duration.seconds) - (from - voice.sourceStart))
                let start = voice.start + delay
                let end = min(cursor.seconds, start + max(0, length) / voice.speed)
                if start.isFinite, end.isFinite, end > start { voiceRanges.append(start..<end) }
            }
        }
        for cue in linkedOriginalAudio + (project.cues ?? []) {
            try Task.checkCancellation()
            if cue.muted == true { continue }
            guard cue.start.isFinite, cue.sourceStart.isFinite, cue.speed.isFinite, cue.speed > 0,
                  cue.length?.isFinite != false, cue.start >= 0, cue.sourceStart >= 0 else {
                throw CompositionError.invalidAudioRange(cue.label)
            }
            let destination = CMTime(seconds: cue.start, preferredTimescale: 600)
            guard destination < cursor else { continue }
            let url = library.projectFile(cue.file, projectID: project.id)
            guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(cue.file) }
            let asset = AVURLAsset(url: url)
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
            let outputLength = length / cue.speed
            let (fadeIn, fadeOut) = cue.fadeDurations(for: outputLength)
            let pointTimes = (cue.volumePoints ?? []).map { ($0.sourceTime - start) / cue.speed }.filter { $0.isFinite && $0 > 0 && $0 < outputLength }
            let duckTimes: [Double] = cue.duckUnderVoice == true ? voiceRanges.flatMap { voice in
                [voice.lowerBound - 0.2, voice.lowerBound, voice.upperBound, voice.upperBound + 0.3].map { $0 - insertAt.seconds }
            } : []
            let ticks = Set(([0, outputLength, fadeIn, outputLength - fadeOut] + pointTimes + duckTimes)
                .filter { $0.isFinite && $0 >= 0 && $0 <= outputLength }
                .map { CMTime(seconds: $0, preferredTimescale: 600).value }).sorted()
            func gain(_ seconds: Double) -> Float {
                let incoming = fadeIn > 0 ? min(1, max(0, seconds / fadeIn)) : 1
                let outgoing = fadeOut > 0 ? min(1, max(0, (outputLength - seconds) / fadeOut)) : 1
                let absoluteTime = insertAt.seconds + seconds
                let duck = cue.duckUnderVoice == true ? voiceRanges.reduce(1.0) { current, voice in
                    let level: Double
                    if absoluteTime >= voice.lowerBound && absoluteTime <= voice.upperBound { level = 0.25 }
                    else if absoluteTime >= voice.lowerBound - 0.2 && absoluteTime < voice.lowerBound { level = 1 - 0.75 * (absoluteTime - (voice.lowerBound - 0.2)) / 0.2 }
                    else if absoluteTime > voice.upperBound && absoluteTime <= voice.upperBound + 0.3 { level = 0.25 + 0.75 * (absoluteTime - voice.upperBound) / 0.3 }
                    else { level = 1 }
                    return min(current, level)
                } : 1
                return min(1, max(0, cue.volume)) * Float(cue.volumeMultiplier(at: start + seconds * cue.speed) * incoming * outgoing * duck)
            }
            if ticks.count < 2 { parameters.setVolume(gain(0), at: insertAt) }
            for (first, last) in zip(ticks, ticks.dropFirst()) where last > first {
                let begin = CMTime(value: first, timescale: 600)
                parameters.setVolumeRamp(fromStartVolume: gain(begin.seconds), toEndVolume: gain(CMTime(value: last, timescale: 600).seconds),
                                         timeRange: CMTimeRange(start: insertAt + begin, duration: CMTime(value: last - first, timescale: 600)))
            }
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
    case unsupportedFrameRate
    case outputSettingsMismatch

    var errorDescription: String? {
        switch self {
        case .cannotCreateTrack: "영상 또는 오디오 트랙을 만들지 못했습니다."
        case .exportFailed: "영상 내보내기에 실패했습니다."
        case .unsupportedQuality(let quality): "이 기기에서 \(quality) MP4 출력을 지원하지 않습니다. 다른 해상도를 선택해 주세요."
        case .noClips: "내보낼 영상 클립이 없습니다."
        case .unsupportedFrameRate: "지원하지 않는 프레임 속도입니다."
        case .outputSettingsMismatch: "선택한 해상도 또는 프레임 속도로 출력할 수 없습니다. 다른 설정으로 다시 시도해 주세요."
        }
    }
}

enum CompositionError: LocalizedError {
    case missingMedia(String)
    case noVideoTrack(String)
    case invalidClipRange(String)
    case invalidDimensions(String)
    case invalidAudioRange(String)
    case missingCompositionFrame(Double)

    var errorDescription: String? {
        switch self {
        case .missingMedia(let file): "원본 영상 파일을 찾을 수 없습니다: \(file)"
        case .noVideoTrack(let file): "영상 트랙을 읽을 수 없습니다: \(file)"
        case .invalidClipRange(let file): "클립의 시작/종료 구간이 원본 영상 범위를 벗어났습니다: \(file)"
        case .invalidDimensions(let file): "영상 크기 정보를 읽을 수 없습니다: \(file)"
        case .invalidAudioRange(let label): "오디오 구간을 읽을 수 없습니다: \(label)"
        case .missingCompositionFrame(let time): "효과 합성에 필요한 원본 영상 프레임을 읽지 못했습니다 (\(String(format: "%.2f", time))초)."
        }
    }
}

private enum LayerMask {
    static func make(for layer: VideoLayer) -> CIImage? {
        guard let shape = layer.maskShape ?? (layer.circleMask == true ? "circle" : nil), shape != "none" else { return nil }
        let dimension = 256
        guard let context = CGContext(data: nil, width: dimension, height: dimension, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
        context.setFillColor(gray: 0, alpha: 1); context.fill(rect)
        context.setFillColor(gray: 1, alpha: 1)
        let scale = min(1, max(0.1, layer.maskScale ?? 1))
        let centerX = min(1, max(0, layer.maskX ?? 0.5)) * Double(dimension)
        let centerY = (1 - min(1, max(0, layer.maskY ?? 0.5))) * Double(dimension)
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
        default: return nil
        }
        guard let cg = context.makeImage() else { return nil }
        var image = CIImage(cgImage: cg)
        let feather = min(0.2, max(0, layer.maskFeather ?? 0)) * Double(dimension)
        if feather > 0 { image = image.clampedToExtent().applyingGaussianBlur(sigma: feather).cropped(to: rect) }
        if layer.maskInverted == true { image = image.applyingFilter("CIColorInvert").cropped(to: rect) }
        return image
    }
}

private struct FramePlane {
    let track: CMPersistentTrackID
    let transform: CGAffineTransform
    let clip: EditClip
    let start: Double
    var pip: VideoLayer?
    var chromaData: Data? = nil
    var maskImage: CIImage? = nil
    var backgroundImage: CIImage? = nil
    var lut: CubeLUT? = nil
    var rgbCurveData: Data? = nil
    var hslData: Data? = nil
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
    // Core Image는 BGRA뿐 아니라 카메라의 네이티브 YUV 프레임도 직접 입력받을 수 있습니다.
    var sourcePixelBufferAttributes: [String: Any]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [
            NSNumber(value: kCVPixelFormatType_32BGRA),
            NSNumber(value: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            NSNumber(value: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        ], kCVPixelBufferMetalCompatibilityKey as String: true,
           kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] {
        [kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA),
         kCVPixelBufferMetalCompatibilityKey as String: true,
         kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
    }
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
            // 프레임을 받지 못한 상태를 정상적인 검은 화면으로 반환하지 않습니다.
            guard let main = scene.planes.first(where: { $0.pip == nil }),
                  let mainFrame = request.sourceFrame(byTrackID: main.track) else {
                request.finish(with: CompositionError.missingCompositionFrame(time))
                return
            }
            var output = CIImage(color: .black).cropped(to: bounds)
            for plane in scene.planes {
                guard let source = plane.track == main.track ? mainFrame : request.sourceFrame(byTrackID: plane.track) else { continue }
                var image = CIImage(cvPixelBuffer: source)
                let sourceBounds = image.extent
                if let cube = plane.chromaData {
                    image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube])
                }
                let presets = ["warm":"CIPhotoEffectTransfer", "cool":"CIPhotoEffectProcess",
                               "mono":"CIPhotoEffectMono", "noir":"CIPhotoEffectNoir",
                               "fade":"CIPhotoEffectFade", "chrome":"CIPhotoEffectChrome",
                               "instant":"CIPhotoEffectInstant", "tonal":"CIPhotoEffectTonal"]
                if let filter = presets[plane.clip.tintFilter ?? ""] {
                    let filtered = image.applyingFilter(filter).cropped(to: sourceBounds)
                    let amount = min(1, max(0, plane.clip.filterIntensity ?? 1))
                    image = amount < 1 ? image.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: filtered, kCIInputTimeKey: amount]) : filtered
                }
                if let lut = plane.lut {
                    let filtered = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": lut.dimension, "inputCubeData": lut.data]).cropped(to: sourceBounds)
                    let amount = min(1, max(0, plane.clip.lutIntensity ?? 1))
                    image = amount < 1 ? image.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: filtered, kCIInputTimeKey: amount]) : filtered
                }
                if let cube = plane.hslData {
                    image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube]).cropped(to: sourceBounds)
                }
                if let cube = plane.rgbCurveData {
                    image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube]).cropped(to: sourceBounds)
                }
                if plane.clip.brightness != nil || plane.clip.contrast != nil || plane.clip.saturation != nil {
                    image = image.applyingFilter("CIColorControls", parameters: [
                        kCIInputBrightnessKey: min(0.5, max(-0.5, plane.clip.brightness ?? 0)),
                        kCIInputContrastKey: min(2, max(0, plane.clip.contrast ?? 1)),
                        kCIInputSaturationKey: min(2, max(0, plane.clip.saturation ?? 1))
                    ])
                }
                if let value = plane.clip.exposure {
                    image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: min(2, max(-2, value))])
                }
                if let value = plane.clip.warmth {
                    image = image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6500 + min(1, max(-1, value)) * 2500, y: 0)])
                }
                if let value = plane.clip.hue {
                    image = image.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: min(1, max(-1, value)) * Double.pi])
                }
                if plane.clip.highlights != nil || plane.clip.shadows != nil {
                    image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                        "inputHighlightAmount": min(1, max(0, plane.clip.highlights ?? 1)),
                        "inputShadowAmount": min(1, max(0, plane.clip.shadows ?? 0))
                    ])
                }
                if let value = plane.clip.sharpness {
                    image = image.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: min(2, max(0, value))])
                }
                if let value = plane.clip.vignetteAmount {
                    image = image.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: min(2, max(0, value)), kCIInputRadiusKey: max(sourceBounds.width, sourceBounds.height) * 0.7])
                }
                let localTime = max(0, time - plane.start)
                for activeEffect in plane.clip.allEffects {
                let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
                let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
                let originalImage = image
                let intensity = min(1, max(0, activeEffect.intensity))
                let effectTime = max(0, localTime - effectStart)
                if localTime >= effectStart && localTime < effectEnd && intensity > 0 {
                if activeEffect.kind == "noise" || activeEffect.kind == "retro" || activeEffect.kind == "vhs" {
                    let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
                        .transformed(by: CGAffineTransform(translationX: floor(time * 30), y: 0))
                        .cropped(to: sourceBounds).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: 0.12)])
                    image = noise.composited(over: image)
                    if activeEffect.kind == "vhs" {
                        let stripes = CIFilter(name: "CIStripesGenerator", parameters: ["inputCenter": CIVector(x: 0, y: floor(time * 4)), "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.12), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputWidth": 2, "inputSharpness": 1])?.outputImage
                        if let stripes { image = stripes.cropped(to: sourceBounds).composited(over: image) }
                    }
                    if activeEffect.kind == "retro" { image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(2,sourceBounds.width / 320)]).cropped(to: sourceBounds) }
                }
                if activeEffect.kind == "glitch", Int(time * 12) % 5 == 0 {
                    image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
                        .clampedToExtent().transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.015, y: 0)).cropped(to: sourceBounds)
                }
                if activeEffect.kind == "beat" {
                    image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.55 * pow(max(0, cos(time * 4 * .pi)), 6)])
                }
                // 모든 효과는 원본 프레임을 보존하고 미리보기와 출력에서 같은 시점에 계산합니다.
                let effect = activeEffect.kind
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
                case "rgb_split":
                    let red = image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                        .transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.012, y: 0)).cropped(to: sourceBounds)
                    let cyan = image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0)])
                    image = red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: cyan])
                case "swirl": image = image.applyingFilter("CITwirlDistortion", parameters: [kCIInputCenterKey: CIVector(x: sourceBounds.midX, y: sourceBounds.midY), kCIInputRadiusKey: min(sourceBounds.width, sourceBounds.height) * 0.45, kCIInputAngleKey: sin(effectTime * 2) * 2])
                case "crystal": image = image.applyingFilter("CICrystallize", parameters: [kCIInputRadiusKey: max(5, sourceBounds.width / 70)])
                case "comic": image = image.applyingFilter("CIComicEffect")
                case "edges": image = image.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2.5])
                case "flash": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: pow(max(0, cos(effectTime * 2 * .pi)), 18) * 2])
                case "flicker": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: sin(effectTime * 31) * 0.14 + sin(effectTime * 17) * 0.12])
                case "mirror":
                    image = image.transformed(by: CGAffineTransform(translationX: sourceBounds.minX + sourceBounds.maxX, y: 0).scaledBy(x: -1, y: 1))
                case "zoom_in", "zoom_out", "pulse_zoom", "shake":
                    let progress = min(1, effectTime / max(0.1, effectEnd - effectStart))
                    let zoom = effect == "zoom_in" ? 1 + 0.2 * progress : effect == "zoom_out" ? 1.2 - 0.2 * progress : effect == "pulse_zoom" ? 1 + 0.08 * pow(max(0, cos(effectTime * 4 * .pi)), 6) : 1.04
                    let dx = effect == "shake" ? sourceBounds.width * 0.012 * sin(effectTime * 37) : 0
                    let dy = effect == "shake" ? sourceBounds.height * 0.012 * cos(effectTime * 29) : 0
                    image = image.transformed(by: CGAffineTransform(translationX: -sourceBounds.midX, y: -sourceBounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: sourceBounds.midX + dx, y: sourceBounds.midY + dy))
                default: break
                }
                // 블러/이동 효과는 무한 또는 확대된 extent를 만들 수 있어 다음 효과 전에 원래 프레임으로 제한합니다.
                let effected = image.cropped(to: sourceBounds)
                if effected.extent.isEmpty || effected.extent.isNull {
                    image = originalImage
                } else if intensity < 1 {
                    image = originalImage.applyingFilter("CIDissolveTransition", parameters: [
                        kCIInputTargetImageKey: effected, kCIInputTimeKey: intensity
                    ]).cropped(to: sourceBounds)
                } else {
                    image = effected
                }
                }
                }
                image = image.cropped(to: sourceBounds)
                let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
                let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
                image = image.transformed(by: flipSource.concatenating(plane.transform).concatenating(flipCanvas))
                if let pip = plane.pip {
                    let box = image.extent
                    let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
                    let pos = MotionPoint.position(pip.motion, at: time - pip.start, fallback: normalized)
                    if let sourceMask = plane.maskImage, box.width > 0, box.height > 0 {
                        let maskBox: CGRect
                        if pip.maskShape == nil && pip.circleMask == true {
                            let side = min(box.width, box.height)
                            maskBox = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
                        } else { maskBox = box }
                        let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: maskBox.width / sourceMask.extent.width, y: maskBox.height / sourceMask.extent.height)
                            .concatenating(CGAffineTransform(translationX: maskBox.minX, y: maskBox.minY)))
                        image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage.empty()]).cropped(to: box)
                    }
                    let angle = -pip.rotation(at: time) * .pi / 180
                    let scale = pip.scale(at: time) / pip.safeScale
                    image = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                        .concatenating(CGAffineTransform(rotationAngle: angle))
                        .concatenating(CGAffineTransform(translationX: pos.x * bounds.width, y: (1-pos.y) * bounds.height)))
                    if pip.opacity(at: time) < 1 {
                        let alpha = CGFloat(pip.opacity(at: time))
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
                } else if let background = plane.clip.backdrop, background.hasPrefix("gradient_") {
                    let colors: (CIColor, CIColor)
                    switch background {
                    case "gradient_sunset": colors = (CIColor(red: 1, green: 0.48, blue: 0.36), CIColor(red: 0.52, green: 0.26, blue: 0.68))
                    case "gradient_ocean": colors = (CIColor(red: 0.16, green: 0.38, blue: 0.68), CIColor(red: 0.25, green: 0.75, blue: 0.72))
                    case "gradient_mint": colors = (CIColor(red: 0.63, green: 0.87, blue: 0.76), CIColor(red: 0.35, green: 0.59, blue: 0.76))
                    default: colors = (CIColor(red: 0.75, green: 0.68, blue: 0.95), CIColor(red: 0.97, green: 0.77, blue: 0.85))
                    }
                    output = CIFilter(name: "CILinearGradient", parameters: [
                        "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: bounds.width, y: bounds.height),
                        "inputColor0": colors.0, "inputColor1": colors.1
                    ])?.outputImage?.cropped(to: bounds) ?? output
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
                        case "slide_up", "slide_down":
                            let sign: CGFloat = kind == "slide_up" ? 1 : -1
                            let direction: CGFloat = isIncoming ? -sign : sign
                            image = image.transformed(by: CGAffineTransform(translationX: 0, y: direction * bounds.height * (1 - progress)))
                        case "blur":
                            image = image.clampedToExtent().applyingGaussianBlur(sigma: bounds.width * 0.035 * (1 - progress)).cropped(to: bounds)
                            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
                        case "spin":
                            let angle = (isIncoming ? -1.0 : 1.0) * (1 - progress) * Double.pi / 2
                            image = image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY).rotated(by: angle).translatedBy(x: bounds.midX, y: bounds.midY))
                            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
                        case "wipe":
                            let visibleWidth = bounds.width * progress
                            let x = isIncoming ? bounds.minX : bounds.maxX - visibleWidth
                            image = image.cropped(to: CGRect(x: x, y: bounds.minY, width: visibleWidth, height: bounds.height))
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
                let blendFilters = ["multiply": "CIMultiplyBlendMode", "screen": "CIScreenBlendMode",
                                    "overlay": "CIOverlayBlendMode", "softLight": "CISoftLightBlendMode",
                                    "darken": "CIDarkenBlendMode", "lighten": "CILightenBlendMode"]
                if let mode = plane.pip?.blendMode, let filter = blendFilters[mode] {
                    output = image.applyingFilter(filter, parameters: [kCIInputBackgroundImageKey: output]).cropped(to: bounds)
                } else {
                    output = image.composited(over: output)
                }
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
                    .concatenating(CGAffineTransform(scaleX: animation.scale * item.scale(at: time) / item.safeScale, y: animation.scale * item.scale(at: time) / item.safeScale))
                    .concatenating(CGAffineTransform(rotationAngle: -(item.rotation(at: time) + animation.rotation) * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: (pos.x + animation.x) * bounds.width, y: (1 - pos.y - animation.y) * bounds.height)))
                let opacity = item.opacity(at: time) * animation.opacity
                if opacity < 1 {
                    image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
                }
                output = image.composited(over: output)
            }
            context.render(output.cropped(to: bounds), to: buffer, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            request.finish(withComposedVideoFrame: buffer)
        }
    }

}

private extension CGAffineTransform {
    func scaledThenCentered(_ factor: CGFloat, _ bounds: CGRect) -> CGAffineTransform {
        concatenating(CGAffineTransform(scaleX: factor, y: factor)).concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY))
    }
}
