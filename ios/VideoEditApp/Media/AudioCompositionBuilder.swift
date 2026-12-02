import AVFoundation
import CoreImage
import UIKit
import CryptoKit

// 기존 영상/PIP 트랙 이후 음악·내레이션·연결 오디오를 합성합니다.
enum AudioCompositionBuilder {
    @MainActor
    static func make(project: EditProject, library: ProjectLibrary,
                     composition: AVMutableComposition, cursor: CMTime,
                     audioParameters: AVMutableAudioMixInputParameters,
                     pipAudio: [AVAudioMixInputParameters],
                     linkedOriginalAudio: [AudioCue]) async throws -> AVAudioMix {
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
        // 동일 원본에서 나눈 많은 오디오 조각은 메타데이터를 재사용합니다.
        var metadata: [URL: (track: AVAssetTrack, range: CMTimeRange)] = [:]
        func audioMetadata(_ url: URL) async throws -> (track: AVAssetTrack, range: CMTimeRange)? {
            if let cached = metadata[url] { return cached }
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
            let range = try await track.load(.timeRange)
            metadata[url] = (track,range)
            return (track,range)
        }
        var voiceRanges: [Range<Double>] = []
        if (project.cues ?? []).contains(where: { $0.duckUnderVoice == true && $0.muted != true }) {
            for voice in project.cues ?? [] where (voice.kind == "voice" || (voice.kind == nil && voice.label == "내레이션")) && voice.muted != true {
                guard voice.start.isFinite, voice.sourceStart.isFinite, voice.speed.isFinite, voice.speed > 0 else { continue }
                let url = library.projectFile(voice.file, projectID: project.id)
                guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(voice.file) }
                guard let info = try await audioMetadata(url) else { continue }
                let available = info.range
                let from = max(voice.sourceStart, available.start.seconds)
                let delay = max(0, from - voice.sourceStart) / voice.speed
                let length = min(available.end.seconds - from, (voice.length ?? available.duration.seconds) - (from - voice.sourceStart))
                let start = voice.start + delay
                let end = min(cursor.seconds, start + max(0, length) / voice.speed)
                if start.isFinite, end.isFinite, end > start { voiceRanges.append(start..<end) }
            }
        }
        let duckIndex = FrameIntervalIndex(voiceRanges) { ($0.lowerBound-0.2, $0.upperBound+0.3) }
        var slots = CompositionTrackSlots()
        var tracks: [AVMutableCompositionTrack] = []
        var slotParameters: [AVMutableAudioMixInputParameters] = []
        let cues = (linkedOriginalAudio + (project.cues ?? [])).enumerated().sorted {
            let a = $0.element.start.isFinite ? $0.element.start : 0
            let b = $1.element.start.isFinite ? $1.element.start : 0
            return a == b ? $0.offset < $1.offset : a < b
        }
        for (_, cue) in cues {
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
            guard let info = try await audioMetadata(url) else { throw ExportError.cannotCreateTrack }
            let source = info.track
            let available = info.range
            let start = max(cue.sourceStart, available.start.seconds)
            let delay = (start - cue.sourceStart) / cue.speed
            let length = min(available.end.seconds - start, (cue.length ?? available.duration.seconds) - (start - cue.sourceStart),
                             (cursor.seconds - cue.start - delay) * cue.speed)
            guard length > 0 else { continue }
            let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                    duration: CMTime(seconds: length, preferredTimescale: 600))
            let insertAt = destination + CMTime(seconds: delay, preferredTimescale: 600)
            let outputDuration = CMTime(seconds: length / cue.speed, preferredTimescale: 600)
            guard range.duration > .zero, outputDuration > .zero else { continue }
            let slot = slots.reserve(start: insertAt, end: insertAt + outputDuration)
            if slot == tracks.count {
                guard let newTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw ExportError.cannotCreateTrack
                }
                tracks.append(newTrack)
                slotParameters.append(AVMutableAudioMixInputParameters(track: newTrack))
            }
            let track = tracks[slot]
            if cue.balancePoints?.isEmpty == false {
                let balanced = try await AudioBalanceRenderer.asset(url: url, start: range.start.seconds,
                    length: range.duration.seconds, points: cue.balancePoints ?? [])
                guard let stereo = try await balanced.loadTracks(withMediaType: .audio).first else { throw CompositionError.invalidAudioRange(cue.label) }
                let available = try await stereo.load(.timeRange)
                guard abs(available.duration.seconds - range.duration.seconds) < 0.005 else { throw CompositionError.invalidAudioRange(cue.label) }
                try track.insertTimeRange(CMTimeRange(start: available.start, duration: CMTimeMinimum(available.duration,range.duration)), of: stereo, at: insertAt)
            } else {
                try track.insertTimeRange(range, of: source, at: insertAt)
            }
            track.scaleTimeRange(CMTimeRange(start: insertAt, duration: range.duration),
                                 toDuration: outputDuration)
            let parameters = slotParameters[slot]
            let outputLength = length / cue.speed
            let (fadeIn, fadeOut) = cue.fadeDurations(for: outputLength)
            let pointTimes = (cue.volumePoints ?? []).map { ($0.sourceTime - start) / cue.speed }.filter { $0.isFinite && $0 > 0 && $0 < outputLength }
            let relevantVoices = cue.duckUnderVoice == true
                ? duckIndex.overlapping(from: insertAt.seconds, to: insertAt.seconds + outputLength) : []
            let duckTimes: [Double] = relevantVoices.flatMap { voice in
                [voice.lowerBound - 0.2, voice.lowerBound, voice.upperBound, voice.upperBound + 0.3].map { $0 - insertAt.seconds }
            }
            let ticks = Set(([0, outputLength, fadeIn, outputLength - fadeOut] + pointTimes + duckTimes)
                .filter { $0.isFinite && $0 >= 0 && $0 <= outputLength }
                .map { CMTime(seconds: $0, preferredTimescale: 600).value }).sorted()
            let localDuckIndex = FrameIntervalIndex(relevantVoices) { ($0.lowerBound-0.2, $0.upperBound+0.3) }
            func gain(_ seconds: Double) -> Float {
                let incoming = fadeIn > 0 ? min(1, max(0, seconds / fadeIn)) : 1
                let outgoing = fadeOut > 0 ? min(1, max(0, (outputLength - seconds) / fadeOut)) : 1
                let absoluteTime = insertAt.seconds + seconds
                let duck = cue.duckUnderVoice == true ? localDuckIndex.at(absoluteTime).reduce(1.0) { current, voice in
                    let level: Double
                    if absoluteTime >= voice.lowerBound && absoluteTime <= voice.upperBound { level = 0.25 }
                    else if absoluteTime >= voice.lowerBound - 0.2 && absoluteTime < voice.lowerBound { level = 1 - 0.75 * (absoluteTime - (voice.lowerBound - 0.2)) / 0.2 }
                    else if absoluteTime > voice.upperBound && absoluteTime <= voice.upperBound + 0.3 { level = 0.25 + 0.75 * (absoluteTime - voice.upperBound) / 0.3 }
                    else { level = 1 }
                    return min(current, level)
                } : 1
                return min(1, max(0, cue.volume)) * Float(cue.volumeMultiplier(at: start + seconds * cue.speed) * incoming * outgoing * duck)
            }
            // The first ramp establishes the reused track's new starting gain.
            if ticks.count < 2 { parameters.setVolume(gain(0), at: insertAt) }
            for (first, last) in zip(ticks, ticks.dropFirst()) where last > first {
                let begin = CMTime(value: first, timescale: 600)
                parameters.setVolumeRamp(fromStartVolume: gain(begin.seconds), toEndVolume: gain(CMTime(value: last, timescale: 600).seconds),
                                         timeRange: CMTimeRange(start: insertAt + begin, duration: CMTime(value: last - first, timescale: 600)))
            }
        }
        inputs.append(contentsOf: slotParameters)
        mix.inputParameters = inputs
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
        let reader = try AVAssetReader(asset:asset)
        reader.timeRange = CMTimeRange(start:CMTime(seconds:start,preferredTimescale:600),duration:CMTime(seconds:length,preferredTimescale:600))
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
                let gains = AudioBalancePoint.gains(AudioBalancePoint.value(points,at:start+Double(written+Int64(i))/rate))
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
