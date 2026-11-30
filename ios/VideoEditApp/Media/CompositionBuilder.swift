import AVFoundation
import CoreImage
import UIKit

struct CompositionResult {
    let composition: AVMutableComposition
    let audioMix: AVAudioMix
    let videoComposition: AVMutableVideoComposition
}

enum CompositionBuilder {
    // 영상 전환용 보조 트랙은 원래 비디오/오디오 트랙에 손대지 않습니다.
    // 잘라낸 미디어를 노출하지 않도록 상대 클립의 첫/마지막 프레임을 해당 구간에 유지합니다.
    @MainActor
    private static func makeTransitionSpans(composition: AVMutableComposition, media: [TransitionTrackMedia],
                                           timings: [TransitionTiming?]) async throws -> [FrameTransition] {
        guard timings.contains(where: { ($0?.duration ?? 0) > 0.001 }) else { return [] }
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportError.cannotCreateTrack
        }
        var result: [FrameTransition] = []
        var previousEnd = CMTime.zero
        for (index, timing) in timings.enumerated() {
            try Task.checkCancellation()
            guard let timing, index+1 < media.count else { continue }
            let left = media[index], right = media[index+1], cut = right.range.start
            let from = CMTimeMaximum(previousEnd, CMTimeMaximum(left.range.start, cut - CMTime(seconds: timing.before, preferredTimescale: 600)))
            let to = CMTimeMinimum(right.range.end, cut + CMTime(seconds: timing.after, preferredTimescale: 600))
            let hasBefore = from < cut, hasAfter = cut < to
            if hasBefore {
                let range = CMTimeRange(start: from, end: cut)
                let other = try await heldTransitionPlane(right, at: range, first: true, track: track)
                result.append(FrameTransition(range: range, other: other, kind: timing.kind,
                                              primaryIsIncoming: false, progressFrom: 0, progressTo: hasAfter ? 0.5 : 1))
            }
            if hasAfter {
                let range = CMTimeRange(start: cut, end: to)
                let other = try await heldTransitionPlane(left, at: range, first: false, track: track)
                result.append(FrameTransition(range: range, other: other, kind: timing.kind,
                                              primaryIsIncoming: true, progressFrom: hasBefore ? 0.5 : 0, progressTo: 1))
            }
            if hasBefore || hasAfter { previousEnd = to }
        }
        return result
    }

    @MainActor
    private static func heldTransitionPlane(_ media: TransitionTrackMedia, at range: CMTimeRange, first: Bool,
                                            track: AVMutableCompositionTrack) async throws -> FramePlane {
        let base = media.plane
        let frame = (try? await media.source.load(.minFrameDuration)) ?? CMTime(value: 1, timescale: 30)
        let nativeFrame = frame.seconds.isFinite && frame.seconds > 0 ? frame : CMTime(value: 1, timescale: 30)
        let amount = CMTimeMinimum(base.sourceRange.duration, nativeFrame)
        let start = first ? base.sourceRange.start : base.sourceRange.end - amount
        let source = CMTimeRange(start: start, duration: amount)
        try track.insertTimeRange(source, of: media.source, at: range.start)
        track.scaleTimeRange(CMTimeRange(start: range.start, duration: amount), toDuration: range.duration)
        return FramePlane(track: track.trackID, transform: base.transform, clip: base.clip, start: range.start.seconds,
                          sourceURL: base.sourceURL, sourceRange: source, sourceSize: base.sourceSize,
                          chromaData: base.chromaData, maskImage: base.maskImage,
                          cropPlacement: base.cropPlacement, backgroundImage: base.backgroundImage, lut: base.lut, rgbCurveData: base.rgbCurveData, hslData: base.hslData,
                          sourcePlaybackRate: amount.seconds / max(0.001, range.duration.seconds),
                          effectLocalTime: first ? 0 : max(0, base.clip.duration - 1.0/600))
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
    static func make(project: EditProject, library: ProjectLibrary, quality: ExportQuality, includeOverlays: Bool = false, frameRate: Int = 30, forceCustomVideoComposition: Bool = false) async throws -> CompositionResult {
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
        guard let primaryVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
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

        let audioParameters = AVMutableAudioMixInputParameters(track: audioTrack)
        var planes: [CMPersistentTrackID: [FramePlane]] = [:]
        var transitionMedia: [TransitionTrackMedia] = []
        var linkedOriginalAudio: [AudioCue] = []
        var cursor = CMTime.zero
        var instructions: [AVMutableVideoCompositionInstruction] = []

        for (index, clip) in usableClips.enumerated() {
            try Task.checkCancellation()
            let videoTrack = index.isMultiple(of: 2) ? primaryVideoTrack : (secondaryVideoTrack ?? primaryVideoTrack)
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

            let speed = min(10, max(0.25, clip.speed))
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
            let cropPlacement: CGRect? = crop == nil ? nil : placement
            let rgbCurveData: Data? = clip.rgbCurves?.cube()
            let hslData: Data? = clip.hslAdjustments?.cube()
            let plane = FramePlane(track: videoTrack.trackID, transform: transform, clip: clip,
                                   start: cursor.seconds, sourceURL: url, sourceRange: sourceRange, sourceSize: naturalSize,
                                   chromaData: chromaData, maskImage: maskImage, cropPlacement: cropPlacement,
                                   backgroundImage: backgroundImage, lut: lut, rgbCurveData: rgbCurveData, hslData: hslData)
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

        let transitionSpans = try await makeTransitionSpans(composition: composition, media: transitionMedia,
                                                              timings: TransitionTiming.resolved(usableClips))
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
            let speed = min(10, max(0.25, layer.clip.speed))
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
            let sourceRange = CMTimeRange(start: sourceStart, duration: sourceDuration)
            let chromaData: Data? = layer.clip.advancedChroma?.cube() ?? (layer.greenScreen == true ? layer.chromaCube() : nil)
            let maskImage: CIImage? = LayerMask.make(for: layer)
            let plane = FramePlane(track: track.trackID, transform: placement, clip: layer.clip,
                                   start: start.seconds, sourceURL: layerURL, sourceRange: sourceRange,
                                   sourceSize: naturalSize, pip: layer, chromaData: chromaData, maskImage: maskImage)
            planes[track.trackID] = [plane]
            pipLayers.append((CMTimeRange(start: start, duration: duration), instruction))
        }

        if !pipLayers.isEmpty {
            instructions = instructions.flatMap { base -> [AVMutableVideoCompositionInstruction] in
                let start = base.timeRange.start
                let end = CMTimeRangeGetEnd(base.timeRange)
                let edges = ([start, end] + pipLayers.flatMap { [$0.range.start, CMTimeRangeGetEnd($0.range)] })
                    .filter { $0 >= start && $0 <= end }.sorted()
                return zip(edges, edges.dropFirst()).compactMap { from, to -> AVMutableVideoCompositionInstruction? in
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
        let artwork: [FrameArtwork]
        if includeOverlays {
            artwork = try makeArtwork(project: project, library: library, renderSize: renderSize)
        } else {
            artwork = []
        }
        let hasMainMotion = usableClips.contains { $0.mainMotion?.isEmpty == false }
        let hasClipEffects = usableClips.contains(where: requiresCustomClipRendering)
        let hasPIP = !(project.videoLayers ?? []).isEmpty
        let needsEffects = !transitionSpans.isEmpty || hasMainMotion || forceCustomVideoComposition
            || !artwork.isEmpty || hasPIP || hasClipEffects
        if needsEffects {
            videoComposition.customVideoCompositorClass = FrameCompositor.self
            videoComposition.instructions = try instructions.flatMap { part -> [FrameInstruction] in
                let range = part.timeRange
                let edges = ([range.start, range.end] + transitionSpans.flatMap { [$0.range.start, $0.range.end] })
                    .filter { $0 >= range.start && $0 <= range.end }.sorted()
                return try zip(edges, edges.dropFirst()).compactMap { from, to -> FrameInstruction? in
                    guard from < to else { return nil }
                    let start = from.seconds
                    let active = part.layerInstructions.reversed().compactMap { layer in
                        planes[layer.trackID]?.last(where: { $0.start <= start + 0.0000001 })
                    }
                    guard active.contains(where: { $0.pip == nil }) else {
                        throw CompositionError.missingCompositionFrame(start)
                    }
                    let transition = transitionSpans.first { CMTimeRangeContainsTime($0.range, time: from) }
                    return FrameInstruction(range: CMTimeRange(start: from, end: to), planes: active,
                                            artwork: artwork, duration: cursor.seconds, transition: transition)
                }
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

    // 큰 옵셔널 비교식을 작은 판정으로 나눠 Swift 컴파일러의 타입 추론 부담을 줄입니다.
    static func requiresCustomClipRendering(_ clip: EditClip) -> Bool {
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
                                    renderSize: CGSize) throws -> [FrameArtwork] {
        var artwork: [FrameArtwork] = []
        for item in project.canvasOverlays where item.hidden != true {
            if let file = item.fontFile {
                _ = try ProjectFont.register(library.projectFile(file, projectID: project.id))
            }
            let layout = OverlayArtwork.layout(for: item, in: renderSize)
            let image = OverlayArtwork.image(for: item, size: layout.size, fontSize: layout.fontSize)
            guard let cgImage = image.cgImage else { throw ExportError.exportFailed }
            let sourceFrames: [(CGImage, Double)]
            if let name = item.gifFile {
                sourceFrames = GIFFrames.load(library.stickerMediaURL(name, projectID: project.id))
                guard !sourceFrames.isEmpty else { throw CompositionError.missingMedia(name) }
            } else {
                sourceFrames = []
            }
            // 가져온 이미지/GIF도 기존 스티커 렌더러로 스타일을 적용합니다.
            let limit = CGFloat(GIFFrames.maximumPixelSize(frameCount: sourceFrames.count))
            let actualEdge = min(layout.size.width, layout.size.height)
            let edge = min(limit, max(1, actualEdge))
            let frameSize = CGSize(width: edge, height: edge)
            var frames: [(CGImage, Double)] = []
            for (frame, delay) in sourceFrames {
                let styled = OverlayArtwork.image(for: item, size: frameSize, importedFrame: frame)
                if let rendered = styled.cgImage { frames.append((rendered, delay)) }
            }
            if let name = item.gifFile, frames.count != sourceFrames.count {
                throw CompositionError.missingMedia(name)
            }
            artwork.append(FrameArtwork(overlay: item, image: CIImage(cgImage: cgImage), frames: frames))
        }
        return artwork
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

private struct FramePlane {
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
}

private struct TransitionTrackMedia {
    let source: AVAssetTrack
    let plane: FramePlane
    let range: CMTimeRange
}

private struct FrameTransition {
    let range: CMTimeRange
    let other: FramePlane
    let kind: String
    let primaryIsIncoming: Bool
    let progressFrom: Double
    let progressTo: Double

    func progress(at time: Double) -> Double {
        let fraction = min(1,max(0,(time-range.start.seconds)/max(0.001,range.duration.seconds)))
        return progressFrom + (progressTo-progressFrom)*fraction
    }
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
    let transition: FrameTransition?
    var allPlanes: [FramePlane] { planes + (transition.map { [$0.other] } ?? []) }
    var requiredSourceTrackIDs: [NSValue]? { allPlanes.map { NSNumber(value: $0.track) } }
    init(range: CMTimeRange, planes: [FramePlane], artwork: [FrameArtwork], duration: Double,
         transition: FrameTransition? = nil) {
        timeRange = range
        self.planes = planes
        self.artwork = artwork
        self.duration = duration
        self.transition = transition
    }
}

// 실제 합성과 샘플 목록에서 같은 두 프레임 전환 함수를 사용합니다.
enum TransitionRenderer {
    static func render(_ kind: String, from a: CIImage, to b: CIImage, bounds: CGRect, progress: Double) -> CIImage {
        guard progress.isFinite, bounds.width > 0, bounds.height > 0 else { return a.cropped(to: bounds) }
        let p = CGFloat(min(1,max(0,progress)))
        if p <= 0 { return a.cropped(to: bounds) }
        if p >= 1 { return b.cropped(to: bounds) }
        let t = p * p * (3 - 2 * p)
        let peak = sin(p * .pi)
        let w = bounds.width, h = bounds.height
        let center = CIVector(x: bounds.midX, y: bounds.midY)

        func solid(_ color: CIColor) -> CIImage { CIImage(color: color).cropped(to: bounds) }
        func maskBlend(_ foreground: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
            foreground.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
            ]).cropped(to: bounds)
        }
        func blend(_ first: CIImage, _ second: CIImage, _ amount: CGFloat) -> CIImage {
            let value = min(1,max(0,amount))
            return maskBlend(second, over: first, mask: solid(CIColor(red: value, green: value, blue: value)))
        }
        func moved(_ image: CIImage, x: CGFloat, y: CGFloat) -> CIImage {
            image.transformed(by: CGAffineTransform(translationX: x, y: y))
        }
        func transformed(_ image: CIImage, scale: CGFloat, angle: CGFloat = 0) -> CIImage {
            image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY)))
        }
        func rectMask(_ rect: CGRect) -> CIImage {
            solid(.white).cropped(to: rect.intersection(bounds)).composited(over: solid(.black)).cropped(to: bounds)
        }
        func reveal(_ rect: CGRect) -> CIImage { maskBlend(b, over: a, mask: rectMask(rect)) }
        func gradientMask(_ point0: CIVector, _ point1: CIVector) -> CIImage? {
            CIFilter(name: "CILinearGradient", parameters: ["inputPoint0":point0,"inputPoint1":point1,
                "inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage?.cropped(to: bounds)
        }
        func effect(_ image: CIImage, _ name: String, _ params: [String: Any]) -> CIImage {
            image.clampedToExtent().applyingFilter(name, parameters: params).cropped(to: bounds)
        }
        func direction(_ id: String) -> CGPoint {
            if id.hasSuffix("diagonal") { return CGPoint(x: -w, y: h) }
            if id.hasSuffix("left") { return CGPoint(x: -w,y: 0) }
            if id.hasSuffix("right") { return CGPoint(x: w,y: 0) }
            if id.hasSuffix("up") { return CGPoint(x: 0,y: h) }
            return CGPoint(x: 0,y: -h)
        }
        if kind.hasPrefix("slide_") || kind.hasPrefix("cover_") || kind.hasPrefix("reveal_") {
            let d = direction(kind)
            let old = moved(a, x: d.x * t, y: d.y * t)
            let new = moved(b, x: -d.x * (1-t), y: -d.y * (1-t))
            if kind.hasPrefix("cover_") { return new.composited(over: a).cropped(to: bounds) }
            if kind.hasPrefix("reveal_") { return old.composited(over: b).cropped(to: bounds) }
            // 대각선 이동의 빈 모서리도 검정 대신 다음 장면으로 채웁니다.
            return new.composited(over: old.composited(over: b)).cropped(to: bounds)
        }
        switch kind {
        case "fade_black", "fade_white", "fade_gray":
            let color: CIColor = kind == "fade_black" ? .black : (kind == "fade_white" ? .white : CIColor(red: 0.5,green: 0.5,blue: 0.5))
            let middle = solid(color)
            return p < 0.5 ? blend(a,middle,p*2) : blend(middle,b,(p-0.5)*2)
        case "flash", "soft_flash", "film_burn":
            let light: CIColor = kind == "film_burn" ? CIColor(red: 1, green: 0.68, blue: 0.28) : .white
            let amount = kind == "flash" ? pow(peak, 10) : (kind == "film_burn" ? pow(peak,3)*0.72 : peak*0.55)
            return blend(blend(a,b,t),solid(light),amount)
        case "wipe": return reveal(CGRect(x: bounds.minX,y: bounds.minY,width: w*t,height: h))
        case "wipe_right": return reveal(CGRect(x: bounds.maxX-w*t,y: bounds.minY,width: w*t,height: h))
        case "wipe_up": return reveal(CGRect(x: bounds.minX,y: bounds.minY,width: w,height: h*t))
        case "wipe_down": return reveal(CGRect(x: bounds.minX,y: bounds.maxY-h*t,width: w,height: h*t))
        case "split_horizontal": return reveal(CGRect(x: bounds.midX-w*t/2,y: bounds.minY,width: w*t,height: h))
        case "split_vertical": return reveal(CGRect(x: bounds.minX,y: bounds.midY-h*t/2,width: w,height: h*t))
        case "box_open": return reveal(CGRect(x: bounds.midX-w*t/2,y: bounds.midY-h*t/2,width: w*t,height: h*t))
        case "wipe_soft", "wipe_diagonal":
            let soft = max(1, w * (kind == "wipe_soft" ? 0.14 : 0.014))
            let diagonal: CGFloat = kind == "wipe_diagonal" ? 1 : 0
            let span = w + h * diagonal
            let edge = bounds.minX + t * (span + soft) - soft/2
            let start = CIVector(x: edge-soft/2,y: bounds.minY)
            let end = CIVector(x: edge+soft/2,y: bounds.minY + soft*diagonal)
            if let mask = gradientMask(start,end) { return maskBlend(b,over:a,mask:mask) }
            return blend(a,b,t)
        case "iris_open","iris_close":
            let radius = hypot(w,h)/2
            let r = max(0, radius * (kind == "iris_open" ? t : 1-t))
            let edge = max(1, min(w,h)/100)
            let first: CIColor = kind == "iris_open" ? .white : .black
            let last: CIColor = kind == "iris_open" ? .black : .white
            if let mask = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter":center,"inputRadius0":max(0,r-edge),"inputRadius1":r+edge,
                "inputColor0":first,"inputColor1":last])?.outputImage {
                return maskBlend(b,over:a,mask:mask.cropped(to:bounds))
            }
            return blend(a,b,t)
        case "diamond":
            let side = (w+h) / sqrt(2) * t
            let square = CIImage(color: .white).cropped(to: CGRect(x: -side/2,y: -side/2,width: side,height: side))
                .transformed(by: CGAffineTransform(rotationAngle: .pi/4).concatenating(CGAffineTransform(translationX: bounds.midX,y: bounds.midY)))
            return maskBlend(b,over:a,mask:square.composited(over:solid(.black)).cropped(to:bounds))
        case "blinds_vertical","blinds_horizontal","checker":
            let columns = kind == "blinds_horizontal" ? 1 : (kind == "checker" ? 6 : 10)
            let rows = kind == "blinds_vertical" ? 1 : (kind == "checker" ? 4 : 10)
            let cellW = w/CGFloat(columns), cellH = h/CGFloat(rows)
            var output = a
            for row in 0..<rows {
                for col in 0..<columns {
                    let x = bounds.minX + CGFloat(col)*cellW, y = bounds.minY + CGFloat(row)*cellH
                    let amount = kind == "checker" ? min(1,max(0,t*1.4 - ((row+col)%2 == 0 ? 0 : 0.4))) : t
                    let rect = CGRect(x: x,y: y,width: cellW*(kind == "blinds_horizontal" ? 1 : amount),
                                      height: cellH*(kind == "blinds_vertical" ? 1 : kind == "checker" ? amount : t))
                    if rect.width > 0, rect.height > 0 { output = b.cropped(to:rect).composited(over:output) }
                }
            }
            return output.cropped(to:bounds)
        case "zoom","zoom_out","zoom_cross","spin","spin_reverse","spin_zoom":
            let base = blend(a,b,t)
            if kind == "zoom" {
                return blend(transformed(a,scale:1+0.35*t).composited(over:base), transformed(b,scale:0.65+0.35*t).composited(over:base),t)
            }
            if kind == "zoom_out" {
                return blend(transformed(a,scale:1-0.28*t).composited(over:base),transformed(b,scale:1+0.55*(1-t)).composited(over:base),t)
            }
            if kind == "zoom_cross" {
                return blend(transformed(a,scale:1+0.8*t).composited(over:base),transformed(b,scale:1+0.8*(1-t)).composited(over:base),t)
            }
            let sign: CGFloat = kind == "spin_reverse" ? -1 : 1
            let angle = kind == "spin_zoom" ? CGFloat.pi : CGFloat.pi/2
            let scale = 1 + 0.6*peak
            let old = transformed(a,scale:scale,angle:sign*angle*t).composited(over:base)
            let new = transformed(b,scale:scale,angle:-sign*angle*(1-t)).composited(over:base)
            return blend(old,new,t)
        case "blur","motion_blur_x","motion_blur_y","pixel","ripple","shake","glitch":
            let base = blend(a,b,t)
            let radius = max(1,min(w,h)*0.075*peak)
            if kind == "blur" { return effect(base,"CIGaussianBlur",[kCIInputRadiusKey:radius]) }
            if kind.hasPrefix("motion_blur") {
                return effect(base,"CIMotionBlur",[kCIInputRadiusKey:radius*1.7,"inputAngle":kind == "motion_blur_x" ? 0.0 : Double.pi/2])
            }
            if kind == "pixel" { return effect(base,"CIPixellate",["inputCenter":center,"inputScale":1+radius]) }
            if kind == "ripple" {
                return effect(base,"CIBumpDistortion",["inputCenter":center,"inputRadius":hypot(w,h)*0.6,"inputScale":0.7*peak])
            }
            let shift = sin(p * .pi * 19)*w*0.045*peak
            let vertical = cos(p * .pi * 15)*h*0.025*peak
            let shaken = moved(transformed(base,scale:1+0.14*peak),x:shift,y:vertical).composited(over:base)
            if kind == "shake" { return shaken.cropped(to:bounds) }
            let red = moved(shaken.applyingFilter("CIColorMatrix",parameters:[
                "inputGVector":CIVector(x:0,y:0,z:0,w:0),"inputBVector":CIVector(x:0,y:0,z:0,w:0)]), x:radius*0.5,y:0)
            let cyan = shaken.applyingFilter("CIColorMatrix",parameters:["inputRVector":CIVector(x:0,y:0,z:0,w:0)])
            let rgb = red.applyingFilter("CIAdditionCompositing",parameters:[kCIInputBackgroundImageKey:cyan]).cropped(to:bounds)
            return blend(shaken,rgb,peak*0.75)
        default: return blend(a,b,t)
        }
    }
}

// 신규 효과는 순수 프레임 함수로 구현합니다. 재생/정지 미리보기/내보내기가 같은 계산을 사용합니다.
enum VideoEffectRenderer {
    // 편집 영상과 라이브러리 샘플이 정확히 같은 효과/강도 계산을 공유합니다.
    static func apply(_ kind: String, image: CIImage, bounds: CGRect, time: Double,
                      duration: Double, intensity: Double = 1, timelineTime: Double? = nil) -> CIImage {
        guard !bounds.isEmpty, !bounds.isInfinite, !bounds.isNull, time.isFinite,
              duration.isFinite, intensity.isFinite, intensity > 0 else { return image }
        let amount = min(1, intensity)
        let effectTime = max(0, time)
        let globalTime = timelineTime.flatMap { $0.isFinite ? $0 : nil } ?? effectTime
        let input = image.cropped(to: bounds)
        let output = renderLegacy(kind, image: input, bounds: bounds, effectTime: effectTime,
                                  duration: duration, timelineTime: globalTime)
            ?? render(kind, image: input, time: effectTime, duration: duration)
        guard let effected = output?.cropped(to: bounds), !effected.extent.isEmpty,
              !effected.extent.isNull else { return input }
        if amount < 1 {
            return input.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: effected, kCIInputTimeKey: amount
            ]).cropped(to: bounds)
        }
        return effected
    }

    // 기존 32개 효과 역시 별도의 미리보기용 유사 효과를 만들지 않고 여기서 렌더링합니다.
    private static func renderLegacy(_ effect: String, image input: CIImage, bounds sourceBounds: CGRect,
                                     effectTime: Double, duration: Double, timelineTime time: Double) -> CIImage? {
        var image = input
        if ["noise", "retro", "vhs"].contains(effect),
           let grain = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let noise = grain
                .transformed(by: CGAffineTransform(translationX: floor(time * 30), y: 0))
                .cropped(to: sourceBounds).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: 0.12)])
            image = noise.composited(over: image)
            if effect == "vhs" {
                let stripes = CIFilter(name: "CIStripesGenerator", parameters: ["inputCenter": CIVector(x: 0, y: floor(time * 4)), "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.12), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputWidth": 2, "inputSharpness": 1])?.outputImage
                if let stripes { image = stripes.cropped(to: sourceBounds).composited(over: image) }
            }
            if effect == "retro" { image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(2,sourceBounds.width / 320)]).cropped(to: sourceBounds) }
        }
        if effect == "glitch", Int(time * 12) % 5 == 0 {
            image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
                .clampedToExtent().transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.015, y: 0)).cropped(to: sourceBounds)
        }
        if effect == "beat" {
            image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.55 * pow(max(0, cos(time * 4 * .pi)), 6)])
        }
        // 모든 효과는 원본 프레임을 보존하고 미리보기와 출력에서 같은 시점에 계산합니다.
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
            let progress = min(1, effectTime / max(0.1, duration))
            let zoom = effect == "zoom_in" ? 1 + 0.2 * progress : effect == "zoom_out" ? 1.2 - 0.2 * progress : effect == "pulse_zoom" ? 1 + 0.08 * pow(max(0, cos(effectTime * 4 * .pi)), 6) : 1.04
            let dx = effect == "shake" ? sourceBounds.width * 0.012 * sin(effectTime * 37) : 0
            let dy = effect == "shake" ? sourceBounds.height * 0.012 * cos(effectTime * 29) : 0
            image = image.transformed(by: CGAffineTransform(translationX: -sourceBounds.midX, y: -sourceBounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: sourceBounds.midX + dx, y: sourceBounds.midY + dy))
        case "noise", "retro", "vhs", "glitch", "beat": break
        default: return nil
        }
        return image.cropped(to: sourceBounds)
    }

    static func render(_ kind: String, image: CIImage, time: Double, duration: Double) -> CIImage? {
        let bounds = image.extent
        guard !bounds.isEmpty, !bounds.isInfinite, !bounds.isNull, time.isFinite, duration.isFinite else { return nil }
        let frame = EffectFrame(image: image, time: CGFloat(max(0, time)))
        guard let output = frame.render(kind, duration: CGFloat(max(0.05, duration))) else { return nil }
        // 아트/타일/워프 필터가 일부 투명 픽셀을 만들더라도 원본 프레임으로 메웁니다.
        return output.cropped(to: bounds).composited(over: image).cropped(to: bounds)
    }

    private struct EffectFrame {
        let image: CIImage
        let time: CGFloat
        var b: CGRect { image.extent }
        var w: CGFloat { b.width }
        var h: CGFloat { b.height }
        var s: CGFloat { min(w, h) }
        var center: CIVector { CIVector(x: b.midX, y: b.midY) }

        // 지원되지 않는 필터/키는 강제 언래핑하거나 KVC로 전달하지 않습니다.
        private func filter(_ name: String, _ params: [String: Any] = [:],
                            input: CIImage? = nil, clamp: Bool = false) -> CIImage {
            let source = input ?? image
            guard let effect = CIFilter(name: name), effect.inputKeys.contains(kCIInputImageKey),
                  params.keys.allSatisfy({ effect.inputKeys.contains($0) }) else { return source }
            effect.setValue(clamp ? source.clampedToExtent() : source, forKey: kCIInputImageKey)
            for (key, value) in params { effect.setValue(value, forKey: key) }
            return effect.outputImage?.cropped(to: b) ?? source
        }

        private func generated(_ name: String, _ params: [String: Any]) -> CIImage? {
            guard let effect = CIFilter(name: name),
                  params.keys.allSatisfy({ effect.inputKeys.contains($0) }) else { return nil }
            for (key, value) in params { effect.setValue(value, forKey: key) }
            return effect.outputImage
        }

        private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: b.minX + x * w, y: b.minY + y * h, width: w * width, height: h * height)
        }

        private func overlay(_ color: CIColor, in region: CGRect, over base: CIImage) -> CIImage {
            let area = region.intersection(b)
            guard !area.isEmpty, !area.isNull else { return base }
            return CIImage(color: color).cropped(to: area).composited(over: base).cropped(to: b)
        }

        private func rgba(_ r: CGFloat, _ g: CGFloat, _ blue: CGFloat, _ a: CGFloat = 1) -> CIColor {
            CIColor(red: r, green: g, blue: blue, alpha: a)
        }

        private func wave(_ hz: CGFloat, phase: CGFloat = 0) -> CGFloat {
            sin(time.truncatingRemainder(dividingBy: 1000) * hz * 2 * .pi + phase)
        }
        private func unit(_ value: CGFloat) -> CGFloat { value - floor(value) }
        private func random(_ index: Int, salt: CGFloat) -> CGFloat {
            unit(sin(CGFloat(index + 1) * 12.9898 + salt * 78.233) * 43758.5453)
        }

        // 이동/회전 후의 사각형이 항상 원본 크기를 덮도록 확대합니다.
        private func camera(zoom: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0, angle: CGFloat = 0,
                            stretchX: CGFloat = 1, stretchY: CGFloat = 1) -> CIImage {
            let c = abs(cos(angle)), sn = abs(sin(angle))
            let requiredX = (c * (w + 2 * abs(dx)) + sn * (h + 2 * abs(dy))) / w
            let requiredY = (sn * (w + 2 * abs(dx)) + c * (h + 2 * abs(dy))) / h
            let scale = max(zoom, requiredX / stretchX, requiredY / stretchY)
            let transform = CGAffineTransform(translationX: -b.midX, y: -b.midY)
                .concatenating(CGAffineTransform(scaleX: scale * stretchX, y: scale * stretchY))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: b.midX + dx, y: b.midY + dy))
            return image.clampedToExtent().transformed(by: transform).cropped(to: b)
        }

        private func controls(_ saturation: CGFloat, contrast: CGFloat = 1, brightness: CGFloat = 0, input: CIImage? = nil) -> CIImage {
            filter("CIColorControls", ["inputSaturation": saturation, "inputContrast": contrast,
                                       "inputBrightness": brightness], input: input)
        }

        private func tone(_ r: CGFloat, _ g: CGFloat, _ blue: CGFloat,
                          bias: (CGFloat, CGFloat, CGFloat) = (0, 0, 0),
                          saturation: CGFloat = 1, contrast: CGFloat = 1) -> CIImage {
            let base = controls(saturation, contrast: contrast)
            return filter("CIColorMatrix", [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: blue, w: 0),
                "inputBiasVector": CIVector(x: bias.0, y: bias.1, z: bias.2, w: 0)
            ], input: base)
        }

        private func glow(_ color: CIColor, x: CGFloat, y: CGFloat, radius: CGFloat, over base: CIImage) -> CIImage {
            let point = CGPoint(x: b.minX + x * w, y: b.minY + y * h)
            let area = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius).intersection(b)
            guard !area.isEmpty, !area.isNull, radius > 0,
                  let gradient = generated("CIRadialGradient", [
                    "inputCenter": CIVector(cgPoint: point), "inputRadius0": 0,
                    "inputRadius1": radius, "inputColor0": color,
                    "inputColor1": rgba(color.red, color.green, color.blue, 0)
                  ]) else { return base }
            return gradient.cropped(to: area).composited(over: base).cropped(to: b)
        }

        private func stripes(width: CGFloat, angle: CGFloat = 0, alpha: CGFloat = 0.2,
                             color: CIColor? = nil, over base: CIImage) -> CIImage {
            guard let stripe = generated("CIStripesGenerator", [
                "inputCenter": CIVector(x: 0, y: 0),
                "inputColor0": color ?? rgba(0, 0, 0, alpha),
                "inputColor1": rgba(0, 0, 0, 0),
                "inputWidth": max(1, width), "inputSharpness": 0.9
            ]) else { return base }
            // CIStripesGenerator의 세로 띠를 회전해 스캔라인으로 사용합니다.
            return stripe.transformed(by: CGAffineTransform(rotationAngle: angle)).cropped(to: b)
                .composited(over: base).cropped(to: b)
        }

        private func blur(_ radius: CGFloat, input: CIImage? = nil) -> CIImage {
            filter("CIGaussianBlur", ["inputRadius": max(0.5, radius)], input: input, clamp: true)
        }

        private func focus(radial: Bool) -> CIImage {
            let blurred = blur(s * 0.045)
            let mask: CIImage?
            if radial {
                mask = generated("CIRadialGradient", ["inputCenter": center,
                    "inputRadius0": s * 0.21, "inputRadius1": s * 0.60,
                    "inputColor0": rgba(1, 1, 1), "inputColor1": rgba(0, 0, 0)])
            } else {
                mask = generated("CILinearGradient", [
                    "inputPoint0": CIVector(x: b.midX, y: b.midY + h * 0.10),
                    "inputPoint1": CIVector(x: b.midX, y: b.maxY),
                    "inputColor0": rgba(1, 1, 1), "inputColor1": rgba(0, 0, 0)])
            }
            guard var mask else { return blurred }
            if !radial {
                let lower = mask.transformed(by: CGAffineTransform(translationX: 0, y: b.minY + b.maxY).scaledBy(x: 1, y: -1))
                mask = filter("CIMinimumCompositing", ["inputBackgroundImage": lower.cropped(to: b)], input: mask.cropped(to: b))
            }
            return filter("CIBlendWithMask", ["inputBackgroundImage": blurred, "inputMaskImage": mask.cropped(to: b)])
        }

        private func filmDust(scratches: Bool, input: CIImage? = nil) -> CIImage {
            var result = input ?? image
            let frame = floor(time * 9)
            for index in 0..<12 {
                let x = random(index, salt: frame + 1)
                let y = random(index, salt: frame + 2)
                let size = 0.002 + 0.005 * random(index, salt: frame + 3)
                let color = index.isMultiple(of: 3) ? rgba(0, 0, 0, 0.42) : rgba(1, 0.96, 0.88, 0.58)
                result = overlay(color, in: rect(x, y, size, size * w / h), over: result)
            }
            if scratches {
                for index in 0..<4 {
                    let x = random(index, salt: floor(time * 3) + 48)
                    result = overlay(rgba(0.98, 0.88, 0.64, 0.34), in: rect(x, 0, 0.0018, 1), over: result)
                }
            }
            return result
        }

        private func channelSplit(_ shift: CGFloat) -> CIImage {
            let red = filter("CIColorMatrix", [
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ], input: image.clampedToExtent().transformed(by: CGAffineTransform(translationX: shift, y: 0)).cropped(to: b))
            let cyan = filter("CIColorMatrix", ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0)],
                              input: image.clampedToExtent().transformed(by: CGAffineTransform(translationX: -shift * 0.5, y: 0)).cropped(to: b))
            return filter("CIAdditionCompositing", ["inputBackgroundImage": cyan], input: red)
        }

        private func shiftedPieces(blocks: Bool, thin: Bool) -> CIImage {
            var result = image
            let phase = floor(time * 7)
            for index in 0..<(thin ? 12 : 6) {
                let y = random(index, salt: phase + 10)
                let x = blocks ? random(index, salt: phase + 23) * 0.65 : 0
                let height: CGFloat = thin ? 0.025 : 0.09
                let area = rect(x, y, blocks ? 0.28 : 1, height).intersection(b)
                let dx = (random(index, salt: phase + 3) - 0.5) * w * (blocks ? 0.38 : 0.17)
                let moved = image.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: 0)).cropped(to: area)
                result = moved.composited(over: result).cropped(to: b)
            }
            return result
        }

        private func mirrored(horizontal: Bool) -> CIImage {
            let transform = horizontal
                ? CGAffineTransform(translationX: b.minX + b.maxX, y: 0).scaledBy(x: -1, y: 1)
                : CGAffineTransform(translationX: 0, y: b.minY + b.maxY).scaledBy(x: 1, y: -1)
            return image.transformed(by: transform).cropped(to: b)
        }

        private func tiled(columns: Int, rows: Int) -> CIImage {
            var result = image
            for row in 0..<rows {
                for col in 0..<columns {
                    let region = rect(CGFloat(col) / CGFloat(columns), CGFloat(row) / CGFloat(rows),
                                      1 / CGFloat(columns), 1 / CGFloat(rows))
                    let scale = max(region.width / w, region.height / h)
                    let transform = CGAffineTransform(translationX: -b.midX, y: -b.midY)
                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                        .concatenating(CGAffineTransform(translationX: region.midX, y: region.midY))
                    result = image.transformed(by: transform).cropped(to: region).composited(over: result)
                }
            }
            return result.cropped(to: b)
        }

        private func border(_ color: CIColor, size: CGFloat) -> CIImage {
            let x = size / w, y = size / h
            var result = overlay(color, in: rect(0, 0, 1, y), over: image)
            result = overlay(color, in: rect(0, 1 - y, 1, y), over: result)
            result = overlay(color, in: rect(0, 0, x, 1), over: result)
            return overlay(color, in: rect(1 - x, 0, x, 1), over: result)
        }

        private func particles(_ kind: String) -> CIImage {
            var result = image
            let colors = [rgba(1, 0.45, 0.43, 0.85), rgba(0.32, 0.85, 1, 0.85),
                          rgba(1, 0.83, 0.30, 0.85), rgba(0.70, 0.51, 1, 0.85)]
            let count = kind == "rain_overlay" ? 24 : 14
            for index in 0..<count {
                let speed = 0.10 + 0.15 * random(index, salt: 6)
                let initial = random(index, salt: 1)
                let x = unit(initial + 0.03 * wave(0.45, phase: CGFloat(index)))
                let y = unit(random(index, salt: 2) - time * (kind == "rain_overlay" ? 1.5 : speed))
                let size = s * (0.007 + 0.012 * random(index, salt: 3))
                let point = CGPoint(x: b.minX + w * x, y: b.minY + h * y)
                if kind == "confetti" {
                    let region = CGRect(x: point.x, y: point.y, width: size, height: size * 1.8)
                    let angle = time * 2 + CGFloat(index)
                    let piece = CIImage(color: colors[index % colors.count]).cropped(to: region)
                        .transformed(by: CGAffineTransform(translationX: -region.midX, y: -region.midY)
                            .concatenating(CGAffineTransform(rotationAngle: angle))
                            .concatenating(CGAffineTransform(translationX: region.midX, y: region.midY)))
                    result = piece.composited(over: result).cropped(to: b)
                } else if kind == "rain_overlay" {
                    let drop = CIImage(color: rgba(0.68, 0.88, 1, 0.35))
                        .cropped(to: CGRect(x: -max(1, s * 0.0015), y: -s * 0.055, width: max(2, s * 0.003), height: s * 0.11))
                        .transformed(by: CGAffineTransform(rotationAngle: -0.22)
                            .concatenating(CGAffineTransform(translationX: point.x, y: point.y)))
                    result = drop.composited(over: result).cropped(to: b)
                } else if kind == "floating_bokeh" {
                    result = glow(rgba(1, 0.79, 0.49, 0.29), x: x, y: y, radius: size * 5, over: result)
                } else if kind == "sparkle_overlay" {
                    let alpha = 0.2 + 0.55 * pow(abs(wave(0.6, phase: CGFloat(index))), 3)
                    result = glow(rgba(1, 0.97, 0.75, alpha), x: x, y: y, radius: size * 2, over: result)
                    result = overlay(rgba(1, 1, 0.92, alpha), in: CGRect(x: point.x - size * 0.12, y: point.y - size,
                                                                          width: size * 0.24, height: size * 2), over: result)
                    result = overlay(rgba(1, 1, 0.92, alpha), in: CGRect(x: point.x - size, y: point.y - size * 0.12,
                                                                          width: size * 2, height: size * 0.24), over: result)
                } else {
                    result = glow(rgba(1, 1, 1, 0.90), x: x, y: y, radius: size, over: result)
                }
            }
            return result
        }

        func render(_ kind: String, duration: CGFloat) -> CIImage? {
            switch kind {
            // 움직임: 모서리가 비지 않도록 확대량을 자동 보정합니다.
            case "sway":
                return camera(zoom: 1.04, angle: 0.045 * wave(0.35, phase: 0.7))
            case "handheld":
                return camera(zoom: 1.08, dx: w * (0.017 * wave(1.3) + 0.008 * wave(3.7)),
                              dy: h * 0.018 * wave(1.7, phase: 0.8), angle: 0.014 * wave(2.2))
            case "impact_zoom":
                let phase = unit(time * 0.9)
                return camera(zoom: 1 + 0.29 * exp(-phase * 7))
            case "breathing_zoom":
                return camera(zoom: 1.075 + 0.06 * wave(0.25, phase: 0.6))
            case "pendulum":
                return camera(zoom: 1.16, dx: w * 0.065 * wave(0.45, phase: 0.8))
            case "vertical_drift":
                return camera(zoom: 1.15, dy: h * 0.06 * sin(min(1, time / duration) * 2 * .pi + 0.8))
            case "orbit":
                return camera(zoom: 1.16, dx: w * 0.05 * wave(0.35),
                              dy: h * 0.05 * wave(0.35, phase: .pi / 2), angle: 0.035 * wave(0.35))
            case "elastic_zoom":
                let phase = unit(time * 0.7)
                return camera(zoom: 1.12 + 0.12 * exp(-phase * 3) * cos(phase * 5 * .pi),
                              stretchX: 1 + 0.055 * wave(1.4), stretchY: 1 - 0.04 * wave(1.4))

            // 필름
            case "film_dust": return filmDust(scratches: false)
            case "film_scratches": return filmDust(scratches: true)
            case "super8":
                let vintage = tone(1.08, 0.94, 0.78, bias: (0.035, 0.015, 0), saturation: 0.78, contrast: 1.16)
                let v = filter("CIVignette", ["inputIntensity": 1.1, "inputRadius": s * 0.65], input: vintage)
                return filmDust(scratches: true, input: v)
            case "washed_90s": return tone(0.96, 0.97, 0.90, bias: (0.10, 0.07, 0.12), saturation: 0.68, contrast: 0.86)
            case "matte_film": return controls(0.65, contrast: 0.78, brightness: 0.06, input: filter("CIPhotoEffectTonal"))
            case "film_burn":
                let x = 0.12 + 0.13 * wave(0.45)
                return glow(rgba(1, 0.36, 0.08, 0.78), x: x, y: 0.75, radius: s * 0.8, over: image)

            // 조명: 전부 프레임 상대 좌표로 계산해 세로/가로 영상과 내보내기 해상도에 대응합니다.
            case "light_leak": return glow(rgba(1, 0.25, 0.22, 0.56), x: -0.09, y: 0.4 + 0.28 * wave(0.4), radius: w * 0.70, over: image)
            case "golden_flare":
                let x = 0.85 + 0.15 * wave(0.20)
                let lit = glow(rgba(1, 0.89, 0.55, 0.65), x: x, y: 0.89, radius: s * 0.9, over: image)
                return glow(rgba(1, 0.64, 0.28, 0.22), x: 0.35, y: 0.35, radius: s * 0.22, over: lit)
            case "blue_flare": return glow(rgba(0.36, 0.71, 1, 0.65), x: 0.72 + 0.18 * wave(0.3), y: 0.8, radius: s * 0.7, over: image)
            case "soft_spotlight":
                let dark = controls(0.92, contrast: 1.1, brightness: -0.14)
                return glow(rgba(1, 0.95, 0.83, 0.48), x: 0.5 + 0.25 * wave(0.27), y: 0.65, radius: s * 0.62, over: dark)
            case "rainbow_leak":
                var result = image
                let colors = [rgba(1, 0.16, 0.33, 0.4), rgba(1, 0.82, 0.2, 0.4), rgba(0.2, 0.85, 0.64, 0.4), rgba(0.27, 0.47, 1, 0.4)]
                for index in colors.indices {
                    result = glow(colors[index], x: CGFloat(index) / 3 + 0.10 * wave(0.25), y: 0.9, radius: s * 0.52, over: result)
                }
                return result
            case "neon_glow":
                let neon = filter("CIHueAdjust", ["inputAngle": 0.45 * wave(0.30)], input: controls(1.8, contrast: 1.25))
                return filter("CIBloom", ["inputRadius": s * 0.025, "inputIntensity": 0.9], input: neon, clamp: true)
            case "soft_halo": return glow(rgba(1, 0.96, 0.86, 0.38), x: 0.5, y: 0.5, radius: s * 0.77, over: image)
            case "duotone_light":
                let left = glow(rgba(0.96, 0.22, 0.60, 0.5), x: 0.06, y: 0.6, radius: w * 0.82, over: image)
                return glow(rgba(0.14, 0.73, 1, 0.45), x: 0.97, y: 0.4 + 0.2 * wave(0.25), radius: w * 0.68, over: left)
            case "light_sweep":
                return glow(rgba(1, 1, 0.9, 0.48), x: unit(time * 0.36 + 0.2), y: 0.55, radius: s * 0.56, over: image)
            case "prism_light":
                let base = channelSplit(s * (0.003 + 0.006 * abs(wave(0.6))))
                return glow(rgba(0.8, 0.55, 1, 0.36), x: 0.8, y: 0.7, radius: s * 0.6, over: base)

            // 색감
            case "teal_orange":
                let toned = filter("CIColorMatrix", [
                    "inputRVector": CIVector(x: 1.14, y: 0.04, z: -0.10, w: 0),
                    "inputGVector": CIVector(x: -0.04, y: 1.04, z: 0.05, w: 0),
                    "inputBVector": CIVector(x: -0.13, y: 0.21, z: 0.93, w: 0),
                    "inputBiasVector": CIVector(x: 0.01, y: 0.025, z: 0.02, w: 0)
                ])
                return controls(1.15, contrast: 1.12, input: toned)
            case "pastel": return tone(0.9, 0.93, 1, bias: (0.12, 0.12, 0.10), saturation: 0.60, contrast: 0.85)
            case "sakura": return tone(1.07, 0.86, 1.03, bias: (0.09, 0.025, 0.08), saturation: 0.86, contrast: 0.92)
            case "ocean": return tone(0.81, 1.01, 1.16, bias: (0, 0.04, 0.055), saturation: 1.06)
            case "earth": return tone(1.04, 0.98, 0.72, bias: (0.035, 0.025, 0), saturation: 0.76, contrast: 1.08)
            case "moonlight": return tone(0.68, 0.81, 1.13, bias: (0, 0, 0.05), saturation: 0.54, contrast: 1.24)
            case "golden_hour": return tone(1.13, 1.02, 0.70, bias: (0.085, 0.025, 0), saturation: 1.08, contrast: 0.97)
            case "lavender": return tone(1.01, 0.82, 1.14, bias: (0.05, 0.045, 0.09), saturation: 0.72, contrast: 0.94)
            case "high_contrast": return controls(1.13, contrast: 1.55)
            case "hue_cycle": return filter("CIHueAdjust", ["inputAngle": unit(time * 0.22 + 0.16) * 2 * CGFloat.pi])

            // 왜곡
            case "fisheye": return filter("CIBumpDistortion", ["inputCenter": center, "inputRadius": s * 0.72, "inputScale": 0.65], clamp: true)
            case "pinch": return filter("CIPinchDistortion", ["inputCenter": center, "inputRadius": s * 0.70, "inputScale": 0.62], clamp: true)
            case "ripple":
                return filter("CIBumpDistortionLinear", ["inputCenter": CIVector(x: b.midX, y: b.midY + h * 0.27 * wave(0.55)),
                    "inputRadius": s * 0.22, "inputAngle": 0.3, "inputScale": 0.42 * wave(0.8, phase: 0.9)], clamp: true)
            case "vortex": return filter("CIVortexDistortion", ["inputCenter": center, "inputRadius": s * 0.68, "inputAngle": 2.1 + 1.2 * wave(0.45)], clamp: true)
            case "torus": return filter("CITorusLensDistortion", ["inputCenter": center, "inputRadius": s * 0.33, "inputWidth": s * 0.15, "inputRefraction": 1.35], clamp: true)
            case "stretch_h": return camera(stretchX: 1.28)
            case "stretch_v": return camera(stretchY: 1.28)
            case "circular_wrap": return filter("CICircularWrap", ["inputCenter": center, "inputRadius": s * 0.38, "inputAngle": 0.8])
            case "glass_blocks":
                let glass = filter("CIPixellate", ["inputCenter": center, "inputScale": max(5, s / 18)])
                return stripes(width: max(1, s / 36), alpha: 0.10, over: controls(0.92, contrast: 1.22, input: glass))
            case "hex_glass": return filter("CIHexagonalPixellate", ["inputCenter": center, "inputScale": max(5, s / 20)])
            case "wobble":
                return filter("CIBumpDistortion", ["inputCenter": CIVector(x: b.midX + w * 0.13 * wave(0.65), y: b.midY + h * 0.10 * wave(0.8)),
                    "inputRadius": s * 0.65, "inputScale": 0.35 * wave(0.9, phase: 0.9)], clamp: true)

            // 블러
            case "zoom_blur": return filter("CIZoomBlur", ["inputCenter": center, "inputAmount": 22], clamp: true)
            case "vertical_blur": return filter("CIMotionBlur", ["inputRadius": s * 0.04, "inputAngle": CGFloat.pi / 2], clamp: true)
            case "diagonal_blur": return filter("CIMotionBlur", ["inputRadius": s * 0.045, "inputAngle": CGFloat.pi / 4], clamp: true)
            case "disc_blur": return filter("CIDiscBlur", ["inputRadius": max(2, s * 0.026)], clamp: true)
            case "soft_focus": return filter("CIGloom", ["inputRadius": s * 0.045, "inputIntensity": 0.75], clamp: true)
            case "tilt_shift": return focus(radial: false)
            case "radial_focus": return focus(radial: true)
            case "blur_pulse": return blur(s * (0.009 + 0.035 * (0.5 + 0.5 * wave(0.8))))

            // 디지털: 실제 소스의 채널/영역을 변형하며 이전 프레임 저장을 요구하지 않습니다.
            case "scanlines": return stripes(width: max(1, s * 0.006), angle: .pi / 2, alpha: 0.16 + 0.06 * wave(0.8), over: image)
            case "crt_green":
                let green = tone(0.28, 1.1, 0.32, bias: (0, 0.05, 0), saturation: 0, contrast: 1.28)
                return stripes(width: max(1, s * 0.006), angle: .pi / 2, alpha: 0.24 + 0.04 * wave(0.5), over: green)
            case "pixel_wave": return filter("CIPixellate", ["inputCenter": center, "inputScale": max(2, s * (0.022 + 0.018 * wave(0.8)))])
            case "rgb_wave": return channelSplit(s * (0.009 + 0.018 * abs(wave(1.2))))
            case "signal_shift": return shiftedPieces(blocks: false, thin: false)
            case "datamosh_style": return shiftedPieces(blocks: true, thin: false)
            case "pixel_sort_style": return shiftedPieces(blocks: false, thin: true)
            case "digital_grid":
                let line = stripes(width: max(1, s / 48), alpha: 0.14, over: image)
                return stripes(width: max(1, s / 48), angle: .pi / 2, alpha: 0.14, over: line)
            case "blueprint_screen":
                let blue = tone(0.38, 0.77, 1.24, bias: (0.015, 0.08, 0.18), saturation: 0.1, contrast: 1.15)
                return stripes(width: max(1, s / 32), angle: .pi / 2, alpha: 0.16, color: rgba(0.52, 0.90, 1, 0.14), over: blue)

            // 아트
            case "ink":
                let lines = filter("CILineOverlay", ["inputNRNoiseLevel": 0.05, "inputEdgeIntensity": 0.75, "inputThreshold": 0.12, "inputContrast": 45])
                return lines.composited(over: CIImage(color: .white).cropped(to: b))
            case "pencil":
                let gray = controls(0)
                let inverse = filter("CIColorInvert", input: gray)
                let soft = blur(s * 0.012, input: inverse)
                return filter("CIColorDodgeBlendMode", ["inputBackgroundImage": gray], input: soft)
            case "halftone": return filter("CICMYKHalftone", ["inputCenter": center, "inputWidth": max(4, s / 90), "inputAngle": 0.2, "inputSharpness": 0.75])
            case "pointillism": return filter("CIPointillize", ["inputCenter": center, "inputRadius": max(3, s / 110)])
            case "woodcut": return filter("CIHatchedScreen", ["inputCenter": center, "inputWidth": max(4, s / 85), "inputAngle": 0.65, "inputSharpness": 0.9], input: controls(0, contrast: 1.35))
            case "pop_art": return controls(1.8, contrast: 1.28, input: filter("CIColorPosterize", ["inputLevels": 4]))

            // 분할과 반사
            case "mirror_vertical": return mirrored(horizontal: false)
            case "mirror_left": return mirrored(horizontal: true).cropped(to: rect(0.5, 0, 0.5, 1)).composited(over: image)
            case "mirror_right": return mirrored(horizontal: true).cropped(to: rect(0, 0, 0.5, 1)).composited(over: image)
            case "mirror_top": return mirrored(horizontal: false).cropped(to: rect(0, 0, 1, 0.5)).composited(over: image)
            case "mirror_bottom": return mirrored(horizontal: false).cropped(to: rect(0, 0.5, 1, 0.5)).composited(over: image)
            case "split_two": return tiled(columns: 2, rows: 1)
            case "split_four": return tiled(columns: 2, rows: 2)
            case "kaleidoscope": return filter("CIKaleidoscope", ["inputCenter": center, "inputCount": 6, "inputAngle": time * 0.32], clamp: true)
            case "triangle_tile": return filter("CITriangleTile", ["inputCenter": center, "inputWidth": s * 0.35, "inputAngle": time * 0.25], clamp: true)

            // 프레임과 오버레이
            case "cinema_bars":
                return overlay(.black, in: rect(0, 0.88, 1, 0.12), over: overlay(.black, in: rect(0, 0, 1, 0.12), over: image))
            case "white_border": return border(.white, size: s * 0.035)
            case "black_border": return border(.black, size: s * 0.045)
            case "film_frame":
                var result = overlay(.black, in: rect(0, 0, 0.075, 1), over: image)
                result = overlay(.black, in: rect(0.925, 0, 0.075, 1), over: result)
                for index in 0..<8 {
                    let y = (CGFloat(index) + 0.3) / 8
                    result = overlay(rgba(0.86, 0.80, 0.68), in: rect(0.018, y, 0.039, 0.065), over: result)
                    result = overlay(rgba(0.86, 0.80, 0.68), in: rect(0.943, y, 0.039, 0.065), over: result)
                }
                return result
            case "viewfinder":
                var result = image
                let color = rgba(1, 1, 1, 0.82)
                for x in [CGFloat(0.06), 0.83] {
                    for y in [CGFloat(0.08), 0.89] {
                        result = overlay(color, in: rect(x, y, 0.11, 0.006), over: result)
                    }
                }
                for x in [CGFloat(0.06), 0.934] {
                    for y in [CGFloat(0.08), 0.81] {
                        result = overlay(color, in: rect(x, y, 0.006, 0.086), over: result)
                    }
                }
                result = overlay(color, in: rect(0.48, 0.497, 0.04, 0.006), over: result)
                return overlay(color, in: rect(0.497, 0.48, 0.006, 0.04), over: result)
            case "letterbox_pulse":
                let bar = 0.06 + 0.045 * (0.5 + 0.5 * wave(0.4))
                return overlay(.black, in: rect(0, 1 - bar, 1, bar), over: overlay(.black, in: rect(0, 0, 1, bar), over: image))
            case "confetti", "snow_overlay", "rain_overlay", "floating_bokeh", "sparkle_overlay": return particles(kind)
            default: return nil
            }
        }
    }
}

// 배경 카드와 합성은 동일한 배경 ID, 색상 및 각도를 사용합니다.
enum CanvasBackgroundRenderer {
    static func color(_ hex: String) -> CIColor {
        let rgb = UInt32(hex, radix: 16) ?? 0
        return CIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                       green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255)
    }

    static func render(_ style: CanvasBackdrop, source: CIImage, photo: CIImage?, bounds: CGRect, legacy: String? = nil) -> CIImage {
        let black = CIImage(color: .black).cropped(to: bounds)
        func filled(_ image: CIImage) -> CIImage {
            let rect = image.extent
            guard rect.width > 0, rect.height > 0 else { return black }
            let scale = max(bounds.width / rect.width, bounds.height / rect.height)
            return image.transformed(by: CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
                .scaledThenCentered(scale, bounds)).cropped(to: bounds)
        }
        // 이전 프로젝트는 기존 색상/방향/흐림 정도를 정확히 유지합니다.
        if let legacy {
            let colors: (CIColor, CIColor)?
            switch legacy {
            case "gradient_sunset": colors = (CIColor(red: 1, green: 0.48, blue: 0.36), CIColor(red: 0.52, green: 0.26, blue: 0.68))
            case "gradient_ocean": colors = (CIColor(red: 0.16, green: 0.38, blue: 0.68), CIColor(red: 0.25, green: 0.75, blue: 0.72))
            case "gradient_mint": colors = (CIColor(red: 0.63, green: 0.87, blue: 0.76), CIColor(red: 0.35, green: 0.59, blue: 0.76))
            case "gradient_lavender": colors = (CIColor(red: 0.75, green: 0.68, blue: 0.95), CIColor(red: 0.97, green: 0.77, blue: 0.85))
            default: colors = nil
            }
            if let colors {
                return CIFilter(name: "CILinearGradient", parameters: [
                    "inputPoint0": CIVector(x: bounds.minX, y: bounds.minY),
                    "inputPoint1": CIVector(x: bounds.maxX, y: bounds.maxY),
                    "inputColor0": colors.0, "inputColor1": colors.1
                ])?.outputImage?.cropped(to: bounds) ?? black
            }
            switch legacy {
            case "blur": return filled(source).clampedToExtent().applyingGaussianBlur(sigma: bounds.width / 40).cropped(to: bounds)
            case "cream": return CIImage(color: CIColor(red: 1, green: 0.94, blue: 0.79)).cropped(to: bounds)
            case "blue": return CIImage(color: CIColor(red: 0.28, green: 0.45, blue: 0.74)).cropped(to: bounds)
            case "pink": return CIImage(color: CIColor(red: 0.94, green: 0.68, blue: 0.74)).cropped(to: bounds)
            default: break
            }
        }
        switch style {
        case .solid(let hex):
            return CIImage(color: color(hex)).cropped(to: bounds)
        case .image:
            return photo.map(filled) ?? black
        case .blur(let strength):
            return filled(source).clampedToExtent()
                .applyingGaussianBlur(sigma: min(bounds.width,bounds.height) * 0.065 * strength)
                .cropped(to: bounds)
        case .gradient(let a, let b, let angle):
            // 0도 = 왼쪽에서 오른쪽, 90도 = 위에서 아래.
            let radians = angle * .pi / 180
            let dx = CGFloat(cos(radians)), dy = -CGFloat(sin(radians))
            let half = (abs(dx) * bounds.width + abs(dy) * bounds.height) / 2
            return CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: bounds.midX - dx * half, y: bounds.midY - dy * half),
                "inputPoint1": CIVector(x: bounds.midX + dx * half, y: bounds.midY + dy * half),
                "inputColor0": color(a), "inputColor1": color(b)
            ])?.outputImage?.cropped(to: bounds) ?? black
        case .pattern(let id):
            guard let item = CanvasBackdrop.patterns.first(where: { $0.0 == id }) else { return black }
            let a = color(item.2), b = color(item.3)
            let step = max(8, min(bounds.width,bounds.height) / 18)
            let base = CIImage(color: a).cropped(to: bounds)
            if id == "checker" || id == "stripes" {
                let name = id == "checker" ? "CICheckerboardGenerator" : "CIStripesGenerator"
                let params: [String: Any] = ["inputColor0": a, "inputColor1": b,
                    "inputWidth": step / 2, "inputSharpness": 1.0, "inputCenter": CIVector(x: 0,y: 0)]
                if let result = CIFilter(name: name, parameters: params)?.outputImage {
                    return (id == "stripes" ? result.transformed(by: CGAffineTransform(rotationAngle: .pi / 4)) : result).cropped(to: bounds)
                }
                return base
            }
            let tile = CGRect(x: 0, y: 0, width: step, height: step)
            var image = CIImage(color: a).cropped(to: tile)
            if id == "dots" {
                let dot = CIFilter(name: "CIRadialGradient", parameters: [
                    "inputCenter": CIVector(x: step / 2, y: step / 2), "inputRadius0": step * 0.15,
                    "inputRadius1": step * 0.16, "inputColor0": b, "inputColor1": a
                ])?.outputImage?.cropped(to: tile)
                if let dot { image = dot }
            } else if id == "paper" {
                // 고정된 저대비 선과 점으로 압축이 잘 되는 종이 질감을 만듭니다.
                for index in 0..<7 {
                    let x = step * CGFloat((index * 7 + 3) % 11) / 11
                    let y = step * CGFloat(index + 1) / 8
                    let speck = CIImage(color: b).cropped(to: CGRect(x: x, y: y, width: max(0.6,step / 14), height: max(0.5,step / 50)))
                    image = speck.composited(over: image).cropped(to: tile)
                }
            } else {
                let width = max(1, step / 22)
                image = CIImage(color: b).cropped(to: CGRect(x: 0,y: 0,width: step,height: width)).composited(over: image)
                image = CIImage(color: b).cropped(to: CGRect(x: 0,y: 0,width: width,height: step)).composited(over: image).cropped(to: tile)
            }
            return image.applyingFilter("CIAffineTile").cropped(to: bounds)
        }
    }
}

// 정지 미리보기와 AVFoundation 커스텀 합성은 같은 프레임 렌더링 함수를 사용합니다.
private enum FrameRenderPipeline {
    static func normalize(_ image: CIImage, to size: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, size.width > 0, size.height > 0 else { return image }
        let transform = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height))
        return image.transformed(by: transform).cropped(to: CGRect(origin: .zero, size: size))
    }

    private static func preparedImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
                                      colorOverrides: [UUID: ResolvedPreviewColor], canvasOverrides: [UUID: EditClip]) -> CIImage {
        // AVFoundation과 AVAssetImageGenerator는 원본보다 작은 버퍼를 반환할 수 있습니다.
        // transform을 계산한 트랙의 naturalSize 좌표계로 먼저 맞춥니다.
        var image = normalize(source, to: plane.sourceSize)
        let sourceBounds = image.extent
        if let cube = plane.chromaData {
            image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube])
        }
        if let override = colorOverrides[plane.clip.id] {
            image = ColorFilterRenderer.render(override.grade, image: image, bounds: sourceBounds,
                                               lut: override.lut, hslData: override.hsl, curveData: override.curve)
        } else {
            image = ColorFilterRenderer.render(ClipColorGrade(plane.clip), image: image, bounds: sourceBounds,
                                               lut: plane.lut, hslData: plane.hslData, curveData: plane.rgbCurveData)
        }
        let localTime = plane.effectLocalTime ?? max(0, time - plane.start)
        for activeEffect in plane.clip.allEffects {
            let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
            let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
            guard localTime >= effectStart, localTime < effectEnd, activeEffect.intensity > 0 else { continue }
            image = VideoEffectRenderer.apply(activeEffect.kind, image: image, bounds: sourceBounds,
                                              time: localTime - effectStart, duration: effectEnd - effectStart,
                                              intensity: activeEffect.intensity, timelineTime: time)
        }
        image = image.cropped(to: sourceBounds)
        let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
        let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
        let canvasClip = canvasOverrides[plane.clip.id] ?? plane.clip
        var transform = plane.transform
        var cropPlacement = plane.cropPlacement
        if plane.pip == nil, canvasOverrides[plane.clip.id] != nil,
           (canvasClip.canvasScale != plane.clip.canvasScale || canvasClip.canvasFill != plane.clip.canvasFill ||
           canvasClip.canvasX != plane.clip.canvasX || canvasClip.canvasY != plane.clip.canvasY ||
           canvasClip.canvasCenterX != plane.clip.canvasCenterX || canvasClip.canvasCenterY != plane.clip.canvasCenterY ||
           canvasClip.alignment != plane.clip.alignment) {
            let box = cropPlacement ?? CGRect(origin: .zero, size: plane.sourceSize).applying(transform).standardized
            if box.width > 0, box.height > 0 {
                let rect = CanvasPlacement.rect(source: box.size, canvas: bounds.size, clip: canvasClip)
                let factor = rect.width / box.width
                transform = transform.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
                    .concatenating(CGAffineTransform(scaleX: factor, y: factor))
                    .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
                if cropPlacement != nil { cropPlacement = rect }
            }
        }
        image = image.transformed(by: flipSource.concatenating(transform).concatenating(flipCanvas))
        if let placement = cropPlacement {
            // 키프레임/전환이 적용되기 전에 물리적으로 잘라내므로 잘린 픽셀이 다시 보이지 않습니다.
            let cropBounds = CGRect(x: placement.minX, y: bounds.height - placement.maxY,
                                    width: placement.width, height: placement.height)
            image = image.cropped(to: cropBounds)
        }
        if let mode = plane.clip.automaticCutout {
            image = AutomaticCutoutRenderer.apply(image, mode: mode)
        }
        return image
    }

    private static func mainImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
                                  colorOverrides: [UUID: ResolvedPreviewColor], canvasOverrides: [UUID: EditClip],
                                  motionPreviewTime: Double? = nil) -> CIImage {
        var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
                                  colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
        let clip = canvasOverrides[plane.clip.id] ?? plane.clip
        if let sourceMask = plane.maskImage, image.extent.width > 0, image.extent.height > 0 {
            let box = image.extent
            let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: box.width/sourceMask.extent.width,
                                                                    y: box.height/sourceMask.extent.height)
                .concatenating(CGAffineTransform(translationX: box.minX, y: box.minY)))
            image = image.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: box), kCIInputMaskImageKey: mask
            ]).cropped(to: box)
        }
        // 정적 캔버스 배치와 색 보정 뒤에 메인 영상 모션을 적용합니다.
        let motionTime = canvasOverrides[plane.clip.id] != nil ? (motionPreviewTime ?? time) : time
        let motion = clip.visualMotion(at: plane.effectLocalTime ?? max(0,motionTime-plane.start))
        if clip.mainMotion?.isEmpty == false {
            image = image.transformed(by: MainVisualMotion.transform(motion,in:bounds))
        }
        let output = CanvasBackgroundRenderer.render(CanvasBackdrop.parse(clip.backdrop), source: image,
                                                       photo: plane.backgroundImage, bounds: bounds, legacy: clip.backdrop)
        if plane.clip.fadeIn == true {
            let local = plane.effectLocalTime ?? max(0,time-plane.start)
            let alpha = min(1,max(0,local/max(0.001,min(0.5,plane.clip.duration))))
            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: alpha)])
        }
        if motion.opacity < 1 {
            let alpha = min(1,max(0,motion.opacity))
            image = image.applyingFilter("CIColorMatrix",parameters:["inputAVector":CIVector(x:0,y:0,z:0,w:alpha)])
        }
        return image.composited(over: output).cropped(to: bounds)
    }

    static func render(scene: FrameInstruction, time: Double, bounds: CGRect,
                       colorOverrides: [UUID: ResolvedPreviewColor] = [:], canvasOverrides: [UUID: EditClip] = [:], pipOverrides: [UUID: VideoLayer] = [:], motionPreviewTime: Double? = nil, sourceImage: (FramePlane) -> CIImage?) throws -> CIImage {
        guard let main = scene.planes.first(where: { $0.pip == nil }),
              let mainFrame = sourceImage(main) else {
            throw CompositionError.missingCompositionFrame(time)
        }
        var output = mainImage(mainFrame, plane: main, time: time, bounds: bounds,
                               colorOverrides: colorOverrides, canvasOverrides: canvasOverrides, motionPreviewTime:motionPreviewTime)
        if let transition = scene.transition, let source = sourceImage(transition.other) {
            let other = mainImage(source, plane: transition.other, time: time, bounds: bounds,
                                  colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
            output = TransitionRenderer.render(transition.kind,
                from: transition.primaryIsIncoming ? other : output,
                to: transition.primaryIsIncoming ? output : other,
                bounds: bounds, progress: transition.progress(at: time))
        }
        // PIP/자막/스티커는 전환된 메인 영상 위에 그대로 합성합니다.
        for plane in scene.planes {
            guard let originalPIP = plane.pip, let source = sourceImage(plane) else { continue }
            let pip = pipOverrides[originalPIP.id] ?? originalPIP
            var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
                                      colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
            let box = image.extent
            let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
            let transformTime = pipOverrides[pip.id] != nil ? (motionPreviewTime ?? time) : time
            let pos = MotionPoint.position(pip.motion, at: transformTime - pip.start, fallback: normalized)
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
            let angle = -pip.rotation(at: transformTime) * .pi / 180
            let scale = pip.scale(at: transformTime) / pip.safeScale
            image = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: pos.x * bounds.width, y: (1-pos.y) * bounds.height)))
            if pip.opacity(at: transformTime) < 1 {
                let alpha = CGFloat(pip.opacity(at: transformTime))
                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
            }
            if let filter = AdvancedBlendMode.filter(pip.blendMode) {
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
        return output.cropped(to: bounds)
    }
}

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
        guard let scene = videoComposition.instructions.compactMap({ $0 as? FrameInstruction }).first(where: {
            CMTimeRangeContainsTime($0.timeRange, time: target)
        }) else { throw CompositionError.missingCompositionFrame(time) }
        var sources: [CMPersistentTrackID: CGImage] = [:]
        let cache = quality == .scrub ? scrubSourceCache : sourceCache
        for plane in scene.allPlanes {
            try Task.checkCancellation()
            let elapsed = max(0, target.seconds - plane.start)
            let speed = plane.sourcePlaybackRate ?? min(10, max(0.25, plane.clip.speed))
            let duration = plane.sourceRange.duration.seconds
            let sourceSeconds = plane.sourceRange.start.seconds + (plane.effectLocalTime != nil ? 0 : min(max(0, duration - 1.0 / 600), elapsed * speed))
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
        if quality == .scrub, max(bounds.width, bounds.height) > quality.sourceMaxDimension {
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

@objc(FrameVideoCompositor) private final class FrameCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext(options: [.cacheIntermediates: false])
    // 단일 BGRA 입력 계약으로 기기/코덱에 따른 YUV 버퍼 협상 차이를 줄입니다.
    var sourcePixelBufferAttributes: [String: Any]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [NSNumber(value: kCVPixelFormatType_32BGRA)],
         kCVPixelBufferMetalCompatibilityKey as String: true,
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
            do {
                let output = try FrameRenderPipeline.render(scene: scene, time: request.compositionTime.seconds, bounds: bounds) { plane in
                    request.sourceFrame(byTrackID: plane.track).map { CIImage(cvPixelBuffer: $0) }
                }
                context.render(output, to: buffer, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                request.finish(withComposedVideoFrame: buffer)
            } catch {
                request.finish(with: error)
            }
        }
    }
}

private extension CGAffineTransform {
    func scaledThenCentered(_ factor: CGFloat, _ bounds: CGRect) -> CGAffineTransform {
        concatenating(CGAffineTransform(scaleX: factor, y: factor)).concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY))
    }
}
