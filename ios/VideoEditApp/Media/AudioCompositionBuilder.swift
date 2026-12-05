import AVFoundation
import CoreFoundation
import CoreImage
import UIKit
import CryptoKit

// 영상·음원·녹음의 요청 시간과 실제 트랙 시간을 공통으로 매핑합니다.
// 실제 CMTime 경계를 유지해 AAC 프라이밍/44.1kHz 등에서 원본 밖 삽입을 막습니다.
struct AudioCompositionSpan {
    let source: CMTimeRange
    let destination: CMTime
    let outputDuration: CMTime

    static func make(available: CMTimeRange, requestedStart: CMTime, requestedEnd: CMTime?,
                     destination: CMTime, speed: Double, limit: CMTime) -> AudioCompositionSpan? {
        guard available.isValid, available.start.seconds.isFinite,
              available.duration.seconds.isFinite, available.duration > .zero,
              requestedStart.seconds.isFinite, requestedEnd?.seconds.isFinite != false,
              destination.seconds.isFinite, destination >= .zero, limit.seconds.isFinite,
              speed.isFinite, speed > 0, limit > destination else { return nil }
        let start = CMTimeMaximum(available.start, requestedStart)
        let sourceEnd = CMTimeMinimum(available.end, requestedEnd ?? available.end)
        guard sourceEnd > start else { return nil }
        let offset = start - requestedStart
        let delay = speed == 1 ? offset : CMTimeMultiplyByFloat64(offset, multiplier: 1 / speed)
        let insertion = destination + delay
        guard insertion.seconds.isFinite, insertion < limit else { return nil }
        let room = limit - insertion
        let sourceRoom = speed == 1 ? room : CMTimeMultiplyByFloat64(room, multiplier: speed)
        let end = CMTimeMinimum(sourceEnd, start + sourceRoom)
        guard end > start else { return nil }
        let range = CMTimeRange(start: start, end: end)
        let scaled = speed == 1 ? range.duration : CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / speed)
        let output = CMTimeMinimum(room, scaled)
        guard range.isValid, range.duration > .zero, output.seconds.isFinite, output > .zero else { return nil }
        return AudioCompositionSpan(source: range, destination: insertion, outputDuration: output)
    }
}

struct AudioCompositionInput {
    let cue: AudioCue
    let destination: CMTime
    let limit: CMTime
    var requestedSource: CMTimeRange? = nil
    var startsAtFirstSample = false
}

// 동일한 시간 범위와 믹스를 미리보기/내보내기/전체 자막에서 사용합니다.
enum AudioCompositionBuilder {
    private struct Source {
        let asset: AVURLAsset
        let track: AVAssetTrack
        let range: CMTimeRange
        let formats: [CMFormatDescription]
    }

    private struct Prepared {
        let input: AudioCompositionInput
        let url: URL
        let source: Source
        let span: AudioCompositionSpan
    }

    @MainActor
    static func make(project: EditProject, library: ProjectLibrary,
                     composition: AVMutableComposition, cursor: CMTime,
                     videoAudio: [AudioCompositionInput], soloCueID: UUID? = nil, preparationProgress: ((String) -> Void)? = nil) async throws -> AVAudioMix {
        let mix = AVMutableAudioMix()
        var inputs = videoAudio
        for cue in project.cues ?? [] {
            if cue.muted == true { continue }
            guard cue.start.isFinite, cue.start >= 0 else { throw CompositionError.invalidAudioRange(cue.label) }
            inputs.append(AudioCompositionInput(cue: cue,
                destination: CMTime(seconds: cue.start, preferredTimescale: 60000), limit: cursor))
        }
        if let name = project.musicFile, (project.musicStart ?? 0).isFinite {
            let start = max(0, project.musicStart ?? 0)
            let cue = AudioCue(file: name, label: AppString.backgroundMusic.rawValue, start: start, volume: 0.25, kind: "music")
            inputs.append(AudioCompositionInput(cue: cue,
                destination: CMTime(seconds: start, preferredTimescale: 60000), limit: cursor,
                startsAtFirstSample: true))
        }


        var metadata: [URL: Source] = [:]
        func audioMetadata(_ url: URL) async throws -> Source? {
            if let cached = metadata[url] { return cached }
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
            let range = try await track.load(.timeRange)
            let formats = try await track.load(.formatDescriptions)
            let source = Source(asset: asset, track: track, range: range, formats: formats)
            metadata[url] = source
            return source
        }

        var prepared: [Prepared] = []
        var cadence = CompositionPreparationCadence()
        for (index, input) in inputs.enumerated() {
            try await cadence.checkpoint()
            if cadence.shouldPublish(index: index, count: inputs.count) {
                preparationProgress?(AppString.checkingAudioValueValue.format( String(describing: index + 1), String(describing: inputs.count)))
            }
            let cue = input.cue
            if cue.muted == true { continue }
            guard cue.sourceStart.isFinite, cue.sourceStart >= 0, cue.speed.isFinite, cue.speed > 0,
                  cue.length?.isFinite != false, cue.length.map({ $0 >= 0 && (cue.sourceStart + $0).isFinite }) != false,
                  cue.volume.isFinite else { throw CompositionError.invalidAudioRange(cue.label) }
            guard input.destination < input.limit else { continue }
            let url = library.projectFile(cue.file, projectID: project.id)
            guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(cue.file) }
            guard let info = try await audioMetadata(url), info.range.isValid,
                  info.range.duration.seconds.isFinite, info.range.duration > .zero else {
                throw CompositionError.invalidAudioRange(cue.label)
            }
            let scale = max(60000, info.range.start.timescale, info.range.duration.timescale)
            let requestedStart = input.requestedSource?.start ?? (input.startsAtFirstSample ? info.range.start :
                CMTime(seconds: cue.sourceStart, preferredTimescale: scale))
            let requestedEnd: CMTime?
            if let range = input.requestedSource { requestedEnd = range.end }
            else if let length = cue.length, (cue.sourceStart + length).isFinite {
                requestedEnd = CMTime(seconds: cue.sourceStart + length, preferredTimescale: scale)
            } else { requestedEnd = nil }
            guard let span = AudioCompositionSpan.make(available: info.range, requestedStart: requestedStart,
                requestedEnd: requestedEnd, destination: input.destination, speed: cue.speed,
                limit: CMTimeMinimum(cursor, input.limit)) else { continue }
            prepared.append(Prepared(input: input, url: url, source: info, span: span))
        }

        let voiceRanges: [Range<Double>] = prepared.compactMap { item in
            let cue = item.input.cue
            guard cue.kind == "voice" || (cue.kind == nil && cue.isLegacyNarration) else { return nil }
            let start = item.span.destination.seconds
            let end = (item.span.destination + item.span.outputDuration).seconds
            guard start.isFinite, end.isFinite, end > start else { return nil }
            return start..<end
        }
        let duckIndex = FrameIntervalIndex(voiceRanges) { ($0.lowerBound-0.2, $0.upperBound+0.3) }
        var slots = CompositionTrackSlots()
        var tracks: [AVMutableCompositionTrack] = []
        var slotParameters: [AVMutableAudioMixInputParameters] = []
        var slotFormats: [[CMFormatDescription]] = []
        // 지연된 원본 오디오도 실제 삽입 시각 순으로 정렬해야 앞에 삽입하면서 기존 구간을 밀지 않습니다.
        let ordered = prepared.enumerated().sorted {
            $0.element.span.destination == $1.element.span.destination
                ? $0.offset < $1.offset : $0.element.span.destination < $1.element.span.destination
        }
        cadence = CompositionPreparationCadence()
        for (index, entry) in ordered.enumerated() {
            let (_, item) = entry
            try await cadence.checkpoint()
            if cadence.shouldPublish(index: index, count: ordered.count) {
                preparationProgress?(AppString.mixingAudioValueValue.format( String(describing: index + 1), String(describing: ordered.count)))
            }
            let cue = item.input.cue
            if let soloCueID, cue.id != soloCueID { continue }
            let span = item.span
            let start = span.source.start.seconds
            let insertAt = span.destination
            let outputDuration = span.outputDuration
            // 밸런스 처리 결과의 실제 PCM 범위를 사용합니다. 원본 범위를 재사용하면 다른 길이/형식과 충돌합니다.
            var actualTrack = item.source.track
            var actualRange = span.source
            var formats = item.source.formats
            var balancedAsset: AVURLAsset?
            if cue.balancePoints?.isEmpty == false {
                let balanced = try await AudioBalanceRenderer.asset(url: item.url, start: start,
                    length: span.source.duration.seconds, points: cue.balancePoints ?? [])
                balancedAsset = balanced
                guard let stereo = try await balanced.loadTracks(withMediaType: .audio).first else {
                    throw CompositionError.invalidAudioRange(cue.label)
                }
                let available = try await stereo.load(.timeRange)
                guard available.isValid, available.duration > .zero,
                      abs(available.duration.seconds - span.source.duration.seconds) < 0.005 else {
                    throw CompositionError.invalidAudioRange(cue.label)
                }
                actualTrack = stereo
                actualRange = CMTimeRange(start: available.start, duration: CMTimeMinimum(available.duration, span.source.duration))
                formats = try await stereo.load(.formatDescriptions)
            }
            // 호환 포맷이 아니면 비어 있는 슬롯도 재사용하지 않습니다.
            let slot = slots.reserve(start: insertAt, end: insertAt + outputDuration) { index in
                let previous = slotFormats[index]
                return !formats.isEmpty && previous.count == formats.count &&
                    zip(previous, formats).allSatisfy { CFEqual($0.0, $0.1) }
            }
            if slot == tracks.count {
                guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw ExportError.cannotCreateTrack
                }
                tracks.append(track)
                slotFormats.append(formats)
                slotParameters.append(AVMutableAudioMixInputParameters(track: track))
            }
            let track = tracks[slot]
            do {
                try track.insertTimeRange(actualRange, of: actualTrack, at: insertAt)
            } catch {
                throw NSError(domain: "FRAME.AudioComposition", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: AppString.audioMixingFailedValue.format( cue.displayLabel()),
                               NSUnderlyingErrorKey: error])
            }
            // 같은 길이에 대한 불필요한 scaleTimeRange 호출과 잘못된 PCM 길이 사용을 제거합니다.
            if actualRange.duration != outputDuration {
                track.scaleTimeRange(CMTimeRange(start: insertAt, duration: actualRange.duration), toDuration: outputDuration)
            }
            withExtendedLifetime(balancedAsset) {}
            let parameters = slotParameters[slot]
            let outputLength = outputDuration.seconds
            let envelope = cue.fadeEnvelope(for: outputLength)
            let fadeIn = envelope.incoming, fadeOut = envelope.outgoing
            let pointTimes = (cue.volumePoints ?? []).map { ($0.sourceTime - start) / cue.speed }
                .filter { $0.isFinite && $0 > 0 && $0 < outputLength }
            let relevantVoices = cue.duckUnderVoice == true
                ? duckIndex.overlapping(from: insertAt.seconds, to: insertAt.seconds + outputLength) : []
            let duckTimes = relevantVoices.flatMap { voice in
                [voice.lowerBound - 0.2, voice.lowerBound, voice.upperBound, voice.upperBound + 0.3].map { $0 - insertAt.seconds }
            }
            let detailedFade = envelope.inCurve != .linear || envelope.outCurve != .linear || !pointTimes.isEmpty || !duckTimes.isEmpty
            let values = ((detailedFade ? envelope.sampleTimes : []) + [fadeIn, outputLength - fadeOut] + pointTimes + duckTimes)
                .filter { $0.isFinite && $0 > 0 && $0 < outputLength }
                .map { CMTimeMinimum(outputDuration, CMTime(seconds: $0, preferredTimescale: 60000)) }
            let ticks = ([CMTime.zero] + values + [outputDuration]).sorted()
            let localDuckIndex = FrameIntervalIndex(relevantVoices) { ($0.lowerBound-0.2, $0.upperBound+0.3) }
            func gain(_ seconds: Double) -> Float {
                let fadeGain = envelope.gain(at: seconds)
                let absoluteTime = insertAt.seconds + seconds
                let duck = localDuckIndex.at(absoluteTime).reduce(1.0) { current, voice in
                    let level: Double
                    if absoluteTime >= voice.lowerBound && absoluteTime <= voice.upperBound { level = 0.25 }
                    else if absoluteTime >= voice.lowerBound - 0.2 && absoluteTime < voice.lowerBound { level = 1 - 0.75 * (absoluteTime - voice.lowerBound + 0.2) / 0.2 }
                    else if absoluteTime > voice.upperBound && absoluteTime < voice.upperBound + 0.3 { level = 0.25 + 0.75 * (absoluteTime - voice.upperBound) / 0.3 }
                    else { level = 1 }
                    return min(current, level)
                }
                return min(1, max(0, cue.volume)) * Float(cue.volumeMultiplier(at: start + seconds * cue.speed) * fadeGain * duck)
            }
            if fadeIn == 0, fadeOut == 0, pointTimes.isEmpty, relevantVoices.isEmpty {
                parameters.setVolume(gain(0), at: insertAt)
            } else {
                // 램프 끝은 실제 출력 구간 경계와 같아야 다음 구간의 볼륨 이벤트와 겹치지 않습니다.
                for (first, last) in zip(ticks, ticks.dropFirst()) where last > first {
                    try await cadence.checkpoint()
                    parameters.setVolumeRamp(fromStartVolume: gain(first.seconds), toEndVolume: gain(last.seconds),
                        timeRange: CMTimeRange(start: insertAt + first, duration: last - first))
                }
            }
        }
        mix.inputParameters = slotParameters
        return mix
    }
}

// 원본을 보존하는 PCM 스테레오 파생 캐시. 재생/출력/전체 오디오 자막 모두 같은 경로를 사용합니다.
enum AudioBalanceRenderer {
    @MainActor
    static func asset(url: URL, start: Double, length: Double, points: [AudioBalancePoint]) async throws -> AVURLAsset {
        let values = try url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey])
        let sorted = points.filter { $0.sourceTime.isFinite && $0.value.isFinite }.sorted { $0.sourceTime < $1.sourceTime }
        let data = try JSONEncoder().encode(sorted)
        let key = url.path + "|\(values.fileSize ?? 0)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(start)|\(length)|" + data.base64EncodedString()
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format:"%02x",$0) }.joined()
        let directory = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("FRAME-AudioBalance-v1",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let output = directory.appendingPathComponent(hash).appendingPathExtension("caf")
        if FileManager.default.fileExists(atPath: output.path) {
            try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:output.path)
            return AVURLAsset(url:output)
        }
        // 캐시의 오래된 파생물만 정리합니다. 현재 편집 세션에서 읽는 파일은 유지합니다.
        let cutoff = Date().addingTimeInterval(-86400)
        for entry in (try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey])) ?? [] {
            if let date = try? entry.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate, date < cutoff {
                try? FileManager.default.removeItem(at:entry)
            }
        }
        let task = Task.detached(priority:.userInitiated) {
            try await render(url:url,start:start,length:length,points:sorted,output:output)
        }
        try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        try Task.checkCancellation()
        return AVURLAsset(url:output)
    }

    private static func render(url:URL,start:Double,length:Double,points:[AudioBalancePoint],output:URL) async throws {
        guard start.isFinite,length.isFinite,length > 0 else { throw ProjectError.cannotReadSelectedMedia }
        let asset = AVURLAsset(url:url)
        guard let track = try await asset.loadTracks(withMediaType:.audio).first else { throw ProjectError.cannotReadSelectedMedia }
        let available = try await track.load(.timeRange)
        let scale = max(60000, available.start.timescale, available.duration.timescale)
        let requested = CMTimeRange(start: CMTime(seconds:start,preferredTimescale:scale),
                                    end: CMTime(seconds:start+length,preferredTimescale:scale))
        let readRange = available.intersection(requested)
        guard readRange.isValid, readRange.duration > .zero else { throw ProjectError.cannotReadSelectedMedia }
        let reader = try AVAssetReader(asset:asset)
        reader.timeRange = readRange
        let input = AVAssetReaderTrackOutput(track:track,outputSettings:[
            AVFormatIDKey:kAudioFormatLinearPCM, AVLinearPCMBitDepthKey:32,
            AVLinearPCMIsFloatKey:true, AVLinearPCMIsBigEndianKey:false, AVLinearPCMIsNonInterleaved:false
        ])
        input.alwaysCopiesSampleData = false
        guard reader.canAdd(input) else { throw ProjectError.cannotReadSelectedMedia }
        reader.add(input)
        guard reader.startReading() else { throw reader.error ?? ProjectError.cannotReadSelectedMedia }
        let temporary = output.deletingLastPathComponent().appendingPathComponent("building-"+UUID().uuidString).appendingPathExtension("caf")
        defer { reader.cancelReading(); try? FileManager.default.removeItem(at:temporary) }
        var file: AVAudioFile?
        var format: AVAudioFormat?
        var written: Int64 = 0
        var target: Int64 = 0
        var balanceSampler = AudioBalanceSampler(points: points)
        func silence(_ count: Int64) throws {
            guard let file, let format else { throw ProjectError.cannotReadSelectedMedia }
            var remaining = count
            while remaining > 0 {
                try Task.checkCancellation()
                let frames = AVAudioFrameCount(min(remaining,4096))
                guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:frames),
                      let channels = buffer.floatChannelData else { throw ProjectError.cannotReadSelectedMedia }
                buffer.frameLength = frames
                for channel in 0..<2 { for i in 0..<Int(frames) { channels[channel][i] = 0 } }
                try file.write(from:buffer); written += Int64(frames); remaining -= Int64(frames)
            }
        }
        while let sample = input.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let description = CMSampleBufferGetFormatDescription(sample),
                  let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  stream.mSampleRate.isFinite,stream.mSampleRate > 0,
                  stream.mChannelsPerFrame == 1 || stream.mChannelsPerFrame == 2,
                  let block = CMSampleBufferGetDataBuffer(sample) else { throw ProjectError.cannotReadSelectedMedia }
            let rate = stream.mSampleRate
            if format == nil {
                guard length * rate <= Double(Int64.max/8),
                      let stereo = AVAudioFormat(standardFormatWithSampleRate:rate,channels:2) else { throw ProjectError.cannotReadSelectedMedia }
                let required = length * rate * 8
                guard required < Double(Int64.max - 64 * 1024 * 1024) else { throw ExportError.insufficientDiskSpace }
                try VideoExporter.checkAvailableSpace(output.deletingLastPathComponent(), minimum: Int64(required.rounded(.up)) + 64 * 1024 * 1024)
                format = stereo; target = Int64((length*rate).rounded())
                file = try AVAudioFile(forWriting:temporary,settings:stereo.settings)
            }
            guard let format,let file,abs(format.sampleRate-rate)<0.01 else { throw ProjectError.cannotReadSelectedMedia }
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard timestamp.isFinite else { throw ProjectError.cannotReadSelectedMedia }
            let samplePosition = Int64(((timestamp-start)*rate).rounded())
            if samplePosition > written { try silence(min(target-written,samplePosition-written)) }
            if written >= target { break }
            let frameCount = CMSampleBufferGetNumSamples(sample)
            let skip = Int(min(Int64(frameCount),max(0,written-samplePosition)))
            let count = Int(min(Int64(frameCount-skip),target-written))
            if count <= 0 { continue }
            var contiguous = 0
            var pointer: UnsafeMutablePointer<Int8>?
            let channels = Int(stream.mChannelsPerFrame)
            guard CMBlockBufferGetDataPointer(block,atOffset:0,lengthAtOffsetOut:&contiguous,totalLengthOut:nil,dataPointerOut:&pointer) == noErr,
                  let pointer,contiguous >= frameCount*channels*4,
                  let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count)),
                  let stereo = buffer.floatChannelData else { throw ProjectError.cannotReadSelectedMedia }
            buffer.frameLength = AVAudioFrameCount(count)
            let bytes = UnsafeRawPointer(pointer)
            // Evaluate one balance ramp per sample to preserve source-time automation.
            for i in 0..<count {
                let gains = AudioBalancePoint.gains(balanceSampler.value(at:start+Double(written+Int64(i))/rate))
                let offset = (skip+i)*channels*4
                let left = bytes.loadUnaligned(fromByteOffset:offset,as:Float.self)
                let right = channels == 2 ? bytes.loadUnaligned(fromByteOffset:offset+4,as:Float.self) : left
                stereo[0][i] = (left.isFinite ? left : 0)*gains.0
                stereo[1][i] = (right.isFinite ? right : 0)*gains.1
            }
            try file.write(from:buffer); written += Int64(count)
        }
        try Task.checkCancellation()
        guard file != nil, written > 0, reader.status == .completed || written >= target else { throw reader.error ?? ProjectError.cannotReadSelectedMedia }
        if written < target { try silence(target-written) }
        file = nil
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath:output.path) { return }
        try FileManager.default.moveItem(at:temporary,to:output)
    }
}
