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

// 새 알림은 이전 알림을 교체하고 같은 문구에도 독립적인 표시 시간을 부여합니다.
struct EditorSnackbarNotice: Identifiable {
    let id = UUID()
    let message: String
    let icon: String
}

enum PreviewPreparationError: LocalizedError {
    case itemFailed, timedOut

    var errorDescription: String? {
        switch self {
        case .itemFailed: "미리보기 영상을 준비하지 못했습니다."
        case .timedOut: "미리보기 영상 준비 시간이 초과되었습니다."
        }
    }
}

enum CaptionRecognitionError: LocalizedError {
    case permission, unavailable, voiceUnavailable, audioExport, projectChanged, noAudio, noSpeech
    var errorDescription: String? {
        switch self {
        case .permission: return "자동 자막을 사용하려면 음성 인식 권한이 필요합니다."
        case .unavailable: return "이 기기에서 선택한 언어의 온디바이스 음성 인식을 사용할 수 없습니다."
        case .voiceUnavailable: return "이 기기에서 선택한 언어의 음성을 사용할 수 없습니다."
        case .audioExport: return "영상의 음성을 자동 자막용으로 읽을 수 없습니다."
        case .projectChanged: return "자막을 만드는 동안 영상이 변경되어 결과를 적용하지 않았습니다."
        case .noAudio: return "메인 영상에 읽을 수 있는 오디오 트랙이 없습니다. 음성이 포함된 영상을 확인해 주세요."
        case .noSpeech: return "영상에서 말을 인식하지 못했습니다. 원본 음성이 들리는지, 선택한 인식 언어가 실제 음성과 같은지 확인해 주세요. 음악이나 무음만 있는 구간에서는 자막을 만들 수 없습니다."
        }
    }
}

// 음성 없음은 요청 전체의 실패가 아니라 해당 구간의 정상적인 빈 결과입니다.
// Apple Speech 오류 코드와 구간/시간 변환은 실제 음성 인식 없이도 검증합니다.
enum CaptionRecognitionPolicy {
    static let maximumChunkDuration: Double = 45

    static func isNoSpeech(_ error: Error) -> Bool {
        let detail = error as NSError
        return detail.domain == "kAFAssistantErrorDomain" && detail.code == 1110
    }

    static func chunks(from: Double, to: Double) -> [Range<Double>] {
        guard from.isFinite, to.isFinite, to > from else { return [] }
        var result: [Range<Double>] = []
        var start = from
        while start < to {
            let end = min(to, start + maximumChunkDuration)
            guard end > start else { break }
            result.append(start..<end)
            start = end
        }
        return result
    }

    static func cues(segments: [(String, Double, Double)], sourceStart: Double, sourceEnd: Double,
                     clipStart: Double, clipDuration: Double, speed: Double, cursor: Double,
                     locale: String) -> [SubtitleCue] {
        let rate = min(10, max(0.25, speed))
        let chunkEnd = min(cursor + clipDuration, cursor + (sourceEnd - clipStart) / rate)
        var output: [SubtitleCue] = []
        for (raw, time, duration) in segments {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard time.isFinite, duration.isFinite, time >= 0, !text.isEmpty else { continue }
            let start = cursor + (sourceStart - clipStart + time) / rate
            let end = min(chunkEnd, start + max(0.1, duration / rate))
            guard start.isFinite, end.isFinite, end > start else { continue }
            if let last = output.last, start >= last.start, start - last.end <= 0.6, end - last.start <= 4 {
                output[output.count - 1] = SubtitleCue(start: last.start, end: max(last.end, end),
                    text: last.text + (locale.hasPrefix("ja") ? "" : " ") + text)
            } else {
                output.append(SubtitleCue(start: start, end: end, text: text))
            }
        }
        return output
    }
}

@MainActor
enum OnDeviceCaptions {
    static func transcribe(clips: [EditClip], projectID: UUID, library: ProjectLibrary, locale: String) async throws -> [SubtitleCue] {
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard permission == .authorized else { throw CaptionRecognitionError.permission }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else { throw CaptionRecognitionError.unavailable }

        var output: [SubtitleCue] = []
        var cursor = 0.0
        var hasAudio = false
        for clip in clips {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: library.mediaURL(for: clip, projectID: projectID))
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                cursor += clip.duration
                continue
            }
            let available = try await source.load(.timeRange)
            let from = max(clip.start, available.start.seconds)
            let to = min(clip.end, available.end.seconds)
            for chunk in CaptionRecognitionPolicy.chunks(from: from, to: to) {
                try Task.checkCancellation()
                // 600 타임스케일로 변환 후 유효한 오디오 범위 안에서만 내보냅니다.
                let a = CMTimeMaximum(available.start, CMTime(seconds: chunk.lowerBound, preferredTimescale: 600))
                let b = CMTimeMinimum(available.end, CMTime(seconds: chunk.upperBound, preferredTimescale: 600))
                guard a < b else { continue }
                hasAudio = true
                let segments = try await transcribeChunk(source: source, range: CMTimeRange(start: a, end: b), recognizer: recognizer)
                try Task.checkCancellation()
                output.append(contentsOf: CaptionRecognitionPolicy.cues(segments: segments,
                    sourceStart: a.seconds, sourceEnd: b.seconds, clipStart: clip.start,
                    clipDuration: clip.duration, speed: clip.speed, cursor: cursor, locale: locale))
            }
            cursor += clip.duration
        }
        guard hasAudio else { throw CaptionRecognitionError.noAudio }
        guard !output.isEmpty else { throw CaptionRecognitionError.noSpeech }
        return output
    }

    private static func transcribeChunk(source: AVAssetTrack, range: CMTimeRange,
                                        recognizer: SFSpeechRecognizer) async throws -> [(String, Double, Double)] {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CaptionRecognitionError.audioExport
        }
        try track.insertTimeRange(range, of: source, at: .zero)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw CaptionRecognitionError.audioExport
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("caption_\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }
        exporter.outputURL = temporary
        exporter.outputFileType = .m4a
        await withCheckedContinuation { continuation in
            exporter.exportAsynchronously { continuation.resume() }
        }
        try Task.checkCancellation()
        guard exporter.status == .completed else { throw exporter.error ?? CaptionRecognitionError.audioExport }

        let request = SFSpeechURLRecognitionRequest(url: temporary)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        do {
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[(String, Double, Double)], Error>) in
                let lock = NSLock()
                var finished = false
                recognizer.recognitionTask(with: request) { result, error in
                    lock.lock(); defer { lock.unlock() }
                    guard !finished else { return }
                    // 같은 콜백에 최종 결과와 오류가 함께 오면 유효한 최종 결과를 우선합니다.
                    if let result, result.isFinal, !result.bestTranscription.segments.isEmpty {
                        finished = true
                        continuation.resume(returning: result.bestTranscription.segments.map { ($0.substring, $0.timestamp, $0.duration) })
                    } else if let error {
                        finished = true
                        continuation.resume(throwing: error)
                    } else if result?.isFinal == true {
                        finished = true
                        continuation.resume(returning: [])
                    }
                }
            }
        } catch {
            try Task.checkCancellation()
            if CaptionRecognitionPolicy.isNoSpeech(error) { return [] }
            // 실제 서비스/권한/파일 오류까지 음성 없음으로 숨기지 않습니다.
            throw error
        }
    }
}

enum ObjectTrackingError: LocalizedError {
    case unavailable, lost, changed
    var errorDescription: String? {
        switch self {
        case .unavailable: return "추적할 영상 구간을 읽을 수 없습니다."
        case .lost: return "선택한 위치에서 피사체를 계속 추적하지 못했습니다. 피사체의 중앙에 레이어를 놓고 다시 시도하세요."
        case .changed: return "추적 중 프로젝트가 변경되어 결과를 적용하지 않았습니다."
        }
    }
}

enum ObjectTracker {
    static func positions(asset: AVAsset, videoComposition: AVVideoComposition,
                          from: Double, to: Double, center: CGPoint, boxSize: Double) throws -> [MotionPoint] {
        guard to > from + 0.05 else { throw ObjectTrackingError.unavailable }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = videoComposition
        generator.appliesPreferredTrackTransform = false
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let width = min(0.8, max(0.05, boxSize)), height = width
        let rect = CGRect(x: min(1 - width, max(0, center.x - width / 2)),
                          y: min(1 - height, max(0, 1 - center.y - height / 2)), width: width, height: height)
        let request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: rect))
        request.trackingLevel = .accurate
        let handler = VNSequenceRequestHandler()
        var result = [MotionPoint(time: from, x: center.x, y: center.y)]
        var time = from
        while time < to {
            try Task.checkCancellation()
            let frame = try generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil)
            try handler.perform([request], on: frame)
            guard let observation = request.results?.first as? VNDetectedObjectObservation, observation.confidence >= 0.25 else { throw ObjectTrackingError.lost }
            request.inputObservation = observation
            if time > from {
                let box = observation.boundingBox
                result.append(MotionPoint(time: time, x: min(1, max(0, box.midX)), y: min(1, max(0, 1 - box.midY))))
            }
            time += 0.1
        }
        return result
    }
}

enum AudioPitchError: LocalizedError {
    case unsupported, rendering, changed
    var errorDescription: String? {
        switch self {
        case .unsupported: return "이 오디오 파일은 음성 변조를 지원하지 않습니다."
        case .rendering: return "오디오 변조 파일을 만들지 못했습니다."
        case .changed: return "오디오가 변경되어 변조 결과를 적용하지 않았습니다."
        }
    }
}

enum AudioPitchRenderer {
    static func render(source: URL, destination: URL, semitones: Double, noiseReduction: Double) throws {
        let input = try AVAudioFile(forReading: source)
        guard input.length > 0, let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
              sampleRate: input.processingFormat.sampleRate, channels: input.processingFormat.channelCount, interleaved: false) else { throw AudioPitchError.unsupported }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        pitch.pitch = Float(max(-12, min(12, semitones)) * 100)
        engine.attach(player); engine.attach(pitch)
        engine.connect(player, to: pitch, format: format)
        if noiseReduction > 0 {
            let equalizer = AVAudioUnitEQ(numberOfBands: 1)
            let band = equalizer.bands[0]
            band.filterType = .highPass; band.frequency = 80; band.bypass = false
            let description = AudioComponentDescription(componentType: kAudioUnitType_Effect,
                componentSubType: kAudioUnitSubType_DynamicsProcessor,
                componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
            let gate = AVAudioUnitEffect(audioComponentDescription: description)
            engine.attach(equalizer); engine.attach(gate)
            engine.connect(pitch, to: equalizer, format: format)
            engine.connect(equalizer, to: gate, format: format)
            engine.connect(gate, to: engine.mainMixerNode, format: format)
            let amount = Float(min(1, max(0, noiseReduction)))
            let parameters: [(AudioUnitParameterID, Float)] = [
                (kDynamicsProcessorParam_Threshold, 20), (kDynamicsProcessorParam_HeadRoom, 40),
                (kDynamicsProcessorParam_ExpansionRatio, 1 + amount * 3),
                (kDynamicsProcessorParam_ExpansionThreshold, -55 + amount * 20),
                (kDynamicsProcessorParam_AttackTime, 0.005), (kDynamicsProcessorParam_ReleaseTime, 0.15)
            ]
            for (id, value) in parameters {
                guard AudioUnitSetParameter(gate.audioUnit, id, kAudioUnitScope_Global, 0, value, 0) == noErr else { throw AudioPitchError.rendering }
            }
        } else { engine.connect(pitch, to: engine.mainMixerNode, format: format) }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount) else { throw AudioPitchError.rendering }
        let output = try AVAudioFile(forWriting: destination, settings: format.settings)
        player.scheduleFile(input, at: nil)
        try engine.start(); player.play()
        defer { player.stop(); engine.stop(); engine.disableManualRenderingMode() }
        var retries = 0
        while engine.manualRenderingSampleTime < input.length {
            let remaining = input.length - engine.manualRenderingSampleTime
            let frames = AVAudioFrameCount(min(AVAudioFramePosition(buffer.frameCapacity), remaining))
            switch try engine.renderOffline(frames, to: buffer) {
            case .success:
                retries = 0
                guard buffer.frameLength > 0 else { throw AudioPitchError.rendering }
                try output.write(from: buffer)
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                retries += 1
                if retries > 100 { throw AudioPitchError.rendering }
            case .error: throw AudioPitchError.rendering
            @unknown default: throw AudioPitchError.rendering
            }
        }
    }
}

final class SpeechFileWriter {
    private let synthesizer = AVSpeechSynthesizer()
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var finished = false

    func render(text: String, language: String, destination: URL) async throws {
        guard let voice = AVSpeechSynthesisVoice(language: language) else { throw CaptionRecognitionError.voiceUnavailable }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            synthesizer.write(utterance) { [self] buffer in
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer else {
                    finished = true; continuation.resume(throwing: CaptionRecognitionError.audioExport); return
                }
                if pcm.frameLength == 0 {
                    finished = true
                    let wroteAudio = file != nil
                    file = nil
                    if wroteAudio { continuation.resume() }
                    else { continuation.resume(throwing: CaptionRecognitionError.audioExport) }
                    return
                }
                do {
                    if file == nil { file = try AVAudioFile(forWriting: destination, settings: pcm.format.settings) }
                    try file?.write(from: pcm)
                } catch {
                    finished = true; file = nil; continuation.resume(throwing: error)
                }
            }
        }
    }
}
