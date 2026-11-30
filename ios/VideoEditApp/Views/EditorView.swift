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
private struct EditorSnackbarNotice: Identifiable {
    let id = UUID()
    let message: String
    let icon: String
}

private enum PreviewPreparationError: LocalizedError {
    case itemFailed, timedOut

    var errorDescription: String? {
        switch self {
        case .itemFailed: "미리보기 영상을 준비하지 못했습니다."
        case .timedOut: "미리보기 영상 준비 시간이 초과되었습니다."
        }
    }
}

private enum CaptionRecognitionError: LocalizedError {
    case permission, unavailable, voiceUnavailable, audioExport, projectChanged
    var errorDescription: String? {
        switch self {
        case .permission: return "자동 자막을 사용하려면 음성 인식 권한이 필요합니다."
        case .unavailable: return "이 기기에서 선택한 언어의 온디바이스 음성 인식을 사용할 수 없습니다."
        case .voiceUnavailable: return "이 기기에서 선택한 언어의 음성을 사용할 수 없습니다."
        case .audioExport: return "영상의 음성을 자동 자막용으로 읽을 수 없습니다."
        case .projectChanged: return "자막을 만드는 동안 영상이 변경되어 결과를 적용하지 않았습니다."
        }
    }
}

@MainActor
private enum OnDeviceCaptions {
    static func transcribe(clips: [EditClip], projectID: UUID, library: ProjectLibrary, locale: String) async throws -> [SubtitleCue] {
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard permission == .authorized else { throw CaptionRecognitionError.permission }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else { throw CaptionRecognitionError.unavailable }
        var output: [SubtitleCue] = []
        var cursor = 0.0
        for clip in clips {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: library.mediaURL(for: clip, projectID: projectID))
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { cursor += clip.duration; continue }
            let available = try await source.load(.timeRange)
            let from = max(clip.start, available.start.seconds), to = min(clip.end, available.end.seconds)
            guard to > from else { cursor += clip.duration; continue }
            let composition = AVMutableComposition()
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CaptionRecognitionError.audioExport }
            try track.insertTimeRange(CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600)), of: source, at: .zero)
            guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else { throw CaptionRecognitionError.audioExport }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("caption_\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: temporary) }
            exporter.outputURL = temporary; exporter.outputFileType = .m4a
            await withCheckedContinuation { continuation in exporter.exportAsynchronously { continuation.resume() } }
            guard exporter.status == .completed else { throw exporter.error ?? CaptionRecognitionError.audioExport }
            let request = SFSpeechURLRecognitionRequest(url: temporary)
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            let segments: [(String, Double, Double)] = try await withCheckedThrowingContinuation { continuation in
                let lock = NSLock()
                var finished = false
                recognizer.recognitionTask(with: request) { result, error in
                    lock.lock(); defer { lock.unlock() }
                    guard !finished else { return }
                    if let error { finished = true; continuation.resume(throwing: error); return }
                    if let result, result.isFinal {
                        finished = true
                        continuation.resume(returning: result.bestTranscription.segments.map { ($0.substring, $0.timestamp, $0.duration) })
                    }
                }
            }
            let rate = min(10, max(0.25, clip.speed))
            for (text, time, duration) in segments {
                let start = cursor + (from - clip.start + time) / rate
                let end = min(cursor + clip.duration, start + max(0.1, duration / rate))
                guard start.isFinite, end.isFinite, end > start, !text.isEmpty else { continue }
                if let last = output.last, start - last.end <= 0.6, end - last.start <= 4 {
                    output[output.count - 1] = SubtitleCue(start: last.start, end: end, text: last.text + (locale.hasPrefix("ja") ? "" : " ") + text)
                } else { output.append(SubtitleCue(start: start, end: end, text: text)) }
            }
            cursor += clip.duration
        }
        return output
    }
}

private enum ObjectTrackingError: LocalizedError {
    case unavailable, lost, changed
    var errorDescription: String? {
        switch self {
        case .unavailable: return "추적할 영상 구간을 읽을 수 없습니다."
        case .lost: return "선택한 위치에서 피사체를 계속 추적하지 못했습니다. 피사체의 중앙에 레이어를 놓고 다시 시도하세요."
        case .changed: return "추적 중 프로젝트가 변경되어 결과를 적용하지 않았습니다."
        }
    }
}

private enum ObjectTracker {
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

private enum AudioPitchError: LocalizedError {
    case unsupported, rendering, changed
    var errorDescription: String? {
        switch self {
        case .unsupported: return "이 오디오 파일은 음성 변조를 지원하지 않습니다."
        case .rendering: return "오디오 변조 파일을 만들지 못했습니다."
        case .changed: return "오디오가 변경되어 변조 결과를 적용하지 않았습니다."
        }
    }
}

private enum AudioPitchRenderer {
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

private final class SpeechFileWriter {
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

@available(iOS 18.0, *)
private struct SubtitleTranslationView: View {
    let items: [CanvasOverlay]
    let onApply: ([CanvasOverlay], [String], Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sourceLanguage = "ko"
    @State private var targetLanguage = "en"
    @State private var keepOriginal = true
    @State private var configuration: TranslationSession.Configuration?
    @State private var isTranslating = false
    @State private var errorMessage: String?

    private let languages = [("ko", "한국어"), ("en", "English"), ("ja", "日本語")]

    var body: some View {
        NavigationStack {
            Form {
                Section("언어") {
                    Picker("원본 언어", selection: $sourceLanguage) {
                        ForEach(languages, id: \.0) { language in Text(language.1).tag(language.0) }
                    }
                    Picker("번역 언어", selection: $targetLanguage) {
                        ForEach(languages, id: \.0) { language in Text(language.1).tag(language.0) }
                    }
                }
                Section("번역 결과") {
                    Toggle("원본과 번역 함께 표시", isOn: $keepOriginal)
                    Text("표시 중인 텍스트 \(items.count)개를 번역합니다. 기기에 필요한 언어가 없으면 다운로드 안내가 표시될 수 있습니다.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if isTranslating { ProgressView("자막 번역 중…") }
                Button("번역 적용") {
                    isTranslating = true; errorMessage = nil
                    configuration = TranslationSession.Configuration(source: Locale.Language(identifier: sourceLanguage), target: Locale.Language(identifier: targetLanguage))
                }.disabled(isTranslating || items.isEmpty || sourceLanguage == targetLanguage)
            }
            .navigationTitle("자막 번역")
            .toolbar { ToolbarItem(placement: .cancellationAction) { EditorHeaderActionButton(.cancel, label: "자막 번역 취소") { dismiss() }.disabled(isTranslating) } }
            .translationTask(configuration) { session in
                do {
                    var translated: [String] = []
                    for item in items {
                        try Task.checkCancellation()
                        let result = try await session.translate(item.text ?? "")
                        translated.append(result.targetText)
                    }
                    onApply(items, translated, keepOriginal)
                    isTranslating = false
                    dismiss()
                } catch {
                    errorMessage = error.localizedDescription
                    configuration = nil
                    isTranslating = false
                }
            }
            .alert("번역할 수 없습니다", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("확인", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }
}

private struct SubtitleDocument: FileDocument {
    static var readableContentTypes: [UTType] { [UTType(filenameExtension: "srt") ?? .plainText, .plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else { throw SubtitleError.invalidFile }
        self.text = text
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

@MainActor
private enum TimelineThumbnailCache {
    static let images: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 120
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
}

private final class WaveformBox: NSObject {
    let value: AudioWaveform
    init(_ value: AudioWaveform) { self.value = value }
}

@MainActor
private enum TimelineWaveformCache {
    static let values: NSCache<NSString, WaveformBox> = {
        let cache = NSCache<NSString, WaveformBox>()
        cache.countLimit = 80
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private static var pending: [URL: Task<AudioWaveform?, Never>] = [:]

    // 분할된 여러 클립이 같은 원본을 표시할 때 디코딩 작업을 공유합니다.
    static func waveform(for url: URL) async -> AudioWaveform? {
        let key = url.path as NSString
        if let cached = values.object(forKey: key) { return cached.value }
        if let task = pending[url] { return await task.value }
        let task = Task.detached(priority: .utility) { try? await AudioWaveform.read(url: url) }
        pending[url] = task
        let result = await task.value
        pending[url] = nil
        if let result {
            values.setObject(WaveformBox(result), forKey: key, cost: result.peaks.count * MemoryLayout<Float>.size)
        }
        return result
    }
}

private struct AudioWaveformView: View {
    let url: URL
    let sourceStart: Double
    let sourceLength: Double
    var progress: Double? = nil
    var showsStatus = false
    var tint: Color? = nil
    var barSpacing: CGFloat = 3
    @State private var waveform: AudioWaveform?
    @State private var failed = false

    var body: some View {
        Canvas { context, size in
            guard let waveform, !waveform.peaks.isEmpty, waveform.duration > 0, sourceLength > 0, size.width > 1 else { return }
            let count = max(1, min(640, Int(size.width / max(1, barSpacing))))
            var path = Path()
            var played = Path()
            for index in 0..<count {
                let lower = sourceStart + sourceLength * Double(index) / Double(count)
                let upper = sourceStart + sourceLength * Double(index + 1) / Double(count)
                let peak = waveform.peak(from: lower, to: upper)
                let height = max(1, CGFloat(sqrt(max(0, peak))) * max(1, size.height - 6))
                let x = (CGFloat(index) + 0.5) * size.width / CGFloat(count)
                path.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                path.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                if let progress, Double(x / size.width) <= progress {
                    played.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                    played.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                }
            }
            let color = tint ?? (showsStatus ? AppTheme.secondaryText.opacity(0.55) : .white.opacity(0.28))
            context.stroke(path, with: .color(color), lineWidth: min(1.5, barSpacing * 0.7))
            context.stroke(played, with: .color(AppTheme.audio), lineWidth: 1.5)
        }
        .overlay {
            if showsStatus && waveform == nil {
                Text(failed ? "표시할 음성이 없습니다" : "파형 불러오는 중…").font(.system(size: 11))
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }
        .allowsHitTesting(false)
        .task(id: url) {
            waveform = nil
            failed = false
            let value = await TimelineWaveformCache.waveform(for: url)
            guard !Task.isCancelled else { return }
            guard let value else { failed = true; return }
            waveform = value
        }
    }
}

private struct ClipThumbnailStrip: View {
    let url: URL
    let start: Double
    let end: Double
    @State private var images: [UIImage] = []

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width / CGFloat(max(images.count, 1)), height: geometry.size.height)
                        .clipped()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .task(id: "\(url.path)-\(start)-\(end)") {
            let key = "\(url.path)-\(start)-\(end)" as NSString
            if let cached = TimelineThumbnailCache.images.object(forKey: key) as? [UIImage] {
                images = cached
                return
            }
            images = []
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 120, height: 120)
            for index in 0..<4 {
                if Task.isCancelled { return }
                let seconds = start + (end - start) * (Double(index) + 0.5) / 4
                if let (image, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)), !Task.isCancelled {
                    images.append(UIImage(cgImage: image))
                }
            }
            if !Task.isCancelled && !images.isEmpty {
                let cost = images.reduce(0) { total, image in total + (image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0) }
                TimelineThumbnailCache.images.setObject(images as NSArray, forKey: key, cost: cost)
            }
        }
    }
}

// AVPlayerLayer는 시스템 재생 버튼과 편집기 재생 버튼의 충돌을 방지합니다.
private final class EditorPlayerSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
private struct EditorPlayerView: UIViewRepresentable {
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

private struct ArtworkPreview: View {
    let item: CanvasOverlay
    let size: CGSize
    let fontSize: CGFloat?
    let gifURL: URL?
    let time: Double
    @State private var frames: [(CGImage, Double)] = []
    @State private var loadedGIFURL: URL?
    // 드래그 중 같은 래스터를 재사용하고, 서식 변경 시 이전 이미지가 남지 않도록 합니다.
    private var renderSize: CGSize {
        let width = max(64, (size.width * 2 / 64).rounded(.up) * 64)
        let aspect = size.width > 0 ? size.height / size.width : 1
        return CGSize(width: width, height: max(1, (width * aspect).rounded()))
    }

    var body: some View {
        Color.clear.overlay {
            if let gifURL {
                if loadedGIFURL == gifURL, let index = GIFFrames.frameIndex(frames, at: time) {
                    Image(uiImage: OverlayArtwork.previewImage(for: item, size: renderSize, fontSize: nil,
                                                                importedFrame: frames[index].0, frameIndex: index))
                        .resizable().scaledToFit()
                } else if loadedGIFURL == gifURL {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white)
                }
            } else {
                // 비동기 @State 이미지 대신 현재 값에 대응하는 래스터를 즉시 표시합니다.
                Image(uiImage: OverlayArtwork.previewImage(
                    for: item, size: renderSize,
                    fontSize: fontSize.map { $0 * renderSize.width / max(1, size.width) }
                )).resizable().scaledToFit()
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: gifURL) {
            guard let gifURL else { frames = []; loadedGIFURL = nil; return }
            // 파일 프레임 디코딩은 UI 스레드 밖에서 수행합니다.
            let decoded = await Task.detached(priority: .userInitiated) { GIFFrames.load(gifURL) }.value
            guard !Task.isCancelled else { return }
            frames = decoded
            loadedGIFURL = gifURL
        }
    }
}

private struct EditingPreviewSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0 && next.height > 0 { value = next }
    }
}

enum MainClipTool: String {
    case actions = "영상 편집"
    case speed = "속도"
    case rotation = "회전 · 반전"
    case order = "클립 순서"
    case more = "더보기"

    var parent: MainClipTool? {
        switch self {
        case .actions: return nil
        case .order: return .more
        case .more, .speed, .rotation: return .actions
        }
    }
}

// 전역 편집 화면에 들어가기 직전의 메뉴와 선택 상태를 기억합니다.
private struct EditorToolReturnRoute {
    let activeTool: String
    let mainTool: MainClipTool?
    let clipID: UUID?
    let track: TrackKind?
    let overlayID: UUID?
    let pipID: UUID?
    let inspectorOpen: Bool
}

private struct OriginalAudioReconnectRequest: Equatable {
    let clipID: UUID
    let preferredCueID: UUID?
    let expected: AudioCue
    let related: [AudioCue]
    let sourceOffset: Double?
    let requiresConfirmation: Bool
    let message: String
    var isRestoring: Bool { related.isEmpty }
    var actionTitle: String { isRestoring ? "원본 소리 복원" : "재연결" }
}

private enum TrackKind: Hashable {
    case overlay(UUID), pip(UUID), cue(UUID), music

    var storageID: String {
        switch self {
        case .overlay(let id): return "overlay:" + id.uuidString
        case .pip(let id): return "pip:" + id.uuidString
        case .cue(let id): return "cue:" + id.uuidString
        case .music: return "music"
        }
    }
}
private struct StudioTrack: Identifiable {
    var id: TrackKind
    var title: String
    var icon: String
    var color: Color
    var start: Double
    var end: Double
    var editableEdges: Bool
    var laneID: TrackKind? = nil
    var rowID: TrackKind { laneID ?? id }
}

// 타임라인 행과 실제 편집 대상 클립을 구분합니다.
private struct StudioLane: Identifiable {
    let id: TrackKind
    let clips: [StudioTrack]
    var title: String { clips.first?.title ?? "" }
    var icon: String { clips.first?.icon ?? "waveform" }
    var color: Color { clips.first?.color ?? AppTheme.audio }
}
private enum TimelineAudioLaneHeight: Int, CaseIterable {
    case compact, standard, expanded

    var points: CGFloat {
        switch self {
        case .compact: return 50
        case .standard: return 68
        case .expanded: return 104
        }
    }

    var title: String {
        switch self {
        case .compact: return "작게"
        case .standard: return "기본"
        case .expanded: return "크게"
        }
    }

    var next: Self { Self(rawValue: (rawValue + 1) % Self.allCases.count) ?? .standard }
}

private struct TimelineAudioMedia {
    let file: String
    let range: AudioEditorRange
    let cue: AudioCue?
}

// 세로 정렬 드래그는 시간 이동 드래그와 별개의 상태입니다.
private struct TrackRowDrag {
    let id: TrackKind
    let order: [String]
    let rowPitches: [CGFloat]
    let startIndex: Int
    var targetIndex: Int
}

private struct TrackDrag {
    var id: TrackKind
    var start: Double
    var end: Double
    var leading: Bool? = nil
    var delta: Double = 0

    // 오디오 이외의 막대와 오버레이 미리보기가 동일한 이동/트림 경계를 사용합니다.
    func displayRange(duration: Double) -> ClosedRange<Double> {
        if let leading {
            return TimelineMath.trimmed(start: start, end: end, delta: delta, leading: leading, duration: duration)
        }
        return TimelineMath.movedRange(start: start, end: end, delta: delta, within: 0...duration)
    }
}

// 메인 액터의 제스처/프레임 작업에서만 접근합니다.
// 큐 자체는 표시 상태가 아니므로 SwiftUI 전체 레이아웃을 매번 무효화하지 않습니다.
private final class TimelineScrubFrameState {
    var queue = PreviewScrubQueue()
    var task: Task<Void, Never>?
    var generation = UUID()
    var usedDecoder = false
}

// 글꼴 가져오기 전용 요청입니다. 파일 앱을 연 뒤 선택 대상이 바뀌어도 다른 객체에 적용하지 않습니다.
private struct FontImportRequest: Identifiable {
    let id = UUID()
    let projectID: UUID
    let overlayID: UUID
}

// 다른 SwiftUI 파일 가져오기 모디파이어와 충돌하지 않도록 전용 UIKit 선택기를 사용합니다.
private struct EditorDocumentPicker: UIViewControllerRepresentable {
    var contentTypes: [UTType] = [.font, .data]
    let onSelect: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // 일부 파일 제공자는 파일 형식을 일반 데이터로 보고합니다.
        // 선택 후 글꼴/이미지의 실제 형식을 각각 검증합니다.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: EditorDocumentPicker
        private var completed = false

        init(parent: EditorDocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !completed else { return }
            completed = true
            if let url = urls.first { parent.onSelect(url) }
            else { parent.onCancel() }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !completed else { return }
            completed = true
            parent.onCancel()
        }
    }
}

// 탐색 정보는 편집 세션에서만 유지합니다. 프로젝트 데이터/Undo에는 포함되지 않습니다.
struct EditorBrowseKey: Hashable {
    var page: String
    var category: String = ""
    var search: String = ""
}

struct EditorBrowseFilter: Equatable {
    var category: String
    var query = ""
    var searchVisible = false
}

struct EditorBrowseMemory {
    var effect = EditorBrowseFilter(category: "인기")
    var color = EditorBrowseFilter(category: "인기")
    var transition = EditorBrowseFilter(category: "인기")
    var sticker = EditorBrowseFilter(category: "인기")
    var font = EditorBrowseFilter(category: "")
    var audio: [String: EditorBrowseFilter] = [:]
    var audioFavoritesScope = "즐겨찾기"
    var audioSelection: [String: String] = [:]
    var canvasVisited = false
    var textAnimationTab = "인"
    var stickerAnimationTab = "인"
    var appliedEffectSelection: [UUID: UUID] = [:]
    var effectAppliedTabs: [UUID: Bool] = [:]
    var transitionTabs: [String: String] = [:]
    // 항목 위치는 화면 자체를 다시 렌더링할 필요가 없는 정보입니다.
    // 필터/검색은 @State로 갱신하고 스크롤 쓰기는 이 세션의 가벼운 참조 저장소에만 기록합니다.
    private final class AnchorStore {
        var anchors: [EditorBrowseKey: String] = [:]
        var recentKeys: [EditorBrowseKey] = []
    }
    private let positions = AnchorStore()
    static let maxContexts = 128

    init() {}

    func anchor(for key: EditorBrowseKey, validIDs: [String]? = nil) -> String? {
        guard let id = positions.anchors[key], validIDs?.contains(id) != false else { return nil }
        return id
    }

    // 뷰가 사라지면서 nil을 보내더라도 마지막 유효한 항목을 보존합니다.
    func remember(_ id: String?, for key: EditorBrowseKey, validIDs: [String]? = nil) {
        guard let id, validIDs?.contains(id) != false else { return }
        guard positions.anchors[key] != id else { return }
        positions.anchors[key] = id
        positions.recentKeys.removeAll { $0 == key }
        positions.recentKeys.append(key)
        while positions.recentKeys.count > Self.maxContexts {
            let oldest = positions.recentKeys.removeFirst()
            positions.anchors.removeValue(forKey: oldest)
        }
    }

    static func validEffectSelection(selected: UUID?, browsing: UUID?, available: [UUID]) -> UUID? {
        [selected, browsing].compactMap { $0 }.first { available.contains($0) }
    }

    func audioFilter(for page: String) -> EditorBrowseFilter {
        audio[page] ?? EditorBrowseFilter(category: "전체")
    }
}

// iOS 17의 안정적인 항목 ID 기준 복원. 분류/검색별 ScrollView만 새로 만들고
// 입력 필드, 초안, 미리보기 플레이어의 정체성은 바꾸지 않습니다.
extension View {
    @ViewBuilder
    func editorBrowsePosition(_ memory: Binding<EditorBrowseMemory>, key: EditorBrowseKey,
                              validIDs: [String]? = nil, anchor: UnitPoint = .top,
                              preserveViewIdentity: Bool = false) -> some View {
        let position = Binding<String?>(get: {
            memory.wrappedValue.anchor(for: key, validIDs: validIDs) ?? validIDs?.first
        }, set: { id in
            memory.wrappedValue.remember(id, for: key, validIDs: validIDs)
        })
        if preserveViewIdentity {
            self.scrollPosition(id: position, anchor: anchor)
        } else {
            self.scrollPosition(id: position, anchor: anchor).id(key)
        }
    }
}

private struct TextFontBrowser: View {
    let choices: [TextFontChoice]
    let current: CanvasOverlay
    let onSelect: (TextFontChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @Binding var search: String
    @Binding var browseMemory: EditorBrowseMemory

    private var visibleChoices: [TextFontChoice] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return choices }
        return choices.filter { $0.title.localizedCaseInsensitiveContains(query) || ($0.name ?? "").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(visibleChoices) { choice in
                        VStack(spacing: 0) {
                            Button {
                                onSelect(choice)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(choice.title).font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(AppTheme.primaryText)
                                        Text(current.text?.isEmpty == false ? String((current.text ?? "").prefix(22)) : "Aa 한글 日本語")
                                            .font(choice.name.map { Font.custom($0, size: 23) } ?? Font.system(size: 23, weight: .semibold))
                                            .foregroundStyle(AppTheme.primaryText).lineLimit(1)
                                    }
                                    Spacer()
                                    if choice.file != nil {
                                        Image(systemName: "doc").foregroundStyle(AppTheme.secondaryText).accessibilityLabel("가져온 글꼴")
                                    }
                                    if choice.matches(current) { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                                }.contentShape(Rectangle()).padding(.vertical, 4)
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(choice.matches(current) ? .isSelected : [])
                            Divider()
                        }.id(choice.id)
                    }
                }.scrollTargetLayout().padding(.horizontal, 16)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "font.all", search: search),
                                   validIDs: visibleChoices.map(\.id), preserveViewIdentity: true)
                .scrollDismissesKeyboard(.interactively)
            .searchable(text: $search, prompt: "글꼴 검색")
            .navigationTitle("모든 글꼴")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        }
    }
}

// 스티커 편집 패널의 크기는 화면 크기에 비례하고, 작은 화면에서는 양쪽의 최소 공간을 우선합니다.
enum StickerPanelLayout {
    static func fraction(_ stored: Double, available: CGFloat, landscape: Bool, translation: CGFloat = 0) -> CGFloat {
        let fallback = landscape ? 0.55 : 0.65
        let defaultValue = CGFloat(fallback)
        let safe = stored.isFinite ? CGFloat(stored) : defaultValue
        guard available.isFinite, available > 0 else { return defaultValue }
        let minimumPanel: CGFloat = landscape ? 280 : 220
        let minimumPreview: CGFloat = landscape ? 160 : 125
        let minimum = min(defaultValue, max(0.4, minimumPanel / available))
        let maximum = max(minimum, min(landscape ? 0.75 : 0.8, 1 - minimumPreview / available))
        let base = min(maximum, max(minimum, safe))
        let movement = translation.isFinite ? translation / available : 0
        return min(maximum, max(minimum, base - movement))
    }
}

// 오디오 추가 경로와 타임라인에서 선택한 트랙의 편집 도구를 분리합니다.
private enum AudioEditorTab: String, CaseIterable {
    case home = "오디오 추가", music = "음악", effects = "효과음", record = "녹음"
    case importFile = "가져오기", extract = "오디오 추출", favorites = "즐겨찾기"

    static let sources: [Self] = [.music, .effects, .record, .importFile, .extract, .favorites]

    var icon: String {
        switch self {
        case .home: "plus"
        case .music: "music.note"
        case .effects: "waveform"
        case .record: "mic.fill"
        case .importFile: "folder"
        case .extract: "film"
        case .favorites: "star"
        }
    }

    var subtitle: String {
        switch self {
        case .home: ""
        case .music: "배경 음악 추가"
        case .effects: "상황에 맞는 소리"
        case .record: "내 목소리 녹음"
        case .importFile: "기기의 음원 사용"
        case .extract: "영상에서 소리 추출"
        case .favorites: "저장한 음원"
        }
    }
}

private enum AudioEditTool: String {
    case volume = "음량", fade = "페이드", speed = "속도"
    case voice = "음성 변조 · 소음 완화", keyframe = "구간별 음량"
    case more = "오디오 더보기"
}

// 파형 자체는 실제 진폭을 표시하고, 페이드와 키프레임을 별도의 선/표식으로 그립니다.
private struct TimelineAudioAnnotationsView: View {
    let annotations: TimelineAudioAnnotations
    let slice: TimelineAudioSlice
    var activeFraction: Double? = nil

    var body: some View {
        Canvas { context, size in
            let start = slice.startFraction
            let end = slice.endFraction
            let fractionSpan = end - start
            guard fractionSpan > 0, size.width > 0, size.height > 0 else { return }
            let top: CGFloat = 4
            let bottom = max(top, size.height - 4)
            func x(_ fraction: Double) -> CGFloat {
                size.width * CGFloat((fraction - start) / fractionSpan)
            }
            func y(_ level: Double) -> CGFloat {
                bottom - CGFloat(level) * (bottom - top)
            }
            if annotations.fadeInFraction > 0 || annotations.fadeOutFraction > 0 {
                let corners = [annotations.fadeInFraction, 1 - annotations.fadeOutFraction]
                    .filter { $0 > start && $0 < end }.sorted()
                let positions = [start] + corners + [end]
                let line = Path { path in
                    path.move(to: CGPoint(x: 0, y: y(annotations.fadeLevel(at: start))))
                    for fraction in positions.dropFirst() {
                        path.addLine(to: CGPoint(x: x(fraction), y: y(annotations.fadeLevel(at: fraction))))
                    }
                }
                let shade = Path { path in
                    path.move(to: CGPoint(x: 0, y: top))
                    for fraction in positions {
                        path.addLine(to: CGPoint(x: x(fraction), y: y(annotations.fadeLevel(at: fraction))))
                    }
                    path.addLine(to: CGPoint(x: size.width, y: top))
                    path.closeSubpath()
                }
                context.fill(shade, with: .color(AppTheme.background.opacity(0.40)))
                context.stroke(line, with: .color(AppTheme.accent), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            for marker in annotations.keyframes where marker.fraction >= start && marker.fraction <= end {
                let center = slice.markerCenter(marker, in: size)
                let centerX = center.x
                let centerY = center.y
                let radius: CGFloat = 4
                let diamond = Path { path in
                    path.move(to: CGPoint(x: centerX, y: centerY - radius))
                    path.addLine(to: CGPoint(x: centerX + radius, y: centerY))
                    path.addLine(to: CGPoint(x: centerX, y: centerY + radius))
                    path.addLine(to: CGPoint(x: centerX - radius, y: centerY))
                    path.closeSubpath()
                }
                let active = activeFraction.map { CGFloat(abs($0 - marker.fraction)) * size.width / CGFloat(fractionSpan) <= 3 } == true
                context.fill(diamond, with: .color(active ? AppTheme.accent : Color.orange))
                context.stroke(diamond, with: .color(AppTheme.background), lineWidth: 1)
            }
        }.allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// 재생 위치에 따라 실제 파형의 색상과 커서를 갱신합니다.
private struct AudioWaveformScrubber: View {
    let url: URL
    let sourceStart: Double
    let sourceLength: Double
    let progress: Double
    var height: CGFloat = 54
    var onScrubbingChanged: (Bool) -> Void = { _ in }
    let seek: (Double) -> Void
    @State private var lastSeek: TimeInterval = 0
    @State private var dragProgress: Double?
    @GestureState private var dragging = false

    private var displayedProgress: Double {
        let value = dragProgress ?? progress
        return min(1, max(0, value.isFinite ? value : 0))
    }

    private func drag(to fraction: Double) {
        if dragProgress == nil { onScrubbingChanged(true) }
        dragProgress = fraction
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSeek >= 0.075 else { return }
        lastSeek = now
        seek(fraction)
    }

    private func finish(at fraction: Double) {
        if dragProgress == nil { onScrubbingChanged(true) }
        seek(fraction)
        dragProgress = nil
        lastSeek = 0
        onScrubbingChanged(false)
    }

    var body: some View {
        GeometryReader { geometry in
            let p = displayedProgress
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 9).fill(AppTheme.background)
                AudioWaveformView(url: url, sourceStart: sourceStart, sourceLength: sourceLength,
                                  progress: p, showsStatus: true)
                Rectangle().fill(AppTheme.accent).frame(width: 2)
                    .offset(x: max(0, min(geometry.size.width - 2, geometry.size.width * p)))
                    .allowsHitTesting(false)
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, active, transaction in
                        active = true; transaction.disablesAnimations = true
                    }
                    .onChanged { value in
                        guard geometry.size.width > 0 else { return }
                        drag(to: Double(min(1, max(0, value.location.x / geometry.size.width))))
                    }
                    .onEnded { value in
                        guard geometry.size.width > 0 else { return }
                        finish(at: Double(min(1, max(0, value.location.x / geometry.size.width))))
                    })
        }.frame(height: height)
            .onChange(of: dragging) { _, active in
                guard !active else { return }
                // 시스템이 제스처를 취소하더라도 마지막 위치를 반영하고 재생 상태를 복구합니다.
                DispatchQueue.main.async {
                    if !dragging, let fraction = dragProgress { finish(at: fraction) }
                }
            }
            .onDisappear {
                if dragProgress != nil {
                    dragProgress = nil
                    lastSeek = 0
                    onScrubbingChanged(false)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("오디오 파형 재생 위치")
            .accessibilityValue("\(Int(displayedProgress * 100))퍼센트")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: finish(at: min(1, displayedProgress + 0.05))
                case .decrement: finish(at: max(0, displayedProgress - 0.05))
                @unknown default: break
                }
            }
    }
}

// 슬라이더를 움직이는 동안 수치만 갱신하고 손을 뗄 때 한 번만 프로젝트를 수정합니다.
private struct AudioValueSlider: View {
    let title: String
    let value: Double
    let bounds: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    let commit: (Double) -> Void
    @State private var draft: Double?
    @State private var editing = false

    private var displayed: Double {
        let candidate = draft ?? value
        return min(bounds.upperBound, max(bounds.lowerBound, candidate.isFinite ? candidate : bounds.lowerBound))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(format(displayed)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.accent)
            }
            Slider(value: Binding(get: { displayed }, set: { next in
                if editing { draft = next }
                else { commit(next) }
            }), in: bounds, step: step, onEditingChanged: { active in
                if active { draft = displayed; editing = true }
                else {
                    let next = displayed
                    editing = false; draft = nil
                    if abs(next - value) > 0.0001 { commit(next) }
                }
            }).tint(AppTheme.accent).accessibilityLabel(title)
        }
    }
}

// 실제 파형 위에 음량의 시작/끝 변화 구간을 표시합니다.
private struct AudioFadeSettings: View {
    let range: AudioEditorRange
    let fadeIn: Double
    let fadeOut: Double
    let preview: (Double, Double) -> Void
    let commit: (Double, Double) -> Void
    @State private var draftIn: Double?
    @State private var draftOut: Double?
    @State private var editingIn = false
    @State private var editingOut = false

    private var limit: Double { max(0.001, min(10, range.duration / 2)) }
    private var incoming: Double { min(limit, max(0, draftIn ?? fadeIn)) }
    private var outgoing: Double { min(limit, max(0, draftOut ?? fadeOut)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("시작 / 끝 음량 변화").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    draftIn = nil; draftOut = nil
                    commit(0, 0)
                } label: {
                    Label("초기화", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium))
                        .frame(minHeight: 36)
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            fadeSlider(leading: true)
            fadeSlider(leading: false)
            Text("타임라인에서 변화를 바로 확인하세요. 손을 떼면 소리에 적용됩니다. 각 길이는 클립의 절반, 최대 10초까지 가능합니다.")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
    }

    private func fadeSlider(leading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(leading ? "페이드 인 · 서서히 커지기" : "페이드 아웃 · 서서히 작아지기")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Text(String(format: "%.2f초", leading ? incoming : outgoing))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.accent)
            }
            Slider(value: Binding(
                get: { leading ? incoming : outgoing },
                set: { value in
                    if leading {
                        if editingIn { draftIn = value; preview(value, outgoing) } else { commit(value, outgoing) }
                    } else {
                        if editingOut { draftOut = value; preview(incoming, value) } else { commit(incoming, value) }
                    }
                }), in: 0...limit, onEditingChanged: { active in
                    if leading {
                        if active { draftIn = incoming; editingIn = true }
                        else {
                            let value = incoming
                            editingIn = false; draftIn = nil
                            commit(value, outgoing)
                        }
                    } else {
                        if active { draftOut = outgoing; editingOut = true }
                        else {
                            let value = outgoing
                            editingOut = false; draftOut = nil
                            commit(incoming, value)
                        }
                    }
                }).tint(AppTheme.accent)
                .accessibilityLabel(leading ? "페이드 인" : "페이드 아웃")
        }
    }
}

// 속도는 패널에 진입한 시점의 클립을 기준으로 계산하고 완료 버튼에서만 저장합니다.
// 배속 바 전체를 터치 영역으로 사용하고 터치 절대 위치에서 배속을 계산합니다.
private struct MainClipRateSlider: View {
    let rate: Double
    let onChange: (Double) -> Void
    private let thumbDiameter: CGFloat = 24

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - thumbDiameter)
            let inset = thumbDiameter / 2
            let fraction = CGFloat(MainClipSpeedDraft.normalizedPosition(forRate: rate))
            ZStack(alignment: .leading) {
                Capsule().fill(AppTheme.elevated)
                    .frame(width: width, height: 6)
                    .offset(x: inset)
                Capsule().fill(AppTheme.accent)
                    .frame(width: width * fraction, height: 6)
                    .offset(x: inset)
                Circle().fill(AppTheme.accent)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .overlay(Circle().strokeBorder(AppTheme.accentForeground.opacity(0.7), lineWidth: 1))
                    .offset(x: width * fraction)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { touch in
                    update(at: touch.location.x, width: width)
                }
                .onEnded { touch in
                    // 손을 뗀 마지막 좌표도 반영하여 마지막 값이 누락되지 않게 합니다.
                    update(at: touch.location.x, width: width)
                })
            .transaction { $0.animation = nil }
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("영상 속도")
        .accessibilityValue(String(format: "%.2f배", rate))
        .accessibilityAdjustableAction { direction in
            let next: Double
            switch direction {
            case .increment: next = rate + MainClipSpeedDraft.rateStep
            case .decrement: next = rate - MainClipSpeedDraft.rateStep
            @unknown default: return
            }
            onChange(MainClipSpeedDraft.rate(atNormalizedPosition: MainClipSpeedDraft.normalizedPosition(forRate: next)))
        }
        .accessibilityIdentifier("editor.mainClipSpeed.slider")
    }

    private func update(at x: CGFloat, width: CGFloat) {
        guard width > 0, x.isFinite else { return }
        onChange(MainClipSpeedDraft.rate(atNormalizedPosition: Double((x - thumbDiameter / 2) / width)))
    }
}

// 원본 프레임 위에서만 크롭 초안을 수정합니다. 완료하기 전에는 프로젝트를 변경하지 않습니다.
private struct MainClipCropEditor: View {
    let url: URL
    let time: Double
    let finish: (EditClip?, Bool) -> Void
    let canApplyAll: Bool
    @State private var allClips = false
    @State private var draft: ClipCropDraft
    @State private var frame: UIImage?
    @State private var sourceSize: CGSize = .zero
    @State private var loadError: String?
    @State private var loadRevision = 0
    @State private var dragOrigin: ClipCrop?
    @State private var pinchOrigin: ClipCrop?
    @GestureState private var dragging = false
    @GestureState private var pinching = false

    init(clip: EditClip, url: URL, time: Double, canApplyAll: Bool, finish: @escaping (EditClip?, Bool) -> Void) {
        self.url = url; self.time = time; self.finish = finish; self.canApplyAll = canApplyAll
        _draft = State(initialValue: ClipCropDraft(clip: clip))
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header
                Divider()
                if geometry.size.width > geometry.size.height {
                    HStack(spacing: 0) {
                        stage.frame(maxWidth: .infinity, maxHeight: .infinity)
                        VStack(spacing: 0) {
                            ScrollView { controls }
                            scopeFooter
                        }.frame(width: max(240, geometry.size.width * 0.43))
                    }
                } else {
                    stage.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if geometry.size.height < 530 {
                        ScrollView { controls }.frame(height: min(220, geometry.size.height * 0.47))
                    } else {
                        controls
                    }
                    scopeFooter
                }
            }
        }
        .background(AppTheme.background)
        .task(id: loadRevision) { await loadFrame() }
        .onChange(of: dragging) { _, active in if !active { dragOrigin = nil } }
        .onChange(of: pinching) { _, active in if !active { pinchOrigin = nil } }
        .accessibilityIdentifier("editor.crop")
    }

    private var header: some View {
        HStack {
            EditorHeaderActionButton(.cancel, label: "크롭 편집 취소") { finish(nil, false) }
            Spacer()
            VStack(spacing: 2) {
                Text("영상 크롭").font(.system(size: 16, weight: .bold))
                Text("원본 영상 영역 자르기").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
            }
            Spacer()
            EditorHeaderActionButton(.confirm, label: "크롭 편집 완료") { finish(draft.renderedClip(), allClips) }
                .disabled(frame == nil)
                .accessibilityIdentifier("editor.crop.done")
        }.padding(.horizontal, 16).foregroundStyle(AppTheme.primaryText)
    }

    private var scopeFooter: some View {
        HStack(spacing: 8) {
            Text(allClips ? "모든 클립 · 상대 위치" : "현재 클립")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            Spacer(minLength: 0)
            AllClipsScopeButton(isOn: allClips) { allClips.toggle() }
                .disabled(!canApplyAll)
        }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
    }

    @ViewBuilder private var stage: some View {
        if let frame, sourceSize.width > 0, sourceSize.height > 0 {
            GeometryReader { geometry in
                let pixels = draft.stageSize(source: sourceSize)
                let factor = max(0.001, min(max(1, geometry.size.width - 48) / pixels.width,
                                            max(1, geometry.size.height - 48) / pixels.height))
                let size = CGSize(width: pixels.width * factor, height: pixels.height * factor)
                cropSurface(frame, pixels: pixels, size: size)
                    .frame(width: size.width, height: size.height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }.background(Color.black.opacity(0.88))
        } else if let loadError {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.title2)
                Text(loadError).font(.footnote).multilineTextAlignment(.center)
                Button("다시 시도") { self.loadError = nil; loadRevision += 1 }
                    .buttonStyle(.bordered).tint(AppTheme.accent)
            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("영상 프레임 불러오는 중…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cropSurface(_ frame: UIImage, pixels: CGSize, size: CGSize) -> some View {
        let rect = draft.region.rect(in: size)
        return ZStack(alignment: .topLeading) {
            // 출력과 동일한 방향/반전/각도 변환을 좌상단 좌표계에서 사용합니다.
            Canvas { context, canvasSize in
                let transform = ClipCropGeometry.stageTransform(source: sourceSize, degrees: draft.degrees,
                                                                mirrored: draft.mirrored, straighten: draft.region.straighten)
                    .concatenating(CGAffineTransform(scaleX: canvasSize.width / pixels.width,
                                                     y: canvasSize.height / pixels.height))
                var drawing = context
                drawing.clip(to: Path(CGRect(origin: .zero, size: canvasSize)))
                drawing.concatenate(transform)
                drawing.draw(Image(uiImage: frame), in: CGRect(origin: .zero, size: sourceSize))
            }
            .frame(width: size.width, height: size.height)
            .background(.black)
            .allowsHitTesting(false)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }.fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
            Path { path in
                path.addRect(rect)
                for index in 1...2 {
                    let fraction = CGFloat(index) / 3
                    path.move(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * fraction))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction))
                }
            }.stroke(.white.opacity(0.9), lineWidth: 1)
                .allowsHitTesting(false)
            Rectangle().fill(.white.opacity(0.001))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .contentShape(Rectangle())
                .gesture(cropDrag(horizontal: 0, vertical: 0, size: size, pixels: pixels))
                .accessibilityLabel("크롭 영역 이동")
            ForEach(0..<4) { index in
                let horizontal = index % 2 == 0 ? -1 : 1
                let vertical = index < 2 ? -1 : 1
                corner(horizontal: horizontal, vertical: vertical)
                    .position(x: horizontal < 0 ? rect.minX : rect.maxX,
                              y: vertical < 0 ? rect.minY : rect.maxY)
                    .highPriorityGesture(cropDrag(horizontal: horizontal, vertical: vertical, size: size, pixels: pixels))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(MagnificationGesture()
            .updating($pinching) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }
            .onChanged { scale in
                if pinchOrigin == nil { pinchOrigin = draft.region; dragOrigin = nil }
                if let origin = pinchOrigin { draft.region = origin.zoomed(by: Double(scale)) }
            }
            .onEnded { scale in
                if let origin = pinchOrigin { draft.region = origin.zoomed(by: Double(scale)) }
                pinchOrigin = nil
            })
        .transaction { $0.animation = nil }
    }

    private func corner(horizontal: Int, vertical: Int) -> some View {
        Path { path in
            let center = CGPoint(x: 22, y: 22)
            path.move(to: CGPoint(x: center.x - CGFloat(horizontal) * 14, y: center.y))
            path.addLine(to: center)
            path.addLine(to: CGPoint(x: center.x, y: center.y - CGFloat(vertical) * 14))
        }.stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            .shadow(color: .black.opacity(0.5), radius: 1)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel((vertical < 0 ? "위" : "아래") + (horizontal < 0 ? " 왼쪽 모서리" : " 오른쪽 모서리"))
    }

    private func cropDrag(horizontal: Int, vertical: Int, size: CGSize, pixels: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($dragging) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }
            .onChanged { value in
                guard !pinching, pinchOrigin == nil else { return }
                if dragOrigin == nil { dragOrigin = draft.region }
                if let origin = dragOrigin {
                    let dx = Double(value.translation.width / size.width)
                    let dy = Double(value.translation.height / size.height)
                    draft.region = horizontal == 0 ? origin.moved(dx: dx, dy: dy)
                        : origin.resized(horizontal: horizontal, vertical: vertical, dx: dx, dy: dy,
                                         aspect: draft.preset.aspect(in: pixels), in: pixels)
                }
            }
            .onEnded { value in
                if !pinching, pinchOrigin == nil, let origin = dragOrigin {
                    let dx = Double(value.translation.width / size.width)
                    let dy = Double(value.translation.height / size.height)
                    draft.region = horizontal == 0 ? origin.moved(dx: dx, dy: dy)
                        : origin.resized(horizontal: horizontal, vertical: vertical, dx: dx, dy: dy,
                                         aspect: draft.preset.aspect(in: pixels), in: pixels)
                }
                dragOrigin = nil
            }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("비율").font(.system(size: 12, weight: .semibold))
                Spacer()
                let pixels = draft.region.rect(in: draft.stageSize(source: sourceSize))
                if pixels.width > 0, pixels.height > 0 {
                    Text("\(Int(pixels.width.rounded())) × \(Int(pixels.height.rounded()))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ClipCropPreset.allCases) { preset in
                        presetButton(preset)
                    }
                }
            }
            HStack {
                Text("각도 보정").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { draft.region.straighten = 0 } label: {
                    Text(String(format: "%+.1f°", draft.region.straighten))
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                }.buttonStyle(.plain).accessibilityLabel("각도 보정값, 눌러서 초기화")
            }
            Slider(value: $draft.region.straighten, in: -45...45, step: 0.5)
                .tint(AppTheme.accent).accessibilityLabel("크롭 각도 보정")
            HStack(spacing: 5) {
                action("왼쪽 90°", icon: "rotate.left") { draft.turn(clockwise: false) }
                action("오른쪽 90°", icon: "rotate.right") { draft.turn(clockwise: true) }
                action("좌우 반전", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") { draft.flip() }
                action("초기화", icon: "arrow.counterclockwise") { draft.reset() }
            }
            Text("모서리로 영역 조절 · 안쪽을 드래그해 이동 · 두 손가락으로 확대/축소")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(AppTheme.background)
        .disabled(frame == nil)
    }

    private func presetButton(_ preset: ClipCropPreset) -> some View {
        let selected = draft.preset == preset
        let aspect = preset.aspect(in: draft.stageSize(source: sourceSize)) ?? 1.2
        let ratio = CGFloat(max(0.15, min(6, aspect)))
        let width = ratio >= 1 ? 27 : 27 * ratio
        let height = ratio >= 1 ? 27 / ratio : 27
        return Button {
            draft.choosePreset(preset, source: sourceSize)
        } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText,
                                  style: StrokeStyle(lineWidth: 1.5, dash: preset == .free ? [3, 2] : []))
                    .frame(width: width, height: height)
                    .frame(width: 30, height: 29)
                Text(preset.rawValue).font(.system(size: 11, weight: .semibold))
            }.foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .frame(width: 58, height: 60)
                .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }.foregroundStyle(AppTheme.primaryText)
                .frame(maxWidth: .infinity).frame(height: 47)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
    }

    @MainActor private func loadFrame() async {
        do {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                loadError = "영상 프레임을 찾을 수 없습니다."; return
            }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let oriented = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            guard oriented.width.isFinite, oriented.height.isFinite, oriented.width > 0, oriented.height > 0 else {
                loadError = "영상 크기를 확인할 수 없습니다."; return
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 1280)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            guard !Task.isCancelled else { return }
            sourceSize = oriented
            frame = UIImage(cgImage: image)
        } catch {
            if !Task.isCancelled { loadError = "영상을 불러올 수 없습니다. 다시 시도해 주세요." }
        }
    }
}

private struct AudioSpeedSettings: View {
    let draft: AudioSpeedDraft
    let maximumDuration: Double
    let setRate: (Double) -> Void

    private var fits: Bool { draft.fits(maximumDuration: maximumDuration) }
    private var rates: [Double] { [0.25, 0.5, 1, 1.5, 2] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("재생 속도").font(.system(size: 14, weight: .semibold))
                    Text(String(format: "현재 적용값 %.2f×", draft.originalRate))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                Text(String(format: "%.2f×", draft.rate))
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .foregroundStyle(fits ? AppTheme.accent : Color.orange)
            }
            HStack(spacing: 5) {
                ForEach(rates, id: \.self) { value in
                    Button { setRate(value) } label: {
                        Text(String(format: "%.2g×", value))
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(abs(draft.rate - value) < 0.001 ? AppTheme.accentForeground : AppTheme.primaryText)
                            .background(abs(draft.rate - value) < 0.001 ? AppTheme.accent : AppTheme.background,
                                        in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
            }
            Slider(value: Binding(get: { draft.rate }, set: setRate), in: 0.25...2, step: 0.05)
                .tint(AppTheme.accent).accessibilityLabel("재생 속도")
            HStack {
                Text("느리게")
                Spacer()
                Text("빠르게")
            }.font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            HStack(spacing: 12) {
                durationCell("변경 전 길이", seconds: draft.originalDuration)
                Image(systemName: "arrow.right").foregroundStyle(AppTheme.secondaryText)
                durationCell("변경 후 예상 길이", seconds: draft.proposedDuration)
            }
            if !fits {
                Label("다음 클립 또는 영상 끝과 겹쳐 적용할 수 없어요. 속도를 높이거나 먼저 공간을 확보해 주세요.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Color.orange)
            } else {
                Text("체크 버튼을 누르면 적용됩니다. 그 전에는 원래 속도로 재생되고 뒤로 가면 변경이 취소됩니다.")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            Button("변경 취소 · 초기값으로") { setRate(draft.originalRate) }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.accent)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
    }

    private func durationCell(_ title: String, seconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
            Text(String(format: "%.2f초", seconds))
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
        }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 8))
    }
}

// 화면에서 실제로 보이는 셀만 샘플 렌더링 및 반복 재생을 요청합니다.
private struct TransitionSampleThumbnail: View {
    static let viewport = "transitionSampleViewport"
    let entry: TransitionCatalog.Entry
    let viewportHeight: CGFloat
    let autoplay: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var poster: CGImage?
    @State private var loop: VideoEffectSampleCache.Preview?
    @State private var failed = false

    private var mode: Int { visible ? (autoplay && !reduceMotion ? 2 : 1) : 0 }
    var body: some View {
        ZStack {
            AppTheme.surface
            if mode == 2, let loop {
                TimelineView(.animation(minimumInterval: loop.interval, paused: !visible)) { tick in
                    if let frame = loop.frame(at: tick.date) { sample(frame) }
                }
            } else if let poster { sample(poster) }
            else {
                VStack(spacing: 4) {
                    Image(systemName: entry.icon).font(.system(size: 20, weight: .medium))
                    Text(failed ? "샘플 없음" : "준비 중").font(.system(size: 9))
                }.foregroundStyle(AppTheme.secondaryText)
            }
        }.frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: mode == 2 && loop != nil ? "repeat" : "play.fill")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                    .padding(5).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5)).padding(3)
            }
            .background {
                GeometryReader { geo in
                    let frame = geo.frame(in: .named(Self.viewport))
                    Color.clear.onAppear { update(frame) }
                        .onChange(of: frame) { _, rect in update(rect) }
                        .onChange(of: viewportHeight) { _, _ in update(frame) }
                }
            }
            .task(id: mode) {
                let request = mode
                guard request > 0 else { return }
                failed = false
                do {
                    let still = try await TransitionSampleCache.shared.preview(kind: entry.id, animated: false)
                    try Task.checkCancellation()
                    poster = still.frames.first
                    if request == 2 {
                        let frames = try await TransitionSampleCache.shared.preview(kind: entry.id, animated: true)
                        try Task.checkCancellation(); loop = frames
                    }
                } catch { if !Task.isCancelled { failed = true } }
            }
            .onChange(of: mode) { _, request in if request != 2 { loop = nil } }
            .onDisappear { visible = false; poster = nil; loop = nil }
            .accessibilityHidden(true)
    }

    private func update(_ frame: CGRect) {
        let overlap = min(frame.maxY,viewportHeight) - max(frame.minY,0)
        visible = viewportHeight > 0 && overlap > 8
        if !visible { poster = nil; loop = nil }
    }
    private func sample(_ frame: CGImage) -> some View {
        Image(decorative: frame, scale: 1, orientation: .up).resizable().scaledToFill()
            .frame(width: 112,height: 63).clipped()
    }
}

private struct EffectSampleThumbnail: View {
    static let viewport = "videoEffectSampleViewport"
    let entry: VideoEffectCatalog.Entry
    let viewportHeight: CGFloat
    let autoplay: Bool
    let renderAllowed: Bool
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false
    @State private var poster: CGImage?
    @State private var loop: VideoEffectSampleCache.Preview?
    @State private var failed = false

    private var requestMode: Int {
        guard isVisible, renderAllowed else { return 0 }
        return entry.animated && autoplay && !reduceMotion ? 2 : 1
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(AppTheme.surface)
            if requestMode == 2, let loop {
                TimelineView(.animation(minimumInterval: loop.interval, paused: !isVisible)) { tick in
                    if let frame = loop.frame(at: tick.date) {
                        sampleImage(frame)
                    } else if let poster {
                        sampleImage(poster)
                    }
                }
            } else if let poster {
                sampleImage(poster)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: failed ? "film" : "film.stack")
                        .font(.system(size: 19, weight: .medium)).foregroundStyle(tint)
                    Text(failed ? "미리보기 없음" : "샘플 준비 중").font(.system(size: 9))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
        }
        .frame(width: 124, height: 70)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(alignment: .bottomTrailing) {
            if entry.animated {
                Image(systemName: requestMode == 2 && loop != nil ? "repeat" : "play.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 5))
                    .padding(4)
            }
        }
        .background {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .named(Self.viewport))
                Color.clear
                    .onAppear { updateVisibility(frame) }
                    .onChange(of: frame) { _, rect in updateVisibility(rect) }
                    .onChange(of: viewportHeight) { _, _ in updateVisibility(frame) }
            }
        }
        .task(id: requestMode) {
            let mode = requestMode
            guard mode > 0 else { return }
            failed = false
            do {
                let still = try await VideoEffectSampleCache.shared.preview(kind: entry.id, animated: false)
                try Task.checkCancellation()
                poster = still.frames.first
                if mode == 2 {
                    let animated = try await VideoEffectSampleCache.shared.preview(kind: entry.id, animated: true)
                    try Task.checkCancellation()
                    loop = animated
                }
            } catch is CancellationError {
                // 카테고리 전환, 스크롤, 메인 영상 재생에 따라 자동 취소됩니다.
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
        .onChange(of: requestMode) { _, mode in
            if mode != 2 { loop = nil }
        }
        .onDisappear {
            isVisible = false
            // LazyVStack이 이전 셀을 유지하더라도 프레임은 공유 캐시에서만 소유하도록 합니다.
            poster = nil
            loop = nil
        }
        .accessibilityHidden(true)
    }

    private func updateVisibility(_ frame: CGRect) {
        let overlap = min(frame.maxY, viewportHeight) - max(frame.minY, 0)
        let visible = viewportHeight > 0 && overlap > 8
        if isVisible != visible {
            isVisible = visible
            if !visible { loop = nil; poster = nil }
        }
    }

    private func sampleImage(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1, orientation: .up)
            .resizable()
            .scaledToFill()
            .frame(width: 124, height: 70)
            .clipped()
    }
}

private struct ColorFilterThumbnail: View {
    let key: String
    let grade: ClipColorGrade
    let lutURL: URL?
    var source: ColorThumbnailSource? = nil
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            AppTheme.surface
            if let image {
                GeometryReader { geo in
                    Image(decorative: image, scale: 1, orientation: .up).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                }
            } else {
                Image(systemName: failed ? "photo" : "camera.filters")
                    .font(.system(size: 20)).foregroundStyle(AppTheme.secondaryText)
            }
        }.clipped()
            .task(id: key + "|" + (source?.key ?? "pending")) {
                image = nil; failed = false
                guard let source else { return }
                do {
                    let value = try await ColorFilterThumbnailCache.shared.thumbnail(key: key, grade: grade, lutURL: lutURL, source: source)
                    try Task.checkCancellation()
                    image = value
                } catch { if !Task.isCancelled { failed = true } }
            }
            .accessibilityHidden(true)
    }
}

// 그래프의 점을 직접 드래그합니다. X는 입력 톤, Y는 출력 톤입니다.
private struct ColorCurveControl: View {
    let values: [Double]
    let color: Color
    let write: (Int, Double) -> Void
    let finish: () -> Void
    @State private var activePoint: Int?

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - 24), h = max(1, geo.size.height - 24)
            ZStack {
                Path { p in
                    for i in 0...4 {
                        let x = CGFloat(i) * w / 4, y = CGFloat(i) * h / 4
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                    }
                }.stroke(AppTheme.line, lineWidth: 0.7)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: 0))
                }.stroke(AppTheme.secondaryText.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Path { p in
                    for i in 0..<5 {
                        let point = CGPoint(x: CGFloat(i) * w / 4, y: h * (1 - CGFloat(values[i])))
                        if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                    }
                }.stroke(color, lineWidth: 2)
                ForEach(0..<5, id: \.self) { i in
                    Circle().fill(color).frame(width: activePoint == i ? 15 : 10, height: activePoint == i ? 15 : 10)
                        .overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1) }
                        .position(x: CGFloat(i) * w / 4, y: h * (1 - CGFloat(values[i])))
                }
            }.frame(width: w, height: h)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let index = activePoint ?? min(4, max(0, Int((value.startLocation.x / w * 4).rounded())))
                    activePoint = index
                    write(index, min(1, max(0, 1 - Double(value.location.y / h))))
                }.onEnded { _ in activePoint = nil; finish() })
                .padding(12)
        }.frame(height: 154)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct ColorWheelControl: View {
    let title: String
    let value: ColorWheelValue
    let write: (ColorWheelValue) -> Void
    let finish: () -> Void
    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let d = min(geo.size.width, geo.size.height), r = max(1, d / 2)
                let x = min(1, max(-1, value.x)), y = min(1, max(-1, value.y))
                ZStack {
                    Circle().fill(AngularGradient(colors: [.red, .purple, .blue, .cyan, .green, .yellow, .red], center: .center))
                    Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: r))
                    Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1)
                    Circle().strokeBorder(.white, lineWidth: 2).frame(width: 13, height: 13)
                        .shadow(color: .black.opacity(0.8), radius: 1)
                        .position(x: r + CGFloat(x) * r * 0.9, y: r - CGFloat(y) * r * 0.9)
                }.frame(width: d, height: d)
                    .contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        let dx = Double((drag.location.x - r) / (r * 0.9))
                        let dy = Double((r - drag.location.y) / (r * 0.9))
                        let length = max(1, hypot(dx, dy))
                        write(ColorWheelValue(x: dx / length, y: dy / length))
                    }.onEnded { _ in finish() })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 110)
            Text(title).font(.system(size: 11, weight: .medium))
            Button("초기화") { write(ColorWheelValue()); finish() }
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.frame(maxWidth: .infinity)
    }
}

struct EditorView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.dismiss) private var dismiss
    // EditProject는 ID만 비교하므로 직접 @State에 넣으면 내용 변경이 무시될 수 있습니다.
    // 편집 상태마다 새로운 revision을 부여해 SwiftUI가 즉시 화면을 갱신하도록 합니다.
    @State private var editorProject: EditorProjectState
    @State private var browseMemory = EditorBrowseMemory()

    private var project: EditProject {
        get { editorProject.project }
        nonmutating set { editorProject = EditorProjectState(project: newValue) }
    }

    init(project: EditProject) {
        _editorProject = State(initialValue: EditorProjectState(project: project))
    }

    @State private var player = AVPlayer()
    @State private var wantsPlayback = false
    @State private var isSeeking = false
    @State private var seekGeneration = UUID()
    @State private var pendingPreviewSeek: Double?
    @State private var playAfterPreviewSeek = false
    @State private var selectedTrack: TrackKind?
    @State private var overlayPinch: (id: UUID, scale: Double)?
    @State private var overlayRotate: (id: UUID, degrees: Double)?
    @State private var trackDrag: TrackDrag?
    @GestureState private var trackClipGestureActive = false
    @State private var trackRowDrag: TrackRowDrag?
    @GestureState private var trackRowGestureActive = false
    private let trackLaneHeight: CGFloat = 38
    private let trackLaneSpacing: CGFloat = 4
    @State private var audioLaneHeights: [TrackKind: TimelineAudioLaneHeight] = [:]
    @State private var pipSelection: UUID?
    @State private var pipDragStart: CGPoint?
    @State private var pipDragPosition: CGPoint?
    @State private var pipSizes: [UUID: CGSize] = [:]
    @State private var audioDurations: [String: Double] = [:]
    @State private var audioSourceEnds: [String: Double] = [:]
    @State private var audioSourceStarts: [String: Double] = [:]
    @State private var audioFilesWithoutSound: Set<String> = []
    @State private var inspectorOpen = true
    @State private var hslBand = 0
    @State private var curveChannel = "red"
    @State private var trackingOverlay = false
    @State private var processingPitch = false
    @State private var generatingSpeech = false
    @State private var generatingCaptions = false
    @State private var fontImportRequest: FontImportRequest?
    @State private var pendingFontImportError: String?
    @State private var fontImportError: String?
    @State private var importedTextFonts: [TextFontChoice] = []
    @State private var showTextFontBrowser = false
    @State private var textColorTarget = "글자색"
    @State private var showTextHexEditor = false
    @State private var textHexDraft = ""
    @State private var showLUTImporter = false
    @State private var showSubtitleImporter = false
    @State private var showSubtitleExporter = false
    @State private var showSubtitleTranslation = false
    @State private var subtitleDocument = SubtitleDocument(text: "")
    @Environment(\.scenePhase) private var scenePhase
    @State private var playhead: Double = 0
    @State private var motionDraft: VisualMotionDraft?
    @State private var motionSelectedTime: Double?
    @State private var motionCopiedValue: VisualMotionValue?
    @State private var motionTab = "변형"
    @State private var motionResetConfirm = false
    @State private var motionResumeRefresh = false
    @State private var motionDetailsOpen = false
    @State private var motionPresetConfirm = false
    @State private var motionPendingPreset: VisualMotionPreset?
    @State private var motionDragOrigin: CGPoint?
    @State private var motionPinchBase: Double?
    @State private var motionSnap = CanvasCenterSnap.Axes()
    @State private var motionPlayAfterBuild = false
    @State private var motionFastTask: Task<Void,Never>?
    @State private var motionFastRevision = UUID()
    @State private var motionFastGeneration = UUID()
    @State private var transitionDraft: TransitionEditDraft?
    @State private var transitionTab = "전환"
    @State private var transitionBrowseBoundary: String?
    @FocusState private var transitionSearchFocused: Bool
    @State private var transitionReturnPosition: (time: Double, offset: Double)?
    @State private var transitionRefreshTask: Task<Void, Never>?
    @State private var transitionPlaybackRange: ClosedRange<Double>?
    @AppStorage("transitionFavorites") private var transitionFavoriteIDs = ""
    @AppStorage("transitionSampleAutoplay") private var transitionSampleAutoplay = true
    @AppStorage("transitionPortraitFraction") private var transitionPortraitFraction = 0.65
    @AppStorage("transitionLandscapeFraction") private var transitionLandscapeFraction = 0.65
    @GestureState private var transitionResizeTranslation: CGFloat = 0
    @State private var selectedClipID: UUID?
    @State private var previewTask: Task<Void, Never>?
    @State private var previewLoading = false
    @State private var previewError: String?
    @State private var previewStillImage: UIImage?
    @State private var previewStillTime: Double?
    @State private var previewStillTask: Task<Void, Never>?
    @State private var previewStillItem: AVPlayerItem?
    @State private var previewStillRequestedTime: Double?
    @State private var previewStillGeneration = UUID()
    @State private var previewStillSuccessfulGeneration: UUID?
    @State private var previewStillError: String?
    @State private var history: [EditorSnapshot] = []
    @State private var redoHistory: [EditorSnapshot] = []
    @State private var editorSnackbar: EditorSnackbarNotice?
    @State private var showExport = false
    @State private var previewCanvas: CGSize = .zero
    @State private var editingPreviewSize: CGSize = .zero
    @AppStorage("showCanvasBoundary") private var showCanvasBoundary = false
    @AppStorage("showCanvasSafeArea") private var showCanvasSafeArea = false
    @State private var overlaySelection: UUID?
    @State private var editingOverlay: UUID?
    @State private var overlayDragStart: CGPoint?
    @State private var overlayDragPosition: (id: UUID, point: CGPoint)?
    @State private var overlayCenterSnap = CanvasCenterSnap.Axes()
    @GestureState private var overlayMoveGestureActive = false
    @State private var overlayBoxDrag: (id: UUID, initialWidth: Double, width: Double, initialHeight: Double, height: Double, changedWidth: Bool, changedHeight: Bool)?
    @State private var addingVideoLayer = false
    @State private var titleDraft = ""
    @State private var showTitleEditor = false
    @State private var projectNameDraft = ""
    @State private var showProjectNameEditor = false
    @State private var canvasMode = false
    @State private var canvasTab = "비율"
    @State private var canvasDraft: CanvasEditDraft?
    @State private var canvasScopeSheet = false
    @State private var canvasBackgroundTab = "단색"
    @State private var canvasSolidHex = "000000"
    @State private var canvasGradientA = "FF7A5C"
    @State private var canvasGradientB = "8542AD"
    @State private var canvasGradientAngle = 45.0
    @State private var canvasSessionID = UUID()
    @State private var canvasDraftFiles: Set<String> = []
    @State private var canvasImporting = false
    @State private var canvasSourceSize: CGSize = .zero
    @State private var canvasOriginalAspect = 1.0
    @State private var canvasReturnPosition: (time: Double, offset: Double)?
    @GestureState private var canvasPanActive = false
    @GestureState private var canvasPinchActive = false
    @State private var canvasDragOrigin: CGPoint?
    @State private var canvasSnap = CanvasCenterSnap.Axes()
    @State private var canvasRevision = UUID()
    @State private var canvasTaskToken = UUID()
    @State private var canvasPreviewRatio: String?
    @State private var canvasSettleTask: Task<Void, Never>?
    @AppStorage("canvasPortraitPanelFraction") private var canvasPortraitPanelFraction = 0.65
    @AppStorage("canvasLandscapePanelFraction") private var canvasLandscapePanelFraction = 0.65
    @GestureState private var canvasResizeTranslation: CGFloat = 0
    @State private var colorDraft: ColorEditDraft?
    @State private var colorTab = "필터"
    @FocusState private var colorSearchFocused: Bool
    @State private var colorCompare = false
    @State private var colorComparePrevious = false
    @State private var colorCompareFull = false
    @State private var colorCompareFraction = 0.5
    @State private var colorReferenceImage: UIImage?
    @State private var colorReferenceTime: Double?
    @State private var colorReferenceTask: Task<Void, Never>?
    @State private var colorReferenceToken = UUID()
    @State private var colorReferenceKey: String?
    @State private var colorSource: ColorThumbnailSource?
    @State private var colorSourceTask: Task<Void, Never>?
    @State private var colorSourceLoading = false
    @State private var colorSourceError = false
    @AppStorage("colorRecentIDs") private var colorRecentIDs = ""
    @State private var colorAdvancedTab = false
    @State private var colorScopeSheet = false
    @State private var colorRenamingPreset: SavedColorPreset?
    @State private var colorRenamePrompt = false
    @State private var colorCopyNotice: String?
    @State private var colorRevision = UUID()
    @State private var colorTaskToken = UUID()
    @State private var colorReturnPosition: (time: Double, offset: Double)?
    @State private var colorRefreshTask: Task<Void, Never>?
    @State private var colorDraftLUTFiles: Set<String> = []
    @State private var colorSavedPresets: [SavedColorPreset] = []
    @State private var colorSavePrompt = false
    @State private var colorPresetName = ""
    @State private var colorError: String?
    @AppStorage("colorFavoriteIDs") private var colorFavoriteIDs = ""
    @State private var effectDraft: VideoEffectDraft?
    @State private var effectSelectedID: UUID?
    @State private var effectBrowseID: UUID?
    @FocusState private var effectSearchFocused: Bool
    @State private var effectAppliedTab = false
    @State private var effectEditError: String?
    @State private var effectReturnPosition: (time: Double, offset: Double)?
    @State private var effectRefreshTask: Task<Void, Never>?
    @AppStorage("fxSampleAutoplay") private var fxSampleAutoplay = true
    @AppStorage("fxPortraitPanelFraction") private var fxPortraitPanelFraction = 0.65
    @AppStorage("fxLandscapePanelFraction") private var fxLandscapePanelFraction = 0.65
    @GestureState private var fxResizeTranslation: CGFloat = 0
    @State private var customRatioVisible = false
    @State private var customRatioWidth = "9"
    @State private var customRatioHeight = "16"
    @State private var canvasPinchBase: Double?
    @State private var canvasRefreshTask: Task<Void, Never>?
    @State private var showBackgroundPicker = false
    @State private var backgroundItem: PhotosPickerItem?
    @State private var stickerMode = false
    @State private var stickerModeOriginal: [CanvasOverlay] = []
    @State private var stickerModeHistory: [EditorSnapshot] = []
    @State private var stickerModeRedo: [EditorSnapshot] = []
    @State private var stickerPreviousSelection: (tool: String, overlay: UUID?, track: TrackKind?, pip: UUID?)?
    @State private var stickerDraftFiles: Set<String> = []
    @State private var stickerTab = "컬렉션"
    @FocusState private var stickerSearchFocused: Bool
    @State private var stickerColorTarget = "채우기"
    @State private var stickerHexDraft = ""
    @State private var showStickerHexEditor = false
    @State private var showStickerImporter = false
    @State private var pendingStickerImportError: String?
    @State private var stickerImportError: String?
    @AppStorage("stickerRecentIDs") private var stickerRecent = ""
    @AppStorage("stickerFavoriteIDs") private var stickerFavorites = ""
    @AppStorage("stickerPortraitPanelFraction") private var stickerPortraitPanelFraction = 0.65
    @AppStorage("stickerLandscapePanelFraction") private var stickerLandscapePanelFraction = 0.55
    @GestureState private var stickerResizeTranslation: CGFloat = 0
    @State private var textMode = false
    @State private var textPreviousSelection: (tool: String, overlay: UUID?, track: TrackKind?, pip: UUID?)?
    @State private var textModeOriginal: [CanvasOverlay] = []
    @State private var textModeHistory: [EditorSnapshot] = []
    @State private var textModeRedo: [EditorSnapshot] = []
    @State private var textTab = "입력"
    @State private var animationTab = "인"
    @State private var textAnimationPreviewTime: Double = 0
    @FocusState private var textFocused: Bool
    @State private var recorder: AVAudioRecorder?
    @State private var recordingStart = 0.0
    @State private var preparingRecording = false
    @State private var audioMode = false
    @State private var audioTab: AudioEditorTab = .home
    @State private var audioTimelineTool: AudioEditTool?
    @State private var audioSpeedDraft: AudioSpeedDraft?
    @State private var audioOpenedFromMore = false
    @State private var audioEditMessage: String?
    @State private var audioReconnectRequest: OriginalAudioReconnectRequest?
    @State private var showAudioReconnectConfirmation = false
    @State private var audioLinkError: String?
    @State private var audioRevealTrackID: UUID?
    @State private var audioFadeDraft: (id: UUID, incoming: Double, outgoing: Double)?
    private var audioBrowsePage: String {
        audioTab == .favorites ? audioTab.rawValue + ":" + browseMemory.audioFavoritesScope : audioTab.rawValue
    }
    private func audioSearchBinding(for page: String) -> Binding<String> {
        Binding(get: { browseMemory.audioFilter(for: page).query }, set: { query in
            var filter = browseMemory.audioFilter(for: page)
            filter.query = query; browseMemory.audio[page] = filter
        })
    }
    private var audioSearch: String {
        get { browseMemory.audioFilter(for: audioBrowsePage).query }
        nonmutating set {
            var filter = browseMemory.audioFilter(for: audioBrowsePage)
            filter.query = newValue; browseMemory.audio[audioBrowsePage] = filter
        }
    }
    private var audioCategory: String {
        get { browseMemory.audioFilter(for: audioBrowsePage).category }
        nonmutating set {
            var filter = browseMemory.audioFilter(for: audioBrowsePage)
            filter.category = newValue; browseMemory.audio[audioBrowsePage] = filter
        }
    }
    @FocusState private var audioSearchFocused: Bool
    @AppStorage("audioFavoriteIDs") private var audioFavorites = ""
    @AppStorage("audioRecentIDs") private var audioRecent = ""
    @State private var audioPreview: AVAudioPlayer?
    @State private var auditionEntry: AudioCatalogEntry?
    @State private var auditionURL: URL?
    @State private var audioPreviewTime: Double = 0
    @State private var auditionScrubbing = false
    @State private var auditionResumeOnScrubEnd = false
    @State private var audioPreviewDuration: Double = 0
    @State private var audioPreviewPlaying = false
    @State private var audioAssetLoading: String?
    @State private var recordingElapsed: Double = 0
    @State private var recordingLevel: Double = 0
    @State private var audioImportKind = "music"
    @State private var showMusicPicker = false
    @State private var audioExtracting = false
    @AppStorage("audioPortraitPanelFraction") private var audioPortraitPanelFraction = 0.65
    @AppStorage("audioLandscapePanelFraction") private var audioLandscapePanelFraction = 0.55
    @GestureState private var audioResizeTranslation: CGFloat = 0
    @State private var showAddPicker = false
    @State private var addItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var importError: String?
    @State private var showFullPreview = false
    @State private var exportError: String?
    @State private var activeTool = "자르기"
    @State private var mainClipTool: MainClipTool?
    @State private var mainClipSpeedDraft: MainClipSpeedDraft?
    @State private var mainClipRotationDraft: ClipRotationDraft?
    // 영상 편집 메뉴에서 연 하위 편집기의 복귀 대상입니다.
    @State private var globalToolReturn: EditorToolReturnRoute?
    @State private var advancedTimeReturnMenu: MainClipTool = .more
    @State private var advancedVisualReturnMenu: MainClipTool = .more
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var cropEditingClip: EditClip?
    @State private var cropEditingTime: Double = 0
    @State private var advancedVisualDraft: AdvancedVisualDraft?
    @State private var advancedVisualTab: AdvancedVisualTab = .mask
    @State private var advancedVisualReturn: (time: Double, offset: Double)?
    @State private var advancedVisualRefresh: Task<Void, Never>?
    @State private var advancedTimeRequest: AdvancedTimeRequest?
    @State private var showEditingTemplates = false
    @State private var advancedProcessing: String?
    @State private var advancedProgress: Double?
    @State private var advancedTask: Task<Void, Never>?
    @State private var advancedError: String?
    @State private var playerTimeObserver: Any?
    @State private var clipDragID: UUID?
    @State private var clipDragOffset: CGSize = .zero
    // FRAME TL-003 live trim v2
    @GestureState private var mainTrimGestureActive = false
    @State private var trimActiveLeading: Bool?
    @State private var pipTrimID: UUID?
    @State private var trimPausedBoundary: (logical: Double, lower: Double)?
    @State private var trimLimitReached = false
    @State private var trimDragClipID: UUID?
    @State private var trimDragStart: Double = 0
    @State private var trimDragEnd: Double = 0
    @State private var trimUndoSnapshot: EditorSnapshot?
    @State private var trimPreviewImage: UIImage?
    @State private var trimPreviewGenerator: AVAssetImageGenerator?
    @State private var trimCompositionGenerator: AVAssetImageGenerator?
    @State private var trimPreviewTask: Task<Void, Never>?
    @State private var trimPreviewRequestedTime: Double?
    @State private var trimOverlayTime: Double?
    @State private var trimDragSecondsPerPoint: Double = 0
    @State private var timelineViewportOffset: Double = 0
    @State private var trimInitialViewportOffset: Double = 0
    private var timelineCenterTime: Double { playhead + timelineViewportOffset }
    @AppStorage("editorToolMode") private var editorToolMode = "pro"
    @State private var lastScale: CGFloat = 1
    @State private var timelineZoom: CGFloat = 1
    @State private var userTimelineHeight: CGFloat?
    @GestureState private var timelineResizeTranslation: CGFloat = 0
    @State private var scrubStart: Double?
    @GestureState private var timelineScrubActive = false
    @State private var scrubFrameState = TimelineScrubFrameState()
    @State private var scrubNeedsResumeSeek = false

    private let tools = [("scissors", "자르기"), ("rectangle", "캔버스"), ("viewfinder", "경계선"), ("speaker.wave.2", "오디오"), ("sparkles", "효과"), ("textformat", "텍스트"), ("star", "스티커"), ("camera.filters", "필터"), ("rectangle.on.rectangle", "영상 레이어")]

    private var visibleTools: [(String, String)] {
        guard editorToolMode == "easy" else { return tools }
        let basic: Set<String> = ["자르기", "캔버스", "오디오", "텍스트", "스티커", "효과", "필터"]
        return tools.filter { basic.contains($0.1) || $0.1 == activeTool }
    }

    // SwiftUI 타입 추론 부담을 줄이기 위해 화면과 프레젠테이션을 나눕니다.
    private var editorLifecycleContent: some View {
        editorScreen
        .onPreferenceChange(EditingPreviewSizeKey.self) { size in
            if motionDraft == nil && !canvasMode && effectDraft == nil && colorDraft == nil && size.width > 0 && size.height > 0 { editingPreviewSize = size }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            guard let item = notification.object as? AVPlayerItem, item === player.currentItem,
                  wantsPlayback, !isSeeking, !previewLoading,
                  player.currentTime().seconds >= project.duration - 0.08 else { return }
            if let range = transitionPlaybackRange {
                playhead = range.lowerBound
                seekPreview(playAfter: true)
                return
            }
            pausePlayback()
            playhead = project.duration
            schedulePreviewStill(item: item, logicalTime: playhead)
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { notification in
            guard let item = notification.object as? AVPlayerItem, item === player.currentItem else { return }
            pausePlayback()
            previewError = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
                ?? item.error?.localizedDescription ?? "영상 재생 중 합성 오류가 발생했습니다."
        }
        .task(id: mediaMetadataKey) { await loadTrackMetadata() }
        .onChange(of: mainClipTool) { _, tool in
            if tool != .rotation { discardMainClipRotationDraft() }
        }
        .onChange(of: selectedClipID) { _, id in
            if let draft = mainClipRotationDraft, draft.original.id != id { discardMainClipRotationDraft() }
        }
        .onChange(of: project.clips) { _, clips in
            if let draft = mainClipRotationDraft, !clips.contains(draft.original) { discardMainClipRotationDraft() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                cancelMainTrim()
                if pipTrimID != nil { clearTrimFrameSession() }
                if scrubStart != nil {
                    scrubNeedsResumeSeek = true
                    stopTimelineScrub()
                }
                if motionDraft != nil {
                    finishMotionEditor(save:true, rebuild:false)
                    motionResumeRefresh = true
                }
                motionPlayAfterBuild = false; cancelMotionFastFrame()
                resetOverlayMove()
                trackRowDrag = nil
                trackDrag = nil
                stopAudioAudition()
                pausePlayback(); finishRecording()
            } else if phase == .active && motionResumeRefresh {
                motionResumeRefresh = false; scrubNeedsResumeSeek = false
                refreshPreview()
            } else if phase == .active && scrubNeedsResumeSeek {
                scrubNeedsResumeSeek = false
                seek(to: playhead)
            }
        }
        .onAppear {
            guard playerTimeObserver == nil else { return }
            selectedClipID = project.clips.first?.id
            let savedHistory = library.loadHistory(projectID: project.id)
            history = savedHistory.undo
            redoHistory = savedHistory.redo
            if project.overlays == nil { project.overlays = project.canvasOverlays }
            // 시스템 폰트 목록에는 이후 프로젝트에서 가져온 폰트를 섞지 않습니다.
            _ = ProjectFont.systemChoices
            importedTextFonts = ProjectFont.importedChoices(in: library.projectFile("fonts", projectID: project.id).deletingLastPathComponent())
            let loadedFiles = Set(importedTextFonts.compactMap(\.file))
            for item in project.canvasOverlays {
                if let file = item.fontFile, !loadedFiles.contains(file),
                   let name = try? ProjectFont.register(library.projectFile(file, projectID: project.id)),
                   !importedTextFonts.contains(where: { $0.file == file }) {
                    importedTextFonts.append(TextFontChoice(title: name, name: name, file: file))
                }
            }
            refreshPreview()
        }
        .onDisappear {
            cancelMainTrim()
            if pipTrimID != nil { clearTrimFrameSession() }
            editorSnackbar = nil
            resetOverlayMove()
            trackRowDrag = nil
            trackDrag = nil
            if scrubStart != nil {
                if showFullPreview { finishTimelineScrub(at: playhead) }
                else { stopTimelineScrub() }
            }
            scrubNeedsResumeSeek = false
            // 전체화면 미리보기 전환 중에는 플레이어를 유지합니다.
            guard !showFullPreview else { return }
            finishMotionEditor(save:true, rebuild:false)
            advancedVisualRefresh?.cancel()
            advancedTask?.cancel()
            effectRefreshTask?.cancel()
            transitionRefreshTask?.cancel(); transitionRefreshTask = nil
            motionPlayAfterBuild = false; cancelMotionFastFrame()
            if canvasMode { discardCanvasDraft() }
            cancelColorFastPreview(); colorSourceTask?.cancel(); colorReferenceTask?.cancel()
            cancelPreviewStill(clear: true)
            finishRecording(); previewTask?.cancel(); trimPreviewTask?.cancel(); trimPreviewGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator?.cancelAllCGImageGeneration(); pausePlayback()
            stopAudioAudition()
            audioMode = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            if let playerTimeObserver { player.removeTimeObserver(playerTimeObserver); self.playerTimeObserver = nil }
            persist()
        }
    }

    private var editorAssetPickerContent: some View {
        editorLifecycleContent
        .background {
            Color.clear.frame(width: 1, height: 1)
                .sheet(isPresented: $showStickerImporter, onDismiss: {
                    stickerImportError = pendingStickerImportError
                    pendingStickerImportError = nil
                }) {
                    EditorDocumentPicker(contentTypes: [.image, .data], onSelect: { source in
                        importSticker(source)
                        showStickerImporter = false
                    }, onCancel: { showStickerImporter = false })
                }
                .alert("스티커 가져오기 실패", isPresented: Binding(
                    get: { stickerImportError != nil },
                    set: { if !$0 { stickerImportError = nil } }
                )) {
                    Button("확인", role: .cancel) { stickerImportError = nil }
                } message: { Text(stickerImportError ?? "") }
        }
        .background {
            // 독립적인 프레젠테이션 호스트에서 글꼴 선택기와 오류창을 표시합니다.
            Color.clear
                .frame(width: 1, height: 1)
                .sheet(item: $fontImportRequest, onDismiss: {
                    fontImportError = pendingFontImportError
                    pendingFontImportError = nil
                }) { request in
                    EditorDocumentPicker(onSelect: { source in
                        importTextFont(source, request: request)
                        fontImportRequest = nil
                    }, onCancel: {
                        fontImportRequest = nil
                    })
                }
                .alert("글꼴 가져오기 실패", isPresented: Binding(
                    get: { fontImportError != nil },
                    set: { if !$0 { fontImportError = nil } }
                )) {
                    Button("확인", role: .cancel) { fontImportError = nil }
                } message: {
                    Text(fontImportError ?? "")
                }
        }
    }

    private var editorDocumentContent: some View {
        editorAssetPickerContent
        .fileImporter(isPresented: $showLUTImporter, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .plainText, .plainText]) { result in
            do { try importColorLUT(result.get()) }
            catch {
                if (error as NSError).domain != NSCocoaErrorDomain || (error as NSError).code != CocoaError.Code.userCancelled.rawValue {
                    colorError = error.localizedDescription
                }
            }
        }
        .fileImporter(isPresented: $showSubtitleImporter, allowedContentTypes: [UTType(filenameExtension: "srt") ?? .plainText, .plainText]) { result in
            do {
                let source = try result.get()
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                let cues = try SubtitleCodec.parse(Data(contentsOf: source))
                guard cues.allSatisfy({ $0.start >= 0 && $0.end <= project.duration + 0.001 }) else { throw SubtitleError.outsideProject }
                pausePlayback(); pushUndo()
                let overlays = cues.map { cue in
                    CanvasOverlay(text: cue.text, x: 0.5, y: 0.85, visibleFrom: cue.start, visibleUntil: min(project.duration, cue.end))
                }
                project.overlays = project.canvasOverlays + overlays
                if let first = overlays.first { overlaySelection = first.id; selectedTrack = .overlay(first.id) }
                persist()
            } catch { if (error as? CocoaError)?.code != .userCancelled { importError = error.localizedDescription } }
        }
        .fileExporter(isPresented: $showSubtitleExporter, document: subtitleDocument,
                      contentType: UTType(filenameExtension: "srt") ?? .plainText, defaultFilename: "subtitles.srt") { result in
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled { exportError = error.localizedDescription }
        }
        .photosPicker(isPresented: $showBackgroundPicker, selection: $backgroundItem, matching: .images)
        .onChange(of: backgroundItem) { _, item in
            guard let item, canvasDraft != nil, !canvasImporting else { return }
            importCanvasBackground(item)
        }
    }

    private var editorAudioLinkContent: some View {
        editorDocumentContent
        .background {
            Color.clear.frame(width: 1, height: 1)
                .alert("원본 오디오 연결", isPresented: $showAudioReconnectConfirmation, presenting: audioReconnectRequest) { request in
                    Button("취소", role: .cancel) { audioReconnectRequest = nil }
                    Button(request.actionTitle) { completeOriginalAudioReconnect(request) }
                } message: { request in
                    Text(request.message)
                }
        }
        .background {
            Color.clear.frame(width: 1, height: 1)
                .alert("원본 오디오", isPresented: Binding(
                    get: { audioLinkError != nil }, set: { if !$0 { audioLinkError = nil } }
                )) {
                    Button("확인", role: .cancel) { audioLinkError = nil }
                } message: { Text(audioLinkError ?? "") }
        }
    }

    private var editorMediaContent: some View {
        editorAudioLinkContent
        .sheet(isPresented: $showAddPicker) {
            MediaSelectionView { assets in
                guard !assets.isEmpty, !importing else { return }
                importing = true
                Task { await appendAssets(assets) }
            }
        }
        .sheet(item: $advancedTimeRequest) { request in
            AdvancedTimePanel(request: request) { choice in
                advancedTimeRequest = nil
                startAdvancedTimeEdit(request, choice: choice)
            }
        }
        .sheet(isPresented: $showEditingTemplates) {
            EditingTemplatesPanel(mode: .editor, initialID: project.recentTemplateID ?? ProjectTemplateChoice.basicID,
                                  project: project, sourceClipID: selectedClipID, browseMemory: $browseMemory) { selection in
                guard let choice = selection.choice else { return }
                showEditingTemplates = false
                applyEditingTemplate(choice, addTitle: selection.addTitle)
            }
        }
        .background {
            Color.clear.frame(width:1,height:1)
                .alert("고급 편집", isPresented: Binding(get:{ advancedError != nil },set:{ if !$0 { advancedError = nil } })) {
                    Button("확인",role:.cancel) { advancedError = nil }
                } message: { Text(advancedError ?? "") }
        }
        .alert("미디어를 추가하지 못했습니다", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("확인", role: .cancel) { importError = nil }
        } message: { Text(importError ?? "") }
        .alert("영상 제목", isPresented: $showTitleEditor) {
            TextField("제목", text: $titleDraft)
            Button("취소", role: .cancel) {}
            Button("적용") {
                let title = String(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
                guard !title.isEmpty, project.duration > 0 else { return }
                pushUndo()
                var overlays = project.canvasOverlays
                if let index = overlays.firstIndex(where: { $0.id == editingOverlay }) {
                    overlays[index].text = title
                } else {
                    let start = min(playhead, max(0, project.duration - 0.1))
                    let item = CanvasOverlay(text: title, x: 0.5, y: 0.65 + Double(overlays.count % 4) * 0.07,
                                             visibleFrom: start, visibleUntil: min(project.duration, start + 3))
                    overlays.append(item)
                    overlaySelection = item.id
                    selectedTrack = .overlay(item.id)
                    pipSelection = nil
                    if playhead >= project.duration { seek(to: start) }
                }
                project.overlays = overlays
                persist()
            }
        }
    }

    private var audioImportContentTypes: [UTType] {
        if audioImportKind == "extracted" {
            return [UTType.movie]
        }
        return [UTType.audio]
    }

    private func handleAudioImport(_ result: Result<URL, Error>) {
        guard !importing else { return }
        let source: URL
        switch result {
        case .success(let url):
            source = url
        case .failure(let error):
            let failure = error as NSError
            if failure.domain != NSCocoaErrorDomain || failure.code != CocoaError.Code.userCancelled.rawValue {
                importError = error.localizedDescription
            }
            return
        }
        let kind: String = audioImportKind
        let start: Double = audioAddStart
        let projectID: UUID = project.id
        let volume: Float = kind == "music" ? 0.25 : 1.0
        let label: String = source.deletingPathExtension().lastPathComponent
        importing = true
        Task {
            defer { importing = false }
            do {
                let name: String = try await library.importMusic(source, projectID: projectID)
                let cue = AudioCue(file: name, label: label, start: start, volume: volume, kind: kind)
                addCue(cue)
                if playhead >= project.duration { seek(to: start) }
            } catch {
                let failure = error as NSError
                if failure.domain != NSCocoaErrorDomain || failure.code != CocoaError.Code.userCancelled.rawValue {
                    importError = error.localizedDescription
                }
            }
        }
    }

    var body: some View {
        editorMediaContent
        .fileImporter(isPresented: $showMusicPicker,
                      allowedContentTypes: audioImportContentTypes,
                      onCompletion: handleAudioImport)
        .sheet(isPresented: $showSubtitleTranslation) {
            if #available(iOS 18.0, *) {
                SubtitleTranslationView(items: project.canvasOverlays.filter { $0.hidden != true && $0.locked != true && !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { original, translated, keepOriginal in
                    applyTranslatedCaptions(original: original, translated: translated, keepOriginal: keepOriginal)
                }
            }
        }
        .sheet(isPresented: $showExport) { ExportSheet(project: project, library: library) }
        .onChange(of: showFullPreview) { _, showing in
            if showing { stopAudioAudition() }
        }
        .fullScreenCover(isPresented: $showFullPreview) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                EditorPlayerView(player: player).ignoresSafeArea()
                previewStillLayer.ignoresSafeArea()
                colorComparisonOverlay.ignoresSafeArea()
                overlayPreview.ignoresSafeArea()
                VStack { Spacer(); playbackBar.padding(10).background(.black.opacity(0.7)) }.foregroundStyle(.white)
                HStack(spacing: 6) {
                    if colorDraft != nil { colorPreviewCompareControls }
                    Button { showFullPreview = false } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 44, height: 44).background(.black.opacity(0.58), in: Circle())
                    }.accessibilityLabel("전체 화면 미리보기 닫기")
                }.padding(.top, 14).padding(.trailing, 16)
            }.preferredColorScheme(.dark)
        }
        .alert("내보내기 오류", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) { Button("확인", role: .cancel) {} } message: { Text(exportError ?? "") }
    }

    private var editorScreen: some View {
        GeometryReader { geometry in
            Group {
                if advancedProcessing != nil {
                    AnyView(advancedProcessingView)
                } else if let draft = advancedVisualDraft {
                    AnyView(advancedVisualLayout(draft: draft, size: geometry.size))
                } else if let clip = cropEditingClip {
                    AnyView(MainClipCropEditor(clip: clip, url: library.mediaURL(for: clip, projectID: project.id),
                                               time: cropEditingTime, canApplyAll: project.clips.count > 1, finish: finishMainClipCrop).id(clip.id))
                } else if transitionDraft != nil {
                    AnyView(transitionEditorLayout(size: geometry.size))
                } else if canvasMode {
                    AnyView(canvasEditorLayout(size: geometry.size))
                } else if stickerMode {
                    stickerEditorLayout(size: geometry.size)
                } else if effectDraft != nil || colorDraft != nil {
                    AnyView(effectEditorLayout(size: geometry.size))
                } else if audioMode {
                    audioEditorLayout(size: geometry.size)
                } else if activeTool == "오디오", let cue = selectedAudioCue, let tool = audioTimelineTool {
                    AnyView(audioDetailEditorLayout(size: geometry.size, cue: cue, tool: tool))
                } else if textMode {
                    if geometry.size.width > geometry.size.height {
                        HStack(spacing: 0) { AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity); AnyView(textModePanel(scrollOptions: true)).frame(width: geometry.size.width * 0.43) }
                    } else {
                        VStack(spacing: 0) { AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity); AnyView(textModePanel()) }
                    }
                } else if geometry.size.width > geometry.size.height {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(GeometryReader { proxy in Color.clear.preference(key: EditingPreviewSizeKey.self, value: proxy.size) })
                            playbackBar
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        VStack(spacing: 0) {
                            topBar
                            AnyView(timeline).frame(maxHeight: .infinity)
                            AnyView(toolPanel).zIndex(2)
                        }
                        .frame(width: geometry.size.width * 0.48)
                    }
                } else {
                    VStack(spacing: 0) {
                        topBar
                        AnyView(preview).frame(maxHeight: .infinity)
                            .background(GeometryReader { proxy in Color.clear.preference(key: EditingPreviewSizeKey.self, value: proxy.size) })
                        playbackBar
                            .padding(.top, 10)
                            .background(AppTheme.surface)
                            .overlay(alignment: .top) {
                                Capsule().fill(AppTheme.secondaryText.opacity(0.65))
                                    .frame(width: 36, height: 4).padding(.top, 2)
                                    .allowsHitTesting(false)
                            }
                            .contentShape(Rectangle())
                            .simultaneousGesture(timelineResizeGesture(availableHeight: geometry.size.height))
                            .accessibilityHint("위아래로 드래그하여 타임라인 높이 조절")
                            .accessibilityAdjustableAction { direction in
                                let current = timelineHeight(availableHeight: geometry.size.height)
                                switch direction {
                                case .increment: userTimelineHeight = min(geometry.size.height * 0.52, current + 32)
                                case .decrement: userTimelineHeight = max(0, current - 32)
                                @unknown default: break
                                }
                            }
                        AnyView(timeline).frame(height: timelineHeight(availableHeight: geometry.size.height, translation: timelineResizeTranslation))
                        AnyView(toolPanel).zIndex(2)
                    }
                }
            }
            .task(id: "\(textMode)-\(textTab)-\(stickerMode)-\(stickerTab)-\(animationTab)-\(stickerDraft?.gifFile ?? "")-\(stickerDraft?.stickerPackID ?? "")") {
                let builtInMotion = stickerMode && stickerTab == "컬렉션" && stickerDraft?.hasBuiltInStickerMotion == true
                guard animationDraftPreview || builtInMotion || (stickerMode && stickerDraft?.gifFile?.lowercased().hasSuffix(".gif") == true) else { return }
                // 프레임 간 실제 경과 시간을 사용해 미리보기 속도가 출력과 달라지지 않게 합니다.
                var lastTick = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(33)) }
                    catch { break }
                    guard !Task.isCancelled else { break }
                    let now = ProcessInfo.processInfo.systemUptime
                    textAnimationPreviewTime += max(0, now - lastTick)
                    lastTick = now
                }
            }
            .overlay(alignment: .top) {
                if let notice = editorSnackbar {
                    editorSnackbarView(notice)
                        .padding(.horizontal, 16)
                        .padding(.top, 62)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .zIndex(5)
                }
            }
            .task(id: editorSnackbar?.id) {
                guard let id = editorSnackbar?.id else { return }
                do { try await Task.sleep(for: .milliseconds(2000)) }
                catch { return }
                guard !Task.isCancelled, editorSnackbar?.id == id else { return }
                withAnimation(.easeOut(duration: 0.18)) { editorSnackbar = nil }
            }
            .interactiveDismissDisabled(importing)
            .background(AppTheme.background)
            .disabled(importing)
            .overlay {
                if importing {
                    VStack(spacing: 10) {
                        ProgressView().tint(AppTheme.accent)
                        Text("미디어 불러오는 중…").font(.footnote)
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            }
        }
    }

    private func editorSnackbarView(_ notice: EditorSnackbarNotice) -> some View {
        HStack(spacing: 9) {
            Image(systemName: notice.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
            Text(notice.message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(AppTheme.secondaryText.opacity(0.18), lineWidth: 1) }
        .shadow(color: .black.opacity(0.18), radius: 7, y: 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("editor.snackbar")
    }

    private func showEditorSnackbar(_ message: String, icon: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            editorSnackbar = EditorSnackbarNotice(message: message, icon: icon)
        }
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    // 영상 위에 배치하는 제목과 별개인 프로젝트 이름 편집입니다.
    private var projectNameButton: some View {
        Button {
            pausePlayback()
            projectNameDraft = project.name
            showProjectNameEditor = true
        } label: {
            HStack(spacing: 4) {
                Text(project.name)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                Image(systemName: "pencil")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.secondaryText)
                    .fixedSize()
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(importing)
            .accessibilityLabel("프로젝트 이름 변경")
            .accessibilityValue(project.name)
            .accessibilityIdentifier("editor.renameProject")
            .alert("프로젝트 이름 변경", isPresented: $showProjectNameEditor) {
                TextField("프로젝트 이름", text: $projectNameDraft)
                Button("취소", role: .cancel) {}
                Button("저장") { saveProjectName() }
                    .disabled(projectNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("프로젝트 목록에 표시되는 이름이에요.")
            }
    }

    private func saveProjectName() {
        let name = projectNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != project.name else { return }
        finishMotionEditor(save: true)
        pushUndo()
        project.name = name
        persist()
    }

    private var topBar: some View {
        HStack(spacing: 4) {
            Button { finishMotionEditor(save:true,rebuild:false); persist(); dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
            }.disabled(importing).accessibilityLabel("프로젝트 목록으로")
            VStack(alignment: .leading, spacing: 3) {
                projectNameButton
                Button(motionDraft?.hasChanges == true ? "키프레임 편집 중" : (library.indexSaveFailed || library.historySaveFailed ? "저장 실패 · 재시도" : "자동 저장됨")) {
                    finishMotionEditor(save:true)
                    persist()
                }.disabled(motionDraft?.hasChanges == true || (!library.indexSaveFailed && !library.historySaveFailed))
                    .font(.system(size: 11))
                    .foregroundStyle(library.indexSaveFailed || library.historySaveFailed ? Color.red : AppTheme.secondaryText)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Picker("편집 도구", selection: $editorToolMode) {
                    Label("간편", systemImage: "sparkles").tag("easy")
                    Label("프로", systemImage: "slider.horizontal.3").tag("pro")
                }
            } label: {
                Text(editorToolMode == "easy" ? "간편" : "PRO")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(AppTheme.accent)
                    .frame(minWidth: 42, minHeight: 44).background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }.accessibilityLabel("편집 도구 모드").accessibilityValue(editorToolMode == "easy" ? "간편" : "프로")
            Button { finishMotionEditor(save:true); undo() } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44).contentShape(Rectangle())
            }.disabled(history.isEmpty && motionDraft?.hasChanges != true)
                .opacity(history.isEmpty && motionDraft?.hasChanges != true ? 0.35 : 1).accessibilityLabel("실행 취소")
            Button { finishMotionEditor(save:true); redo() } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44).contentShape(Rectangle())
            }.disabled(redoHistory.isEmpty || motionDraft?.hasChanges == true)
                .opacity(redoHistory.isEmpty || motionDraft?.hasChanges == true ? 0.35 : 1).accessibilityLabel("다시 실행")
            Button {
                pausePlayback(); showEditingTemplates = true
            } label: {
                Image(systemName: "rectangle.stack").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppTheme.accent).frame(width: 44, height: 44)
            }.disabled(audioBusy || importing || project.clips.isEmpty || motionDraft != nil ||
                       mainClipTool == .speed || mainClipTool == .rotation)
                .accessibilityLabel("프로젝트 템플릿").accessibilityIdentifier("editor.templates")
            Button { finishMotionEditor(save:true); pausePlayback(); showExport = true } label: {
                Group {
                    if horizontalSizeClass == .compact {
                        Image(systemName: "arrow.up.right").font(.system(size: 16, weight: .bold)).frame(width: 44)
                    } else {
                        Label("내보내기", systemImage: "arrow.up.right").font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 12)
                    }
                }.frame(minHeight: 44).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }.accessibilityLabel("내보내기").accessibilityIdentifier("editor.export")
        }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).padding(.horizontal, 8).padding(.vertical, 5)
            .background(AppTheme.surface)
    }

    private var preview: some View {
        ZStack {
            (showCanvasBoundary ? Color(white: 0.18) : Color.black)
            if showCanvasBoundary && previewCanvas.width > 0 && previewCanvas.height > 0 {
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                    Rectangle().fill(.black)
                        .frame(width: previewCanvas.width * scale, height: previewCanvas.height * scale)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }.allowsHitTesting(false)
            }
            EditorPlayerView(player: player)
            previewStillLayer
            colorComparisonOverlay
            if (trimDragClipID != nil || pipTrimID != nil), let image = trimPreviewImage {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
            if showCanvasBoundary && previewCanvas.width > 0 && previewCanvas.height > 0 {
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                    Rectangle().strokeBorder(.white.opacity(0.8), lineWidth: 1)
                        .frame(width: previewCanvas.width * scale, height: previewCanvas.height * scale)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }.allowsHitTesting(false)
            }
            overlayPreview
            if motionCanEdit && !showFullPreview { motionPreviewGestureSurface.allowsHitTesting(scrubStart == nil) }
            if showCanvasSafeArea && previewCanvas.width > 0 && previewCanvas.height > 0 {
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                    Rectangle().strokeBorder(.white.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .frame(width: previewCanvas.width * scale * 0.9, height: previewCanvas.height * scale * 0.9)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }.allowsHitTesting(false)
            }
            // 기존 정상 프레임이 있으면 정지 프레임을 교체하는 동안 화면을 가리지 않습니다.
            // 실제 새 합성 준비(초기 불러오기/편집 변경)의 로딩 표시는 유지합니다.
            if trimDragClipID == nil && pipTrimID == nil && (previewLoading || (scrubStart == nil && !wantsPlayback && previewStillTask != nil && previewStillImage == nil)) {
                ProgressView().tint(.white).accessibilityLabel("미리보기 준비 중")
            } else if trimDragClipID == nil && pipTrimID == nil, let previewError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text(previewError).font(.footnote).multilineTextAlignment(.center)
                    Button("미리보기 다시 불러오기") { refreshPreview() }
                        .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                }.foregroundStyle(.white).padding(16)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14)).padding()
            } else if trimDragClipID == nil && pipTrimID == nil && !wantsPlayback, let stillError = previewStillError {
                VStack {
                    Spacer()
                    Button { refreshPreview() } label: {
                        Label(stillError + " · 다시 불러오기", systemImage: "arrow.clockwise")
                            .font(.system(size: 10, weight: .medium)).multilineTextAlignment(.center)
                            .padding(8).foregroundStyle(.white)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                    Spacer(minLength: 12).frame(height: 44)
                }.padding(8)
            }
            VStack { HStack {
                Text(canvasDisplayRatio ?? "원본 비율").font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(7).foregroundStyle(.white).background(.black.opacity(0.6), in: Capsule())
                Spacer(minLength: 4)
                if colorDraft != nil { colorPreviewCompareControls }
            }; Spacer(); HStack { Spacer(); Button { finishMotionEditor(save:true); showFullPreview = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14)).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle()) }.disabled(audioMode && (recorder != nil || audioBusy)).accessibilityLabel("전체 화면 미리보기") } }.padding(12)
        }.clipped().accessibilityIdentifier("editor.preview")
    }

    // 일시정지 상태에서는 AVPlayerLayer의 표시 갱신에만 의존하지 않고,
    // 동일한 AVVideoComposition으로 실제 합성된 프레임을 표시합니다.
    @ViewBuilder
    private var previewStillLayer: some View {
        if (!wantsPlayback || isSeeking), trimDragClipID == nil, pipTrimID == nil, let image = previewStillImage,
           let time = previewStillTime,
           scrubStart != nil || abs(time - playhead) < 0.025 || previewLoading || isSeeking || previewStillTask != nil ||
                previewStillError != nil || previewError != nil || motionFastTask != nil {
            Image(uiImage: image).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    // 타임라인을 끄는 동안만 임시 오버레이를 렌더링합니다.
    // 프로젝트/Undo/AVPlayer는 변경하지 않아 커서가 고정되고 손을 뗄 때 한 번만 저장됩니다.
    private func overlayForTimelinePreview(_ item: CanvasOverlay) -> CanvasOverlay {
        guard let drag = trackDrag, drag.id == .overlay(item.id) else { return item }
        let original = item.interval(duration: project.duration)
        guard abs(original.lowerBound - drag.start) < 0.000001,
              abs(original.upperBound - drag.end) < 0.000001 else { return item }
        let range = drag.displayRange(duration: project.duration)
        return item.applyingTimelineRange(range, movingFrom: drag.leading == nil ? drag.start : nil)
    }

    private var previewOverlays: [CanvasOverlay] {
        motionPreviewProject.canvasOverlays.map { overlayForTimelinePreview($0) }
    }

    private var overlayPreview: some View {
        GeometryReader { proxy in
            if previewCanvas.width > 0, previewCanvas.height > 0, !previewLoading, previewError == nil {
                let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                let width = previewCanvas.width * scale
                let height = previewCanvas.height * scale
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if advancedVisualDraft == nil && motionDraft == nil && !overlayDraftMode && !showFullPreview && trimDragClipID == nil { pipHandles(canvas: CGSize(width: width, height: height)) }
                    ForEach(previewOverlays.filter {
                        $0.hidden != true && ($0.interval(duration: project.duration).contains(trimOverlayTime ?? playhead) || (overlayDraftMode && editingOverlay == $0.id))
                    }) { item in
                        let storedPosition = MotionPoint.position(item.motion, at: trimOverlayTime ?? playhead, fallback: CGPoint(x: item.x, y: item.y))
                        let position = overlayDragPosition?.id == item.id ? (overlayDragPosition?.point ?? storedPosition) : storedPosition
                        let layoutItem = itemWithPreviewBox(textPreviewItem(item))
                        let layout = OverlayArtwork.layout(for: layoutItem, in: CGSize(width: width, height: height))
                        let size = layout.size
                        let animationTime = trimOverlayTime ?? playhead
                        let isAnimationPreview = animationDraftPreview && editingOverlay == item.id
                        let showsSelection = motionDraft == nil && !showFullPreview && !wantsPlayback && overlaySelection == item.id
                        let showsResizeHandle = showsSelection && !isAnimationPreview && item.text != nil && item.locked != true
                        let animation: OverlayAnimationState = {
                            if overlayDraftMode && editingOverlay == item.id {
                                guard isAnimationPreview else {
                                    if stickerMode && stickerTab == "컬렉션" && overlayDragStart == nil && overlayPinch == nil && overlayRotate == nil {
                                        return StickerPackLibrary.motion(for: item, elapsed: textAnimationPreviewTime)
                                    }
                                    return OverlayAnimationState()
                                }
                                let part: OverlayAnimationState.PreviewPart = animationTab == "아웃" ? .exit : animationTab == "루프" ? .loop : .entrance
                                return OverlayAnimationState.preview(for: item, elapsed: textAnimationPreviewTime, duration: project.duration, part: part)
                            }
                            return OverlayAnimationState.value(for: item, time: animationTime, duration: project.duration)
                        }()
                        // 드래그 중에는 텍스트의 일시적인 애니메이션 변위를 제거해
                        // 표시되는 중심과 저장될 중심 및 가이드선이 일치하게 합니다.
                        let displayedAnimation = item.text != nil && overlayDragPosition?.id == item.id ? OverlayAnimationState() : animation
                        ArtworkPreview(item: layoutItem, size: size, fontSize: layout.fontSize, gifURL: item.gifFile.map { library.stickerMediaURL($0, projectID: project.id) }, time: stickerMode && editingOverlay == item.id && item.gifFile != nil ? textAnimationPreviewTime : (trimOverlayTime ?? playhead) - (item.visibleFrom ?? 0))
                        // 기존 수동 불투명도는 텍스트에만 적용하고 선택 영역은 편집 가능하게 유지합니다.
                        .opacity(item.opacity(at: animationTime))
                        .overlay {
                            if showsSelection {
                                RoundedRectangle(cornerRadius: 5).strokeBorder(AppTheme.accent, lineWidth: 1.5)
                                    .allowsHitTesting(false)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if textMode {
                                if editingOverlay == item.id { textTab = "입력"; textFocused = true }
                                return
                            }
                            if stickerMode { return }
                            inspectorOpen = true
                            overlaySelection = item.id
                            selectedTrack = .overlay(item.id)
                            pipSelection = nil
                            activeTool = item.text == nil ? "스티커" : "텍스트"
                            if item.locked != true && !overlayDraftMode {
                                if item.text != nil { beginTextMode(item) }
                                else { beginStickerMode(item) }
                            }
                        }
                        .gesture(overlayMoveGesture(item: item, position: position, size: size,
                                                    canvas: CGSize(width: width, height: height), isAnimationPreview: isAnimationPreview))
                        .overlay(alignment: .bottomTrailing) {
                            if showsResizeHandle {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 30, height: 30).background(AppTheme.accent, in: Circle())
                                    .frame(width: 44, height: 44).contentShape(Rectangle()).offset(x: 14, y: 14)
                                    .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { value in
                                        if overlayBoxDrag?.id != item.id {
                                            pausePlayback()
                                            let defaultWidth = min(width * 0.86, min(width, height) * 0.84) / width
                                            let initialWidth = item.textBoxWidth ?? defaultWidth
                                            let initialHeight = item.textBoxHeight ?? Double(size.height / height / item.safeScale)
                                            overlayBoxDrag = (item.id, initialWidth, initialWidth, initialHeight, initialHeight, false, false)
                                        }
                                        guard let drag = overlayBoxDrag, drag.id == item.id else { return }
                                        let nextWidth = min(1, max(0.15, drag.initialWidth + Double(value.translation.width) / width / item.safeScale * 2))
                                        let nextHeight = min(1, max(0.05, drag.initialHeight + Double(value.translation.height) / height / item.safeScale * 2))
                                        let changedWidth = abs(value.translation.width) > 2
                                        let changedHeight = abs(value.translation.height) > 2
                                        overlayBoxDrag = (item.id, drag.initialWidth, nextWidth, drag.initialHeight, nextHeight, changedWidth, changedHeight)
                                    }.onEnded { _ in
                                        defer { overlayBoxDrag = nil }
                                        guard let drag = overlayBoxDrag, drag.id == item.id,
                                              drag.changedWidth || drag.changedHeight,
                                              let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                                        if !overlayDraftMode { pushUndo() }
                                        if drag.changedWidth { project.overlays?[index].textBoxWidth = drag.width }
                                        if drag.changedHeight { project.overlays?[index].textBoxHeight = drag.height }
                                        if !overlayDraftMode { persist() }
                                    })
                                    .accessibilityLabel("텍스트 상자 크기 조절")
                            }
                        }
                        .simultaneousGesture(MagnificationGesture().onChanged { value in
                            guard !isAnimationPreview, item.locked != true, overlaySelection == item.id,
                                  !overlayDraftMode || editingOverlay == item.id, trimDragClipID == nil,
                                  let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                            if overlayPinch == nil {
                                if !overlayDraftMode && overlayRotate == nil { pushUndo() }
                                pausePlayback(); overlayPinch = (item.id, project.overlays?[index].scale(at: playhead) ?? 1)
                            }
                            guard let state = overlayPinch, state.id == item.id else { return }
                            project.overlays?[index].setScale(min(2, max(0.35, state.scale * value)), at: playhead)
                        }.onEnded { _ in
                            guard overlayPinch?.id == item.id else { return }
                            overlayPinch = nil; if !overlayDraftMode { persist() }
                        })
                        .simultaneousGesture(RotationGesture().onChanged { value in
                            guard !isAnimationPreview, item.locked != true, overlaySelection == item.id,
                                  !overlayDraftMode || editingOverlay == item.id, trimDragClipID == nil,
                                  let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                            if overlayRotate == nil {
                                if !overlayDraftMode && overlayPinch == nil { pushUndo() }
                                pausePlayback(); overlayRotate = (item.id, project.overlays?[index].rotation(at: playhead) ?? 0)
                            }
                            guard let state = overlayRotate, state.id == item.id else { return }
                            project.overlays?[index].setRotation(state.degrees + value.degrees, at: playhead)
                        }.onEnded { _ in
                            guard overlayRotate?.id == item.id else { return }
                            overlayRotate = nil; if !overlayDraftMode { persist() }
                        })
                        // 텍스트, 배경, 선택 테두리와 핸들을 하나의 좌표계에서 변환합니다.
                        // 크기/회전/페이드는 장식을 추가한 뒤 적용해야 서로 어긋나지 않습니다.
                        .compositingGroup()
                        .scaleEffect(displayedAnimation.scale * item.scale(at: animationTime) / item.safeScale)
                        .rotationEffect(.degrees(item.rotation(at: animationTime) + displayedAnimation.rotation))
                        .opacity(displayedAnimation.opacity)
                        .position(x: (position.x + displayedAnimation.x) * width, y: (position.y + displayedAnimation.y) * height)
                    }
                    overlayCenterGuides(width: width, height: height)
                }.frame(width: width, height: height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }.allowsHitTesting(!showFullPreview && scrubStart == nil && trackDrag == nil && trimDragClipID == nil && !audioMode && motionDraft == nil && transitionDraft == nil && !canvasMode && effectDraft == nil && colorDraft == nil &&
                           !(activeTool == "오디오" && selectedAudioCue != nil && audioTimelineTool != nil))
        .onChange(of: overlayMoveGestureActive) { _, active in
            guard !active else { return }
            DispatchQueue.main.async {
                if !overlayMoveGestureActive { resetOverlayMove() }
            }
        }
    }

    private func overlayMoveGesture(item: CanvasOverlay, position: CGPoint, size: CGSize,
                                    canvas: CGSize, isAnimationPreview: Bool) -> some Gesture {
        let width = max(1, canvas.width)
        let height = max(1, canvas.height)
        return DragGesture(coordinateSpace: .global)
            .updating($overlayMoveGestureActive) { _, state, transaction in
                state = true; transaction.disablesAnimations = true
            }
            .onChanged { value in
                guard !isAnimationPreview, item.locked != true, !overlayDraftMode || editingOverlay == item.id else { return }
                guard overlayDragPosition == nil || overlayDragPosition?.id == item.id else { return }
                if overlayDragStart == nil {
                    pausePlayback()
                    overlayDragStart = position
                    overlayCenterSnap = CanvasCenterSnap.Axes()
                    overlaySelection = item.id
                    selectedTrack = .overlay(item.id)
                    pipSelection = nil
                    activeTool = item.text == nil ? "스티커" : "텍스트"
                }
                guard let start = overlayDragStart else { return }
                let insetX = min(0.5, size.width / width / 2)
                let insetY = min(0.5, size.height / height / 2)
                let raw = CGPoint(x: start.x + value.translation.width / width,
                                  y: start.y + value.translation.height / height)
                if item.text != nil {
                    let snapped = CanvasCenterSnap.resolve(raw: raw, canvas: CGSize(width: width, height: height),
                                                           inset: CGPoint(x: insetX, y: insetY), previous: overlayCenterSnap)
                    if (snapped.axes.x && !overlayCenterSnap.x) || (snapped.axes.y && !overlayCenterSnap.y) {
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    if overlayCenterSnap != snapped.axes { overlayCenterSnap = snapped.axes }
                    if overlayDragPosition?.point != snapped.point { overlayDragPosition = (item.id, snapped.point) }
                } else {
                    overlayCenterSnap = CanvasCenterSnap.Axes()
                    overlayDragPosition = (item.id, CGPoint(x: min(1 - insetX, max(insetX, raw.x)),
                                                           y: min(1 - insetY, max(insetY, raw.y))))
                }
            }
            .onEnded { _ in
                guard overlayDragPosition?.id == item.id else { return }
                defer { resetOverlayMove() }
                guard let draft = overlayDragPosition, draft.id == item.id,
                      let index = project.overlays?.firstIndex(where: { $0.id == item.id }),
                      let start = overlayDragStart, hypot(draft.point.x - start.x, draft.point.y - start.y) > 0.0001 else { return }
                if !overlayDraftMode { pushUndo() }
                project.overlays?[index].setStaticPosition(draft.point,at:playhead)
                if !overlayDraftMode { persist() }
            }
    }

    @ViewBuilder
    private func overlayCenterGuides(width: CGFloat, height: CGFloat) -> some View {
        if overlayMoveGestureActive && overlayDragPosition != nil && !showFullPreview {
            // 실제 영상 사각형에만 표시되는 편집용 가이드입니다. 내보내기에는 포함되지 않습니다.
            let guideColor = Color(red: 1, green: 0.18, blue: 0.25)
            if overlayCenterSnap.x {
                Rectangle().fill(guideColor).frame(width: 2, height: height)
                    .shadow(color: .black.opacity(0.8), radius: 1)
                    .position(x: width / 2, y: height / 2).allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if overlayCenterSnap.y {
                Rectangle().fill(guideColor).frame(width: width, height: 2)
                    .shadow(color: .black.opacity(0.8), radius: 1)
                    .position(x: width / 2, y: height / 2).allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func resetOverlayMove() {
        overlayDragStart = nil
        overlayDragPosition = nil
        overlayCenterSnap = CanvasCenterSnap.Axes()
    }

    private func textPreviewItem(_ item: CanvasOverlay) -> CanvasOverlay {
        guard textMode, editingOverlay == item.id, item.text?.isEmpty == true else { return item }
        var preview = item
        // 빈 입력란에서도 스타일을 미리 확인할 수 있으며 실제 저장값은 변경하지 않습니다.
        preview.text = "텍스트 입력"
        return preview
    }

    private func itemWithPreviewBox(_ item: CanvasOverlay) -> CanvasOverlay {
        guard let drag = overlayBoxDrag, drag.id == item.id else { return item }
        var value = item
        if drag.changedWidth { value.textBoxWidth = drag.width }
        if drag.changedHeight { value.textBoxHeight = drag.height }
        return value
    }

    // 재생 버튼의 탭은 유지하고 세로 드래그만 타임라인 높이에 반영합니다.
    private func isAudioLane(_ id: TrackKind) -> Bool {
        switch id {
        case .cue, .music: return true
        default: return false
        }
    }

    private func laneHeight(_ lane: StudioLane) -> CGFloat {
        isAudioLane(lane.id) ? (audioLaneHeights[lane.id] ?? .standard).points : trackLaneHeight
    }

    private func setAudioLaneHeight(_ value: TimelineAudioLaneHeight, lane: StudioLane) {
        guard isAudioLane(lane.id), trackRowDrag == nil, trackDrag == nil, scrubStart == nil else { return }
        audioLaneHeights[lane.id] = value
        UISelectionFeedbackGenerator().selectionChanged()
        if let selectedAudioCue, lane.id == .cue(selectedAudioCue.laneID) {
            // 변경한 행이 스크롤 영역 아래로 밀리면 다시 보이도록 합니다.
            audioRevealTrackID = selectedAudioCue.id
        }
    }

    private func timelineHeight(availableHeight: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let minimum = min(availableHeight * 0.22, 158 + CGFloat(min(studioLanes.count, 1)) * 38)
        let maximum = max(minimum, availableHeight * 0.52)
        let selectedAudio = activeTool == "오디오" && (selectedAudioCue != nil || selectedTrack == .music)
        // 처음 오디오 트랙을 추가했을 때 기본 타임라인에서 영상과 음원을 함께 볼 공간을 확보합니다.
        // 사용자가 직접 조정한 타임라인 높이는 그대로 존중합니다.
        let selectedLaneHeight = studioLanes.first(where: { lane in lane.clips.contains(where: { $0.id == selectedTrack }) })
            .map { laneHeight($0) } ?? TimelineAudioLaneHeight.standard.points
        let preferredAudioHeight = min(300, max(220, 158 + selectedLaneHeight))
        let hasOriginalLane = studioLanes.contains { $0.id == .cue(project.id) }
        let defaultHeight = (selectedAudio || hasOriginalLane) ? min(maximum, max(minimum, min(preferredAudioHeight, availableHeight * 0.40))) : minimum
        return min(maximum, max(minimum, (userTimelineHeight ?? defaultHeight) - translation))
    }

    private func timelineResizeGesture(availableHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($timelineResizeTranslation) { value, state, transaction in
                transaction.animation = nil
                if abs(value.translation.height) > abs(value.translation.width) { state = value.translation.height }
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                userTimelineHeight = timelineHeight(availableHeight: availableHeight, translation: value.translation.height)
            }
    }

    private var playbackBar: some View {
        let contextual = !showFullPreview ? contextualMotionDraft : nil
        let compact = contextual != nil
        let controlWidth: CGFloat = compact ? 36 : 44
        return HStack(spacing: compact ? 3 : 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "%02d:%02d.%02d", Int(playhead) / 60, Int(playhead) % 60, Int(playhead * 30) % 30))
                    .font(.system(size: compact ? 12 : 14, weight: .semibold, design: .monospaced)).foregroundStyle(AppTheme.primaryText)
                Text(" / " + project.duration.timeLabel).font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
            }.accessibilityLabel("현재 \(playhead.timeLabel), 전체 \(project.duration.timeLabel)")
            Spacer(minLength: 2)
            Button { seek(by: -1.0 / 30.0) } label: { Image(systemName: "backward.frame.fill").frame(width: controlWidth, height: 44).contentShape(Rectangle()) }.accessibilityLabel("이전 프레임")
            Button { togglePlayback() } label: {
                Image(systemName: wantsPlayback ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .semibold))
                    .frame(width: compact ? 44 : 48, height: 44).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }.disabled(previewLoading || previewError != nil || player.currentItem == nil).accessibilityLabel(wantsPlayback ? "일시정지" : "재생").accessibilityIdentifier("editor.playPause")
            Button { pausePlayback(); seek(to: 0) } label: { Image(systemName: "stop.fill").frame(width: controlWidth, height: 44).contentShape(Rectangle()) }.accessibilityLabel("정지 및 처음으로")
            Button { seek(by: 1.0 / 30.0) } label: { Image(systemName: "forward.frame.fill").frame(width: controlWidth, height: 44).contentShape(Rectangle()) }.accessibilityLabel("다음 프레임")
            Spacer(minLength: 2)
            if let contextual { contextualMotionButton(contextual) }
        }.font(.system(size: 14)).foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, compact ? 8 : 12).padding(.vertical, 5)
            .background(AppTheme.surface)
    }

    private var mediaMetadataKey: String {
        let video = (project.videoLayers ?? []).map { $0.id.uuidString + $0.clip.fileName }
        let audio = project.clips.map(\.fileName) + (project.cues ?? []).map(\.file) + [project.musicFile].compactMap { $0 }
        return (video + audio).joined(separator: "|")
    }

    private func loadTrackMetadata() async {
        for layer in project.videoLayers ?? [] where pipSizes[layer.id] == nil {
            let asset = AVURLAsset(url: library.mediaURL(for: layer.clip, projectID: project.id))
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform), !Task.isCancelled {
                pipSizes[layer.id] = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            }
        }
        let files = Set(project.clips.map(\.fileName) + (project.cues ?? []).map(\.file) + [project.musicFile].compactMap { $0 })
        for file in files where audioDurations[file] == nil && !audioFilesWithoutSound.contains(file) {
            let asset = AVURLAsset(url: library.projectFile(file, projectID: project.id))
            do {
                let tracks = try await asset.loadTracks(withMediaType: .audio)
                guard !Task.isCancelled else { return }
                guard let track = tracks.first else {
                    audioFilesWithoutSound.insert(file)
                    continue
                }
                let range = try await track.load(.timeRange)
                guard !Task.isCancelled else { return }
                guard range.start.seconds.isFinite, range.end.seconds.isFinite, range.duration.seconds.isFinite,
                      range.duration.seconds > 0 else { continue }
                audioSourceStarts[file] = max(0, range.start.seconds)
                audioSourceEnds[file] = max(0, range.end.seconds)
                audioDurations[file] = range.duration.seconds
            } catch {
                // 취소 또는 일시적 읽기 오류는 무음 영상으로 확정하지 않습니다.
                if Task.isCancelled { return }
            }
        }
    }

    private var editorAudioCues: [AudioCue] {
        let linked = project.linkedOriginalAudioCues.filter {
            audioSourceEnds[$0.file] != nil && audioRange($0) != nil
        }
        return linked + (project.cues ?? [])
    }

    private func audioCue(id: UUID) -> AudioCue? {
        editorAudioCues.first { $0.id == id }
    }

    private func isLinkedOriginalTrack(_ id: TrackKind) -> Bool {
        guard case .cue(let cueID) = id else { return false }
        return project.isLinkedOriginalAudio(cueID)
    }

    private var studioTracks: [StudioTrack] {
        var rows: [StudioTrack] = []
        for (index, layer) in (project.videoLayers ?? []).enumerated() {
            rows.append(StudioTrack(id: .pip(layer.id), title: "영상 \(index + 2)", icon: "rectangle.on.rectangle",
                                    color: AppTheme.video, start: layer.start, end: min(project.duration, layer.start + layer.clip.duration), editableEdges: true))
        }
        for item in project.canvasOverlays {
            let interval = item.interval(duration: project.duration)
            rows.append(StudioTrack(id: .overlay(item.id), title: item.label, icon: item.text == nil ? "star.fill" : "textformat",
                                    color: item.text == nil ? AppTheme.sticker : AppTheme.text,
                                    start: interval.lowerBound, end: interval.upperBound, editableEdges: true))
        }
        if let file = project.musicFile {
            let start = project.musicStart ?? 0
            rows.append(StudioTrack(id: .music, title: "배경 음악", icon: "music.note", color: AppTheme.audio,
                                    start: start, end: min(project.duration, start + (audioDurations[file] ?? 0)), editableEdges: false))
        }
        for cue in editorAudioCues {
            let range = audioRange(cue)
            let start = range?.start ?? min(project.duration, max(0, cue.start))
            rows.append(StudioTrack(id: .cue(cue.id), title: cue.label, icon: cue.kind == "original" ? "link" : cue.kind == "originalDetached" ? "link.badge.plus" : cue.kind == "music" ? "music.note" : "waveform", color: AppTheme.audio,
                                    start: start, end: range?.end ?? start,
                                    editableEdges: cue.kind != "original" && audioSourceEnds[cue.file] != nil && range != nil, laneID: .cue(cue.laneID)))
        }
        return rows
    }

    private var studioLanes: [StudioLane] {
        let tracks = studioTracks
        let groups = Dictionary(grouping: tracks, by: { $0.rowID })
        // 사용자 지정 순서가 없다면 원본 소리 행은 메인 영상 바로 아래에 둡니다.
        let originalKey = TrackKind.cue(project.id).storageID
        let stored = project.timelineTrackOrder ?? []
        let preferred = stored.contains(originalKey) ? stored : [originalKey] + stored
        let order = TimelineTrackOrder.resolved(stored: preferred, available: tracks.map { $0.rowID.storageID })
        let ids = Dictionary(tracks.map { ($0.rowID.storageID, $0.rowID) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { key in
            guard let id = ids[key], let clips = groups[id] else { return nil }
            return StudioLane(id: id, clips: clips.sorted { $0.start < $1.start })
        }
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("타임라인").font(.system(size: 12, weight: .bold))
                if let drag = trackDrag, drag.leading == nil,
                   let row = studioTracks.first(where: { $0.id == drag.id }) {
                    Text(String(format: "%.2f초", displayRange(row).lowerBound))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                        .accessibilityLabel("클립 시작 위치")
                } else {
                    Text("\(studioLanes.count + 1)개 트랙").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
                if studioLanes.count > 1 {
                    Image(systemName: "line.3.horizontal").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.secondaryText).accessibilityLabel("트랙 왼쪽 손잡이로 위아래 순서 이동")
                }
                Spacer(minLength: 0)
                Button { zoomTimeline(by: 1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 40, height: 44) }.accessibilityLabel("타임라인 축소")
                Button { zoomTimeline(by: 1.5) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 40, height: 44) }.accessibilityLabel("타임라인 확대")
                Button {
                    finishMotionEditor(save:true)
                    pausePlayback(); addingVideoLayer = false; showAddPicker = true
                } label: {
                    Label("영상·사진", systemImage: "plus").font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 10).frame(height: 32)
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                }.disabled(importing).accessibilityLabel("메인 영상 또는 사진 추가").accessibilityIdentifier("editor.addTrack")
            }.padding(.horizontal, 12).foregroundStyle(AppTheme.primaryText)
            GeometryReader { proxy in
                let labelWidth: CGFloat = 48
                let width = max(1, proxy.size.width - labelWidth)
                let pps = 60 * timelineZoom
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Image(systemName: "clock").font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).frame(width: labelWidth)
                        studioRuler(width: width, pps: pps)
                    }.frame(height: 26)
                    ZStack(alignment: .topLeading) {
                        AnyView(timelineLanes(width: width, labelWidth: labelWidth, pps: pps))
                        Rectangle().fill(AppTheme.accent).frame(width: 2)
                            .frame(maxHeight: .infinity).offset(x: labelWidth + width / 2 - 1 - CGFloat(timelineViewportOffset) * pps).allowsHitTesting(false)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(MagnificationGesture().onChanged { scale in
                    timelineZoom = min(6, max(0.1, lastScale * scale))
                }.onEnded { _ in lastScale = timelineZoom })
            }
            HStack {
                Text("\(playhead.timeLabel) / \(project.duration.timeLabel)").monospacedDigit()
                Spacer()
                Button { zoomTimeline(by: 1, fit: true) } label: { Label("전체 보기", systemImage: "arrow.left.and.right").frame(minHeight: 30) }
            }.font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
        }.padding(.top, 3).background(AppTheme.surface).accessibilityIdentifier("editor.timeline")
        .onChange(of: trackClipGestureActive) { _, active in
            guard !active else { return }
            DispatchQueue.main.async {
                if !trackClipGestureActive {
                    if pipTrimID != nil { clearTrimFrameSession() }
                    trackDrag = nil
                }
            }
        }
        .onChange(of: mainTrimGestureActive) { _, active in
            guard !active else { return }
            DispatchQueue.main.async {
                if !mainTrimGestureActive, trimDragClipID != nil { cancelMainTrim() }
            }
        }
        .onChange(of: timelineScrubActive) { _, active in
            guard !active else { return }
            DispatchQueue.main.async {
                // 시스템이 제스처를 취소해도 마지막 커서에 정확한 프레임을 준비합니다.
                if !timelineScrubActive, scrubStart != nil { finishTimelineScrub(at: playhead) }
            }
        }
        .onChange(of: trackRowGestureActive) { _, active in
            // 시스템이 드래그를 취소하면 저장된 순서는 그대로 두고 표시만 정리합니다.
            guard !active else { return }
            DispatchQueue.main.async {
                if !trackRowGestureActive { trackRowDrag = nil }
            }
        }
    }

    private func timelineLanes(width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.vertical) {
                VStack(spacing: trackLaneSpacing) {
                    VStack(spacing: 0) {
                        if project.clips.count > 1 && motionDraft == nil {
                            transitionTimelineStrip(width: width, labelWidth: labelWidth, pps: pps)
                        }
                        HStack(spacing: 0) {
                            laneLabel("V1", icon: "film.fill", color: AppTheme.video, width: labelWidth)
                            ZStack(alignment: .leading) {
                                AppTheme.elevated.opacity(0.6)
                                    .contentShape(Rectangle())
                                    .onTapGesture { clearTimelineSelection() }
                                HStack(spacing: 0) {
                                    ForEach(project.clips) { clip in
                                        let tileWidth = max(1, pps * clip.duration)
                                        clipTile(clip, timelineWidth: width, clipWidth: tileWidth)
                                            .frame(width: tileWidth)
                                            .zIndex((selectedClipID == clip.id && selectedTrack == nil) ? 3 : 0)
                                    }
                                }.fixedSize(horizontal: true, vertical: false)
                                    .offset(x: width / 2 - CGFloat(timelineCenterTime) * pps)
                            }.frame(width: width, height: 56, alignment: .leading).clipped()
                                .contentShape(Rectangle()).simultaneousGesture(scrubGesture(pps: pps))
                        }
                    }.id("motion-main-lane")
                    let rows = studioLanes
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        HStack(spacing: 0) {
                            trackOrderHandle(row, index: index, count: rows.count, width: labelWidth)
                                .allowsHitTesting(motionDraft == nil)
                            timelineRow(row, width: width, pps: pps)
                        }
                        .id(row.id)
                        .background(trackRowDrag?.id == row.id ? AppTheme.accent.opacity(0.12) : .clear)
                        .overlay {
                            if let drag = trackRowDrag, drag.targetIndex == index, drag.startIndex != index {
                                Rectangle().fill(AppTheme.accent).frame(height: 2)
                                    .frame(maxHeight: .infinity, alignment: index < drag.startIndex ? .top : .bottom)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }.padding(.bottom, 4)
            }.scrollIndicators(.visible)
            .scrollDisabled(trackRowDrag != nil)
            .task(id: motionDraft?.target) {
                guard let target = motionDraft?.target else { return }
                await Task.yield()
                guard !Task.isCancelled, motionDraft?.target == target else { return }
                switch target {
                case .main: scrollProxy.scrollTo("motion-main-lane", anchor: .top)
                case .overlay(let id): scrollProxy.scrollTo(TrackKind.overlay(id), anchor: .center)
                case .pip(let id): scrollProxy.scrollTo(TrackKind.pip(id), anchor: .center)
                }
            }
            .task(id: audioRevealTrackID) {
                guard let id = audioRevealTrackID else { return }
                await Task.yield()
                guard !Task.isCancelled, audioRevealTrackID == id, selectedTrack == .cue(id) else { return }
                if trackDrag == nil, let cue = audioCue(id: id) {
                    scrollProxy.scrollTo(TrackKind.cue(cue.laneID), anchor: .bottom)
                }
                audioRevealTrackID = nil
            }
        }
    }

    // 전환은 영상 경계 바로 위의 독립된 터치 영역에 표시합니다.
    // 축소하면 겹치는 버튼 대신 작은 경계 표시를 남겨 두고, 선택 클립 주변을 우선합니다.
    private func transitionTimelineStrip(width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> some View {
        let boundaries = TimelineTransitionBoundary.visible(in: project.clips, center: timelineCenterTime,
                                                          width: width, pixelsPerSecond: pps)
        let selected = selectedTrack == nil ? selectedClipID : nil
        let buttons = TimelineTransitionBoundary.buttonIDs(boundaries, selected: selected, width: width)
        return HStack(spacing: 0) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.secondaryText)
                .frame(width: labelWidth, height: 40)
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                Color.clear
                ForEach(boundaries) { boundary in
                    if buttons.contains(boundary.id) {
                        Button {
                            beginTransitionEditor(leftID: boundary.id, rightID: boundary.rightID)
                        } label: {
                            Image(systemName: TransitionCatalog.byID[boundary.kind ?? ""]?.icon ?? "arrow.left.arrow.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(boundary.kind == nil ? AppTheme.primaryText : AppTheme.accentForeground)
                                .frame(width: 22, height: 22)
                                .background(boundary.kind == nil ? AppTheme.elevated : AppTheme.accent,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("클립 사이 화면 전환")
                        .position(x: boundary.x, y: 20)
                    } else {
                        Capsule()
                            .fill(boundary.kind == nil ? AppTheme.secondaryText : AppTheme.accent)
                            .frame(width: 2, height: 7)
                            .position(x: boundary.x, y: 36)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(width: width, height: 40).clipped()
            .contentShape(Rectangle()).simultaneousGesture(scrubGesture(pps: pps))
        }
    }

    private func selectLane(_ lane: StudioLane) {
        if let clip = lane.clips.first(where: { $0.id == selectedTrack }) ??
                      lane.clips.first(where: { playhead >= $0.start && playhead < $0.end }) ?? lane.clips.first {
            selectTrack(clip)
        }
    }

    private func trackOrderHandle(_ row: StudioLane, index: Int, count: Int, width: CGFloat) -> some View {
        let height = laneHeight(row)
        return VStack(spacing: 0) {
            trackOrderButton(row, index: index, count: count, width: width,
                             height: isAudioLane(row.id) ? height - 25 : height)
            if isAudioLane(row.id) {
                let value = audioLaneHeights[row.id] ?? .standard
                Button {
                    setAudioLaneHeight(value.next, lane: row)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.and.down").font(.system(size: 10, weight: .semibold))
                        Text(value.title).font(.system(size: 9, weight: .medium))
                    }.foregroundStyle(AppTheme.accent)
                        .frame(width: width, height: 25).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .disabled(trackRowDrag != nil || trackDrag != nil || scrubStart != nil)
                    .accessibilityLabel("오디오 트랙 높이: \(value.title)")
                    .accessibilityHint("탭할 때마다 작게, 기본, 크게 순환")
                    .contextMenu {
                        ForEach(TimelineAudioLaneHeight.allCases, id: \.self) { option in
                            Button {
                                setAudioLaneHeight(option, lane: row)
                            } label: {
                                Label(option.title, systemImage: option == value ? "checkmark" : "arrow.up.and.down")
                            }
                        }
                    }
            }
        }.frame(width: width, height: height)
            .background(AppTheme.background.opacity(0.55))
    }

    private func trackOrderButton(_ row: StudioLane, index: Int, count: Int, width: CGFloat, height: CGFloat) -> some View {
        Button { selectLane(row) } label: {
            HStack(spacing: 5) {
                if row.id == .cue(project.id) {
                    Text("A1").font(.system(size: 11, weight: .bold)).foregroundStyle(row.color)
                } else {
                    Image(systemName: row.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(row.color)
                }
                if count > 1 {
                    Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(trackRowDrag?.id == row.id ? AppTheme.accent : AppTheme.secondaryText)
                }
            }.frame(width: width, height: height)
                .background(AppTheme.background.opacity(0.55)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("트랙 선택 및 순서 이동: \(row.title)")
        .accessibilityHint("손잡이를 위아래로 드래그하세요. 영상 합성 순서나 재생 시간은 변경하지 않습니다.")
        .highPriorityGesture(trackRowOrderGesture(row))
        .contextMenu {
            Button { moveTrackRow(row.id, to: index - 1) } label: { Label("위로 이동", systemImage: "arrow.up") }.disabled(index == 0)
            Button { moveTrackRow(row.id, to: index + 1) } label: { Label("아래로 이동", systemImage: "arrow.down") }.disabled(index == count - 1)
            Button { moveTrackRow(row.id, to: 0) } label: { Label("첫 번째로 이동", systemImage: "arrow.up.to.line") }.disabled(index == 0)
            Button { moveTrackRow(row.id, to: count - 1) } label: { Label("마지막으로 이동", systemImage: "arrow.down.to.line") }.disabled(index == count - 1)
        }
        .accessibilityAction(named: Text("위로 이동")) { moveTrackRow(row.id, to: index - 1) }
        .accessibilityAction(named: Text("아래로 이동")) { moveTrackRow(row.id, to: index + 1) }
    }

    private func trackRowOrderGesture(_ row: StudioLane) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($trackRowGestureActive) { _, state, transaction in
                state = true; transaction.disablesAnimations = true
            }
            .onChanged { event in
                guard trackDrag == nil, trimDragClipID == nil, clipDragID == nil, scrubStart == nil else { return }
                if trackRowDrag == nil {
                    guard abs(event.translation.height) > abs(event.translation.width) else { return }
                    let lanes = studioLanes
                    let order = lanes.map { $0.id.storageID }
                    guard order.count > 1, let index = order.firstIndex(of: row.id.storageID) else { return }
                    let rowPitches = lanes.map { laneHeight($0) + trackLaneSpacing }
                    pausePlayback(); selectLane(row)
                    trackRowDrag = TrackRowDrag(id: row.id, order: order, rowPitches: rowPitches, startIndex: index, targetIndex: index)
                }
                guard let drag = trackRowDrag, drag.id == row.id else { return }
                let target = TimelineTrackOrder.targetIndex(start: drag.startIndex, translation: event.translation.height,
                                                            rowPitches: drag.rowPitches)
                if target != drag.targetIndex {
                    trackRowDrag?.targetIndex = target
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .onEnded { event in
                guard let drag = trackRowDrag, drag.id == row.id else { return }
                trackRowDrag = nil
                guard studioLanes.map({ $0.id.storageID }) == drag.order else { return }
                let target = TimelineTrackOrder.targetIndex(start: drag.startIndex, translation: event.translation.height,
                                                            rowPitches: drag.rowPitches)
                moveTrackRow(row.id, to: target)
            }
    }

    private func moveTrackRow(_ id: TrackKind, to index: Int) {
        let order = studioLanes.map { $0.id.storageID }
        let changed = TimelineTrackOrder.moving(id.storageID, to: index, in: order)
        guard changed != order else { return }
        pausePlayback()
        pushUndo()
        withAnimation(.easeInOut(duration: 0.18)) {
            project.timelineTrackOrder = changed
        }
        persist()
    }

    private var layerManagementMenu: some View {
        Menu("레이어 관리") {
            ForEach(Array((project.videoLayers ?? []).enumerated()), id: \.element.id) { index, layer in
                Section("PIP \(index + 1) · \(layer.start.timeLabel)") {
                    Button("크로마키 편집") { beginAdvancedVisual(.chroma,layer:layer) }
                    Button("마스크 편집") { beginAdvancedVisual(.mask,layer:layer) }
                    Button("합성 편집") { beginAdvancedVisual(.blend,layer:layer) }
                    Button("레이어 시작으로 이동") { seek(to: layer.start) }
                    Button("재생 헤드로 시작점 이동") {
                        guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }) else { return }
                        pushUndo()
                        project.videoLayers?[index].start = playhead
                        persist()
                        refreshPreview()
                    }.disabled(playhead >= project.duration)
                Button("PIP \(index + 1) 삭제", role: .destructive) {
                    pushUndo()
                    project.videoLayers?.removeAll { $0.id == layer.id }
                    persist()
                    refreshPreview()
                }
                }.disabled(layer.locked == true)
            }
        }.disabled(project.videoLayers?.isEmpty != false)
    }

    private func zoomTimeline(by factor: CGFloat, fit: Bool = false) {
        timelineZoom = fit ? max(0.1, min(6, 2.2 / max(0.1, project.duration))) : max(0.1, min(6, timelineZoom * factor))
        lastScale = timelineZoom
    }

    private func laneLabel(_ title: String, icon: String, color: Color, width: CGFloat) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
            if !title.isEmpty { Text(title).font(.system(size: 8, weight: .bold, design: .monospaced)) }
        }.foregroundStyle(color).frame(width: width).frame(maxHeight: .infinity)
            .background(AppTheme.background.opacity(0.55))
    }

    private func studioRuler(width: CGFloat, pps: CGFloat) -> some View {
        ZStack {
            Canvas { context, size in
                let interval: Double = pps >= 120 ? 0.5 : pps >= 60 ? 1 : pps >= 30 ? 2 : pps >= 12 ? 5 : 10
                let low = max(0, timelineCenterTime - Double(width / 2 / pps))
                let high = min(project.duration, timelineCenterTime + Double(width / 2 / pps))
                let first = Int(ceil(low / interval)), last = Int(floor(high / interval))
                guard first <= last else { return }
                for tick in first...last {
                    let time = Double(tick) * interval
                    let x = width / 2 + CGFloat(time - timelineCenterTime) * pps
                    context.fill(Path(CGRect(x: x, y: 16, width: 1, height: 8)), with: .color(AppTheme.secondaryText))
                    context.draw(Text(interval < 1 ? String(format: "%.1fs", time) : time.timeLabel)
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(AppTheme.secondaryText),
                        at: CGPoint(x: x, y: 8))
                }
            }.allowsHitTesting(false)
            Image(systemName: "triangle.fill").rotationEffect(.degrees(180)).font(.system(size: 10))
                .foregroundStyle(AppTheme.accent).offset(x: -CGFloat(timelineViewportOffset) * pps, y: 8).allowsHitTesting(false)
        }.frame(width: width).contentShape(Rectangle())
            .gesture(scrubGesture(pps: pps))
            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                seek(to: timelineCenterTime + Double((event.location.x - width / 2) / pps))
            })
    }

    private func scrubGesture(pps: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($timelineScrubActive) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }.onChanged { value in
            guard pps.isFinite, pps > 0, trimDragClipID == nil, clipDragID == nil,
                  trackDrag == nil, trackRowDrag == nil else { return }
            guard scrubStart != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
            if scrubStart == nil { beginTimelineScrub() }
            guard let start = scrubStart else { return }
            updateSeekPosition(start - Double(value.translation.width / pps))
            requestScrubPreview()
        }.onEnded { value in
            guard let start = scrubStart else { return }
            let target = pps.isFinite && pps > 0 ? start - Double(value.translation.width / pps) : playhead
            finishTimelineScrub(at: target)
        }
    }

    private func clearTimelineSelection() {
        guard canSelectTimelineClipByTap, !audioBusy else { return }
        discardMainClipRotationDraft()
        finishMotionEditor(save:true)
        selectedClipID = nil; selectedTrack = nil
        overlaySelection = nil; pipSelection = nil
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
        audioFadeDraft = nil; audioRevealTrackID = nil
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        activeTool = "자르기"; inspectorOpen = false
    }

    private func selectMainTimelineClip(_ clip: EditClip) {
        if motionDraft?.target == .main(clip.id) { return }
        finishMotionEditor(save:true)
        if selectedClipID != clip.id || selectedTrack != nil || activeTool != "자르기" || mainClipTool == nil {
            discardMainClipRotationDraft()
            mainClipTool = .actions; mainClipSpeedDraft = nil
        }
        selectedClipID = clip.id; selectedTrack = nil
        pipSelection = nil; overlaySelection = nil
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
        audioFadeDraft = nil; audioRevealTrackID = nil
        activeTool = "자르기"; inspectorOpen = true
    }

    private func selectTrack(_ row: StudioTrack) {
        if motionDraft != nil && selectedTrack == row.id { return }
        discardMainClipRotationDraft()
        finishMotionEditor(save:true)
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        if selectedTrack != row.id {
            audioTimelineTool = nil
            audioSpeedDraft = nil
            audioOpenedFromMore = false
            audioFadeDraft = nil
        }
        selectedTrack = row.id
        overlaySelection = nil; pipSelection = nil
        switch row.id {
        case .overlay(let id):
            overlaySelection = id
            activeTool = project.canvasOverlays.first(where: { $0.id == id })?.text == nil ? "스티커" : "텍스트"
        case .pip(let id): pipSelection = id; activeTool = "영상 레이어"
        case .cue, .music: activeTool = "오디오"
        }
        inspectorOpen = true
    }

    private func displayRange(_ row: StudioTrack) -> ClosedRange<Double> {
        let start = min(project.duration, max(0, row.start)), end = max(start, min(project.duration, row.end))
        guard let drag = trackDrag, drag.id == row.id else { return start...end }
        if case .cue(let id) = row.id, let cue = audioCue(id: id) {
            guard let actual = audioRange(cue), let gap = audioLaneBounds(cue, range: actual) else { return start...end }
            let length = actual.duration
            if let leading = drag.leading {
                guard let sourceEnd = audioSourceEnds[cue.file] else { return start...end }
                let rate = max(0.25, cue.speed)
                let minimum = min(0.05, length)
                if leading {
                    let earliest = max(gap.lowerBound, actual.start - (actual.sourceStart - (audioSourceStarts[cue.file] ?? 0)) / rate)
                    let next = min(end - minimum, max(earliest, drag.start + drag.delta))
                    return min(end, next)...end
                } else {
                    let latest = min(gap.upperBound, actual.start + max(0, sourceEnd - actual.sourceStart) / rate)
                    return start...max(start, min(latest, max(start + minimum, drag.end + drag.delta)))
                }
            }
            return TimelineMath.movedRange(start: drag.start, end: drag.end, delta: drag.delta, within: gap)
        }
        if case .pip(let id) = row.id, let layer = project.videoLayers?.first(where: { $0.id == id }), let leading = drag.leading {
            let rate = max(0.25, layer.clip.speed)
            let minimum = min(0.05, max(0, end - start))
            if leading {
                let earliest = max(0, start - (layer.clip.start - (layer.clip.sourceStart ?? 0)) / rate)
                return min(end - minimum, max(earliest, drag.start + drag.delta))...end
            }
            let latest = min(project.duration, start + (layer.clip.sourceDuration - layer.clip.start) / rate)
            return start...max(start, min(latest, max(start + minimum, drag.end + drag.delta)))
        }
        return drag.displayRange(duration: project.duration)
    }

    private func timelineRow(_ lane: StudioLane, width: CGFloat, pps: CGFloat) -> some View {
        let height = laneHeight(lane)
        return ZStack(alignment: .leading) {
            AppTheme.elevated.opacity(0.48)
                .contentShape(Rectangle()).gesture(scrubGesture(pps: pps))
                .simultaneousGesture(TapGesture().onEnded { _ in clearTimelineSelection() })
            ForEach(lane.clips) { clip in
                timelineClip(clip, width: width, pps: pps, laneHeight: height)
                    .zIndex(trackDrag?.id == clip.id ? 2 : selectedTrack == clip.id ? 1 : 0)
            }
        }.frame(width: width, height: height, alignment: .leading).clipped()
    }

    // 트림 드래그 중에도 표시된 구간과 원본 시간의 대응 관계를 유지합니다.
    private func timelineAudioMedia(_ row: StudioTrack, display: ClosedRange<Double>) -> TimelineAudioMedia? {
        let duration = display.upperBound - display.lowerBound
        guard duration.isFinite, duration > 0 else { return nil }
        switch row.id {
        case .cue(let id):
            guard let cue = audioCue(id: id), let original = audioRange(cue) else { return nil }
            let speed = max(0.25, cue.speed)
            let shift = trackDrag?.id == row.id && trackDrag?.leading == true ? (display.lowerBound - original.start) * speed : 0
            let sourceStart = max(audioSourceStarts[cue.file] ?? 0, original.sourceStart + shift)
            let range = AudioEditorRange(start: display.lowerBound, duration: duration,
                                         sourceStart: sourceStart, sourceLength: duration * speed)
            return TimelineAudioMedia(file: cue.file, range: range, cue: cue)
        case .music:
            guard let file = project.musicFile else { return nil }
            let range = AudioEditorRange(start: display.lowerBound, duration: duration,
                                         sourceStart: audioSourceStarts[file] ?? 0, sourceLength: duration)
            return TimelineAudioMedia(file: file, range: range, cue: nil)
        default:
            return nil
        }
    }

    private func timelineAudioSlice(_ row: StudioTrack, range: ClosedRange<Double>, width: CGFloat, pps: CGFloat) -> TimelineAudioSlice? {
        if let visible = TimelineAudioSlice.make(start: range.lowerBound, end: range.upperBound,
                                                  center: timelineCenterTime, pixelsPerSecond: pps, viewportWidth: width) {
            return visible
        }
        // 활성 드래그 도중 클립이 화면 밖으로 나가도 같은 View/제스처를 유지합니다.
        guard trackDrag?.id == row.id else { return nil }
        let right = range.lowerBound >= timelineCenterTime
        return TimelineAudioSlice(x: right ? max(0, width - 1) : 0, width: 1,
                                  startFraction: right ? 0 : 0.999, endFraction: right ? 0.001 : 1,
                                  showsStart: false, showsEnd: false)
    }

    @ViewBuilder
    private func timelineClip(_ row: StudioTrack, width: CGFloat, pps: CGFloat, laneHeight: CGFloat) -> some View {
        let display = displayRange(row)
        if let media = timelineAudioMedia(row, display: display) {
            if let slice = timelineAudioSlice(row, range: display, width: width, pps: pps) {
                audioTimelineClip(row, media: media, slice: slice, pps: pps, laneHeight: laneHeight)
            }
        } else {
            standardTimelineClip(row, width: width, pps: pps)
        }
    }

    private func audioTimelineClip(_ row: StudioTrack, media: TimelineAudioMedia, slice: TimelineAudioSlice,
                                   pps: CGFloat, laneHeight: CGFloat) -> some View {
        let moving = trackDrag?.id == row.id && trackDrag?.leading == nil
        let selected = selectedTrack == row.id || moving
        let locked = isTrackLocked(row.id)
        let muted = isTrackHidden(row.id) || media.cue?.volume == 0
        let linked = isLinkedOriginalTrack(row.id)
        let paired = linked && selectedTrack == nil && selectedClipID.map { row.id == .cue($0) } == true
        let canAdjust = !linked && !locked && !(audioTimelineTool == .speed && selected)
        let height = laneHeight - 4
        let headerHeight = min(23, max(18, height * 0.4))
        var displayCue = media.cue
        if activeTool == "오디오", audioTimelineTool == .fade, selected,
           let draft = audioFadeDraft, displayCue?.id == draft.id {
            displayCue?.fadeInDuration = draft.incoming
            displayCue?.fadeOutDuration = draft.outgoing
        }
        let annotations = TimelineAudioAnnotations(cue: displayCue, range: media.range)
        let draggingEdge = trackDrag?.id == row.id ? trackDrag?.leading : nil
        let leadingHandle = !moving && selected && canAdjust && row.editableEdges &&
            ((slice.showsStart && slice.width >= 48) || draggingEdge == true)
        let trailingHandle = !moving && selected && canAdjust && row.editableEdges &&
            ((slice.showsEnd && slice.width >= 48) || draggingEdge == false)
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: moving ? "arrow.left.and.right" : locked ? "lock.fill" : muted ? "speaker.slash.fill" : row.icon)
                    .font(.system(size: 10, weight: .medium))
                Text(row.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if slice.width > 95 {
                    Text(String(format: "%.2f초", media.range.duration)).font(.system(size: 9, design: .monospaced))
                        .lineLimit(1)
                }
            }
            .padding(.leading, leadingHandle ? 19 : 5)
            .padding(.trailing, trailingHandle ? 19 : 5)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: headerHeight)
            .foregroundStyle(row.color)
            .background(row.color.opacity(0.16))
            .contentShape(Rectangle())
            .gesture(clipMoveOrScrubGesture(row, pps: pps))
            .simultaneousGesture(TapGesture().onEnded { _ in
                guard canSelectTimelineClipByTap else { return }
                selectTrack(row)
            })
            .accessibilityLabel(linked ? row.title : "\(row.title), 클립 이동")
            .accessibilityHint(linked ? "탭하여 선택. 연결 해제 후 따로 이동할 수 있습니다" : "탭하여 선택, 길게 누른 후 좌우로 드래그하여 이동")
            audioTimelineWaveform(row, media: media, slice: slice, annotations: annotations,
                                  pps: pps, height: height - headerHeight)
                .opacity(muted ? 0.48 : 1)
        }
        .frame(width: max(1, slice.width), height: height)
        .background(row.color.opacity(moving ? 0.32 : selected ? 0.20 : 0.12))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .leading) {
            if leadingHandle {
                laneHandle(row, leading: true, pps: pps, height: height)
            }
        }
        .overlay(alignment: .trailing) {
            if trailingHandle {
                laneHandle(row, leading: false, pps: pps, height: height)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? AppTheme.accent : paired ? AppTheme.accent.opacity(0.75) : row.color.opacity(0.5), lineWidth: moving ? 2.5 : (selected || paired) ? 2 : 1)
                .allowsHitTesting(false)
        }
        .offset(x: slice.x)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(linked ? "영상과 함께 이동합니다. 파형 탭으로 선택" : "길게 누르고 좌우로 드래그하여 클립 이동, 파형 탭으로 선택")
    }

    private func audioTimelineWaveform(_ row: StudioTrack, media: TimelineAudioMedia, slice: TimelineAudioSlice,
                                       annotations: TimelineAudioAnnotations, pps: CGFloat, height: CGFloat) -> some View {
        let range = media.range
        let fractionSpan = slice.endFraction - slice.startFraction
        return ZStack {
            AudioWaveformView(url: library.projectFile(media.file, projectID: project.id),
                              sourceStart: range.sourceStart + range.sourceLength * slice.startFraction,
                              sourceLength: range.sourceLength * fractionSpan,
                              showsStatus: slice.width >= 110, tint: row.color.opacity(0.90), barSpacing: 2)
            TimelineAudioAnnotationsView(annotations: annotations, slice: slice,
                                         activeFraction: audioTimelineTool == .keyframe && selectedTrack == row.id &&
                                            playhead >= range.start && playhead <= range.end ? range.fraction(at: playhead) : nil)
        }.frame(maxWidth: .infinity).frame(height: max(1, height))
            .contentShape(Rectangle())
            .gesture(clipMoveOrScrubGesture(row, pps: pps))
            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                guard canSelectTimelineClipByTap else { return }
                // 이미 선택한 클립의 키프레임 표식만 탐색 예외로 처리합니다.
                if activeTool == "오디오", audioTimelineTool == .keyframe, selectedTrack == row.id,
                   let marker = annotations.keyframe(at: event.location, in: slice,
                                                    size: CGSize(width: max(1, slice.width), height: max(1, height))) {
                    seek(to: range.time(at: marker.fraction))
                } else {
                    selectTrack(row)
                }
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(row.title) 파형, \(range.start.timeLabel)부터 \(range.end.timeLabel)까지")
            .accessibilityHint(isLinkedOriginalTrack(row.id) ? "탭하여 선택, 가로 드래그로 탐색. 연결 해제 후 독립 이동 가능" : "탭하여 선택, 가로 드래그로 탐색, 길게 누른 후 좌우로 이동")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                selectTrack(row)
            }
    }

    private func standardTimelineClip(_ row: StudioTrack, width: CGFloat, pps: CGFloat) -> some View {
        let range = displayRange(row)
        let moving = trackDrag?.id == row.id && trackDrag?.leading == nil
        let selected = selectedTrack == row.id || moving
        let locked = isTrackLocked(row.id)
        let canAdjust = motionDraft == nil && !locked && !(audioTimelineTool == .speed && selectedTrack == row.id)
        let hidden = isTrackHidden(row.id)
        let actualWidth = CGFloat(range.upperBound - range.lowerBound) * pps
        let tileWidth = row.laneID != nil && actualWidth > 0 ? max(1, actualWidth - 1) : max(12, actualWidth)
        return HStack(spacing: 0) {
                if !moving && selected && canAdjust && row.editableEdges && tileWidth >= 48 { laneHandle(row, leading: true, pps: pps) }
                HStack(spacing: 4) {
                    Image(systemName: moving ? "arrow.left.and.right" : locked ? "lock.fill" : hidden ? "eye.slash.fill" : row.icon).font(.system(size: 10, weight: .medium))
                    Text(row.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                }.padding(.horizontal, 5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(clipMoveOrScrubGesture(row, pps: pps))
                .simultaneousGesture(TapGesture().onEnded { _ in
                    guard canSelectTimelineClipByTap else { return }
                    selectTrack(row)
                })
                if !moving && selected && canAdjust && row.editableEdges && tileWidth >= 48 { laneHandle(row, leading: false, pps: pps) }
            }
            .frame(width: tileWidth, height: 34)
            .foregroundStyle(row.color)
            .background(row.color.opacity(selected ? 0.33 : 0.19), in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? AppTheme.accent : row.color.opacity(0.4), lineWidth: moving ? 2.5 : selected ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                let draft = activeMotionDraft(for: row)
                if let draft {
                    motionTimelineMarkers(times: draft.times.map { draft.globalTime($0) },
                        range: range, active: true, markerY: 7)
                } else {
                    let interactive = motionDraft == nil && motionTarget(for:row.id) == selectedMotionTarget && selectedMotionTarget != nil
                    motionTimelineMarkers(times: visualTrackKeyTimes(row), range: range, active: interactive, markerY: 5)
                }
            }
            .offset(x: width / 2 + CGFloat(range.lowerBound - timelineCenterTime) * pps)
            .accessibilityLabel("\(row.title), \(range.lowerBound.timeLabel)부터 \(range.upperBound.timeLabel)까지\(locked ? ", 잠김" : "")\(hidden ? ", 숨김 또는 음소거" : "")")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint("탭하여 선택, 길게 누른 후 좌우로 드래그하여 이동")
    }

    private func activeMotionDraft(for row: StudioTrack) -> VisualMotionDraft? {
        guard let draft = motionDraft else { return nil }
        switch row.id {
        case .overlay(let id): return draft.target == .overlay(id) ? draft : nil
        case .pip(let id): return draft.target == .pip(id) ? draft : nil
        default: return nil
        }
    }

    // 선택한 클립의 마름모를 눌러 이동할 수 있습니다. 자동 키 모드 밖에서는 추가하지 않습니다.
    private func motionTimelineMarkers(times: [Double], range: ClosedRange<Double>,
                                       active: Bool, markerY: CGFloat) -> some View {
        GeometryReader { geo in
            let duration = max(0.001,range.upperBound-range.lowerBound)
            let inset = min(geo.size.width/2, active ? 9 : 4)
            let visible = times.filter { $0 >= range.lowerBound-0.000001 && $0 <= range.upperBound+0.000001 }
            if active, let first = visible.first, let last = visible.last, last > first {
                Path { path in
                    let left = min(geo.size.width-inset,max(inset,geo.size.width*(first-range.lowerBound)/duration))
                    let right = min(geo.size.width-inset,max(inset,geo.size.width*(last-range.lowerBound)/duration))
                    path.move(to:CGPoint(x:left,y:markerY+5))
                    path.addLine(to:CGPoint(x:right,y:markerY+5))
                }.stroke(AppTheme.accent.opacity(0.85),style:StrokeStyle(lineWidth:1.5,dash:[3,2]))
                    .allowsHitTesting(false)
            }
            ForEach(visible,id: \.self) { time in
                let x = min(geo.size.width-inset,max(inset,geo.size.width*(time-range.lowerBound)/duration))
                if active {
                    let selected = abs(playhead-time)<0.5/30
                    Button {
                        if let draft = motionDraft { motionSelectKey(draft.storageTime(time)) }
                        else { seek(to:time) }
                    } label: {
                        Image(systemName:"diamond.fill")
                            .font(.system(size:11,weight:.bold))
                            .foregroundStyle(selected ? AppTheme.accent : .white)
                            .shadow(color:.black.opacity(0.8),radius:1)
                            .frame(width: min(28,geo.size.width),height:26)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .position(x:x,y:markerY+5)
                        .accessibilityLabel(String(format:"%.2f초 키프레임",time))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                } else {
                    Image(systemName:"diamond.fill").font(.system(size:7,weight:.bold))
                        .foregroundStyle(.white).shadow(radius:1)
                        .position(x:x,y:markerY).allowsHitTesting(false)
                }
            }
        }.allowsHitTesting(active)
    }

    private func visualTrackKeyTimes(_ row: StudioTrack) -> [Double] {
        switch row.id {
        case .overlay(let id):
            guard let item = project.canvasOverlays.first(where:{$0.id == id}) else { return [] }
            let preview = overlayForTimelinePreview(item)
            return preview.visualTracks.times(in: preview.interval(duration: project.duration))
        case .pip(let id):
            guard let layer = project.videoLayers?.first(where:{$0.id == id}) else { return [] }
            return layer.visualTracks.times(in:0...max(0,layer.clip.duration)).map { $0+layer.start }
        default: return []
        }
    }

    private func laneHandle(_ row: StudioTrack, leading: Bool, pps: CGFloat, height: CGFloat = 34) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(trackDrag?.id == row.id && trackDrag?.leading == leading ? Color.red : AppTheme.accent).frame(width: 4, height: max(22, height - 12))
            .frame(width: 18, height: height).contentShape(Rectangle())
            .highPriorityGesture(trackGesture(row, leading: leading, pps: pps))
            .accessibilityLabel(leading ? "시작점 조절" : "종료점 조절")
    }

    // 탭은 이동/탐색의 배타적 제스처와 독립적으로 인식합니다.
    // 이미 드래그가 진행 중이면 탭 선택으로 편집 패널을 변경하지 않습니다.
    private var canSelectTimelineClipByTap: Bool {
        trackDrag == nil && !trackClipGestureActive &&
        scrubStart == nil && !timelineScrubActive &&
        trackRowDrag == nil && trimDragClipID == nil && clipDragID == nil
    }

    // 먼저 0.35초 동안 누르면 클립 전체 이동, 먼저 움직이면 기존 재생 위치 탐색으로 구분합니다.
    private func clipMoveOrScrubGesture(_ row: StudioTrack, pps: CGFloat) -> some Gesture {
        clipMoveGesture(row, pps: pps).exclusively(before: scrubGesture(pps: pps))
    }

    private func canMoveTrackClip(_ row: StudioTrack) -> Bool {
        guard motionDraft == nil, !isLinkedOriginalTrack(row.id), !isTrackLocked(row.id), !audioBusy,
              row.start.isFinite, row.end.isFinite, row.end > row.start,
              !(audioTimelineTool == .speed && selectedTrack == row.id) else { return false }
        if case .cue(let id) = row.id {
            guard let cue = audioCue(id: id), let range = audioRange(cue),
                  let gap = audioLaneBounds(cue, range: range) else { return false }
            return gap.upperBound - gap.lowerBound > range.duration + 0.000001
        }
        return row.end - row.start < project.duration - 0.000001
    }

    private func clipMoveGesture(_ row: StudioTrack, pps: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($trackClipGestureActive) { value, active, transaction in
                if case .second(true, _) = value {
                    active = true
                    transaction.disablesAnimations = true
                }
            }
            .onChanged { value in
                guard case .second(true, let event) = value,
                      pps.isFinite, pps > 0, trackRowDrag == nil, scrubStart == nil,
                      clipDragID == nil, trimDragClipID == nil else { return }
                if trackDrag == nil {
                    guard canMoveTrackClip(row) else { return }
                    // 선택 패널은 이동 중 변경하지 않아 타임라인의 크기와 제스처가 유지됩니다.
                    pausePlayback()
                    trackDrag = TrackDrag(id: row.id, start: row.start, end: row.end, leading: nil)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                guard trackDrag?.id == row.id, trackDrag?.leading == nil else { return }
                trackDrag?.delta = Double((event?.translation.width ?? 0) / pps)
            }
            .onEnded { value in
                guard let drag = trackDrag, drag.id == row.id, drag.leading == nil else { return }
                guard case .second(true, let event?) = value, pps.isFinite, pps > 0,
                      canMoveTrackClip(row) else { trackDrag = nil; return }
                // 클립이 이동 중 외부 작업으로 바뀌었으면 저장하지 않습니다.
                guard let current = studioTracks.first(where: { $0.id == row.id }),
                      abs(current.start - drag.start) < 0.000001, abs(current.end - drag.end) < 0.000001 else {
                    trackDrag = nil
                    return
                }
                trackDrag?.delta = Double(event.translation.width / pps)
                let range = displayRange(current)
                trackDrag = nil
                selectTrack(current)
                guard abs(range.lowerBound - drag.start) > 0.001 else { return }
                applyTrackRange(current, range: range, edge: nil)
            }
    }

    private func trackGesture(_ row: StudioTrack, leading: Bool?, pps: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($trackClipGestureActive) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }.onChanged { event in
            guard motionDraft == nil, trimDragClipID == nil, !isLinkedOriginalTrack(row.id), !isTrackLocked(row.id), trackRowDrag == nil,
                  !(audioTimelineTool == .speed && selectedTrack == row.id) else { return }
            if trackDrag == nil {
                guard abs(event.translation.width) > abs(event.translation.height) else { return }
                pausePlayback(); selectTrack(row)
                trackDrag = TrackDrag(id: row.id, start: min(project.duration, max(0, row.start)), end: min(project.duration, max(row.start, row.end)), leading: leading)
            }
            guard trackDrag?.id == row.id, trackDrag?.leading == leading else { return }
            trackDrag?.delta = Double(event.translation.width / pps)
            if case .pip(let id) = row.id, let leading {
                requestPIPTrimFrame(id: id, row: row, leading: leading)
            }
        }.onEnded { event in
            guard trackDrag?.id == row.id, trackDrag?.leading == leading else { return }
            trackDrag?.delta = Double(event.translation.width / pps)
            let range = displayRange(row)
            let edge = trackDrag?.leading
            trackDrag = nil
            if pipTrimID != nil { clearTrimFrameSession(keepImage: true) }
            guard abs(range.lowerBound - row.start) > 0.001 || abs(range.upperBound - row.end) > 0.001 else { return }
            applyTrackRange(row, range: range, edge: edge)
        }
    }

    private func requestPIPTrimFrame(id: UUID, row: StudioTrack, leading: Bool) {
        if pipTrimID != id {
            clearTrimFrameSession()
            pipTrimID = id; trimPausedBoundary = nil
            trimPreviewImage = previewStillImage
            cancelPreviewStill(clear: false)
            seekGeneration = UUID()
            pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false
            player.currentItem?.cancelPendingSeeks()
        }
        let range = displayRange(row)
        let target = leading ? range.lowerBound : max(range.lowerBound, range.upperBound - 1.0 / 30.0)
        trimPreviewRequestedTime = target
        guard trimPreviewTask == nil else { return }
        trimPreviewTask = Task { @MainActor in
            var last: Double?
            while !Task.isCancelled, pipTrimID == id {
                if let time = trimPreviewRequestedTime, time != last {
                    last = time
                    do {
                        let generator: AVAssetImageGenerator
                        if time >= row.start, time < row.end, let item = player.currentItem, !previewLoading {
                            generator = AVAssetImageGenerator(asset: item.asset)
                            generator.videoComposition = item.videoComposition
                        } else {
                            // 기존 합성 범위 밖으로 늘릴 때만 임시 합성을 준비합니다. 동시 작업은 하나로 제한합니다.
                            var draft = project
                            guard let index = draft.videoLayers?.firstIndex(where: { $0.id == id }), var layer = draft.videoLayers?[index] else { return }
                            if leading {
                                let delta = time - layer.start
                                layer.clip.start = max(layer.clip.sourceStart ?? 0, layer.clip.start + delta * layer.clip.speed)
                                layer.start = time
                            } else {
                                layer.clip.end = min(layer.clip.sourceDuration, max(layer.clip.start + 0.05, layer.clip.start + (time + 1.0 / 30.0 - layer.start) * layer.clip.speed))
                            }
                            draft.videoLayers?[index] = layer
                            let result = try await CompositionBuilder.make(project: draft, library: library, quality: .p720, forceCustomVideoComposition: true)
                            generator = AVAssetImageGenerator(asset: result.composition)
                            generator.videoComposition = result.videoComposition
                        }
                        guard !Task.isCancelled, pipTrimID == id else { return }
                        generator.maximumSize = CGSize(width: 640, height: 640)
                        generator.requestedTimeToleranceBefore = .zero
                        generator.requestedTimeToleranceAfter = .zero
                        trimCompositionGenerator = generator
                        let (frame, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
                        guard !Task.isCancelled, pipTrimID == id else { return }
                        trimPreviewImage = UIImage(cgImage: frame); trimOverlayTime = time
                    } catch { /* 정상 프레임을 유지하고 최종 확정 시 정밀 합성합니다. */ }
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    private func isTrackHidden(_ track: TrackKind) -> Bool {
        switch track {
        case .overlay(let id): return project.canvasOverlays.first(where: { $0.id == id })?.hidden == true
        case .pip(let id): return project.videoLayers?.first(where: { $0.id == id })?.hidden == true
        case .cue(let id): return audioCue(id: id)?.muted == true
        case .music: return false
        }
    }

    private func isTrackLocked(_ track: TrackKind) -> Bool {
        switch track {
        case .overlay(let id): return project.canvasOverlays.first(where: { $0.id == id })?.locked == true
        case .pip(let id): return project.videoLayers?.first(where: { $0.id == id })?.locked == true
        case .cue(let id): return audioCue(id: id)?.locked == true
        case .music: return false
        }
    }

    private func applyTrackRange(_ row: StudioTrack, range: ClosedRange<Double>, edge: Bool?) {
        pushUndo()
        switch row.id {
        case .overlay(let id):
            if let index = project.overlays?.firstIndex(where: { $0.id == id }),
               let item = project.overlays?[index] {
                project.overlays?[index] = item.applyingTimelineRange(range, movingFrom: edge == nil ? row.start : nil)
            }
            persist()
        case .pip(let id):
            if let index = project.videoLayers?.firstIndex(where: { $0.id == id }), var layer = project.videoLayers?[index] {
                if let edge {
                    if edge {
                        let old = layer.clip.start
                        let gap = min(0.05, layer.clip.end - old)
                        layer.clip.start = min(layer.clip.end - gap, max(layer.clip.sourceStart ?? 0, old + (range.lowerBound - row.start) * layer.clip.speed))
                        layer.start += (layer.clip.start - old) / layer.clip.speed
                        let delta = layer.start - row.start
                        func shifted(_ points: [MotionPoint]?) -> [MotionPoint]? {
                            points?.map { MotionPoint(time: $0.time - delta, x: $0.x, y: $0.y, easing: $0.easing) }
                        }
                        layer.motion = shifted(layer.motion)
                        layer.scaleMotion = shifted(layer.scaleMotion)
                        layer.rotationMotion = shifted(layer.rotationMotion)
                        layer.opacityMotion = shifted(layer.opacityMotion)
                    } else {
                        layer.clip.end = min(layer.clip.sourceDuration, max(layer.clip.start + 0.05, layer.clip.start + (range.upperBound - row.start) * layer.clip.speed))
                    }
                } else { layer.move(to: range) }
                project.videoLayers?[index] = layer
                if let edge { placeTrimPlayhead(start: layer.start, end: layer.start + layer.clip.duration, leading: edge) }
            }
            persist(); refreshPreview()
        case .music:
            // 이전 버전 배경음악이 영상 끝에서 잘려 있었다면 길이가 늘어나지 않게 일반 음원으로 전환합니다.
            if edge == nil, let file = project.musicFile, let duration = audioDurations[file],
               row.end - row.start < duration - 0.000001 {
                let order = studioLanes.map { $0.id.storageID }
                let cue = AudioCue(file: file, label: row.title, start: range.lowerBound,
                                   sourceStart: audioSourceStarts[file] ?? 0, length: range.upperBound - range.lowerBound,
                                   volume: 0.25, kind: "music")
                project.musicFile = nil; project.musicStart = nil
                project.cues = (project.cues ?? []) + [cue]
                project.timelineTrackOrder = order.map { $0 == TrackKind.music.storageID ? TrackKind.cue(cue.laneID).storageID : $0 }
                if let height = audioLaneHeights[.music] { audioLaneHeights[.cue(cue.laneID)] = height }
                selectedTrack = .cue(cue.id)
            } else {
                project.musicStart = range.lowerBound
            }
            persist(); refreshPreview()
        case .cue(let id):
            if let index = project.cues?.firstIndex(where: { $0.id == id }), let cue = project.cues?[index],
               let current = audioRange(cue) {
                let normalized = normalizedAudioCue(cue, range: current)
                if let edge, let sourceEnd = audioSourceEnds[cue.file] {
                    project.cues?[index] = normalized.trimmed(to: range, leading: edge, sourceEnd: sourceEnd)
                } else if edge == nil {
                    project.cues?[index] = cue.moved(to: range.lowerBound, visible: current,
                                                       sourceEnd: audioSourceEnds[cue.file],
                                                       sourceBeginning: audioSourceStarts[cue.file] ?? 0,
                                                       projectDuration: project.duration)
                }
            }
            persist(); refreshPreview()
        }
    }

    private func pipHandles(canvas: CGSize) -> some View {
        ForEach(Array((project.videoLayers ?? []).enumerated()), id: \.element.id) { index, layer in
            if layer.hidden != true && playhead >= layer.start && playhead < layer.start + layer.clip.duration,
               let source = pipSizes[layer.id] {
                let size = layer.fittedSize(in: canvas, source: source)
                let position = layer.position(index: index, in: canvas, size: size, at: playhead)
                let shown = pipSelection == layer.id ? pipDragPosition ?? position : position
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(pipSelection == layer.id ? AppTheme.video : Color.clear, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .frame(width: size.width * layer.scale(at: playhead) / layer.safeScale, height: size.height * layer.scale(at: playhead) / layer.safeScale)
                    .rotationEffect(.degrees(layer.rotation(at: playhead)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let row = studioTracks.first(where: { $0.id == .pip(layer.id) }) { selectTrack(row) }
                    }
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { event in
                        guard layer.locked != true else { return }
                        if pipDragStart == nil {
                            pausePlayback()
                            if let row = studioTracks.first(where: { $0.id == .pip(layer.id) }) { selectTrack(row) }
                            pipDragStart = position
                        }
                        guard pipSelection == layer.id, let anchor = pipDragStart else { return }
                        pipDragPosition = CGPoint(x: min(1, max(0, anchor.x + event.translation.width / canvas.width)),
                                                  y: min(1, max(0, anchor.y + event.translation.height / canvas.height)))
                    }.onEnded { _ in
                        defer { pipDragPosition = nil; pipDragStart = nil }
                        guard let target = pipDragPosition else { return }
                        editLayer(layer) { value in
                            value.x = target.x; value.y = target.y
                            if value.motion?.isEmpty == false {
                                value.motion = MotionPoint.offsetting(value.motion, at:playhead-value.start,
                                    to:target, fallback:target, xRange:0...1, yRange:0...1)
                            }
                        }
                    })
                    .position(x: shown.x * canvas.width, y: shown.y * canvas.height)
            }
        }
    }

    private func editLayer(_ layer: VideoLayer, change: (inout VideoLayer) -> Void) {
        guard layer.locked != true else { return }
        guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }), var updated = project.videoLayers?[index] else { return }
        pushUndo(); change(&updated); project.videoLayers?[index] = updated
        persist(); refreshPreview()
    }

    private func clipTile(_ clip: EditClip, timelineWidth: CGFloat, clipWidth: CGFloat) -> some View {
        let selected = selectedClipID == clip.id && selectedTrack == nil
        let linked = videoHasOriginalAudio(clip) && clip.originalAudioDetached != true
        let paired = linked && selectedTrack == .cue(clip.id)
        return ZStack {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 7).fill(AppTheme.elevated)
                ClipThumbnailStrip(url: library.mediaURL(for: clip, projectID: project.id),
                                   start: trimDragClipID == clip.id ? trimDragStart : clip.start,
                                   end: trimDragClipID == clip.id ? trimDragEnd : clip.end)
                Text([clip.derivedEditLabel, clip.duration.timeLabel].compactMap { $0 }.joined(separator:" · ")).lineLimit(1).foregroundStyle(.white).font(.system(size: 9, weight: .medium, design: .monospaced)).padding(4).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4)).padding(5)
            }.overlay(alignment: .topTrailing) {
                if videoHasOriginalAudio(clip) {
                    Image(systemName: linked ? "link" : "link.badge.plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(linked ? Color.white : Color.orange)
                        .padding(4)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? AppTheme.accent : paired ? AppTheme.accent.opacity(0.75) : .clear, lineWidth: 2))
                .gesture(
                    LongPressGesture(minimumDuration: 0.28)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                        .onChanged { value in
                            guard motionDraft == nil, case .second(true, let drag?) = value else { return }
                            pausePlayback()
                            selectedClipID = clip.id
                            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                            clipDragID = clip.id
                            clipDragOffset = drag.translation
                        }
                        .onEnded { value in
                            guard motionDraft == nil, case .second(true, let drag?) = value else { resetClipDrag(); return }
                            reorderClip(clip.id, translation: drag.translation.width)
                            discardMainClipSpeedDraft()
                        },
                    including: motionDraft == nil ? .all : .none
                )
                .simultaneousGesture(TapGesture().onEnded {
                    guard canSelectTimelineClipByTap else { return }
                    selectMainTimelineClip(clip)
                })
                .offset(clipDragID == clip.id ? clipDragOffset : .zero)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("영상 클립, 길이 \(clip.duration.timeLabel)" + (videoHasOriginalAudio(clip) ? (linked ? ", 원본 소리 연결됨" : ", 원본 소리 연결 해제됨") : ""))
                .accessibilityHint("탭하여 선택하고 길게 눌러 순서를 변경합니다.")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction {
                    selectMainTimelineClip(clip)
                }
                .accessibilityAction(named: Text("이전 클립과 화면 전환")) {
                    if let index = project.clips.firstIndex(where: { $0.id == clip.id }), index > 0 {
                        beginTransitionEditor(leftID: project.clips[index - 1].id, rightID: clip.id)
                    }
                }
                .accessibilityAction(named: Text("다음 클립과 화면 전환")) {
                    if let index = project.clips.firstIndex(where: { $0.id == clip.id }), index + 1 < project.clips.count {
                        beginTransitionEditor(leftID: clip.id, rightID: project.clips[index + 1].id)
                    }
                }
        }
        .overlay(alignment: .leading) {
            if motionDraft == nil && (selected || trimDragClipID == clip.id) {
                trimHandle(clip: clip, leading: true, timelineWidth: timelineWidth)
                    .frame(width: 44, height: 56).offset(x: -22 - max(0, (44 - clipWidth) / 2))
            }
        }
        .overlay(alignment: .trailing) {
            if motionDraft == nil && (selected || trimDragClipID == clip.id) {
                trimHandle(clip: clip, leading: false, timelineWidth: timelineWidth)
                    .frame(width: 44, height: 56).offset(x: 22 + max(0, (44 - clipWidth) / 2))
            }
        }
        .overlay(alignment: .top) {
            let range = clipStart(clip)...(clipStart(clip)+clip.duration)
            if let draft = motionDraft, draft.target == .main(clip.id) {
                motionTimelineMarkers(times:draft.times.map { draft.globalTime($0) },
                                      range:range,active:true,markerY:7)
            } else if let tracks = clip.mainMotion {
                let rate = min(10, max(0.25, clip.speed))
                motionTimelineMarkers(times:tracks.times(in:clip.start...max(clip.start,clip.end)).map {
                    range.lowerBound+($0-clip.start)/rate
                },range:range,active:motionDraft == nil && selectedMotionTarget == .main(clip.id),markerY:7)
            }
        }
    }

    // 원본 방향을 적용한 프레임에 편집된 회전과 좌우 반전을 추가합니다.
    private func trimFrameImage(_ frame: CGImage, clip: EditClip) -> UIImage {
        let image = UIImage(cgImage: frame)
        let degrees = clip.rotationDegrees ?? 0
        guard degrees != 0 || clip.mirrored == true || clip.crop != nil else { return image }
        let size = CGSize(width: frame.width, height: frame.height)
        let stage = ClipCropGeometry.stageSize(source: size, degrees: degrees)
        let region = clip.crop?.rect(in: stage) ?? CGRect(origin: .zero, size: stage)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: region.size, format: format)
        return renderer.image { rendererContext in
            let context = rendererContext.cgContext
            let transform = ClipCropGeometry.stageTransform(source: size, degrees: degrees,
                                                             mirrored: clip.mirrored == true,
                                                             straighten: clip.crop?.normalized.straighten ?? 0)
                .concatenating(CGAffineTransform(translationX: -region.minX, y: -region.minY))
            context.concatenate(transform)
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func beginTrimPreview(for clip: EditClip) {
        trimPreviewTask?.cancel()
        trimPreviewGenerator?.cancelAllCGImageGeneration()
        trimCompositionGenerator?.cancelAllCGImageGeneration()
        trimPreviewImage = previewStillImage
        cancelPreviewStill(clear: false)
        seekGeneration = UUID()
        pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false
        player.currentItem?.cancelPendingSeeks()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: library.mediaURL(for: clip, projectID: project.id)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        trimPreviewGenerator = generator
        let originalStart = clipStart(clip)
        let compositionGenerator = (previewLoading || previewError != nil ? nil : player.currentItem).map { item in
            let result = AVAssetImageGenerator(asset: item.asset)
            result.videoComposition = item.videoComposition
            result.maximumSize = CGSize(width: 720, height: 720)
            result.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
            result.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
            return result
        }
        trimCompositionGenerator = compositionGenerator
        trimPreviewTask = Task { @MainActor in
            var lastTime: Double?
            while !Task.isCancelled {
                if let time = trimPreviewRequestedTime, time != lastTime {
                    lastTime = time
                    let insideOriginal = time >= clip.start && time < clip.end
                    let composedTime = originalStart + (time - clip.start) / min(10, max(0.25, clip.speed))
                    if insideOriginal, let compositionGenerator,
                       let (frame, _) = try? await compositionGenerator.image(at: CMTime(seconds: composedTime, preferredTimescale: 600)), !Task.isCancelled {
                        if trimDragClipID == clip.id { trimPreviewImage = UIImage(cgImage: frame); if let edited = project.clips.first(where: { $0.id == clip.id }) { trimOverlayTime = clipStart(edited) + max(0, (time - edited.start) / min(10, max(0.25, edited.speed))) } }
                    } else if let (frame, _) = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)), !Task.isCancelled {
                        if trimDragClipID == clip.id {
                            trimPreviewImage = trimFrameImage(frame, clip: clip)
                            if let edited = project.clips.first(where: { $0.id == clip.id }) {
                                trimOverlayTime = clipStart(edited) + max(0, (time - edited.start) / min(10, max(0.25, edited.speed)))
                            }
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(24))
            }
        }
    }

    private func clearTrimFrameSession(keepImage: Bool = false) {
        if keepImage, let image = trimPreviewImage {
            previewStillImage = image; previewStillTime = playhead
        }
        trimPreviewTask?.cancel(); trimPreviewTask = nil
        trimPreviewGenerator?.cancelAllCGImageGeneration(); trimPreviewGenerator = nil
        trimCompositionGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator = nil
        trimPreviewRequestedTime = nil; trimPreviewImage = nil; trimOverlayTime = nil
        pipTrimID = nil; trimActiveLeading = nil; trimLimitReached = false
    }

    private func cancelMainTrim() {
        guard trimDragClipID != nil else { return }
        if let original = trimUndoSnapshot { project.clips = original.clips }
        trimUndoSnapshot = nil; trimDragClipID = nil
        timelineViewportOffset = trimInitialViewportOffset
        clearTrimFrameSession()
    }

    // 종료 경계는 논리 시간과 실제 디코드 시간을 분리합니다.
    private func placeTrimPlayhead(start: Double, end: Double, leading: Bool) {
        timelineViewportOffset = 0
        playhead = min(project.duration, max(0, leading ? start : end))
        trimPausedBoundary = leading ? nil : (logical: playhead, lower: start)
    }

    private func trimHandle(clip: EditClip, leading: Bool, timelineWidth: CGFloat) -> some View {
        ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 6)
                .fill(trimDragClipID == clip.id && trimActiveLeading == leading ? Color.red : AppTheme.accent)
                .frame(width: 14, height: 48)
                .overlay {
                    Capsule().fill(.white).frame(width: 3, height: 18)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.7), lineWidth: 1)
                }
        }
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($mainTrimGestureActive) { _, active, transaction in
                    active = true; transaction.disablesAnimations = true
                }.onChanged { value in
                guard pipTrimID == nil, trackDrag == nil, let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                selectedClipID = clip.id
                if trimDragClipID != clip.id {
                    pausePlayback()
                    trimDragClipID = clip.id
                    trimActiveLeading = leading
                    trimPausedBoundary = nil
                    trimDragStart = project.clips[index].start
                    trimDragEnd = project.clips[index].end
                    trimDragSecondsPerPoint = min(10, max(0.25, clip.speed)) / Double(60 * timelineZoom)
                    trimInitialViewportOffset = timelineViewportOffset
                    beginTrimPreview(for: clip)
                    trimUndoSnapshot = snapshot()
                }
                let delta = Double(value.translation.width) * trimDragSecondsPerPoint
                if leading {
                    project.clips[index].start = min(trimDragEnd - 0.1, max(project.clips[index].sourceStart ?? 0, trimDragStart + delta))
                    // 앞부분을 줄이면 뒤 클립의 시간도 당겨지므로 화면 중심을 함께 이동합니다.
                    timelineViewportOffset = trimInitialViewportOffset - (project.clips[index].start - trimDragStart) / max(0.25, min(10, clip.speed))
                } else {
                    project.clips[index].end = max(trimDragStart + 0.1, min(project.clips[index].sourceDuration, trimDragEnd + delta))
                }
                // 손잡이가 중앙 근처의 표시 영역을 벗어나면 타임라인을 함께 이동합니다.
                let pps = 60 * timelineZoom
                let edited = project.clips[index]
                let edgeTime = clipStart(edited) + (leading ? 0 : edited.duration)
                let edgeX = timelineWidth / 2 + CGFloat(edgeTime - timelineCenterTime) * pps
                let margin = min(timelineWidth * 0.3, max(24, timelineWidth / 2 - 1))
                let clampedX = min(timelineWidth - margin, max(margin, edgeX))
                timelineViewportOffset += Double((edgeX - clampedX) / pps)
                let hitLimit = leading ? (edited.start <= (edited.sourceStart ?? 0) + 0.0001 || edited.start >= trimDragEnd - 0.1001) : (edited.end >= edited.sourceDuration - 0.0001 || edited.end <= trimDragStart + 0.1001)
                if hitLimit && !trimLimitReached { UISelectionFeedbackGenerator().selectionChanged() }
                trimLimitReached = hitLimit
                let target = leading ? edited.start : max(edited.start, edited.end - min(10, max(0.25, edited.speed)) / 30.0)
                trimPreviewRequestedTime = target
                // 오버레이 시간은 완료된 프레임과 함께 갱신합니다.
            }.onEnded { _ in
                guard trimDragClipID == clip.id else { return }
                trimDragClipID = nil
                discardMainClipSpeedDraft()
                if let edited = project.clips.first(where: { $0.id == clip.id }) {
                    if (abs(edited.start - trimDragStart) > 0.000001 || abs(edited.end - trimDragEnd) > 0.000001), let original = trimUndoSnapshot {
                        pushUndo(original)
                    }
                    let originalDuration = (trimDragEnd - trimDragStart) / min(10, max(0.25, edited.speed))
                    if leading, let index = project.clips.firstIndex(where: { $0.id == clip.id }) {
                        let shift = (edited.start - trimDragStart) / min(10, max(0.25, edited.speed))
                        if edited.visualEffect != nil, edited.effectStart != nil || edited.effectEnd != nil {
                            project.clips[index].effectStart = (edited.effectStart ?? 0) - shift
                            project.clips[index].effectEnd = (edited.effectEnd ?? originalDuration) - shift
                        }
                        if let effects = edited.additionalEffects {
                            project.clips[index].additionalEffects = effects.map { effect in
                                var value = effect; value.start -= shift; value.end -= shift; return value
                            }
                        }
                    }
                    project.shiftLayers(startingAt: clipStart(edited) + originalDuration, by: edited.duration - originalDuration)
                }
                trimUndoSnapshot = nil
                if let edited = project.clips.first(where: { $0.id == clip.id }) {
                    let start = clipStart(edited)
                    placeTrimPlayhead(start: start, end: start + edited.duration, leading: leading)
                }
                clearTrimFrameSession(keepImage: true)
                persist()
                refreshPreview()
            })
            .frame(minWidth: 44, minHeight: 56)
            .accessibilityLabel(leading ? "클립 시작 부분 자르기" : "클립 끝 부분 자르기")
    }

    private var selectedItemDescription: String? {
        if let selectedTrack {
            return studioTracks.first(where: { $0.id == selectedTrack })?.title
        }
        guard let clip = selectedClip, let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return nil }
        return "클립 \(index + 1) · \(clip.duration.timeLabel)"
    }

    @ViewBuilder
    private var toolPanel: some View {
        if motionDraft != nil {
            generalToolPanel
        } else if activeTool == "자르기", selectedTrack == nil, let clip = selectedClip, let tool = mainClipTool {
            mainClipPanel(clip, tool: tool)
        } else if activeTool == "오디오", let cue = selectedAudioCue {
            audioTimelinePanel(cue).id(cue.id)
        } else if activeTool == "오디오", selectedTrack == .music, let file = project.musicFile {
            audioLegacyTimelinePanel(file)
        } else {
            generalToolPanel
        }
    }

    // 타임라인에서 메인 클립을 탭하면 전용 메뉴로 전환하고 전체 도구로 돌아갈 수 있습니다.
    private func mainClipPanel(_ clip: EditClip, tool: MainClipTool) -> some View {
        VStack(spacing: 6) {
            mainClipPanelHeader(clip, tool: tool)
            Group {
                switch tool {
                case .actions:
                    mainClipActionGrid(clip)
                case .speed:
                    if let draft = mainClipSpeedDraft {
                        ScrollView(.vertical) {
                            mainClipSpeedControls(draft)
                        }
                        .frame(maxHeight: 195)
                        .scrollIndicators(.visible)
                        .layoutPriority(1)
                    } else {
                        Text("클립을 다시 선택해 주세요.").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    }
                case .rotation:
                    if let draft = mainClipRotationDraft {
                        mainClipRotationControls(draft)
                    }
                case .order:
                    mainClipOrderControls(clip)
                case .more:
                    mainClipMoreControls
                }
            }
            // 완료/뒤로 탭 순간에 패널 높이가 바뀌어 다른 컨트롤을 누르는 일을 방지합니다.
            .frame(minHeight: 97, alignment: .top)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(AppTheme.background)
        .contentShape(Rectangle())
        .accessibilityIdentifier("editor.mainClipPanel")
    }

    private func mainClipPanelHeader(_ clip: EditClip, tool: MainClipTool) -> some View {
        HStack(spacing: 8) {
            Button { leaveMainClipPanel(tool: tool, clipID: clip.id) } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                    Text(tool == .actions ? "전체 도구" : "뒤로").font(.system(size: 11, weight: .medium))
                }.frame(minHeight: 36).padding(.trailing, 4)
            }.buttonStyle(.plain).foregroundStyle(AppTheme.secondaryText)
                .accessibilityLabel(tool == .actions ? "전체 편집 도구로 돌아가기" : tool == .order ? "더보기로 돌아가기" : "영상 편집 메뉴로 돌아가기")
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.rawValue).font(.system(size: 13, weight: .semibold))
                Text(selectedItemDescription ?? clip.duration.timeLabel)
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            if tool == .more {
                Label("좌우로 보기", systemImage: "arrow.left.and.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AppTheme.secondaryText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if tool == .speed {
                EditorHeaderActionButton(.confirm, label: "영상 속도 변경 완료") { commitMainClipSpeed() }
                    .disabled(audioBusy || mainClipSpeedDraft?.original != clip)
                    .accessibilityIdentifier("editor.mainClipSpeed.done")
            } else if tool == .rotation {
                EditorHeaderActionButton(.confirm, label: "영상 회전 완료") { commitMainClipRotation() }
                    .disabled(audioBusy || mainClipRotationDraft?.original != clip)
            }
        }
        .frame(minHeight: 44)
    }

    private func mainClipAction(_ title: String, icon: String, destructive: Bool = false,
                                emphasized: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(destructive ? Color.red : emphasized ? AppTheme.accent : AppTheme.primaryText)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(emphasized ? AppTheme.accent.opacity(0.14) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    private func mainClipActionGrid(_ clip: EditClip) -> some View {
        let canSplit = canCut(clip, margin: 0.12)
        return VStack(spacing: 5) {
            HStack(spacing: 5) {
                mainClipAction("분할", icon: "scissors") { splitSelected() }
                    .disabled(!canSplit).opacity(canSplit ? 1 : 0.4)
                    .accessibilityHint("재생 위치가 영상 안쪽에 있을 때 분할할 수 있습니다.")
                mainClipAction("속도", icon: "speedometer") { beginMainClipSpeed(clip) }
                mainClipAction("회전", icon: "rotate.right") {
                    pausePlayback(); mainClipRotationDraft = ClipRotationDraft(clip: clip); mainClipTool = .rotation
                }
                mainClipAction("크롭", icon: "crop") { beginMainClipCrop(clip) }
            }
            HStack(spacing: 5) {
                mainClipAction("복제", icon: "plus.square.on.square") { duplicateClip(clip) }
                if videoHasOriginalAudio(clip) {
                    originalAudioVideoButton(clip)
                } else {
                    mainClipAction("캔버스", icon: "rectangle") { openMainClipGlobalTool("캔버스") }
                }
                mainClipAction("삭제", icon: "trash", destructive: true) { removeClip(clip) }
                    .disabled(project.clips.count <= 1).opacity(project.clips.count <= 1 ? 0.4 : 1)
                mainClipAction("더보기", icon: "ellipsis") { mainClipTool = .more }
            }
        }.disabled(audioBusy)
    }

    // FRAME EDIT-002: 일반 배속과 프리셋의 터치 영역을 분리합니다.
    private func mainClipSpeedControls(_ draft: MainClipSpeedDraft) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("재생 속도").font(.system(size: 12, weight: .semibold))
                Text(String(format: "%.2f×", draft.rate))
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppTheme.accent)
                Spacer(minLength: 2)
                Text(String(format: "%.2f초 → %.2f초", draft.originalDuration, draft.proposedDuration))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(AppTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.75)
            }
            MainClipRateSlider(rate: draft.rate) { value in
                updateMainClipSpeed(value, clipID: draft.original.id)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach([0.25, 0.5, 1.0, 2.0, 3.0, 5.0, 10.0], id: \.self) { rate in
                        let selected = abs(draft.rate - rate) < 0.001
                        Button { updateMainClipSpeed(rate, clipID: draft.original.id) } label: {
                            Text(String(format: "%.3g×", rate))
                                .font(.system(size: 12, weight: .semibold))
                                .frame(minWidth: 44, minHeight: 44)
                                .padding(.horizontal, 3)
                                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                                .background(selected ? AppTheme.accent.opacity(0.16) : AppTheme.elevated,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.bottom, 8)
            }.scrollIndicators(.visible)
            HStack(alignment: .center, spacing: 10) {
                Text("체크를 누르면 속도가 적용됩니다.")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    discardMainClipSpeedDraft()
                    beginAdvancedTime(.curve)
                } label: {
                    Label("속도 곡선", systemImage: "waveform.path")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(minHeight: 44).padding(.horizontal, 8)
                        .contentShape(Rectangle())
                }.foregroundStyle(AppTheme.accent).buttonStyle(.plain)
            }
        }.padding(.bottom, 8)
    }

    private func mainClipRotationControls(_ draft: ClipRotationDraft) -> some View {
        let clip = draft.clip
        let angle = ((clip.rotationDegrees ?? 0).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return VStack(spacing: 5) {
            HStack(spacing: 5) {
                mainClipAction("왼쪽 90°", icon: "rotate.left") { updateMainClipRotation { $0.turnWithCrop(clockwise: false) } }
                mainClipAction("오른쪽 90°", icon: "rotate.right") { updateMainClipRotation { $0.turnWithCrop(clockwise: true) } }
                mainClipAction("좌우 반전", icon: "arrow.left.and.right",
                               emphasized: clip.mirrored == true) { updateMainClipRotation { $0.flipWithCrop() } }
                mainClipAction("초기화", icon: "arrow.counterclockwise") { updateMainClipRotation { $0.resetRotationWithCrop() } }
            }
            HStack(spacing: 8) {
                Text(String(format: "현재 각도 %.0f°", angle) + (clip.mirrored == true ? " · 반전" : ""))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                AllClipsScopeButton(isOn: draft.allClips) {
                    guard var current = mainClipRotationDraft else { return }
                    current.allClips.toggle(); mainClipRotationDraft = current
                    refreshPreview()
                }.disabled(project.clips.count <= 1)
            }
        }.disabled(audioBusy)
    }

    private func mainClipOrderControls(_ clip: EditClip) -> some View {
        let index = project.clips.firstIndex(where: { $0.id == clip.id }) ?? 0
        return VStack(spacing: 6) {
            HStack(spacing: 5) {
                mainClipAction("왼쪽으로", icon: "arrow.left") { moveSelectedClip(direction: -1) }
                    .disabled(index == 0).opacity(index == 0 ? 0.4 : 1)
                mainClipAction("오른쪽으로", icon: "arrow.right") { moveSelectedClip(direction: 1) }
                    .disabled(index >= project.clips.count - 1).opacity(index >= project.clips.count - 1 ? 0.4 : 1)
            }
            Text("클립 \(index + 1)/\(project.clips.count) · 타임라인에서 길게 눌러 이동할 수도 있어요.")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.disabled(audioBusy)
    }

    private var mainClipMoreControls: some View {
        // 기본 편집 메뉴와 비슷한 두 줄 높이를 유지하여 하단 버튼이 잘리지 않게 합니다.
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(alignment: .top, spacing: 5) {
                VStack(spacing: 5) {
                    mainClipAction("순서", icon: "arrow.left.arrow.right") { mainClipTool = .order }
                    mainClipAction("효과", icon: "sparkles") { openMainClipGlobalTool("효과") }
                }.frame(width: 78).id("order")
                VStack(spacing: 5) {
                    mainClipAction("필터·보정", icon: "camera.filters") { openMainClipGlobalTool("필터") }
                    mainClipAction("속도 곡선", icon: "waveform.path") { beginAdvancedTime(.curve) }
                }.frame(width: 78).id("effect")
                VStack(spacing: 5) {
                    mainClipAction("역재생", icon: "arrow.uturn.backward") { beginAdvancedTime(.reverse) }
                    mainClipAction("정지 프레임", icon: "snowflake") { beginAdvancedTime(.freeze) }
                }.frame(width: 78).id("time")
                VStack(spacing: 5) {
                    mainClipAction("애니메이션", icon: "sparkles.rectangle.stack") { beginAdvancedVisual(.animation) }
                    mainClipAction("마스크", icon: "circle.lefthalf.filled") { beginAdvancedVisual(.mask) }
                }.frame(width: 78).id("animation")
                VStack(spacing: 5) {
                    mainClipAction("크로마키", icon: "eyedropper.halffull") { beginAdvancedVisual(.chroma) }
                    mainClipAction("배경 제거", icon: "person.crop.rectangle") { beginAdvancedVisual(.cutout) }
                }.frame(width: 78).id("mask")
            }.scrollTargetLayout().padding(.bottom, 13)
        }
        .frame(height: 113)
        .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "clip.more"), anchor: .leading)
        .disabled(audioBusy)
        .accessibilityIdentifier("editor.mainClip.more.tools")
        .accessibilityHint("좌우로 스크롤하여 더 많은 편집 도구를 확인합니다.")
    }

    private func beginAdvancedTime(_ action: AdvancedTimeAction) {
        guard !audioBusy, let clip = selectedClip, selectedTrack == nil, clip.duration > 0.04 else { return }
        pausePlayback()
        let local = playhead - clipStart(clip)
        if action == .freeze && (local < -0.001 || local > clip.duration+0.001) {
            advancedError = "정지 프레임을 넣을 영상 위치로 재생 커서를 이동해 주세요."
            return
        }
        advancedTimeReturnMenu = mainClipTool == .more ? .more : .actions
        advancedTimeRequest = AdvancedTimeRequest(clip:clip,action:action,localTime:min(clip.duration,max(0,local)))
    }

    private func startAdvancedTimeEdit(_ request: AdvancedTimeRequest, choice: AdvancedTimeChoice) {
        let original = request.clip
        guard !audioBusy, project.clips.contains(original) else { return }
        if case .curve(let curve) = choice,
           curve.rates.allSatisfy({ abs($0-min(10, max(0.25, original.speed))) < 0.000001 }) {
            returnToMainClipMenu(clipID: original.id, menu: advancedTimeReturnMenu); return
        }
        pausePlayback()
        advancedProcessing = request.action.rawValue
        advancedProgress = nil
        let file = "edited_\(UUID().uuidString).mp4"
        let url = library.mediaURL(for:original,projectID:project.id)
        let output = library.projectFile(file,projectID:project.id)
        advancedTask = Task { @MainActor in
            var keep = false
            defer {
                if !keep { try? FileManager.default.removeItem(at:output) }
                advancedProcessing = nil; advancedProgress = nil; advancedTask = nil
            }
            do {
                let processor = AdvancedMediaProcessor.shared
                var next = project
                let selected: UUID
                switch choice {
                case .curve(let curve):
                    let length = try await processor.speedCurve(url:url,clip:original,curve:curve,output:output)
                    let segments = curve.segments(from:original.start,to:original.end)
                    let expected = segments.reduce(0.0) { $0+$1.length }
                    let clip = DerivedClipEdit.retimed(original,file:file,duration:length,label:"속도 곡선",timeMap:{
                        SpeedCurve.outputTime($0,segments:segments)*length/max(0.001,expected)
                    })
                    try Task.checkCancellation()
                    next = project
                    guard next.replaceRetime(original:original,updated:clip) else { throw AdvancedMediaError.invalidDuration }
                    selected = clip.id
                case .reverse:
                    let length = try await processor.reverse(url:url,clip:original,output:output) { value in
                        advancedProgress = value
                    }
                    let clip = DerivedClipEdit.retimed(original,file:file,duration:length,label:"역재생",timeMap:{
                        (original.end-$0)*length/max(0.001,original.end-original.start)
                    },silent:true)
                    try Task.checkCancellation()
                    next = project
                    guard next.replaceRetime(original:original,updated:clip) else { throw AdvancedMediaError.invalidDuration }
                    selected = clip.id
                case .freeze(let seconds):
                    let length = try await processor.freeze(url:url,clip:original,at:request.localTime,duration:seconds,output:output)
                    let frozen = DerivedClipEdit.freeze(original,file:file,seconds:request.localTime,duration:length)
                    try Task.checkCancellation()
                    next = project
                    guard next.insertFreeze(original:original,frozen:frozen,at:request.localTime) else { throw AdvancedMediaError.invalidDuration }
                    selected = frozen.id
                }
                try Task.checkCancellation()
                pushUndo(); project = next; keep = true
                returnToMainClipMenu(clipID: selected, menu: advancedTimeReturnMenu)
                // 길이가 바뀐 경우에도 기존 커서를 가능한 범위에서 유지합니다.
                playhead = min(project.duration, max(0, playhead))
                persist(); refreshPreview()
            } catch is CancellationError {
                returnToMainClipMenu(clipID: original.id, menu: advancedTimeReturnMenu)
            } catch {
                returnToMainClipMenu(clipID: original.id, menu: advancedTimeReturnMenu)
                advancedError = error.localizedDescription
            }
        }
    }

    private var advancedProcessingView: some View {
        VStack(spacing:16) {
            if let advancedProgress {
                ProgressView(value:advancedProgress).tint(AppTheme.accent).frame(maxWidth:240)
                Text("\(Int(advancedProgress*100))%").monospacedDigit().font(.title3)
            } else { ProgressView().tint(AppTheme.accent) }
            Text((advancedProcessing ?? "편집")+" 처리 중").font(.headline)
            Text("원본을 보존하고 새 영상 파일을 만드는 중입니다.").font(.footnote).foregroundStyle(AppTheme.secondaryText)
            Button("취소") { advancedTask?.cancel() }.buttonStyle(.bordered)
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity).background(AppTheme.background)
    }

    private func beginAdvancedVisual(_ tab: AdvancedVisualTab, layer: VideoLayer? = nil) {
        guard !audioBusy, layer?.locked != true, layer?.hidden != true,
              let clip = layer?.clip ?? selectedClip else { return }
        pausePlayback()
        advancedVisualReturn = (playhead,timelineViewportOffset)
        advancedVisualReturnMenu = mainClipTool == .more ? .more : .actions
        advancedVisualTab = tab
        var base = CGPoint(x:0.5,y:0.5)
        if let layer {
            let canvas = previewCanvas
            let size = layer.fittedSize(in:canvas,source:pipSizes[layer.id] ?? CGSize(width:1,height:1))
            let index = project.videoLayers?.firstIndex(where:{ $0.id == layer.id }) ?? 0
            base = layer.defaultPosition(index:index,in:canvas,size:size)
        }
        advancedVisualDraft = AdvancedVisualDraft(clip:clip,layer:layer,layerBasePosition:base)
        if let layer {
            selectedTrack = .pip(layer.id); pipSelection = layer.id; overlaySelection = nil; activeTool = "영상 레이어"
            if playhead < layer.start || playhead >= layer.start+layer.clip.duration { playhead = min(project.duration,layer.start+0.03) }
        } else {
            if playhead < clipStart(clip) || playhead >= clipStart(clip)+clip.duration { playhead = clipStart(clip)+min(0.03,clip.duration/2) }
        }
        refreshPreview()
    }

    private func advancedVisualLayout(draft: AdvancedVisualDraft, size: CGSize) -> some View {
        let controls = AdvancedVisualControls(draft:Binding(get:{ advancedVisualDraft ?? draft },set:{ advancedVisualDraft=$0 }),
                                              tab:$advancedVisualTab)
        return VStack(spacing:0) {
            HStack {
                EditorHeaderActionButton(.cancel, label: "고급 영상 편집 취소") { finishAdvancedVisual(save:false) }
                Spacer()
                VStack(spacing:2) {
                    Text(draft.layer == nil ? "영상 고급 편집" : "영상 레이어 합성").font(.system(size:14,weight:.bold))
                    Text("미리보기 · 체크 버튼으로 확정").font(.system(size:10)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                EditorHeaderActionButton(.confirm, label: "고급 영상 편집 완료") { finishAdvancedVisual(save:true) }
            }.padding(.horizontal,14).frame(height:48)
            if size.width > size.height {
                HStack(spacing:0) {
                    VStack(spacing:0) {
                        AnyView(preview).frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
                        advancedVisualPlayback
                    }
                    VStack(spacing: 0) {
                        ScrollView { controls }
                        advancedVisualScopeFooter(draft)
                    }.frame(width:max(230,size.width*0.43))
                }
            } else {
                AnyView(preview).frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
                advancedVisualPlayback
                VStack(spacing: 0) {
                    ScrollView { controls }
                    advancedVisualScopeFooter(draft)
                }.frame(height:max(160,size.height*0.37))
            }
        }.background(AppTheme.background)
            .onChange(of:advancedVisualDraft) { _, value in
                guard value != nil else { return }
                advancedVisualRefresh?.cancel()
                advancedVisualRefresh=Task { @MainActor in
                    try? await Task.sleep(for:.milliseconds(180))
                    guard !Task.isCancelled, advancedVisualDraft != nil else { return }
                    refreshPreview()
                }
            }
    }

    @ViewBuilder
    private func advancedVisualScopeFooter(_ draft: AdvancedVisualDraft) -> some View {
        if draft.originalLayer == nil {
            HStack(spacing: 8) {
                Text(draft.allClips ? "모든 클립" : "현재 클립")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                AllClipsScopeButton(isOn: draft.allClips) {
                    guard var updated = advancedVisualDraft else { return }
                    updated.allClips.toggle(); advancedVisualDraft = updated
                }.disabled(project.clips.count <= 1)
            }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
        }
    }

    private var advancedVisualPlayback: some View {
        HStack {
            Button("처음",systemImage:"backward.end.fill") {
                if let draft = advancedVisualDraft { seek(to:draft.layer?.start ?? clipStart(draft.original)) }
            }.font(.system(size:12,weight:.medium))
            Spacer()
            Button { togglePlayback() } label:{
                Image(systemName:wantsPlayback ? "pause.fill":"play.fill").frame(width:46,height:38)
                    .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent,in:RoundedRectangle(cornerRadius:10))
            }.buttonStyle(.plain).disabled(previewLoading || previewError != nil || player.currentItem == nil)
            Spacer()
            Text(playhead.timeLabel).font(.system(size:12,weight:.medium,design:.monospaced))
        }.padding(.horizontal,12).padding(.vertical,4).background(AppTheme.surface)
    }

    private func finishAdvancedVisual(save: Bool) {
        guard let draft = advancedVisualDraft else { return }
        advancedVisualRefresh?.cancel(); advancedVisualRefresh = nil
        pausePlayback()
        if save {
            let updated = draft.applying(to:project)
            if updated.clips != project.clips || updated.videoLayers != project.videoLayers {
                pushUndo(); project = updated; persist()
            }
        }
        advancedVisualDraft = nil
        if let position = advancedVisualReturn {
            playhead = min(project.duration,max(0,position.time)); timelineViewportOffset = position.offset
        }
        advancedVisualReturn = nil
        if let layer = draft.originalLayer {
            selectedTrack = .pip(layer.id); pipSelection = layer.id; activeTool = "영상 레이어"; inspectorOpen = true
        } else { returnToMainClipMenu(clipID: draft.original.id, menu: advancedVisualReturnMenu) }
        refreshPreview()
    }

    private func applyEditingTemplate(_ template: ProjectTemplateChoice, addTitle: Bool) {
        guard !audioBusy, !project.clips.isEmpty else { return }
        pausePlayback()
        let updated = template.applying(to: project, addTitle: addTitle)
        guard updated.clips != project.clips || updated.canvas != project.canvas ||
              updated.overlays != project.overlays || updated.recentTemplateID != project.recentTemplateID else { return }
        // 프로젝트 단위 작업은 현재 선택, 커서, 도구 화면을 건드리지 않습니다.
        pushUndo(); project = updated
        persist(); refreshPreview()
    }

    private func openMainClipGlobalTool(_ tool: String) {
        chooseTool(tool)
    }

    private func captureToolReturnRoute() -> EditorToolReturnRoute {
        let menu = mainClipTool == .speed || mainClipTool == .rotation ? .actions : mainClipTool
        return EditorToolReturnRoute(activeTool: activeTool, mainTool: menu, clipID: selectedClipID,
                                     track: selectedTrack, overlayID: overlaySelection, pipID: pipSelection,
                                     inspectorOpen: inspectorOpen)
    }

    private func returnToMainClipMenu(clipID: UUID, menu: MainClipTool = .actions) {
        globalToolReturn = nil
        mainClipSpeedDraft = nil
        activeTool = "자르기"
        guard project.clips.contains(where: { $0.id == clipID }) else {
            mainClipTool = nil; inspectorOpen = false
            return
        }
        selectedClipID = clipID
        selectedTrack = nil; pipSelection = nil; overlaySelection = nil
        mainClipTool = menu
        inspectorOpen = true
    }

    private func returnFromMainClipGlobalTool() {
        guard let route = globalToolReturn else { return }
        globalToolReturn = nil
        activeTool = route.activeTool
        selectedClipID = route.clipID.flatMap { id in project.clips.contains(where: { $0.id == id }) ? id : nil }
        selectedTrack = route.track; overlaySelection = route.overlayID; pipSelection = route.pipID
        mainClipTool = selectedClipID != nil && route.track == nil ? route.mainTool : nil
        inspectorOpen = route.inspectorOpen
    }

    private func leaveMainClipPanel(tool: MainClipTool, clipID: UUID) {
        if tool == .rotation { discardMainClipRotationDraft() }
        if let parent = tool.parent {
            returnToMainClipMenu(clipID: clipID, menu: parent)
        } else {
            mainClipSpeedDraft = nil
            globalToolReturn = nil
            mainClipTool = nil
            inspectorOpen = false
        }
    }

    private func updateMainClipSpeed(_ value: Double, clipID: UUID) {
        guard mainClipTool == .speed, selectedClipID == clipID,
              var draft = mainClipSpeedDraft, draft.original.id == clipID else { return }
        let previous = draft.rate
        draft.selectRate(value)
        // Optional 내부를 직접 변경하는 대신 전체 초안 상태를 교체해 값 변경을 확실히 전달합니다.
        guard abs(draft.rate - previous) > 0.000001 else { return }
        mainClipSpeedDraft = draft
    }

    private func discardMainClipSpeedDraft() {
        mainClipSpeedDraft = nil
        if mainClipTool == .speed { mainClipTool = .actions }
    }

    private func beginMainClipSpeed(_ clip: EditClip) {
        pausePlayback()
        mainClipSpeedDraft = MainClipSpeedDraft(clip: clip)
        mainClipTool = .speed
    }

    private func commitMainClipSpeed() {
        guard !audioBusy, let draft = mainClipSpeedDraft, selectedClip == draft.original else {
            discardMainClipSpeedDraft()
            return
        }
        var updated = project
        if updated.applyMainClipSpeed(draft) {
            pausePlayback(); pushUndo()
            project = updated
            persist(); refreshPreview()
        }
        returnToMainClipMenu(clipID: draft.original.id)
    }

    private func updateMainClipRotation(_ change: (inout EditClip) -> Void) {
        guard var draft = mainClipRotationDraft, selectedClip == draft.original else { return }
        pausePlayback()
        change(&draft.clip)
        mainClipRotationDraft = draft
        refreshPreview()
    }

    private func commitMainClipRotation() {
        guard let draft = mainClipRotationDraft, selectedClip == draft.original else { return }
        pausePlayback()
        let updated = draft.applying(to: project.clips)
        mainClipRotationDraft = nil
        if updated != project.clips {
            pushUndo(); project.clips = updated; persist()
        }
        returnToMainClipMenu(clipID: draft.original.id)
        refreshPreview()
    }

    private func discardMainClipRotationDraft() {
        guard mainClipRotationDraft != nil else { return }
        mainClipRotationDraft = nil
        if mainClipTool == .rotation { mainClipTool = .actions }
        refreshPreview()
    }

    private func beginMainClipCrop(_ clip: EditClip) {
        guard !audioBusy, clip.duration > 0, selectedClip == clip else { return }
        pausePlayback()
        mainClipSpeedDraft = nil
        let elapsed = playhead - clipStart(clip)
        let sourceTime = elapsed >= 0 && elapsed < clip.duration
            ? clip.start + elapsed * min(10, max(0.25, clip.speed)) : clip.start
        cropEditingTime = min(max(clip.start, clip.end - 1.0/30), max(clip.start, sourceTime))
        cropEditingClip = clip
    }

    private func finishMainClipCrop(_ updated: EditClip?, _ allClips: Bool) {
        guard let original = cropEditingClip else { return }
        cropEditingClip = nil
        returnToMainClipMenu(clipID: original.id)
        guard let updated, updated != original else { return }
        guard let index = project.clips.firstIndex(where: { $0.id == original.id }),
              project.clips[index] == original else {
            importError = "편집 중 영상이 변경되었습니다. 크롭을 다시 열어 주세요."
            return
        }
        let clips = ClipCropScope.applying(original: original, edited: updated, allClips: allClips, to: project.clips)
        guard clips != project.clips else { return }
        pushUndo(); project.clips = clips
        persist(); refreshPreview()
    }

    // 하단 메뉴에서 직접 열 수 있는 편집 도구는 중복 표시하지 않습니다.
    private var selectedInspectorOverlay: CanvasOverlay? {
        guard activeTool == "텍스트" || activeTool == "스티커" else { return nil }
        return project.canvasOverlays.first {
            $0.id == overlaySelection && ($0.text != nil) == (activeTool == "텍스트")
        }
    }

    private var hasContextualInspectorActions: Bool {
        switch activeTool {
        case "텍스트", "영상 레이어":
            return true
        case "스티커":
            return selectedInspectorOverlay != nil
        default:
            return false
        }
    }

    private var generalToolPanel: some View {
        VStack(spacing: 0) {
            if motionDraft != nil {
                AnyView(motionInlinePanel)
            } else if hasContextualInspectorActions {
                HStack {
                    Image(systemName: tools.first(where: { $0.1 == activeTool })?.0 ?? "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    Text(activeTool).font(.system(size: 12, weight: .semibold))
                    if let description = selectedItemDescription {
                        Text("· \(description)").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                            .accessibilityLabel("선택 항목: \(description)")
                    }
                    Spacer(minLength: 4)
                    Button { inspectorOpen.toggle() } label: {
                        Image(systemName: inspectorOpen ? "chevron.down" : "chevron.up").frame(width: 38, height: 30)
                    }.accessibilityLabel(inspectorOpen ? "도구 접기" : "도구 펼치기")
                }.padding(.horizontal, 12)
                if inspectorOpen {
                    ScrollView(.horizontal, showsIndicators: false) {
                        AnyView(inspectorActions)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .fixedSize(horizontal: true, vertical: false)
                    }.font(.system(size: 12, weight: .medium)).frame(height: 48)
                }
            }
            toolNavigation
        }.padding(.vertical, 5).background(AppTheme.background)
    }

    private var inspectorActions: some View {
        HStack(spacing: 12) {
            if activeTool == "텍스트" || activeTool == "스티커" {
                AnyView(HStack(spacing: 12) {
                    if activeTool == "텍스트" {
                        Menu(generatingCaptions ? "자동 자막 생성 중…" : "자동 자막") {
                            Button("한국어") { generateCaptions(locale: "ko-KR") }
                            Button("English") { generateCaptions(locale: "en-US") }
                            Button("日本語") { generateCaptions(locale: "ja-JP") }
                        }.disabled(generatingCaptions || project.duration <= 0)
                        if #available(iOS 18.0, *) {
                            Button("자막 번역") { showSubtitleTranslation = true }
                                .disabled(!project.canvasOverlays.contains { $0.text != nil && $0.hidden != true && $0.locked != true })
                        }
                        Button("SRT 가져오기") { showSubtitleImporter = true }.disabled(project.duration <= 0)
                        Button("텍스트 SRT 저장") {
                            let cues = project.canvasOverlays.compactMap { item -> SubtitleCue? in
                                guard item.hidden != true, let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                                let interval = item.interval(duration: project.duration)
                                guard interval.upperBound > interval.lowerBound else { return nil }
                                return SubtitleCue(start: interval.lowerBound, end: interval.upperBound, text: text)
                            }.sorted { $0.start < $1.start }
                            subtitleDocument = SubtitleDocument(text: SubtitleCodec.encode(cues))
                            showSubtitleExporter = true
                        }.disabled(!project.canvasOverlays.contains { $0.text != nil })
                    }
                    if let item = selectedInspectorOverlay {
                        if item.text == nil {
                            Button("스티커 편집", systemImage: "slider.horizontal.3") { beginStickerMode(item) }
                                .buttonStyle(.borderedProminent).disabled(item.locked == true || item.hidden == true)
                        }
                        overlayInspector(item)
                    }
                })
            }
            if activeTool == "영상 레이어" {
                AnyView(HStack(spacing: 12) {
                    HStack {
                        Button("PIP 추가") {
                            pausePlayback(); addingVideoLayer = true; showAddPicker = true
                        }.disabled(importing || project.duration <= playhead)
                        if let layer = project.videoLayers?.first(where: { $0.id == pipSelection }) {
                            layerInspector(layer)
                        }
                        layerManagementMenu
                    }.buttonStyle(.bordered)
                })
            }
        }
    }

    private var toolNavigation: some View {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(visibleTools, id: \.1) { icon, title in
                            let selected = title == "경계선" ? showCanvasBoundary : activeTool == title
                            Button {
                                if activeTool == "오디오" && title != activeTool { finishRecording() }
                                chooseTool(title)
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                                    Text(title == "자르기" ? "편집" : title).font(.system(size: 10, weight: selected ? .bold : .medium)).lineLimit(1)
                                }.foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                                    .frame(minWidth: 64, minHeight: 56)
                                    .background(selected ? AppTheme.accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
                            }.buttonStyle(.plain).id(title)
                                .accessibilityLabel(title == "자르기" ? "영상 편집" : title)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }.padding(.horizontal, 12).padding(.vertical, 3)
                }
                .onChange(of: activeTool) { _, value in proxy.scrollTo(value, anchor: .center) }
                .onChange(of: editorToolMode) { _, _ in proxy.scrollTo(activeTool, anchor: .center) }
            }
    }

    // MARK: - 타임라인 키프레임 편집

    private var motionPreviewProject: EditProject { motionDraft?.applying(to:project) ?? project }

    private func motionTarget(for track: TrackKind) -> VisualMotionTarget? {
        switch track {
        case .overlay(let id): return .overlay(id)
        case .pip(let id): return .pip(id)
        default: return nil
        }
    }

    private var selectedMotionTarget: VisualMotionTarget? {
        if let selectedTrack { return motionTarget(for:selectedTrack) }
        return selectedClip.map { .main($0.id) }
    }

    private var contextualMotionDraft: VisualMotionDraft? {
        guard transitionDraft == nil, !canvasMode, !overlayDraftMode, !audioMode, !audioBusy,
              colorDraft == nil, effectDraft == nil, !importing, !trackingOverlay else { return nil }
        if let draft = motionDraft { return draft }
        guard let target = selectedMotionTarget else { return nil }
        return makeMotionDraft(target)
    }

    private func makeMotionDraft(_ target: VisualMotionTarget) -> VisualMotionDraft? {
        switch target {
        case .main(let id):
            guard let clip = project.clips.first(where:{$0.id == id}), clip.duration > 0.02 else { return nil }
            let index = project.clips.firstIndex(where:{$0.id == id}) ?? 0
            return VisualMotionDraft(target:target,label:"영상 \(index+1)",timelineStart:clipStart(clip),duration:clip.duration,
                origin:clip.start,rate:min(10, max(0.25, clip.speed)),fallback:VisualMotionValue(),tracks:clip.mainMotion ?? VisualMotionTracks(),panRange:clip.mainPanRange)
        case .pip(let id):
            guard let layers = project.videoLayers, let index = layers.firstIndex(where:{$0.id == id}) else { return nil }
            let layer = layers[index]
            let duration = min(layer.clip.duration,project.duration-layer.start)
            guard layer.locked != true, layer.hidden != true, duration > 0.02, previewCanvas.width > 0,
                  previewCanvas.height > 0, let source = pipSizes[id] else { return nil }
            let size = layer.fittedSize(in:previewCanvas,source:source)
            let fallback = VisualMotionValue(position:layer.defaultPosition(index:index,in:previewCanvas,size:size),
                scale:layer.safeScale,rotation:layer.rotation ?? 0,opacity:layer.safeOpacity)
            return VisualMotionDraft(target:target,label:"PIP 영상",timelineStart:layer.start,duration:duration,
                origin:0,rate:1,fallback:fallback,tracks:layer.visualTracks)
        case .overlay(let id):
            guard let item = project.canvasOverlays.first(where:{$0.id == id}),item.locked != true,item.hidden != true else { return nil }
            let range = item.interval(duration:project.duration)
            guard range.upperBound-range.lowerBound > 0.02 else { return nil }
            let fallback = VisualMotionValue(position:CGPoint(x:item.x,y:item.y),scale:item.safeScale,
                rotation:item.safeRotation,opacity:item.safeOpacity)
            return VisualMotionDraft(target:target,label:item.text == nil ? "스티커" : "텍스트",
                timelineStart:range.lowerBound,duration:range.upperBound-range.lowerBound,origin:range.lowerBound,
                rate:1,fallback:fallback,tracks:item.visualTracks)
        }
    }

    // 현재 시간에 실제 키가 있으면 채워진 마름모, 자동 생성 활성화는 별도의 배경으로 구분합니다.
    private func contextualMotionButton(_ draft: VisualMotionDraft) -> some View {
        let hasKey = draft.key(at:playhead) != nil
        let active = motionDraft != nil
        let enabled = draft.contains(playhead) && !wantsPlayback && !motionPlayAfterBuild &&
            !previewLoading && previewError == nil && trimDragClipID == nil && trackDrag == nil &&
            clipDragID == nil && overlayDragPosition == nil && overlayPinch == nil && overlayRotate == nil &&
            pipDragPosition == nil
        let gesture = LongPressGesture(minimumDuration:0.45,maximumDistance:10)
            .exclusively(before:TapGesture())
            .onEnded { result in
                guard enabled else { return }
                switch result {
                case .first(_): openContextualMotionDetails()
                case .second(_): toggleContextualMotionKey()
                }
            }
        return VStack(spacing:2) {
            Image(systemName:hasKey ? "diamond.fill" : "diamond")
                .font(.system(size:20,weight:.semibold))
            Text(!draft.contains(playhead) ? "범위 밖" : active ? "자동 키" : "키프레임")
                .font(.system(size:9,weight:.semibold)).lineLimit(1)
        }
        .foregroundStyle(active || hasKey ? AppTheme.accent : AppTheme.primaryText)
        .frame(width:54,height:44)
        .background(active ? AppTheme.accent.opacity(0.18) : AppTheme.elevated,in:RoundedRectangle(cornerRadius:10))
        .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(active ? AppTheme.accent : AppTheme.line,lineWidth:active ? 1.5 : 1) }
        .opacity(enabled ? 1 : 0.4)
        .contentShape(Rectangle())
        .gesture(gesture)
        .disabled(!enabled)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(hasKey ? "키프레임 삭제" : "키프레임 추가")
        .accessibilityValue(active ? "자동 키 켜짐" : "자동 키 꺼짐")
        .accessibilityHint(enabled ? "탭하여 현재 키를 추가하거나 삭제합니다. 길게 눌러 상세 설정을 엽니다." : "일시정지하고 선택한 클립 안으로 재생 헤드를 이동하세요.")
        .accessibilityAction { if enabled { toggleContextualMotionKey() } }
        .accessibilityAction(named: Text("상세 설정 및 프리셋")) { if enabled { openContextualMotionDetails() } }
        .accessibilityIdentifier("editor.contextualKeyframe")
    }

    private func toggleContextualMotionKey() {
        if motionDraft != nil {
            if motionCurrentKey != nil { removeMotionKey() }
            else { addMotionKey() }
        } else {
            beginMotionEditor(toggleKey:true)
        }
    }

    private func openContextualMotionDetails() {
        if motionDraft != nil { motionDetailsOpen = true }
        else { beginMotionEditor(details:true) }
    }

    // 일반 도구/헤더를 바꾸지 않고 선택된 대상만 자동 키 편집 상태로 진입합니다.
    private func beginMotionEditor(target explicit: VisualMotionTarget? = nil, toggleKey: Bool = false, details: Bool = false) {
        guard motionDraft == nil, transitionDraft == nil, !canvasMode, !overlayDraftMode,
              !audioMode, !audioBusy, colorDraft == nil, effectDraft == nil, !importing, !trackingOverlay,
              let target = explicit ?? selectedMotionTarget, var draft = makeMotionDraft(target) else { return }
        if explicit == nil {
            guard draft.contains(playhead), !wantsPlayback, !previewLoading, previewError == nil else { return }
        }
        pausePlayback()
        switch target {
        case .main(let id):
            selectedClipID = id; selectedTrack = nil; overlaySelection = nil; pipSelection = nil
        case .pip(let id):
            selectedTrack = .pip(id); pipSelection = id; overlaySelection = nil; activeTool = "영상 레이어"
        case .overlay(let id):
            selectedTrack = .overlay(id); overlaySelection = id; pipSelection = nil; activeTool = draft.label
        }
        audioTimelineTool = nil; audioSpeedDraft = nil; audioFadeDraft = nil; audioOpenedFromMore = false
        motionSelectedTime = nil; motionCopiedValue = nil; motionTab = "변형"
        motionDetailsOpen = details; motionPresetConfirm = false; motionPendingPreset = nil
        motionPlayAfterBuild = false
        if explicit != nil {
            playhead = min(draft.timelineRange.upperBound,max(draft.timelineRange.lowerBound,playhead))
            timelineViewportOffset = 0
        }
        if toggleKey {
            motionSelectedTime = draft.toggleKey(at:playhead)
            if let key = motionSelectedTime { playhead = draft.globalTime(key) }
            UISelectionFeedbackGenerator().selectionChanged()
        } else if let key = draft.key(at:playhead) {
            motionSelectedTime = key
        }
        motionDraft = draft
        refreshPreview()
    }

    private func finishMotionEditor(save: Bool, rebuild: Bool = true) {
        guard let draft = motionDraft else { return }
        pausePlayback(); motionPlayAfterBuild = false
        if save, draft.hasChanges {
            let updated = draft.applying(to:project)
            pushUndo()
            switch draft.target {
            case .main(_): project.clips = updated.clips
            case .pip(_): project.videoLayers = updated.videoLayers
            case .overlay(_): project.overlays = updated.overlays
            }
            persist()
        }
        cancelMotionFastFrame()
        motionDraft = nil; motionSelectedTime = nil; motionPresetConfirm = false; motionPendingPreset = nil
        motionDetailsOpen = false
        motionDragOrigin = nil; motionPinchBase = nil; motionSnap = .init()
        playhead = min(project.duration,max(0,playhead))
        if rebuild { refreshPreview() }
    }

    private var motionValue: VisualMotionValue { motionDraft?.value(at:playhead) ?? VisualMotionValue() }
    private var motionScaleRange: ClosedRange<Double> {
        switch motionDraft?.target {
        case .main(_)?: return 0.25...4
        case .pip(_)?: return 0.4...3
        default: return 0.35...2
        }
    }
    private var motionPositionRange: ClosedRange<Double> {
        if case .main(_)? = motionDraft?.target { return -1...2 }
        return 0...1
    }
    private var motionCursorInRange: Bool {
        guard let draft = motionDraft else { return false }
        return draft.contains(playhead)
    }
    private var motionCanEdit: Bool {
        motionCursorInRange && !wantsPlayback && !motionPlayAfterBuild && !previewLoading && previewError == nil
    }
    private var motionCurrentKey: Double? {
        guard let draft = motionDraft, motionCursorInRange else { return nil }
        let raw = draft.storageTime(playhead)
        if let key = motionSelectedTime, draft.times.contains(where:{abs($0-key)<0.000001}),
           abs(key-raw)<0.000001 { return key }
        return draft.key(at:playhead)
    }
    private var motionCanvasOverrides: [UUID: EditClip] {
        guard let draft = motionDraft, case .main(let id) = draft.target,
              let clip = motionPreviewProject.clips.first(where:{$0.id == id}) else { return [:] }
        return [id:clip]
    }
    private var motionPIPOverrides: [UUID: VideoLayer] {
        guard let draft = motionDraft, case .pip(let id) = draft.target,
              let layer = motionPreviewProject.videoLayers?.first(where:{$0.id == id}) else { return [:] }
        return [id:layer]
    }

    // 스크럽과 슬라이더는 합성 트랙을 반복 생성하지 않고 기존 디코더/프레임 캐시를 이용합니다.
    private func cancelMotionFastFrame() {
        motionFastGeneration = UUID()
        motionFastTask?.cancel(); motionFastTask = nil
    }

    private func motionDecodeTime(_ logical: Double,item: AVPlayerItem) -> Double {
        var target = previewDecodeTime(logical,item:item)
        if let draft = motionDraft, abs(logical-draft.timelineRange.upperBound)<0.000001 {
            let last = max(draft.timelineStart,draft.timelineRange.upperBound-1.0/30)
            target = min(target,last)
        }
        return target
    }

    private func updateMotionStill() {
        pausePlayback(); motionPlayAfterBuild = false
        motionFastRevision = UUID()
        guard !previewLoading, previewError == nil else { return }
        cancelPreviewStill(clear:false)
        requestMotionFastFrame()
    }

    private func requestMotionFastFrame() {
        guard motionFastTask == nil,motionDraft != nil,!wantsPlayback,
              let item = player.currentItem,let composition = item.videoComposition else { return }
        let token = motionFastGeneration
        motionFastTask = Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(24))
            guard !Task.isCancelled,motionFastGeneration == token else { return }
            let revision = motionFastRevision
            defer {
                if motionFastGeneration == token {
                    motionFastTask = nil
                    if motionFastRevision != revision { requestMotionFastFrame() }
                }
            }
            let logical = playhead, time = motionDecodeTime(playhead,item:item)
            let canvas = motionCanvasOverrides, pip = motionPIPOverrides
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset:item.asset,
                    videoComposition:composition,time:time,canvasOverrides:canvas,pipOverrides:pip,motionPreviewTime:logical)
                guard !Task.isCancelled,motionFastGeneration == token,player.currentItem === item,
                      !wantsPlayback,abs(playhead-logical)<0.000001 else { return }
                let image = UIImage(cgImage:frame)
                previewStillImage = image; previewStillTime = logical; previewStillError = nil
            } catch {
                guard !Task.isCancelled,motionFastGeneration == token,motionFastRevision == revision else { return }
                previewStillError = error.localizedDescription
            }
        }
    }
    private func motionSeek(_ global: Double, select key: Double? = nil) {
        guard let draft = motionDraft, !motionPlayAfterBuild else { return }
        cancelMotionFastFrame()
        seek(to:min(draft.timelineRange.upperBound,max(draft.timelineRange.lowerBound,global)))
        motionSelectedTime = key
    }
    private func motionSelectKey(_ time: Double) {
        guard let draft = motionDraft else { return }
        motionSeek(draft.globalTime(time),select:time)
    }
    private func changeMotion(_ channel: VisualMotionChannel, point: CGPoint) {
        guard motionCanEdit,var draft = motionDraft else { return }
        let raw = draft.storageTime(playhead)
        let time = motionCurrentKey ?? draft.times.first(where:{abs($0-raw)<0.5/30*draft.rate}) ?? raw
        let initial = draft.tracks.value(at:draft.storageRange.lowerBound,fallback:draft.fallback)
        let initialPoint: CGPoint
        switch channel {
        case .position: initialPoint = initial.position
        case .scale: initialPoint = CGPoint(x:initial.scale,y:0)
        case .rotation: initialPoint = CGPoint(x:initial.rotation,y:0)
        case .opacity: initialPoint = CGPoint(x:initial.opacity,y:0)
        }
        draft.tracks.set(channel,time:time,point:point,anchor:draft.storageRange.lowerBound,initial:initialPoint)
        if channel == .position || channel == .scale { draft.panRange = nil }
        motionDraft = draft; motionSelectedTime = time; playhead = draft.globalTime(time)
        updateMotionStill()
    }
    private func addMotionKey(value: VisualMotionValue? = nil) {
        guard motionCanEdit,var draft = motionDraft else { return }
        let raw = draft.storageTime(playhead)
        let time = motionCurrentKey ?? draft.times.first(where:{abs($0-raw)<0.5/30*draft.rate}) ?? raw
        let current = draft.value(at:draft.globalTime(time))
        draft.tracks.add(at:time,value:value ?? current,anchor:time,fallback:current); draft.panRange = nil
        motionDraft = draft; motionSelectedTime = time; playhead = draft.globalTime(time)
        updateMotionStill(); UISelectionFeedbackGenerator().selectionChanged()
    }
    private func removeMotionKey() {
        guard motionCanEdit,var draft = motionDraft, let key = motionCurrentKey else { return }
        draft.tracks.remove(at:key); draft.panRange = nil
        motionDraft = draft; motionSelectedTime = nil; updateMotionStill()
        UISelectionFeedbackGenerator().selectionChanged()
    }
    private func moveMotionKey(_ global: Double) {
        guard motionCanEdit,var draft = motionDraft,let key = motionCurrentKey else { return }
        let time = draft.storageTime(global)
        guard draft.tracks.move(from:key,to:time,in:draft.storageRange) else { return }
        draft.panRange = nil
        motionDraft = draft; motionSeek(draft.globalTime(time),select:time)
    }
    private func setMotionEasing(_ id: String) {
        guard motionCanEdit,var draft = motionDraft,let key = motionCurrentKey else { return }
        draft.tracks.setEasing(id,at:key); draft.panRange = nil; motionDraft = draft; updateMotionStill()
    }
    private func resetMotion() {
        guard var draft = motionDraft else { return }
        draft.panRange = nil
        // 트림으로 숨겨진 키는 보존합니다.
        for channel in VisualMotionChannel.allCases {
            draft.tracks[channel] = draft.tracks[channel]?.filter { !draft.storageRange.contains($0.time) }
        }
        motionDraft = draft; motionSelectedTime = nil; updateMotionStill()
    }

    private var motionPresetAvailable: Bool {
        guard let draft = motionDraft, case .main = draft.target else { return false }
        return true
    }

    private func requestMotionPreset(_ preset: VisualMotionPreset) {
        guard motionCanEdit, let draft = motionDraft, motionPresetAvailable else { return }
        if draft.hasPositionScaleKeys {
            motionPendingPreset = preset
            motionPresetConfirm = true
        } else { applyMotionPreset(preset) }
    }

    private func applyMotionPreset(_ preset: VisualMotionPreset) {
        guard motionCanEdit, var draft = motionDraft else { return }
        guard draft.applyPreset(preset) else { return }
        motionDraft = draft
        motionSeek(draft.timelineRange.lowerBound,select:draft.storageRange.lowerBound)
        updateMotionStill()
    }

    private func toggleMotionPlayback() {
        if wantsPlayback {
            let stoppedAt = player.currentTime().seconds
            pausePlayback()
            if stoppedAt.isFinite && !isSeeking {
                playhead = min(project.duration,max(0,stoppedAt))
            }
            updateMotionStill(); return
        }
        guard motionDraft != nil,!previewLoading,previewError == nil,!motionPlayAfterBuild else { return }
        do { try configurePlaybackAudio() } catch { importError = error.localizedDescription; return }
        if playhead >= project.duration-0.02 { playhead = 0 }
        timelineViewportOffset = 0; motionSelectedTime = nil
        motionPlayAfterBuild = true
        // 재생 시에만 초안의 모든 프레임을 반영한 플레이어 합성을 준비합니다.
        refreshPreview()
    }

    private var motionPreviewGestureSurface: some View {
        GeometryReader { geo in
            if previewCanvas.width > 0,previewCanvas.height > 0 {
                let scale = min(geo.size.width/previewCanvas.width,geo.size.height/previewCanvas.height)
                let size = CGSize(width:previewCanvas.width*scale,height:previewCanvas.height*scale)
                ZStack {
                    Color.clear.contentShape(Rectangle())
                    RoundedRectangle(cornerRadius:2).strokeBorder(AppTheme.accent.opacity(0.9),lineWidth:1)
                        .allowsHitTesting(false)
                    if let draft = motionDraft {
                        motionTargetOutline(draft,size:size).allowsHitTesting(false)
                    }
                    if motionSnap.x { Rectangle().fill(.red).frame(width:1.5).allowsHitTesting(false) }
                    if motionSnap.y { Rectangle().fill(.red).frame(height:1.5).allowsHitTesting(false) }
                }.frame(width:size.width,height:size.height)
                .gesture(DragGesture(minimumDistance:3).onChanged { event in
                    guard motionCanEdit else { return }
                    if motionDragOrigin == nil {
                        motionDragOrigin = motionValue.position
                    }
                    guard let initial = motionDragOrigin else { return }
                    let limit = motionPositionRange
                    let raw = CGPoint(x:min(limit.upperBound,max(limit.lowerBound,initial.x+event.translation.width/size.width)),
                                      y:min(limit.upperBound,max(limit.lowerBound,initial.y+event.translation.height/size.height)))
                    let xThreshold: CGFloat = motionSnap.x ? 15 : 8
                    let yThreshold: CGFloat = motionSnap.y ? 15 : 8
                    motionSnap = CanvasCenterSnap.Axes(x:abs(raw.x-0.5)*size.width <= xThreshold,
                                                       y:abs(raw.y-0.5)*size.height <= yThreshold)
                    let point = CGPoint(x:motionSnap.x ? 0.5 : raw.x,y:motionSnap.y ? 0.5 : raw.y)
                    changeMotion(.position,point:point)
                }.onEnded { _ in motionDragOrigin = nil; motionSnap = .init() })
                .simultaneousGesture(MagnificationGesture().onChanged { factor in
                    guard motionCanEdit else { return }
                    if motionPinchBase == nil { motionPinchBase = motionValue.scale }
                    guard let base = motionPinchBase else { return }
                    let value = min(motionScaleRange.upperBound,max(motionScaleRange.lowerBound,base*factor))
                    changeMotion(.scale,point:CGPoint(x:value,y:0))
                }.onEnded { _ in motionPinchBase = nil })
                .position(x:geo.size.width/2,y:geo.size.height/2)
            }
        }
    }

    @ViewBuilder
    private func motionTargetOutline(_ draft: VisualMotionDraft,size: CGSize) -> some View {
        let value = motionValue
        switch draft.target {
        case .main(_):
            EmptyView()
        case .pip(let id):
            if let layer = motionPreviewProject.videoLayers?.first(where:{$0.id == id}),let source = pipSizes[id] {
                let fitted = layer.fittedSize(in:size,source:source)
                RoundedRectangle(cornerRadius:4).strokeBorder(AppTheme.accent,style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
                    .frame(width:fitted.width*layer.scale(at:playhead)/layer.safeScale,
                           height:fitted.height*layer.scale(at:playhead)/layer.safeScale)
                    .rotationEffect(.degrees(value.rotation)).position(x:value.position.x*size.width,y:value.position.y*size.height)
            }
        case .overlay(let id):
            if let item = motionPreviewProject.canvasOverlays.first(where:{$0.id == id}) {
                let layout = OverlayArtwork.layout(for:item,in:size)
                RoundedRectangle(cornerRadius:4).strokeBorder(AppTheme.accent,style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
                    .frame(width:layout.size.width*item.scale(at:playhead)/item.safeScale,
                           height:layout.size.height*item.scale(at:playhead)/item.safeScale)
                    .rotationEffect(.degrees(value.rotation)).position(x:value.position.x*size.width,y:value.position.y*size.height)
            }
        }
    }

    private var motionInlinePanel: some View {
        VStack(spacing:4) {
            HStack(spacing:5) {
                Image(systemName:"diamond.fill").font(.system(size:10)).foregroundStyle(AppTheme.accent)
                VStack(alignment:.leading,spacing:2) {
                    Text("자동 키 켜짐 · " + (motionDraft?.label ?? ""))
                        .font(.system(size:11,weight:.bold)).foregroundStyle(AppTheme.accent).lineLimit(1)
                    Text(!motionCursorInRange ? "선택한 클립 안으로 이동하세요" :
                         wantsPlayback ? "일시정지 후 편집" :
                         previewLoading ? "미리보기 준비 중…" :
                         (motionDraft?.times.count ?? 0) == 0 ? "마름모를 누르거나 화면을 움직이세요" :
                         "드래그·핀치로 키 자동 생성")
                        .font(.system(size:10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                }
                Spacer(minLength:2)
                EditorHeaderActionButton(.cancel, label: "키프레임 변경 취소") { finishMotionEditor(save:false) }
                EditorHeaderActionButton(.confirm, label: "키프레임 저장 및 자동 키 끄기") { finishMotionEditor(save:true) }
            }.buttonStyle(.plain).padding(.horizontal,12)
            HStack(spacing:4) {
                Button { navigateMotionKey(previous:true) } label: {
                    Image(systemName:"backward.end.fill").frame(width:36,height:34)
                }.disabled(!hasMotionKey(previous:true) || motionPlayAfterBuild).accessibilityLabel("이전 키프레임")
                Button { navigateMotionKey(previous:false) } label: {
                    Image(systemName:"forward.end.fill").frame(width:36,height:34)
                }.disabled(!hasMotionKey(previous:false) || motionPlayAfterBuild).accessibilityLabel("다음 키프레임")
                if motionCursorInRange {
                    Text(String(format:"%.0f%% · X %.0f Y %.0f",motionValue.scale*100,motionValue.position.x*100,motionValue.position.y*100))
                        .font(.system(size:10,design:.monospaced)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                }
                Spacer(minLength:0)
                if motionPresetAvailable {
                    Menu {
                        Section("클립 전체에 적용") {
                            ForEach(VisualMotionPreset.allCases,id:\.self) { preset in
                                Button(preset.title,systemImage:preset.icon) { requestMotionPreset(preset) }
                            }
                        }
                    } label: {
                        Label("프리셋",systemImage:"sparkles").font(.system(size:11,weight:.semibold)).frame(minHeight:34)
                    }.disabled(!motionCanEdit).accessibilityHint("선택한 클립 전체에 움직임을 적용합니다")
                }
                Button { motionDetailsOpen.toggle() } label: {
                    Image(systemName:motionDetailsOpen ? "chevron.down" : "slider.horizontal.3")
                        .font(.system(size:14,weight:.semibold)).frame(width:36,height:34)
                        .foregroundStyle(motionDetailsOpen ? AppTheme.accent : AppTheme.primaryText)
                }.accessibilityLabel(motionDetailsOpen ? "상세 설정 닫기" : "상세 설정 열기")
            }.buttonStyle(.plain).padding(.horizontal,10)
            if motionDetailsOpen {
                HStack(spacing:5) {
                    fxTabButton("변형",icon:"arrow.up.and.down.and.arrow.left.and.right",active:motionTab == "변형") { motionTab = "변형" }
                    fxTabButton("곡선",icon:"chart.line.uptrend.xyaxis",active:motionTab == "곡선") { motionTab = "곡선" }
                    fxTabButton("키 관리",icon:"diamond",active:motionTab == "키 관리") { motionTab = "키 관리" }
                }.padding(.horizontal,8)
                ScrollView {
                    if motionTab == "변형" { motionTransformControls.padding(10) }
                    else if motionTab == "곡선" { motionCurveControls.padding(10) }
                    else { motionManageControls.padding(10) }
                }.frame(height:135)
            }
        }.padding(.vertical,6).background(AppTheme.surface)
            .alert("기존 위치·크기 키프레임을 바꿀까요?",isPresented:$motionPresetConfirm) {
                Button("취소",role:.cancel) { motionPendingPreset = nil }
                Button("프리셋 적용",role:.destructive) {
                    guard let preset = motionPendingPreset else { return }
                    motionPendingPreset = nil
                    applyMotionPreset(preset)
                }
            } message: {
                Text("선택한 클립 전체의 위치와 크기만 바꿉니다. 회전·투명도와 다른 클립은 유지됩니다.")
            }
    }

    private func hasMotionKey(previous: Bool) -> Bool {
        guard let draft = motionDraft else { return false }
        let time = motionCurrentKey ?? (draft.origin+(playhead-draft.timelineStart)*draft.rate)
        return draft.times.contains { previous ? $0 < time-0.000001 : $0 > time+0.000001 }
    }
    private func navigateMotionKey(previous: Bool) {
        guard let draft = motionDraft else { return }
        let time = motionCurrentKey ?? (draft.origin+(playhead-draft.timelineStart)*draft.rate)
        let target = previous ? draft.times.last(where:{$0 < time-0.000001}) : draft.times.first(where:{$0 > time+0.000001})
        if let target { motionSelectKey(target) }
    }

    private var motionTransformControls: some View {
        let value = motionValue
        return VStack(spacing:10) {
            motionSlider("가로 위치",value:value.position.x,range:motionPositionRange,format:"%.0f%%",multiplier:100) {
                changeMotion(.position,point:CGPoint(x:$0,y:motionValue.position.y))
            }
            motionSlider("세로 위치",value:value.position.y,range:motionPositionRange,format:"%.0f%%",multiplier:100) {
                changeMotion(.position,point:CGPoint(x:motionValue.position.x,y:$0))
            }
            motionSlider("확대",value:value.scale,range:motionScaleRange,format:"%.0f%%",multiplier:100) {
                changeMotion(.scale,point:CGPoint(x:$0,y:0))
            }
            motionSlider("회전",value:value.rotation,range:-360...360,format:"%.0f°") {
                changeMotion(.rotation,point:CGPoint(x:$0,y:0))
            }
            motionSlider("투명도",value:value.opacity,range:0...1,format:"%.0f%%",multiplier:100) {
                changeMotion(.opacity,point:CGPoint(x:$0,y:0))
            }
            HStack {
                Button("중앙 정렬") { changeMotion(.position,point:CGPoint(x:0.5,y:0.5)) }
                Spacer()
                Button("현재 상태 복사") { motionCopiedValue = motionValue }
            }.font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent).disabled(!motionCanEdit)
        }
    }

    private func motionSlider(_ label: String,value: Double,range: ClosedRange<Double>,format: String,multiplier: Double = 1,
                              change: @escaping (Double)->Void) -> some View {
        VStack(spacing:2) {
            HStack {
                Text(label).font(.system(size:12,weight:.medium))
                Spacer()
                Text(String(format:format,value*multiplier)).font(.system(size:12,design:.monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value:Binding(get:{ min(range.upperBound,max(range.lowerBound,value)) },set:change),in:range)
                .tint(AppTheme.accent).disabled(!motionCanEdit).accessibilityLabel(label)
        }
    }

    private var motionCurveControls: some View {
        let choices = [("linear","선형"),("easeIn","가속"),("easeOut","감속"),("easeInOut","부드럽게"),("hold","유지")]
        return VStack(alignment:.leading,spacing:9) {
            Text(motionCurrentKey == nil ? "마름모를 선택해 주세요" : "선택한 키 → 다음 키").font(.system(size:13,weight:.bold))
            Text("이 키에서 다음 키로 이동하는 방식을 정합니다.").font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:90))],spacing:6) {
                ForEach(choices,id:\.0) { id,title in
                    let active = motionDraft.map { draft in
                        let points = VisualMotionChannel.allCases.compactMap { channel in
                            draft.tracks[channel]?.first { point in motionCurrentKey.map { abs(point.time-$0)<0.000001 } ?? false }
                        }
                        return !points.isEmpty && points.allSatisfy { ($0.easing ?? "linear") == id }
                    } ?? false
                    Button { setMotionEasing(id) } label: {
                        VStack(spacing:4) {
                            GeometryReader { geo in
                                Path { path in
                                    let w = geo.size.width,h = geo.size.height
                                    path.move(to:CGPoint(x:3,y:h-3))
                                    for step in 1...24 {
                                        let t = Double(step)/24
                                        let y = id == "easeIn" ? t*t : id == "easeOut" ? 1-(1-t)*(1-t) :
                                            id == "easeInOut" ? t*t*(3-2*t) : id == "hold" ? (step == 24 ? 1 : 0) : t
                                        path.addLine(to:CGPoint(x:3+(w-6)*t,y:h-3-(h-6)*y))
                                    }
                                }.stroke(active ? AppTheme.accent : AppTheme.secondaryText,style:StrokeStyle(lineWidth:2,lineCap:.round))
                            }.frame(height:35)
                            Text(title).font(.system(size:11,weight:.semibold))
                        }.padding(8).background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
                            .overlay { RoundedRectangle(cornerRadius:8).strokeBorder(active ? AppTheme.accent : AppTheme.line,lineWidth:active ? 2 : 1) }
                    }.buttonStyle(.plain).disabled(!motionCanEdit || motionCurrentKey == nil)
                }
            }
        }
    }

    private var motionManageControls: some View {
        VStack(alignment:.leading,spacing:12) {
            if let draft = motionDraft, let key = motionCurrentKey {
                let global = draft.globalTime(key)
                HStack {
                    Text("키프레임 위치").font(.system(size:13,weight:.bold))
                    Spacer()
                    Text(String(format:"%.2f초",global-draft.timelineStart)).font(.system(size:12,design:.monospaced))
                }
                HStack(spacing:6) {
                    ForEach([-0.5,-0.1,0.1,0.5],id:\.self) { delta in
                        Button(String(format:"%+.1f초",delta)) {
                            moveMotionKey(min(draft.timelineRange.upperBound,max(draft.timelineRange.lowerBound,global+delta)))
                        }.buttonStyle(.bordered).tint(AppTheme.accent)
                    }
                }
                Slider(value:Binding(get:{ global },set:{ moveMotionKey($0) }),in:draft.timelineRange)
                    .tint(AppTheme.accent)
            } else {
                Text("마름모를 탭하면 시간을 이동할 수 있어요.").font(.system(size:12)).foregroundStyle(AppTheme.secondaryText)
            }
            HStack {
                Button("복사",systemImage:"doc.on.doc") { motionCopiedValue = motionValue }.buttonStyle(.bordered)
                Button("붙여넣기",systemImage:"doc.on.clipboard") { if let value = motionCopiedValue { addMotionKey(value:value) } }
                    .buttonStyle(.bordered).disabled(motionCopiedValue == nil)
            }.tint(AppTheme.accent)
            Button("선택 범위 키프레임 초기화",systemImage:"arrow.counterclockwise") { motionResetConfirm = true }
                .font(.system(size:12,weight:.semibold)).foregroundStyle(.red)
                .confirmationDialog("선택 범위 키프레임을 초기화할까요?",isPresented:$motionResetConfirm,titleVisibility:.visible) {
                    Button("초기화",role:.destructive) { resetMotion() }
                    Button("취소",role:.cancel) {}
                }
        }.disabled(!motionCanEdit)
    }

    // MARK: - 화면 전환 스튜디오

    private var transitionIndex: Int? { transitionDraft?.index(in: project.clips) }
    private var transitionSelectedTiming: TransitionTiming? {
        guard let draft = transitionDraft, let index = transitionIndex else { return nil }
        return TransitionTiming.resolved(draft.applying(to: project.clips))[index]
    }
    private var transitionCut: Double {
        guard let index = transitionIndex else { return 0 }
        return project.clips.prefix(index+1).reduce(0) { $0+$1.duration }
    }
    private var transitionLimits: (before: Double, after: Double) {
        guard let index = transitionIndex else { return (0,0) }
        let left = project.clips[index], right = project.clips[index+1]
        if transitionDraft?.allBoundaries == true { return (left.duration,right.duration) }
        let timings = TransitionTiming.resolved(project.clips)
        let previous = index > 0 ? timings[index-1]?.after ?? 0 : 0
        let next = index+1 < timings.count ? timings[index+1]?.before ?? 0 : 0
        return (max(0,left.duration-previous),max(0,right.duration-next))
    }
    private var transitionReplayRange: ClosedRange<Double> {
        guard let index = transitionIndex else { return 0...max(0.001,project.duration) }
        let cut = transitionCut
        let timing = transitionSelectedTiming
        let lower = max(cut-project.clips[index].duration, cut-(timing?.before ?? 0)-0.35)
        let upper = min(cut+project.clips[index+1].duration, cut+(timing?.after ?? 0)+0.35)
        return lower...max(lower+0.001, upper)
    }

    private func beginTransitionEditor(leftID: UUID, rightID: UUID) {
        finishMotionEditor(save:true)
        guard transitionDraft == nil, !canvasMode, !overlayDraftMode, !audioMode, !audioBusy,
              effectDraft == nil, colorDraft == nil, !importing,
              let index = project.clips.firstIndex(where: { $0.id == leftID }),
              index+1 < project.clips.count, project.clips[index+1].id == rightID else { return }
        pausePlayback()
        transitionReturnPosition = (playhead,timelineViewportOffset)
        let existing = TransitionTiming.resolved(project.clips)[index]
        transitionDraft = TransitionEditDraft(left: project.clips[index], right: project.clips[index+1], existing: existing)
        let boundary = leftID.uuidString + ":" + rightID.uuidString
        transitionBrowseBoundary = boundary
        transitionTab = existing == nil ? "전환" : (browseMemory.transitionTabs[boundary] ?? "전환")
        transitionSearchFocused = false
        showTransitionFrame()
        refreshPreview()
    }

    private func finishTransitionEditor(save: Bool) {
        guard let draft = transitionDraft else { return }
        if save {
            guard draft.index(in: project.clips) != nil else { return }
            let updated = draft.applying(to: project.clips)
            if updated != project.clips { pushUndo(); project.clips = updated; persist() }
        }
        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
        if let boundary = transitionBrowseBoundary { browseMemory.transitionTabs[boundary] = transitionTab }
        transitionBrowseBoundary = nil
        pausePlayback(); transitionDraft = nil; transitionSearchFocused = false
        if let position = transitionReturnPosition {
            playhead = min(project.duration,max(0,position.time)); timelineViewportOffset = position.offset
        }
        transitionReturnPosition = nil
        refreshPreview()
    }

    private func showTransitionFrame() {
        let timing = transitionSelectedTiming
        let cut = transitionCut
        // 검정/흰색 페이드의 정확한 중앙만 멈춰 보이지 않도록 전환이 진행 중인 시점으로 이동합니다.
        if let timing, timing.before > 0.001 { playhead = max(0,cut-timing.before*0.45) }
        else if let timing, timing.after > 0.001 { playhead = min(project.duration,cut+timing.after*0.45) }
        else { playhead = min(project.duration,max(0,cut-0.04)) }
    }

    private func scheduleTransitionPreview(immediate: Bool = false) {
        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
        pausePlayback()
        showTransitionFrame()
        if immediate { refreshPreview(); return }
        transitionRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, transitionDraft != nil else { return }
            transitionRefreshTask = nil
            refreshPreview()
        }
    }

    private func chooseTransition(_ kind: String?) {
        guard var draft = transitionDraft else { return }
        transitionSearchFocused = false
        draft.kind = kind
        if kind != nil {
            let limits = transitionLimits
            draft.before = min(limits.before, max(0,draft.before))
            draft.after = min(limits.after, max(0,draft.after))
            if draft.before+draft.after <= 0.001 {
                draft.before = min(0.3,limits.before); draft.after = min(0.3,limits.after)
            }
        }
        transitionDraft = draft; scheduleTransitionPreview(immediate: true)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func setTransitionTime(before: Double? = nil, after: Double? = nil, immediate: Bool = false) {
        guard var draft = transitionDraft, draft.kind != nil else { return }
        let limits = transitionLimits
        if let before { draft.before = TransitionTiming.safe(before, maximum: limits.before) }
        if let after { draft.after = TransitionTiming.safe(after, maximum: limits.after) }
        transitionDraft = draft; scheduleTransitionPreview(immediate: immediate)
    }

    private func setTransitionTotal(_ seconds: Double, immediate: Bool = false) {
        let limits = transitionLimits
        let target = min(limits.before+limits.after,max(0,seconds))
        var before = min(limits.before,target/2), after = min(limits.after,target/2)
        before += min(limits.before-before,max(0,target-before-after))
        after += min(limits.after-after,max(0,target-before-after))
        setTransitionTime(before: before, after: after, immediate: immediate)
    }

    private func toggleTransitionScope() {
        guard var draft = transitionDraft else { return }
        draft.allBoundaries.toggle(); transitionDraft = draft
        if draft.kind != nil {
            let limits = transitionLimits
            draft.before = min(limits.before,draft.before); draft.after = min(limits.after,draft.after)
            transitionDraft = draft
        }
        scheduleTransitionPreview(immediate: true)
    }

    private func playTransitionPreview() {
        if wantsPlayback { pausePlayback(); return }
        guard transitionDraft != nil, !previewLoading, previewError == nil, transitionRefreshTask == nil,
              player.currentItem != nil else { return }
        let range = transitionReplayRange
        playhead = range.lowerBound
        transitionPlaybackRange = range
        wantsPlayback = true
        seekPreview(playAfter: true)
    }

    private func transitionPanelFraction(landscape: Bool, available: CGFloat) -> CGFloat {
        let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
        return StickerPanelLayout.fraction(stored.isFinite ? stored : 0.65, available: available,
                                          landscape: landscape, translation: transitionResizeTranslation)
    }
    private func saveTransitionFraction(_ fraction: CGFloat, landscape: Bool) {
        if landscape { transitionLandscapeFraction = Double(fraction) }
        else { transitionPortraitFraction = Double(fraction) }
    }
    private func transitionResizeHandle(landscape: Bool, available: CGFloat) -> some View {
        Capsule().fill(AppTheme.secondaryText.opacity(0.8))
            .frame(width: landscape ? 4 : 36,height: landscape ? 36 : 4)
            .frame(maxWidth: landscape ? 24 : .infinity,maxHeight: landscape ? .infinity : 24)
            .background(AppTheme.surface).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3,coordinateSpace: .global)
                .updating($transitionResizeTranslation) { value,state,transaction in
                    transaction.animation = nil
                    state = landscape ? value.translation.width : value.translation.height
                }.onEnded { value in
                    let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
                    let movement = landscape ? value.translation.width : value.translation.height
                    saveTransitionFraction(StickerPanelLayout.fraction(stored, available: available,
                                                landscape: landscape, translation: movement), landscape: landscape)
                })
            .onTapGesture(count: 2) { saveTransitionFraction(0.65,landscape: landscape) }
            .accessibilityLabel("화면 전환 편집 패널 크기")
            .accessibilityHint("드래그하여 조절, 두 번 탭하여 기본 크기로 복원")
            .accessibilityAdjustableAction { direction in
                let movement: CGFloat
                switch direction {
                case .increment: movement = -available * 0.05
                case .decrement: movement = available * 0.05
                @unknown default: return
                }
                let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
                saveTransitionFraction(StickerPanelLayout.fraction(stored,available: available,
                    landscape: landscape,translation: movement), landscape: landscape)
            }
    }

    @ViewBuilder
    private func transitionEditorLayout(size: CGSize) -> some View {
        let landscape = size.width > size.height
        let available = max(1,(landscape ? size.width : size.height)-24)
        let panel = available * transitionPanelFraction(landscape: landscape,available: available)
        if landscape {
            HStack(spacing: 0) {
                AnyView(transitionVideoPreview).frame(width: available-panel).frame(maxHeight: .infinity)
                transitionResizeHandle(landscape: true,available: available).frame(width: 24)
                AnyView(transitionEditorPanel).frame(width: panel).frame(maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                AnyView(transitionVideoPreview).frame(height: available-panel).frame(maxWidth: .infinity)
                transitionResizeHandle(landscape: false,available: available).frame(height: 24)
                AnyView(transitionEditorPanel).frame(height: panel).frame(maxWidth: .infinity)
            }
        }
    }

    private var transitionVideoPreview: some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity,maxHeight: .infinity)
            transitionTransport
        }
    }

    private var transitionTransport: some View {
        let range = transitionReplayRange
        return VStack(spacing: 1) {
            HStack(spacing: 6) {
                Text(playhead.timeLabel).font(.system(size: 11,weight: .bold,design: .monospaced))
                Spacer(minLength: 2)
                Button { playTransitionPreview() } label: {
                    Label(wantsPlayback ? "일시정지" : "전환 재생",systemImage: wantsPlayback ? "pause.fill" : "play.fill")
                        .font(.system(size: 12,weight: .bold)).padding(.horizontal,10).frame(height: 32)
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent,in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).disabled(previewLoading || previewError != nil || transitionRefreshTask != nil)
                Spacer(minLength: 2)
                Image(systemName: "repeat").font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            }
            Slider(value: Binding(get: { min(range.upperBound,max(range.lowerBound,playhead)) },
                                  set: { seek(to: $0) }), in: range)
                .tint(AppTheme.accent).frame(height: 20).accessibilityLabel("전환 미리보기 재생 위치")
        }.padding(.horizontal,10).padding(.vertical,4).background(AppTheme.surface)
    }

    private var transitionEditorPanel: some View {
        VStack(spacing: 0) {
            transitionHeader
            HStack(spacing: 5) {
                fxTabButton("전환",icon: "arrow.left.arrow.right",active: transitionTab == "전환") {
                    transitionTab = "전환"
                }
                fxTabButton("길이",icon: "clock",active: transitionTab == "길이") {
                    transitionSearchFocused = false; transitionTab = "길이"
                }
            }.padding(.horizontal,8).padding(.vertical,3)
            if transitionTab == "전환" { transitionBrowser }
            else {
                ScrollView { transitionDurationContent.padding(10) }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "transition.duration"))
                    .frame(maxHeight: .infinity)
            }
            Divider()
            transitionFooter
        }.frame(maxWidth: .infinity,maxHeight: .infinity).background(AppTheme.background)
    }

    private var transitionHeader: some View {
        HStack(spacing: 6) {
            EditorHeaderActionButton(.cancel, label: "화면 전환 취소") { finishTransitionEditor(save: false) }
            VStack(alignment: .leading,spacing: 2) {
                Text("화면 전환").font(.system(size: 15,weight: .bold))
                if let index = transitionIndex {
                    Text("클립 \(index+1) → \(index+2)").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
            }
            Spacer(minLength: 0)
            EditorHeaderActionButton(.confirm, label: "화면 전환 적용 완료") { finishTransitionEditor(save: true) }
        }.buttonStyle(.plain).padding(.horizontal,8).background(AppTheme.surface)
    }

    private var transitionFavorites: Set<String> { Set(transitionFavoriteIDs.split(separator: ",").map(String.init)) }
    private func toggleTransitionFavorite(_ id: String) {
        var favorites = transitionFavorites
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        transitionFavoriteIDs = favorites.sorted().joined(separator: ",")
    }
    private func resetTransitionSearch() {
        transitionSearchFocused = false; browseMemory.transition.searchVisible = false; browseMemory.transition.query = ""
    }

    private var transitionCategoryBar: some View {
        HStack(spacing: 5) {
            if browseMemory.transition.searchVisible {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    TextField("\(TransitionCatalog.entries.count)개 전환 검색",text: $browseMemory.transition.query)
                        .font(.system(size:12)).focused($transitionSearchFocused).submitLabel(.search)
                        .onSubmit { transitionSearchFocused = false }
                    if !browseMemory.transition.query.isEmpty {
                        Button { browseMemory.transition.query = "" } label: { Image(systemName:"xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("검색어 지우기")
                    }
                }.padding(.horizontal,8).frame(height:34)
                    .foregroundStyle(AppTheme.secondaryText).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:8))
                Button("닫기") { resetTransitionSearch() }
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent).buttonStyle(.plain)
            } else {
                ScrollView(.horizontal,showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(TransitionCatalog.categories,id: \.self) { category in
                            Button { browseMemory.transition.category = category } label: {
                                Text(category).font(.system(size:12,weight:.medium)).padding(.horizontal,10).frame(height:30)
                                    .foregroundStyle(browseMemory.transition.category == category ? AppTheme.accentForeground : AppTheme.secondaryText)
                                    .background(browseMemory.transition.category == category ? AppTheme.accent : AppTheme.elevated,in: Capsule())
                                    .frame(minHeight:36)
                            }.buttonStyle(.plain).id(category)
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "transition.categories"), anchor: .leading)
                Button {
                    browseMemory.transition.searchVisible = true; transitionSearchFocused = true
                } label: {
                    Image(systemName:"magnifyingglass").font(.system(size:15,weight:.semibold))
                        .frame(width:36,height:34).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:8))
                }.buttonStyle(.plain).accessibilityLabel("전환 검색")
            }
            Button { transitionSampleAutoplay.toggle() } label: {
                Image(systemName: transitionSampleAutoplay ? "play.rectangle.fill" : "pause.rectangle")
                    .font(.system(size:15)).foregroundStyle(transitionSampleAutoplay ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(width:32,height:34)
            }.buttonStyle(.plain).accessibilityLabel("샘플 자동 재생")
        }.padding(.horizontal,8)
    }

    private var transitionBrowser: some View {
        let entries = TransitionCatalog.filtered(category: browseMemory.transition.category, search: browseMemory.transition.query, favorites: transitionFavorites)
        return VStack(spacing: 2) {
            transitionCategoryBar
            GeometryReader { geo in
                ScrollView {
                    LazyVStack(spacing: 5) {
                        if browseMemory.transition.query.isEmpty {
                            Button { chooseTransition(nil) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "circle.slash").font(.system(size: 19)).frame(width:42,height:40)
                                    Text("전환 없음").font(.system(size:13,weight:.semibold))
                                    Spacer()
                                    if transitionDraft?.kind == nil { Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                                }.padding(.horizontal,8).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:9))
                            }.buttonStyle(.plain).id("transition.none")
                        }
                        ForEach(entries) { entry in transitionRow(entry,viewportHeight: geo.size.height).id(entry.id) }
                        if entries.isEmpty {
                            Text("전환이 없어요. 다른 카테고리나 검색어를 선택하세요.")
                                .font(.system(size:12)).foregroundStyle(AppTheme.secondaryText).padding(20)
                        }
                    }.scrollTargetLayout().padding(.horizontal,8).padding(.vertical,5)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "transition.list", category: browseMemory.transition.category, search: browseMemory.transition.query),
                                        validIDs: (browseMemory.transition.query.isEmpty ? ["transition.none"] : []) + entries.map(\.id))
                    .coordinateSpace(name:TransitionSampleThumbnail.viewport).scrollDismissesKeyboard(.interactively)
            }
        }.frame(maxHeight:.infinity)
    }

    private func transitionRow(_ entry: TransitionCatalog.Entry, viewportHeight: CGFloat) -> some View {
        let selected = transitionDraft?.kind == entry.id
        return HStack(spacing: 6) {
            Button { chooseTransition(entry.id) } label: {
                HStack(spacing: 9) {
                    TransitionSampleThumbnail(entry:entry,viewportHeight:viewportHeight,
                        autoplay:transitionSampleAutoplay && !wantsPlayback && !previewLoading)
                    VStack(alignment:.leading,spacing:4) {
                        Text(entry.title).font(.system(size:13,weight:selected ? .bold : .semibold)).lineLimit(1)
                            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                        Text(entry.detail).font(.system(size:10)).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
                    }
                    Spacer(minLength:0)
                    if selected { Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            Button { toggleTransitionFavorite(entry.id) } label: {
                Image(systemName:transitionFavorites.contains(entry.id) ? "heart.fill" : "heart")
                    .foregroundStyle(transitionFavorites.contains(entry.id) ? .pink : AppTheme.secondaryText)
                    .font(.system(size:14,weight:.semibold)).frame(width:34,height:40)
            }.buttonStyle(.plain).accessibilityLabel("전환 즐겨찾기")
        }.padding(5).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:10))
            .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(selected ? AppTheme.accent : AppTheme.line,lineWidth:selected ? 2 : 1) }
    }

    private var transitionDurationContent: some View {
        VStack(alignment:.leading,spacing:9) {
            if let draft = transitionDraft, draft.kind != nil {
                let timing = transitionSelectedTiming
                let before = timing?.before ?? 0, after = timing?.after ?? 0
                let limits = transitionLimits
                HStack {
                    Text("전환 길이").font(.system(size:13,weight:.bold))
                    Spacer()
                    Text(String(format:"%.2f초",before+after)).font(.system(size:13,weight:.bold,design:.monospaced)).foregroundStyle(AppTheme.accent)
                }
                transitionRangeDiagram(before:before,after:after).id("range")
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:5) {
                        ForEach([0.2,0.5,1.0,1.5,2.0,3.0],id:\.self) { seconds in
                            Button { setTransitionTotal(seconds,immediate:true) } label: {
                                Text(String(format:"%.1f초",seconds)).font(.system(size:12,weight:.medium))
                                    .padding(.horizontal,9).frame(height:32)
                                    .foregroundStyle(abs(before+after-seconds)<0.04 ? AppTheme.accentForeground : AppTheme.secondaryText)
                                    .background(abs(before+after-seconds)<0.04 ? AppTheme.accent : AppTheme.elevated,in:Capsule())
                            }.buttonStyle(.plain).id(String(seconds))
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "transition.presets"), anchor: .leading).id("presets")
                Slider(value:Binding(get:{ min(limits.before+limits.after,max(0, (transitionDraft?.before ?? 0)+(transitionDraft?.after ?? 0))) },
                    set:{ setTransitionTotal($0) }),in:0...max(0.001,limits.before+limits.after),
                    onEditingChanged:{ if !$0 { scheduleTransitionPreview(immediate:true) } })
                    .tint(AppTheme.accent).accessibilityLabel("전체 전환 길이").id("duration")
                Divider()
                Text("경계 앞·뒤 미세 조정").font(.system(size:13,weight:.semibold))
                transitionSideSlider("앞 클립",value:before,limit:limits.before,isBefore:true).id("before")
                transitionSideSlider("뒤 클립",value:after,limit:limits.after,isBefore:false).id("after")
                if abs(before-draft.before)>0.001 || abs(after-draft.after)>0.001 {
                    Text("인접 전환과 겹치지 않도록 실제 적용 길이를 자동으로 조절했어요.")
                        .font(.system(size:11)).foregroundStyle(AppTheme.accent)
                }
                Text("영상 길이와 오디오 위치는 그대로 유지됩니다. 상대 클립은 잘라낸 영상이 노출되지 않도록 경계 프레임을 사용합니다.")
                    .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
            } else {
                VStack(spacing:8) {
                    Image(systemName:"clock").font(.system(size:26)).foregroundStyle(AppTheme.secondaryText)
                    Text("먼저 전환을 선택하세요.").font(.system(size:13,weight:.semibold))
                    Button("전환 선택") { transitionTab = "전환" }.font(.system(size:12)).buttonStyle(.bordered).tint(AppTheme.accent)
                }.frame(maxWidth:.infinity).padding(20)
            }
        }.scrollTargetLayout()
    }

    private func transitionSideSlider(_ title: String, value: Double, limit: Double, isBefore: Bool) -> some View {
        VStack(spacing:2) {
            HStack {
                Text(title).font(.system(size:12,weight:.medium)); Spacer()
                Text(String(format:"%.2f초",value)).font(.system(size:12,design:.monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value:Binding(get:{ min(limit,max(0,isBefore ? (transitionDraft?.before ?? 0) : (transitionDraft?.after ?? 0))) },
                set:{ if isBefore { setTransitionTime(before:$0) } else { setTransitionTime(after:$0) } }),
                in:0...max(0.001,limit),onEditingChanged:{ if !$0 { scheduleTransitionPreview(immediate:true) } })
                .tint(AppTheme.accent).disabled(limit<=0.001).accessibilityLabel(title+" 전환 길이")
        }
    }

    private func transitionRangeDiagram(before: Double, after: Double) -> some View {
        let total = max(0.001,before+after)
        return VStack(spacing:5) {
            HStack {
                Text((transitionCut-before).timeLabel)
                Spacer()
                Text("경계 "+transitionCut.timeLabel)
                Spacer()
                Text((transitionCut+after).timeLabel)
            }.font(.system(size:10,design:.monospaced)).foregroundStyle(AppTheme.secondaryText)
            GeometryReader { geo in
                let split = geo.size.width * CGFloat(before/total)
                ZStack(alignment:.leading) {
                    HStack(spacing:0) {
                        Rectangle().fill(AppTheme.video.opacity(0.65)).frame(width:split)
                        Rectangle().fill(AppTheme.accent.opacity(0.65))
                    }
                    Rectangle().fill(.white).frame(width:2).position(x:split,y:geo.size.height/2)
                }.clipShape(RoundedRectangle(cornerRadius:7))
                    .overlay {
                        HStack { Text("앞 클립"); Spacer(); Text("뒤 클립") }
                            .font(.system(size:10,weight:.semibold)).foregroundStyle(.white).padding(.horizontal,8)
                    }
            }.frame(height:32)
        }
    }

    private var transitionFooter: some View {
        HStack(spacing:8) {
            Button {
                transitionSearchFocused = false; transitionTab = "길이"
            } label: {
                Label(transitionSelectedTiming.map { String(format:"%.2f초",$0.duration) } ?? "전환 없음",
                      systemImage:"clock").font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent)
            }.buttonStyle(.plain)
            Spacer(minLength:0)
            AllClipsScopeButton(isOn: transitionDraft?.allBoundaries == true, title: "전체 전환") {
                toggleTransitionScope()
            }.disabled(project.clips.count <= 2)
        }.padding(.horizontal,10).frame(minHeight:44).background(AppTheme.surface)
    }

    // MARK: - 영상 효과 스튜디오

    private var fxCategories: [String] { VideoEffectCatalog.categories }

    private var visibleEffectKinds: [String] {
        VideoEffectCatalog.entries(in: browseMemory.effect.searchVisible ? "전체" : browseMemory.effect.category,
                                   search: browseMemory.effect.searchVisible ? browseMemory.effect.query : "").map(\.id)
    }

    private func fxIcon(_ kind: String) -> String {
        guard let icon = VideoEffectCatalog.byID[kind]?.icon, UIImage(systemName: icon) != nil else { return "sparkles" }
        return icon
    }

    private func fxTint(_ kind: String) -> Color {
        switch VideoEffectCatalog.byID[kind]?.category {
        case .motion: return Color(red: 0.37, green: 0.64, blue: 1)
        case .film: return Color(red: 0.96, green: 0.63, blue: 0.40)
        case .light: return Color(red: 0.98, green: 0.77, blue: 0.39)
        case .color: return Color(red: 0.94, green: 0.54, blue: 0.72)
        case .distortion: return Color(red: 0.69, green: 0.53, blue: 0.98)
        case .blur: return Color(red: 0.48, green: 0.81, blue: 0.86)
        case .digital: return Color(red: 0.38, green: 0.89, blue: 0.68)
        case .art: return Color(red: 0.98, green: 0.54, blue: 0.45)
        case .mirror: return Color(red: 0.51, green: 0.69, blue: 0.99)
        case .frame: return Color(red: 0.76, green: 0.83, blue: 0.52)
        case nil: return AppTheme.accent
        }
    }

    private func resetEffectSearch() {
        effectSearchFocused = false
        browseMemory.effect.searchVisible = false
        browseMemory.effect.query = ""
    }

    private func beginEffectMode() {
        guard !overlayDraftMode, !canvasMode, !audioMode, !audioBusy, !importing, effectDraft == nil, colorDraft == nil else { return }
        let atPlayhead = project.clips.first { playhead >= clipStart($0) && playhead < clipStart($0) + $0.duration }
        guard let clip = (selectedTrack == nil ? selectedClip : atPlayhead) ?? atPlayhead ?? selectedClip ?? project.clips.last,
              clip.duration > 0 else { return }
        pausePlayback()
        effectReturnPosition = (playhead, timelineViewportOffset)
        selectMainTimelineClip(clip)
        activeTool = "효과"
        let draft = VideoEffectDraft(clip: clip)
        effectDraft = draft
        effectSelectedID = browseMemory.appliedEffectSelection[clip.id].flatMap { id in draft.effect(id) == nil ? nil : id } ?? draft.effects.first?.id
        effectSearchFocused = false
        effectAppliedTab = !draft.effects.isEmpty && (browseMemory.effectAppliedTabs[clip.id] ?? true)
        effectBrowseID = effectAppliedTab ? nil : effectSelectedID
        let start = clipStart(clip)
        if playhead < start || playhead >= start + clip.duration {
            playhead = start + min(0.1, clip.duration / 2)
        }
        moveEffectPreviewIntoRange()
        seek(to: playhead)
    }

    private func finishEffectMode(keep: Bool) {
        guard let draft = effectDraft else { return }
        effectRefreshTask?.cancel()
        effectRefreshTask = nil
        pausePlayback()
        if keep, draft.hasChanges {
            guard let index = project.clips.firstIndex(where: { $0.id == draft.original.id }),
                  project.clips[index] == draft.original else {
                effectEditError = "편집 중 원본 클립이 변경되었습니다. 취소 후 다시 열어주세요."
                return
            }
            let updated = draft.applying(to: project.clips)
            if updated != project.clips {
                let feedback = EditorOperationFeedback.effectChange(before: project.clips, after: updated)
                pushUndo(); project.clips = updated; persist()
                if let feedback { showEditorSnackbar(feedback.appliedMessage, icon: "checkmark.circle.fill") }
            }
        }
        browseMemory.effectAppliedTabs[draft.original.id] = effectAppliedTab
        if let id = effectSelectedID, (keep ? draft.effect(id) != nil : draft.original.allEffects.contains(where: { $0.id == id })) {
            browseMemory.appliedEffectSelection[draft.original.id] = id
        }
        effectSearchFocused = false
        effectDraft = nil
        effectSelectedID = nil
        effectBrowseID = nil
        if let position = effectReturnPosition {
            playhead = min(project.duration, max(0, position.time))
            timelineViewportOffset = position.offset
        }
        effectReturnPosition = nil
        returnFromMainClipGlobalTool()
        refreshPreview()
    }

    // 슬라이더는 초안만 변경하고, 빠른 연속 입력을 한 번의 미리보기 재구성으로 묶습니다.
    private func scheduleEffectPreview(immediate: Bool = false) {
        effectRefreshTask?.cancel()
        guard effectDraft != nil else { return }
        pausePlayback()
        if immediate {
            refreshPreview()
            return
        }
        effectRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, effectDraft != nil else { return }
            refreshPreview()
        }
    }

    private func moveEffectPreviewIntoRange() {
        guard let draft = effectDraft, let id = effectSelectedID, let effect = draft.effect(id),
              effect.end > effect.start else { return }
        let clipOffset = clipStart(draft.original)
        let local = playhead - clipOffset
        if local < effect.start || local >= effect.end {
            playhead = clipOffset + effect.start + min(0.12, (effect.end - effect.start) / 2)
            timelineViewportOffset = 0
        }
    }

    private func chooseEffect(_ kind: String) {
        guard var draft = effectDraft else { return }
        effectSearchFocused = false
        if let browsing = effectBrowseID, draft.effect(browsing)?.kind == kind {
            moveEffectPreviewIntoRange()
            seek(to: playhead)
            return
        }
        let id = draft.choose(kind, replacing: effectBrowseID)
        effectDraft = draft
        effectBrowseID = id
        effectSelectedID = id
        UISelectionFeedbackGenerator().selectionChanged()
        moveEffectPreviewIntoRange()
        scheduleEffectPreview(immediate: true)
    }

    private func showAppliedEffects() {
        effectSearchFocused = false
        if let draft = effectDraft {
            effectSelectedID = effectBrowseID.flatMap { draft.effect($0)?.id }
                ?? effectSelectedID.flatMap { draft.effect($0)?.id } ?? draft.effects.first?.id
        }
        effectAppliedTab = true
    }

    private func returnToEffectBrowser() {
        // 조절 중이던 효과를 그대로 선택합니다. 새 효과 추가는 + 버튼만 담당합니다.
        effectBrowseID = EditorBrowseMemory.validEffectSelection(selected: effectSelectedID, browsing: effectBrowseID,
                                                                 available: effectDraft?.effects.map(\.id) ?? [])
        effectSelectedID = effectBrowseID
        effectSearchFocused = false
        effectAppliedTab = false
    }

    private func beginAdditionalEffect() {
        effectBrowseID = nil
        effectSelectedID = nil
        effectAppliedTab = false
    }

    private func selectAppliedEffect(_ id: UUID) {
        guard effectDraft?.effect(id) != nil else { return }
        effectSelectedID = id
        effectBrowseID = nil
        moveEffectPreviewIntoRange()
        // 변경 없이 다른 효과를 선택할 때는 현재 초안 미리보기를 그대로 사용합니다.
        seek(to: playhead)
    }

    private func removeEffect(_ id: UUID) {
        guard var draft = effectDraft else { return }
        draft.remove(id)
        effectDraft = draft
        if effectBrowseID == id { effectBrowseID = nil }
        if effectSelectedID == id { effectSelectedID = draft.effects.last?.id }
        scheduleEffectPreview(immediate: true)
    }

    private func clearEffects() {
        guard var draft = effectDraft else { return }
        draft.removeAll()
        effectDraft = draft
        effectSelectedID = nil; effectBrowseID = nil
        scheduleEffectPreview(immediate: true)
    }

    private func effectPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let stored = landscape ? fxLandscapePanelFraction : fxPortraitPanelFraction
        return StickerPanelLayout.fraction(stored.isFinite ? stored : 0.65, available: available,
                                           landscape: landscape, translation: translation)
    }

    private func setEffectPanelFraction(_ fraction: CGFloat, landscape: Bool) {
        if landscape { fxLandscapePanelFraction = Double(fraction) }
        else { fxPortraitPanelFraction = Double(fraction) }
    }

    private func effectResizeHandle(landscape: Bool, available: CGFloat) -> some View {
        Capsule().fill(AppTheme.secondaryText.opacity(0.8))
            .frame(width: landscape ? 4 : 36, height: landscape ? 36 : 4)
            .frame(maxWidth: landscape ? 24 : .infinity, maxHeight: landscape ? .infinity : 24)
            .background(AppTheme.surface).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($fxResizeTranslation) { value, state, transaction in
                    transaction.animation = nil
                    state = landscape ? value.translation.width : value.translation.height
                }.onEnded { value in
                    let movement = landscape ? value.translation.width : value.translation.height
                    setEffectPanelFraction(effectPanelFraction(landscape: landscape, available: available,
                                                               translation: movement), landscape: landscape)
                })
            .onTapGesture(count: 2) { setEffectPanelFraction(0.65, landscape: landscape) }
            .accessibilityLabel(colorDraft != nil ? "필터 편집 패널 크기" : "효과 편집 패널 크기")
            .accessibilityHint("드래그하여 조절, 두 번 탭하여 기본 크기로 복원")
            .accessibilityAdjustableAction { direction in
                let movement: CGFloat
                switch direction {
                case .increment: movement = -available * 0.05
                case .decrement: movement = available * 0.05
                @unknown default: return
                }
                setEffectPanelFraction(effectPanelFraction(landscape: landscape, available: available,
                                                           translation: movement), landscape: landscape)
            }
    }

    private var effectVideoPreview: some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
            effectPreviewTransport
        }
    }

    private var effectPreviewTransport: some View {
        VStack(spacing: 1) {
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(playhead.timeLabel).font(.system(size: 12, weight: .bold, design: .monospaced))
                    Text("/ " + project.duration.timeLabel)
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                }.lineLimit(1)
                Spacer(minLength: 0)
                Button { seek(by: -1.0 / 30.0) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: 34, height: 34)
                }.accessibilityLabel("이전 프레임")
                Button { togglePlayback() } label: {
                    Image(systemName: wantsPlayback ? "pause.fill" : "play.fill")
                        .frame(width: 40, height: 34).foregroundStyle(AppTheme.accentForeground)
                        .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                }.disabled(previewLoading || previewError != nil || player.currentItem == nil || (canvasMode && canvasSettleTask != nil))
                    .accessibilityLabel(wantsPlayback ? "일시정지" : "재생")
                Button { seek(by: 1.0 / 30.0) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: 34, height: 34)
                }.accessibilityLabel("다음 프레임")
            }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
            Slider(value: Binding(get: { min(project.duration, max(0, playhead)) },
                                  set: { seek(to: $0) }),
                   in: 0...max(0.001, project.duration))
                .tint(AppTheme.accent).frame(height: 20).accessibilityLabel("미리보기 재생 위치")
        }.padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(AppTheme.primaryText).background(AppTheme.surface)
    }

    @ViewBuilder
    private func effectEditorLayout(size: CGSize) -> some View {
        let landscape = size.width > size.height
        let available = max(1, (landscape ? size.width : size.height) - 24)
        let fraction = effectPanelFraction(landscape: landscape, available: available, translation: fxResizeTranslation)
        let panel = available * fraction
        if landscape {
            HStack(spacing: 0) {
                AnyView(effectVideoPreview).frame(width: available - panel).frame(maxHeight: .infinity)
                effectResizeHandle(landscape: true, available: available).frame(width: 24)
                AnyView(visualEditorPanel).frame(width: panel).frame(maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                AnyView(effectVideoPreview).frame(height: available - panel).frame(maxWidth: .infinity)
                effectResizeHandle(landscape: false, available: available).frame(height: 24)
                AnyView(visualEditorPanel).frame(height: panel).frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var visualEditorPanel: some View {
        if colorDraft != nil { colorPanel } else { effectPanel }
    }

    private var effectModeHeader: some View {
        HStack(spacing: 6) {
            EditorHeaderActionButton(.cancel, label: "효과 편집 취소") { finishEffectMode(keep: false) }
            VStack(alignment: .leading, spacing: 3) {
                Text("영상 효과").font(.system(size: 16, weight: .bold))
                if let draft = effectDraft {
                    Text("선택 영상 · \(draft.duration.timeLabel)").font(.system(size: 11))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
            Spacer(minLength: 4)
            EditorHeaderActionButton(.confirm, label: "영상 효과 적용 완료") { finishEffectMode(keep: true) }
        }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).padding(.horizontal, 8)
    }

    private var effectPanel: some View {
        VStack(spacing: 0) {
            effectModeHeader
            Divider()
            HStack(spacing: 6) {
                fxTabButton("효과 찾기", icon: "sparkles", active: !effectAppliedTab) {
                    if effectAppliedTab { returnToEffectBrowser() }
                }
                fxTabButton("적용된 효과 \(effectDraft?.effects.count ?? 0)", icon: "square.stack", active: effectAppliedTab) {
                    showAppliedEffects()
                }
            }.padding(.horizontal, 12).padding(.vertical, 8)

            if effectAppliedTab {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            effectAppliedContent
                        }.padding(.horizontal, 12).padding(.bottom, 16)
                    }
                    .task(id: effectSelectedID) {
                        guard let id = effectSelectedID else { return }
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(id, anchor: .top)
                    }
                }
            } else {
                effectCategoryBar
                effectSampleHeader
                GeometryReader { viewport in
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(visibleEffectKinds, id: \.self) { kind in
                                if let entry = VideoEffectCatalog.byID[kind] {
                                    effectRow(entry, viewportHeight: viewport.size.height).id(kind)
                                }
                            }
                            if visibleEffectKinds.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass").font(.system(size: 25))
                                    Text("검색 결과가 없어요").font(.system(size: 13, weight: .semibold))
                                    Text("다른 효과 이름을 검색해 보세요.").font(.system(size: 11))
                                }.foregroundStyle(AppTheme.secondaryText)
                                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                            }
                        }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 7)
                    }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "effect.list", category: browseMemory.effect.searchVisible ? "search" : browseMemory.effect.category, search: browseMemory.effect.searchVisible ? browseMemory.effect.query : ""), validIDs: visibleEffectKinds)
                    .coordinateSpace(name: EffectSampleThumbnail.viewport)
                    .scrollDismissesKeyboard(.interactively)
                }
                effectBrowseFooter
            }
            Divider()
            HStack(spacing: 8) {
                Text(effectDraft?.allClips == true ? "모든 클립" : "현재 클립")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                AllClipsScopeButton(isOn: effectDraft?.allClips == true) {
                    guard var draft = effectDraft else { return }
                    draft.allClips.toggle(); effectDraft = draft
                    scheduleEffectPreview(immediate: true)
                }.disabled(project.clips.count <= 1)
            }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
        .alert("영상 효과", isPresented: Binding(get: { effectEditError != nil }, set: { if !$0 { effectEditError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(effectEditError ?? "") }
    }

    private func fxTabButton(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 12, weight: active ? .bold : .medium))
                .lineLimit(1).frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(active ? AppTheme.accent : AppTheme.secondaryText)
                .background(active ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var effectCategoryBar: some View {
        HStack(spacing: 6) {
            if browseMemory.effect.searchVisible {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13))
                    TextField("\(VideoEffectCatalog.entries.count)개 효과 검색", text: $browseMemory.effect.query)
                        .font(.system(size: 13))
                        .focused($effectSearchFocused)
                        .submitLabel(.search)
                        .onSubmit { effectSearchFocused = false }
                    if !browseMemory.effect.query.isEmpty {
                        Text("\(visibleEffectKinds.count)개").font(.system(size: 10, design: .monospaced))
                        Button { browseMemory.effect.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("검색어 지우기")
                    }
                }.padding(.horizontal, 10).frame(height: 34)
                    .foregroundStyle(AppTheme.secondaryText)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                Button("닫기") { resetEffectSearch() }
                    .font(.system(size: 12, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(fxCategories, id: \.self) { category in
                            Button { browseMemory.effect.category = category } label: {
                                Text(category == "전체" ? "전체 \(VideoEffectCatalog.entries.count)" : category)
                                    .font(.system(size: 12, weight: browseMemory.effect.category == category ? .semibold : .medium))
                                    .padding(.horizontal, 13).frame(minHeight: 34)
                                    .foregroundStyle(browseMemory.effect.category == category ? AppTheme.accentForeground : AppTheme.secondaryText)
                                    .background(browseMemory.effect.category == category ? AppTheme.accent : AppTheme.elevated, in: Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(browseMemory.effect.category == category ? .isSelected : []).id(category)
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "effect.categories"), anchor: .leading)
                Button {
                    browseMemory.effect.searchVisible = true
                    effectSearchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 34)
                        .foregroundStyle(AppTheme.primaryText)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).accessibilityLabel("영상 효과 검색")
            }
        }.padding(.horizontal, 12).padding(.bottom, 3)
    }

    private var effectSampleHeader: some View {
        HStack(spacing: 8) {
            Label("공통 샘플 · 강도 100%", systemImage: "film")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AppTheme.secondaryText)
            Spacer(minLength: 2)
            Button {
                fxSampleAutoplay.toggle()
            } label: {
                Label(fxSampleAutoplay ? "자동 재생" : "정지 미리보기",
                      systemImage: fxSampleAutoplay ? "pause.circle" : "play.circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(fxSampleAutoplay ? AppTheme.accent : AppTheme.secondaryText)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fxSampleAutoplay ? "샘플 자동 재생 끄기" : "샘플 자동 재생 켜기")
        }
        .padding(.horizontal, 14)
    }

    private func effectRow(_ entry: VideoEffectCatalog.Entry, viewportHeight: CGFloat) -> some View {
        let selected = effectBrowseID.flatMap { effectDraft?.effect($0)?.kind } == entry.id
        let tint = fxTint(entry.id)
        return Button { chooseEffect(entry.id) } label: {
            HStack(spacing: 10) {
                EffectSampleThumbnail(entry: entry, viewportHeight: viewportHeight,
                                      autoplay: fxSampleAutoplay,
                                      renderAllowed: !wantsPlayback && !previewLoading && previewStillTask == nil
                                          && scenePhase == .active && !showFullPreview,
                                      tint: tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                        .lineLimit(2)
                    Text(entry.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(entry.animated ? "움직이는 효과" : "정적 효과",
                          systemImage: entry.animated ? "play.circle" : "photo")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
                    .font(.system(size: selected ? 17 : 11, weight: .semibold))
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(width: 18)
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(
                    selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.title)
        .accessibilityHint(entry.detail + " 탭하면 편집 영상에 적용됩니다.")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var effectBrowseFooter: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let id = effectBrowseID, let entry = effectDraft?.effect(id) {
                HStack(spacing: 8) {
                    Image(systemName: fxIcon(entry.kind)).foregroundStyle(fxTint(entry.kind))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(effectTitle(entry.kind)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text("강도 \(Int((entry.intensity * 100).rounded()))% · \(entry.start.timeLabel)~\(entry.end.timeLabel)")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Button("조절", systemImage: "slider.horizontal.3") { showAppliedEffects() }
                        .font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                    Button { beginAdditionalEffect() } label: {
                        Image(systemName: "plus").font(.system(size: 14, weight: .bold)).frame(width: 34, height: 34)
                            .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).accessibilityLabel("다른 효과 추가")
                }
                Text("다른 효과를 탭하면 선택 중인 효과만 바뀝니다.")
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
            } else {
                Text("샘플을 탭하면 편집 중인 영상에 바로 적용됩니다.")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.surface)
    }

    @ViewBuilder
    private var effectAppliedContent: some View {
        if let draft = effectDraft {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("적용된 효과").font(.system(size: 13, weight: .bold))
                    Text("위에서부터 순서대로 합성됩니다.").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                Button { beginAdditionalEffect() } label: {
                    Label("효과 추가", systemImage: "plus").font(.system(size: 12, weight: .semibold))
                }.buttonStyle(.bordered).tint(AppTheme.accent)
            }
            if draft.effects.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "sparkles").font(.system(size: 28)).foregroundStyle(AppTheme.accent)
                    Text("아직 적용된 효과가 없어요").font(.system(size: 13, weight: .semibold))
                    Text("효과를 찾아 영상을 꾸며보세요.").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
            }
            ForEach(draft.effects) { entry in
                if let effect = draft.effect(entry.id) {
                    VStack(spacing: 8) {
                        effectAppliedRow(effect)
                        if effectSelectedID == effect.id { effectSettings(effect, duration: draft.duration) }
                    }.id(effect.id)
                }
            }
            fxFadeInToggle
            if !draft.effects.isEmpty {
                Button(role: .destructive) { clearEffects() } label: {
                    Label("모든 영상 효과 제거", systemImage: "trash").font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(.bordered)
            }
        }
    }

    private func effectAppliedRow(_ effect: ClipEffect) -> some View {
        let selected = effectSelectedID == effect.id
        return HStack(spacing: 8) {
            Button { selectAppliedEffect(effect.id) } label: {
                HStack(spacing: 9) {
                    Image(systemName: fxIcon(effect.kind)).foregroundStyle(fxTint(effect.kind))
                        .frame(width: 36, height: 36)
                        .background(fxTint(effect.kind).opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(effectTitle(effect.kind)).font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.primaryText)
                        Text("\(effect.start.timeLabel) ~ \(effect.end.timeLabel) · \(Int((effect.intensity * 100).rounded()))%")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: selected ? "chevron.up" : "chevron.down").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            Button(role: .destructive) { removeEffect(effect.id) } label: {
                Image(systemName: "trash").font(.system(size: 13, weight: .medium))
                    .frame(width: 40, height: 40)
            }.buttonStyle(.plain).foregroundStyle(.red).accessibilityLabel("\(effectTitle(effect.kind)) 효과 제거")
        }.padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5) }
    }

    private func effectSettings(_ effect: ClipEffect, duration: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("효과 설정").font(.system(size: 12, weight: .bold))
                Spacer()
                Button("종류 변경", systemImage: "arrow.triangle.2.circlepath") {
                    effectBrowseID = effect.id
                    effectSelectedID = effect.id
                    effectSearchFocused = false
                    effectAppliedTab = false
                }.font(.system(size: 11, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            fxSlider("강도", id: effect.id, parameter: .intensity, value: effect.intensity, range: 0...1)
            Divider()
            HStack {
                Text("적용 구간").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("전체 영상") {
                    guard var draft = effectDraft else { return }
                    draft.fullRange(effect.id)
                    effectDraft = draft
                    moveEffectPreviewIntoRange()
                    scheduleEffectPreview(immediate: true)
                }.font(.system(size: 11, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                let start = CGFloat(effect.start / max(0.001, duration))
                let length = CGFloat(max(0, effect.end - effect.start) / max(0.001, duration))
                ZStack(alignment: .leading) {
                    Capsule().fill(AppTheme.secondaryText.opacity(0.2))
                    Capsule().fill(AppTheme.accent.opacity(0.8)).frame(width: width * length)
                        .offset(x: width * start)
                }
            }.frame(height: 8).accessibilityHidden(true)
            fxSlider("시작", id: effect.id, parameter: .start, value: effect.start, range: 0...max(0.001, duration))
            fxSlider("종료", id: effect.id, parameter: .end, value: effect.end, range: 0...max(0.001, duration))
            Text("시간은 선택한 영상 클립의 시작점 기준입니다.")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.padding(12).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 11))
    }

    private func fxSlider(_ label: String, id: UUID, parameter: VideoEffectDraft.Parameter,
                          value: Double, range: ClosedRange<Double>) -> some View {
        let isIntensity = parameter == .intensity
        return VStack(spacing: 1) {
            HStack {
                Text(label).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(isIntensity ? "\(Int((value * 100).rounded()))%" : String(format: "%.2f초", value))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value: Binding(get: {
                guard let entry = effectDraft?.effect(id) else { return value }
                switch parameter {
                case .start: return entry.start
                case .end: return entry.end
                case .intensity: return entry.intensity
                }
            }, set: { newValue in
                guard var draft = effectDraft else { return }
                draft.set(parameter, value: newValue, id: id)
                effectDraft = draft
                moveEffectPreviewIntoRange()
                scheduleEffectPreview()
            }), in: range, onEditingChanged: { editing in
                if !editing { scheduleEffectPreview(immediate: true) }
            }).tint(AppTheme.accent).accessibilityLabel(label)
        }
    }

    private var fxFadeInToggle: some View {
        Toggle(isOn: Binding(get: { effectDraft?.fadeIn == true }, set: { enabled in
            guard var draft = effectDraft else { return }
            draft.fadeIn = enabled
            effectDraft = draft
            scheduleEffectPreview(immediate: true)
        })) {
            VStack(alignment: .leading, spacing: 3) {
                Text("클립 페이드 인").font(.system(size: 12, weight: .semibold))
                Text("영상과 연결된 원본 소리가 서서히 시작됩니다.").font(.system(size: 10))
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }.tint(AppTheme.accent).padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
    }

    private func effectTitle(_ id: String) -> String {
        VideoEffectCatalog.byID[id]?.title ?? id
    }

    private func beginTextMode(_ existing: CanvasOverlay?) {
        guard project.duration > 0, !overlayDraftMode, existing?.locked != true, existing?.hidden != true else { return }
        pausePlayback()
        textPreviousSelection = (activeTool, overlaySelection, selectedTrack, pipSelection)
        textModeOriginal = project.canvasOverlays
        textModeHistory = history
        textModeRedo = redoHistory
        let start = min(playhead, max(0, project.duration - 0.1))
        let item = existing ?? CanvasOverlay(text: "", x: 0.5, y: 0.5, visibleFrom: start, visibleUntil: min(project.duration, start + 3))
        if existing == nil { project.overlays = project.canvasOverlays + [item] }
        editingOverlay = item.id
        overlaySelection = item.id
        selectedTrack = .overlay(item.id)
        titleDraft = item.text ?? ""
        project.overlays = project.canvasOverlays
        activeTool = "텍스트"
        textTab = "입력"
        textColorTarget = "글자색"
        animationTab = browseMemory.textAnimationTab
        textAnimationPreviewTime = 0
        pipSelection = nil
        textMode = true
        let range = item.interval(duration: project.duration)
        if !range.contains(playhead) || playhead >= project.duration { seek(to: range.lowerBound) }
        textFocused = true
    }

    private func updateTextDraft(_ change: (inout CanvasOverlay) -> Void) {
        guard textMode else { return }
        updateOverlayDraft(change)
    }

    private func updateOverlayDraft(_ change: (inout CanvasOverlay) -> Void) {
        guard overlayDraftMode, let id = editingOverlay else { return }
        var overlays = project.canvasOverlays
        guard let index = overlays.firstIndex(where: { $0.id == id }) else { return }
        let previous = overlays[index]
        change(&overlays[index])
        guard overlays[index] != previous else { return }
        project.overlays = overlays
    }

    private func finishTextMode(save: Bool) {
        resetOverlayMove()
        textFocused = false
        let value = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !save || value.isEmpty {
            project.overlays = textModeOriginal
            history = textModeHistory
            redoHistory = textModeRedo
            if let previous = textPreviousSelection {
                activeTool = previous.tool; overlaySelection = previous.overlay
                selectedTrack = previous.track; pipSelection = previous.pip
            } else { overlaySelection = nil; selectedTrack = nil }
        } else {
            updateTextDraft { $0.text = value }
            let final = project.canvasOverlays
            project.overlays = textModeOriginal
            history = textModeHistory; redoHistory = textModeRedo
            if final != textModeOriginal { pushUndo() }
            project.overlays = final
        }
        textMode = false; editingOverlay = nil; textPreviousSelection = nil
        persist()
    }

    private func textModePanel(scrollOptions: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                EditorHeaderActionButton(.cancel, label: "텍스트 편집 취소") { finishTextMode(save: false) }
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text("텍스트 편집").font(.system(size: 15, weight: .semibold))
                    Text("실시간 미리보기").font(.system(size: 10))
                        .foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
                EditorHeaderActionButton(.confirm, label: "텍스트 편집 완료") { finishTextMode(save: true) }
            }.padding(.horizontal, 10).padding(.vertical, 4)
            Divider()
            // 기능 이름을 표시하고 취소·완료를 스크롤 영역 밖에 배치합니다.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach([("입력", "keyboard"), ("스타일", "textformat.alt"),
                             ("색상", "paintpalette"), ("글꼴", "textformat"),
                             ("정렬", "text.alignleft"), ("애니메이션", "circle.lefthalf.filled")], id: \.0) { tab, icon in
                        Button {
                            textTab = tab
                            textFocused = tab == "입력"
                            if tab == "애니메이션" { textAnimationPreviewTime = 0 }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: icon).font(.system(size: 19, weight: .medium))
                                Text(tab).font(.system(size: 10, weight: .medium)).lineLimit(1)
                            }
                            .frame(minWidth: 47, minHeight: 48)
                            .foregroundStyle(textTab == tab ? AppTheme.accent : AppTheme.secondaryText)
                            .background(textTab == tab ? AppTheme.accent.opacity(0.13) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                        }.accessibilityLabel(tab)
                            .accessibilityAddTraits(textTab == tab ? .isSelected : []).id(tab)
                    }
                }.scrollTargetLayout().padding(.horizontal, 10).padding(.vertical, 7)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.tabs"), anchor: .leading)
            Divider()
            if textTab == "입력" {
                TextField("여기에 입력", text: Binding(
                    get: { titleDraft },
                    set: { value in
                        titleDraft = value
                        updateTextDraft { $0.text = value }
                    }), axis: .vertical)
                    .lineLimit(1...3).focused($textFocused)
                    .padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                    .padding(12)
            } else if let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                if scrollOptions {
                    ScrollView(.vertical, showsIndicators: true) { textFormatOptions(item) }
                        .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.panel", category: textTab == "애니메이션" ? textTab + ":" + animationTab : textTab))
                } else {
                    textFormatOptions(item)
                }
            }
        }.buttonStyle(.plain)
            .foregroundStyle(AppTheme.primaryText)
            .background(AppTheme.surface)
        .sheet(isPresented: $showTextFontBrowser) {
            if textMode, let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                TextFontBrowser(choices: [.system] + importedTextFonts + ProjectFont.systemChoices, current: item,
                                onSelect: selectTextFont, search: $browseMemory.font.query, browseMemory: $browseMemory)
            }
        }
        .alert("사용자 지정 색상", isPresented: $showTextHexEditor) {
            TextField("RRGGBB", text: $textHexDraft)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("취소", role: .cancel) {}
            Button("적용") {
                if let hex = OverlayArtwork.normalizedHex(textHexDraft) {
                    applyTextColor(hex, background: textColorTarget == "배경색")
                }
            }.disabled(OverlayArtwork.normalizedHex(textHexDraft) == nil)
        } message: {
            Text("6자리 HEX 색상 코드를 입력하세요. 예: #FF6347")
        }
    }

    private func textOption<Content: View>(_ label: String, selected: Bool,
                                           action: @escaping () -> Void,
                                           @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                content()
                Text(label).font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10).frame(minWidth: 58, minHeight: 58)
            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
            .background(selected ? AppTheme.accent.opacity(0.12) : AppTheme.elevated,
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain).accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func textFormatOptions(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            if textTab == "스타일" {
                textStylePanel(item).id("style")
            } else if textTab == "색상" {
                textColorOptions(item).id("colors")
            } else if textTab == "글꼴" {
                textFontOptions(item).id("fonts")
            } else {
                if textTab == "애니메이션" {
                    HStack(spacing: 6) {
                        ForEach([("인", "등장"), ("아웃", "퇴장"), ("루프", "반복")], id: \.0) { value, label in
                            textSegment(label, selected: animationTab == value) {
                                animationTab = value
                                browseMemory.textAnimationTab = value
                                textAnimationPreviewTime = 0
                            }
                        }
                    }.padding(.horizontal, 12).padding(.top, 8).id("animation.tabs")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        switch textTab {
                        case "정렬": textAlignmentOptions(item)
                        case "애니메이션": textAnimationOptions(item)
                        default: EmptyView()
                        }
                    }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 5)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.options", category: textTab == "애니메이션" ? animationTab : textTab), anchor: .leading).id("options")
                if textTab == "애니메이션" {
                    textAnimationTiming(item).id("timing")
                    Button("저장 후 키프레임 편집",systemImage:"diamond") {
                        let id = item.id
                        finishTextMode(save:true)
                        beginMotionEditor(target:.overlay(id),details:true)
                    }.font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                      .disabled(titleDraft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || item.locked == true)
                }
            }
        }.scrollTargetLayout().padding(.bottom, 8)
    }

    private func textSegment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                .background(selected ? AppTheme.accent.opacity(0.15) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func textStyleOptions(_ item: CanvasOverlay) -> some View {
        ForEach([("기본", "default"), ("클린", "clean"), ("페이퍼", "paper"),
                 ("바이올렛", "violet"), ("시네마", "cinema")], id: \.1) { label, style in
            textOption(label, selected: (item.style ?? "default") == style, action: {
                updateTextDraft {
                    $0.style = style == "default" ? nil : style
                    $0.textColor = nil
                    $0.textBackground = nil
                    $0.textBackgroundOpacity = nil
                }
            }) {
                let sample = CanvasOverlay(text: "Aa", x: 0.5, y: 0.5, style: style)
                Image(uiImage: OverlayArtwork.previewImage(for: sample, size: CGSize(width: 100, height: 52), fontSize: 32))
                    .resizable().scaledToFit().frame(width: 50, height: 26)
            }.id(style)
        }
    }

    private func textStylePanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { textStyleOptions(item) }.scrollTargetLayout()
                    .padding(.horizontal, 12).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.styles"), anchor: .leading)
            HStack(spacing: 6) {
                textFormatToggle("외곽선", icon: "textformat.abc", selected: item.outline == true) {
                    updateTextDraft { $0.outline = !($0.outline ?? false) }
                }
                textFormatToggle("밑줄", icon: "underline", selected: item.isUnderlined == true) {
                    updateTextDraft { $0.isUnderlined = !($0.isUnderlined ?? false) }
                }
                textFormatToggle("기울임", icon: "italic", selected: item.isItalic == true) {
                    updateTextDraft { $0.isItalic = !($0.isItalic ?? false) }
                }
                textFormatToggle("그림자", icon: "square.on.square", selected: item.textShadow == true) {
                    updateTextDraft { $0.textShadow = !($0.textShadow ?? false) }
                }
            }.padding(.horizontal, 12)
        }
    }

    private func textFormatToggle(_ label: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium))
                Text(label).font(.system(size: 10, weight: .medium)).lineLimit(1)
            }.frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                .background(selected ? AppTheme.accent.opacity(0.13) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private let textPalette = [
        "FFFFFF", "FAFAFA", "E7E7E7", "B9B9B9", "808080", "414141", "1F1F1F", "000000",
        "FF334F", "FF5E75", "C9184A", "8B1538", "FF8C42", "FFB36B",
        "FFCD38", "FFE88A", "9ACD32", "D9F99D", "73DC82", "1D9A58",
        "2DD4BF", "0D9488", "64D9FF", "0891B2", "58A6FF", "2563EB",
        "1E3A8A", "7190FF", "B48BFF", "7C3AED", "5835BC", "5730BA", "A855C7", "05668D",
        "FF8BD4", "DB2777", "F5D3BD", "D6A678", "885B42", "4B3126"
    ]

    private func applyTextColor(_ hex: String, background: Bool) {
        guard let value = OverlayArtwork.normalizedHex(hex) else { return }
        updateTextDraft { item in
            if background {
                item.textBackground = value
                if item.textBackgroundOpacity == nil || item.textBackgroundOpacity == 0 { item.textBackgroundOpacity = 1 }
            } else {
                item.textColor = value
            }
        }
    }

    private func textColorOptions(_ item: CanvasOverlay) -> some View {
        let background = textColorTarget == "배경색"
        let current = background ? OverlayArtwork.textBackgroundBaseColor(for: item) : OverlayArtwork.textForegroundColor(for: item)
        let selectedHex = OverlayArtwork.hexString(for: current) ?? "FFFFFF"
        let transparent = background && current.cgColor.alpha == 0
        let isDefault = background ? item.textBackground == nil && item.textBackgroundOpacity == nil : item.textColor == nil
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                textSegment("글자색", selected: !background) { textColorTarget = "글자색" }
                textSegment("배경색", selected: background) { textColorTarget = "배경색" }
            }.padding(.horizontal, 12).padding(.top, 8)

            textColorControls(background: background, current: current, transparent: transparent, selectedHex: selectedHex, isDefault: isDefault)
            textColorSwatches(background: background, transparent: transparent, selectedHex: selectedHex)

            if background && !transparent {
                HStack(spacing: 10) {
                    Text("배경 불투명도").font(.system(size: 12, weight: .medium))
                    Slider(value: Binding(
                        get: { Double(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha) },
                        set: { value in updateTextDraft { $0.textBackgroundOpacity = value } }),
                           in: 0...1, step: 0.01).tint(AppTheme.accent)
                    Text("\(Int((Double(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha) * 100).rounded()))%")
                        .font(.system(size: 11, design: .monospaced)).frame(width: 43, alignment: .trailing)
                }.padding(.horizontal, 12)
            }
        }
    }

    private func textColorControls(background: Bool, current: UIColor,
                                   transparent: Bool, selectedHex: String, isDefault: Bool) -> some View {
        HStack(spacing: 10) {
            ColorPicker("사용자 지정", selection: Binding(
                get: { Color(uiColor: transparent ? UIColor.white : current.withAlphaComponent(1)) },
                set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) {
                        applyTextColor(hex, background: background)
                    }
                }), supportsOpacity: false)
                .font(.system(size: 12, weight: .medium))
            Button {
                textHexDraft = selectedHex
                showTextHexEditor = true
            } label: {
                Text(transparent ? "HEX" : "#\(selectedHex)").font(.system(size: 11, design: .monospaced))
                    .padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
            }.accessibilityLabel("HEX 색상 코드 입력")
            Button {
                updateTextDraft {
                    if background { $0.textBackground = nil; $0.textBackgroundOpacity = nil }
                    else { $0.textColor = nil }
                }
            } label: {
                Text("기본값").font(.system(size: 12, weight: .semibold)).foregroundStyle(isDefault ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(minHeight: 36)
            }
        }.padding(.horizontal, 12)
    }

    private func textColorSwatches(background: Bool, transparent: Bool, selectedHex: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: [GridItem(.fixed(38), spacing: 5), GridItem(.fixed(38), spacing: 5)], spacing: 7) {
                if background {
                    Button {
                        updateTextDraft { $0.textBackground = "transparent"; $0.textBackgroundOpacity = nil }
                    } label: {
                        ZStack {
                            Circle().fill(AppTheme.elevated)
                            Image(systemName: "nosign").font(.system(size: 18, weight: .medium)).foregroundStyle(AppTheme.primaryText)
                        }.frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(transparent ? AppTheme.accent : AppTheme.line, lineWidth: transparent ? 2 : 1))
                    }.accessibilityLabel("배경 없음").accessibilityAddTraits(transparent ? .isSelected : []).id("transparent")
                }
                ForEach(textPalette, id: \.self) { hex in
                    let selected = !transparent && selectedHex == hex
                    Button { applyTextColor(hex, background: background) } label: {
                        Circle().fill(Color(uiColor: OverlayArtwork.color(hex: hex) ?? .white))
                            .frame(width: 31, height: 31)
                            .overlay(Circle().strokeBorder(AppTheme.secondaryText.opacity(0.4), lineWidth: 1))
                            .padding(3)
                            .overlay(Circle().strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 2))
                    }.accessibilityLabel("\(textColorTarget) #\(hex)").accessibilityAddTraits(selected ? .isSelected : []).id(hex)
                }
            }.scrollTargetLayout().padding(.horizontal, 12)
        }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.colors", category: textColorTarget), anchor: .leading).frame(height: 83)
    }

    private func beginFontImport(for item: CanvasOverlay) {
        guard item.text != nil, item.locked != true, fontImportRequest == nil else { return }
        pausePlayback()
        textFocused = false
        pendingFontImportError = nil
        fontImportError = nil
        fontImportRequest = FontImportRequest(projectID: project.id, overlayID: item.id)
    }

    private func importTextFont(_ source: URL, request: FontImportRequest) {
        guard request.projectID == project.id,
              let index = project.canvasOverlays.firstIndex(where: { $0.id == request.overlayID }),
              project.canvasOverlays[index].text != nil,
              project.canvasOverlays[index].locked != true,
              !textMode || editingOverlay == request.overlayID else {
            pendingFontImportError = FontImportError.targetChanged.localizedDescription
            return
        }
        do {
            let directory = library.projectFile("fonts", projectID: request.projectID).deletingLastPathComponent()
            let choice = try ProjectFont.importFile(source, into: directory)

            // 새로 가져온 글꼴이 가로 목록의 맨 앞에 표시되도록 합니다.
            importedTextFonts.removeAll { $0.id == choice.id }
            importedTextFonts.insert(choice, at: 0)
            if textMode && editingOverlay == request.overlayID {
                // 서식 선택은 완료 버튼으로 확정하고 취소 시 기존 서식으로 복원합니다.
                selectTextFont(choice)
            } else {
                var overlays = project.canvasOverlays
                guard let target = overlays.firstIndex(where: { $0.id == request.overlayID }) else {
                    throw FontImportError.targetChanged
                }
                pushUndo()
                overlays[target].fontName = choice.name
                overlays[target].fontFile = choice.file
                project.overlays = overlays
                persist()
            }
        } catch {
            pendingFontImportError = error.localizedDescription
        }
    }

    private func selectTextFont(_ choice: TextFontChoice) {
        updateTextDraft { $0.fontName = choice.name; $0.fontFile = choice.file }
    }

    private func quickTextFonts(_ item: CanvasOverlay) -> [TextFontChoice] {
        var choices = [TextFontChoice.system] + importedTextFonts + Array(ProjectFont.recommendedChoices.dropFirst())
        if !choices.contains(where: { $0.matches(item) }), let name = item.fontName {
            choices.insert(TextFontChoice(title: name, name: name, file: item.fontFile), at: 1)
        }
        return choices
    }

    private func textFontOptions(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Button { showTextFontBrowser = true } label: {
                    Label("모든 글꼴", systemImage: "list.bullet").font(.system(size: 12, weight: .semibold))
                        .frame(minHeight: 40)
                }.foregroundStyle(AppTheme.primaryText)
                Spacer()
                Button { beginFontImport(for: item) } label: {
                    Label("글꼴 가져오기", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10)
                        .frame(minHeight: 40).foregroundStyle(AppTheme.accent)
                        .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                }.accessibilityHint("TTF 또는 OTF 파일 선택")
            }.padding(.horizontal, 12).padding(.top, 4)
            if let name = item.fontName, item.fontFile != nil {
                let title = importedTextFonts.first(where: { $0.matches(item) })?.title ?? name
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                    Text("가져온 글꼴 · \(title)").lineLimit(1)
                    Spacer(minLength: 0)
                }.font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
                if ProjectFont.hasMissingLetterGlyphs(in: item.text ?? "", fontName: name) {
                    Label("이 글꼴에 없는 문자(예: 한글)는 시스템 글꼴로 표시될 수 있어요.", systemImage: "info.circle")
                        .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickTextFonts(item)) { choice in
                        textOption(choice.title, selected: choice.matches(item), action: { selectTextFont(choice) }) {
                            Text("Aa가").font(choice.name.map { Font.custom($0, size: 21) } ?? Font.system(size: 21, weight: .bold))
                                .lineLimit(1)
                        }.frame(maxWidth: 140).id(choice.id)
                    }
                }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.fonts"), validIDs: quickTextFonts(item).map(\.id), anchor: .leading)
        }
    }

    @ViewBuilder
    private func textAlignmentOptions(_ item: CanvasOverlay) -> some View {
        ForEach([("왼쪽", "left", "text.alignleft"), ("가운데", "center", "text.aligncenter"),
                 ("오른쪽", "right", "text.alignright")], id: \.1) { label, value, icon in
            textOption(label, selected: (item.textAlignment ?? "center") == value, action: {
                updateTextDraft { $0.textAlignment = value }
            }) { Image(systemName: icon).font(.system(size: 20)) }.id(value)
        }
    }

    @ViewBuilder
    private func textAnimationOptions(_ item: CanvasOverlay) -> some View {
        let transitionChoices: [(String, String, String)] = [
            ("없음", "none", "nosign"), ("페이드", "fade", "circle.lefthalf.filled"),
            ("확대", "zoom", "arrow.up.left.and.arrow.down.right"), ("축소", "shrink", "arrow.down.right.and.arrow.up.left"),
            ("줌 페이드", "zoomFade", "sparkles"), ("팝", "pop", "burst"),
            ("왼쪽", "left", "arrow.left"), ("오른쪽", "right", "arrow.right"),
            ("위", "up", "arrow.up"), ("아래", "down", "arrow.down"),
            ("좌상단", "diagonalUp", "arrow.up.left"), ("우하단", "diagonalDown", "arrow.down.right"),
            ("회전", "spin", "arrow.clockwise"), ("기울이기", "tilt", "rotate.right"),
            ("바운스", "bounceIn", "arrow.up.and.down")
        ]
        let loopChoices: [(String, String, String)] = [
            ("없음", "none", "nosign"), ("두근", "pulse", "heart"), ("둥실", "float", "waveform.path"),
            ("깜빡", "blink", "sparkles"), ("흔들기", "shake", "arrow.left.and.right"),
            ("스윙", "swing", "rotate.left"), ("바운스", "bounce", "arrow.up.and.down"),
            ("호흡", "breathe", "circle.dotted"), ("좌우 이동", "drift", "arrow.left.and.right.circle"),
            ("회전", "rotate", "arrow.clockwise"), ("심장박동", "heartbeat", "waveform.path.ecg"),
            ("떨림", "wiggle", "waveform")
        ]
        let current = animationTab == "인" ? item.animationIn : animationTab == "아웃" ? item.animationOut : item.animationLoop
        ForEach(animationTab == "루프" ? loopChoices : transitionChoices, id: \.1) { label, value, icon in
            textOption(label, selected: (current ?? "none") == value, action: {
                let selected = value == "none" ? nil : value
                updateOverlayDraft { overlay in
                    if animationTab == "인" { overlay.animationIn = selected }
                    else if animationTab == "아웃" { overlay.animationOut = selected }
                    else { overlay.animationLoop = selected }
                }
                textAnimationPreviewTime = 0
            }) { Image(systemName: icon).font(.system(size: 19)) }.id(value)
        }
    }

    private func textAnimationTiming(_ item: CanvasOverlay) -> some View {
        let loop = animationTab == "루프"
        let entering = animationTab == "인"
        let requested = entering ? item.animationInDuration : item.animationOutDuration
        let current = loop ? item.animationLoop : entering ? item.animationIn : item.animationOut
        let display = loop ? String(format: "%.1f×", OverlayAnimationState.loopSpeed(for: item))
            : String(format: "%.1f초", OverlayAnimationState.span(for: item, duration: project.duration, entering: entering))
        return HStack(spacing: 10) {
            Text(loop ? "반복 속도" : "효과 길이").font(.system(size: 12, weight: .medium))
            Slider(value: Binding(
                get: { loop ? OverlayAnimationState.loopSpeed(for: item) : min(2, max(0.1, requested ?? 0.5)) },
                set: { value in
                    updateOverlayDraft {
                        if loop { $0.animationLoopSpeed = value }
                        else if entering { $0.animationInDuration = value }
                        else { $0.animationOutDuration = value }
                    }
                }), in: (loop ? 0.5...2.0 : 0.1...2.0), step: 0.1).tint(AppTheme.accent)
            Text(display).font(.system(size: 11, design: .monospaced)).frame(width: 48, alignment: .trailing)
        }.padding(.horizontal, 12)
            .disabled(current == nil || current == "none")
            .opacity(current == nil || current == "none" ? 0.45 : 1)
    }

    // 선택/가져오기/서식 수정은 완료를 누르기 전까지 하나의 편집 세션으로 처리합니다.
    private var stickerDraft: CanvasOverlay? {
        guard stickerMode, let id = editingOverlay else { return nil }
        return project.canvasOverlays.first { $0.id == id }
    }

    private var overlayDraftMode: Bool { textMode || stickerMode }
    private var animationDraftPreview: Bool {
        (textMode && textTab == "애니메이션") || (stickerMode && stickerTab == "애니메이션")
    }

    private func beginStickerMode(_ existing: CanvasOverlay?) {
        guard project.duration > 0, !overlayDraftMode, !trackingOverlay, !importing, !generatingCaptions, !generatingSpeech,
              existing?.text == nil, existing?.locked != true, existing?.hidden != true else { return }
        pausePlayback()
        stickerPreviousSelection = (activeTool, overlaySelection, selectedTrack, pipSelection)
        stickerModeOriginal = project.canvasOverlays
        stickerModeHistory = history
        stickerModeRedo = redoHistory
        stickerDraftFiles = []
        stickerMode = true
        activeTool = "스티커"
        stickerTab = existing == nil ? "컬렉션" : "조절"
        stickerSearchFocused = false
        stickerColorTarget = "채우기"
        animationTab = browseMemory.stickerAnimationTab
        textAnimationPreviewTime = 0
        editingOverlay = existing?.id
        overlaySelection = existing?.id
        selectedTrack = existing.map { TrackKind.overlay($0.id) }
        pipSelection = nil
        if let existing {
            let interval = existing.interval(duration: project.duration)
            if playhead < interval.lowerBound || playhead >= interval.upperBound { seek(to: interval.lowerBound) }
        }
    }

    private func selectStickerAsset(_ change: (inout CanvasOverlay) -> Void) {
        guard stickerMode else { return }
        if stickerDraft != nil {
            updateOverlayDraft(change)
        } else {
            let start = min(playhead, max(0, project.duration - 0.1))
            var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, visibleFrom: start, visibleUntil: min(project.duration, start + 3))
            change(&item)
            project.overlays = project.canvasOverlays + [item]
            editingOverlay = item.id
            overlaySelection = item.id
            selectedTrack = .overlay(item.id)
            if playhead >= project.duration { seek(to: start) }
        }
        textAnimationPreviewTime = 0
    }

    private func finishStickerMode(save: Bool) {
        guard stickerMode else { return }
        let final = project.canvasOverlays
        let keep = save && stickerDraft != nil
        let selected = stickerDraft
        let committed = keep ? final : stickerModeOriginal
        let usedFiles = Set(committed.compactMap(\.gifFile))
        // 이 세션에서 새로 복사한 사용하지 않는 파일만 제거합니다. 기존 프로젝트/실행 취소 파일은 보존합니다.
        for file in stickerDraftFiles where !usedFiles.contains(file) {
            try? FileManager.default.removeItem(at: library.projectFile(file, projectID: project.id))
        }
        project.overlays = stickerModeOriginal
        history = stickerModeHistory
        redoHistory = stickerModeRedo
        if keep && final != stickerModeOriginal { pushUndo(); project.overlays = final }
        if keep, let selected {
            overlaySelection = selected.id
            selectedTrack = .overlay(selected.id)
            activeTool = "스티커"
            if let id = selected.stickerCatalogID {
                stickerRecent = StickerCatalog.remembering(id, in: stickerIDs(stickerRecent)).joined(separator: "|")
            }
        } else if let previous = stickerPreviousSelection {
            activeTool = previous.tool
            overlaySelection = previous.overlay
            selectedTrack = previous.track
            pipSelection = previous.pip
        }
        stickerSearchFocused = false
        stickerMode = false
        stickerPreviousSelection = nil
        stickerDraftFiles = []
        stickerModeOriginal = []
        stickerModeHistory = []
        stickerModeRedo = []
        editingOverlay = nil
        resetOverlayMove()
        overlayPinch = nil
        overlayRotate = nil
        inspectorOpen = true
        persist()
    }

    private func importSticker(_ source: URL) {
        guard stickerMode else { return }
        do {
            let directory = library.projectFile("stickers", projectID: project.id).deletingLastPathComponent()
            let file = try StickerMedia.importFile(source, into: directory)
            stickerDraftFiles.insert(file)
            selectStickerAsset { item in
                item.sticker = nil; item.shape = nil; item.stickerPackID = nil; item.gifFile = file
            }
            stickerTab = "조절"
        } catch {
            pendingStickerImportError = error.localizedDescription
        }
    }

    private func stickerIDs(_ value: String) -> [String] {
        value.split(separator: "|").map(String.init)
    }

    private func toggleStickerFavorite(_ id: String) {
        var items = stickerIDs(stickerFavorites)
        if items.contains(id) { items.removeAll { $0 == id } }
        else { items.insert(id, at: 0) }
        stickerFavorites = items.joined(separator: "|")
    }

    // 핸들의 폭/높이를 제외한 공간을 기준으로 비율을 유지합니다.
    private func stickerEditorLayout(size: CGSize) -> some View {
        let landscape = size.width > size.height
        let available = max(0, (landscape ? size.width : size.height) - 24)
        let fraction = stickerPanelFraction(landscape: landscape, available: available, translation: stickerResizeTranslation)
        let panel = available * fraction
        let previewSize = available - panel
        return Group {
            if landscape {
                HStack(spacing: 0) {
                    AnyView(preview).frame(width: previewSize).frame(maxHeight: .infinity)
                    stickerResizeHandle(landscape: true, available: available)
                    AnyView(stickerModePanel()).frame(width: panel).frame(maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    AnyView(preview).frame(height: previewSize).frame(maxWidth: .infinity)
                    stickerResizeHandle(landscape: false, available: available)
                    AnyView(stickerModePanel()).frame(height: panel).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func stickerPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let defaultFraction: Double = landscape ? 0.55 : 0.65
        let stored = landscape ? stickerLandscapePanelFraction : stickerPortraitPanelFraction
        return StickerPanelLayout.fraction(stored.isFinite ? stored : defaultFraction, available: available,
                                           landscape: landscape, translation: translation)
    }

    private func setStickerPanelFraction(_ fraction: CGFloat, landscape: Bool) {
        if landscape { stickerLandscapePanelFraction = Double(fraction) }
        else { stickerPortraitPanelFraction = Double(fraction) }
    }

    private func stickerResizeHandle(landscape: Bool, available: CGFloat) -> some View {
        let fraction = stickerPanelFraction(landscape: landscape, available: available, translation: stickerResizeTranslation)
        return Capsule().fill(AppTheme.secondaryText.opacity(0.8))
            .frame(width: landscape ? 4 : 36, height: landscape ? 36 : 4)
            .frame(width: landscape ? 24 : nil, height: landscape ? nil : 24)
            .frame(maxWidth: landscape ? 24 : .infinity, maxHeight: landscape ? .infinity : 24)
            .background(AppTheme.surface)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($stickerResizeTranslation) { value, state, transaction in
                        transaction.animation = nil
                        state = landscape ? value.translation.width : value.translation.height
                    }
                    .onEnded { value in
                        let translation = landscape ? value.translation.width : value.translation.height
                        setStickerPanelFraction(stickerPanelFraction(landscape: landscape, available: available,
                                                                    translation: translation), landscape: landscape)
                    }
            )
            .onTapGesture(count: 2) {
                setStickerPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("스티커 편집 패널 크기")
            .accessibilityValue("\(Int((fraction * 100).rounded()))퍼센트")
            .accessibilityHint(landscape ? "좌우로 드래그하여 조절, 두 번 탭하여 기본 크기" : "상하로 드래그하여 조절, 두 번 탭하여 기본 크기")
            .accessibilityAdjustableAction { direction in
                let change: CGFloat
                switch direction {
                case .increment: change = -available * 0.05
                case .decrement: change = available * 0.05
                @unknown default: return
                }
                setStickerPanelFraction(stickerPanelFraction(landscape: landscape, available: available,
                                                            translation: change), landscape: landscape)
            }
            .accessibilityAction(named: Text("기본 크기로 복원")) {
                setStickerPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape)
            }
    }

    private func stickerModePanel() -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                EditorHeaderActionButton(.cancel, label: "스티커 편집 취소") { finishStickerMode(save: false) }
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text("스티커 편집").font(.system(size: 15, weight: .semibold))
                    Text("실시간 미리보기").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
                EditorHeaderActionButton(.confirm, label: "스티커 편집 완료") { finishStickerMode(save: true) }
                    .disabled(stickerDraft == nil)
            }.padding(.horizontal, 10).padding(.vertical, 4)
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach([("컬렉션", "square.grid.2x2"), ("가져오기", "square.and.arrow.down"),
                             ("색상", "paintpalette"), ("조절", "slider.horizontal.3"),
                             ("애니메이션", "sparkles")], id: \.0) { tab, icon in
                        Button {
                            stickerSearchFocused = false
                            stickerTab = tab
                            textAnimationPreviewTime = 0
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: icon).font(.system(size: 19, weight: .medium))
                                Text(tab).font(.system(size: 10, weight: .medium)).lineLimit(1)
                            }.frame(minWidth: 58, minHeight: 48)
                                .foregroundStyle(stickerTab == tab ? AppTheme.accent : AppTheme.secondaryText)
                                .background(stickerTab == tab ? AppTheme.accent.opacity(0.13) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 10))
                        }.accessibilityLabel(tab).accessibilityAddTraits(stickerTab == tab ? .isSelected : []).id(tab)
                    }
                }.scrollTargetLayout().padding(.horizontal, 10).padding(.vertical, 7)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.tabs"), anchor: .leading)
            Divider()
            if stickerTab == "컬렉션" {
                stickerCollection
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 8) {
                    if stickerTab == "가져오기" {
                        stickerImportPanel
                    } else if let item = stickerDraft {
                        switch stickerTab {
                        case "색상": stickerColorPanel(item)
                        case "조절": stickerAdjustmentPanel(item)
                        case "애니메이션":
                            stickerAnimationPanel(item)
                            Button("저장 후 키프레임 편집",systemImage:"diamond") {
                                let id = item.id
                                finishStickerMode(save:true)
                                beginMotionEditor(target:.overlay(id),details:true)
                            }.font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                                .disabled(item.locked == true || item.hidden == true)
                        default: EmptyView()
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "star.square").font(.system(size: 26)).foregroundStyle(AppTheme.secondaryText)
                            Text("먼저 스티커를 선택해 주세요.").font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText)
                            Button("컬렉션 열기") { stickerTab = "컬렉션" }.foregroundStyle(AppTheme.accent)
                        }.padding(20)
                    }
                    }.scrollTargetLayout().padding(.vertical, 8).frame(maxWidth: .infinity)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.panel", category: stickerTab))
                    .scrollDismissesKeyboard(.interactively)
            }
        }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).background(AppTheme.surface)
        .alert("스티커 색상", isPresented: $showStickerHexEditor) {
            TextField("RRGGBB", text: $stickerHexDraft).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("취소", role: .cancel) {}
            Button("적용") {
                if let hex = OverlayArtwork.normalizedHex(stickerHexDraft) { applyStickerColor(hex) }
            }.disabled(OverlayArtwork.normalizedHex(stickerHexDraft) == nil)
        } message: { Text("6자리 HEX 색상 코드 (예: #FF6347)") }
    }

    private var stickerCollection: some View {
        let entries = StickerCatalog.filtered(category: browseMemory.sticker.category, search: browseMemory.sticker.query,
                                              recent: stickerIDs(stickerRecent), favorites: stickerIDs(stickerFavorites))
        let key = EditorBrowseKey(page: "sticker.list", category: browseMemory.sticker.category, search: browseMemory.sticker.query)
        return ScrollView(.vertical, showsIndicators: true) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60, maximum: 90), spacing: 7)], spacing: 7) {
                Section {
                    ForEach(entries) { entry in stickerCollectionTile(entry).id(entry.id) }
                } header: {
                    stickerCollectionHeader(count: entries.count).id("sticker.header")
                }
            }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 8)
        }.editorBrowsePosition($browseMemory, key: key, validIDs: ["sticker.header"] + entries.map(\.id),
                               preserveViewIdentity: true).scrollDismissesKeyboard(.interactively)
    }

    private func stickerCollectionHeader(count: Int) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                TextField("스티커 · GIF 검색", text: $browseMemory.sticker.query).font(.system(size: 13))
                    .autocorrectionDisabled().focused($stickerSearchFocused).submitLabel(.search)
                    .onSubmit { stickerSearchFocused = false }
                if !browseMemory.sticker.query.isEmpty {
                    Button { browseMemory.sticker.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("검색 지우기")
                }
                Menu {
                    Picker("카테고리", selection: $browseMemory.sticker.category) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Text(category).tag(category)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 19)).foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 28, minHeight: 28)
                }.accessibilityLabel("스티커 카테고리 선택")
            }.padding(9).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Button { browseMemory.sticker.category = category } label: {
                                Text(category).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10)
                                    .frame(minHeight: 34)
                                    .foregroundStyle(browseMemory.sticker.category == category ? AppTheme.accent : AppTheme.secondaryText)
                                    .background(browseMemory.sticker.category == category ? AppTheme.accent.opacity(0.15) : AppTheme.elevated,
                                                in: Capsule())
                            }.accessibilityAddTraits(browseMemory.sticker.category == category ? .isSelected : []).id(category)
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.categories"), anchor: .leading)
                .onChange(of: browseMemory.sticker.category) { _, category in
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(category, anchor: .center) }
                }
            }
            if count == 0 {
                Text(browseMemory.sticker.category == "즐겨찾기" && browseMemory.sticker.query.isEmpty ? "별 아이콘을 눌러 즐겨찾기를 추가하세요." : "표시할 스티커가 없습니다.")
                    .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).padding(18)
            } else {
                HStack {
                    Text("\(count)개").font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
                    Spacer()
                    Text(browseMemory.sticker.category == "GIF" ? "선택하면 움직임을 미리 볼 수 있어요" : "스타일로도 검색할 수 있어요").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
            }
        }
    }

    private func stickerCollectionTile(_ entry: StickerCatalogEntry) -> some View {
        let selected = stickerDraft?.stickerCatalogID == entry.id
        let favorite = stickerIDs(stickerFavorites).contains(entry.id)
        return ZStack(alignment: .topTrailing) {
            Button {
                stickerSearchFocused = false
                selectStickerAsset { item in entry.apply(to: &item) }
            } label: {
                VStack(spacing: 2) {
                    stickerThumbnail(entry).frame(width: 44, height: 42)
                        .overlay(alignment: .bottomLeading) {
                            if entry.isGIF {
                                Text("GIF").font(.system(size: 8, weight: .heavy))
                                    .padding(.horizontal, 3).padding(.vertical, 2)
                                    .foregroundStyle(AppTheme.accentForeground)
                                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 3))
                            } else if entry.animated {
                                Image(systemName: "play.circle.fill").font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(AppTheme.accent).background(AppTheme.surface, in: Circle())
                            }
                        }
                    Text(entry.title).font(.system(size: 10, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: 68)
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                    .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
            }.accessibilityLabel(entry.title + (entry.isGIF ? ", GIF 스티커" : entry.animated ? ", 움직이는 스티커" : "")).accessibilityAddTraits(selected ? .isSelected : [])
            Button { toggleStickerFavorite(entry.id) } label: {
                Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(favorite ? Color.yellow : AppTheme.secondaryText)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }.accessibilityLabel(favorite ? "\(entry.title) 즐겨찾기 해제" : "\(entry.title) 즐겨찾기 추가")
        }
    }

    @ViewBuilder
    private func stickerThumbnail(_ entry: StickerCatalogEntry) -> some View {
        switch entry.kind {
        case .emoji(let value): Text(value).font(.system(size: 30))
        case .gif(let file):
            if let image = StickerGIFLibrary.thumbnail(file) { Image(uiImage: image).resizable().scaledToFit() }
            else { Image(systemName: "exclamationmark.triangle").foregroundStyle(AppTheme.secondaryText) }
        default:
            let sample: CanvasOverlay = {
                var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
                entry.apply(to: &item)
                return item
            }()
            Image(uiImage: OverlayArtwork.previewImage(for: sample, size: CGSize(width: 96, height: 96), fontSize: nil))
                .resizable().scaledToFit()
        }
    }

    private var stickerImportPanel: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 27)).foregroundStyle(AppTheme.accent)
            Text("나만의 스티커").font(.system(size: 15, weight: .semibold))
            Text("PNG · JPG · GIF 등\n투명 배경과 GIF 애니메이션을 지원합니다.")
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
            Button {
                pendingStickerImportError = nil
                stickerImportError = nil
                showStickerImporter = true
            } label: {
                Label("파일에서 가져오기", systemImage: "folder")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12))
            }
            Text("최대 50MB · GIF 300프레임").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, 14)
    }

    private func applyStickerColor(_ value: String?) {
        updateOverlayDraft { item in
            guard item.supportsStickerColor else { return }
            if stickerColorTarget == "테두리" {
                item.stickerStrokeColor = value
                if value == "transparent" { item.stickerStrokeWidth = 0 }
                else if OverlayArtwork.stickerStrokeWidth(for: item) == 0 { item.stickerStrokeWidth = 0.035 }
            } else { item.textColor = value }
        }
    }

    private func stickerColorPanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 8) {
            if item.supportsStickerColor {
                let border = stickerColorTarget == "테두리"
                let color = border ? OverlayArtwork.stickerBorderColor(for: item) : OverlayArtwork.stickerFillColor(for: item)
                let selected = OverlayArtwork.hexString(for: color) ?? "FFFFFF"
                let transparent = color.cgColor.alpha == 0 || (border && OverlayArtwork.stickerStrokeWidth(for: item) == 0)
                HStack(spacing: 6) {
                    textSegment("채우기", selected: !border) { stickerColorTarget = "채우기" }
                    textSegment("테두리", selected: border) { stickerColorTarget = "테두리" }
                }.padding(.horizontal, 12)
                stickerColorControls(border: border, color: color, selected: selected, transparent: transparent)
                stickerColorSwatches(selected: selected, transparent: transparent)
                if border {
                    let width = OverlayArtwork.stickerStrokeWidth(for: item)
                    stickerSlider("두께", value: width * 100, bounds: 0...12, step: 0.5,
                                  display: String(format: "%.1f%%", width * 100)) { value in
                        updateOverlayDraft {
                            $0.stickerStrokeWidth = value / 100
                            if value > 0 && $0.stickerStrokeColor == "transparent" { $0.stickerStrokeColor = nil }
                        }
                    }
                }
            } else {
                Label("이모지와 가져온 이미지는 원본 색상을 유지합니다. 도형이나 오리지널 스티커의 색상을 변경할 수 있어요.", systemImage: "info.circle")
                    .font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText).padding(16)
            }
        }
    }

    private func stickerColorControls(border: Bool, color: UIColor, selected: String, transparent: Bool) -> some View {
        HStack(spacing: 8) {
            ColorPicker("사용자 지정", selection: Binding(
                get: { Color(uiColor: transparent ? .white : color) },
                set: { if let hex = OverlayArtwork.hexString(for: UIColor($0)) { applyStickerColor(hex) } }
            ), supportsOpacity: false).font(.system(size: 12))
            Button {
                stickerHexDraft = selected; showStickerHexEditor = true
            } label: { Text("#\(selected)").font(.system(size: 11, design: .monospaced)).padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8)) }
            Button("기본값") {
                updateOverlayDraft {
                    if border { $0.stickerStrokeColor = nil; $0.stickerStrokeWidth = nil }
                    else { $0.textColor = nil }
                }
            }.font(.system(size: 12)).foregroundStyle(AppTheme.accent)
        }.padding(.horizontal, 12)
    }

    private func stickerColorSwatches(selected: String, transparent: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: [GridItem(.fixed(36)), GridItem(.fixed(36))], spacing: 7) {
                Button { applyStickerColor("transparent") } label: {
                    Image(systemName: "nosign").font(.system(size: 23)).frame(width: 34, height: 34)
                        .background(AppTheme.elevated, in: Circle())
                        .overlay(Circle().strokeBorder(transparent ? AppTheme.accent : AppTheme.line, lineWidth: 2))
                }.accessibilityLabel("투명").id("transparent")
                ForEach(textPalette, id: \.self) { hex in
                    Button { applyStickerColor(hex) } label: {
                        Circle().fill(Color(uiColor: OverlayArtwork.color(hex: hex) ?? .white)).frame(width: 30, height: 30)
                            .padding(2).overlay(Circle().strokeBorder(!transparent && selected == hex ? AppTheme.accent : AppTheme.line, lineWidth: 2))
                    }.accessibilityLabel("색상 #\(hex)").accessibilityAddTraits(!transparent && selected == hex ? .isSelected : []).id(hex)
                }
            }.scrollTargetLayout().padding(.horizontal, 12)
        }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.colors", category: stickerColorTarget), anchor: .leading).frame(height: 82)
    }

    private func stickerSlider(_ title: String, value: Double, bounds: ClosedRange<Double>, step: Double,
                               display: String, change: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium)).frame(width: 52, alignment: .leading)
            Slider(value: Binding(get: { min(bounds.upperBound, max(bounds.lowerBound, value)) }, set: change), in: bounds, step: step)
                .tint(AppTheme.accent).accessibilityLabel(title)
            Text(display).font(.system(size: 11, design: .monospaced)).frame(width: 52, alignment: .trailing)
        }.padding(.horizontal, 12)
    }

    private func stickerAdjustmentPanel(_ item: CanvasOverlay) -> some View {
        let size = item.scale(at: playhead)
        let rawRotation = item.rotation(at: playhead)
        let wrapped = rawRotation.truncatingRemainder(dividingBy: 360)
        let angle = wrapped > 180 ? wrapped - 360 : wrapped < -180 ? wrapped + 360 : wrapped
        let opacity = item.opacity(at: playhead)
        return VStack(spacing: 9) {
            stickerSlider("크기", value: size * 100, bounds: 35...200, step: 1, display: "\(Int(size * 100))%") { value in
                updateOverlayDraft { $0.setScale(value / 100, at: playhead) }
            }
            stickerSlider("회전", value: angle, bounds: -180...180, step: 1, display: "\(Int(angle))°") { value in
                updateOverlayDraft { $0.setRotation(value, at: playhead) }
            }
            stickerSlider("투명도", value: opacity * 100, bounds: 0...100, step: 1, display: "\(Int(opacity * 100))%") { value in
                updateOverlayDraft { $0.setOpacity(value / 100, at: playhead) }
            }
            HStack(spacing: 6) {
                textFormatToggle("좌우 반전", icon: "arrow.left.and.right", selected: item.stickerFlipX == true) {
                    updateOverlayDraft { $0.stickerFlipX = $0.stickerFlipX != true }
                }
                textFormatToggle("상하 반전", icon: "arrow.up.and.down", selected: item.stickerFlipY == true) {
                    updateOverlayDraft { $0.stickerFlipY = $0.stickerFlipY != true }
                }
                textFormatToggle("그림자", icon: "square.on.square", selected: item.stickerShadow == true) {
                    updateOverlayDraft { $0.stickerShadow = $0.stickerShadow != true }
                }
            }.padding(.horizontal, 12)
            Button("변형·키프레임 초기화", systemImage: "arrow.counterclockwise") {
                updateOverlayDraft {
                    $0.scale = nil; $0.rotation = nil; $0.opacity = nil
                    $0.scaleMotion = nil; $0.rotationMotion = nil; $0.opacityMotion = nil
                    $0.stickerFlipX = nil; $0.stickerFlipY = nil; $0.stickerShadow = nil
                }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.accent).padding(4)
            Text("캔버스에서 드래그, 두 손가락 확대·회전으로도 조절할 수 있어요.")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
        }
    }

    private func stickerAnimationPanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach([("인", "등장"), ("아웃", "퇴장"), ("루프", "반복")], id: \.0) { value, label in
                    textSegment(label, selected: animationTab == value) {
                        animationTab = value; browseMemory.stickerAnimationTab = value; textAnimationPreviewTime = 0
                    }
                }
            }.padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { textAnimationOptions(item) }.scrollTargetLayout().padding(.horizontal, 12)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "sticker.animation", category: animationTab), anchor: .leading)
            textAnimationTiming(item)
        }
    }

    private func cancelCanvasPreviewTasks() {
        canvasTaskToken = UUID()
        canvasRefreshTask?.cancel(); canvasRefreshTask = nil
        canvasSettleTask?.cancel(); canvasSettleTask = nil
    }

    // 드래그 중에는 디코드된 프레임을 재사용하고, 입력이 멈췄을 때 플레이어 합성을 갱신합니다.
    private func scheduleCanvasPreview(immediate: Bool = false) {
        guard let draft = canvasDraft else { return }
        canvasRevision = UUID()
        pausePlayback()
        if immediate || canvasPreviewRatio != draft.ratio {
            cancelCanvasPreviewTasks()
            refreshPreview()
            return
        }
        canvasSettleTask?.cancel()
        canvasSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, canvasDraft != nil else { return }
            canvasSettleTask = nil
            refreshPreview()
        }
        requestCanvasFastFrame()
    }

    private func requestCanvasFastFrame() {
        guard canvasRefreshTask == nil, canvasDraft != nil else { return }
        let token = UUID(); canvasTaskToken = token
        canvasRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled, canvasTaskToken == token else { return }
            let revision = canvasRevision
            defer {
                if canvasTaskToken == token {
                    canvasRefreshTask = nil
                    if canvasRevision != revision { requestCanvasFastFrame() }
                }
            }
            guard let draft = canvasDraft, draft.ratio == canvasPreviewRatio, !previewLoading,
                  let item = player.currentItem, let composition = item.videoComposition,
                  composition.customVideoCompositorClass != nil else { return }
            let time = playhead, decodeTime = previewDecodeTime(playhead, item: item)
            let clips = draft.applying(to: project.clips).filter { draft.affects($0) }
            let overrides = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
            cancelPreviewStill(clear: false)
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                    videoComposition: composition, time: decodeTime, canvasOverrides: overrides)
                guard !Task.isCancelled, canvasTaskToken == token, canvasDraft != nil,
                      player.currentItem === item, !wantsPlayback, abs(playhead - time) < 0.025 else { return }
                previewStillImage = UIImage(cgImage: frame); previewStillTime = time; previewStillError = nil
            } catch {
                // 정지 프레임을 유지하고 입력 종료 후 정상 합성으로 복구합니다.
            }
        }
    }

    // MARK: - 필터 & 색상 보정 스튜디오

    private func beginColorMode() {
        guard !overlayDraftMode, !canvasMode, !audioMode, !audioBusy, !importing, effectDraft == nil, colorDraft == nil else { return }
        let atPlayhead = project.clips.first { playhead >= clipStart($0) && playhead < clipStart($0) + $0.duration }
        guard let clip = (selectedTrack == nil ? selectedClip : atPlayhead) ?? atPlayhead ?? selectedClip ?? project.clips.last,
              clip.duration > 0 else { return }
        pausePlayback()
        colorReturnPosition = (playhead, timelineViewportOffset)
        selectMainTimelineClip(clip)
        activeTool = "필터"
        colorDraft = ColorEditDraft(clip: clip)
        colorCompare = false; colorSearchFocused = false
        colorDraftLUTFiles = []
        colorSavedPresets = library.loadColorPresets()
        hslBand = 0; curveChannel = "master"
        colorComparePrevious = false; colorCompareFull = false; colorCompareFraction = 0.5
        colorSource = nil; colorReferenceImage = nil; colorCopyNotice = nil
        let start = clipStart(clip)
        if playhead < start || playhead >= start + clip.duration { playhead = start + min(0.1, clip.duration / 2) }
        loadColorThumbnailFrame()
        refreshPreview()
    }

    private func finishColorMode(keep: Bool) {
        guard let draft = colorDraft else { return }
        cancelColorFastPreview()
        colorReferenceTask?.cancel(); colorSourceTask?.cancel()
        colorReferenceToken = UUID()
        pausePlayback()
        if keep {
            guard project.clips.contains(where: { $0 == draft.original }) else {
                colorError = "편집 중 원본 클립이 변경되었습니다. 취소 후 다시 열어주세요."
                return
            }
            let updated = draft.applying(to: project.clips)
            if updated != project.clips { pushUndo(); project.clips = updated; persist() }
            if let id = draft.grade.tintFilter {
                colorRecentIDs = ColorFilterHistory.adding(id, to: recentColorFilters).joined(separator: ",")
            }
        }
        let referenced = Set(project.clips.compactMap(\.lutFile))
        for name in colorDraftLUTFiles where !referenced.contains(name) {
            try? FileManager.default.removeItem(at: library.projectFile(name, projectID: project.id))
        }
        colorDraftLUTFiles = []
        colorDraft = nil; closeColorComparison(); colorSearchFocused = false
        colorReferenceImage = nil; colorReferenceTime = nil; colorReferenceKey = nil; colorSource = nil; colorCopyNotice = nil
        if let position = colorReturnPosition {
            playhead = min(project.duration, max(0, position.time)); timelineViewportOffset = position.offset
        }
        colorReturnPosition = nil
        returnFromMainClipGlobalTool()
        refreshPreview()
    }

    private func cancelColorFastPreview() {
        colorTaskToken = UUID()
        colorRefreshTask?.cancel(); colorRefreshTask = nil
    }

    // 드래그 중에는 AVPlayerItem을 재생성하지 않고 동일 원본 프레임에 색상 초안만 렌더링합니다.
    private func scheduleColorPreview(immediate: Bool = false) {
        guard colorDraft != nil else { return }
        colorRevision = UUID()
        pausePlayback()
        if immediate {
            cancelColorFastPreview()
            refreshPreview()
            return
        }
        guard colorRefreshTask == nil else { return }
        let token = UUID(); colorTaskToken = token
        colorRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled, colorTaskToken == token, let draft = colorDraft else { return }
            let revision = colorRevision
            defer {
                if colorTaskToken == token {
                    colorRefreshTask = nil
                    if colorRevision != revision { scheduleColorPreview() }
                }
            }
            guard !previewLoading, previewError == nil, let item = player.currentItem,
                  let composition = item.videoComposition, composition.customVideoCompositorClass != nil else { return }
            let time = playhead, decodeTime = previewDecodeTime(time, item: item)
            let overrides = colorOverrides(draft: draft, previous: false, raw: false)
            cancelPreviewStill(clear: false)
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                    videoComposition: composition, time: decodeTime, colorOverrides: overrides)
                guard !Task.isCancelled, colorTaskToken == token, revision == colorRevision,
                      player.currentItem === item, !wantsPlayback, abs(playhead - time) < 0.025 else { return }
                previewStillImage = UIImage(cgImage: frame); previewStillTime = time; previewStillError = nil
            } catch {
                if !Task.isCancelled, colorTaskToken == token { previewStillError = error.localizedDescription }
            }
        }
    }

    private func updateColorDraft(immediate: Bool = false, _ change: (inout ClipColorGrade) -> Void) {
        guard var draft = colorDraft else { return }
        change(&draft.grade); colorDraft = draft
        scheduleColorPreview(immediate: immediate)
    }

    private var recentColorFilters: [String] { colorRecentIDs.split(separator: ",").map(String.init) }

    private func colorOverrides(draft: ColorEditDraft, previous: Bool, raw: Bool) -> [UUID: PreviewColorOverride] {
        Dictionary(uniqueKeysWithValues: project.clips.filter { draft.affects($0) }.map { clip in
            let grade = raw ? ClipColorGrade() : (previous ? ClipColorGrade(clip) : draft.grade(for: clip))
            return (clip.id, PreviewColorOverride(grade: grade,
                lutURL: grade.lutFile.map { library.projectFile($0, projectID: project.id) }))
        })
    }

    private func loadColorThumbnailFrame() {
        colorSourceTask?.cancel()
        guard let draft = colorDraft, !wantsPlayback else {
            colorSourceLoading = false; return
        }
        let clip = project.clips.first(where: { draft.affects($0) && playhead >= clipStart($0) && playhead < clipStart($0) + $0.duration }) ?? draft.original
        let local = min(max(0, clip.duration - 1.0 / 30), max(0, playhead - clipStart(clip)))
        let seconds = min(max(clip.start, clip.end - 1.0 / 600), clip.start + local * min(10, max(0.25, clip.speed)))
        let url = library.mediaURL(for: clip, projectID: project.id)
        if let source = colorSource, !source.key.hasPrefix(url.path + "|") { colorSource = nil }
        colorSourceLoading = true; colorSourceError = false
        colorSourceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, colorDraft != nil else { return }
            do {
                let result = try await ColorFilterThumbnailCache.shared.sourceFrame(url: url, seconds: seconds)
                guard !Task.isCancelled, colorDraft != nil, !wantsPlayback else { return }
                colorSource = result; colorSourceLoading = false
            } catch {
                if !Task.isCancelled { colorSource = nil; colorSourceError = true; colorSourceLoading = false }
            }
        }
    }

    private func loadColorReference() {
        guard colorCompare, let draft = colorDraft, !wantsPlayback else { return }
        let affected = project.clips.filter { draft.affects($0) }.map { $0.id.uuidString }.joined(separator: ",")
        let key = "\(playhead)|\(colorComparePrevious)|" + affected
        if colorReferenceKey == key, colorReferenceImage != nil { return }
        colorReferenceTask?.cancel(); colorReferenceToken = UUID()
        colorReferenceImage = nil; colorReferenceTime = nil; colorReferenceKey = nil
        guard !previewLoading, previewError == nil,
              let item = player.currentItem, let composition = item.videoComposition,
              composition.customVideoCompositorClass != nil else { return }
        let token = colorReferenceToken, time = playhead, decodeTime = previewDecodeTime(playhead, item: item)
        let overrides = colorOverrides(draft: draft, previous: colorComparePrevious, raw: !colorComparePrevious)
        colorReferenceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(85))
            guard !Task.isCancelled, colorReferenceToken == token else { return }
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                    videoComposition: composition, time: decodeTime, colorOverrides: overrides)
                guard !Task.isCancelled, colorReferenceToken == token, colorCompare,
                      abs(playhead - time) < 0.025, !wantsPlayback else { return }
                colorReferenceImage = UIImage(cgImage: frame); colorReferenceTime = time; colorReferenceKey = key
            } catch {
                if !Task.isCancelled, colorReferenceToken == token { colorError = "비교 프레임을 읽지 못했습니다: " + error.localizedDescription; colorCompare = false }
            }
        }
    }

    private func closeColorComparison() {
        colorCompare = false; colorCompareFull = false
        colorReferenceTask?.cancel(); colorReferenceTask = nil
        colorReferenceToken = UUID()
        colorReferenceImage = nil; colorReferenceTime = nil; colorReferenceKey = nil
    }

    private func toggleColorComparison() {
        if colorCompare {
            closeColorComparison()
        } else {
            colorCompare = true; colorCompareFull = false
            colorCompareFraction = 0.5
            pausePlayback()
            loadColorReference()
        }
    }

    // 비교 방법은 영상 위에서 선택해 필터 목록의 높이를 확보합니다.
    private var colorPreviewCompareControls: some View {
        HStack(spacing: 4) {
            Button { toggleColorComparison() } label: {
                HStack(spacing: 4) {
                    if colorCompare && colorReferenceImage == nil {
                        ProgressView().tint(.white).controlSize(.small)
                    } else {
                        Image(systemName: "rectangle.split.2x1")
                    }
                    Text(colorCompare ? "비교 중" : "비교").lineLimit(1)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(colorCompare ? AppTheme.accentForeground : .white)
                .padding(.horizontal, 9).frame(height: 34)
                .background(colorCompare ? AppTheme.accent : Color.black.opacity(0.65), in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("보정 전후 비교")
                .accessibilityAddTraits(colorCompare ? .isSelected : [])
            if colorCompare {
                Menu {
                    Button {
                        colorComparePrevious = false; loadColorReference()
                    } label: {
                        Label("원본", systemImage: colorComparePrevious ? "circle" : "checkmark.circle.fill")
                    }
                    Button {
                        colorComparePrevious = true; loadColorReference()
                    } label: {
                        Label("편집 전", systemImage: colorComparePrevious ? "checkmark.circle.fill" : "circle")
                    }
                    Divider()
                    Button {
                        colorCompareFull.toggle()
                    } label: {
                        Label(colorCompareFull ? "분할 비교" : "전체 비교", systemImage: "rectangle.split.2x1")
                    }
                    Button("비교 종료", role: .cancel) { closeColorComparison() }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 34, height: 34)
                        .background(.black.opacity(0.65), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("비교 방식 선택")
            }
        }
    }

    @ViewBuilder
    private var colorComparisonOverlay: some View {
        if colorCompare, !wantsPlayback, let frame = colorReferenceImage,
           let time = colorReferenceTime, abs(time - playhead) < 0.025,
           previewCanvas.width > 0, previewCanvas.height > 0 {
            GeometryReader { geo in
                let scale = min(geo.size.width / previewCanvas.width, geo.size.height / previewCanvas.height)
                let w = previewCanvas.width * scale, h = previewCanvas.height * scale
                let split = w * CGFloat(colorCompareFull ? 1 : colorCompareFraction)
                ZStack(alignment: .leading) {
                    Image(uiImage: frame).resizable().scaledToFit().frame(width: w, height: h)
                        .mask(alignment: .leading) { Rectangle().frame(width: split, height: h) }
                        .allowsHitTesting(false)
                    if !colorCompareFull {
                        Rectangle().fill(.white).frame(width: 2, height: h).position(x: split, y: h / 2)
                            .allowsHitTesting(false)
                        Image(systemName: "arrow.left.and.right").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.black).frame(width: 34, height: 34).background(.white, in: Circle())
                            .position(x: split, y: h / 2)
                    }
                    // 전체 비교 면에서 선을 드래그할 수 있습니다.
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            colorCompareFull = false
                            colorCompareFraction = min(1, max(0, Double(value.location.x / max(1, w))))
                        })
                    VStack {
                        Spacer()
                        HStack(spacing: 6) {
                            Text(colorComparePrevious ? "편집 전" : "원본")
                            if !colorCompareFull {
                                Image(systemName: "arrow.left.and.right")
                                Text("현재 보정")
                            }
                        }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                            .padding(5).background(.black.opacity(0.65), in: Capsule())
                            .padding(.bottom, 5)
                    }.frame(maxWidth: .infinity).allowsHitTesting(false)
                }.frame(width: w, height: h).position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
    }

    private func chooseColorFilter(_ id: String?) {
        colorSearchFocused = false
        updateColorDraft(immediate: true) {
            if id == nil { $0.resetFilter() } else { $0.tintFilter = id }
        }
        if let id { colorRecentIDs = ColorFilterHistory.adding(id, to: recentColorFilters).joined(separator: ",") }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private var colorFavorites: Set<String> {
        Set(colorFavoriteIDs.split(separator: ",").map(String.init))
    }

    private func toggleColorFavorite(_ id: String) {
        var values = colorFavorites
        if values.contains(id) { values.remove(id) } else { values.insert(id) }
        colorFavoriteIDs = values.sorted().joined(separator: ",")
    }

    private func importColorLUT(_ source: URL) throws {
        guard colorDraft != nil else { return }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: source)
        guard data.count <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        _ = try CubeLUT.parse(data)
        let name = "lut_\(UUID().uuidString).cube"
        try data.write(to: library.projectFile(name, projectID: project.id), options: .atomic)
        colorDraftLUTFiles.insert(name)
        updateColorDraft(immediate: true) { $0.lutFile = name; $0.lutIntensity = nil }
    }

    private func saveCurrentColorPreset() {
        guard let grade = colorDraft?.grade else { return }
        do {
            let saved = try library.saveColorPreset(name: colorPresetName, grade: grade, projectID: project.id)
            colorSavedPresets.insert(saved, at: 0); colorTab = "내 필터"
        } catch { colorError = error.localizedDescription }
    }

    private func applyColorPreset(_ preset: SavedColorPreset) {
        do {
            let grade = try library.materializeColorPreset(preset, projectID: project.id)
            if let name = grade.lutFile { colorDraftLUTFiles.insert(name) }
            updateColorDraft(immediate: true) { $0 = grade }
        } catch { colorError = error.localizedDescription }
    }

    private var colorPanel: some View {
        VStack(spacing: 0) {
            colorModeHeader
            HStack(spacing: 5) {
                ForEach([("필터", "camera.filters"), ("조정", "slider.horizontal.3"), ("내 필터", "heart.text.square")], id: \.0) { title, icon in
                    fxTabButton(title, icon: icon, active: colorTab == title) {
                        if colorTab != title { colorSearchFocused = false; colorTab = title }
                    }
                }
            }.padding(.horizontal, 8).padding(.vertical, 3)
            if colorTab == "필터" {
                colorFilterBrowser
            } else if colorTab == "조정" {
                ScrollView { colorAdjustmentContent.padding(8) }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.adjust", category: colorAdvancedTab ? "advanced" : "basic"))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView { colorPersonalContent.padding(8) }
                    .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.personal"))
                    .frame(maxHeight: .infinity)
            }
            Divider()
            colorScopeFooter
        }
        .onChange(of: playhead) { _, _ in
            guard !wantsPlayback else { return }
            loadColorThumbnailFrame()
            if colorCompare { loadColorReference() }
        }
        .onChange(of: wantsPlayback) { _, playing in
            if playing {
                closeColorComparison()
                colorSourceTask?.cancel(); colorSourceLoading = false
            } else { loadColorThumbnailFrame() }
        }
        .onChange(of: previewLoading) { _, loading in
            if !loading && colorCompare { loadColorReference() }
        }
        .sheet(isPresented: $colorScopeSheet) { colorScopePicker }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
        .alert("내 필터 저장", isPresented: $colorSavePrompt) {
            TextField("필터 이름", text: $colorPresetName)
            Button("취소", role: .cancel) {}
            Button("저장") { saveCurrentColorPreset() }
        } message: { Text("현재 필터, 보정값, LUT를 내 필터에 저장합니다.") }
        .alert("내 필터 이름 변경", isPresented: $colorRenamePrompt) {
            TextField("필터 이름", text: $colorPresetName)
            Button("취소", role: .cancel) { colorRenamingPreset = nil }
            Button("저장") {
                guard let preset = colorRenamingPreset else { return }
                do {
                    let renamed = try library.renameColorPreset(preset, name: colorPresetName)
                    if let index = colorSavedPresets.firstIndex(where: { $0.id == preset.id }) { colorSavedPresets[index] = renamed }
                } catch { colorError = error.localizedDescription }
                colorRenamingPreset = nil
            }
        }
        .alert("색상 보정", isPresented: Binding(get: { colorError != nil }, set: { if !$0 { colorError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(colorError ?? "") }
    }

    private var colorModeHeader: some View {
        HStack(spacing: 6) {
            EditorHeaderActionButton(.cancel, label: "필터 편집 취소") { finishColorMode(keep: false) }
            Text("필터 및 보정").font(.system(size: 15, weight: .bold))
            Spacer(minLength: 0)
            EditorHeaderActionButton(.confirm, label: "필터 편집 완료") { finishColorMode(keep: true) }
        }.buttonStyle(.plain).padding(.horizontal, 8).background(AppTheme.surface)
    }

    private func resetColorSearch() {
        colorSearchFocused = false; browseMemory.color.searchVisible = false; browseMemory.color.query = ""
    }

    private var colorFilterCategoryBar: some View {
        HStack(spacing: 5) {
            if browseMemory.color.searchVisible {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12))
                    TextField("\(ColorFilterCatalog.entries.count)개 필터 검색", text: $browseMemory.color.query)
                        .font(.system(size: 12)).focused($colorSearchFocused).submitLabel(.search)
                        .onSubmit { colorSearchFocused = false }
                    if !browseMemory.color.query.isEmpty {
                        Button { browseMemory.color.query = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 30, height: 34)
                        }.buttonStyle(.plain).accessibilityLabel("검색어 지우기")
                    }
                }.padding(.horizontal, 8).frame(height: 34)
                    .foregroundStyle(AppTheme.secondaryText)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
                Button("닫기") { resetColorSearch() }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    .buttonStyle(.plain).frame(minWidth: 38, minHeight: 36)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(ColorFilterCatalog.categories, id: \.self) { category in
                            Button { browseMemory.color.category = category; browseMemory.color.query = "" } label: {
                                Text(category).font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 10).frame(height: 30)
                                    .foregroundStyle(browseMemory.color.category == category ? AppTheme.accentForeground : AppTheme.secondaryText)
                                    .background(browseMemory.color.category == category ? AppTheme.accent : AppTheme.elevated, in: Capsule())
                                    .frame(minHeight: 36).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(browseMemory.color.category == category ? .isSelected : []).id(category)
                        }
                    }.scrollTargetLayout()
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.categories"), anchor: .leading)
                if colorSourceLoading && colorSource == nil {
                    ProgressView().controlSize(.small).accessibilityLabel("영상 프레임 준비 중")
                } else if colorSourceError {
                    Button { loadColorThumbnailFrame() } label: {
                        Image(systemName: "arrow.clockwise.circle").font(.system(size: 17))
                            .frame(width: 32, height: 36)
                    }.buttonStyle(.plain).foregroundStyle(AppTheme.secondaryText)
                        .accessibilityLabel("영상 프레임 다시 불러오기")
                }
                Button {
                    browseMemory.color.searchVisible = true; colorSearchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 34)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).accessibilityLabel("필터 검색")
            }
        }.padding(.horizontal, 8)
    }

    private var colorFilterBrowser: some View {
        let entries = ColorFilterCatalog.filtered(category: browseMemory.color.category, search: browseMemory.color.query, favorites: colorFavorites, recent: recentColorFilters)
        return VStack(spacing: 2) {
            colorFilterCategoryBar
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 6)], spacing: 6) {
                    colorFilterCard(nil).id("color.none")
                    ForEach(entries) { entry in
                        colorFilterCard(entry).id(entry.id)
                    }
                }.scrollTargetLayout().padding(.horizontal, 8).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "color.list", category: browseMemory.color.category, search: browseMemory.color.query), validIDs: ["color.none"] + entries.map(\.id))
                .scrollDismissesKeyboard(.interactively)
                .frame(maxHeight: .infinity)
        }.frame(maxHeight: .infinity)
    }

    private func colorFilterCard(_ entry: ColorFilterCatalog.Entry?) -> some View {
        let id = entry?.id
        let selected = colorDraft?.grade.tintFilter == id
        var grade = ClipColorGrade(); grade.tintFilter = id
        let thumbnailGrade = grade
        return ZStack(alignment: .topTrailing) {
            Button { chooseColorFilter(id) } label: {
                VStack(spacing: 5) {
                    ColorFilterThumbnail(key: "builtin:" + (id ?? "original"), grade: thumbnailGrade, lutURL: nil, source: colorSource)
                        .frame(height: 62)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    Text(entry?.title ?? "필터 없음").font(.system(size: 11, weight: selected ? .bold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                }.padding(5).frame(maxWidth: .infinity)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 2 : 1) }
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            if let id {
                Button { toggleColorFavorite(id) } label: {
                    Image(systemName: colorFavorites.contains(id) ? "heart.fill" : "heart")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(colorFavorites.contains(id) ? .pink : .white)
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.62), in: Circle())
                }.buttonStyle(.plain).padding(8).accessibilityLabel("즐겨찾기 변경")
            }
        }
    }

    private var colorScopeLabel: String {
        guard let draft = colorDraft else { return "현재 클립" }
        if draft.allClips { return "모든 클립 (\(project.clips.count))" }
        return draft.additionalClipIDs.isEmpty ? "현재 클립" : "선택 클립 (\(draft.additionalClipIDs.count + 1))"
    }

    private func changeColorScope(all: Bool, ids: Set<UUID> = []) {
        guard var draft = colorDraft else { return }
        draft.allClips = all; draft.additionalClipIDs = ids.subtracting([draft.original.id]); colorDraft = draft
        loadColorThumbnailFrame(); scheduleColorPreview(immediate: true)
        if colorCompare { loadColorReference() }
    }

    private var colorStrengthControl: some View {
        let value = colorDraft?.grade.filterIntensity ?? 1
        return HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 1) {
                Text("강도").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                Text("\(Int((min(1, max(0, value)) * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.accent)
            }.frame(minWidth: 31, alignment: .leading)
            Slider(value: Binding(get: { min(1, max(0, colorDraft?.grade.filterIntensity ?? 1)) },
                                  set: { value in updateColorDraft { $0.filterIntensity = value } }),
                   in: 0...1, onEditingChanged: { editing in
                if !editing { scheduleColorPreview(immediate: true) }
            }).tint(AppTheme.accent).accessibilityLabel("필터 강도")
        }.frame(maxWidth: .infinity)
    }

    private var colorScopeFooter: some View {
        HStack(spacing: 5) {
            if colorTab == "필터", colorDraft?.grade.tintFilter != nil {
                colorStrengthControl
                Divider().frame(height: 24)
            } else {
                Text(colorScopeLabel).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Button { colorScopeSheet = true } label: {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(colorDraft?.additionalClipIDs.isEmpty == false ? AppTheme.accent : AppTheme.secondaryText).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel("적용할 클립 직접 선택: " + colorScopeLabel)
                .disabled(project.clips.count <= 1)
            AllClipsScopeButton(isOn: colorDraft?.allClips == true) {
                changeColorScope(all: colorDraft?.allClips != true)
            }.disabled(project.clips.count <= 1)
                .layoutPriority(1)
        }.padding(.horizontal, 8).frame(minHeight: 44).background(AppTheme.surface)
    }

    private var colorScopePicker: some View {
        NavigationStack {
            List {
                Section("현재 클립은 항상 포함됩니다") {
                    ForEach(Array(project.clips.enumerated()), id: \.element.id) { index, clip in
                        let selected = colorDraft?.affects(clip) == true
                        Button {
                            guard let draft = colorDraft, clip.id != draft.original.id else { return }
                            var ids = draft.allClips ? Set(project.clips.map(\.id).filter { $0 != draft.original.id }) : draft.additionalClipIDs
                            if ids.contains(clip.id) { ids.remove(clip.id) } else { ids.insert(clip.id) }
                            changeColorScope(all: false, ids: ids)
                        } label: {
                            HStack {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                                Text("클립 \(index + 1)").foregroundStyle(AppTheme.primaryText)
                                Spacer()
                                Text("\(clip.duration.timeLabel)").font(.caption).foregroundStyle(AppTheme.secondaryText)
                            }
                        }.disabled(clip.id == colorDraft?.original.id)
                    }
                }
                Section { Text("체크 버튼을 누르면 선택한 클립의 색상 보정값을 현재 설정으로 변경합니다. 원본 영상과 영상 효과는 그대로 유지됩니다.")
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText) }
            }.navigationTitle("적용할 클립 선택").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { EditorHeaderActionButton(.confirm, label: "필터 적용 범위 선택 완료") { colorScopeSheet = false } } }
        }
    }

    private func colorSlider(_ title: String, key: WritableKeyPath<ClipColorGrade, Double?>,
                             normal: Double, range: ClosedRange<Double>, percent: Bool = false) -> some View {
        let value = colorDraft?.grade[keyPath: key] ?? normal
        return colorValueSlider(title, value: value, range: range, read: {
            colorDraft?.grade[keyPath: key] ?? normal
        }, write: { value in updateColorDraft { $0[keyPath: key] = value } }, percent: percent)
    }

    private func colorValueSlider(_ title: String, value: Double, range: ClosedRange<Double>,
                                  read: @escaping () -> Double, write: @escaping (Double) -> Void,
                                  percent: Bool = false) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(percent ? "\(Int((value * 100).rounded()))%" : String(format: "%.2f", value))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, read())) }, set: write),
                   in: range, onEditingChanged: { editing in if !editing { scheduleColorPreview(immediate: true) } })
                .tint(AppTheme.accent).accessibilityLabel(title)
        }
    }

    private var colorAdjustmentContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                textSegment("기본", selected: !colorAdvancedTab) { colorAdvancedTab = false }
                textSegment("고급", selected: colorAdvancedTab) { colorAdvancedTab = true }
                Spacer(minLength: 0)
                Button("보정 초기화") { updateColorDraft(immediate: true) { $0.resetAdjustments() } }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.accent)
            }
            if colorAdvancedTab {
                colorAdvancedContent
            } else {
                colorBasicContent
            }
        }
    }

    private var colorBasicContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let histogram = colorSource?.histogram {
                Button {
                    updateColorDraft(immediate: true) {
                        $0.exposure = histogram.automaticExposure; $0.contrast = histogram.automaticContrast
                    }
                } label: {
                    Label("자동 밝기·대비 보정", systemImage: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).tint(AppTheme.accent)
            }
            colorSlider("밝기", key: \.brightness, normal: 0, range: -0.5...0.5).id("밝기")
            colorSlider("노출", key: \.exposure, normal: 0, range: -2...2).id("노출")
            colorSlider("대비", key: \.contrast, normal: 1, range: 0...2).id("대비")
            colorSlider("하이라이트", key: \.highlights, normal: 1, range: 0...1).id("하이라이트")
            colorSlider("그림자", key: \.shadows, normal: 0, range: 0...1).id("그림자")
            Divider()
            colorSlider("채도", key: \.saturation, normal: 1, range: 0...2).id("채도")
            colorAdvancedSlider("생동감", key: \.vibrance, range: -1...1).id("생동감")
            colorSlider("색온도", key: \.warmth, normal: 0, range: -1...1).id("색온도")
            colorSlider("색조", key: \.hue, normal: 0, range: -1...1).id("색조")
            colorSlider("선명도", key: \.sharpness, normal: 0, range: 0...2).id("선명도")
            colorSlider("비네팅", key: \.vignetteAmount, normal: 0, range: 0...2).id("비네팅")
        }.scrollTargetLayout()
    }

    private var colorAdvancedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let histogram = colorSource?.histogram {
                Text("원본 프레임 RGB 히스토그램").font(.system(size: 12, weight: .semibold))
                colorHistogramGraph(histogram).id("histogram")
            }
            colorCurveContent.id("curve")
            Divider()
            colorHSLContent.id("hsl")
            Divider()
            Text("색상 휠").font(.system(size: 13, weight: .bold))
            HStack(alignment: .top, spacing: 10) {
                colorWheel("그림자", key: \.shadows)
                colorWheel("중간톤", key: \.midtones)
                colorWheel("하이라이트", key: \.highlights)
            }
            Divider()
            colorAdvancedSlider("안개 감소 · 대비", key: \.dehaze, range: 0...1).id("dehaze")
            colorAdvancedSlider("필름 그레인", key: \.grain, range: 0...1).id("grain")
        }.scrollTargetLayout()
    }

    private func colorAdvancedSlider(_ title: String, key: WritableKeyPath<AdvancedColorGrade, Double>,
                                     range: ClosedRange<Double>) -> some View {
        let read: () -> Double = { (colorDraft?.grade.advancedColor ?? AdvancedColorGrade())[keyPath: key] }
        return colorValueSlider(title, value: read(), range: range, read: read, write: { value in
            updateColorDraft {
                var settings = $0.advancedColor ?? AdvancedColorGrade()
                settings[keyPath: key] = value
                $0.advancedColor = settings.isNeutral ? nil : settings
            }
        })
    }

    private func colorWheel(_ title: String, key: WritableKeyPath<AdvancedColorGrade, ColorWheelValue>) -> some View {
        ColorWheelControl(title: title, value: (colorDraft?.grade.advancedColor ?? AdvancedColorGrade())[keyPath: key],
                          write: { value in
            updateColorDraft {
                var settings = $0.advancedColor ?? AdvancedColorGrade()
                settings[keyPath: key] = value
                $0.advancedColor = settings.isNeutral ? nil : settings
            }
        }, finish: { scheduleColorPreview(immediate: true) })
    }

    private func colorHistogramGraph(_ histogram: ColorFrameHistogram) -> some View {
        let maximum = max(1, (histogram.red + histogram.green + histogram.blue).max() ?? 1)
        return GeometryReader { geo in
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let data = [histogram.red, histogram.green, histogram.blue][index]
                    let channel = [Color.red, .green, .blue][index]
                    Path { path in
                        for i in data.indices {
                            let x = CGFloat(i) * geo.size.width / CGFloat(max(1, data.count - 1))
                            let y = geo.size.height * (1 - CGFloat(data[i]) / CGFloat(maximum))
                            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }.stroke(channel.opacity(0.85), lineWidth: 1.3)
                }
            }
        }.frame(height: 70).padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
    }

    private var colorHSLContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("HSL · 색상별 보정").font(.system(size: 13, weight: .bold))
                Spacer()
                Button("초기화") { updateColorDraft(immediate: true) { $0.hslAdjustments = nil } }
                    .font(.system(size: 11)).foregroundStyle(AppTheme.accent)
            }
            HStack(spacing: 12) {
                let colors: [Color] = [.red, .yellow, .green, .cyan, .blue, .pink]
                ForEach(0..<6, id: \.self) { index in
                    Button { hslBand = index } label: {
                        Circle().fill(colors[index]).frame(width: 28, height: 28)
                            .overlay { Circle().strokeBorder(hslBand == index ? .white : .clear, lineWidth: 3) }
                    }.buttonStyle(.plain).accessibilityLabel(["빨강","노랑","초록","청록","파랑","자홍"][index])
                }
            }.frame(maxWidth: .infinity)
            colorHSLSlider("색상", key: \.hue)
            colorHSLSlider("채도", key: \.saturation)
            colorHSLSlider("명도", key: \.lightness)
        }
    }

    private func colorHSLSlider(_ title: String, key: WritableKeyPath<HSLBand, Double>) -> some View {
        let band = hslBand
        let read: () -> Double = {
            let values = colorDraft?.grade.hslAdjustments?.bands ?? HSLAdjustments().bands
            return values.count == 6 ? values[band][keyPath: key] : 0
        }
        return colorValueSlider(title, value: read(), range: -1...1, read: read, write: { value in
            updateColorDraft {
                var settings = $0.hslAdjustments ?? HSLAdjustments()
                if settings.bands.count != 6 { settings = HSLAdjustments() }
                settings.bands[band][keyPath: key] = value; $0.hslAdjustments = settings
            }
        })
    }

    private var colorCurveContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("RGB 곡선").font(.system(size: 13, weight: .bold))
                Spacer()
                Button("곡선 초기화") { updateColorDraft(immediate: true) { $0.rgbCurves = nil } }
                    .font(.system(size: 11)).foregroundStyle(AppTheme.accent)
            }
            HStack {
                ForEach([("master", "전체"), ("red", "빨강"), ("green", "초록"), ("blue", "파랑")], id: \.0) { value, title in
                    textSegment(title, selected: curveChannel == value) { curveChannel = value }
                }
            }
            let color: Color = curveChannel == "red" ? .red : curveChannel == "green" ? .green : curveChannel == "blue" ? .blue : AppTheme.primaryText
            ColorCurveControl(values: colorCurveValues(), color: color, write: { index, value in
                updateColorDraft {
                    var curves = $0.rgbCurves ?? RGBCurves()
                    let normal = [0.0, 0.25, 0.5, 0.75, 1.0]
                    if curves.red.count != 5 || curves.green.count != 5 || curves.blue.count != 5 { curves = RGBCurves() }
                    switch curveChannel {
                    case "master":
                        var master = curves.master ?? normal
                        if master.count != 5 { master = normal }
                        master[index] = value; curves.master = master
                    case "red": curves.red[index] = value
                    case "green": curves.green[index] = value
                    default: curves.blue[index] = value
                    }
                    $0.rgbCurves = curves
                }
            }, finish: { scheduleColorPreview(immediate: true) })
            Text("곡선의 점을 위아래로 움직여 해당 밝기 구간을 보정하세요.")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private func colorCurveValues() -> [Double] {
        let curves = colorDraft?.grade.rgbCurves ?? RGBCurves()
        let normal = [0.0, 0.25, 0.5, 0.75, 1.0]
        let values: [Double]
        switch curveChannel {
        case "master": values = curves.master ?? normal
        case "red": values = curves.red
        case "green": values = curves.green
        default: values = curves.blue
        }
        return values.count == 5 && values.allSatisfy(\.isFinite) ? values.map { min(1, max(0, $0)) } : normal
    }

    private func copyCurrentColor() {
        guard let grade = colorDraft?.grade else { return }
        do { try library.copyColorGrade(grade, projectID: project.id); colorCopyNotice = "보정값을 복사했어요." }
        catch { colorError = error.localizedDescription }
    }

    private func pasteCurrentColor() {
        do {
            guard let grade = try library.pasteColorGrade(projectID: project.id) else { return }
            if let name = grade.lutFile { colorDraftLUTFiles.insert(name) }
            updateColorDraft(immediate: true) { $0 = grade }
            colorCopyNotice = "복사한 보정값을 적용했어요."
        } catch { colorError = error.localizedDescription }
    }

    private var colorPersonalContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("복사", systemImage: "doc.on.doc") { copyCurrentColor() }.buttonStyle(.bordered)
                Button("붙여넣기", systemImage: "doc.on.clipboard") { pasteCurrentColor() }
                    .buttonStyle(.bordered).disabled(library.copiedColorGrade == nil)
                Spacer(minLength: 0)
                Menu {
                    Button("기본 필터만 초기화") { updateColorDraft(immediate: true) { $0.resetFilter() } }
                    Button("보정만 초기화") { updateColorDraft(immediate: true) { $0.resetAdjustments() } }
                    Button("모두 초기화", role: .destructive) { updateColorDraft(immediate: true) { $0 = ClipColorGrade() } }
                } label: { Image(systemName: "arrow.counterclockwise").frame(width: 34, height: 32) }
            }.font(.system(size: 12, weight: .medium))
            if let notice = colorCopyNotice { Text(notice).font(.system(size: 11)).foregroundStyle(AppTheme.accent) }
            Divider()
            HStack {
                Text("LUT · .cube").font(.system(size: 13, weight: .bold))
                Spacer()
                Button("가져오기", systemImage: "square.and.arrow.down") { showLUTImporter = true }
                    .font(.system(size: 12, weight: .medium)).buttonStyle(.bordered)
            }
            if colorDraft?.grade.lutFile != nil {
                Label("LUT 적용 중", systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(AppTheme.accent)
                colorSlider("LUT 강도", key: \.lutIntensity, normal: 1, range: 0...1, percent: true)
                Button("LUT 제거", role: .destructive) { updateColorDraft(immediate: true) { $0.lutFile = nil; $0.lutIntensity = nil } }
                    .font(.system(size: 12))
            } else {
                Text("외부 3D LUT 파일을 가져와 필터와 함께 적용할 수 있어요.").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            Divider()
            HStack {
                Text("내 필터").font(.system(size: 13, weight: .bold))
                Spacer()
                Button("현재 필터 저장", systemImage: "plus") { colorPresetName = ""; colorSavePrompt = true }
                    .font(.system(size: 12, weight: .semibold)).buttonStyle(.borderedProminent).tint(AppTheme.accent)
            }
            if colorSavedPresets.isEmpty {
                Text("마음에 드는 색감과 보정값을 저장해 다른 프로젝트에서 사용하세요.")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).padding(.vertical, 8)
            }
            ForEach(colorSavedPresets) { preset in
                HStack(spacing: 10) {
                    ColorFilterThumbnail(key: "custom:" + preset.id.uuidString, grade: preset.grade,
                                         lutURL: library.colorPresetLUTURL(preset), source: colorSource)
                        .frame(width: 98, height: 55).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(preset.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(preset.hasLUT ? "보정 + LUT" : "사용자 보정").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Button("적용") { applyColorPreset(preset) }.font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered)
                    Menu {
                        Button("이름 변경", systemImage: "pencil") {
                            colorRenamingPreset = preset; colorPresetName = preset.name; colorRenamePrompt = true
                        }
                        Button(role: .destructive) {
                            do { try library.deleteColorPreset(preset); colorSavedPresets.removeAll { $0.id == preset.id } }
                            catch { colorError = error.localizedDescription }
                        } label: { Label("삭제", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 14)).frame(width: 32, height: 34) }
                        .accessibilityLabel("내 필터 관리")
                }.padding(7).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10)).id(preset.id.uuidString)
            }
        }.scrollTargetLayout()
    }

    // MARK: - 캔버스 스튜디오

    private var canvasDisplayRatio: String? {
        if let draft = canvasDraft { return draft.ratio }
        return project.canvas
    }

    private var canvasScopeLabel: String {
        guard let draft = canvasDraft else { return "현재 클립" }
        if draft.allClips { return "모든 클립 (\(project.clips.count))" }
        return draft.additionalClipIDs.isEmpty ? "현재 클립" : "선택 클립 (\(draft.additionalClipIDs.count + 1))"
    }

    private func beginCanvasMode() {
        guard !overlayDraftMode, !audioMode, !audioBusy, !importing, !canvasMode, effectDraft == nil,
              colorDraft == nil, !project.clips.isEmpty else { return }
        let atPlayhead = project.clips.first { playhead >= clipStart($0) && playhead < clipStart($0) + $0.duration }
        guard let clip = (selectedTrack == nil ? selectedClip : atPlayhead) ?? atPlayhead ?? project.clips.last,
              clip.duration > 0 else { return }
        pausePlayback()
        canvasReturnPosition = (playhead, timelineViewportOffset)
        selectMainTimelineClip(clip); activeTool = "캔버스"
        canvasDraft = CanvasEditDraft(clip: clip, ratio: project.canvas)
        canvasSessionID = UUID(); canvasDraftFiles = []; canvasImporting = false
        canvasSourceSize = .zero; canvasPreviewRatio = nil
        canvasOriginalAspect = 1
        customRatioVisible = false
        canvasDragOrigin = nil; canvasPinchBase = nil; canvasSnap = .init()
        syncCanvasBackgroundControls(selectTab: !browseMemory.canvasVisited)
        browseMemory.canvasVisited = true
        let start = clipStart(clip)
        if playhead < start || playhead >= start + clip.duration { playhead = start + min(0.1, clip.duration / 2) }
        canvasMode = true
        refreshPreview()
        let session = canvasSessionID
        let projectID = project.id
        let first = project.clips.first
        Task { @MainActor in
            let size = await canvasMediaSize(clip, projectID: projectID)
            guard canvasSessionID == session, canvasDraft?.original.id == clip.id else { return }
            canvasSourceSize = size
            if let first {
                let original = await canvasMediaSize(first, projectID: projectID, includeCrop: false)
                guard canvasSessionID == session else { return }
                if original.width > 0, original.height > 0 {
                    canvasOriginalAspect = Double(original.width / original.height)
                }
            }
        }
    }

    private func canvasMediaSize(_ clip: EditClip, projectID: UUID, includeCrop: Bool = true) async -> CGSize {
        let asset = AVURLAsset(url: library.mediaURL(for: clip, projectID: projectID))
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize),
              let preferred = try? await track.load(.preferredTransform) else { return .zero }
        let oriented = CGRect(origin: .zero, size: size).applying(preferred).standardized.size
        return includeCrop ? ClipCropGeometry.contentSize(source: oriented, clip: clip)
            : ClipCropGeometry.stageSize(source: oriented, degrees: clip.rotationDegrees ?? 0)
    }

    private func discardCanvasDraft(keeping files: Set<String> = []) {
        cancelCanvasPreviewTasks()
        canvasSessionID = UUID()
        for name in canvasDraftFiles where !files.contains(name) {
            try? FileManager.default.removeItem(at: library.projectFile(name, projectID: project.id))
        }
        canvasDraftFiles = []; canvasDraft = nil; canvasMode = false
        canvasDragOrigin = nil; canvasPinchBase = nil; canvasSnap = .init()
        canvasImporting = false; backgroundItem = nil; canvasPreviewRatio = nil
        if let position = canvasReturnPosition {
            playhead = min(project.duration, max(0, position.time)); timelineViewportOffset = position.offset
        }
        canvasReturnPosition = nil
    }

    private func finishCanvasMode(save: Bool) {
        guard let draft = canvasDraft else { return }
        pausePlayback()
        if save {
            guard !canvasImporting, project.clips.contains(where: { $0 == draft.original }) else { return }
            let clips = draft.applying(to: project.clips)
            if clips != project.clips || draft.ratio != project.canvas {
                pushUndo()
                project.clips = clips; project.canvas = draft.ratio
            }
        }
        discardCanvasDraft(keeping: Set(project.clips.compactMap(\.backgroundFile)))
        if save { persist() }
        returnFromMainClipGlobalTool()
        refreshPreview()
    }

    private func ensureCanvasPreviewTarget() {
        guard let draft = canvasDraft else { return }
        let current = project.clips.first { playhead >= clipStart($0) && playhead < clipStart($0) + $0.duration }
        if current.map({ draft.affects($0) }) != true {
            playhead = clipStart(draft.original) + min(0.1, draft.original.duration / 2)
        }
    }

    private func updateCanvasClip(immediate: Bool = true, _ change: (inout EditClip) -> Void) {
        guard var draft = canvasDraft else { return }
        change(&draft.clip)
        guard draft != canvasDraft else { return }
        canvasDraft = draft
        ensureCanvasPreviewTarget()
        scheduleCanvasPreview(immediate: immediate)
    }

    private func setCanvasRatio(_ value: String?) {
        guard var draft = canvasDraft, draft.ratio != value else { return }
        draft.ratio = value; canvasDraft = draft
        scheduleCanvasPreview(immediate: true)
    }

    private func setCanvasScope(all: Bool, ids: Set<UUID> = []) {
        guard var draft = canvasDraft else { return }
        draft.allClips = all; draft.additionalClipIDs = ids.subtracting([draft.original.id])
        // 범위 토글만으로 기존 크기·위치나 배경을 덮어쓰지 않습니다.
        draft.copyPlacement = false; draft.copyBackground = false
        canvasDraft = draft
        ensureCanvasPreviewTarget()
        scheduleCanvasPreview(immediate: true)
    }

    private func syncCanvasBackgroundControls(selectTab: Bool = true) {
        switch CanvasBackdrop.parse(canvasDraft?.clip.backdrop) {
        case .solid(let hex): if selectTab { canvasBackgroundTab = "단색" }; canvasSolidHex = hex
        case .gradient(let a, let b, let angle):
            if selectTab { canvasBackgroundTab = "그라데이션" }; canvasGradientA = a; canvasGradientB = b; canvasGradientAngle = angle
        case .blur: if selectTab { canvasBackgroundTab = "흐림" }
        case .pattern: if selectTab { canvasBackgroundTab = "패턴" }
        case .image: if selectTab { canvasBackgroundTab = "사진" }
        }
    }

    private func chooseCanvasBackground(_ style: CanvasBackdrop, immediate: Bool = true) {
        updateCanvasClip(immediate: immediate) {
            $0.backdrop = style.storage
            if style != .image { $0.backgroundFile = nil }
        }
    }

    private func importCanvasBackground(_ item: PhotosPickerItem) {
        let session = canvasSessionID, projectID = project.id
        canvasImporting = true
        Task { @MainActor in
            defer {
                if canvasSessionID == session { canvasImporting = false; backgroundItem = nil }
            }
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 4096
                      ] as CFDictionary),
                      let encoded = UIImage(cgImage: frame).jpegData(compressionQuality: 0.92) else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                guard canvasSessionID == session, canvasDraft != nil, project.id == projectID else { return }
                let name = "background_\(UUID().uuidString).jpg"
                try encoded.write(to: library.projectFile(name, projectID: projectID), options: .atomic)
                canvasDraftFiles.insert(name)
                updateCanvasClip { $0.backgroundFile = name; $0.backdrop = "image" }
                canvasBackgroundTab = "사진"
            } catch {
                if canvasSessionID == session { importError = error.localizedDescription }
            }
        }
    }

    private func canvasPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let stored = landscape ? canvasLandscapePanelFraction : canvasPortraitPanelFraction
        return StickerPanelLayout.fraction(stored.isFinite ? stored : 0.65, available: available,
                                           landscape: landscape, translation: translation)
    }

    private func saveCanvasPanelFraction(_ value: CGFloat, landscape: Bool) {
        if landscape { canvasLandscapePanelFraction = Double(value) }
        else { canvasPortraitPanelFraction = Double(value) }
    }

    private func canvasResizeHandle(landscape: Bool, available: CGFloat) -> some View {
        Capsule().fill(AppTheme.secondaryText.opacity(0.8))
            .frame(width: landscape ? 4 : 36, height: landscape ? 36 : 4)
            .frame(maxWidth: landscape ? 24 : .infinity, maxHeight: landscape ? .infinity : 24)
            .background(AppTheme.surface).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($canvasResizeTranslation) { value, state, transaction in
                    transaction.animation = nil
                    state = landscape ? value.translation.width : value.translation.height
                }.onEnded { value in
                    let movement = landscape ? value.translation.width : value.translation.height
                    saveCanvasPanelFraction(canvasPanelFraction(landscape: landscape, available: available,
                                                                translation: movement), landscape: landscape)
                })
            .onTapGesture(count: 2) { saveCanvasPanelFraction(0.65, landscape: landscape) }
            .accessibilityLabel("캔버스 편집 패널 크기")
            .accessibilityHint("드래그하여 조절, 두 번 탭하여 기본 크기로 복원")
            .accessibilityAdjustableAction { direction in
                let movement: CGFloat
                switch direction {
                case .increment: movement = -available * 0.05
                case .decrement: movement = available * 0.05
                @unknown default: return
                }
                saveCanvasPanelFraction(canvasPanelFraction(landscape: landscape, available: available,
                                                            translation: movement), landscape: landscape)
            }
    }

    @ViewBuilder
    private func canvasEditorLayout(size: CGSize) -> some View {
        let landscape = size.width > size.height
        let available = max(1, (landscape ? size.width : size.height) - 24)
        let panel = available * canvasPanelFraction(landscape: landscape, available: available, translation: canvasResizeTranslation)
        if landscape {
            HStack(spacing: 0) {
                canvasVideoPreview.frame(width: available - panel).frame(maxHeight: .infinity)
                canvasResizeHandle(landscape: true, available: available).frame(width: 24)
                canvasPanel.frame(width: panel).frame(maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                canvasVideoPreview.frame(height: available - panel).frame(maxWidth: .infinity)
                canvasResizeHandle(landscape: false, available: available).frame(height: 24)
                canvasPanel.frame(height: panel).frame(maxWidth: .infinity)
            }
        }
    }

    private var canvasVideoPreview: some View {
        VStack(spacing: 0) {
            canvasPreview.frame(maxWidth: .infinity, maxHeight: .infinity)
            effectPreviewTransport
        }
    }

    private func canvasVisibleSize(in size: CGSize) -> CGSize {
        guard previewCanvas.width > 0, previewCanvas.height > 0 else { return .zero }
        let scale = min(size.width / previewCanvas.width, size.height / previewCanvas.height)
        return CGSize(width: previewCanvas.width * scale, height: previewCanvas.height * scale)
    }

    private var canvasPosition: CGPoint {
        guard let clip = canvasDraft?.clip, canvasSourceSize.width > 0, previewCanvas.width > 0,
              previewCanvas.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let rect = CanvasPlacement.rect(source: canvasSourceSize, canvas: previewCanvas, clip: clip)
        return CGPoint(x: rect.midX / previewCanvas.width, y: rect.midY / previewCanvas.height)
    }

    private var canvasPreview: some View {
        GeometryReader { geo in
            let visible = canvasVisibleSize(in: geo.size)
            let bounds = CGRect(x: (geo.size.width - visible.width) / 2, y: (geo.size.height - visible.height) / 2,
                                width: visible.width, height: visible.height)
            ZStack {
                preview
                if canvasSnap.x || canvasSnap.y {
                    ZStack {
                        if canvasSnap.x { Rectangle().fill(.red).frame(width: 1.5, height: visible.height) }
                        if canvasSnap.y { Rectangle().fill(.red).frame(width: visible.width, height: 1.5) }
                    }.position(x: geo.size.width / 2, y: geo.size.height / 2).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(canvasPanGesture(bounds: bounds, visible: visible))
            .simultaneousGesture(canvasMagnifyGesture())
            .onChange(of: canvasPanActive) { _, active in
                if !active && canvasDragOrigin != nil {
                    canvasDragOrigin = nil; canvasSnap = .init()
                    scheduleCanvasPreview(immediate: true)
                }
            }
            .onChange(of: canvasPinchActive) { _, active in
                if !active && canvasPinchBase != nil {
                    canvasPinchBase = nil
                    scheduleCanvasPreview(immediate: true)
                }
            }
        }
    }

    private func canvasPanGesture(bounds: CGRect, visible: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .updating($canvasPanActive) { _, active, _ in active = true }
            .onChanged { value in
                guard canvasTab == "크기 및 위치", canvasDraft != nil, canvasSourceSize.width > 0,
                      bounds.contains(value.startLocation), visible.width > 0, visible.height > 0,
                      canvasPinchBase == nil, !previewLoading || canvasDragOrigin != nil else { return }
                if canvasDragOrigin == nil {
                    ensureCanvasPreviewTarget()
                    canvasDragOrigin = canvasPosition; pausePlayback()
                }
                guard let base = canvasDragOrigin else { return }
                let raw = CGPoint(x: base.x + value.translation.width / visible.width,
                                  y: base.y + value.translation.height / visible.height)
                let result = CanvasCenterSnap.resolve(raw: raw, canvas: visible, previous: canvasSnap)
                if result.axes != canvasSnap && ((result.axes.x && !canvasSnap.x) || (result.axes.y && !canvasSnap.y)) {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                canvasSnap = result.axes
                updateCanvasClip(immediate: false) { clip in
                    clip.canvasCenterX = Double(result.point.x); clip.canvasCenterY = Double(result.point.y)
                }
            }.onEnded { _ in
                guard canvasDragOrigin != nil else { return }
                canvasDragOrigin = nil; canvasSnap = .init()
                scheduleCanvasPreview(immediate: true)
            }
    }

    private func canvasMagnifyGesture() -> some Gesture {
        MagnificationGesture().updating($canvasPinchActive) { _, active, _ in active = true }
            .onChanged { value in
            guard canvasTab == "크기 및 위치", let draft = canvasDraft else { return }
            if canvasPinchBase == nil {
                canvasPinchBase = draft.clip.canvasScale ?? 1
                canvasDragOrigin = nil; canvasSnap = .init()
            }
            let zoom = min(3, max(0.3, (canvasPinchBase ?? 1) * Double(value)))
            updateCanvasClip(immediate: false) { $0.canvasScale = zoom }
        }.onEnded { _ in
            guard canvasPinchBase != nil else { return }
            canvasPinchBase = nil; scheduleCanvasPreview(immediate: true)
        }
    }

    private var canvasPanel: some View {
        VStack(spacing: 0) {
            canvasModeHeader
            HStack(spacing: 5) {
                fxTabButton("비율", icon: "rectangle", active: canvasTab == "비율") { canvasTab = "비율" }
                fxTabButton("크기 및 위치", icon: "arrow.up.left.and.arrow.down.right", active: canvasTab == "크기 및 위치") { canvasTab = "크기 및 위치" }
                fxTabButton("배경", icon: "square.on.square", active: canvasTab == "배경") { canvasTab = "배경" }
            }.padding(.horizontal, 8).padding(.vertical, 3)
            ScrollView {
                Group {
                    if canvasTab == "비율" { canvasRatioContent }
                    else if canvasTab == "크기 및 위치" { canvasPlacementContent }
                    else { canvasBackgroundContent }
                }.padding(.horizontal, 10).padding(.vertical, 7)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "canvas.panel", category: canvasTab == "배경" ? "배경:" + canvasBackgroundTab : canvasTab))
                .scrollDismissesKeyboard(.interactively).frame(maxHeight: .infinity)
            if canvasTab != "비율" {
                Divider()
                canvasScopeFooter
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(AppTheme.background)
            .sheet(isPresented: $canvasScopeSheet) { canvasScopePicker }
    }

    private var canvasModeHeader: some View {
        HStack(spacing: 6) {
            EditorHeaderActionButton(.cancel, label: "캔버스 편집 취소") { finishCanvasMode(save: false) }
            Text("캔버스").font(.system(size: 15, weight: .bold))
            Spacer(minLength: 0)
            if canvasImporting { ProgressView().controlSize(.small) }
            EditorHeaderActionButton(.confirm, label: "캔버스 적용 완료") { finishCanvasMode(save: true) }
                .disabled(canvasImporting)
        }.buttonStyle(.plain).padding(.horizontal, 8).background(AppTheme.surface)
    }

    private var canvasRatios: [(String, String)] {
        [("원본", "원본 크기"), ("9:16", "쇼츠 · 릴스"), ("16:9", "가로 영상"), ("1:1", "정사각형"),
         ("4:5", "피드"), ("4:3", "클래식"), ("3:4", "세로 영상"), ("2:3", "세로 사진"),
         ("3:2", "가로 사진"), ("21:9", "시네마"), ("2:1", "와이드"), ("5:4", "사진")]
    }

    private func canvasRatioCard(_ ratio: String, subtitle: String) -> some View {
        let selected = (canvasDisplayRatio ?? "원본") == ratio
        let aspect = CanvasAspectRatio.value(ratio) ?? canvasOriginalAspect
        let width = CGFloat(aspect >= 1 ? 46 : max(10, 42 * aspect))
        let height = CGFloat(aspect >= 1 ? max(10, 46 / aspect) : 42)
        return Button { customRatioVisible = false; setCanvasRatio(ratio == "원본" ? nil : ratio) } label: {
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 3).strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText, lineWidth: 1.6)
                    .frame(width: width, height: height).frame(height: 44)
                Text(ratio).font(.system(size: 12, weight: .bold))
                Text(subtitle).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity).padding(.vertical, 7)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 2 : 1) }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var canvasRatioContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("화면 비율").font(.system(size: 13, weight: .bold))
                Spacer()
                Button { showCanvasSafeArea.toggle() } label: {
                    Label("안전 영역", systemImage: showCanvasSafeArea ? "checkmark.square" : "square.dashed")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(showCanvasSafeArea ? AppTheme.accent : AppTheme.secondaryText)
                }.buttonStyle(.plain)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], spacing: 6) {
                ForEach(canvasRatios, id: \.0) { ratio, title in canvasRatioCard(ratio, subtitle: title).id(ratio) }
                if let custom = canvasDisplayRatio, !canvasRatios.contains(where: { $0.0 == custom }) {
                    canvasRatioCard(custom, subtitle: "사용자 지정").id(custom)
                }
                Button {
                    if let ratio = canvasDisplayRatio?.split(separator: ":"), ratio.count == 2 {
                        customRatioWidth = String(ratio[0]); customRatioHeight = String(ratio[1])
                    }
                    customRatioVisible.toggle()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "plus").font(.system(size: 21)).frame(height: 44)
                        Text("직접 설정").font(.system(size: 12, weight: .bold))
                        Text("사용자 지정").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                    }.frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent).id("custom")
            }.scrollTargetLayout()
            if customRatioVisible {
                let value = "\(customRatioWidth):\(customRatioHeight)"
                HStack(spacing: 6) {
                    TextField("너비", text: $customRatioWidth).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    Text(":")
                    TextField("높이", text: $customRatioHeight).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    Button("적용") { setCanvasRatio(value); customRatioVisible = false }
                        .buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(CanvasAspectRatio.value(value) == nil)
                }
                if CanvasAspectRatio.value(value) == nil {
                    Text("각 값 1~1000, 비율 1:10~10:1").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
            }
            Text("비율은 프로젝트 전체에 적용됩니다.").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private func canvasPlacementAction(_ title: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(active ? AppTheme.accent : AppTheme.primaryText)
                .background(active ? AppTheme.accent.opacity(0.14) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func resetCanvasPlacement(fill: Bool? = nil) {
        updateCanvasClip {
            $0.canvasFill = fill; $0.canvasScale = nil; $0.canvasCenterX = nil; $0.canvasCenterY = nil
            $0.canvasX = nil; $0.canvasY = nil; $0.alignment = nil
        }
    }

    private var canvasPlacementContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("미리보기에서 영상 이동 또는 두 손가락으로 확대 · 축소")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).id("instructions")
            HStack(spacing: 6) {
                canvasPlacementAction("맞추기", icon: "arrow.down.right.and.arrow.up.left", active: canvasDraft?.clip.canvasFill != true) {
                    resetCanvasPlacement(fill: false)
                }
                canvasPlacementAction("채우기", icon: "arrow.up.left.and.arrow.down.right", active: canvasDraft?.clip.canvasFill == true) {
                    resetCanvasPlacement(fill: true)
                }
                canvasPlacementAction("초기화", icon: "arrow.counterclockwise") { resetCanvasPlacement() }
            }.id("fit")
            let zoom = canvasDraft?.clip.canvasScale ?? 1
            HStack {
                Text("크기").font(.system(size: 12, weight: .medium))
                Spacer()
                Text(String(format: "%.0f%%", zoom * 100)).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value: Binding(get: { min(3, max(0.3, canvasDraft?.clip.canvasScale ?? 1)) },
                                  set: { value in updateCanvasClip(immediate: false) { $0.canvasScale = value } }),
                   in: 0.3...3, onEditingChanged: { if !$0 { scheduleCanvasPreview(immediate: true) } })
                .tint(AppTheme.accent).accessibilityLabel("영상 크기").id("zoom")
            HStack {
                Text("위치 맞춤").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("가운데로") { updateCanvasClip { $0.canvasCenterX = 0.5; $0.canvasCenterY = 0.5 } }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.accent)
            }
            HStack(spacing: 6) {
                canvasPlacementAction("왼쪽", icon: "align.horizontal.left") { alignCanvas(x: 0) }
                canvasPlacementAction("오른쪽", icon: "align.horizontal.right") { alignCanvas(x: 1) }
                canvasPlacementAction("위", icon: "align.vertical.top") { alignCanvas(y: 0) }
                canvasPlacementAction("아래", icon: "align.vertical.bottom") { alignCanvas(y: 1) }
            }.id("position")
            Text("중앙에 접근하면 자석처럼 붙고 빨간 정렬선이 표시됩니다.")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }.scrollTargetLayout()
    }

    private func alignCanvas(x: Double? = nil, y: Double? = nil) {
        updateCanvasClip {
            if let x { $0.canvasCenterX = nil; $0.canvasX = x }
            if let y { $0.canvasCenterY = nil; $0.canvasY = y }
        }
    }

    private func canvasColor(_ hex: String) -> Color { Color(uiColor: OverlayArtwork.color(hex: hex) ?? .black) }

    private func canvasBackgroundCard<Content: View>(_ label: String, selected: Bool,
                                                      action: @escaping () -> Void, @ViewBuilder thumbnail: () -> Content) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                thumbnail().frame(height: 44).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 7))
                Text(label).font(.system(size: 10, weight: selected ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }.padding(5).frame(maxWidth: .infinity)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 2 : 1) }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var canvasBackgroundContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(["단색", "그라데이션", "흐림", "패턴", "사진"], id: \.self) { title in
                        Button { canvasBackgroundTab = title } label: {
                            Text(title).font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 32)
                                .foregroundStyle(canvasBackgroundTab == title ? AppTheme.accentForeground : AppTheme.secondaryText)
                                .background(canvasBackgroundTab == title ? AppTheme.accent : AppTheme.elevated, in: Capsule())
                        }.buttonStyle(.plain).id(title)
                    }
                }.scrollTargetLayout()
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "canvas.background.categories"), anchor: .leading)
            switch canvasBackgroundTab {
            case "그라데이션": canvasGradientContent
            case "흐림": canvasBlurContent
            case "패턴": canvasPatternContent
            case "사진": canvasPhotoContent
            default: canvasSolidContent
            }
            Text("영상이 화면을 가득 채우면 배경이 가려질 수 있어요.")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            Button("크기 및 위치 조절", systemImage: "arrow.up.left.and.arrow.down.right") { canvasTab = "크기 및 위치" }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent)
        }
    }

    private var canvasSolidContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 50), spacing: 5)], spacing: 5) {
                ForEach(CanvasBackdrop.solids, id: \.1) { title, hex in
                    canvasBackgroundCard(title, selected: CanvasBackdrop.parse(canvasDraft?.clip.backdrop) == .solid(hex)) {
                        canvasSolidHex = hex; chooseCanvasBackground(.solid(hex))
                    } thumbnail: { canvasColor(hex) }.id(hex)
                }
            }.scrollTargetLayout()
            HStack(spacing: 8) {
                ColorPicker("사용자 지정", selection: Binding(
                    get: { canvasColor(CanvasBackdrop.hex(canvasSolidHex) ?? "000000") },
                    set: { value in
                        if let hex = OverlayArtwork.hexString(for: UIColor(value)) {
                            canvasSolidHex = hex; chooseCanvasBackground(.solid(hex), immediate: false)
                        }
                    }), supportsOpacity: false)
                    .font(.system(size: 12)).frame(minWidth: 100)
                TextField("HEX", text: $canvasSolidHex).textInputAutocapitalization(.characters)
                    .autocorrectionDisabled().textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                Button("적용") {
                    if let hex = CanvasBackdrop.hex(canvasSolidHex) { canvasSolidHex = hex; chooseCanvasBackground(.solid(hex)) }
                }.font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).disabled(CanvasBackdrop.hex(canvasSolidHex) == nil)
            }
        }
    }

    private func canvasGradient(_ a: String, _ b: String, angle: Double) -> LinearGradient {
        let radians = angle * .pi / 180
        let dx = cos(radians) * 0.5, dy = sin(radians) * 0.5
        return LinearGradient(colors: [canvasColor(a), canvasColor(b)],
                              startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                              endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    private func applyCanvasGradient() {
        chooseCanvasBackground(.gradient(canvasGradientA, canvasGradientB, canvasGradientAngle), immediate: false)
    }

    private var canvasGradientContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 6)], spacing: 6) {
                ForEach(CanvasBackdrop.gradients, id: \.0) { title, a, b in
                    canvasBackgroundCard(title, selected: CanvasBackdrop.parse(canvasDraft?.clip.backdrop) == .gradient(a,b,45)) {
                        canvasGradientA = a; canvasGradientB = b; canvasGradientAngle = 45
                        chooseCanvasBackground(.gradient(a,b,45))
                    } thumbnail: { canvasGradient(a,b,angle: 45) }.id(title)
                }
            }.scrollTargetLayout()
            RoundedRectangle(cornerRadius: 8).fill(canvasGradient(canvasGradientA, canvasGradientB, angle: canvasGradientAngle)).frame(height: 40)
            HStack {
                ColorPicker("시작 색상", selection: Binding(get: { canvasColor(canvasGradientA) }, set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) { canvasGradientA = hex; applyCanvasGradient() }
                }), supportsOpacity: false)
                ColorPicker("끝 색상", selection: Binding(get: { canvasColor(canvasGradientB) }, set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) { canvasGradientB = hex; applyCanvasGradient() }
                }), supportsOpacity: false)
            }.font(.system(size: 12))
            HStack {
                Text("방향").font(.system(size: 12, weight: .medium))
                Slider(value: Binding(get: { canvasGradientAngle }, set: { value in
                    canvasGradientAngle = value; applyCanvasGradient()
                }), in: 0...360, step: 1, onEditingChanged: { if !$0 { scheduleCanvasPreview(immediate: true) } })
                    .tint(AppTheme.accent).accessibilityLabel("그라데이션 방향")
                Text("\(Int(canvasGradientAngle))°").font(.system(size: 12, design: .monospaced))
            }
            Button("그라데이션 적용") { chooseCanvasBackground(.gradient(canvasGradientA, canvasGradientB, canvasGradientAngle)) }
                .font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
        }
    }

    private var canvasBlurContent: some View {
        let style = CanvasBackdrop.parse(canvasDraft?.clip.backdrop)
        let strength: Double = { if case .blur(let value) = style { return value }; return 0.5 }()
        return VStack(alignment: .leading, spacing: 10) {
            Button { chooseCanvasBackground(.blur(strength)) } label: {
                Label("영상으로 흐림 배경 만들기", systemImage: "drop.halffull").font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(10)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).foregroundStyle(style == .blur(strength) ? AppTheme.accent : AppTheme.primaryText)
            HStack {
                Text("흐림 강도").font(.system(size: 12, weight: .medium))
                Spacer()
                Text("\(Int((strength * 100).rounded()))%").font(.system(size: 12, design: .monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value: Binding(get: {
                if case .blur(let value) = CanvasBackdrop.parse(canvasDraft?.clip.backdrop) { return value }; return 0.5
            }, set: { chooseCanvasBackground(.blur($0), immediate: false) }), in: 0...1,
                   onEditingChanged: { if !$0 { scheduleCanvasPreview(immediate: true) } })
                .tint(AppTheme.accent).accessibilityLabel("배경 흐림 강도")
        }.scrollTargetLayout()
    }

    private func canvasPatternSample(_ id: String, a: String, b: String) -> some View {
        Canvas { context, size in
            let step = max(5, min(size.width, size.height) / 8)
            let columns = Int(ceil(size.width / step)) + 1, rows = Int(ceil(size.height / step)) + 1
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(canvasColor(a)))
            for row in 0..<rows {
                for col in 0..<columns {
                    let x = CGFloat(col) * step, y = CGFloat(row) * step
                    var path = Path()
                    if id == "dots" {
                        path.addEllipse(in: CGRect(x: x + step * 0.35, y: y + step * 0.35, width: step * 0.3, height: step * 0.3))
                    } else if id == "checker" {
                        if (row + col) % 2 == 0 { path.addRect(CGRect(x: x, y: y, width: step, height: step)) }
                    } else if id == "stripes" {
                        path.move(to: CGPoint(x: x, y: y + step)); path.addLine(to: CGPoint(x: x + step, y: y))
                        context.stroke(path, with: .color(canvasColor(b)), lineWidth: step * 0.4)
                        continue
                    } else if id == "paper" {
                        path.addRect(CGRect(x: x + step * 0.3, y: y + step * 0.6, width: step * 0.25, height: 0.7))
                    } else {
                        path.addRect(CGRect(x: x, y: y, width: step, height: 0.7))
                        path.addRect(CGRect(x: x, y: y, width: 0.7, height: step))
                    }
                    context.fill(path, with: .color(canvasColor(b)))
                }
            }
        }
    }

    private var canvasPatternContent: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
            ForEach(CanvasBackdrop.patterns, id: \.0) { id, title, a, b in
                canvasBackgroundCard(title, selected: CanvasBackdrop.parse(canvasDraft?.clip.backdrop) == .pattern(id)) {
                    chooseCanvasBackground(.pattern(id))
                } thumbnail: { canvasPatternSample(id, a: a, b: b) }.id(id)
            }
        }.scrollTargetLayout()
    }

    private var canvasPhotoContent: some View {
        VStack(spacing: 8) {
            if let clip = canvasDraft?.clip, clip.backdrop == "image", let file = clip.backgroundFile,
               let image = UIImage(contentsOfFile: library.projectFile(file, projectID: project.id).path) {
                Image(uiImage: image).resizable().scaledToFill().frame(height: 84).frame(maxWidth: .infinity)
                    .clipped().clipShape(RoundedRectangle(cornerRadius: 9))
            }
            Button { showBackgroundPicker = true } label: {
                Label(canvasImporting ? "사진 불러오는 중" : "사진 가져오기", systemImage: "photo.badge.plus")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).padding(12)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).foregroundStyle(AppTheme.accent).disabled(canvasImporting)
            if canvasDraft?.clip.backdrop == "image" {
                Button("사진 배경 제거", role: .destructive) { chooseCanvasBackground(.solid("000000")); syncCanvasBackgroundControls() }
                    .font(.system(size: 12))
            }
        }
    }

    @ViewBuilder
    private var canvasScopeFooter: some View {
        // 이전 비율 안내 줄을 별도 표시하지 않습니다.
        if canvasTab != "비율" {
            HStack(spacing: 8) {
                Text(canvasScopeLabel).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                Button { canvasScopeSheet = true } label: {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canvasDraft?.additionalClipIDs.isEmpty == false ? AppTheme.accent : AppTheme.secondaryText).frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("적용할 클립 직접 선택")
                    .disabled(project.clips.count <= 1)
                AllClipsScopeButton(isOn: canvasDraft?.allClips == true) {
                    setCanvasScope(all: canvasDraft?.allClips != true)
                }.disabled(project.clips.count <= 1)
            }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
        }
    }

    private var canvasScopePicker: some View {
        NavigationStack {
            List {
                Section("현재 클립은 항상 포함됩니다") {
                    ForEach(Array(project.clips.enumerated()), id: \.element.id) { index, clip in
                        Button {
                            guard let draft = canvasDraft, clip.id != draft.original.id else { return }
                            var ids = draft.allClips ? Set(project.clips.map(\.id).filter { $0 != draft.original.id }) : draft.additionalClipIDs
                            if ids.contains(clip.id) { ids.remove(clip.id) } else { ids.insert(clip.id) }
                            setCanvasScope(all: false, ids: ids)
                        } label: {
                            HStack {
                                Image(systemName: canvasDraft?.affects(clip) == true ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(AppTheme.accent)
                                Text("클립 \(index + 1)").foregroundStyle(AppTheme.primaryText)
                                Spacer()
                                Text(clip.duration.timeLabel).font(.caption).foregroundStyle(AppTheme.secondaryText)
                            }
                        }.disabled(clip.id == canvasDraft?.original.id)
                    }
                }
                Section { Text("선택한 클립에 현재 탭의 설정과 다른 탭에서 변경한 값을 적용합니다. 비율은 프로젝트 전체에 적용됩니다.")
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText) }
            }.navigationTitle("적용할 클립 선택").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { EditorHeaderActionButton(.confirm, label: "캔버스 적용 범위 선택 완료") { canvasScopeSheet = false } } }
        }
    }

    private func chooseTool(_ title: String) {
        if title == "경계선" { showCanvasBoundary.toggle(); return }
        let previousRoute = captureToolReturnRoute()
        discardMainClipRotationDraft()
        finishMotionEditor(save:true)
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        if title == "텍스트" { beginTextMode(nil); return }
        if title == "스티커" { beginStickerMode(nil); return }
        if title == "오디오" { beginAudioMode(); return }
        if ["캔버스", "효과", "필터"].contains(title) {
            globalToolReturn = previousRoute
            if title == "캔버스" { beginCanvasMode() }
            else if title == "효과" { beginEffectMode() }
            else { beginColorMode() }
            if !canvasMode && effectDraft == nil && colorDraft == nil { returnFromMainClipGlobalTool() }
            return
        }
        audioFadeDraft = nil
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
        activeTool = title
        inspectorOpen = true
        if ["자르기", "캔버스", "효과", "필터"].contains(title) {
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            if selectedClip == nil {
                selectedClipID = project.clips.first(where: { playhead < clipStart($0) + $0.duration })?.id ?? project.clips.last?.id
            }
            if title == "자르기", selectedClip != nil { mainClipTool = .actions }
        } else if title == "텍스트" || title == "스티커" {
            if let item = project.canvasOverlays.last(where: { ($0.text != nil) == (title == "텍스트") && $0.interval(duration: project.duration).contains(playhead) }) {
                overlaySelection = item.id; selectedTrack = .overlay(item.id); pipSelection = nil
            } else { overlaySelection = nil }
        }
    }

    private func trackOverlay(_ item: CanvasOverlay, boxSize: Double) {
        guard !trackingOverlay, item.locked != true else { return }
        let interval = item.interval(duration: project.duration)
        let start = max(interval.lowerBound, playhead)
        guard interval.upperBound > start + 0.05 else { return }
        let snapshot = project
        let initial = MotionPoint.position(item.motion, at: start, fallback: CGPoint(x: item.x, y: item.y))
        pausePlayback(); trackingOverlay = true
        Task {
            defer { trackingOverlay = false }
            do {
                var scene = snapshot
                scene.videoLayers = scene.videoLayers?.map { layer in var copy = layer; copy.hidden = true; return copy }
                let composition = try await CompositionBuilder.make(project: scene, library: library, quality: .p480)
                let positions = try await Task.detached(priority: .userInitiated) {
                    try ObjectTracker.positions(asset: composition.composition, videoComposition: composition.videoComposition,
                                                from: start, to: interval.upperBound, center: initial, boxSize: boxSize)
                }.value
                guard project.id == snapshot.id, project.clips == snapshot.clips, project.canvas == snapshot.canvas,
                      let index = project.overlays?.firstIndex(where: { $0.id == item.id }), project.overlays?[index] == item else { throw ObjectTrackingError.changed }
                pushUndo()
                let old = (item.motion ?? []).filter { $0.time < start || $0.time > interval.upperBound }
                project.overlays?[index].motion = (old + positions).sorted { $0.time < $1.time }
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
        }
    }

    private func trackVideoLayer(_ layer: VideoLayer, boxSize: Double) {
        guard !trackingOverlay, layer.locked != true, previewCanvas.width > 0, previewCanvas.height > 0 else { return }
        let start = max(layer.start, playhead)
        let end = min(project.duration, layer.start + layer.clip.duration)
        guard end > start + 0.05 else { return }
        let snapshot = project
        let index = (project.videoLayers ?? []).firstIndex(where: { $0.id == layer.id }) ?? 0
        let size = layer.fittedSize(in: previewCanvas, source: pipSizes[layer.id] ?? CGSize(width: 1, height: 1))
        let initial = layer.position(index: index, in: previewCanvas, size: size, at: start)
        pausePlayback(); trackingOverlay = true
        Task {
            defer { trackingOverlay = false }
            do {
                var scene = snapshot
                scene.videoLayers = scene.videoLayers?.map { item in var copy = item; copy.hidden = true; return copy }
                let composition = try await CompositionBuilder.make(project: scene, library: library, quality: .p480)
                let positions = try await Task.detached(priority: .userInitiated) {
                    try ObjectTracker.positions(asset: composition.composition, videoComposition: composition.videoComposition, from: start, to: end, center: initial, boxSize: boxSize)
                }.value
                guard project.id == snapshot.id, project.clips == snapshot.clips, project.canvas == snapshot.canvas,
                      let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }), project.videoLayers?[index] == layer else { throw ObjectTrackingError.changed }
                pushUndo()
                let old = (layer.motion ?? []).filter { $0.time < start - layer.start || $0.time > end - layer.start }
                let relative = positions.map { MotionPoint(time: $0.time - layer.start, x: $0.x, y: $0.y, easing: $0.easing) }
                project.videoLayers?[index].motion = (old + relative).sorted { $0.time < $1.time }
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
        }
    }

    private func generateSpeech(for item: CanvasOverlay, language: String) {
        guard !generatingSpeech, let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let projectID = project.id
        let start = min(max(0, item.visibleFrom ?? playhead), project.duration)
        guard start < project.duration else { return }
        let name = "speech_\(UUID().uuidString).caf"
        let destination = library.projectFile(name, projectID: projectID)
        pausePlayback(); generatingSpeech = true
        Task {
            defer { generatingSpeech = false }
            do {
                let writer = SpeechFileWriter()
                try await writer.render(text: text, language: language, destination: destination)
                guard project.id == projectID else { try? FileManager.default.removeItem(at: destination); return }
                addCue(AudioCue(file: name, label: "음성 내레이션", start: start, kind: "voice"))
            } catch {
                try? FileManager.default.removeItem(at: destination)
                importError = error.localizedDescription
            }
        }
    }

    private func applyTranslatedCaptions(original: [CanvasOverlay], translated: [String], keepOriginal: Bool) {
        guard original.count == translated.count,
              original.allSatisfy({ old in project.canvasOverlays.contains(where: { $0 == old }) }) else {
            importError = "번역하는 동안 원본 텍스트가 변경되어 결과를 적용하지 않았습니다."
            return
        }
        pausePlayback(); pushUndo()
        var overlays = project.canvasOverlays
        for (item, text) in zip(original, translated) {
            guard let index = overlays.firstIndex(where: { $0.id == item.id }) else { continue }
            if keepOriginal {
                var copy = item
                copy.id = UUID(); copy.text = text
                copy.y = max(0.05, item.y - 0.1)
                copy.motion = item.motion?.map { point in
                    var value = point; value.y = max(0.05, point.y - 0.1); return value
                }
                overlays.append(copy)
            } else { overlays[index].text = text }
        }
        project.overlays = overlays
        persist(); refreshPreview()
    }

    private func generateCaptions(locale: String) {
        guard !generatingCaptions else { return }
        pausePlayback(); generatingCaptions = true
        let clips = project.clips
        let projectID = project.id
        Task {
            defer { generatingCaptions = false }
            do {
                let cues = try await OnDeviceCaptions.transcribe(clips: clips, projectID: projectID, library: library, locale: locale)
                guard project.id == projectID, project.clips == clips else { throw CaptionRecognitionError.projectChanged }
                guard !cues.isEmpty else { importError = "인식된 음성이 없습니다."; return }
                pushUndo()
                project.overlays = project.canvasOverlays + cues.map { CanvasOverlay(text: $0.text, x: 0.5, y: 0.85, visibleFrom: $0.start, visibleUntil: $0.end) }
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
        }
    }

    private func overlayInspector(_ item: CanvasOverlay) -> some View {
        HStack(spacing: 8) {
            Button(item.locked == true ? "잠금 해제" : "잠금", systemImage: item.locked == true ? "lock.open" : "lock") {
                guard let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                pushUndo(); project.overlays?[index].locked = item.locked != true; persist()
            }
            HStack(spacing: 8) {
            if item.text != nil {
                if item.textBoxHeight != nil {
                    Button("높이 자동", systemImage: "arrow.up.and.down") { editOverlay(item) { $0.textBoxHeight = nil } }
                }
                Menu(generatingSpeech ? "음성 생성 중…" : "음성으로 만들기") {
                    Button("한국어") { generateSpeech(for: item, language: "ko-KR") }
                    Button("English") { generateSpeech(for: item, language: "en-US") }
                    Button("日本語") { generateSpeech(for: item, language: "ja-JP") }
                }.disabled(generatingSpeech || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Menu("글꼴") {
                    Button("글꼴 가져오기") { beginFontImport(for: item) }
                    Button("시스템") { editOverlay(item) { $0.fontName = nil; $0.fontFile = nil } }
                    ForEach(["HelveticaNeue", "Georgia", "Menlo", "AvenirNext-Bold"], id: \.self) { font in
                        Button(font) { editOverlay(item) { $0.fontName = font; $0.fontFile = nil } }
                    }
                }
                Menu("색상") {
                    ForEach(["흰색", "검정", "빨강", "노랑", "파랑"], id: \.self) { label in
                        Button(label) { editOverlay(item) { $0.textColor = ["흰색":"FFFFFF", "검정":"000000", "빨강":"FF334F", "노랑":"FFD84D", "파랑":"58A6FF"][label] } }
                    }
                }
                Menu("서식") {
                    Button("왼쪽 정렬") { editOverlay(item) { $0.textAlignment = "left" } }
                    Button("가운데 정렬") { editOverlay(item) { $0.textAlignment = "center" } }
                    Button("오른쪽 정렬") { editOverlay(item) { $0.textAlignment = "right" } }
                    Button("기울임") { editOverlay(item) { $0.isItalic = !($0.isItalic ?? false) } }
                    Button("밑줄") { editOverlay(item) { $0.isUnderlined = !($0.isUnderlined ?? false) } }
                    Button("외곽선") { editOverlay(item) { $0.outline = !($0.outline ?? false) } }
                    Button("자간 넓게") { editOverlay(item) { $0.letterSpacing = min(10, ($0.letterSpacing ?? 0) + 1) } }
                    Button("자간 좁게") { editOverlay(item) { $0.letterSpacing = max(-2, ($0.letterSpacing ?? 0) - 1) } }
                    Button("행간 넓게") { editOverlay(item) { $0.lineSpacing = min(12, ($0.lineSpacing ?? 0) + 1) } }
                    Button("행간 좁게") { editOverlay(item) { $0.lineSpacing = max(0, ($0.lineSpacing ?? 0) - 1) } }
                    Button(item.textShadow == true ? "그림자 끄기" : "그림자 켜기") { editOverlay(item) { $0.textShadow = $0.textShadow != true } }
                }
                Menu("배경") {
                    Button("스타일 기본값") { editOverlay(item) { $0.textBackground = nil; $0.textBackgroundOpacity = nil } }
                    Button("투명") { editOverlay(item) { $0.textBackground = "transparent"; $0.textBackgroundOpacity = nil } }
                    ForEach(["검정", "흰색", "빨강", "파랑"], id: \.self) { label in
                        Button(label) { editOverlay(item) { $0.textBackground = ["검정":"000000", "흰색":"FFFFFF", "빨강":"FF334F", "파랑":"58A6FF"][label] } }
                    }
                }
                Button("서식 전체 적용") {
                    pushUndo()
                    for index in (project.overlays ?? []).indices where project.overlays?[index].text != nil && project.overlays?[index].locked != true {
                        project.overlays?[index].applyTextStyle(from: item)
                    }
                    persist()
                }
                Menu("스타일") {
                    ForEach(["기본", "클린", "페이퍼", "바이올렛", "시네마"], id: \.self) { label in
                        Button(label) { editOverlay(item) { $0.style = ["클린":"clean", "페이퍼":"paper", "바이올렛":"violet", "시네마":"cinema"][label] } }
                    }
                }
            }
            if item.text != nil {
                Menu("변형") {
                    Button("크게 +") { editOverlay(item) { $0.setScale(min(2, $0.scale(at: playhead) + 0.15), at: playhead) } }
                    Button("작게 −") { editOverlay(item) { $0.setScale(max(0.35, $0.scale(at: playhead) - 0.15), at: playhead) } }
                    Button("왼쪽 15°") { editOverlay(item) { $0.setRotation($0.rotation(at: playhead) - 15, at: playhead) } }
                    Button("오른쪽 15°") { editOverlay(item) { $0.setRotation($0.rotation(at: playhead) + 15, at: playhead) } }
                    Button("초기화") { editOverlay(item) { $0.scale = nil; $0.rotation = nil; $0.opacity = nil; $0.scaleMotion = nil; $0.rotationMotion = nil; $0.opacityMotion = nil } }
                }
                Menu("투명도") {
                    ForEach([25, 50, 75, 100], id: \.self) { value in
                        Button("\(value)%") { editOverlay(item) { $0.setOpacity(Double(value) / 100, at: playhead) } }
                    }
                }
            }
            Menu(trackingOverlay ? "피사체 추적 중…" : "피사체 추적") {
                Button("작은 피사체") { trackOverlay(item, boxSize: 0.1) }
                Button("중간 피사체") { trackOverlay(item, boxSize: 0.2) }
                Button("큰 피사체") { trackOverlay(item, boxSize: 0.4) }
            }.disabled(trackingOverlay || playhead < (item.visibleFrom ?? 0) || playhead >= (item.visibleUntil ?? project.duration))
            Menu("시간·모션") {
                Button("재생 헤드부터 표시") { editOverlay(item) { $0.visibleFrom = playhead } }
                    .disabled(playhead >= (item.visibleUntil ?? project.duration))
                Button("재생 헤드까지 표시") { editOverlay(item) { $0.visibleUntil = playhead } }
                    .disabled(playhead <= (item.visibleFrom ?? 0))
            }
            Button("복제", systemImage: "plus.square.on.square") {
                pushUndo(); var copy = item; copy.id = UUID()
                copy.x = min(0.95, copy.x + 0.05); copy.y = min(0.95, copy.y + 0.05)
                copy.motion = nil
                project.overlays = project.canvasOverlays + [copy]; overlaySelection = copy.id; selectedTrack = .overlay(copy.id); persist()
            }
            Button("맨 앞으로", systemImage: "square.3.layers.3d.top.filled") {
                pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id } + [item]; persist()
            }
            Button(item.hidden == true ? "표시" : "숨기기", systemImage: item.hidden == true ? "eye" : "eye.slash") {
                editOverlay(item) { $0.hidden = $0.hidden != true }
            }
            Button("삭제", role: .destructive) {
                pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id }; overlaySelection = nil; selectedTrack = nil; persist()
            }

            }.disabled(item.locked == true)
        }.buttonStyle(.bordered)
    }

    private func layerInspector(_ layer: VideoLayer) -> some View {
        HStack(spacing: 8) {
            Button(layer.locked == true ? "잠금 해제" : "잠금", systemImage: layer.locked == true ? "lock.open" : "lock") {
                guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }) else { return }
                pushUndo(); project.videoLayers?[index].locked = layer.locked != true; persist()
            }
            HStack(spacing: 8) {
            Menu("크기") {
                ForEach([50, 100, 150, 200, 300], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.setScale(Double(value) / 100, at: playhead) } }
                }
            }
            Menu("회전") {
                Button("왼쪽 15°") { editLayer(layer) { $0.setRotation($0.rotation(at: playhead) - 15, at: playhead) } }
                Button("오른쪽 15°") { editLayer(layer) { $0.setRotation($0.rotation(at: playhead) + 15, at: playhead) } }
                Button("초기화") { editLayer(layer) { $0.setRotation(0, at: playhead) } }
            }
            Button("합성 편집",systemImage:"square.on.square") { beginAdvancedVisual(.mask,layer:layer) }
                .disabled(layer.locked == true || layer.hidden == true)
            Menu("투명도") {
                ForEach([25, 50, 75, 100], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.setOpacity(Double(value) / 100, at: playhead) } }
                }
            }
            Menu("속도") {
                ForEach([0.5, 1, 1.5, 2], id: \.self) { value in
                    Button(String(format: "%.1f×", value)) {
                        editLayer(layer) { updated in
                            let ratio = min(10, max(0.25, updated.clip.speed))/min(2,max(0.25,value))
                            var tracks = updated.visualTracks
                            for channel in VisualMotionChannel.allCases {
                                tracks[channel] = tracks[channel]?.map { point in
                                    var p = point; p.time *= ratio; return p
                                }
                            }
                            updated.visualTracks = tracks; updated.clip.speed = value
                        }
                    }
                }
            }
            Menu("음량") {
                ForEach([0, 25, 50, 100], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.clip.volume = Float(value) / 100 } }
                }
            }
            Button("복제", systemImage: "plus.square.on.square") {
                pushUndo(); var copy = layer; copy.clip.id = UUID()
                project.videoLayers = (project.videoLayers ?? []) + [copy]; pipSelection = copy.id; selectedTrack = .pip(copy.id)
                persist(); refreshPreview()
            }
            Button("맨 앞으로", systemImage: "square.3.layers.3d.top.filled") {
                pushUndo(); project.videoLayers = (project.videoLayers ?? []).filter { $0.id != layer.id } + [layer]; persist(); refreshPreview()
            }
            Menu(trackingOverlay ? "피사체 추적 중…" : "피사체 추적") {
                Button("작은 피사체") { trackVideoLayer(layer, boxSize: 0.1) }
                Button("중간 피사체") { trackVideoLayer(layer, boxSize: 0.2) }
                Button("큰 피사체") { trackVideoLayer(layer, boxSize: 0.4) }
            }.disabled(trackingOverlay || playhead < layer.start || playhead >= layer.start + layer.clip.duration)
            Button("위치 초기화") { editLayer(layer) { $0.x = nil; $0.y = nil; $0.motion = nil } }
            Button(layer.hidden == true ? "표시" : "숨기기", systemImage: layer.hidden == true ? "eye" : "eye.slash") {
                editLayer(layer) { $0.hidden = $0.hidden != true }
            }
            Button("삭제", role: .destructive) {
                pushUndo(); project.videoLayers?.removeAll { $0.id == layer.id }; pipSelection = nil; selectedTrack = nil; persist(); refreshPreview()
            }

            }.disabled(layer.locked == true)
        }.buttonStyle(.bordered)
    }

    // MARK: - 오디오 전용 편집 화면

    private var selectedAudioCue: AudioCue? {
        guard case .some(.cue(let id)) = selectedTrack else { return nil }
        return audioCue(id: id)
    }

    private var audioBusy: Bool { audioAssetLoading != nil || processingPitch || audioExtracting || preparingRecording || importing || advancedProcessing != nil }
    private var audioAddStart: Double { min(playhead, max(0, project.duration - 0.05)) }

    private func beginAudioMode(tab: AudioEditorTab = .home) {
        guard project.duration > 0, !overlayDraftMode, !canvasMode, !importing, !audioBusy else { return }
        pausePlayback()
        stopAudioAudition()
        switch selectedTrack {
        case .some(.cue(_)), .some(.music): break
        default:
            selectedTrack = nil; overlaySelection = nil; pipSelection = nil
            if let clip = project.clips.first(where: { playhead < clipStart($0) + $0.duration }) ?? project.clips.last {
                selectedClipID = clip.id
            }
        }
        audioSearchFocused = false
        audioTab = tab
        audioTimelineTool = nil
        audioSpeedDraft = nil
        audioOpenedFromMore = false
        audioFadeDraft = nil
        activeTool = "오디오"; inspectorOpen = true; audioMode = true
    }

    private func closeAudioMode() {
        guard !audioBusy, recorder == nil else { return }
        audioSearchFocused = false
        stopAudioAudition()
        pausePlayback()
        audioMode = false
        audioTab = .home
        persist()
    }

    private func chooseAudioTab(_ tab: AudioEditorTab) {
        guard !audioBusy, recorder == nil else { return }
        guard tab != audioTab else { return }
        stopAudioAudition()
        audioSearchFocused = false
        audioTab = tab
    }

    private func audioBack() {
        if audioTab == .home { closeAudioMode() }
        else { chooseAudioTab(.home) }
    }

    // 음원 종류에 관계없이 추가 완료 시 새 트랙을 선택하여 타임라인으로 돌아갑니다.
    private func selectAddedAudio(_ cue: AudioCue) {
        audioSearchFocused = false
        stopAudioAudition()
        audioMode = false
        audioTab = .home
        audioTimelineTool = nil
        audioSpeedDraft = nil
        audioOpenedFromMore = false
        audioFadeDraft = nil
        selectedTrack = .cue(cue.id)
        audioRevealTrackID = cue.id
        overlaySelection = nil; pipSelection = nil
        activeTool = "오디오"; inspectorOpen = true
        // 추출/복제한 트랙의 시작 위치도 바로 확인할 수 있게 합니다.
        if playhead < cue.start || playhead >= project.duration {
            seek(to: cue.start)
        } else {
            // 복제 후 또는 추출 후 기존 재생 위치가 새 트랙 밖이면 시작 위치로 이동합니다.
            if let range = audioRange(cue), playhead >= range.end { seek(to: range.start) }
        }
    }

    private func leaveAudioTrackSelection() {
        guard !audioBusy else { return }
        selectedTrack = nil
        overlaySelection = nil; pipSelection = nil
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
        audioFadeDraft = nil; audioRevealTrackID = nil
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        activeTool = "자르기"; inspectorOpen = false
    }

    private func audioPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        StickerPanelLayout.fraction(landscape ? audioLandscapePanelFraction : audioPortraitPanelFraction,
                                    available: available, landscape: landscape, translation: translation)
    }

    private func setAudioPanelFraction(_ fraction: CGFloat, landscape: Bool) {
        if landscape { audioLandscapePanelFraction = Double(fraction) }
        else { audioPortraitPanelFraction = Double(fraction) }
    }

    private func audioResizeHandle(landscape: Bool, available: CGFloat) -> some View {
        Capsule().fill(AppTheme.secondaryText.opacity(0.8))
            .frame(width: landscape ? 4 : 36, height: landscape ? 36 : 4)
            .frame(width: landscape ? 24 : nil, height: landscape ? nil : 24)
            .frame(maxWidth: landscape ? 24 : .infinity, maxHeight: landscape ? .infinity : 24)
            .background(AppTheme.surface).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($audioResizeTranslation) { value, state, transaction in
                    transaction.animation = nil
                    state = landscape ? value.translation.width : value.translation.height
                }
                .onEnded { value in
                    let translation = landscape ? value.translation.width : value.translation.height
                    setAudioPanelFraction(audioPanelFraction(landscape: landscape, available: available,
                                                              translation: translation), landscape: landscape)
                })
            .onTapGesture(count: 2) { setAudioPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("오디오 편집 패널 크기")
            .accessibilityHint("드래그하여 조절, 두 번 탭하여 기본 크기로 복원")
            .accessibilityAdjustableAction { direction in
                let delta: CGFloat
                switch direction {
                case .increment: delta = -available * 0.05
                case .decrement: delta = available * 0.05
                @unknown default: return
                }
                setAudioPanelFraction(audioPanelFraction(landscape: landscape, available: available, translation: delta), landscape: landscape)
            }
    }

    private var audioVideoPreview: some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
            playbackBar
                .disabled(recorder != nil || audioBusy)
        }
    }

    @ViewBuilder
    private func audioEditorLayout(size: CGSize) -> some View {
        let landscape = size.width > size.height
        let available = max(1, (landscape ? size.width : size.height) - 24)
        let fraction = audioPanelFraction(landscape: landscape, available: available, translation: audioResizeTranslation)
        let panel = available * fraction
        if landscape {
            HStack(spacing: 0) {
                AnyView(audioVideoPreview).frame(width: available - panel).frame(maxHeight: .infinity)
                audioResizeHandle(landscape: true, available: available)
                AnyView(audioModePanel).frame(width: panel).frame(maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                AnyView(audioVideoPreview).frame(height: available - panel).frame(maxWidth: .infinity)
                audioResizeHandle(landscape: false, available: available)
                AnyView(audioModePanel).frame(height: panel).frame(maxWidth: .infinity)
            }
        }
    }

    private var isAudioCatalogPage: Bool {
        audioTab == .music || audioTab == .effects || audioTab == .favorites
    }

    private var audioModePanel: some View {
        VStack(spacing: 0) {
            audioAddHeader
            Rectangle().fill(AppTheme.line).frame(height: 1)
            if isAudioCatalogPage {
                audioCollection
                // 곡을 바꾸거나 로딩해도 목록의 높이는 달라지지 않습니다.
                audioAuditionDock
            } else {
                ScrollView(.vertical) {
                    audioAddContent.padding(12)
                }.frame(maxHeight: .infinity).scrollDismissesKeyboard(.interactively)
            }
        }.background(AppTheme.surface)
            .foregroundStyle(AppTheme.primaryText)
            .task(id: audioPreviewPlaying) {
                guard audioPreviewPlaying else { return }
                while !Task.isCancelled, audioPreviewPlaying, !auditionScrubbing, let audition = audioPreview {
                    if audition.isPlaying {
                        audioPreviewTime = audition.currentTime
                    } else {
                        audioPreviewTime = audioPreviewDuration
                        audioPreviewPlaying = false
                        break
                    }
                    do { try await Task.sleep(for: .milliseconds(80)) } catch { break }
                }
            }
            .task(id: recorder != nil) {
                while !Task.isCancelled, let recording = recorder {
                    if !recording.isRecording { finishRecording(); break }
                    recordingElapsed = recording.currentTime
                    recording.updateMeters()
                    recordingLevel = min(1, max(0, pow(10, Double(recording.averagePower(forChannel: 0)) / 20)))
                    do { try await Task.sleep(for: .milliseconds(80)) } catch { break }
                }
            }
    }

    private var audioAddHeader: some View {
        HStack(spacing: 8) {
            if audioTab != .home {
                Button(action: audioBack) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 44)
                }.accessibilityLabel("오디오 추가 메뉴로 돌아가기")
                    .disabled(audioBusy || recorder != nil)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(audioTab.rawValue).font(.system(size: 17, weight: .bold))
                Text(audioTab == .extract ? "영상의 소리를 분리해요" : "추가 위치 " + audioAddStart.timeLabel)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            Spacer(minLength: 0)
            EditorHeaderActionButton(.cancel, label: "타임라인으로 돌아가기", action: closeAudioMode)
                .disabled(audioBusy || recorder != nil)
        }.padding(.horizontal, 10).buttonStyle(.plain)
    }

    @ViewBuilder
    private var audioAddPage: some View {
        switch audioTab {
        case .home: audioAddHome
        case .music, .effects, .favorites: EmptyView()
        case .record: audioRecordPanel
        case .importFile: audioImportPanel
        case .extract: audioExtractPanel
        }
    }

    private var audioAddContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            audioAddPage
            if audioBusy && !isAudioCatalogPage {
                HStack(spacing: 8) {
                    ProgressView().tint(AppTheme.accent)
                    Text("오디오 준비 중…").font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
                }.frame(maxWidth: .infinity)
            }
        }
    }

    private var audioAddHome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("어떤 소리를 추가할까요?")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(AudioEditorTab.sources, id: \.rawValue) { tab in
                    audioSourceCard(tab)
                }
            }
            Text("음원을 추가하면 타임라인에서 바로 길이와 음량을 조절할 수 있어요.")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private func audioSourceCard(_ tab: AudioEditorTab) -> some View {
        Button { chooseAudioTab(tab) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: tab.icon).font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(AppTheme.accent).frame(height: 27)
                Text(tab.rawValue).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.primaryText)
                Text(tab.subtitle).font(.system(size: 10))
                    .foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(audioBusy)
        .accessibilityLabel(tab.rawValue + ", " + tab.subtitle)
    }

    private func audioIDs(_ value: String) -> [String] { value.split(separator: "|").map(String.init) }

    private func toggleAudioFavorite(_ id: String) {
        var ids = audioIDs(audioFavorites)
        if ids.contains(id) { ids.removeAll { $0 == id } }
        else { ids.insert(id, at: 0) }
        audioFavorites = ids.joined(separator: "|")
    }

    private func recordAudioRecent(_ id: String) {
        audioRecent = ([id] + audioIDs(audioRecent).filter { $0 != id }).prefix(30).joined(separator: "|")
    }

    private var audioCollection: some View {
        let kind: AudioCatalogEntry.Kind? = audioTab == .music ? .music : audioTab == .effects ? .effect : nil
        let categories = ["전체"] + (audioTab == .music ? AudioCatalog.musicCategories.map { $0.0 } :
                                     audioTab == .effects ? AudioCatalog.soundCategories.map { $0.0 } : [])
        let ids: [String]? = audioTab == .favorites ? audioIDs(browseMemory.audioFavoritesScope == "즐겨찾기" ? audioFavorites : audioRecent) : nil
        let entries = AudioCatalog.filtered(kind: kind, category: audioCategory, search: audioSearch, ids: ids)
        let key = EditorBrowseKey(page: "audio:" + audioBrowsePage, category: audioCategory, search: audioSearch)
        return ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                        TextField("제목 · 분위기 검색", text: audioSearchBinding(for: audioBrowsePage)).font(.system(size: 13))
                            .focused($audioSearchFocused).submitLabel(.search)
                        if !audioSearch.isEmpty {
                            Button { audioSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel("오디오 검색 지우기")
                        }
                    }.padding(10).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                    if audioTab == .favorites {
                        HStack(spacing: 6) {
                            textSegment("즐겨찾기", selected: browseMemory.audioFavoritesScope == "즐겨찾기") { browseMemory.audioFavoritesScope = "즐겨찾기" }
                            textSegment("최근 사용", selected: browseMemory.audioFavoritesScope == "최근 사용") { browseMemory.audioFavoritesScope = "최근 사용" }
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(categories, id: \.self) { category in
                                    Button { audioCategory = category } label: {
                                        Text(category).font(.system(size: 12, weight: .medium))
                                            .padding(.horizontal, 10).frame(height: 34)
                                            .foregroundStyle(audioCategory == category ? AppTheme.accent : AppTheme.secondaryText)
                                            .background(audioCategory == category ? AppTheme.accent.opacity(0.15) : AppTheme.elevated, in: Capsule())
                                    }.buttonStyle(.plain)
                                        .accessibilityAddTraits(audioCategory == category ? .isSelected : []).id(category)
                                }
                            }.scrollTargetLayout()
                        }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "audio.categories:" + audioBrowsePage), anchor: .leading)
                    }
                    HStack {
                        Text("\(entries.count)개").font(.system(size: 11, weight: .medium))
                        Spacer()
                        Text("앱 내장 · 직접 합성한 음원").font(.system(size: 10))
                    }.foregroundStyle(AppTheme.secondaryText)
                }.id("audio.header")
                if entries.isEmpty {
                    VStack(spacing: 7) {
                    Image(systemName: audioTab == .favorites ? "star" : "magnifyingglass").font(.system(size: 25))
                    Text(audioTab == .favorites && audioSearch.isEmpty ? "아직 저장한 음원이 없어요" : "검색 결과가 없어요").font(.system(size: 12))
                    }.frame(maxWidth: .infinity).padding(22).foregroundStyle(AppTheme.secondaryText)
                }
                ForEach(entries) { entry in audioCatalogTile(entry).id(entry.id) }
            }.scrollTargetLayout().padding(12)
        }.editorBrowsePosition($browseMemory, key: key,
                              validIDs: ["audio.header"] + entries.map(\.id), preserveViewIdentity: true)
            .frame(maxHeight: .infinity).scrollDismissesKeyboard(.interactively)
    }

    private func audioCatalogTile(_ entry: AudioCatalogEntry) -> some View {
        let active = auditionEntry?.id == entry.id
        let selected = active || browseMemory.audioSelection[audioBrowsePage] == entry.id
        let favorite = audioIDs(audioFavorites).contains(entry.id)
        let tempo = entry.bpm.map { "\(Int($0)) BPM · " } ?? ""
        let duration = entry.kind == .music ? entry.duration.timeLabel : String(format: "%.2f초", entry.duration)
        let subtitle = entry.category + " · " + tempo + duration
        return HStack(spacing: 9) {
            Button { browseMemory.audioSelection[audioBrowsePage] = entry.id; playAudioAudition(entry) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(AppTheme.accent.opacity(active ? 0.23 : 0.12))
                    if audioAssetLoading == entry.id {
                        ProgressView().tint(AppTheme.accent)
                    } else {
                        Image(systemName: active && audioPreviewPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    }
                }.frame(width: 44, height: 44)
            }.buttonStyle(.plain).disabled(audioBusy || recorder != nil)
                .accessibilityLabel("\(entry.title) \(active && audioPreviewPlaying ? "일시정지" : "미리 듣기")")
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { toggleAudioFavorite(entry.id) } label: {
                Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 15))
                    .foregroundStyle(favorite ? Color.yellow : AppTheme.secondaryText).frame(width: 40, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(favorite ? "즐겨찾기 해제" : "즐겨찾기 추가")
            Button { browseMemory.audioSelection[audioBrowsePage] = entry.id; audioSearchFocused = false; insertAudioAsset(entry) } label: {
                Text("추가").font(.system(size: 12, weight: .bold))
                    .frame(width: 48, height: 34).foregroundStyle(AppTheme.accentForeground)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                    .frame(width: 52, height: 44)
            }.buttonStyle(.plain).disabled(audioBusy || recorder != nil || project.duration <= 0)
                .accessibilityLabel("\(entry.title) 타임라인에 추가")
        }.frame(height: 44).padding(8)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? AppTheme.accent : Color.clear, lineWidth: 1))
    }

    // 재생 전, 로딩, 재생, 일시정지, 정지 모두 정확히 같은 높이를 사용합니다.
    private var audioAuditionDock: some View {
        VStack(spacing: 4) {
            audioAuditionDockHeader
            audioAuditionDockWaveform
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(height: 92)
        .background(AppTheme.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(AppTheme.line).frame(height: 1)
        }
        .accessibilityIdentifier("editor.audio.previewDock")
    }

    private var audioAuditionDockHeader: some View {
        let loading = audioAssetLoading != nil
        let pending = audioAssetLoading.flatMap { id in AudioCatalog.all.first { $0.id == id } }
        let title = pending?.title ?? auditionEntry?.title ?? "미리 듣기"
        let status: String
        if loading { status = "음원 준비 중…" }
        else if auditionEntry == nil { status = "목록에서 재생 버튼을 눌러주세요" }
        else if audioPreviewPlaying { status = "미리 듣는 중" }
        else if audioPreviewDuration > 0 && audioPreviewTime >= audioPreviewDuration - 0.01 { status = "재생 완료" }
        else { status = "일시정지" }
        return HStack(spacing: 8) {
            Button {
                if let entry = auditionEntry { playAudioAudition(entry) }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(AppTheme.accent.opacity(0.14))
                    if loading {
                        ProgressView().tint(AppTheme.accent)
                    } else {
                        Image(systemName: audioPreviewPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    }
                }.frame(width: 40, height: 40)
                    .frame(width: 44, height: 44)
            }.buttonStyle(.plain)
                .disabled(auditionEntry == nil || audioBusy)
                .accessibilityLabel(audioPreviewPlaying ? "미리 듣기 일시정지" : "미리 듣기 재생")
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(status).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button {
                if let entry = auditionEntry {
                    audioSearchFocused = false
                    insertAudioAsset(entry)
                }
            } label: {
                Text("추가").font(.system(size: 12, weight: .bold))
                    .frame(width: 48, height: 34)
                    .foregroundStyle(AppTheme.accentForeground)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                    .frame(width: 52, height: 44)
            }.buttonStyle(.plain).disabled(auditionEntry == nil || audioBusy || project.duration <= 0)
                .accessibilityLabel("미리 듣는 음원을 타임라인에 추가")
            Button(action: stopAudioAudition) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 19))
                    .foregroundStyle(AppTheme.secondaryText).frame(width: 44, height: 44)
            }.buttonStyle(.plain).disabled(auditionEntry == nil || audioBusy)
                .accessibilityLabel("미리 듣기 정지")
        }.frame(height: 44)
    }

    private var audioAuditionDockWaveform: some View {
        HStack(spacing: 5) {
            Text(audioAuditionTimeLabel(audioPreviewTime))
                .frame(width: 44, alignment: .leading)
            if let url = auditionURL, audioPreviewDuration > 0 {
                AudioWaveformScrubber(url: url, sourceStart: 0, sourceLength: audioPreviewDuration,
                                      progress: audioPreviewTime / audioPreviewDuration, height: 28,
                                      onScrubbingChanged: { active in
                    handleAuditionScrubbing(active, url: url)
                }, seek: { fraction in
                    guard let audition = audioPreview, auditionURL == url else { return }
                    let target = min(audition.duration, max(0, fraction * audition.duration))
                    audition.currentTime = target
                    audioPreviewTime = target
                }).id(url)
            } else {
                // 로딩 중에도 실제 파형과 동일한 높이의 빈 영역을 유지합니다.
                RoundedRectangle(cornerRadius: 7).fill(AppTheme.background)
                    .overlay {
                        Text(audioAssetLoading == nil ? "파형 미리 보기" : "준비 중…")
                            .font(.system(size: 10)).lineLimit(1)
                    }.frame(height: 28)
            }
            Text(audioAuditionTimeLabel(audioPreviewDuration))
                .frame(width: 44, alignment: .trailing)
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(AppTheme.secondaryText)
        .frame(height: 28)
    }

    private func audioAuditionTimeLabel(_ time: Double) -> String {
        // 매우 짧은 효과음도 재생 시간을 구분할 수 있게 합니다.
        if audioPreviewDuration > 0, audioPreviewDuration < 1 {
            return String(format: "%.2f초", max(0, time))
        }
        return time.timeLabel
    }

    private func handleAuditionScrubbing(_ active: Bool, url: URL) {
        guard auditionURL == url, let audition = audioPreview else { return }
        if active {
            guard !auditionScrubbing else { return }
            auditionScrubbing = true
            auditionResumeOnScrubEnd = audioPreviewPlaying
            audition.pause()
            audioPreviewPlaying = false
        } else {
            guard auditionScrubbing else { return }
            auditionScrubbing = false
            let resume = auditionResumeOnScrubEnd
            auditionResumeOnScrubEnd = false
            if resume && audioPreviewTime < audition.duration - 0.001 {
                audioPreviewPlaying = audition.play()
            }
        }
    }

    private func stopAudioAudition() {
        auditionScrubbing = false
        auditionResumeOnScrubEnd = false
        audioPreview?.stop(); audioPreview = nil
        auditionEntry = nil; auditionURL = nil; audioPreviewPlaying = false; audioPreviewTime = 0; audioPreviewDuration = 0
    }

    private func playAudioAudition(_ entry: AudioCatalogEntry) {
        guard audioMode, !audioBusy, recorder == nil else { return }
        pausePlayback()
        if auditionEntry?.id == entry.id, let preview = audioPreview {
            if auditionScrubbing { return }
            if audioPreviewPlaying {
                preview.pause(); audioPreviewTime = preview.currentTime; audioPreviewPlaying = false
            } else {
                do { try configurePlaybackAudio() } catch { importError = error.localizedDescription; return }
                if audioPreviewTime >= preview.duration - 0.01 { preview.currentTime = 0 }
                audioPreviewTime = preview.currentTime
                audioPreviewPlaying = preview.play()
            }
            return
        }
        stopAudioAudition()
        audioAssetLoading = entry.id
        let projectID = project.id
        Task {
            defer { audioAssetLoading = nil }
            do {
                let url = try await library.prepareAudioAudition(entry, projectID: projectID)
                guard audioMode, project.id == projectID, scenePhase == .active, !showFullPreview else { return }
                pausePlayback()
                try configurePlaybackAudio()
                let preview = try AVAudioPlayer(contentsOf: url)
                preview.prepareToPlay()
                guard preview.play() else { throw ProjectError.cannotReadSelectedMedia }
                audioPreview = preview; auditionEntry = entry; auditionURL = url
                audioPreviewDuration = preview.duration; audioPreviewTime = 0; audioPreviewPlaying = true
            } catch { importError = error.localizedDescription }
        }
    }

    private func insertAudioAsset(_ entry: AudioCatalogEntry) {
        guard audioMode, !audioBusy, recorder == nil, project.duration > 0 else { return }
        pausePlayback(); stopAudioAudition()
        let start = audioAddStart, projectID = project.id
        audioAssetLoading = entry.id
        Task {
            defer { audioAssetLoading = nil }
            do {
                let file = try await library.prepareBuiltInAudio(entry, projectID: projectID)
                guard audioMode, project.id == projectID, scenePhase == .active else { return }
                // 원본 길이는 기존 음원과 동일합니다. 실제 소스 범위는 로드한 메타데이터를 따릅니다.
                recordAudioRecent(entry.id)
                addCue(AudioCue(file: file, label: entry.title, start: start,
                                volume: entry.kind == .music ? 0.25 : 1,
                                kind: entry.kind == .music ? "music" : "effect"))
                if playhead >= project.duration { seek(to: start) }
            } catch { importError = error.localizedDescription }
        }
    }

    private func audioRange(_ cue: AudioCue) -> AudioEditorRange? {
        AudioEditorRange.make(cue: cue, sourceEnd: audioSourceEnds[cue.file], sourceBeginning: audioSourceStarts[cue.file] ?? 0,
                              projectDuration: project.duration)
    }

    private var audioLaneSpans: [AudioLaneSpan] {
        editorAudioCues.compactMap { cue in
            guard let range = audioRange(cue) else { return nil }
            return AudioLaneSpan(id: cue.id, laneID: cue.laneID, start: range.start, end: range.end)
        }
    }

    private func audioLaneBounds(_ cue: AudioCue, range: AudioEditorRange) -> ClosedRange<Double>? {
        guard !editorAudioCues.contains(where: {
            $0.laneID == cue.laneID && $0.id != cue.id && $0.start < project.duration &&
            audioSourceEnds[$0.file] == nil && $0.length == nil
        }) else { return nil }
        return AudioLaneLayout.bounds(for: AudioLaneSpan(id: cue.id, laneID: cue.laneID, start: range.start, end: range.end),
                               in: audioLaneSpans, duration: project.duration)
    }

    private func normalizedAudioCue(_ cue: AudioCue, range: AudioEditorRange) -> AudioCue {
        var result = cue
        result.start = range.start
        result.sourceStart = range.sourceStart
        result.length = range.sourceLength
        return result
    }

    // 공통 툴바 위에 작은 컨트롤을 쌓지 않고 전용 설정 화면으로 교체합니다.
    private func audioDetailEditorLayout(size: CGSize, cue: AudioCue, tool: AudioEditTool) -> some View {
        audioSettingsLayout(size: size, panel: AnyView(audioDetailPanel(cue, tool: tool)))
            .onAppear { audioRevealTrackID = cue.id }
    }

    private func audioSettingsLayout(size: CGSize, panel: AnyView) -> some View {
        let landscape = size.width > size.height
        let panelHeight = size.height * 0.46
        let workspaceHeight = landscape ? size.height : size.height - panelHeight
        let expandedAudio = studioLanes.contains { lane in
            isAudioLane(lane.id) && laneHeight(lane) >= TimelineAudioLaneHeight.expanded.points &&
                lane.clips.contains(where: { $0.id == selectedTrack })
        }
        // 정밀 파형 편집 시에는 타임라인에 추가 공간을 확보하되 영상 미리보기를 남깁니다.
        let timelineSpace = min(expandedAudio ? 270 : 230, workspaceHeight * (expandedAudio ? 0.60 : 0.52))
        return Group {
            if landscape {
                HStack(spacing: 0) {
                    audioDetailWorkspace(timelineSpace: timelineSpace)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    panel.frame(width: size.width * 0.49)
                }
            } else {
                VStack(spacing: 0) {
                    audioDetailWorkspace(timelineSpace: timelineSpace)
                        .frame(maxHeight: .infinity)
                    panel.frame(height: panelHeight)
                }
            }
        }
    }

    private func audioDetailWorkspace(timelineSpace: CGFloat) -> some View {
        VStack(spacing: 0) {
            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
            playbackBar
            AnyView(timeline).frame(height: timelineSpace)
        }
    }

    private func audioDetailPanel(_ cue: AudioCue, tool: AudioEditTool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { closeAudioDetail(cue, returningToMore: audioOpenedFromMore) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(tool == .speed ? "속도 변경 취소" : "이전 오디오 편집 화면")
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.rawValue).font(.system(size: 17, weight: .bold))
                    Text(cue.label).font(.system(size: 11)).lineLimit(1).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
                if tool != .more {
                    EditorHeaderActionButton(.confirm, label: "오디오 편집 완료") { confirmAudioDetail(cue, tool: tool) }
                        .disabled(tool == .speed && !canConfirmAudioSpeed(cue))
                }
            }.padding(.horizontal, 10)
            Divider()
            ScrollView(.vertical, showsIndicators: true) {
                audioCueControls(cue, tool: tool)
                    .disabled(audioBusy || (cue.locked == true && tool != .more))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .id(tool)
            }.frame(maxHeight: .infinity)
        }.background(AppTheme.surface)
            .alert("오디오 편집", isPresented: Binding(
                get: { audioEditMessage != nil },
                set: { if !$0 { audioEditMessage = nil } }
            )) {
                Button("확인", role: .cancel) { audioEditMessage = nil }
            } message: {
                Text(audioEditMessage ?? "")
            }
    }

    private func closeAudioDetail(_ cue: AudioCue, returningToMore: Bool = false) {
        audioFadeDraft = nil
        audioSpeedDraft = nil
        audioOpenedFromMore = false
        audioTimelineTool = returningToMore ? .more : nil
        audioRevealTrackID = cue.id
    }

    private func audioSpeedMaximumDuration(_ cue: AudioCue) -> Double {
        guard let range = audioRange(cue), let gap = audioLaneBounds(cue, range: range) else { return 0 }
        return max(0, gap.upperBound - range.start)
    }

    private func canConfirmAudioSpeed(_ cue: AudioCue) -> Bool {
        guard !audioBusy, cue.locked != true, let draft = audioSpeedDraft, let range = audioRange(cue),
              draft.matches(cue: cue, range: range) else { return false }
        return draft.fits(maximumDuration: audioSpeedMaximumDuration(cue))
    }

    private func confirmAudioDetail(_ cue: AudioCue, tool: AudioEditTool) {
        if tool == .speed {
            guard canConfirmAudioSpeed(cue), let draft = audioSpeedDraft else { return }
            if draft.hasChanges && !changeAudioSpeed(cue, to: draft.rate) {
                audioEditMessage = "클립의 위치나 길이가 바뀌었어요. 다시 확인해 주세요."
                return
            }
        }
        closeAudioDetail(cue, returningToMore: audioOpenedFromMore)
    }

    private func audioTimelinePanel(_ cue: AudioCue) -> some View {
        VStack(spacing: 4) {
            audioTrackHeader(cue.label, subtitle: originalAudioStatus(cue))
            Text(cue.locked == true ? "더보기에서 잠금을 해제할 수 있어요."
                 : cue.kind == "original" ? "영상과 함께 이동 · 분할 · 속도 변경"
                 : "클립 꾹 누르고 좌우: 위치 이동 · 양끝 손잡이: 길이 조절")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
            audioQuickActions(cue)
        }.padding(.vertical, 4).background(AppTheme.background)
            .alert("오디오 편집", isPresented: Binding(
                get: { audioEditMessage != nil },
                set: { if !$0 { audioEditMessage = nil } }
            )) {
                Button("확인", role: .cancel) { audioEditMessage = nil }
            } message: {
                Text(audioEditMessage ?? "")
            }
    }

    private func audioTrackHeader(_ title: String, subtitle: String) -> some View {
        HStack(spacing: 6) {
            Button(action: leaveAudioTrackSelection) {
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                    .frame(width: 40, height: 42)
            }.accessibilityLabel("기본 편집 메뉴로 돌아가기").disabled(audioBusy)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { beginAudioMode() } label: {
                Label("추가", systemImage: "plus").font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10).frame(height: 34)
                    .foregroundStyle(AppTheme.accentForeground)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                    .frame(minHeight: 44)
            }.accessibilityLabel("새 오디오 추가").disabled(audioBusy)
        }.padding(.horizontal, 8).buttonStyle(.plain)
    }

    private func toggleAudioTimelineTool(_ tool: AudioEditTool) {
        pausePlayback()
        audioOpenedFromMore = audioTimelineTool == .more && tool != .more
        audioSpeedDraft = nil
        audioFadeDraft = nil
        if tool == .speed, let cue = selectedAudioCue {
            guard !project.isLinkedOriginalAudio(cue.id) else { return }
            guard let range = audioRange(cue) else {
                audioEditMessage = "오디오 길이를 불러온 후 속도를 변경할 수 있어요."
                return
            }
            audioSpeedDraft = AudioSpeedDraft(cue: cue, range: range)
        }
        audioTimelineTool = tool
        audioRevealTrackID = selectedAudioCue?.id
    }

    private func audioQuickActions(_ cue: AudioCue) -> some View {
        let locked = cue.locked == true
        let linked = project.isLinkedOriginalAudio(cue.id)
        return HStack(spacing: 0) {
            audioQuickButton("음량", icon: "speaker.wave.2", selected: audioTimelineTool == .volume) {
                toggleAudioTimelineTool(.volume)
            }.disabled(locked || audioBusy)
            audioQuickButton("분할", icon: "scissors") { splitAudioCue(cue) }
                .disabled(linked || locked || audioBusy || !canSplitAudio(cue))
                .accessibilityHint("재생 위치가 오디오 트랙 안에 있을 때 분할할 수 있습니다.")
            audioQuickButton("페이드", icon: "waveform.path", selected: audioTimelineTool == .fade) {
                toggleAudioTimelineTool(.fade)
            }.disabled(locked || audioBusy)
            audioQuickButton("속도", icon: "speedometer", selected: audioTimelineTool == .speed) {
                toggleAudioTimelineTool(.speed)
            }.disabled(linked || locked || audioBusy)
            if linked {
                audioQuickButton("연결 해제", icon: "link", selected: true) { detachOriginalAudio(cue) }
                    .disabled(locked || audioBusy)
            } else if let owner = project.detachedOriginalOwner(for: cue) {
                audioQuickButton("재연결", icon: "link.badge.plus") { requestOriginalAudioReconnect(clipID: owner, preferredCueID: cue.id) }
                    .disabled(locked || audioBusy || project.detachedOriginalAudio(for: owner).contains(where: { $0.locked == true }))
            } else {
                audioQuickButton("복제", icon: "plus.square.on.square") { duplicateAudioCue(cue) }
                    .disabled(locked || audioBusy)
                    .accessibilityHint("같은 트랙의 비어 있는 뒤쪽 구간에 복제합니다.")
            }
            audioQuickButton("삭제", icon: "trash", destructive: true) { deleteAudioCue(cue) }
                .disabled(locked || audioBusy)
            audioQuickButton("더보기", icon: "ellipsis") { toggleAudioTimelineTool(.more) }
                .disabled(audioBusy)
        }.padding(.horizontal, 4).padding(.vertical, 3)
    }

    private func audioQuickLabel(_ title: String, icon: String, selected: Bool = false, destructive: Bool = false) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold))
            Text(title).font(.system(size: 10, weight: selected ? .bold : .medium)).lineLimit(1)
                .minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(selected ? AppTheme.accent : destructive ? Color.red : AppTheme.primaryText)
            .background(selected ? AppTheme.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
    }

    private func audioQuickButton(_ title: String, icon: String, selected: Bool = false, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            audioQuickLabel(title, icon: icon, selected: selected, destructive: destructive)
        }.buttonStyle(.plain).frame(maxWidth: .infinity)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // 메뉴의 동작 대상과 현재 상태를 설명하는 독립 설정 목록입니다.
    private func audioMoreSettings(_ cue: AudioCue) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            audioMoreSectionTitle("선택한 오디오")
            VStack(spacing: 0) {
                if cue.kind == "original" {
                    audioMoreRow(audioExtracting ? "분리 중…" : "연결 해제", subtitle: "원본 소리를 별도 오디오로 만들어 이동·속도·음성 변조 편집",
                                 icon: "link") { detachOriginalAudio(cue) }
                        .disabled(cue.locked == true || audioBusy)
                } else {
                    if let owner = project.detachedOriginalOwner(for: cue) {
                        audioMoreRow("재연결", subtitle: "원래 영상으로 돌아가 영상과 함께 편집",
                                     icon: "link.badge.plus") { requestOriginalAudioReconnect(clipID: owner, preferredCueID: cue.id) }
                            .disabled(cue.locked == true || audioBusy || project.detachedOriginalAudio(for: owner).contains(where: { $0.locked == true }))
                        Divider()
                        audioMoreRow("복제", subtitle: "같은 트랙 뒤의 빈 구간에 오디오 복제",
                                     icon: "plus.square.on.square") { duplicateAudioCue(cue) }
                            .disabled(cue.locked == true || audioBusy)
                        Divider()
                    }
                    audioMoreRow("음성 변조 · 소음 완화", subtitle: "목소리를 높이거나 낮추고 배경 잡음 줄이기",
                                 icon: "mic", disclosure: true) { toggleAudioTimelineTool(.voice) }
                        .disabled(cue.locked == true || audioBusy)
                }
                Divider()
                audioMoreRow("구간별 음량 (키프레임)", subtitle: "재생 위치마다 음량을 지정해 중간 소리도 조절",
                             icon: "diamond", disclosure: true) { toggleAudioTimelineTool(.keyframe) }
                    .disabled(cue.locked == true)
                if cue.kind == "music" {
                    Divider()
                    audioMoreRow("목소리가 나올 때 음악 줄이기", subtitle: "내레이션이 있는 동안 선택한 배경음악을 자동으로 낮춤",
                                 icon: "speaker.wave.1", status: cue.duckUnderVoice == true ? "켜짐" : "꺼짐") {
                        updateAudioCue(cue.id) { $0.duckUnderVoice = $0.duckUnderVoice != true }
                    }.disabled(cue.locked == true)
                }
            }.background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
            audioMoreSectionTitle("클립 배치 · 보호")
            VStack(spacing: 0) {
                if cue.kind != "original" {
                    audioMoreRow("재생 위치로 이동", subtitle: "클립의 시작점을 현재 재생 위치에 맞춤",
                                 icon: "arrow.left.arrow.right") { moveAudioCueToPlayhead(cue) }
                        .disabled(cue.locked == true)
                    Divider()
                }
                audioMoreRow("음소거", subtitle: "클립을 삭제하지 않고 소리만 끄기",
                             icon: cue.muted == true ? "speaker.slash" : "speaker.wave.2",
                             status: cue.muted == true ? "켜짐" : "꺼짐") {
                    updateAudioCue(cue.id) { $0.muted = $0.muted != true }
                }.disabled(cue.locked == true)
                Divider()
                audioMoreRow("클립 잠금", subtitle: "실수로 이동, 분할, 삭제하거나 수정하지 못하도록 보호",
                             icon: cue.locked == true ? "lock.fill" : "lock.open",
                             status: cue.locked == true ? "잠김" : "해제") {
                    updateAudioCue(cue.id, allowLocked: true, refresh: false) { $0.locked = $0.locked != true }
                }
            }.background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func audioMoreSectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 3)
    }

    private func audioMoreRow(_ title: String, subtitle: String, icon: String,
                              status: String? = nil, disclosure: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium))
                    .foregroundStyle(AppTheme.accent).frame(width: 32, height: 42)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.primaryText)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if let status {
                    Text(status).font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(AppTheme.accent.opacity(0.12), in: Capsule())
                } else if disclosure {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }.padding(.horizontal, 10).padding(.vertical, 8)
                .frame(minHeight: 58).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func audioLegacyTimelinePanel(_ file: String) -> some View {
        VStack(spacing: 4) {
            audioTrackHeader("배경 음악", subtitle: "이전 버전 오디오")
            ScrollView(.vertical) { audioLegacyMusicPanel(file).padding(6) }.frame(maxHeight: 166)
        }.padding(.horizontal, 8).padding(.vertical, 4).background(AppTheme.background)
    }

    private func audioProjectWaveform(file: String, title: String, range: AudioEditorRange) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: "waveform").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(range.duration.timeLabel).font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
            }
            AudioWaveformScrubber(url: library.projectFile(file, projectID: project.id),
                                  sourceStart: range.sourceStart, sourceLength: range.sourceLength,
                                  progress: range.fraction(at: playhead), seek: { fraction in
                stopAudioAudition(); seek(to: range.time(at: fraction))
            }).disabled(audioBusy || recorder != nil)
            HStack {
                Text(range.start.timeLabel)
                Spacer()
                Button {
                    stopAudioAudition()
                    if !wantsPlayback && (playhead < range.start || playhead >= range.end) { seek(to: range.start) }
                    togglePlayback()
                } label: {
                    Image(systemName: wantsPlayback ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 28)).foregroundStyle(AppTheme.accent)
                }.disabled(previewLoading || audioBusy || recorder != nil)
                    .accessibilityLabel(wantsPlayback ? "프로젝트 일시정지" : "프로젝트에서 듣기")
                Spacer()
                Text(range.end.timeLabel)
            }.font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
        }.padding(10).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
    }

    @ViewBuilder
    private func audioCueControls(_ cue: AudioCue, tool: AudioEditTool) -> some View {
        switch tool {
        case .volume:
            VStack(alignment: .leading, spacing: 12) {
                AudioValueSlider(title: "클립 음량", value: Double(cue.volume), bounds: 0...1, step: 0.01,
                                 format: { "\(Int(($0 * 100).rounded()))%" }) { value in
                    updateAudioCue(cue.id) { $0.volume = Float(value) }
                }
                HStack(spacing: 6) {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { percent in
                        textSegment("\(percent)%", selected: abs(Double(cue.volume) - Double(percent) / 100) < 0.005) {
                            updateAudioCue(cue.id) { $0.volume = Float(percent) / 100 }
                        }
                    }
                }
                Text("이 클립의 소리만 바뀝니다. 조절 후 상단의 재생 버튼으로 확인하세요.")
                    .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
        case .fade:
            if let range = audioRange(cue) {
                let fades = cue.fadeDurations(for: range.duration)
                AudioFadeSettings(range: range, fadeIn: fades.0, fadeOut: fades.1,
                                  preview: { incoming, outgoing in
                    audioFadeDraft = (cue.id, incoming, outgoing)
                }) { incoming, outgoing in
                    audioFadeDraft = nil
                    updateAudioCue(cue.id) {
                        $0.fadeInDuration = incoming > 0 ? incoming : nil
                        $0.fadeOutDuration = outgoing > 0 ? outgoing : nil
                    }
                }.onDisappear { if audioFadeDraft?.id == cue.id { audioFadeDraft = nil } }
            } else {
                Text("오디오 길이를 불러온 후 조절할 수 있어요.").font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        case .speed:
            if let draft = audioSpeedDraft, let range = audioRange(cue) {
                if draft.matches(cue: cue, range: range) {
                    AudioSpeedSettings(draft: draft, maximumDuration: audioSpeedMaximumDuration(cue)) { value in
                        audioSpeedDraft?.selectRate(value)
                    }
                } else {
                    Text("오디오 구간이 변경되었어요. 속도 설정을 다시 열어 주세요.")
                        .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                }
            } else {
                Text("오디오 길이를 불러온 후 조절할 수 있어요.").font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        case .more:
            audioMoreSettings(cue)
        case .voice:
            VStack(alignment: .leading, spacing: 10) {
                Text("음성 변조").font(.system(size: 12, weight: .semibold))
                audioChoiceRow([("낮게 −8", -8), ("낮게 −4", -4), ("원본", 0), ("높게 +4", 4), ("높게 +8", 8)],
                               current: cue.pitchSemitones ?? 0) { applyPitch(to: cue, semitones: $0) }
                Text("소음 완화").font(.system(size: 12, weight: .semibold))
                audioChoiceRow([("끄기", 0), ("약하게", 0.35), ("보통", 0.65), ("강하게", 1)],
                               current: cue.noiseReduction ?? 0) { applyNoiseReduction(to: cue, amount: $0) }
                Text("원본을 보존하는 기존 오프라인 오디오 처리 기능이에요.").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
            }
        case .keyframe: audioKeyframeControls(cue)
        }
    }

    private func audioChoiceRow(_ options: [(String, Double)], current: Double, action: @escaping (Double) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(options, id: \.0) { label, value in
                    Button { action(value) } label: {
                        Text(label).font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).frame(height: 38)
                            .foregroundStyle(abs(current - value) < 0.001 ? AppTheme.accent : AppTheme.secondaryText)
                            .background(abs(current - value) < 0.001 ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                                        in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func updateAudioCue(_ id: UUID, allowLocked: Bool = false, refresh: Bool = true, _ change: (inout AudioCue) -> Void) {
        guard !audioBusy, var cue = audioCue(id: id), allowLocked || cue.locked != true else { return }
        let previous = cue
        change(&cue)
        guard cue != previous else { return }
        pushUndo(); project.storeAudioCueSettings(cue); persist()
        if refresh { refreshPreview() }
    }

    private func canSplitAudio(_ cue: AudioCue) -> Bool {
        guard !project.isLinkedOriginalAudio(cue.id), let range = audioRange(cue), let sourceEnd = audioSourceEnds[cue.file] else { return false }
        let normalized = normalizedAudioCue(cue, range: range)
        return playhead > range.start + 0.05 && playhead < range.end - 0.05 &&
            normalized.split(at: playhead, sourceEnd: sourceEnd) != nil
    }

    private func splitAudioCue(_ cue: AudioCue) {
        guard !audioBusy, cue.locked != true, canSplitAudio(cue), let range = audioRange(cue),
              let end = audioSourceEnds[cue.file],
              let (left, right) = normalizedAudioCue(cue, range: range).split(at: playhead, sourceEnd: end),
              let index = project.cues?.firstIndex(where: { $0.id == cue.id }) else { return }
        pausePlayback(); pushUndo()
        project.cues?.replaceSubrange(index...index, with: [left, right])
        // 두 클립은 동일한 트랙 키를 사용하므로 행 순서와 스크롤 위치를 유지합니다.
        selectedTrack = .cue(right.id)
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
        persist(); refreshPreview()
    }

    private func duplicateAudioCue(_ cue: AudioCue) {
        guard !audioBusy, !project.isLinkedOriginalAudio(cue.id), cue.locked != true else { return }
        guard let range = audioRange(cue) else {
            audioEditMessage = "오디오 길이를 불러온 후 복제할 수 있어요."
            return
        }
        guard audioLaneBounds(cue, range: range) != nil else {
            audioEditMessage = "같은 트랙의 클립 범위를 확인할 수 없거나 서로 겹쳐 있어요."
            return
        }
        guard let start = AudioLaneLayout.firstFreeStart(after: range.end, length: range.duration,
                                                        laneID: cue.laneID, in: audioLaneSpans, duration: project.duration) else {
            audioEditMessage = "같은 트랙 뒤쪽에 클립 전체를 복제할 공간이 없어요. 다른 클립을 이동하거나 영상 길이를 늘려 주세요."
            return
        }
        var copy = normalizedAudioCue(cue, range: range)
        copy.id = UUID()
        copy.trackID = cue.laneID
        copy.start = start
        addCue(copy)
    }

    private func deleteAudioCue(_ cue: AudioCue) {
        guard !audioBusy, cue.locked != true, audioCue(id: cue.id) == cue else { return }
        pausePlayback(); pushUndo()
        if project.isLinkedOriginalAudio(cue.id) {
            project.disconnectOriginalAudio(id: cue.id)
        } else {
            project.cues?.removeAll { $0.id == cue.id }
        }
        let sibling = editorAudioCues.filter { $0.laneID == cue.laneID }
            .min(by: { abs($0.start - cue.start) < abs($1.start - cue.start) })
        if sibling == nil {
            project.timelineTrackOrder?.removeAll { $0 == TrackKind.cue(cue.laneID).storageID }
        }
        selectedTrack = sibling.map { .cue($0.id) }
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
        persist(); refreshPreview()
    }

    private func moveAudioCueToPlayhead(_ cue: AudioCue) {
        guard !audioBusy, !project.isLinkedOriginalAudio(cue.id), cue.locked != true, let range = audioRange(cue) else { return }
        let target = audioAddStart
        guard let gap = audioLaneBounds(cue, range: range),
              target >= gap.lowerBound - AudioLaneLayout.tolerance,
              target + range.duration <= gap.upperBound + AudioLaneLayout.tolerance else {
            audioEditMessage = "이 위치에는 클립 전체가 들어갈 공간이 없어요. 재생 위치를 같은 트랙의 빈 구간으로 옮겨 주세요."
            return
        }
        updateAudioCue(cue.id) {
            $0 = normalizedAudioCue($0, range: range)
            $0.start = target
        }
    }

    private func changeAudioSpeed(_ cue: AudioCue, to rate: Double) -> Bool {
        guard !audioBusy, !project.isLinkedOriginalAudio(cue.id), cue.locked != true, rate.isFinite, (0.25...2).contains(rate),
              let range = audioRange(cue), let gap = audioLaneBounds(cue, range: range),
              range.start + range.sourceLength / rate <= gap.upperBound + AudioLaneLayout.tolerance else { return false }
        updateAudioCue(cue.id) {
            $0 = normalizedAudioCue($0, range: range)
            $0.speed = rate
        }
        return true
    }

    private func audioActionTile(_ title: String, icon: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 11, weight: .medium)).lineLimit(2)
                .foregroundStyle(destructive ? Color.red : AppTheme.primaryText)
                .frame(maxWidth: .infinity, minHeight: 43)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
    }

    private func audioKeyframeControls(_ cue: AudioCue) -> some View {
        let range = audioRange(cue)
        let inside = range.map { playhead >= $0.start - AudioLaneLayout.tolerance && playhead <= $0.end + AudioLaneLayout.tolerance } == true
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("음량 키프레임").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(range.map { TimelineAudioAnnotations(cue: cue, range: $0).keyframes.count } ?? 0)개")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            Text(inside ? "현재 위치의 음량을 지정하세요. 주황색 다이아몬드를 탭하면 기존 지점으로 이동합니다."
                        : "시간 눈금을 탭하거나 타임라인을 좌우로 드래그해 오디오 구간으로 이동하세요.")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            if let range, inside {
                let sourceTime = range.sourceStart + range.sourceLength * range.fraction(at: playhead)
                let value = cue.volumeMultiplier(at: sourceTime)
                HStack {
                    Text(String(format: "클립 내 %.2f초", range.duration * range.fraction(at: playhead)))
                    Spacer()
                    Text("현재 \(Int((value * 100).rounded()))%")
                }.font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(AppTheme.accent)
            }
            HStack(spacing: 4) {
                ForEach([0, 25, 50, 75, 100], id: \.self) { value in
                    textSegment("\(value)%", selected: false) {
                        guard let range else { return }
                        let sourceTime = range.sourceStart + range.sourceLength * range.fraction(at: playhead)
                        updateAudioCue(cue.id) { $0.setVolumePoint(at: sourceTime, value: Double(value) / 100) }
                    }
                }
            }.disabled(!inside)
            Button(role: .destructive) { updateAudioCue(cue.id) { $0.volumePoints = nil } } label: {
                Label("키프레임 전체 삭제", systemImage: "trash").font(.system(size: 11))
            }.buttonStyle(.bordered).disabled(cue.volumePoints?.isEmpty != false)
        }
    }

    private func audioLegacyMusicPanel(_ file: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("이전 버전의 배경 음악을 일반 오디오 트랙으로 변환하면 모든 편집 기능을 사용할 수 있어요.")
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            Button("오디오 트랙으로 변환") { convertLegacyMusic(file) }
                .buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(audioBusy || audioDurations[file] == nil)
            HStack {
                Button("현재 위치로 이동") {
                    pushUndo(); project.musicStart = audioAddStart; persist(); refreshPreview()
                }.buttonStyle(.bordered)
                Button("제거", role: .destructive) {
                    pushUndo(); project.musicFile = nil; project.musicStart = nil; selectedTrack = nil; persist(); refreshPreview()
                }.buttonStyle(.bordered)
            }.disabled(audioBusy)
            if let duration = audioDurations[file], duration > 0 {
                let start = project.musicStart ?? 0
                let length = max(0, min(duration, project.duration - start))
                if length > 0 {
                    audioProjectWaveform(file: file, title: "배경 음악", range: AudioEditorRange(start: start, duration: length,
                                         sourceStart: audioSourceStarts[file] ?? 0, sourceLength: length))
                }
            }
        }
    }

    private func convertLegacyMusic(_ file: String) {
        guard !audioBusy, project.musicFile == file, let duration = audioDurations[file], duration > 0 else { return }
        let cue = AudioCue(file: file, label: "배경 음악", start: project.musicStart ?? 0,
                           sourceStart: audioSourceStarts[file] ?? 0, length: duration, volume: 0.25, kind: "music")
        pushUndo()
        project.musicFile = nil; project.musicStart = nil
        project.cues = (project.cues ?? []) + [cue]
        if let order = project.timelineTrackOrder { project.timelineTrackOrder = order.map { $0 == "music" ? TrackKind.cue(cue.id).storageID : $0 } }
        selectAddedAudio(cue)
        persist(); refreshPreview()
    }

    private var audioRecordPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Image(systemName: "mic.fill").font(.system(size: 27)).foregroundStyle(recorder == nil ? AppTheme.accent : .red)
                VStack(alignment: .leading, spacing: 4) {
                    Text(recorder == nil ? "내레이션 녹음" : "녹음 중").font(.system(size: 15, weight: .semibold))
                    Text("시작 위치 " + (recorder == nil ? playhead : recordingStart).timeLabel).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                Text(recordingElapsed.timeLabel).font(.system(size: 18, weight: .bold, design: .monospaced))
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(AppTheme.elevated)
                    Capsule().fill(recorder == nil ? AppTheme.secondaryText : .red)
                        .frame(width: geometry.size.width * recordingLevel)
                }
            }.frame(height: 10).accessibilityLabel("마이크 입력 레벨")
            Button {
                if recorder != nil { finishRecording() }
                else { Task { await beginRecording() } }
            } label: {
                Label(recorder == nil ? "녹음 시작" : "녹음 완료", systemImage: recorder == nil ? "record.circle" : "stop.circle.fill")
                    .font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.white).background(Color.red, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).disabled(preparingRecording || (recorder == nil && (audioBusy || playhead >= project.duration - 0.05)))
            Text("현재 재생 위치부터 녹음합니다. 영상 재생은 녹음 중 일시 정지되며, 영상 끝을 넘지 않도록 자동 종료합니다.")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
    }

    private var audioImportPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("나만의 오디오", systemImage: "folder").font(.system(size: 14, weight: .semibold))
            Text("파일 앱에서 음악이나 효과음을 선택하세요. 원본 파일은 수정하지 않습니다.")
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            audioActionTile("음악 파일 가져오기", icon: "music.note") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "music"; showMusicPicker = true
            }
            audioActionTile("효과음 파일 가져오기", icon: "waveform") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "effect"; showMusicPicker = true
            }
            Text("가져온 파일의 사용 권한은 사용자가 확인해야 합니다.").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
        }.disabled(audioBusy || recorder != nil)
    }

    private var audioExtractPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("다른 영상에서 소리 가져오기").font(.system(size: 14, weight: .semibold))
            Text("현재 프로젝트의 원본 소리는 이미 타임라인에 있어요. 그 클립을 선택하고 연결 해제하면 별도로 편집할 수 있습니다.")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            audioActionTile("기기의 다른 영상에서 추출", icon: "film") {
                pausePlayback(); stopAudioAudition(); audioImportKind = "extracted"; showMusicPicker = true
            }.disabled(audioBusy)
        }
    }

    private func videoHasOriginalAudio(_ clip: EditClip) -> Bool {
        guard let end = audioSourceEnds[clip.fileName] else { return false }
        return end > clip.start && (audioSourceStarts[clip.fileName] ?? 0) < clip.end
    }

    private func originalAudioStatus(_ cue: AudioCue) -> String {
        let state: String
        if cue.kind == "original" { state = "영상과 연결됨" }
        else if cue.kind == "originalDetached" {
            state = project.detachedOriginalOwner(for: cue) == nil ? "분리된 원본 오디오" : "영상 연결 해제됨"
        } else { state = "오디오 클립" }
        if cue.locked == true { return state + " · 잠김" }
        if cue.muted == true { return state + " · 음소거" }
        return state
    }

    @ViewBuilder
    private func originalAudioVideoButton(_ clip: EditClip) -> some View {
        if clip.originalAudioDetached == true {
            let related = project.detachedOriginalAudio(for: clip.id)
            mainClipAction(related.isEmpty ? "소리 복원" : "재연결", icon: "link.badge.plus") {
                requestOriginalAudioReconnect(clipID: clip.id)
            }.disabled(audioBusy || related.contains(where: { $0.locked == true }))
                .accessibilityIdentifier("editor.video.reconnectOriginal")
        } else if let cue = audioCue(id: clip.id) {
            mainClipAction(audioExtracting ? "분리 중…" : "연결 해제", icon: "link") {
                detachOriginalAudio(cue)
            }.disabled(audioBusy || cue.locked == true)
                .accessibilityIdentifier("editor.video.detachOriginal")
        } else {
            mainClipAction("캔버스", icon: "rectangle") { openMainClipGlobalTool("캔버스") }
        }
    }

    private func makeOriginalAudioReconnectRequest(clipID: UUID, preferredCueID: UUID?) -> OriginalAudioReconnectRequest? {
        guard project.clips.contains(where: { $0.id == clipID && $0.originalAudioDetached == true }),
              let expected = project.originalAudioCandidate(id: clipID),
              audioSourceEnds[expected.file] != nil,
              let targetRange = audioRange(expected) else { return nil }
        let related = project.detachedOriginalAudio(for: clipID)
        guard !related.contains(where: { $0.locked == true }) else { return nil }
        let chosen: AudioCue?
        if let preferredCueID {
            guard let audio = related.first(where: { $0.id == preferredCueID }) else { return nil }
            chosen = audio
        } else {
            chosen = related.first(where: { $0.id == clipID }) ?? related.first
        }
        guard let chosen else {
            return OriginalAudioReconnectRequest(clipID: clipID, preferredCueID: nil, expected: expected, related: [],
                sourceOffset: nil, requiresConfirmation: true,
                message: "선택한 영상의 원본 소리를 다시 활성화합니다. 기존 독립 오디오나 배경 음악은 유지되며, 재생 구간이 겹치면 함께 들릴 수 있습니다.")
        }
        let offset: Double?
        if let stored = chosen.originalAudioSourceOffset, stored.isFinite { offset = stored }
        else if let extractedStart = audioSourceStarts[chosen.file], let originalStart = audioSourceStarts[expected.file] {
            offset = extractedStart - originalStart
        } else { offset = nil }

        let timingMatches: Bool
        if audioSourceEnds[chosen.file] != nil, let offset, let actual = audioRange(chosen) {
            // AAC 추출 과정의 수 밀리초 차이는 실제 시간 편집으로 보지 않습니다.
            let tolerance = 0.035
            timingMatches = abs(actual.start - targetRange.start) <= tolerance &&
                abs(actual.sourceStart - offset - targetRange.sourceStart) <= tolerance &&
                abs(actual.sourceLength - targetRange.sourceLength) <= tolerance &&
                abs(chosen.speed - expected.speed) <= 0.000001
        } else { timingMatches = false }
        let hasProcessing = related.contains {
            $0.pitchOriginalFile != nil || ($0.pitchSemitones ?? 0) != 0 ||
            ($0.noiseReduction ?? 0) != 0 || $0.duckUnderVoice == true
        }
        var warnings = ["오디오의 위치·길이·속도가 현재 영상에 맞춰집니다."]
        if related.count > 1 {
            warnings.append("분리된 오디오 \(related.count)개가 하나의 원본 소리로 바뀝니다. 기준 조각의 음량·페이드 설정만 유지됩니다.")
        } else {
            warnings.append("음량과 페이드는 유지합니다.")
        }
        if hasProcessing { warnings.append("음성 변조·소음 완화 등 원본 연결에서 지원하지 않는 설정은 해제됩니다.") }
        if offset == nil && chosen.volumePoints?.isEmpty == false { warnings.append("이전 음원의 시간축을 확인할 수 없어 일부 음량 키프레임은 유지할 수 없습니다.") }
        return OriginalAudioReconnectRequest(clipID: clipID, preferredCueID: chosen.id, expected: expected, related: related,
            sourceOffset: offset, requiresConfirmation: related.count > 1 || !timingMatches || hasProcessing,
            message: warnings.joined(separator: "\n\n"))
    }

    private func requestOriginalAudioReconnect(clipID: UUID, preferredCueID: UUID? = nil) {
        guard !audioBusy else { return }
        guard let request = makeOriginalAudioReconnectRequest(clipID: clipID, preferredCueID: preferredCueID) else {
            audioLinkError = "원본 영상이나 오디오 구간을 확인할 수 없어요. 잠긴 오디오가 있다면 먼저 잠금을 해제해 주세요."
            return
        }
        pausePlayback(); stopAudioAudition()
        if request.requiresConfirmation {
            audioReconnectRequest = request
            showAudioReconnectConfirmation = true
        } else {
            completeOriginalAudioReconnect(request)
        }
    }

    private func selectOriginalAudioWithoutSeeking(_ id: UUID) {
        selectedTrack = .cue(id)
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false; audioFadeDraft = nil
        audioRevealTrackID = id
        overlaySelection = nil; pipSelection = nil
        activeTool = "오디오"; inspectorOpen = true
    }

    private func completeOriginalAudioReconnect(_ request: OriginalAudioReconnectRequest) {
        audioReconnectRequest = nil
        showAudioReconnectConfirmation = false
        guard !audioBusy,
              makeOriginalAudioReconnectRequest(clipID: request.clipID, preferredCueID: request.preferredCueID) == request else {
            audioLinkError = "오디오 상태가 변경되었어요. 다시 선택해 주세요."
            return
        }
        let previousOrder = studioLanes.map { $0.id.storageID }
        let originalLane = TrackKind.cue(project.id)
        let detachedLane = TrackKind.cue(request.clipID)
        let selectedRelated = request.related.contains { selectedTrack == .cue($0.id) }
        var updated = project
        guard updated.reconnectOriginalAudio(id: request.clipID, preferredCueID: request.preferredCueID,
                                             sourceOffset: request.sourceOffset) else {
            audioLinkError = "원본 오디오를 재연결하지 못했어요."
            return
        }
        updated.timelineTrackOrder = TimelineTrackOrder.reconnecting(detachedLane.storageID,
            to: originalLane.storageID, in: previousOrder)
        pausePlayback(); stopAudioAudition(); pushUndo()
        project = updated
        if !previousOrder.contains(originalLane.storageID), let height = audioLaneHeights[detachedLane] {
            audioLaneHeights[originalLane] = height
        }
        if selectedRelated { selectOriginalAudioWithoutSeeking(request.clipID) }
        persist(); refreshPreview()
    }

    private func detachOriginalAudio(_ cue: AudioCue) {
        guard !audioBusy, cue.locked != true, project.isLinkedOriginalAudio(cue.id),
              let visibleRange = audioRange(cue) else { return }
        pausePlayback(); stopAudioAudition()
        audioExtracting = true
        let projectID = project.id
        let sourceURL = library.projectFile(cue.file, projectID: projectID)
        let name = "original_audio_\(UUID().uuidString).m4a"
        let destination = library.projectFile(name, projectID: projectID)
        Task {
            defer { audioExtracting = false }
            do {
                let asset = AVURLAsset(url: sourceURL)
                guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let available = try await source.load(.timeRange)
                guard available.start.seconds.isFinite, available.duration.seconds.isFinite, available.duration.seconds > 0 else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let composition = AVMutableComposition()
                guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw ExportError.cannotCreateTrack
                }
                // 전체 오디오를 보존하여 연결 해제 뒤에도 트림 손잡이로 원본 구간을 늘릴 수 있습니다.
                try track.insertTimeRange(available, of: source, at: .zero)
                guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
                    throw ExportError.exportFailed
                }
                exporter.outputURL = destination
                exporter.outputFileType = .m4a
                await withCheckedContinuation { continuation in exporter.exportAsynchronously { continuation.resume() } }
                guard exporter.status == .completed else { throw exporter.error ?? ExportError.exportFailed }
                let exported = AVURLAsset(url: destination)
                guard let exportedTrack = try await exported.loadTracks(withMediaType: .audio).first else {
                    throw ProjectError.cannotReadSelectedMedia
                }
                let exportedRange = try await exportedTrack.load(.timeRange)
                guard exportedRange.start.seconds.isFinite, exportedRange.end.seconds.isFinite, exportedRange.duration.seconds > 0,
                      project.id == projectID, project.isLinkedOriginalAudio(cue.id),
                      audioCue(id: cue.id) == cue, audioRange(cue) == visibleRange else { throw AudioPitchError.changed }
                var detached = normalizedAudioCue(cue, range: visibleRange)
                let offset = exportedRange.start.seconds - available.start.seconds
                detached.file = name
                detached.label = cue.label + " · 분리됨"
                detached.kind = "originalDetached"
                detached.trackID = cue.id
                detached.originalAudioSourceOffset = offset
                detached.sourceStart = max(0, visibleRange.sourceStart + offset)
                detached.length = min(visibleRange.sourceLength, max(0, exportedRange.end.seconds - detached.sourceStart))
                guard (detached.length ?? 0) > 0 else { throw ProjectError.cannotReadSelectedMedia }
                detached.volumePoints = detached.volumePoints?.map {
                    AudioVolumePoint(sourceTime: $0.sourceTime + offset, value: $0.value)
                }
                // 추출 중 사용자가 행을 이동했을 수도 있으므로 완료 직전 표시 순서를 사용합니다.
                let previousOrder = studioLanes.map { $0.id.storageID }
                let originalLane = TrackKind.cue(cue.laneID)
                let detachedLane = TrackKind.cue(detached.laneID)
                pushUndo()
                guard project.disconnectOriginalAudio(id: cue.id, replacement: detached) else { throw AudioPitchError.changed }
                let hasLinkedClips = editorAudioCues.contains { $0.laneID == cue.laneID }
                project.timelineTrackOrder = TimelineTrackOrder.detaching(
                    detachedLane.storageID, from: originalLane.storageID,
                    keepingOriginal: hasLinkedClips, in: previousOrder
                )
                // 행의 높이도 유지하고 기존 선택 및 실행 취소 동작은 그대로 둡니다.
                if let height = audioLaneHeights[originalLane] {
                    audioLaneHeights[detachedLane] = height
                }
                audioSourceStarts[name] = max(0, exportedRange.start.seconds)
                audioSourceEnds[name] = max(0, exportedRange.end.seconds)
                audioDurations[name] = exportedRange.duration.seconds
                // 분리/재연결은 선택 상태만 바꾸고 재생 커서 또는 가로 스크롤은 이동시키지 않습니다.
                if selectedTrack == .cue(cue.id) { selectOriginalAudioWithoutSeeking(cue.id) }
                persist(); refreshPreview()
            } catch {
                try? FileManager.default.removeItem(at: destination)
                importError = error.localizedDescription
            }
        }
    }

    private func applyPitch(to cue: AudioCue, semitones: Double) {
        applyAudioProcessing(to: cue, semitones: semitones, noiseReduction: cue.noiseReduction ?? 0)
    }

    private func applyNoiseReduction(to cue: AudioCue, amount: Double) {
        applyAudioProcessing(to: cue, semitones: cue.pitchSemitones ?? 0, noiseReduction: amount)
    }

    private func applyAudioProcessing(to cue: AudioCue, semitones: Double, noiseReduction: Double) {
        guard !processingPitch, cue.locked != true,
              abs((cue.pitchSemitones ?? 0) - semitones) > 0.0001 ||
              abs((cue.noiseReduction ?? 0) - noiseReduction) > 0.0001 else { return }
        let original = cue.pitchOriginalFile ?? cue.file
        guard let index = project.cues?.firstIndex(where: { $0.id == cue.id }) else { return }
        if semitones == 0 && noiseReduction == 0 {
            guard cue.pitchOriginalFile != nil else { return }
            pausePlayback(); pushUndo(); project.cues?[index].file = original
            project.cues?[index].pitchOriginalFile = nil; project.cues?[index].pitchSemitones = nil; project.cues?[index].noiseReduction = nil
            persist(); refreshPreview(); return
        }
        let projectID = project.id
        let source = library.projectFile(original, projectID: projectID)
        let outputName = "pitch_\(UUID().uuidString).caf"
        let destination = library.projectFile(outputName, projectID: projectID)
        pausePlayback(); processingPitch = true
        Task {
            defer { processingPitch = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try AudioPitchRenderer.render(source: source, destination: destination, semitones: semitones, noiseReduction: noiseReduction)
                }.value
                guard project.id == projectID, let current = project.cues?.firstIndex(where: { $0.id == cue.id }), project.cues?[current] == cue else { throw AudioPitchError.changed }
                pushUndo(); project.cues?[current].file = outputName
                project.cues?[current].pitchOriginalFile = original; project.cues?[current].pitchSemitones = semitones == 0 ? nil : semitones
                project.cues?[current].noiseReduction = noiseReduction == 0 ? nil : noiseReduction
                persist(); refreshPreview()
            } catch {
                try? FileManager.default.removeItem(at: destination)
                importError = error.localizedDescription
            }
        }
    }

    private func addCue(_ cue: AudioCue) {
        pushUndo()
        project.cues = (project.cues ?? []) + [cue]
        selectAddedAudio(cue)
        persist()
        refreshPreview()
    }

    // 무음 모드에서도 영상과 음악을 들을 수 있도록 재생 시점에 세션을 활성화합니다.
    private func configurePlaybackAudio() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .moviePlayback)
        try session.setActive(true)
    }

    private func beginRecording() async {
        guard !preparingRecording, recorder == nil, playhead < project.duration - 0.05 else { return }
        stopAudioAudition()
        preparingRecording = true
        defer { preparingRecording = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            importError = "설정에서 마이크 접근을 허용해 주세요."
            return
        }
        guard scenePhase == .active, audioMode else { return }
        pausePlayback()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let file = library.projectFile("voice_\(UUID()).m4a", projectID: project.id)
            let recording = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1
            ])
            recording.isMeteringEnabled = true
            guard recording.record(forDuration: max(0.05, project.duration - playhead)) else { throw ProjectError.cannotReadSelectedMedia }
            recordingStart = playhead
            recordingElapsed = 0; recordingLevel = 0
            recorder = recording
        } catch {
            try? session.setCategory(.playback)
            importError = error.localizedDescription
        }
    }

    private func finishRecording() {
        guard let recording = recorder else { return }
        recording.stop()
        recorder = nil
        recordingLevel = 0; recordingElapsed = 0
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        guard let file = try? AVAudioFile(forReading: recording.url), file.processingFormat.sampleRate > 0 else {
            try? FileManager.default.removeItem(at: recording.url)
            importError = "녹음 파일을 읽을 수 없어요. 다시 녹음해 주세요."
            return
        }
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard duration.isFinite, duration > 0.04 else {
            try? FileManager.default.removeItem(at: recording.url)
            return
        }
        addCue(AudioCue(file: recording.url.lastPathComponent, label: "내레이션", start: recordingStart, kind: "voice"))
    }

    private func editOverlay(_ item: CanvasOverlay, change: (inout CanvasOverlay) -> Void) {
        guard item.locked != true else { return }
        var overlays = project.canvasOverlays
        guard let index = overlays.firstIndex(where: { $0.id == item.id }) else { return }
        pausePlayback()
        pushUndo()
        change(&overlays[index])
        project.overlays = overlays
        persist()
    }

    private func editClip(_ clip: EditClip, change: (inout EditClip) -> Void) {
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo()
        change(&project.clips[index])
        persist()
        refreshPreview()
    }

    private var selectedClip: EditClip? { project.clips.first { $0.id == selectedClipID } }

    private func updateClip(_ id: UUID, mutation: (inout EditClip) -> Void) {
        guard let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
        mutation(&project.clips[index]); persist()
    }

    private func snapshot() -> EditorSnapshot { EditorSnapshot(clips: project.clips, canvas: project.canvas, titleOverlay: project.titleOverlay, sparkleOverlay: project.sparkleOverlay, cues: project.cues, musicStart: project.musicStart, musicFile: project.musicFile, overlays: project.overlays, videoLayers: project.videoLayers, timelineTrackOrder: project.timelineTrackOrder, recentTemplateID: project.recentTemplateID, name: project.name) }
    private func pushUndo(_ state: EditorSnapshot? = nil) { history.append(state ?? snapshot()); if history.count > 50 { history.removeFirst() }; redoHistory.removeAll() }
    private func undo() { guard let state = history.popLast() else { return }; let current = snapshot(); discardMainClipRotationDraft(); discardMainClipSpeedDraft(); redoHistory.append(current); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; project.recentTemplateID = state.recentTemplateID; audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview(); showEditorSnackbar(EditorOperationFeedback.historyMessage(before: state, after: current, undo: true), icon: "arrow.uturn.backward") }
    private func redo() { guard let state = redoHistory.popLast() else { return }; let current = snapshot(); discardMainClipRotationDraft(); discardMainClipSpeedDraft(); history.append(current); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; project.recentTemplateID = state.recentTemplateID; audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview(); showEditorSnackbar(EditorOperationFeedback.historyMessage(before: current, after: state, undo: false), icon: "arrow.uturn.forward") }

    private func splitSelected() {
        guard let clip = selectedClip else { return }
        guard let local = localTime(global: playhead, clipID: clip.id), canCut(clip, margin: 0.12),
              let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo(); var left = clip; left.end = local; left.transitionOut = nil; left.transitionTarget = nil; left.transitionDuration = nil; left.transitionBefore = nil; left.transitionAfter = nil; var right = clip; right.id = UUID(); right.start = local; right.fadeIn = nil
        left.originalAudioSettings?.fadeOutDuration = nil
        right.originalAudioSettings?.fadeInDuration = nil
        if clip.visualEffect != nil {
            let boundary = left.duration
            if let range = clip.effectRange(in: 0..<boundary) { left.effectStart = range.lowerBound; left.effectEnd = range.upperBound }
            else { left.visualEffect = nil; left.effectStart = nil; left.effectEnd = nil }
            if let range = clip.effectRange(in: boundary..<clip.duration) { right.effectStart = range.lowerBound; right.effectEnd = range.upperBound }
            else { right.visualEffect = nil; right.effectStart = nil; right.effectEnd = nil }
        }
        if let effects = clip.additionalEffects {
            let boundary = left.duration
            left.additionalEffects = effects.compactMap { $0.slice(0..<boundary) }
            right.additionalEffects = effects.compactMap { $0.slice(boundary..<clip.duration) }
        }
        project.clips.replaceSubrange(index...index, with: [left, right])
        selectedClipID = right.id
        persist()
        // 단순 분할은 재생 구간을 바꾸지 않으므로 준비된 미리보기를 계속 씁니다.
        let incomingTransition = index > 0 && project.clips[index - 1].transitionOut != nil && project.clips[index - 1].transitionTarget == left.id
        if previewLoading || player.currentItem == nil || clip.mainMotion?.isEmpty == false || clip.originalAudioSettings != nil || clip.fadeIn == true || clip.visualEffect != nil || clip.additionalEffects?.isEmpty == false || clip.transitionOut != nil || incomingTransition { refreshPreview() }
    }

    private func clipStart(_ clip: EditClip) -> Double {
        project.clips.prefix { $0.id != clip.id }.reduce(0) { $0 + $1.duration }
    }

    private func localTime(global: Double, clipID: UUID) -> Double? {
        guard let clip = project.clips.first(where: { $0.id == clipID }) else { return nil }
        let elapsed = global - clipStart(clip)
        guard elapsed >= 0, elapsed <= clip.duration else { return nil }
        return clip.start + elapsed * clip.speed
    }

    private func canCut(_ clip: EditClip, margin: Double) -> Bool {
        guard let time = localTime(global: playhead, clipID: clip.id) else { return false }
        return time > clip.start + margin && time < clip.end - margin
    }

    private func appendAssets(_ assets: [PHAsset]) async {
        defer { importing = false; addingVideoLayer = false }
        do {
            let clips = try await library.importClips(fromAssets: assets, projectID: project.id)
            let insertionTime = project.duration
            pushUndo()
            if addingVideoLayer {
                let layers = clips.map { clip -> VideoLayer in
                    var muted = clip; muted.volume = 0
                    return VideoLayer(clip: muted, start: min(playhead, max(0, project.duration - 0.1)))
                }
                project.videoLayers = (project.videoLayers ?? []) + layers
                if let first = layers.first { pipSelection = first.id; selectedTrack = .pip(first.id) }
            } else {
                project.clips.append(contentsOf: clips)
                selectedClipID = clips.first?.id
                selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                mainClipTool = .actions; mainClipSpeedDraft = nil
                activeTool = "자르기"; playhead = insertionTime
            }
            persist(); refreshPreview()
        } catch { importError = error.localizedDescription }
    }

    private func appendMedia(_ items: [PhotosPickerItem]) async {
        defer { importing = false; addItems = []; addingVideoLayer = false }
        do {
            let clips = try await library.importClips(from: items, projectID: project.id)
            let insertionTime = project.duration
            pushUndo()
            if addingVideoLayer {
                let layers = clips.map { clip -> VideoLayer in
                    var muted = clip
                    muted.volume = 0
                    return VideoLayer(clip: muted, start: min(playhead, max(0, project.duration - 0.1)))
                }
                project.videoLayers = (project.videoLayers ?? []) + layers
                if let first = layers.first { pipSelection = first.id; selectedTrack = .pip(first.id) }
                persist()
                refreshPreview()
                return
            }
            project.clips.append(contentsOf: clips)
            selectedClipID = clips.first?.id
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            mainClipTool = .actions; mainClipSpeedDraft = nil
            activeTool = "자르기"
            playhead = insertionTime
            persist()
            refreshPreview()
        } catch {
            importError = error.localizedDescription
        }
    }

    private func duplicateClip(_ clip: EditClip) {
        var updated = project
        guard let copy = updated.duplicateMainClip(id: clip.id) else { return }
        pausePlayback()
        pushUndo()
        mainClipRotationDraft = nil
        if mainClipTool == .rotation { mainClipTool = .actions }
        discardMainClipSpeedDraft()
        project = updated
        selectedClipID = copy.id
        selectedTrack = nil; pipSelection = nil; overlaySelection = nil
        timelineViewportOffset = 0
        playhead = clipStart(copy)
        persist()
        refreshPreview()
    }

    private func removeClip(_ clip: EditClip) {
        guard project.clips.count > 1 else { return }
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo()
        let removedStart = clipStart(clip)
        project.shiftLayers(afterRemoving: removedStart..<(removedStart + clip.duration), audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts)
        project.clips.remove(at: index)
        let nextIndex = min(index, project.clips.count - 1)
        let nextClip = project.clips[nextIndex]
        selectedClipID = nextClip.id
        selectedTrack = nil; pipSelection = nil; overlaySelection = nil
        timelineViewportOffset = 0
        playhead = clipStart(nextClip)
        persist()
        refreshPreview()
    }

    private func moveSelectedClip(direction: Int) {
        guard let id = selectedClipID, let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
        let destination = min(project.clips.count - 1, max(0, index + direction))
        guard destination != index else { return }
        pushUndo(); let clip = project.clips.remove(at: index); project.clips.insert(clip, at: destination); persist(); refreshPreview()
    }
    private func pausePlayback() {
        transitionPlaybackRange = nil
        wantsPlayback = false
        player.pause()
    }

    private func seek(by delta: Double) { seek(to: playhead + delta) }

    // 커서는 디코딩 완료를 기다리지 않고 손가락 위치를 즉시 반영합니다.
    private func updateSeekPosition(_ value: Double) {
        trimPausedBoundary = nil
        if audioMode && auditionEntry != nil { stopAudioAudition() }
        timelineViewportOffset = 0
        let target = min(project.duration, max(0, value.isFinite ? value : playhead))
        if playhead != target { playhead = target }
        if motionDraft != nil {
            cancelMotionFastFrame()
            motionSelectedTime = nil; motionPlayAfterBuild = false
            motionDragOrigin = nil; motionPinchBase = nil; motionSnap = .init()
        }
    }

    private func seek(to value: Double, immediateStill: Bool = false) {
        if scrubStart != nil { stopTimelineScrub() }
        pausePlayback()
        updateSeekPosition(value)
        guard !previewLoading, previewError == nil else { return }
        seekPreview(immediateStill: immediateStill)
    }

    private func beginTimelineScrub() {
        scrubStart = timelineCenterTime
        pausePlayback()
        cancelMotionFastFrame()
        cancelPreviewStill(clear: false)
        // 앞서 진행하던 정밀 seek와 콜백이 드래그 중 커서를 덮어쓰지 않게 합니다.
        seekGeneration = UUID()
        pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false
        player.currentItem?.cancelPendingSeeks()
        resetScrubFrameRequests()
    }

    private func resetScrubFrameRequests() {
        let previous = scrubFrameState.generation
        let usedDecoder = scrubFrameState.usedDecoder
        scrubFrameState.generation = UUID()
        scrubFrameState.task?.cancel(); scrubFrameState.task = nil
        scrubFrameState.queue = PreviewScrubQueue()
        scrubFrameState.usedDecoder = false
        if usedDecoder {
            Task { await EditorPausedFrameRenderer.shared.endScrubSession(previous) }
        }
    }

    private func stopTimelineScrub() {
        resetScrubFrameRequests()
        scrubStart = nil
    }

    private func finishTimelineScrub(at target: Double) {
        stopTimelineScrub()
        // 손을 뗄 때는 원래의 정밀 seek/합성 렌더러로 최종 프레임을 요청합니다.
        seek(to: target, immediateStill: true)
    }

    private func requestScrubPreview() {
        guard scrubStart != nil, !wantsPlayback, !previewLoading, previewError == nil,
              let item = player.currentItem, let composition = item.videoComposition else { return }
        scrubFrameState.queue.request(playhead)
        guard scrubFrameState.queue.pending != nil, scrubFrameState.task == nil else { return }
        let token = scrubFrameState.generation
        scrubFrameState.task = Task { @MainActor in
            defer {
                if scrubFrameState.generation == token {
                    scrubFrameState.task = nil
                }
            }
            // 매 이벤트마다 취소하지 않습니다. 현재 작업을 완료하고 최신 대기 위치로 이동합니다.
            while !Task.isCancelled, scrubFrameState.generation == token, scrubStart != nil,
                  player.currentItem === item, !wantsPlayback, !previewLoading {
                guard let logical = scrubFrameState.queue.takeNext() else { return }
                let time = motionDecodeTime(logical, item: item)
                let canvasOverrides = motionCanvasOverrides, pipOverrides = motionPIPOverrides
                let motionTime = motionDraft != nil ? logical : nil
                do {
                    scrubFrameState.usedDecoder = true
                    let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                        videoComposition: composition, time: time, canvasOverrides: canvasOverrides,
                        pipOverrides: pipOverrides, motionPreviewTime: motionTime, quality: .scrub, scrubSession: token)
                    guard !Task.isCancelled, scrubFrameState.generation == token, scrubStart != nil,
                          player.currentItem === item, !wantsPlayback, !previewLoading else { return }
                    // 이동 중에 완료된 프레임도 즉시 표시합니다. 최신 요청과 일치할 때까지 기다리면
                    // 계속 움직이는 동안 미리보기가 멈추므로 직전에 완성된 화면을 유지합니다.
                    previewStillImage = UIImage(cgImage: frame)
                    previewStillTime = logical
                    previewStillError = nil
                    scrubFrameState.queue.finish(rendered: true)
                } catch {
                    guard !Task.isCancelled, scrubFrameState.generation == token, scrubStart != nil,
                          player.currentItem === item else { return }
                    // 일시적인 빠른 프레임 디코드 실패는 기존 정상 화면을 유지합니다.
                    // 최종 정밀 탐색 실패만 원래 오류·재시도 UI로 전달합니다.
                    scrubFrameState.queue.finish(rendered: false)
                }
            }
        }
    }

    private func seekPreview(playAfter: Bool = false, immediateStill: Bool = false) {
        if scrubStart != nil {
            if playAfter { stopTimelineScrub() }
            else { requestScrubPreview(); return }
        }
        guard player.currentItem != nil else {
            pendingPreviewSeek = nil; isSeeking = false; playAfterPreviewSeek = false
            return
        }
        if playAfter { cancelPreviewStill(clear: false) }
        else if let item = player.currentItem {
            // 합성 정지 프레임은 seek 완료 콜백보다 먼저 독립적으로 요청합니다.
            schedulePreviewStill(item: item, logicalTime: playhead, immediate: immediateStill)
        }
        pendingPreviewSeek = playhead
        playAfterPreviewSeek = playAfter
        if !isSeeking { performPendingPreviewSeek() }
    }

    // 정밀 탐색 요청도 한 번에 하나씩 처리합니다. 스크럽은 별도 디코더를 사용합니다.
    private func performPendingPreviewSeek() {
        guard let target = pendingPreviewSeek, let item = player.currentItem else {
            pendingPreviewSeek = nil; isSeeking = false; return
        }
        pendingPreviewSeek = nil
        let token = UUID()
        seekGeneration = token
        isSeeking = true
        let decodeTime = previewDecodeTime(target, item: item)
        player.seek(to: CMTime(seconds: decodeTime, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                guard seekGeneration == token, item === player.currentItem else { return }
                if pendingPreviewSeek != nil {
                    performPendingPreviewSeek()
                    return
                }
                isSeeking = false
                if playAfterPreviewSeek && wantsPlayback {
                    if finished { player.play() } else { pausePlayback() }
                } else if !wantsPlayback {
                    // 이미 직접 렌더를 요청했습니다. 동일한 시점의 중복 디코딩은 피합니다.
                    schedulePreviewStill(item: item, logicalTime: target)
                }
                if item.status == .failed {
                    previewError = item.error?.localizedDescription ?? "영상 재생 준비에 실패했습니다."
                }
                playAfterPreviewSeek = false
            }
        }
    }

    private func togglePlayback() {
        trimPausedBoundary = nil
        if motionDraft != nil { toggleMotionPlayback(); return }
        if transitionDraft != nil { playTransitionPreview(); return }
        if wantsPlayback || player.timeControlStatus != .paused {
            pausePlayback()
            let stoppedAt = player.currentTime().seconds
            if stoppedAt.isFinite && !isSeeking { playhead = min(project.duration, max(0, stoppedAt)) }
            if let item = player.currentItem { schedulePreviewStill(item: item, logicalTime: playhead) }
        } else {
            guard player.currentItem != nil, !previewLoading, previewError == nil, recorder == nil, !preparingRecording,
                  !audioMode || !audioBusy else { return }
            stopAudioAudition()
            do { try configurePlaybackAudio() }
            catch { importError = "오디오 재생을 시작하지 못했습니다: \(error.localizedDescription)"; return }
            timelineViewportOffset = 0
            wantsPlayback = true
            if playhead >= project.duration - 0.02 { playhead = 0 }
            seekPreview(playAfter: true)
        }
    }

    // 프로젝트 끝은 유효한 프레임의 뒤쪽 경계입니다. 커서 표시는 그대로 두고 실제 디코드만 마지막 프레임으로 맞춥니다.
    private func previewDecodeTime(_ time: Double, item: AVPlayerItem) -> Double {
        let mediaDuration = item.duration.seconds
        let duration = mediaDuration.isFinite && mediaDuration > 0 ? min(mediaDuration, project.duration) : project.duration
        let frame = item.videoComposition?.frameDuration.seconds ?? 1.0 / 30.0
        if !wantsPlayback, let edge = trimPausedBoundary, abs(time - edge.logical) < 0.000001 {
            let safeFrame = frame.isFinite && frame > 0 ? frame : 1.0 / 30.0
            return PreviewFrameTime.decodable(max(edge.lower, edge.logical - safeFrame), duration: duration, frameDuration: safeFrame)
        }
        let target = PreviewFrameTime.repeatedSourceBoundary(time, clips: project.clips, frameDuration: frame)
        return PreviewFrameTime.decodable(target, duration: duration, frameDuration: frame)
    }

    private func cancelPreviewStill(clear: Bool) {
        previewStillGeneration = UUID()
        previewStillTask?.cancel()
        previewStillTask = nil
        previewStillItem = nil
        previewStillRequestedTime = nil
        previewStillError = nil
        if clear { previewStillImage = nil; previewStillTime = nil }
    }

    private func schedulePreviewStill(item: AVPlayerItem, logicalTime: Double, immediate: Bool = false) {
        guard scrubStart == nil, !wantsPlayback, motionFastTask == nil,
              let videoComposition = item.videoComposition else { return }
        if previewStillItem === item, let requested = previewStillRequestedTime,
           abs(requested - logicalTime) < 0.0001,
           previewStillTask != nil || (previewStillSuccessfulGeneration == previewStillGeneration && previewStillTime == logicalTime && previewStillImage != nil) {
            return
        }
        cancelPreviewStill(clear: false)
        let token = previewStillGeneration
        let target = motionDecodeTime(logicalTime,item:item)
        let canvasOverrides = motionCanvasOverrides
        let pipOverrides = motionPIPOverrides
        let motionPreviewTime = motionDraft != nil ? logicalTime : nil
        previewStillItem = item
        previewStillRequestedTime = logicalTime
        previewStillTask = Task { @MainActor in
            defer { if previewStillGeneration == token { previewStillTask = nil } }
            if !immediate { try? await Task.sleep(for: .milliseconds(60)) }
            guard !Task.isCancelled, previewStillGeneration == token,
                  player.currentItem === item, !wantsPlayback else { return }
            do {
                let frame = try await EditorPausedFrameRenderer.shared.frame(asset: item.asset,
                    videoComposition: videoComposition, time: target, canvasOverrides:canvasOverrides,pipOverrides:pipOverrides,
                    motionPreviewTime:motionPreviewTime)
                guard !Task.isCancelled, previewStillGeneration == token, player.currentItem === item,
                      !wantsPlayback, abs(playhead - logicalTime) < 0.025 else { return }
                let image = UIImage(cgImage: frame)
                previewStillImage = image
                previewStillTime = logicalTime
                previewStillSuccessfulGeneration = token
                previewStillError = nil
            } catch {
                guard !Task.isCancelled, previewStillGeneration == token, player.currentItem === item else { return }
                // 기존 정상 프레임은 지우지 않습니다. 실패를 검정 화면으로 숨기지 않고 재시도를 제공합니다.
                previewStillError = "정지 미리보기 실패: " + error.localizedDescription
            }
        }
    }

    private func awaitPreviewItemReady(_ item: AVPlayerItem) async throws {
        // replaceCurrentItem 직후 status가 unknown이면 정확한 seek가 취소되거나 프레임이 비어 있을 수 있습니다.
        for _ in 0..<160 {
            try Task.checkCancellation()
            if item.status == .readyToPlay { return }
            if item.status == .failed {
                if let error = item.error { throw error }
                throw PreviewPreparationError.itemFailed
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw PreviewPreparationError.timedOut
    }

    private func refreshPreview() {
        // 새 AVPlayerItem에 이전 합성 결과가 덮이지 않도록 세대를 폐기합니다.
        resetScrubFrameRequests()
        cancelMotionFastFrame()
        if colorDraft != nil { cancelColorFastPreview() }
        if canvasDraft != nil { cancelCanvasPreviewTasks() }
        previewTask?.cancel()
        cancelPreviewStill(clear: false)
        pausePlayback()
        seekGeneration = UUID()
        pendingPreviewSeek = nil
        playAfterPreviewSeek = false
        isSeeking = false
        player.currentItem?.cancelPendingSeeks()
        playhead = min(playhead, project.duration)
        if selectedClip == nil && selectedTrack == nil {
            selectedClipID = project.clips.first(where: { playhead < clipStart($0) + $0.duration })?.id
                ?? project.clips.last?.id
        }
        previewError = nil
        guard !project.clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            cancelPreviewStill(clear: true)
            previewLoading = false
            return
        }
        previewLoading = true
        var snapshot = project
        // 편집 경계는 유지하되 연속된 원본 구간은 디코더에서 하나로 읽습니다.
        if let draft = effectDraft { snapshot.clips = draft.applying(to: snapshot.clips) }
        if let draft = colorDraft {
            snapshot.clips = draft.applying(to: snapshot.clips)
        }
        if let draft = canvasDraft {
            snapshot.clips = draft.applying(to: snapshot.clips)
            snapshot.canvas = draft.ratio
        }
        if let draft = transitionDraft { snapshot.clips = draft.applying(to: snapshot.clips) }
        if let draft = motionDraft { snapshot = draft.applying(to:snapshot) }
        if let draft = advancedVisualDraft { snapshot = draft.applying(to:snapshot) }
        if mainClipTool == .rotation, selectedTrack == nil, let draft = mainClipRotationDraft {
            snapshot.clips = draft.applying(to: snapshot.clips)
        }
        let directEditing = colorDraft != nil || canvasDraft != nil || transitionDraft != nil || motionDraft != nil || advancedVisualDraft != nil
        if !directEditing { snapshot.clips = PreviewClipOptimizer.coalesced(snapshot.clips) }
        previewTask = Task { @MainActor in
            do {
                let result = try await CompositionBuilder.make(project: snapshot, library: library, quality: .p720, forceCustomVideoComposition: directEditing)
                try Task.checkCancellation()
                let item = AVPlayerItem(asset: result.composition)
                previewCanvas = result.videoComposition.renderSize
                if canvasDraft != nil { canvasPreviewRatio = snapshot.canvas }
                item.audioMix = result.audioMix
                item.videoComposition = result.videoComposition
                player.replaceCurrentItem(with: item)
                player.actionAtItemEnd = .pause
                // player status/seek가 지연되더라도 새 효과의 정지 프레임은 바로 준비합니다.
                schedulePreviewStill(item: item, logicalTime: playhead, immediate: true)
                try await awaitPreviewItemReady(item)
                try Task.checkCancellation()
                guard player.currentItem === item else { return }
                previewLoading = false
                if motionDraft != nil && motionPlayAfterBuild {
                    motionPlayAfterBuild = false
                    wantsPlayback = true
                    seekPreview(playAfter:true)
                } else { seekPreview() }
                if playerTimeObserver == nil {
                    playerTimeObserver = player.addPeriodicTimeObserver(
                        forInterval: CMTime(value: 1, timescale: 30), queue: .main
                    ) { time in
                        MainActor.assumeIsolated {
                            guard !previewLoading, !isSeeking, time.seconds.isFinite else { return }
                            if wantsPlayback && player.timeControlStatus == .playing {
                                if let range = transitionPlaybackRange, time.seconds >= range.upperBound - 0.025 {
                                    playhead = range.lowerBound
                                    seekPreview(playAfter: true)
                                } else {
                                    playhead = min(project.duration, max(0, time.seconds))
                                }
                            }
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                // 플레이어 준비 실패 시에도 이미 렌더한 정지 화면 또는 이전 프레임을 유지합니다.
                motionPlayAfterBuild = false
                previewError = error.localizedDescription
                previewLoading = false
            }
        }
    }
    private func resetClipDrag() { clipDragID = nil; clipDragOffset = .zero }
    private func reorderClip(_ id: UUID, translation: CGFloat) {
        defer { resetClipDrag() }
        guard let source = project.clips.firstIndex(where: { $0.id == id }),
              let clip = project.clips.first(where: { $0.id == id }) else { return }
        let proposedCenter = clipStart(clip) + clip.duration / 2 + Double(translation / (60 * timelineZoom))
        var cursor = 0.0
        var target = 0
        for other in project.clips {
            if other.id != id && proposedCenter > cursor + other.duration / 2 { target += 1 }
            cursor += other.duration
        }
        guard target != source else { return }
        pushUndo()
        let item = project.clips.remove(at: source)
        project.clips.insert(item, at: target)
        persist()
        refreshPreview()
    }

    private func persist() {
        if stickerMode {
            var original = project
            original.overlays = stickerModeOriginal
            library.save(original, history: EditorHistory(undo: stickerModeHistory, redo: stickerModeRedo))
        } else {
            library.save(project, history: EditorHistory(undo: history, redo: redoHistory))
        }
    }
}
