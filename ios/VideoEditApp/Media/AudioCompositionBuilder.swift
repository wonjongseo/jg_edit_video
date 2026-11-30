import AVFoundation
import CoreImage
import UIKit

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
        return mix
    }
}
