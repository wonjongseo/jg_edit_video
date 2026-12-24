import Foundation
import AVFoundation
import AudioToolbox
import CoreMedia

// 원본 본체를 디코딩하지 않고 컨테이너/트랙 메타데이터만 읽는다.
// 같은 원본을 여러 번 분할·복제한 프로젝트에서도 URL당 한 번만 분석.
enum ExportSourceAnalyzer {
    private struct Metadata: Sendable {
        let size: CGSize
        let fps: Double?
        let videoRate: Double?
        let audioRate: Double?
        let hasAudio: Bool
        let duration: Double
        let start: Double
        let assetDuration: Double
        let codec: ExportVideoCodec?
        let color: ExportColorMode?
        let bytes: Int64?
        let transfer: ExportSourceTransfer
    }

    private struct Request: Sendable {
        let url: URL
        let file: String
        let duration: Double
        let still: Bool
        let pip: Bool
        let audible: Bool
    }

    @MainActor
    static func analyze(project: EditProject, library: ProjectLibrary) async throws -> ExportSourceAnalysis {
        let main = project.clips.map { clip in
            Request(url: library.mediaURL(for: clip, projectID: project.id), file: clip.fileName,
                    duration: clip.duration, still: clip.isStillImage, pip: false,
                    audible: clip.originalAudioDetached != true && (clip.volume ?? 1) > 0)
        }
        guard let first = project.clips.first, !main.isEmpty else { throw ExportError.noClips }
        let pip = (project.videoLayers ?? []).filter { $0.hidden != true }.map { layer in
            Request(url: library.mediaURL(for: layer.clip, projectID: project.id), file: layer.clip.fileName,
                    duration: max(0, min(layer.clip.duration, project.duration - layer.start)),
                    still: layer.clip.isStillImage, pip: true,
                    audible: false)
        }
        let extraAudio = (project.cues ?? []).map { library.projectFile($0.file, projectID: project.id) } +
            [project.musicFile].compactMap { $0 }.map { library.projectFile($0, projectID: project.id) }
        let projectID = project.id, duration = project.duration
        let rotation = first.rotationDegrees ?? 0
        let unchanged = isUnedited(project)
        let unchangedVideo = hasUneditedVideo(project)
        let clipStart = first.start, clipEnd = first.end
        let task = Task.detached(priority: .utility) {
            try await scan(projectID: projectID, main: main, pip: pip, extraAudio: extraAudio,
                           duration: duration, rotation: rotation, unchanged: unchanged, unchangedVideo: unchangedVideo,
                           clipStart: clipStart, clipEnd: clipEnd)
        }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    static func isUnedited(_ project: EditProject) -> Bool {
        guard project.clips.count == 1, let clip = project.clips.first, !clip.isStillImage,
              project.videoLayers?.isEmpty != false, project.cues?.isEmpty != false,
              project.overlays?.isEmpty != false, project.musicFile == nil, project.musicStart == nil,
              project.titleOverlay == nil, project.sparkleOverlay != true,
              abs(clip.start) < 0.001, abs(clip.end - clip.sourceDuration) < 0.001 else { return false }
        // 새로 추가된 편집 속성도 기본 구조와 비교하므로 무편집으로 잘못 판단하지 않는다.
        var neutral = EditClip(id: clip.id, fileName: clip.fileName, sourceDuration: clip.sourceDuration,
                               start: clip.start, end: clip.end)
        neutral.stillImage = clip.stillImage == false ? false : nil
        return neutral == clip
    }

    // 오디오와 관련된 필드만 제외한다. 새 시각 속성은 기본 클립과의 비교로 보호한다.
    static func hasUneditedVideo(_ project: EditProject) -> Bool {
        guard project.clips.count == 1 else { return false }
        var video = project
        video.cues = nil
        video.musicFile = nil
        video.musicStart = nil
        video.clips[0].volume = nil
        video.clips[0].originalAudioDetached = nil
        video.clips[0].originalAudioSettings = nil
        video.clips[0].compoundAudioGain = nil
        video.clips[0].compoundAudioMuted = nil
        return isUnedited(video)
    }

    private static func scan(projectID: UUID, main: [Request], pip: [Request], extraAudio: [URL], duration: Double,
                             rotation: Double, unchanged: Bool, unchangedVideo: Bool, clipStart: Double, clipEnd: Double) async throws -> ExportSourceAnalysis {
        var cache: [URL: Metadata] = [:]
        var samples: [ExportSourceSample] = []
        var sourceFPS: Double?
        var audioReference: Double?
        var hasAudio = !extraAudio.isEmpty
        var incomplete = false
        for request in main + pip where request.duration > 0 {
            try Task.checkCancellation()
            let meta: Metadata
            if let cached = cache[request.url] { meta = cached }
            else {
                meta = try await read(request.url, file: request.file, checkTransfer: unchangedVideo && request.url == main.first?.url)
                cache[request.url] = meta
            }
            if !request.pip, !request.still, let fps = meta.fps { sourceFPS = max(sourceFPS ?? fps, fps) }
            if !request.still, meta.videoRate == nil { incomplete = true }
            if request.audible && meta.hasAudio {
                hasAudio = true
                if let rate = meta.audioRate { audioReference = max(audioReference ?? rate, rate) }
            }
            samples.append(ExportSourceSample(size: meta.size, fps: meta.fps, videoBitrate: meta.videoRate,
                audioBitrate: meta.audioRate, codec: meta.codec, color: meta.color, duration: request.duration,
                still: request.still, pip: request.pip))
        }
        guard let firstRequest = main.first, let first = cache[firstRequest.url] else { throw ExportError.noClips }
        // 정지 사진만 있는 프로젝트의 FPS는 실제 출력 기본 30으로 정의한다.
        if main.allSatisfy({ $0.still }) { sourceFPS = 30 }
        // 별도 음원 믹싱에는 128 kbps 참조값 또는 실제 원본 음원 bitrate를 사용.
        if !extraAudio.isEmpty { audioReference = max(audioReference ?? 0, 128_000) }
        let urls = Set(cache.keys).union(extraAudio)
        var bytes: Int64 = 0
        var allKnown = true
        for url in urls {
            try Task.checkCancellation()
            guard let count = fileBytes(url), count > 0 else { allKnown = false; continue }
            let (next, overflow) = bytes.addingReportingOverflow(count)
            if overflow { allKnown = false; break }
            bytes = next
        }
        let tolerance = max(0.001, 0.5 / (first.fps ?? 30))
        let fullVideo = unchangedVideo && abs(clipStart - first.start) < tolerance &&
            abs(clipEnd - (first.start + first.duration)) < tolerance && abs(first.start) < tolerance &&
            abs(first.assetDuration - first.duration) < tolerance
        let fullSource = unchanged && fullVideo
        return ExportSourceAnalysis(projectID: projectID, firstSize: first.size, firstRotation: rotation,
            sourceFPS: sourceFPS, sourceCodec: first.codec, sourceColor: first.color, samples: samples,
            hasAudio: hasAudio, audioReference: audioReference,
            sourceBytes: allKnown && bytes > 0 ? bytes : nil, sourceCount: urls.count, duration: duration,
            originalURL: fullSource ? firstRequest.url : nil,
            originalTransfer: fullSource ? first.transfer : .none, originalDuration: fullSource ? first.duration : nil,
            originalFileBytes: fullSource ? first.bytes : nil, incompleteBitrate: incomplete,
            reusableVideoURL: fullVideo && !unchanged && first.transfer != .none ? firstRequest.url : nil)
    }

    private static func fileBytes(_ url: URL) -> Int64? {
        guard let value = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, value > 0 else { return nil }
        return Int64(value)
    }

    private static func positive(_ value: Double) -> Double? { value.isFinite && value > 0 ? value : nil }

    private static func read(_ url: URL, file: String, checkTransfer: Bool) async throws -> Metadata {
        guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(file) }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.load(.tracks)
        let videos = tracks.filter { $0.mediaType == .video }
        let audios = tracks.filter { $0.mediaType == .audio }
        guard let video = videos.first else { throw CompositionError.noVideoTrack(file) }
        let rawSize = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let size = CGRect(origin: .zero, size: rawSize).applying(transform).standardized.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { throw CompositionError.invalidDimensions(file) }
        let range = try await video.load(.timeRange)
        let assetDuration = try await asset.load(.duration).seconds
        let fps = (try? await video.load(.nominalFrameRate)).flatMap { positive(Double($0)) }.flatMap { $0 >= 1 && $0 <= 240 ? $0 : nil }
        let count = fileBytes(url)
        let formats = (try? await video.load(.formatDescriptions)) ?? []
        let subtype = formats.first.map { CMFormatDescriptionGetMediaSubType($0) }
        let codec: ExportVideoCodec? = subtype == kCMVideoCodecType_H264 ? .h264 : (subtype == kCMVideoCodecType_HEVC ? .hevc : nil)
        let characteristics = try? await video.load(.mediaCharacteristics)
        let hdr = characteristics?.contains(.containsHDRVideo) == true
        let color: ExportColorMode?
        if let format = formats.first {
            let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            let primaries = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String
            let matrix = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String
            if hdr && transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) &&
                primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String) { color = .hdrHLG }
            else if hdr && transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) &&
                primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String) { color = .hdrPQ }
            else if characteristics != nil && !hdr && (transfer == nil || transfer == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)) &&
                (primaries == nil || primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)) &&
                (matrix == nil || matrix == (kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String)) { color = .sdr }
            else { color = nil }
        } else { color = nil }

        var audioRate: Double = 0
        var audioRateKnown = true
        for track in audios {
            if let value = try? await track.load(.estimatedDataRate), let rate = positive(Double(value)) { audioRate += rate }
            else { audioRateKnown = false }
        }
        let trackRate = (try? await video.load(.estimatedDataRate)).flatMap { positive(Double($0)) }
        let totalRate = count.flatMap { value in positive(Double(value) * 8 / range.duration.seconds) }
        let fallback = totalRate.flatMap { positive($0 - (audioRateKnown ? audioRate : min($0 * 0.15, 128_000))) }
        // 컨테이너 실제 크기와 트랙 메타데이터를 함께 참고. 비정상적으로 높은 메타데이터는 실제 총량 이하로 제한.
        let videoRate = trackRate.map { min($0, fallback ?? $0) } ?? fallback
        var transfer: ExportSourceTransfer = .none
        if checkTransfer, codec != nil, color != nil, fps != nil, videos.count == 1, audios.count <= 1,
           tracks.count == videos.count + audios.count, (try? await asset.load(.isPlayable)) == true {
            var compatibleAudio = true
            if let audio = audios.first {
                let audioFormats = (try? await audio.load(.formatDescriptions)) ?? []
                compatibleAudio = audioFormats.first.map { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC } ?? false
            }
            if compatibleAudio {
                if isMP4(url) { transfer = .copyMP4 }
                else if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
                        session.supportedFileTypes.contains(.mp4) { transfer = .remuxMP4 }
            }
        }
        try Task.checkCancellation()
        return Metadata(size: size, fps: fps, videoRate: videoRate, audioRate: audioRateKnown ? audioRate : nil,
            hasAudio: !audios.isEmpty, duration: range.duration.seconds, start: range.start.seconds,
            assetDuration: assetDuration, codec: codec, color: color, bytes: count, transfer: transfer)
    }

    // mp4 확장자만 신뢰하지 않고 ISO-BMFF ftyp major brand 확인. 불분명하면 검증 가능한 remux 사용.
    static func isMP4(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "mp4", let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 12), data.count == 12,
              String(data: data[4..<8], encoding: .ascii) == "ftyp",
              let brand = String(data: data[8..<12], encoding: .ascii) else { return false }
        return ["isom","iso2","iso4","iso5","iso6","mp41","mp42","avc1","hvc1","hev1","M4V "].contains(brand)
    }

    // 원본과 출력 조건이 동일한 MP4는 bounded streaming 복사. 취소·I/O 실패 시 상위 exporter가 미완성 파일 제거.
    static func copyOriginal(_ source: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) throws {
        guard isMP4(source), let total = fileBytes(source), total > 0,
              FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw ExportError.exportFailed }
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }
        let writer = try FileHandle(forWritingTo: destination)
        defer { try? writer.close() }
        let sourceStamp = try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        var done: Int64 = 0
        var lastUpdate = ProcessInfo.processInfo.systemUptime
        while done < total {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let data = try reader.read(upToCount: Int(min(8 * 1024 * 1024, total - done))), !data.isEmpty else {
                    throw ExportError.exportFailed
                }
                try writer.write(contentsOf: data)
                done += Int64(data.count)
            }
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastUpdate >= 0.4 || done == total {
                progress(Double(done) / Double(total)); lastUpdate = now
            }
        }
        try Task.checkCancellation()
        guard fileBytes(source) == total,
              try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == sourceStamp else { throw ExportError.exportFailed }
        try writer.synchronize()
    }
}
