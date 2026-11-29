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
            let rate = min(2, max(0.25, clip.speed))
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
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() }.disabled(isTranslating) } }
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
        return cache
    }()
}

private struct AudioWaveformView: View {
    let url: URL
    let sourceStart: Double
    let sourceLength: Double
    @State private var waveform: AudioWaveform?

    var body: some View {
        Canvas { context, size in
            guard let waveform, waveform.duration > 0, sourceLength > 0, size.width > 1 else { return }
            let count = max(1, min(256, Int(size.width / 3)))
            var path = Path()
            for index in 0..<count {
                let time = sourceStart + sourceLength * (Double(index) + 0.5) / Double(count)
                let position = (time - waveform.start) / waveform.duration
                guard position >= 0, position < 1 else { continue }
                let bin = min(waveform.peaks.count - 1, Int(position * Double(waveform.peaks.count)))
                let height = max(1, CGFloat(sqrt(waveform.peaks[bin])) * (size.height - 8))
                let x = (CGFloat(index) + 0.5) * size.width / CGFloat(count)
                path.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                path.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
            }
            context.stroke(path, with: .color(.white.opacity(0.28)), lineWidth: 1.5)
        }
        .allowsHitTesting(false)
        .task(id: url) {
            let key = url.path as NSString
            if let cached = TimelineWaveformCache.values.object(forKey: key) { waveform = cached.value; return }
            waveform = nil
            let worker = Task.detached(priority: .utility) { try await AudioWaveform.read(url: url) }
            let value = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let value else { return }
            TimelineWaveformCache.values.setObject(WaveformBox(value), forKey: key)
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
}
private struct TransitionBoundary: Identifiable {
    let id: UUID
    let nextID: UUID
}

// 세로 정렬 드래그는 시간 이동 드래그와 별개의 상태입니다.
private struct TrackRowDrag {
    let id: TrackKind
    let order: [String]
    let startIndex: Int
    var targetIndex: Int
}

private struct TrackDrag {
    var id: TrackKind
    var start: Double
    var end: Double
    var leading: Bool? = nil
    var delta: Double = 0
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

private struct TextFontBrowser: View {
    let choices: [TextFontChoice]
    let current: CanvasOverlay
    let onSelect: (TextFontChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var visibleChoices: [TextFontChoice] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return choices }
        return choices.filter { $0.title.localizedCaseInsensitiveContains(query) || ($0.name ?? "").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List(visibleChoices) { choice in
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
            }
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

struct EditorView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.dismiss) private var dismiss
    // EditProject는 ID만 비교하므로 직접 @State에 넣으면 내용 변경이 무시될 수 있습니다.
    // 편집 상태마다 새로운 revision을 부여해 SwiftUI가 즉시 화면을 갱신하도록 합니다.
    @State private var editorProject: EditorProjectState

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
    @State private var selectedTrack: TrackKind?
    @State private var overlayPinch: (id: UUID, scale: Double)?
    @State private var overlayRotate: (id: UUID, degrees: Double)?
    @State private var trackDrag: TrackDrag?
    @State private var trackRowDrag: TrackRowDrag?
    @GestureState private var trackRowGestureActive = false
    private let trackLaneHeight: CGFloat = 38
    private let trackLaneSpacing: CGFloat = 4
    @State private var pipSelection: UUID?
    @State private var pipDragStart: CGPoint?
    @State private var pipDragPosition: CGPoint?
    @State private var pipSizes: [UUID: CGSize] = [:]
    @State private var audioDurations: [String: Double] = [:]
    @State private var audioSourceEnds: [String: Double] = [:]
    @State private var audioSourceStarts: [String: Double] = [:]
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
    @State private var lutTargetClipID: UUID?
    @State private var showSubtitleImporter = false
    @State private var showSubtitleExporter = false
    @State private var showSubtitleTranslation = false
    @State private var showColorEditor = false
    @State private var subtitleDocument = SubtitleDocument(text: "")
    @Environment(\.scenePhase) private var scenePhase
    @State private var playhead: Double = 0
    @State private var transitionBoundary: TransitionBoundary?
    @State private var selectedClipID: UUID?
    @State private var previewTask: Task<Void, Never>?
    @State private var previewLoading = false
    @State private var previewError: String?
    @State private var history: [EditorSnapshot] = []
    @State private var redoHistory: [EditorSnapshot] = []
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
    @State private var canvasMode = false
    @State private var canvasTab = "비율"
    @State private var adjustingColor = false
    @State private var adjustingEffect = false
    @State private var customRatioVisible = false
    @State private var customRatioWidth = "9"
    @State private var customRatioHeight = "16"
    @State private var canvasBackgroundPrepared = false
    @State private var canvasPinchBase: Double?
    @State private var canvasRefreshTask: Task<Void, Never>?
    @State private var canvasOriginal: EditorSnapshot?
    @State private var canvasHistory: [EditorSnapshot] = []
    @State private var canvasRedo: [EditorSnapshot] = []
    @State private var showBackgroundPicker = false
    @State private var backgroundItem: PhotosPickerItem?
    @State private var stickerMode = false
    @State private var stickerModeOriginal: [CanvasOverlay] = []
    @State private var stickerModeHistory: [EditorSnapshot] = []
    @State private var stickerModeRedo: [EditorSnapshot] = []
    @State private var stickerPreviousSelection: (tool: String, overlay: UUID?, track: TrackKind?, pip: UUID?)?
    @State private var stickerDraftFiles: Set<String> = []
    @State private var stickerTab = "컬렉션"
    @State private var stickerCategory = "인기"
    @State private var stickerSearch = ""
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
    @State private var showAudioLibrary = false
    @State private var audioLibraryTab = "음악"
    @State private var audioSearch = ""
    @State private var audioCategory = "전체"
    @State private var audioPreview: AVAudioPlayer?
    @State private var playingAudio: String?
    @State private var showMusicPicker = false
    @State private var showAddPicker = false
    @State private var addItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var importError: String?
    @State private var showFullPreview = false
    @State private var exportError: String?
    @State private var activeTool = "자르기"
    @State private var playerTimeObserver: Any?
    @State private var clipDragID: UUID?
    @State private var clipDragOffset: CGSize = .zero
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

    private let tools = [("scissors", "자르기"), ("rotate.right", "회전"), ("arrow.left.arrow.right", "순서"), ("speedometer", "속도"), ("rectangle", "캔버스"), ("viewfinder", "경계선"), ("speaker.wave.2", "오디오"), ("sparkles", "효과"), ("textformat", "텍스트"), ("star", "스티커"), ("camera.filters", "필터"), ("rectangle.on.rectangle", "영상 레이어")]

    private var visibleTools: [(String, String)] {
        guard editorToolMode == "easy" else { return tools }
        let basic: Set<String> = ["자르기", "회전", "속도", "캔버스", "오디오", "텍스트", "스티커", "필터"]
        return tools.filter { basic.contains($0.1) || $0.1 == activeTool }
    }

    var body: some View {
        editorScreen
        .onPreferenceChange(EditingPreviewSizeKey.self) { size in
            if !canvasMode && size.width > 0 && size.height > 0 { editingPreviewSize = size }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            guard let item = notification.object as? AVPlayerItem, item === player.currentItem else { return }
            pausePlayback()
            playhead = project.duration
        }
        .task(id: mediaMetadataKey) { await loadTrackMetadata() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                resetOverlayMove()
                trackRowDrag = nil
                pausePlayback(); finishRecording()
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
            resetOverlayMove()
            trackRowDrag = nil
            // 전체화면 미리보기 전환 중에는 플레이어를 유지합니다.
            guard !showFullPreview else { return }
            finishRecording(); previewTask?.cancel(); trimPreviewTask?.cancel(); trimPreviewGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator?.cancelAllCGImageGeneration(); pausePlayback()
            audioPreview?.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            if let playerTimeObserver { player.removeTimeObserver(playerTimeObserver); self.playerTimeObserver = nil }
            persist()
        }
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
        .fileImporter(isPresented: $showLUTImporter, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .plainText, .plainText]) { result in
            do {
                let source = try result.get()
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: source)
                _ = try CubeLUT.parse(data)
                guard let id = lutTargetClipID, let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
                let name = "lut_\(UUID().uuidString).cube"
                try data.write(to: library.projectFile(name, projectID: project.id), options: .atomic)
                pausePlayback(); pushUndo(); project.clips[index].lutFile = name; project.clips[index].lutIntensity = nil
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
            lutTargetClipID = nil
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
            guard let item, let clipID = selectedClipID else { return }
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data), let encoded = image.jpegData(compressionQuality: 0.9) else { throw ProjectError.cannotReadSelectedMedia }
                    let name = "background_\(UUID().uuidString).jpg"
                    try encoded.write(to: library.projectFile(name, projectID: project.id), options: .atomic)
                    guard let index = project.clips.firstIndex(where: { $0.id == clipID }) else { return }
                    project.clips[index].backgroundFile = name; project.clips[index].backdrop = "image"
                    persist(); refreshPreview()
                } catch { importError = error.localizedDescription }
                backgroundItem = nil
            }
        }
        .sheet(isPresented: $showAddPicker) {
            MediaSelectionView { assets in
                guard !assets.isEmpty, !importing else { return }
                importing = true
                Task { await appendAssets(assets) }
            }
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
        .fileImporter(isPresented: $showMusicPicker, allowedContentTypes: [.audio, .movie]) { result in
            guard !importing else { return }
            importing = true
            Task {
                defer { importing = false }
                do {
                    let source = try result.get()
                    let name = try await library.importMusic(source, projectID: project.id)
                    addCue(AudioCue(file: name, label: source.deletingPathExtension().lastPathComponent,
                                    start: min(playhead, max(0, project.duration - 0.1)), volume: 0.25, kind: "music"))
                } catch {
                    importError = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showAudioLibrary, onDismiss: { audioPreview?.stop(); audioPreview = nil; playingAudio = nil }) {
            audioLibraryView()
        }
        .sheet(item: $transitionBoundary) { boundary in transitionPicker(boundary) }
        .sheet(isPresented: $showSubtitleTranslation) {
            if #available(iOS 18.0, *) {
                SubtitleTranslationView(items: project.canvasOverlays.filter { $0.hidden != true && $0.locked != true && !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { original, translated, keepOriginal in
                    applyTranslatedCaptions(original: original, translated: translated, keepOriginal: keepOriginal)
                }
            }
        }
        .sheet(isPresented: $showColorEditor) {
            if let clip = selectedClip { colorEditor(clip) }
        }
        .sheet(isPresented: $showExport) { ExportSheet(project: project, library: library) }
        .fullScreenCover(isPresented: $showFullPreview) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                EditorPlayerView(player: player).ignoresSafeArea()
                overlayPreview.ignoresSafeArea()
                VStack { Spacer(); playbackBar.padding(10).background(.black.opacity(0.7)) }.foregroundStyle(.white)
                Button { showFullPreview = false } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.black.opacity(0.58), in: Circle())
                }.accessibilityLabel("전체 화면 미리보기 닫기").padding(.top, 14).padding(.trailing, 16)
            }.preferredColorScheme(.dark)
        }
        .alert("내보내기 오류", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) { Button("확인", role: .cancel) {} } message: { Text(exportError ?? "") }
    }

    private var editorScreen: some View {
        GeometryReader { geometry in
            Group {
                if canvasMode {
                    if geometry.size.width > geometry.size.height {
                        HStack(spacing: 0) { VStack { AnyView(canvasPreview).frame(width: editingPreviewSize.width > 0 ? min(editingPreviewSize.width, geometry.size.width * 0.57) : geometry.size.width * 0.52, height: editingPreviewSize.height > 0 ? min(editingPreviewSize.height, max(60, geometry.size.height - 64)) : nil); playbackBar }; Spacer(minLength: 0); AnyView(canvasPanel).frame(width: geometry.size.width * 0.43) }
                    } else {
                        VStack(spacing: 0) { AnyView(canvasPreview).frame(maxWidth: .infinity).frame(height: editingPreviewSize.height > 0 ? min(editingPreviewSize.height, geometry.size.height * 0.65) : geometry.size.height * 0.4); playbackBar; Spacer(minLength: 0); AnyView(canvasPanel) }
                    }
                } else if stickerMode {
                    stickerEditorLayout(size: geometry.size)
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
                            AnyView(toolPanel)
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
                        AnyView(toolPanel)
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

    private var topBar: some View {
        HStack(spacing: 4) {
            Button { persist(); dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
            }.disabled(importing).accessibilityLabel("프로젝트 목록으로")
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Button(library.indexSaveFailed || library.historySaveFailed ? "저장 실패 · 재시도" : "자동 저장됨") { persist() }
                    .disabled(!library.indexSaveFailed && !library.historySaveFailed)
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
            Button(action: undo) { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .disabled(history.isEmpty).opacity(history.isEmpty ? 0.35 : 1).accessibilityLabel("실행 취소")
            Button(action: redo) { Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .disabled(redoHistory.isEmpty).opacity(redoHistory.isEmpty ? 0.35 : 1).accessibilityLabel("다시 실행")
            Button { pausePlayback(); showExport = true } label: {
                Label("내보내기", systemImage: "arrow.up.right").font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 12).frame(minHeight: 44).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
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
            if trimDragClipID != nil, let image = trimPreviewImage {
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
            if showCanvasSafeArea && previewCanvas.width > 0 && previewCanvas.height > 0 {
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                    Rectangle().strokeBorder(.white.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .frame(width: previewCanvas.width * scale * 0.9, height: previewCanvas.height * scale * 0.9)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }.allowsHitTesting(false)
            }
            if previewLoading {
                ProgressView().tint(.white).accessibilityLabel("미리보기 준비 중")
            } else if let previewError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text(previewError).font(.footnote).multilineTextAlignment(.center)
                    Button("미리보기 다시 불러오기") { refreshPreview() }
                        .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                }.foregroundStyle(.white).padding(16)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14)).padding()
            }
            VStack { HStack {
                Text(project.canvas ?? "원본 비율").font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(7).foregroundStyle(.white).background(.black.opacity(0.6), in: Capsule())
                Spacer()
            }; Spacer(); HStack { Spacer(); Button { showFullPreview = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14)).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle()) }.accessibilityLabel("전체 화면 미리보기") } }.padding(12)
        }.clipped().accessibilityIdentifier("editor.preview")
    }

    private var overlayPreview: some View {
        GeometryReader { proxy in
            if previewCanvas.width > 0, previewCanvas.height > 0, !previewLoading, previewError == nil {
                let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                let width = previewCanvas.width * scale
                let height = previewCanvas.height * scale
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if !overlayDraftMode && !showFullPreview && trimDragClipID == nil { pipHandles(canvas: CGSize(width: width, height: height)) }
                    ForEach(project.canvasOverlays.filter {
                        $0.hidden != true && ($0.interval(duration: project.duration).contains(trimOverlayTime ?? playhead) || (overlayDraftMode && editingOverlay == $0.id))
                    }) { item in
                        let storedPosition = MotionPoint.position(item.motion, at: trimOverlayTime ?? playhead, fallback: CGPoint(x: item.x, y: item.y))
                        let position = overlayDragPosition?.id == item.id ? (overlayDragPosition?.point ?? storedPosition) : storedPosition
                        let layoutItem = itemWithPreviewBox(textPreviewItem(item))
                        let layout = OverlayArtwork.layout(for: layoutItem, in: CGSize(width: width, height: height))
                        let size = layout.size
                        let animationTime = trimOverlayTime ?? playhead
                        let isAnimationPreview = animationDraftPreview && editingOverlay == item.id
                        let showsSelection = !showFullPreview && !wantsPlayback && overlaySelection == item.id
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
                        ArtworkPreview(item: layoutItem, size: size, fontSize: layout.fontSize, gifURL: item.gifFile.map { library.projectFile($0, projectID: project.id) }, time: stickerMode && editingOverlay == item.id && item.gifFile != nil ? textAnimationPreviewTime : (trimOverlayTime ?? playhead) - (item.visibleFrom ?? 0))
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
        }.allowsHitTesting(!showFullPreview && trimDragClipID == nil)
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
                project.overlays?[index].x = draft.point.x
                project.overlays?[index].y = draft.point.y
                if item.motion != nil {
                    project.overlays?[index].motion = MotionPoint.setting(item.motion, time: playhead, position: draft.point)
                }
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
    private func timelineHeight(availableHeight: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let minimum = min(availableHeight * 0.22, 158 + CGFloat(min(studioTracks.count, 1)) * 38)
        let maximum = max(minimum, availableHeight * 0.52)
        return min(maximum, max(minimum, (userTimelineHeight ?? minimum) - translation))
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
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "%02d:%02d.%02d", Int(playhead) / 60, Int(playhead) % 60, Int(playhead * 30) % 30))
                    .font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(AppTheme.primaryText)
                Text(" / " + project.duration.timeLabel).font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
            }.accessibilityLabel("현재 \(playhead.timeLabel), 전체 \(project.duration.timeLabel)")
            Spacer(minLength: 2)
            Button { seek(by: -1.0 / 30.0) } label: { Image(systemName: "backward.frame.fill").frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("이전 프레임")
            Button { togglePlayback() } label: {
                Image(systemName: wantsPlayback ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .semibold))
                    .frame(width: 48, height: 44).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }.disabled(previewLoading || player.currentItem == nil).accessibilityLabel(wantsPlayback ? "일시정지" : "재생").accessibilityIdentifier("editor.playPause")
            Button { pausePlayback(); seek(to: 0) } label: { Image(systemName: "stop.fill").frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("정지 및 처음으로")
            Button { seek(by: 1.0 / 30.0) } label: { Image(systemName: "forward.frame.fill").frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("다음 프레임")
            Spacer(minLength: 2)
        }.font(.system(size: 14)).foregroundStyle(AppTheme.primaryText).padding(.horizontal, 12).padding(.vertical, 5)
            .background(AppTheme.surface)
    }

    private var mediaMetadataKey: String {
        let video = (project.videoLayers ?? []).map { $0.id.uuidString + $0.clip.fileName }
        let audio = (project.cues ?? []).map(\.file) + [project.musicFile].compactMap { $0 }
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
        let files = Set((project.cues ?? []).map(\.file) + [project.musicFile].compactMap { $0 })
        for file in files where audioDurations[file] == nil {
            let asset = AVURLAsset(url: library.projectFile(file, projectID: project.id))
            if let track = try? await asset.loadTracks(withMediaType: .audio).first,
               let range = try? await track.load(.timeRange), !Task.isCancelled, range.duration.seconds.isFinite {
                audioDurations[file] = max(0, range.duration.seconds)
                if range.end.seconds.isFinite { audioSourceEnds[file] = max(0, range.end.seconds) }
                if range.start.seconds.isFinite { audioSourceStarts[file] = max(0, range.start.seconds) }
            }
        }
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
        for cue in project.cues ?? [] {
            let available = max(0, (audioSourceEnds[cue.file] ?? (cue.sourceStart + (cue.length ?? 0))) - cue.sourceStart)
            let duration = min(cue.length ?? available, available) / max(0.25, cue.speed)
            rows.append(StudioTrack(id: .cue(cue.id), title: cue.label, icon: cue.kind == "music" ? "music.note" : "waveform", color: AppTheme.audio,
                                    start: cue.start, end: min(project.duration, cue.start + duration), editableEdges: audioSourceEnds[cue.file] != nil))
        }
        let order = TimelineTrackOrder.resolved(stored: project.timelineTrackOrder, available: rows.map { $0.id.storageID })
        let byID = Dictionary(rows.map { ($0.id.storageID, $0) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { byID[$0] }
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("타임라인").font(.system(size: 12, weight: .bold))
                Text("\(studioTracks.count + 1)개 트랙").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                if studioTracks.count > 1 {
                    Image(systemName: "line.3.horizontal").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.secondaryText).accessibilityLabel("트랙 왼쪽 손잡이로 위아래 순서 이동")
                }
                Spacer(minLength: 0)
                Button { zoomTimeline(by: 1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 40, height: 44) }.accessibilityLabel("타임라인 축소")
                Button { zoomTimeline(by: 1.5) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 40, height: 44) }.accessibilityLabel("타임라인 확대")
                Button {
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
                        ScrollView(.vertical) {
                            VStack(spacing: trackLaneSpacing) {
                                HStack(spacing: 0) {
                                    laneLabel("V1", icon: "film.fill", color: AppTheme.video, width: labelWidth)
                                    ZStack(alignment: .leading) {
                                        AppTheme.elevated.opacity(0.6)
                                        HStack(spacing: 0) {
                                            ForEach(project.clips) { clip in
                                                clipTile(clip, timelineWidth: width).frame(width: max(1, pps * clip.duration))
                                                    .zIndex((selectedClipID == clip.id && selectedTrack == nil) ? 3 : 0)
                                            }
                                        }.fixedSize(horizontal: true, vertical: false)
                                            .offset(x: width / 2 - CGFloat(timelineCenterTime) * pps)
                                        ForEach(Array(project.clips.dropLast().enumerated()), id: \.element.id) { index, clip in
                                            let boundary = project.clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
                                            let target = project.clips[index + 1]
                                            Button {
                                                pausePlayback(); transitionBoundary = TransitionBoundary(id: clip.id, nextID: target.id)
                                            } label: {
                                                Image(systemName: "arrow.left.arrow.right")
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundStyle(clip.transitionTarget == target.id && clip.transitionOut != nil ? AppTheme.accentForeground : AppTheme.primaryText).frame(width: 32, height: 32)
                                                    .background(clip.transitionTarget == target.id && clip.transitionOut != nil ? AppTheme.accent : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                                            }.buttonStyle(.plain).accessibilityLabel("클립 사이 화면 전환")
                                                .position(x: width / 2 + CGFloat(boundary - timelineCenterTime) * pps, y: 28)
                                                .zIndex(2)
                                        }
                                    }.frame(width: width, height: 56, alignment: .leading).clipped()
                                        .contentShape(Rectangle()).simultaneousGesture(scrubGesture(pps: pps))
                                }
                                let rows = studioTracks
                                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                    HStack(spacing: 0) {
                                        trackOrderHandle(row, index: index, count: rows.count, width: labelWidth)
                                        timelineRow(row, width: width, pps: pps)
                                    }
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
                        Rectangle().fill(AppTheme.accent).frame(width: 2)
                            .frame(maxHeight: .infinity).offset(x: labelWidth + width / 2 - 1 - CGFloat(timelineViewportOffset) * pps).allowsHitTesting(false)
                    }
                }
                .clipped()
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
        .onChange(of: trackRowGestureActive) { _, active in
            // 시스템이 드래그를 취소하면 저장된 순서는 그대로 두고 표시만 정리합니다.
            guard !active else { return }
            DispatchQueue.main.async {
                if !trackRowGestureActive { trackRowDrag = nil }
            }
        }
    }

    private func trackOrderHandle(_ row: StudioTrack, index: Int, count: Int, width: CGFloat) -> some View {
        Button { selectTrack(row) } label: {
            HStack(spacing: 5) {
                Image(systemName: row.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(row.color)
                if count > 1 {
                    Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(trackRowDrag?.id == row.id ? AppTheme.accent : AppTheme.secondaryText)
                }
            }.frame(width: width, height: trackLaneHeight)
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

    private func trackRowOrderGesture(_ row: StudioTrack) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($trackRowGestureActive) { _, state, transaction in
                state = true; transaction.disablesAnimations = true
            }
            .onChanged { event in
                guard trackDrag == nil, trimDragClipID == nil, clipDragID == nil, scrubStart == nil else { return }
                if trackRowDrag == nil {
                    guard abs(event.translation.height) > abs(event.translation.width) else { return }
                    let order = studioTracks.map { $0.id.storageID }
                    guard order.count > 1, let index = order.firstIndex(of: row.id.storageID) else { return }
                    pausePlayback(); selectTrack(row, seekIfOutside: false)
                    trackRowDrag = TrackRowDrag(id: row.id, order: order, startIndex: index, targetIndex: index)
                }
                guard let drag = trackRowDrag, drag.id == row.id else { return }
                let target = TimelineTrackOrder.targetIndex(start: drag.startIndex, translation: event.translation.height,
                                                            rowPitch: trackLaneHeight + trackLaneSpacing, count: drag.order.count)
                if target != drag.targetIndex {
                    trackRowDrag?.targetIndex = target
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .onEnded { event in
                guard let drag = trackRowDrag, drag.id == row.id else { return }
                trackRowDrag = nil
                guard studioTracks.map({ $0.id.storageID }) == drag.order else { return }
                let target = TimelineTrackOrder.targetIndex(start: drag.startIndex, translation: event.translation.height,
                                                            rowPitch: trackLaneHeight + trackLaneSpacing, count: drag.order.count)
                moveTrackRow(row.id, to: target)
            }
    }

    private func moveTrackRow(_ id: TrackKind, to index: Int) {
        let order = studioTracks.map { $0.id.storageID }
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
                    Button(layer.greenScreen == true ? "그린스크린 해제" : "그린스크린 적용") {
                        pushUndo()
                        project.videoLayers?[index].greenScreen = layer.greenScreen != true
                        persist(); refreshPreview()
                    }
                    Button(layer.circleMask == true || layer.maskShape != nil ? "마스크 해제" : "원형 마스크") {
                        pushUndo()
                        let isMasked = layer.maskShape != nil || layer.circleMask == true
                        project.videoLayers?[index].circleMask = !isMasked
                        project.videoLayers?[index].maskShape = nil
                        persist(); refreshPreview()
                    }
                    Menu("위치 키프레임") {
                        ForEach(["왼쪽 위","오른쪽 위","중앙","왼쪽 아래","오른쪽 아래"], id: \.self) { label in
                            Button(label) {
                                let x = label.contains("왼쪽") ? 0.18 : (label.contains("오른쪽") ? 0.82 : 0.5)
                                let y = label.contains("위") ? 0.18 : (label.contains("아래") ? 0.82 : 0.5)
                                pushUndo()
                                project.videoLayers?[index].motion = MotionPoint.setting(layer.motion, time: playhead - layer.start, position: CGPoint(x: x,y: y))
                                persist(); refreshPreview()
                            }
                        }
                    }.disabled(playhead < layer.start || playhead > layer.start + layer.clip.duration)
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
        DragGesture(minimumDistance: 10, coordinateSpace: .global).onChanged { value in
            guard trimDragClipID == nil, clipDragID == nil, trackDrag == nil, trackRowDrag == nil else { return }
            guard scrubStart != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
            if scrubStart == nil { pausePlayback(); scrubStart = timelineCenterTime }
            seek(to: (scrubStart ?? playhead) - Double(value.translation.width / pps))
        }.onEnded { _ in scrubStart = nil }
    }

    private func selectTrack(_ row: StudioTrack, seekIfOutside: Bool = true) {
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
        if seekIfOutside && (playhead < row.start || playhead >= row.end) { seek(to: row.start) }
    }

    private func displayRange(_ row: StudioTrack) -> ClosedRange<Double> {
        let start = min(project.duration, max(0, row.start)), end = max(start, min(project.duration, row.end))
        guard let drag = trackDrag, drag.id == row.id else { return start...end }
        if let leading = drag.leading {
            let range = TimelineMath.trimmed(start: drag.start, end: drag.end, delta: drag.delta, leading: leading, duration: project.duration)
            if case .cue(let id) = row.id, let cue = project.cues?.first(where: { $0.id == id }),
               let sourceEnd = audioSourceEnds[cue.file] {
                let speed = max(0.25, cue.speed)
                let earliest = max(0, row.start - cue.sourceStart / speed)
                let latest = min(project.duration, row.start + max(0, sourceEnd - cue.sourceStart) / speed)
                if leading { return min(range.upperBound, max(earliest, range.lowerBound))...range.upperBound }
                return range.lowerBound...max(range.lowerBound, min(latest, range.upperBound))
            }
            return range
        }
        let length = max(0, drag.end - drag.start)
        let moved = TimelineMath.moved(start: drag.start, length: length, delta: drag.delta, duration: project.duration)
        return moved...min(project.duration, moved + length)
    }

    private func timelineRow(_ row: StudioTrack, width: CGFloat, pps: CGFloat) -> some View {
        let range = displayRange(row)
        let selected = selectedTrack == row.id
        let locked = isTrackLocked(row.id)
        let hidden = isTrackHidden(row.id)
        let tileWidth = max(12, CGFloat(range.upperBound - range.lowerBound) * pps)
        return ZStack(alignment: .leading) {
            AppTheme.elevated.opacity(0.48)
                .contentShape(Rectangle()).gesture(scrubGesture(pps: pps))
            HStack(spacing: 0) {
                if selected && !locked && row.editableEdges && tileWidth >= 48 { laneHandle(row, leading: true, pps: pps) }
                HStack(spacing: 4) {
                    Image(systemName: locked ? "lock.fill" : hidden ? "eye.slash.fill" : row.icon).font(.system(size: 10, weight: .medium))
                    Text(row.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                }.padding(.horizontal, 5).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { selectTrack(row) }
                .gesture(trackGesture(row, leading: nil, pps: pps))
                if selected && !locked && row.editableEdges && tileWidth >= 48 { laneHandle(row, leading: false, pps: pps) }
            }
            .frame(width: tileWidth, height: 34)
            .foregroundStyle(row.color)
            .background(row.color.opacity(selected ? 0.33 : 0.19), in: RoundedRectangle(cornerRadius: 5))
            .background {
                if case .cue(let id) = row.id, let cue = project.cues?.first(where: { $0.id == id }) {
                    let speed = max(0.25, cue.speed)
                    let shift = trackDrag?.id == row.id && trackDrag?.leading == true ? (range.lowerBound - row.start) * speed : 0
                    AudioWaveformView(url: library.projectFile(cue.file, projectID: project.id),
                                      sourceStart: max(0, cue.sourceStart + shift), sourceLength: max(0, range.upperBound - range.lowerBound) * speed)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                } else if case .music = row.id, let file = project.musicFile {
                    AudioWaveformView(url: library.projectFile(file, projectID: project.id),
                                      sourceStart: audioSourceStarts[file] ?? 0,
                                      sourceLength: max(0, range.upperBound - range.lowerBound))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? AppTheme.accent : row.color.opacity(0.4), lineWidth: selected ? 2 : 1))
            .offset(x: width / 2 + CGFloat(range.lowerBound - timelineCenterTime) * pps)
            .accessibilityLabel("\(row.title), \(range.lowerBound.timeLabel)부터 \(range.upperBound.timeLabel)까지\(locked ? ", 잠김" : "")\(hidden ? ", 숨김 또는 음소거" : "")")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }.frame(width: width, height: trackLaneHeight, alignment: .leading).clipped()
    }

    private func laneHandle(_ row: StudioTrack, leading: Bool, pps: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(AppTheme.accent).frame(width: 4, height: 22)
            .frame(width: 18, height: 34).contentShape(Rectangle())
            .highPriorityGesture(trackGesture(row, leading: leading, pps: pps))
            .accessibilityLabel(leading ? "시작점 조절" : "종료점 조절")
    }

    private func trackGesture(_ row: StudioTrack, leading: Bool?, pps: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global).onChanged { event in
            guard !isTrackLocked(row.id), trackRowDrag == nil else { return }
            if trackDrag == nil {
                guard abs(event.translation.width) > abs(event.translation.height) else { return }
                pausePlayback(); selectTrack(row, seekIfOutside: false)
                trackDrag = TrackDrag(id: row.id, start: min(project.duration, max(0, row.start)), end: min(project.duration, max(row.start, row.end)), leading: leading)
            }
            guard trackDrag?.id == row.id else { return }
            trackDrag?.delta = Double(event.translation.width / pps)
        }.onEnded { _ in
            guard trackDrag?.id == row.id else { return }
            let range = displayRange(row)
            let edge = trackDrag?.leading
            trackDrag = nil
            guard abs(range.lowerBound - row.start) > 0.001 || abs(range.upperBound - row.end) > 0.001 else { return }
            applyTrackRange(row, range: range, edge: edge)
        }
    }

    private func isTrackHidden(_ track: TrackKind) -> Bool {
        switch track {
        case .overlay(let id): return project.canvasOverlays.first(where: { $0.id == id })?.hidden == true
        case .pip(let id): return project.videoLayers?.first(where: { $0.id == id })?.hidden == true
        case .cue(let id): return project.cues?.first(where: { $0.id == id })?.muted == true
        case .music: return false
        }
    }

    private func isTrackLocked(_ track: TrackKind) -> Bool {
        switch track {
        case .overlay(let id): return project.canvasOverlays.first(where: { $0.id == id })?.locked == true
        case .pip(let id): return project.videoLayers?.first(where: { $0.id == id })?.locked == true
        case .cue(let id): return project.cues?.first(where: { $0.id == id })?.locked == true
        case .music: return false
        }
    }

    private func applyTrackRange(_ row: StudioTrack, range: ClosedRange<Double>, edge: Bool?) {
        pushUndo()
        switch row.id {
        case .overlay(let id):
            if let index = project.overlays?.firstIndex(where: { $0.id == id }) {
                project.overlays?[index].visibleFrom = range.lowerBound
                project.overlays?[index].visibleUntil = range.upperBound
                if edge == nil {
                    let delta = range.lowerBound - row.start
                    func shifted(_ points: [MotionPoint]?) -> [MotionPoint]? {
                        points?.map { MotionPoint(time: $0.time + delta, x: $0.x, y: $0.y, easing: $0.easing) }
                    }
                    if var item = project.overlays?[index] {
                        item.motion = shifted(item.motion)
                        item.scaleMotion = shifted(item.scaleMotion)
                        item.rotationMotion = shifted(item.rotationMotion)
                        item.opacityMotion = shifted(item.opacityMotion)
                        project.overlays?[index] = item
                    }
                }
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
                } else { layer.start = range.lowerBound }
                project.videoLayers?[index] = layer
            }
            persist(); refreshPreview()
        case .music:
            project.musicStart = range.lowerBound; persist(); refreshPreview()
        case .cue(let id):
            if let index = project.cues?.firstIndex(where: { $0.id == id }), let cue = project.cues?[index] {
                if let edge, let sourceEnd = audioSourceEnds[cue.file] {
                    project.cues?[index] = cue.trimmed(to: range, leading: edge, sourceEnd: sourceEnd)
                } else {
                    project.cues?[index].start = range.lowerBound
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
                            if let row = studioTracks.first(where: { $0.id == .pip(layer.id) }) { selectTrack(row, seekIfOutside: false) }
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
                            if value.motion != nil { value.motion = MotionPoint.setting(value.motion, time: playhead - value.start, position: target) }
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

    private func clipTile(_ clip: EditClip, timelineWidth: CGFloat) -> some View {
        let selected = selectedClipID == clip.id && selectedTrack == nil
        return ZStack {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 7).fill(AppTheme.elevated)
                ClipThumbnailStrip(url: library.mediaURL(for: clip, projectID: project.id),
                                   start: trimDragClipID == clip.id ? trimDragStart : clip.start,
                                   end: trimDragClipID == clip.id ? trimDragEnd : clip.end)
                Text(clip.duration.timeLabel).foregroundStyle(.white).font(.system(size: 9, weight: .medium, design: .monospaced)).padding(4).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4)).padding(5)
            }.overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? AppTheme.accent : .clear, lineWidth: 2))
                .simultaneousGesture(TapGesture().onEnded {
                    selectedClipID = clip.id
                    selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                    activeTool = "자르기"; inspectorOpen = true
                })
                .gesture(
                    LongPressGesture(minimumDuration: 0.28)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                        .onChanged { value in
                            guard case .second(true, let drag?) = value else { return }
                            pausePlayback()
                            selectedClipID = clip.id
                            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                            clipDragID = clip.id
                            clipDragOffset = drag.translation
                        }
                        .onEnded { value in
                            guard case .second(true, let drag?) = value else { resetClipDrag(); return }
                            reorderClip(clip.id, translation: drag.translation.width)
                        }
                )
                .offset(clipDragID == clip.id ? clipDragOffset : .zero)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("영상 클립, 길이 \(clip.duration.timeLabel)")
                .accessibilityHint("탭하여 선택하고 길게 눌러 순서를 변경합니다.")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction {
                    selectedClipID = clip.id; selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                    activeTool = "자르기"; inspectorOpen = true
                }
        }
        .overlay(alignment: .leading) {
            if selected || trimDragClipID == clip.id {
                trimHandle(clip: clip, leading: true, timelineWidth: timelineWidth).frame(width: 36).offset(x: -18)
            }
        }
        .overlay(alignment: .trailing) {
            if selected || trimDragClipID == clip.id {
                trimHandle(clip: clip, leading: false, timelineWidth: timelineWidth).frame(width: 36).offset(x: 18)
            }
        }
    }

    // 원본 방향을 적용한 프레임에 편집된 회전과 좌우 반전을 추가합니다.
    private func trimFrameImage(_ frame: CGImage, clip: EditClip) -> UIImage {
        let image = UIImage(cgImage: frame)
        let degrees = clip.rotationDegrees ?? 0
        guard degrees != 0 || clip.mirrored == true else { return image }
        let size = CGSize(width: frame.width, height: frame.height)
        let bounds = CompositionBuilder.rotatedBounds(size: size, degrees: degrees)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
        return renderer.image { rendererContext in
            let context = rendererContext.cgContext
            context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
            if clip.mirrored == true { context.scaleBy(x: -1, y: 1) }
            context.rotate(by: degrees * .pi / 180)
            image.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        }
    }

    private func beginTrimPreview(for clip: EditClip) {
        trimPreviewTask?.cancel()
        trimPreviewGenerator?.cancelAllCGImageGeneration()
        trimCompositionGenerator?.cancelAllCGImageGeneration()
        trimPreviewImage = nil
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
                    let composedTime = originalStart + (time - clip.start) / min(2, max(0.25, clip.speed))
                    if insideOriginal, let compositionGenerator,
                       let (frame, _) = try? await compositionGenerator.image(at: CMTime(seconds: composedTime, preferredTimescale: 600)), !Task.isCancelled {
                        if trimPreviewRequestedTime == time { trimPreviewImage = UIImage(cgImage: frame) }
                    } else if let (frame, _) = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)), !Task.isCancelled {
                        if trimPreviewRequestedTime == time { trimPreviewImage = trimFrameImage(frame, clip: clip) }
                    }
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func trimHandle(clip: EditClip, leading: Bool, timelineWidth: CGFloat) -> some View {
        ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 6)
                .fill(AppTheme.accent)
                .frame(width: 24, height: 48)
                .overlay {
                    Capsule().fill(.white).frame(width: 3, height: 18)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.7), lineWidth: 1)
                }
        }
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { value in
                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                selectedClipID = clip.id
                if trimDragClipID != clip.id {
                    pausePlayback()
                    trimDragClipID = clip.id
                    trimDragStart = project.clips[index].start
                    trimDragEnd = project.clips[index].end
                    trimDragSecondsPerPoint = clip.speed / Double(60 * timelineZoom)
                    trimInitialViewportOffset = timelineViewportOffset
                    beginTrimPreview(for: clip)
                    trimUndoSnapshot = snapshot()
                }
                let delta = Double(value.translation.width) * trimDragSecondsPerPoint
                if leading {
                    project.clips[index].start = min(trimDragEnd - 0.1, max(project.clips[index].sourceStart ?? 0, trimDragStart + delta))
                    // 앞부분을 줄이면 뒤 클립의 시간도 당겨지므로 화면 중심을 함께 이동합니다.
                    timelineViewportOffset = trimInitialViewportOffset - (project.clips[index].start - trimDragStart) / max(0.25, min(2, clip.speed))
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
                let target = leading ? edited.start : max(edited.start, edited.end - 1.0 / 30.0)
                trimPreviewRequestedTime = target
                trimOverlayTime = clipStart(edited) + (target - edited.start) / min(2, max(0.25, edited.speed))
            }.onEnded { _ in
                trimPreviewTask?.cancel(); trimPreviewTask = nil
                trimPreviewGenerator?.cancelAllCGImageGeneration(); trimPreviewGenerator = nil
                trimCompositionGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator = nil
                trimPreviewRequestedTime = nil; trimPreviewImage = nil
                trimOverlayTime = nil
                trimDragClipID = nil
                if let edited = project.clips.first(where: { $0.id == clip.id }) {
                    if (abs(edited.start - trimDragStart) > 0.000001 || abs(edited.end - trimDragEnd) > 0.000001), let original = trimUndoSnapshot {
                        pushUndo(original)
                    }
                    let originalDuration = (trimDragEnd - trimDragStart) / min(2, max(0.25, edited.speed))
                    if leading, let index = project.clips.firstIndex(where: { $0.id == clip.id }) {
                        let shift = (edited.start - trimDragStart) / min(2, max(0.25, edited.speed))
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
                    let target = clipStart(edited) + (leading ? 0 : max(0, edited.duration - 1.0 / 30.0))
                    timelineViewportOffset += playhead - target
                    playhead = target
                }
                trimUndoSnapshot = nil
                if playhead > project.duration {
                    timelineViewportOffset += playhead - project.duration
                    playhead = project.duration
                }
                persist()
                refreshPreview()
            })
            .frame(minWidth: 36, minHeight: 48)
            .accessibilityLabel(leading ? "클립 시작 부분 자르기" : "클립 끝 부분 자르기")
    }

    private var selectedItemDescription: String? {
        if let selectedTrack {
            return studioTracks.first(where: { $0.id == selectedTrack })?.title
        }
        guard let clip = selectedClip, let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return nil }
        return "클립 \(index + 1) · \(clip.duration.timeLabel)"
    }

    private var toolPanel: some View {
        VStack(spacing: 0) {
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
                }.font(.system(size: 12, weight: .medium)).frame(height: activeTool == "자르기" && selectedClip != nil ? 64 : 48)
            }
            toolNavigation
        }.padding(.vertical, 5).background(AppTheme.background)
    }

    private var inspectorActions: some View {
        HStack(spacing: 12) {
            if activeTool == "자르기", let clip = selectedClip {
                AnyView(HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Button { splitSelected() } label: { Label("분할", systemImage: "scissors") }
                        .disabled(!canCut(clip, margin: 0.12)).opacity(canCut(clip, margin: 0.12) ? 1 : 0.45)
                    Button(role: .destructive) { removeClip(clip) } label: { Label("삭제", systemImage: "trash") }
                        .disabled(project.clips.count <= 1).opacity(project.clips.count <= 1 ? 0.45 : 1)
                    Button(clip.volume == 0 ? "소리 켜기" : "음소거", systemImage: clip.volume == 0 ? "speaker.wave.2" : "speaker.slash") { editClip(clip) { $0.volume = ($0.volume == 0) ? 1 : 0 } }
                    Button { duplicateClip(clip) } label: { Label("복제", systemImage: "plus.square.on.square") }
                }.font(.system(size: 12, weight: .medium)).buttonStyle(.bordered).tint(AppTheme.accent)
                Text("분할하려면 재생 위치를 클립 안쪽으로 이동하세요")
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                    .opacity(canCut(clip, margin: 0.12) ? 0 : 1)
                    .accessibilityHidden(canCut(clip, margin: 0.12))
                }

                })
            }
            if activeTool == "회전", let clip = selectedClip {
                AnyView(HStack(spacing: 12) {
                HStack(spacing: 10) {
                    Button("90도 회전", systemImage: "rotate.right") {
                        editClip(clip) { $0.rotationDegrees = (($0.rotationDegrees ?? 0) + 90).truncatingRemainder(dividingBy: 360) }
                    }
                    Button("좌우 반전", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                        editClip(clip) { $0.mirrored = !($0.mirrored ?? false) }
                    }
                }.font(.system(size: 12, weight: .medium)).buttonStyle(.bordered).tint(AppTheme.accent)

                })
            }
            if activeTool == "속도", selectedClip != nil {
                AnyView(HStack(spacing: 12) {
                HStack {
                    Text("클립 속도").font(.system(size: 12, weight: .medium))
                    Slider(value: Binding(get: { selectedClip?.speed ?? 1 }, set: { setSelectedSpeed($0) }), in: 0.25...2, step: 0.05, onEditingChanged: { editing in if !editing { finishAdjustingSpeed() } }).tint(AppTheme.accent).frame(width: 160)
                    Text(String(format: "%.2g×", selectedClip?.speed ?? 1)).font(.system(size: 11, design: .monospaced)).frame(width: 36)
                }.padding(.horizontal, 18)

                })
            }
            if activeTool == "순서", let clip = selectedClip {
                AnyView(HStack(spacing: 12) {
                HStack(spacing: 12) {
                    Button { moveSelectedClip(direction: -1) } label: { Label("왼쪽으로", systemImage: "arrow.left") }
                    Button { moveSelectedClip(direction: 1) } label: { Label("오른쪽으로", systemImage: "arrow.right") }
                }.font(.system(size: 12, weight: .medium)).buttonStyle(.bordered).tint(AppTheme.accent)
                    .accessibilityLabel("선택한 클립 \(clip.fileName)의 순서 변경")

                })
            }
            if activeTool == "캔버스" {
                AnyView(HStack(spacing: 12) {
                HStack {
                    ForEach(["원본", "9:16", "16:9", "1:1"], id: \.self) { ratio in
                        Button(ratio) {
                            let canvas = ratio == "원본" ? nil : ratio
                            guard project.canvas != canvas else { return }
                            pushUndo()
                            project.canvas = canvas
                            persist()
                            refreshPreview()
                        }.tint((project.canvas ?? "원본") == ratio ? AppTheme.accent : AppTheme.secondaryText)
                    }
                }.buttonStyle(.bordered)

                })
            }
            if activeTool == "캔버스", let clip = selectedClip {
                AnyView(HStack(spacing: 12) {
                Menu("여백 · 화면 배치") {
                    ForEach(["검정","흰색","크림","블루","흐림"], id: \.self) { label in
                        Button(label) { editClip(clip) { $0.backdrop = ["흐림":"blur","흰색":"white","크림":"cream","블루":"blue"][label] } }
                    }
                    ForEach(["시작 가장자리","가운데","끝 가장자리"], id: \.self) { label in
                        Button(label) { editClip(clip) { $0.alignment = label == "가운데" ? 0.5 : (label == "끝 가장자리" ? 1 : 0) } }
                    }
                }

                })
            }
            if activeTool == "오디오", let clip = selectedClip {
                AnyView(HStack(spacing: 12) {
                Menu {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { percent in
                        Button(percent == 0 ? "음소거" : "\(percent)%") {
                            guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                            let volume = Float(percent) / 100
                            guard volume != (clip.volume ?? 1) else { return }
                            pushUndo()
                            project.clips[index].volume = volume
                            persist()
                            refreshPreview()
                        }
                    }
                } label: {
                    Label("원본 음량 \(Int((clip.volume ?? 1) * 100))%", systemImage: "speaker.wave.2")
                }.frame(minHeight: 44)

                })
            }
            if activeTool == "오디오" {
                AnyView(HStack(spacing: 12) {
                audioInspector()
                HStack {
                    Menu("사운드") {
                        if let clip = selectedClip {
                            Button("선택 영상의 소리 분리") {
                                Task {
                                    do {
                                        let asset = AVURLAsset(url: library.mediaURL(for: clip, projectID: project.id))
                                        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw ProjectError.cannotReadSelectedMedia }
                                        guard let index = project.clips.firstIndex(of: clip) else { return }
                                        pushUndo()
                                        let cue = AudioCue(file: clip.fileName, label: "분리한 소리", start: clipStart(clip),
                                                           sourceStart: clip.start, length: clip.end - clip.start, speed: clip.speed, volume: clip.volume ?? 1)
                                        project.cues = (project.cues ?? []) + [cue]
                                        project.clips[index].volume = 0
                                        persist(); refreshPreview()
                                    } catch { importError = error.localizedDescription }
                                }
                            }.disabled(clip.volume == 0)
                        }
                        Menu("효과음") {
                            ForEach(["팝","차임","클릭","스윕","띵","통통","알림","카운트"], id: \.self) { sound in
                                Button(sound) {
                                    do {
                                        let file = try library.soundEffect(sound, projectID: project.id)
                                        addCue(AudioCue(file: file, label: sound, start: playhead))
                                    } catch { importError = error.localizedDescription }
                                }
                            }
                        }.disabled(playhead >= project.duration)
                        ForEach(project.cues ?? []) { cue in
                            Menu("\(cue.label) · \(cue.start.timeLabel)") {
                                Button("현재 위치로 이동") {
                                    guard let index = project.cues?.firstIndex(where: { $0.id == cue.id }) else { return }
                                    pushUndo(); project.cues?[index].start = playhead; persist(); refreshPreview()
                                }.disabled(playhead >= project.duration)
                                Button("소리 삭제", role: .destructive) {
                                    pushUndo(); project.cues?.removeAll { $0.id == cue.id }; persist(); refreshPreview()
                                }
                            }.disabled(cue.locked == true)
                        }
                    }
                    Button(recorder == nil ? "녹음" : "녹음 완료") {
                        if recorder != nil { finishRecording() } else { Task { await beginRecording() } }
                    }.disabled(preparingRecording || (recorder == nil && playhead >= project.duration))

                    Button { pausePlayback(); audioLibraryTab = "음악"; showAudioLibrary = true } label: {
                        Label("음악·효과음", systemImage: "music.note.list")
                    }.disabled(importing)
                    if project.musicFile != nil {
                        Button("여기서 시작") {
                            pushUndo(); project.musicStart = playhead; persist(); refreshPreview()
                        }.disabled(playhead >= project.duration)
                        Button("음악 제거", role: .destructive) {
                            pushUndo()
                            project.musicFile = nil
                            project.musicStart = nil
                            persist()
                            refreshPreview()
                        }
                    }
                }.buttonStyle(.bordered)

                })
            }
            if activeTool == "효과", let clip = selectedClip {
                AnyView(HStack(spacing: 12) {
                Menu {
                    Button("모든 효과 제거") { editClip(clip) { $0.visualEffect = nil; $0.effectStart = nil; $0.effectEnd = nil; $0.effectIntensity = nil; $0.additionalEffects = nil } }
                    ForEach(["움직임", "필름", "색상과 빛", "왜곡과 블러"], id: \.self) { category in
                        Menu(category) {
                            ForEach(videoEffects(category), id: \.self) { effect in
                                Button { editClip(clip) { if $0.visualEffect != effect { $0.visualEffect = effect; $0.effectStart = nil; $0.effectEnd = nil; $0.effectIntensity = nil } } } label: {
                                    if clip.visualEffect == effect { Label(effectTitle(effect), systemImage: "checkmark") } else { Text(effectTitle(effect)) }
                                }
                            }
                        }
                    }
                } label: { Label("영상 효과", systemImage: "sparkles.tv") }
                if clip.visualEffect != nil {
                    effectAdjustment("시작", clip: clip, key: "start", value: clip.effectStart ?? 0, range: 0...max(0.001, clip.duration))
                    effectAdjustment("끝", clip: clip, key: "end", value: clip.effectEnd ?? clip.duration, range: 0...max(0.001, clip.duration))
                    effectAdjustment("강도", clip: clip, key: "intensity", value: clip.effectIntensity ?? 1, range: 0...1)
                }

                Menu("효과 추가") {
                    ForEach(["움직임", "필름", "색상과 빛", "왜곡과 블러"], id: \.self) { category in
                        Menu(category) {
                            ForEach(videoEffects(category), id: \.self) { effect in
                                Button(effectTitle(effect)) {
                                    editClip(clip) { value in
                                        var effects = value.additionalEffects ?? []
                                        effects.append(ClipEffect(kind: effect, end: value.duration))
                                        value.additionalEffects = effects
                                    }
                                }
                            }
                        }
                    }
                }
                ForEach(clip.additionalEffects ?? []) { effect in
                    Text(effectTitle(effect.kind))
                    extraEffectAdjustment("시작", clip: clip, effect: effect, key: "start")
                    extraEffectAdjustment("끝", clip: clip, effect: effect, key: "end")
                    extraEffectAdjustment("강도", clip: clip, effect: effect, key: "intensity")
                    Button("효과 삭제", role: .destructive) {
                        editClip(clip) { $0.additionalEffects?.removeAll { $0.id == effect.id } }
                    }
                }
                Button {
                    guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                    pushUndo()
                    project.clips[index].fadeIn = !(clip.fadeIn ?? false)
                    persist()
                    refreshPreview()
                } label: {
                    Label("페이드 인", systemImage: clip.fadeIn == true ? "checkmark.circle.fill" : "circle")
                        .frame(minHeight: 44)
                }

                })
            }
            if activeTool == "텍스트" || activeTool == "스티커" {
                AnyView(HStack(spacing: 12) {
                Button(activeTool == "텍스트" ? "텍스트 추가" : "스티커 선택", systemImage: "plus") {
                    pausePlayback()
                    if activeTool == "텍스트" { beginTextMode(nil) }
                    else { beginStickerMode(nil) }
                }.buttonStyle(.borderedProminent)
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
                if let item = project.canvasOverlays.first(where: { $0.id == overlaySelection && ($0.text != nil) == (activeTool == "텍스트") }) {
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
            if activeTool == "필터", let clip = selectedClip {
                AnyView(HStack(spacing: 12) {
                Button("상세 보정", systemImage: "slider.horizontal.3") { showColorEditor = true }
                    .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                Menu("색감 선택") {
                    ForEach(["원본", "따뜻하게", "차갑게","흑백","누아르","페이드","크롬","즉석사진","토널"], id: \.self) { label in
                        let filter: String? = ["따뜻하게":"warm","차갑게":"cool","흑백":"mono","누아르":"noir","페이드":"fade","크롬":"chrome","즉석사진":"instant","토널":"tonal"][label]
                        Button(label) {
                            guard clip.tintFilter != filter,
                                  let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                            pushUndo()
                            project.clips[index].tintFilter = filter
                            project.clips[index].filterIntensity = nil
                            persist()
                            refreshPreview()
                        }.tint(clip.tintFilter == filter ? AppTheme.accent : AppTheme.secondaryText)
                    }
                }.buttonStyle(.bordered)
                if clip.tintFilter != nil {
                    colorAdjustment("필터 강도", clip: clip, key: "filterIntensity", value: clip.filterIntensity ?? 1, range: 0...1)
                }
                Menu("HSL · \(["빨강", "노랑", "초록", "청록", "파랑", "자홍"][hslBand])") {
                    ForEach(0..<6, id: \.self) { index in
                        Button(["빨강", "노랑", "초록", "청록", "파랑", "자홍"][index]) { hslBand = index }
                    }
                    Button("HSL 초기화") { editClip(clip) { $0.hslAdjustments = nil } }
                }
                hslAdjustment("색상", clip: clip, band: hslBand, key: "hue")
                hslAdjustment("채도", clip: clip, band: hslBand, key: "saturation")
                hslAdjustment("명도", clip: clip, band: hslBand, key: "lightness")
                Menu("RGB 곡선 · \(curveChannel == "red" ? "빨강" : curveChannel == "green" ? "초록" : "파랑")") {
                    Button("빨강") { curveChannel = "red" }
                    Button("초록") { curveChannel = "green" }
                    Button("파랑") { curveChannel = "blue" }
                    Button("곡선 초기화") { editClip(clip) { $0.rgbCurves = nil } }
                }
                ForEach(0..<5, id: \.self) { point in
                    rgbCurveAdjustment(clip: clip, channel: curveChannel, point: point)
                }
                Button("LUT 가져오기") { lutTargetClipID = clip.id; showLUTImporter = true }
                if clip.lutFile != nil {
                    colorAdjustment("LUT 강도", clip: clip, key: "lutIntensity", value: clip.lutIntensity ?? 1, range: 0...1)
                    Button("LUT 제거") { editClip(clip) { $0.lutFile = nil; $0.lutIntensity = nil } }
                }
                colorAdjustment("밝기", clip: clip, key: "brightness", value: clip.brightness ?? 0, range: -0.5...0.5)
                colorAdjustment("대비", clip: clip, key: "contrast", value: clip.contrast ?? 1, range: 0...2)
                colorAdjustment("채도", clip: clip, key: "saturation", value: clip.saturation ?? 1, range: 0...2)
                colorAdjustment("노출", clip: clip, key: "exposure", value: clip.exposure ?? 0, range: -2...2)
                colorAdjustment("색온도", clip: clip, key: "warmth", value: clip.warmth ?? 0, range: -1...1)
                colorAdjustment("색조", clip: clip, key: "hue", value: clip.hue ?? 0, range: -1...1)
                colorAdjustment("하이라이트", clip: clip, key: "highlights", value: clip.highlights ?? 1, range: 0...1)
                colorAdjustment("그림자", clip: clip, key: "shadows", value: clip.shadows ?? 0, range: 0...1)
                colorAdjustment("선명도", clip: clip, key: "sharpness", value: clip.sharpness ?? 0, range: 0...2)
                colorAdjustment("비네팅", clip: clip, key: "vignetteAmount", value: clip.vignetteAmount ?? 0, range: 0...2)
                Button("보정 초기화") {
                    guard clip.brightness != nil || clip.contrast != nil || clip.saturation != nil || clip.exposure != nil || clip.warmth != nil || clip.hue != nil || clip.sharpness != nil || clip.vignetteAmount != nil || clip.highlights != nil || clip.shadows != nil else { return }
                    editClip(clip) { $0.brightness = nil; $0.contrast = nil; $0.saturation = nil; $0.exposure = nil; $0.warmth = nil; $0.hue = nil; $0.sharpness = nil; $0.vignetteAmount = nil; $0.highlights = nil; $0.shadows = nil }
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
                                    Text(title).font(.system(size: 10, weight: selected ? .bold : .medium)).lineLimit(1)
                                }.foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                                    .frame(minWidth: 64, minHeight: 56)
                                    .background(selected ? AppTheme.accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
                            }.buttonStyle(.plain).id(title)
                                .accessibilityLabel(title)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }.padding(.horizontal, 12).padding(.vertical, 3)
                }
                .onChange(of: activeTool) { _, value in proxy.scrollTo(value, anchor: .center) }
                .onChange(of: editorToolMode) { _, _ in proxy.scrollTo(activeTool, anchor: .center) }
            }
    }

    private func transitionPicker(_ boundary: TransitionBoundary) -> some View {
        NavigationStack {
            ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("화면 전환").font(.title2.bold())
                if let index = project.clips.firstIndex(where: { $0.id == boundary.id }), index + 1 < project.clips.count, project.clips[index + 1].id == boundary.nextID {
                    Text("클립 \(index + 1) → 클립 \(index + 2)").font(.subheadline).foregroundStyle(AppTheme.secondaryText)
                    let clip = project.clips[index]
                    let next = project.clips[index + 1]
                    let selected = clip.transitionTarget == next.id ? clip.transitionOut : nil
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
                        ForEach(["없음", "페이드 블랙", "페이드 화이트", "왼쪽 슬라이드", "오른쪽 슬라이드", "위 슬라이드", "아래 슬라이드", "줌", "블러", "회전", "와이프"], id: \.self) { title in
                            let value = ["페이드 블랙":"fade_black", "페이드 화이트":"fade_white", "왼쪽 슬라이드":"slide_left", "오른쪽 슬라이드":"slide_right", "위 슬라이드":"slide_up", "아래 슬라이드":"slide_down", "줌":"zoom", "블러":"blur", "회전":"spin", "와이프":"wipe"][title]
                            Button {
                                pushUndo(); project.clips[index].transitionOut = value
                                project.clips[index].transitionTarget = value == nil ? nil : next.id
                                project.clips[index].transitionDuration = value == nil ? nil : (clip.transitionDuration ?? 0.6)
                                if value == nil {
                                    project.clips[index].transitionBefore = nil
                                    project.clips[index].transitionAfter = nil
                                }
                                persist(); refreshPreview()
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: ["없음":"circle.slash", "페이드 블랙":"circle.lefthalf.filled", "페이드 화이트":"circle.righthalf.filled", "왼쪽 슬라이드":"arrow.left", "오른쪽 슬라이드":"arrow.right", "위 슬라이드":"arrow.up", "아래 슬라이드":"arrow.down", "줌":"arrow.up.left.and.arrow.down.right", "블러":"drop.halffull", "회전":"arrow.triangle.2.circlepath", "와이프":"rectangle.lefthalf.inset.filled"][title] ?? "circle").font(.title2)
                                    Text(title).font(.caption)
                                }.frame(maxWidth: .infinity, minHeight: 76)
                                    .background(selected == value ? AppTheme.accent.opacity(0.25) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected == value ? AppTheme.accent : .clear, lineWidth: 2))
                            }.buttonStyle(.plain)
                        }
                    }
                    if selected != nil {
                        let boundaryTime = project.clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
                        let before = min(clip.duration, max(0, clip.transitionBefore ?? min(clip.transitionDuration ?? 0.6, clip.duration, next.duration) / 2))
                        let after = min(next.duration, max(0, clip.transitionAfter ?? min(clip.transitionDuration ?? 0.6, clip.duration, next.duration) / 2))
                        VStack(alignment: .leading, spacing: 12) {
                            Text("전환 범위").font(.headline)
                            HStack {
                                Text("시작 \((boundaryTime - before).timeLabel)")
                                Spacer()
                                Text("경계 \(boundaryTime.timeLabel)")
                                Spacer()
                                Text("끝 \((boundaryTime + after).timeLabel)")
                            }.font(.caption).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
                            HStack { Text("앞 클립 시작점"); Spacer(); Text(String(format: "경계 %.1f초 전", before)) }
                            Slider(value: Binding(get: {
                                min(project.clips[index].duration, max(0, project.clips[index].transitionBefore ?? min(project.clips[index].transitionDuration ?? 0.6, project.clips[index].duration, project.clips[index + 1].duration) / 2))
                            }, set: { project.clips[index].transitionBefore = $0 }), in: 0...max(0.001, clip.duration), onEditingChanged: { editing in
                                if editing { pushUndo() } else { persist(); refreshPreview() }
                            }).tint(AppTheme.accent)
                            HStack { Text("뒤 클립 끝점"); Spacer(); Text(String(format: "경계 %.1f초 후", after)) }
                            Slider(value: Binding(get: {
                                min(project.clips[index + 1].duration, max(0, project.clips[index].transitionAfter ?? min(project.clips[index].transitionDuration ?? 0.6, project.clips[index].duration, project.clips[index + 1].duration) / 2))
                            }, set: { project.clips[index].transitionAfter = $0 }), in: 0...max(0.001, next.duration), onEditingChanged: { editing in
                                if editing { pushUndo() } else { persist(); refreshPreview() }
                            }).tint(AppTheme.accent)
                            Text("슬라이더로 각 클립에 적용되는 시작점과 끝점을 조절하세요.")
                                .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        }
                    }
                } else {
                    Text("클립 순서가 변경되어 이 전환을 편집할 수 없습니다.").foregroundStyle(AppTheme.secondaryText)
                }
            }.padding(20)
            }.background(AppTheme.background).toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { transitionBoundary = nil } } }
        }.presentationDetents([.medium, .large])
    }

    private func videoEffects(_ category: String) -> [String] {
        switch category {
        case "움직임": return ["zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat"]
        case "필름": return ["noise", "retro", "vhs", "vignette", "sepia", "mono", "noir", "fade"]
        case "색상과 빛": return ["warm", "cool", "vivid", "dream", "bloom", "invert", "poster"]
        default: return ["glitch", "rgb_split", "swirl", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"]
        }
    }

    private func effectTitle(_ id: String) -> String {
        ["vhs":"VHS", "rgb_split":"RGB 분리", "swirl":"회오리 왜곡", "zoom_in":"슬로 줌 인", "zoom_out":"슬로 줌 아웃", "pulse_zoom":"비트 줌", "shake":"흔들림", "flash":"플래시", "flicker":"필름 깜빡임", "beat":"비트 밝기", "noise":"필름 그레인", "retro":"레트로 DV", "vignette":"비네트", "sepia":"세피아", "mono":"흑백", "noir":"느와르", "fade":"바랜 필름", "warm":"따뜻한 빛", "cool":"차가운 빛", "vivid":"선명한 색감", "dream":"드리미", "bloom":"빛 번짐", "invert":"네거티브", "poster":"포스터", "glitch":"글리치", "mosaic":"모자이크", "blur":"소프트 블러", "motion_blur":"모션 블러", "crystal":"크리스털", "comic":"코믹", "edges":"윤곽선", "mirror":"좌우 반전"][id] ?? id
    }

    private func beginTextMode(_ existing: CanvasOverlay?) {
        guard project.duration > 0, !overlayDraftMode, existing?.locked != true, existing?.hidden != true else { return }
        pausePlayback()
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
        animationTab = "인"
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
            overlaySelection = nil; selectedTrack = nil
        } else {
            updateTextDraft { $0.text = value }
            let final = project.canvasOverlays
            project.overlays = textModeOriginal
            history = textModeHistory; redoHistory = textModeRedo
            if final != textModeOriginal { pushUndo() }
            project.overlays = final
        }
        textMode = false; editingOverlay = nil
        persist()
    }

    private func textModePanel(scrollOptions: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { finishTextMode(save: false) } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("텍스트 편집 취소")
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text("텍스트 편집").font(.system(size: 15, weight: .semibold))
                    Text("실시간 미리보기").font(.system(size: 10))
                        .foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
                Button { finishTextMode(save: true) } label: {
                    Label("완료", systemImage: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .padding(.horizontal, 12).frame(minHeight: 40)
                        .foregroundStyle(AppTheme.accentForeground)
                        .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12))
                }.accessibilityLabel("텍스트 편집 완료")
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
                            .accessibilityAddTraits(textTab == tab ? .isSelected : [])
                    }
                }.padding(.horizontal, 10).padding(.vertical, 7)
            }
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
                                onSelect: selectTextFont)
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
                textStylePanel(item)
            } else if textTab == "색상" {
                textColorOptions(item)
            } else if textTab == "글꼴" {
                textFontOptions(item)
            } else {
                if textTab == "애니메이션" {
                    HStack(spacing: 6) {
                        ForEach([("인", "등장"), ("아웃", "퇴장"), ("루프", "반복")], id: \.0) { value, label in
                            textSegment(label, selected: animationTab == value) {
                                animationTab = value
                                textAnimationPreviewTime = 0
                            }
                        }
                    }.padding(.horizontal, 12).padding(.top, 8)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        switch textTab {
                        case "정렬": textAlignmentOptions(item)
                        case "애니메이션": textAnimationOptions(item)
                        default: EmptyView()
                        }
                    }.padding(.horizontal, 12).padding(.vertical, 5)
                }.id(textTab == "애니메이션" ? animationTab : textTab)
                if textTab == "애니메이션" { textAnimationTiming(item) }
            }
        }.padding(.bottom, 8)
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
            }
        }
    }

    private func textStylePanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { textStyleOptions(item) }
                    .padding(.horizontal, 12).padding(.vertical, 5)
            }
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
                    }.accessibilityLabel("배경 없음").accessibilityAddTraits(transparent ? .isSelected : [])
                }
                ForEach(textPalette, id: \.self) { hex in
                    let selected = !transparent && selectedHex == hex
                    Button { applyTextColor(hex, background: background) } label: {
                        Circle().fill(Color(uiColor: OverlayArtwork.color(hex: hex) ?? .white))
                            .frame(width: 31, height: 31)
                            .overlay(Circle().strokeBorder(AppTheme.secondaryText.opacity(0.4), lineWidth: 1))
                            .padding(3)
                            .overlay(Circle().strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 2))
                    }.accessibilityLabel("\(textColorTarget) #\(hex)").accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.horizontal, 12)
        }.frame(height: 83).id(textColorTarget)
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
                        }.frame(maxWidth: 140)
                    }
                }.padding(.horizontal, 12).padding(.vertical, 5)
            }.id(importedTextFonts.first?.id ?? "noImportedFonts")
        }
    }

    @ViewBuilder
    private func textAlignmentOptions(_ item: CanvasOverlay) -> some View {
        ForEach([("왼쪽", "left", "text.alignleft"), ("가운데", "center", "text.aligncenter"),
                 ("오른쪽", "right", "text.alignright")], id: \.1) { label, value, icon in
            textOption(label, selected: (item.textAlignment ?? "center") == value, action: {
                updateTextDraft { $0.textAlignment = value }
            }) { Image(systemName: icon).font(.system(size: 20)) }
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
            }) { Image(systemName: icon).font(.system(size: 19)) }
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
        stickerCategory = "인기"
        stickerSearch = ""
        stickerColorTarget = "채우기"
        animationTab = "인"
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
                Button { finishStickerMode(save: false) } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                }.accessibilityLabel("스티커 편집 취소")
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text("스티커 편집").font(.system(size: 15, weight: .semibold))
                    Text("실시간 미리보기").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
                Button { finishStickerMode(save: true) } label: {
                    Label("완료", systemImage: "checkmark").font(.system(size: 13, weight: .bold))
                        .padding(.horizontal, 12).frame(minHeight: 40).foregroundStyle(AppTheme.accentForeground)
                        .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12))
                }.disabled(stickerDraft == nil).opacity(stickerDraft == nil ? 0.4 : 1)
                    .accessibilityLabel("스티커 편집 완료")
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
                        }.accessibilityLabel(tab).accessibilityAddTraits(stickerTab == tab ? .isSelected : [])
                    }
                }.padding(.horizontal, 10).padding(.vertical, 7)
            }
            Divider()
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 8) {
                    if stickerTab == "컬렉션" {
                        stickerCollection
                    } else if stickerTab == "가져오기" {
                        stickerImportPanel
                    } else if let item = stickerDraft {
                        switch stickerTab {
                        case "색상": stickerColorPanel(item)
                        case "조절": stickerAdjustmentPanel(item)
                        case "애니메이션": stickerAnimationPanel(item)
                        default: EmptyView()
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "star.square").font(.system(size: 26)).foregroundStyle(AppTheme.secondaryText)
                            Text("먼저 스티커를 선택해 주세요.").font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText)
                            Button("컬렉션 열기") { stickerTab = "컬렉션" }.foregroundStyle(AppTheme.accent)
                        }.padding(20)
                    }
                }.padding(.vertical, 8).frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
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
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                TextField("스티커 검색", text: $stickerSearch).font(.system(size: 13))
                    .autocorrectionDisabled().focused($stickerSearchFocused).submitLabel(.search)
                    .onSubmit { stickerSearchFocused = false }
                if !stickerSearch.isEmpty {
                    Button { stickerSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("검색 지우기")
                }
                Menu {
                    Picker("카테고리", selection: $stickerCategory) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Text(category).tag(category)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 19)).foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 28, minHeight: 28)
                }.accessibilityLabel("스티커 카테고리 선택")
            }.padding(9).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 12)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(StickerCatalog.categories, id: \.self) { category in
                            Button { stickerCategory = category } label: {
                                Text(category).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10)
                                    .frame(minHeight: 34)
                                    .foregroundStyle(stickerCategory == category ? AppTheme.accent : AppTheme.secondaryText)
                                    .background(stickerCategory == category ? AppTheme.accent.opacity(0.15) : AppTheme.elevated,
                                                in: Capsule())
                            }.accessibilityAddTraits(stickerCategory == category ? .isSelected : []).id(category)
                        }
                    }.padding(.horizontal, 12)
                }
                .onChange(of: stickerCategory) { _, category in
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(category, anchor: .center) }
                }
            }
            let entries = StickerCatalog.filtered(category: stickerCategory, search: stickerSearch,
                                                  recent: stickerIDs(stickerRecent), favorites: stickerIDs(stickerFavorites))
            if entries.isEmpty {
                Text(stickerCategory == "즐겨찾기" && stickerSearch.isEmpty ? "별 아이콘을 눌러 즐겨찾기를 추가하세요." : "표시할 스티커가 없습니다.")
                    .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).padding(18)
            } else {
                HStack {
                    Text("\(entries.count)개").font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
                    Spacer()
                    Text("스타일로도 검색할 수 있어요").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                }.padding(.horizontal, 12)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60, maximum: 90), spacing: 7)], spacing: 7) {
                    ForEach(entries) { entry in stickerCollectionTile(entry) }
                }.padding(.horizontal, 12)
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
                            if entry.animated {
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
            }.accessibilityLabel(entry.title + (entry.animated ? ", 움직이는 스티커" : "")).accessibilityAddTraits(selected ? .isSelected : [])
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
                }.accessibilityLabel("투명")
                ForEach(textPalette, id: \.self) { hex in
                    Button { applyStickerColor(hex) } label: {
                        Circle().fill(Color(uiColor: OverlayArtwork.color(hex: hex) ?? .white)).frame(width: 30, height: 30)
                            .padding(2).overlay(Circle().strokeBorder(!transparent && selected == hex ? AppTheme.accent : AppTheme.line, lineWidth: 2))
                    }.accessibilityLabel("색상 #\(hex)").accessibilityAddTraits(!transparent && selected == hex ? .isSelected : [])
                }
            }.padding(.horizontal, 12)
        }.frame(height: 82)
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
                        animationTab = value; textAnimationPreviewTime = 0
                    }
                }
            }.padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { textAnimationOptions(item) }.padding(.horizontal, 12)
            }.id(animationTab)
            textAnimationTiming(item)
        }
    }

    private func scheduleCanvasPreview() {
        canvasRefreshTask?.cancel()
        canvasRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            persist(); refreshPreview()
        }
    }

    private func colorEditor(_ clip: EditClip) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("변경 사항이 선택한 클립에 바로 적용됩니다.")
                        .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                    VStack(alignment: .leading, spacing: 14) {
                        Text("기본 보정").font(.headline)
                        colorAdjustment("밝기", clip: clip, key: "brightness", value: clip.brightness ?? 0, range: -0.5...0.5, expanded: true)
                        colorAdjustment("대비", clip: clip, key: "contrast", value: clip.contrast ?? 1, range: 0...2, expanded: true)
                        colorAdjustment("채도", clip: clip, key: "saturation", value: clip.saturation ?? 1, range: 0...2, expanded: true)
                        colorAdjustment("노출", clip: clip, key: "exposure", value: clip.exposure ?? 0, range: -2...2, expanded: true)
                        colorAdjustment("색온도", clip: clip, key: "warmth", value: clip.warmth ?? 0, range: -1...1, expanded: true)
                        colorAdjustment("색조", clip: clip, key: "hue", value: clip.hue ?? 0, range: -1...1, expanded: true)
                        colorAdjustment("하이라이트", clip: clip, key: "highlights", value: clip.highlights ?? 1, range: 0...1, expanded: true)
                        colorAdjustment("그림자", clip: clip, key: "shadows", value: clip.shadows ?? 0, range: 0...1, expanded: true)
                        colorAdjustment("선명도", clip: clip, key: "sharpness", value: clip.sharpness ?? 0, range: 0...2, expanded: true)
                        colorAdjustment("비네팅", clip: clip, key: "vignetteAmount", value: clip.vignetteAmount ?? 0, range: 0...2, expanded: true)
                    }.padding(16).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 14) {
                        Text("색상별 조절").font(.headline)
                        Picker("색상", selection: $hslBand) {
                            ForEach(0..<6, id: \.self) { index in Text(["빨강", "노랑", "초록", "청록", "파랑", "자홍"][index]).tag(index) }
                        }.pickerStyle(.menu)
                        hslAdjustment("색상", clip: clip, band: hslBand, key: "hue", expanded: true)
                        hslAdjustment("채도", clip: clip, band: hslBand, key: "saturation", expanded: true)
                        hslAdjustment("명도", clip: clip, band: hslBand, key: "lightness", expanded: true)
                        Button("색상별 조절 초기화") { editClip(clip) { $0.hslAdjustments = nil } }.buttonStyle(.bordered)
                    }.padding(16).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 14) {
                        Text("RGB 곡선").font(.headline)
                        Picker("채널", selection: $curveChannel) {
                            Text("빨강").tag("red"); Text("초록").tag("green"); Text("파랑").tag("blue")
                        }.pickerStyle(.segmented)
                        ForEach(0..<5, id: \.self) { point in rgbCurveAdjustment(clip: clip, channel: curveChannel, point: point, expanded: true) }
                        Button("곡선 초기화") { editClip(clip) { $0.rgbCurves = nil } }.buttonStyle(.bordered)
                    }.padding(16).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                }.padding(16).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }.background(AppTheme.background).navigationTitle("색상 보정").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { showColorEditor = false } } }
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    private func hslAdjustment(_ title: String, clip: EditClip, band: Int, key: String, expanded: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Slider(value: Binding(get: {
                let values = project.clips.first(where: { $0.id == clip.id })?.hslAdjustments?.bands ?? HSLAdjustments().bands
                guard values.count == 6 else { return 0 }
                switch key {
                case "hue": return values[band].hue
                case "saturation": return values[band].saturation
                default: return values[band].lightness
                }
            }, set: { value in
                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                if !adjustingColor { pausePlayback(); pushUndo(); adjustingColor = true }
                var settings = project.clips[index].hslAdjustments ?? HSLAdjustments()
                if settings.bands.count != 6 { settings = HSLAdjustments() }
                switch key {
                case "hue": settings.bands[band].hue = value
                case "saturation": settings.bands[band].saturation = value
                default: settings.bands[band].lightness = value
                }
                project.clips[index].hslAdjustments = settings
                scheduleCanvasPreview()
            }), in: -1...1, onEditingChanged: { editing in
                if !editing { canvasRefreshTask?.cancel(); adjustingColor = false; persist(); refreshPreview() }
            }).tint(AppTheme.accent).frame(width: expanded ? nil : 100).frame(maxWidth: expanded ? .infinity : nil)
        }
    }

    private func rgbCurveAdjustment(clip: EditClip, channel: String, point: Int, expanded: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text("\(point * 25)%")
            Slider(value: Binding(get: {
                let curves = project.clips.first(where: { $0.id == clip.id })?.rgbCurves ?? RGBCurves()
                let values = channel == "red" ? curves.red : channel == "green" ? curves.green : curves.blue
                return values.count == 5 ? min(1, max(0, values[point])) : Double(point) / 4
            }, set: { value in
                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                if !adjustingColor { pausePlayback(); pushUndo(); adjustingColor = true }
                var curves = project.clips[index].rgbCurves ?? RGBCurves()
                if curves.red.count != 5 || curves.green.count != 5 || curves.blue.count != 5 { curves = RGBCurves() }
                switch channel {
                case "red": curves.red[point] = value
                case "green": curves.green[point] = value
                default: curves.blue[point] = value
                }
                project.clips[index].rgbCurves = curves
                scheduleCanvasPreview()
            }), in: 0...1, onEditingChanged: { editing in
                if !editing { canvasRefreshTask?.cancel(); adjustingColor = false; persist(); refreshPreview() }
            }).tint(AppTheme.accent).frame(width: expanded ? nil : 100).frame(maxWidth: expanded ? .infinity : nil)
        }
    }

    private func colorAdjustment(_ title: String, clip: EditClip, key: String, value: Double, range: ClosedRange<Double>, expanded: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Slider(value: Binding(get: {
                guard let current = project.clips.first(where: { $0.id == clip.id }) else { return value }
                switch key {
                case "brightness": return current.brightness ?? 0
                case "contrast": return current.contrast ?? 1
                case "saturation": return current.saturation ?? 1
                case "exposure": return current.exposure ?? 0
                case "warmth": return current.warmth ?? 0
                case "hue": return current.hue ?? 0
                case "highlights": return current.highlights ?? 1
                case "shadows": return current.shadows ?? 0
                case "sharpness": return current.sharpness ?? 0
                case "filterIntensity": return current.filterIntensity ?? 1
                case "lutIntensity": return current.lutIntensity ?? 1
                default: return current.vignetteAmount ?? 0
                }
            }, set: { newValue in
                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                if !adjustingColor { pausePlayback(); pushUndo(); adjustingColor = true }
                switch key {
                case "brightness": project.clips[index].brightness = newValue
                case "contrast": project.clips[index].contrast = newValue
                case "saturation": project.clips[index].saturation = newValue
                case "exposure": project.clips[index].exposure = newValue
                case "warmth": project.clips[index].warmth = newValue
                case "hue": project.clips[index].hue = newValue
                case "highlights": project.clips[index].highlights = newValue
                case "shadows": project.clips[index].shadows = newValue
                case "sharpness": project.clips[index].sharpness = newValue
                case "filterIntensity": project.clips[index].filterIntensity = newValue
                case "lutIntensity": project.clips[index].lutIntensity = newValue
                default: project.clips[index].vignetteAmount = newValue
                }
                scheduleCanvasPreview()
            }), in: range, onEditingChanged: { editing in
                if !editing {
                    canvasRefreshTask?.cancel(); adjustingColor = false
                    persist(); refreshPreview()
                }
            }).tint(AppTheme.accent).frame(width: expanded ? nil : 110).frame(maxWidth: expanded ? .infinity : nil)
            Text(String(format: "%.2f", value)).font(.caption2).monospacedDigit()
        }.accessibilityElement(children: .contain)
    }

    private func effectAdjustment(_ title: String, clip: EditClip, key: String, value: Double, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Slider(value: Binding(get: {
                guard let current = project.clips.first(where: { $0.id == clip.id }) else { return value }
                switch key {
                case "start": return min(current.duration, max(0, current.effectStart ?? 0))
                case "end": return min(current.duration, max(0, current.effectEnd ?? current.duration))
                default: return current.effectIntensity ?? 1
                }
            }, set: { newValue in
                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                if !adjustingEffect { pausePlayback(); pushUndo(); adjustingEffect = true }
                let current = project.clips[index]
                switch key {
                case "start": project.clips[index].effectStart = min(newValue, current.effectEnd ?? current.duration)
                case "end": project.clips[index].effectEnd = max(newValue, current.effectStart ?? 0)
                default: project.clips[index].effectIntensity = newValue
                }
                scheduleCanvasPreview()
            }), in: range, onEditingChanged: { editing in
                if !editing { canvasRefreshTask?.cancel(); adjustingEffect = false; persist(); refreshPreview() }
            }).tint(AppTheme.accent).frame(width: 100)
            Text(key == "intensity" ? "\(Int(value * 100))%" : String(format: "%.1f초", value))
                .font(.caption2).monospacedDigit()
        }
    }

    private func extraEffectAdjustment(_ title: String, clip: EditClip, effect: ClipEffect, key: String) -> some View {
        let range: ClosedRange<Double> = key == "intensity" ? 0...1 : 0...max(0.001, clip.duration)
        return HStack(spacing: 5) {
            Text(title)
            Slider(value: Binding(get: {
                guard let current = project.clips.first(where: { $0.id == clip.id })?.additionalEffects?.first(where: { $0.id == effect.id }) else { return 0 }
                switch key {
                case "start": return min(range.upperBound, max(0, current.start))
                case "end": return min(range.upperBound, max(0, current.end))
                default: return min(1, max(0, current.intensity))
                }
            }, set: { value in
                guard let clipIndex = project.clips.firstIndex(where: { $0.id == clip.id }),
                      let effectIndex = project.clips[clipIndex].additionalEffects?.firstIndex(where: { $0.id == effect.id }) else { return }
                if !adjustingEffect { pausePlayback(); pushUndo(); adjustingEffect = true }
                let current = project.clips[clipIndex].additionalEffects![effectIndex]
                switch key {
                case "start": project.clips[clipIndex].additionalEffects?[effectIndex].start = min(value, current.end)
                case "end": project.clips[clipIndex].additionalEffects?[effectIndex].end = max(value, current.start)
                default: project.clips[clipIndex].additionalEffects?[effectIndex].intensity = value
                }
                scheduleCanvasPreview()
            }), in: range, onEditingChanged: { editing in
                if !editing { canvasRefreshTask?.cancel(); adjustingEffect = false; persist(); refreshPreview() }
            }).tint(AppTheme.accent).frame(width: 100)
        }
    }

    private var canvasPreview: some View {
        preview.simultaneousGesture(MagnificationGesture().onChanged { value in
            guard let id = selectedClipID, let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
            if canvasPinchBase == nil { canvasPinchBase = project.clips[index].canvasScale ?? 1 }
            project.clips[index].canvasScale = min(3, max(0.3, (canvasPinchBase ?? 1) * value))
            scheduleCanvasPreview()
        }.onEnded { _ in canvasPinchBase = nil; scheduleCanvasPreview() })
    }

    private func beginCanvasMode() {
        guard !project.clips.isEmpty else { return }
        pausePlayback()
        selectedClipID = project.clips.first(where: { playhead >= clipStart($0) && playhead < clipStart($0) + $0.duration })?.id ?? project.clips.last?.id
        canvasOriginal = snapshot(); canvasHistory = history; canvasRedo = redoHistory
        canvasTab = "비율"; customRatioVisible = false; canvasBackgroundPrepared = false; canvasMode = true
    }

    private func finishCanvasMode(save: Bool) {
        if let original = canvasOriginal {
            if save {
                let finalClips = project.clips, finalCanvas = project.canvas
                project.clips = original.clips; project.canvas = original.canvas
                history = canvasHistory; redoHistory = canvasRedo
                if finalClips != original.clips || finalCanvas != original.canvas { pushUndo() }
                project.clips = finalClips; project.canvas = finalCanvas
            } else {
                project.clips = original.clips; project.canvas = original.canvas
                history = canvasHistory; redoHistory = canvasRedo
            }
        }
        canvasRefreshTask?.cancel(); canvasOriginal = nil; canvasMode = false; persist(); refreshPreview()
    }

    private func updateCanvasClip(_ change: (inout EditClip) -> Void) {
        guard let id = selectedClipID, let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
        change(&project.clips[index]); persist(); refreshPreview()
    }

    private var canvasPanel: some View {
        VStack(spacing: 14) {
            HStack {
                Button("취소") { finishCanvasMode(save: false) }
                Spacer()
                ForEach(["비율", "확대", "배경"], id: \.self) { tab in
                    Button(tab) {
                        canvasTab = tab
                        if tab == "배경", !canvasBackgroundPrepared {
                            canvasBackgroundPrepared = true
                            if let clip = selectedClip, (clip.canvasScale ?? 1) >= 1 {
                                updateCanvasClip { $0.canvasScale = 0.85 }
                            }
                        }
                    }.font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(canvasTab == tab ? AppTheme.accent : AppTheme.elevated, in: Capsule())
                        .foregroundStyle(canvasTab == tab ? AppTheme.accentForeground : AppTheme.primaryText)
                }
                Spacer()
                Button("완료") { finishCanvasMode(save: true) }
            }
            if canvasTab == "비율" {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(["원본", "1:1", "4:5", "9:16", "16:9", "4:3", "3:4", "2:3", "3:2", "21:9"], id: \.self) { ratio in
                        Button(ratio) { project.canvas = ratio == "원본" ? nil : ratio; persist(); refreshPreview() }
                            .buttonStyle(.bordered).tint((project.canvas ?? "원본") == ratio ? AppTheme.accent : AppTheme.secondaryText)
                    }
                        Button("직접 입력") {
                            if let ratio = project.canvas?.split(separator: ":"), ratio.count == 2 {
                                customRatioWidth = String(ratio[0]); customRatioHeight = String(ratio[1])
                            }
                            customRatioVisible.toggle()
                        }.buttonStyle(.bordered).tint(customRatioVisible ? AppTheme.accent : AppTheme.secondaryText)
                        Button(showCanvasSafeArea ? "안전 영역 켜짐" : "안전 영역") { showCanvasSafeArea.toggle() }
                            .buttonStyle(.bordered).tint(showCanvasSafeArea ? AppTheme.accent : AppTheme.secondaryText)
                    }
                }
                if customRatioVisible {
                    let value = "\(customRatioWidth):\(customRatioHeight)"
                    HStack {
                        TextField("너비", text: $customRatioWidth).keyboardType(.numberPad).textFieldStyle(.roundedBorder).frame(width: 70)
                        Text(":")
                        TextField("높이", text: $customRatioHeight).keyboardType(.numberPad).textFieldStyle(.roundedBorder).frame(width: 70)
                        Button("적용") { project.canvas = value; persist(); refreshPreview(); customRatioVisible = false }
                            .buttonStyle(.borderedProminent).disabled(CanvasAspectRatio.value(value) == nil)
                    }
                    if CanvasAspectRatio.value(value) == nil {
                        Text("각 값은 1~1000이며 비율은 1:10~10:1로 입력하세요.").font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }
                }
            } else if canvasTab == "확대", let clip = selectedClip {
                HStack { Text("확대"); Slider(value: Binding(get: { selectedClip?.canvasScale ?? 1 }, set: { value in
                    if let index = project.clips.firstIndex(where: { $0.id == clip.id }) { project.clips[index].canvasScale = value; scheduleCanvasPreview() }
                }), in: 0.3...3, onEditingChanged: { editing in if !editing { persist(); refreshPreview() } }); Text(String(format: "%.1f×", clip.canvasScale ?? 1)) }
                ScrollView(.horizontal, showsIndicators: false) { HStack {
                    Button("위로") { updateCanvasClip { $0.canvasY = 0 } }
                    Button("가운데") { updateCanvasClip { $0.canvasX = 0.5; $0.canvasY = 0.5 } }
                    Button("아래로") { updateCanvasClip { $0.canvasY = 1 } }
                    Button("맞추기") { updateCanvasClip { $0.canvasFill = false; $0.canvasScale = 1; $0.canvasX = 0.5; $0.canvasY = 0.5 } }
                        .tint(clip.canvasFill != true ? AppTheme.accent : AppTheme.secondaryText)
                    Button("채우기") { updateCanvasClip { $0.canvasFill = true; $0.canvasScale = 1; $0.canvasX = 0.5; $0.canvasY = 0.5 } }
                        .tint(clip.canvasFill == true ? AppTheme.accent : AppTheme.secondaryText)
                }.buttonStyle(.bordered) }
            } else if canvasTab == "배경" {
                ScrollView(.horizontal, showsIndicators: false) { HStack {
                    Button("사진", systemImage: "photo") { showBackgroundPicker = true }
                    ForEach(["검정", "흐림", "흰색", "크림", "파랑", "분홍"], id: \.self) { label in
                        Button(label) { updateCanvasClip { $0.backdrop = ["검정":"black", "흐림":"blur", "흰색":"white", "크림":"cream", "파랑":"blue", "분홍":"pink"][label] } }
                    }
                    ForEach(["노을", "바다", "민트", "라벤더"], id: \.self) { label in
                        Button(label) { updateCanvasClip { $0.backdrop = ["노을":"gradient_sunset", "바다":"gradient_ocean", "민트":"gradient_mint", "라벤더":"gradient_lavender"][label] } }
                    }
                }.buttonStyle(.bordered) }
            }
        }.padding(12).background(AppTheme.surface)
    }

    private func chooseTool(_ title: String) {
        if title == "경계선" { showCanvasBoundary.toggle(); return }
        if title == "텍스트" { beginTextMode(nil); return }
        if title == "스티커" { beginStickerMode(nil); return }
        if title == "캔버스" { beginCanvasMode(); return }
        activeTool = title
        inspectorOpen = true
        if ["자르기", "회전", "순서", "속도", "캔버스", "효과", "필터"].contains(title) {
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            if selectedClip == nil {
                selectedClipID = project.clips.first(where: { playhead < clipStart($0) + $0.duration })?.id ?? project.clips.last?.id
            }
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
                Button("키프레임 추가") {
                    pausePlayback()
                    editOverlay(item) {
                        let point = MotionPoint.position($0.motion, at: playhead, fallback: CGPoint(x: $0.x, y: $0.y))
                        $0.motion = MotionPoint.setting($0.motion, time: playhead, position: point)
                    }
                }
                Button("크기·회전·투명도 키프레임 추가") {
                    editOverlay(item) { value in
                        value.scaleMotion = MotionPoint.setting(value.scaleMotion, time: playhead, position: CGPoint(x: value.scale(at: playhead), y: 0))
                        value.rotationMotion = MotionPoint.setting(value.rotationMotion, time: playhead, position: CGPoint(x: value.rotation(at: playhead), y: 0))
                        value.opacityMotion = MotionPoint.setting(value.opacityMotion, time: playhead, position: CGPoint(x: value.opacity(at: playhead), y: 0))
                    }
                }
                Button("크기·회전·투명도 키프레임 삭제", role: .destructive) {
                    editOverlay(item) { value in
                        value.scale = value.scale(at: playhead); value.rotation = value.rotation(at: playhead); value.opacity = value.opacity(at: playhead)
                        value.scaleMotion = nil; value.rotationMotion = nil; value.opacityMotion = nil
                    }
                }.disabled(item.scaleMotion == nil && item.rotationMotion == nil && item.opacityMotion == nil)
                Menu("위치 보간") {
                    ForEach([("선형", "linear"), ("천천히 시작", "easeIn"), ("천천히 정지", "easeOut"), ("부드럽게", "easeInOut"), ("유지", "hold")], id: \.1) { title, easing in
                        Button(title) { editOverlay(item) { value in
                            value.motion = value.motion?.map { point in var next = point; next.easing = easing; return next }
                        } }
                    }
                }.disabled(item.motion?.isEmpty != false)
                Button("키프레임 초기화") { editOverlay(item) { $0.motion = nil } }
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
            Menu("마스크") {
                Button("없음") { editLayer(layer) { $0.maskShape = nil; $0.circleMask = false } }
                Button("타원") { editLayer(layer) { $0.maskShape = "ellipse"; $0.circleMask = false } }
                Button("사각형") { editLayer(layer) { $0.maskShape = "rectangle"; $0.circleMask = false } }
                Button("둥근 사각형") { editLayer(layer) { $0.maskShape = "rounded"; $0.circleMask = false } }
                Button("마름모") { editLayer(layer) { $0.maskShape = "diamond"; $0.circleMask = false } }
                Button(layer.maskInverted == true ? "반전 해제" : "마스크 반전") { editLayer(layer) { $0.maskInverted = $0.maskInverted != true } }
                Menu("마스크 크기") {
                    ForEach([25, 50, 75, 100], id: \.self) { value in
                        Button("\(value)%") { editLayer(layer) { $0.maskScale = Double(value) / 100 } }
                    }
                }
                Menu("마스크 위치") {
                    Button("가운데") { editLayer(layer) { $0.maskX = 0.5; $0.maskY = 0.5 } }
                    Button("왼쪽") { editLayer(layer) { $0.maskX = max(0, ($0.maskX ?? 0.5) - 0.1) } }
                    Button("오른쪽") { editLayer(layer) { $0.maskX = min(1, ($0.maskX ?? 0.5) + 0.1) } }
                    Button("위") { editLayer(layer) { $0.maskY = max(0, ($0.maskY ?? 0.5) - 0.1) } }
                    Button("아래") { editLayer(layer) { $0.maskY = min(1, ($0.maskY ?? 0.5) + 0.1) } }
                }
                Menu("가장자리 부드럽게") {
                    ForEach([0, 5, 10, 15, 20], id: \.self) { value in
                        Button("\(value)%") { editLayer(layer) { $0.maskFeather = Double(value) / 100 } }
                    }
                }
            }
            Menu("크로마키") {
                Button("끄기") { editLayer(layer) { $0.greenScreen = false } }
                Button("초록색") { editLayer(layer) { $0.greenScreen = true; $0.chromaColor = "green" } }
                Button("파란색") { editLayer(layer) { $0.greenScreen = true; $0.chromaColor = "blue" } }
                Button("빨간색") { editLayer(layer) { $0.greenScreen = true; $0.chromaColor = "red" } }
                Menu("제거 강도") {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { strength in
                        Button("\(strength)%") { editLayer(layer) { $0.chromaStrength = Double(strength) / 100 } }
                    }
                }.disabled(layer.greenScreen != true)
            }
            Menu("블렌딩") {
                Button("일반") { editLayer(layer) { $0.blendMode = nil } }
                Button("곱하기") { editLayer(layer) { $0.blendMode = "multiply" } }
                Button("스크린") { editLayer(layer) { $0.blendMode = "screen" } }
                Button("오버레이") { editLayer(layer) { $0.blendMode = "overlay" } }
                Button("소프트 라이트") { editLayer(layer) { $0.blendMode = "softLight" } }
                Button("어둡게") { editLayer(layer) { $0.blendMode = "darken" } }
                Button("밝게") { editLayer(layer) { $0.blendMode = "lighten" } }
            }
            Menu("투명도") {
                ForEach([25, 50, 75, 100], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.setOpacity(Double(value) / 100, at: playhead) } }
                }
            }
            Menu("속도") {
                ForEach([0.5, 1, 1.5, 2], id: \.self) { value in
                    Button(String(format: "%.1f×", value)) { editLayer(layer) { $0.clip.speed = value } }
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
            Menu("변형 키프레임") {
                Button("현재 상태 추가") {
                    editLayer(layer) { value in
                        let relative = playhead - value.start
                        value.scaleMotion = MotionPoint.setting(value.scaleMotion, time: relative, position: CGPoint(x: value.scale(at: playhead), y: 0))
                        value.rotationMotion = MotionPoint.setting(value.rotationMotion, time: relative, position: CGPoint(x: value.rotation(at: playhead), y: 0))
                        value.opacityMotion = MotionPoint.setting(value.opacityMotion, time: relative, position: CGPoint(x: value.opacity(at: playhead), y: 0))
                    }
                }.disabled(playhead < layer.start || playhead > layer.start + layer.clip.duration)
                Button("키프레임 삭제", role: .destructive) {
                    editLayer(layer) { value in
                        value.scale = value.scale(at: playhead); value.rotation = value.rotation(at: playhead); value.opacity = value.opacity(at: playhead)
                        value.scaleMotion = nil; value.rotationMotion = nil; value.opacityMotion = nil
                    }
                }.disabled(layer.scaleMotion == nil && layer.rotationMotion == nil && layer.opacityMotion == nil)
            }
            Menu(trackingOverlay ? "피사체 추적 중…" : "피사체 추적") {
                Button("작은 피사체") { trackVideoLayer(layer, boxSize: 0.1) }
                Button("중간 피사체") { trackVideoLayer(layer, boxSize: 0.2) }
                Button("큰 피사체") { trackVideoLayer(layer, boxSize: 0.4) }
            }.disabled(trackingOverlay || playhead < layer.start || playhead >= layer.start + layer.clip.duration)
            Menu("위치 키프레임") {
                Button("현재 위치 추가") {
                    editLayer(layer) { value in
                        let size = value.fittedSize(in: previewCanvas, source: pipSizes[value.id] ?? CGSize(width: 1, height: 1))
                        let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }) ?? 0
                        let point = value.position(index: index, in: previewCanvas, size: size, at: playhead)
                        value.motion = MotionPoint.setting(value.motion, time: playhead - value.start, position: point)
                    }
                }.disabled(playhead < layer.start || playhead > layer.start + layer.clip.duration || previewCanvas.width <= 0 || previewCanvas.height <= 0)
                Menu("보간") {
                    ForEach([("선형", "linear"), ("천천히 시작", "easeIn"), ("천천히 정지", "easeOut"), ("부드럽게", "easeInOut"), ("유지", "hold")], id: \.1) { title, easing in
                        Button(title) { editLayer(layer) { value in
                            value.motion = value.motion?.map { point in var next = point; next.easing = easing; return next }
                        } }
                    }
                }.disabled(layer.motion?.isEmpty != false)
                Button("키프레임 삭제", role: .destructive) { editLayer(layer) { $0.motion = nil } }
            }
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

    private var musicCategories: [(String, [String])] {
        [("밝은", ["햇살 산책", "가벼운 발걸음", "반짝이는 하루", "맑은 아침", "행복한 순간"]),
         ("편안한", ["작은 카페", "느린 구름", "고요한 밤", "따뜻한 오후", "포근한 휴식"]),
         ("활기찬", ["오늘의 순간", "도시의 오후", "신나는 여행", "달려가는 길", "에너지 업"]),
         ("감성적인", ["우리의 기록", "별빛 아래", "그날의 기억", "저녁 노을", "마음의 편지"]),
         ("여행", ["새로운 길", "바다로", "기차 창밖", "낯선 거리", "여행의 시작"]),
         ("브이로그", ["일상의 한 장면", "주말 기록", "나의 하루", "소소한 이야기", "오늘의 장면"]),
         ("로맨틱", ["두 사람", "설레는 오후", "첫 만남", "너와 함께", "사랑의 순간"]),
         ("집중", ["차분한 생각", "작은 작업실", "깊은 몰입", "새벽 공부", "고요한 책상"]),
         ("신나는", ["댄스 타임", "반짝이는 밤", "즐거운 축제", "리듬을 따라", "기분 좋은 출발"]),
         ("몽환적인", ["꿈의 조각", "달빛 여행", "푸른 새벽", "별들의 춤", "구름 너머"])]
    }

    private var soundCategories: [(String, [String])] {
        [("클릭", ["버튼 톡", "메뉴 선택", "토글 켜기", "토글 끄기", "확인 클릭"]),
         ("종소리", ["맑은 종", "작은 종", "유리 종", "반짝 차임", "두 번 울림"]),
         ("전환", ["빠른 이동", "부드러운 이동", "상승 바람", "하강 바람", "짧은 스침"]),
         ("팝", ["통통 공", "가벼운 팝", "거품 팝", "높은 팝", "낮은 팝"]),
         ("알림", ["새 알림", "메시지", "주의 알림", "도착 알림", "완료 알림"]),
         ("게임", ["게임 시작", "점수 획득", "성공", "실패", "레벨 상승"]),
         ("긴장", ["심장 박동", "긴장 신호", "낮은 울림", "미스터리", "서스펜스"]),
         ("축하", ["밝은 축하", "축포", "기쁨", "반짝임", "환호 신호"]),
         ("카운트", ["카운트 하나", "카운트 둘", "카운트 셋", "준비", "출발"]),
         ("전자음", ["로봇 신호", "디지털 펄스", "전자음", "레이저", "우주 신호"])]
    }

    private var builtInTracks: [(title: String, category: String)] {
        musicCategories.flatMap { category, titles in titles.map { ($0, category) } }
    }

    private func audioLibraryView() -> some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("오디오 종류", selection: $audioLibraryTab) {
                    Text("음악").tag("음악")
                    Text("효과음").tag("효과음")
                }.pickerStyle(.segmented).padding(.horizontal)
                TextField("음악 또는 효과음 검색", text: $audioSearch)
                    .textFieldStyle(.roundedBorder).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(["전체"] + (audioLibraryTab == "음악" ? musicCategories : soundCategories).map { $0.0 }, id: \.self) { category in
                            Button(category) { audioCategory = category }
                                .buttonStyle(.bordered)
                                .tint(audioCategory == category ? AppTheme.accent : .gray)
                        }
                    }.padding(.horizontal)
                }
                List {
                    if audioLibraryTab == "음악" {
                        Button { showAudioLibrary = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showMusicPicker = true } } label: {
                            Label("기기에서 음악 또는 영상 가져오기", systemImage: "folder")
                        }
                        Section("앱 제공 음악 · 직접 생성한 짧은 연주") {
                            ForEach(Array(builtInTracks.enumerated()), id: \.offset) { index, track in
                                if (audioCategory == "전체" || audioCategory == track.category) && (audioSearch.isEmpty || track.title.localizedCaseInsensitiveContains(audioSearch) || track.category.localizedCaseInsensitiveContains(audioSearch)) {
                                    audioLibraryRow(title: track.title, subtitle: track.category, key: "music-\(index)", makeFile: {
                                        try library.builtInMusic(index, projectID: project.id)
                                    }, add: { file in
                                        addCue(AudioCue(file: file, label: track.title,
                                                        start: min(playhead, max(0, project.duration - 0.1)), volume: 0.25, kind: "music"))
                                    })
                                }
                            }
                        }
                    } else {
                        ForEach(soundCategories.indices, id: \.self) { categoryIndex in
                            let (category, names) = soundCategories[categoryIndex]
                            if audioCategory == "전체" || audioCategory == category {
                                Section(category) {
                                    ForEach(names, id: \.self) { name in
                                        if audioSearch.isEmpty || name.localizedCaseInsensitiveContains(audioSearch) || category.localizedCaseInsensitiveContains(audioSearch) {
                                            audioLibraryRow(title: name, subtitle: category, key: "sfx-\(name)", makeFile: {
                                                try library.soundEffect(name, projectID: project.id)
                                            }, add: { file in
                                                addCue(AudioCue(file: file, label: name, start: playhead))
                                            })
                                        }
                                    }
                                }
                            }
                        }
                    }
                }.listStyle(.plain)
            }
            .onChange(of: audioLibraryTab) { _, _ in audioCategory = "전체" }
            .navigationTitle("오디오 라이브러리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("완료") { showAudioLibrary = false } } }
        }
    }

    private func audioLibraryRow(title: String, subtitle: String, key: String, makeFile: @escaping () throws -> String, add: @escaping (String) -> Void) -> some View {
        HStack(spacing: 12) {
            Button {
                if playingAudio == key && audioPreview?.isPlaying == true { audioPreview?.stop(); playingAudio = nil; return }
                do {
                    let file = try makeFile()
                    audioPreview?.stop()
                    try configurePlaybackAudio()
                    let preview = try AVAudioPlayer(contentsOf: library.projectFile(file, projectID: project.id))
                    preview.prepareToPlay(); preview.play(); audioPreview = preview; playingAudio = key
                } catch { importError = error.localizedDescription }
            } label: { Image(systemName: playingAudio == key && audioPreview?.isPlaying == true ? "pause.circle.fill" : "play.circle.fill").font(.title2) }
            .buttonStyle(.plain).accessibilityLabel("\(title) 미리듣기")
            VStack(alignment: .leading) { Text(title); Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button("사용") {
                do {
                    let file = try makeFile(); audioPreview?.stop(); playingAudio = nil
                    add(file); showAudioLibrary = false
                } catch { importError = error.localizedDescription }
            }.buttonStyle(.bordered).disabled(project.duration <= 0 || playhead >= project.duration)
        }
    }

    private func audioInspector() -> some View {
        HStack(spacing: 8) {
            if case .some(.cue(let id)) = selectedTrack,
               let cue = project.cues?.first(where: { $0.id == id }) {
                Text(cue.label).lineLimit(1)
                Button(cue.locked == true ? "잠금 해제" : "잠금", systemImage: cue.locked == true ? "lock.open" : "lock") {
                    guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                    pushUndo(); project.cues?[i].locked = cue.locked != true; persist()
                }
                HStack(spacing: 8) {
                Button(cue.muted == true ? "음소거 해제" : "음소거", systemImage: cue.muted == true ? "speaker.wave.2" : "speaker.slash") {
                    guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                    pushUndo(); project.cues?[i].muted = cue.muted != true; persist(); refreshPreview()
                }
                if cue.kind == "music" {
                    Button(cue.duckUnderVoice == true ? "내레이션 음량 자동 조절 끄기" : "내레이션 음량 자동 조절") {
                        guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                        pushUndo(); project.cues?[i].duckUnderVoice = cue.duckUnderVoice != true; persist(); refreshPreview()
                    }
                }
                Menu("음량") {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { value in
                        Button("\(value)%") {
                            guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                            pushUndo(); project.cues?[i].volume = Float(value) / 100; persist(); refreshPreview()
                        }
                    }
                }
                Menu("페이드") {
                    Menu("페이드 인") {
                        ForEach([0.0, 0.25, 0.5, 1.0, 2.0], id: \.self) { seconds in
                            Button(seconds == 0 ? "없음" : String(format: "%.2g초", seconds)) {
                                guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                                pushUndo(); project.cues?[i].fadeInDuration = seconds == 0 ? nil : seconds; persist(); refreshPreview()
                            }
                        }
                    }
                    Menu("페이드 아웃") {
                        ForEach([0.0, 0.25, 0.5, 1.0, 2.0], id: \.self) { seconds in
                            Button(seconds == 0 ? "없음" : String(format: "%.2g초", seconds)) {
                                guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                                pushUndo(); project.cues?[i].fadeOutDuration = seconds == 0 ? nil : seconds; persist(); refreshPreview()
                            }
                        }
                    }
                }
                Menu(processingPitch ? "오디오 처리 중…" : "소음 완화") {
                    Button("끄기") { applyNoiseReduction(to: cue, amount: 0) }
                    Button("약하게") { applyNoiseReduction(to: cue, amount: 0.35) }
                    Button("보통") { applyNoiseReduction(to: cue, amount: 0.65) }
                    Button("강하게") { applyNoiseReduction(to: cue, amount: 1) }
                }.disabled(processingPitch)
                Menu(processingPitch ? "음성 변조 중…" : "음성 변조") {
                    Button("원본 음성") { applyPitch(to: cue, semitones: 0) }
                    Button("낮게 −8") { applyPitch(to: cue, semitones: -8) }
                    Button("낮게 −4") { applyPitch(to: cue, semitones: -4) }
                    Button("높게 +4") { applyPitch(to: cue, semitones: 4) }
                    Button("높게 +8") { applyPitch(to: cue, semitones: 8) }
                }.disabled(processingPitch)
                Menu("음량 키프레임") {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { value in
                        Button("현재 위치 \(value)%") {
                            guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                            let sourceTime = cue.sourceStart + max(0, playhead - cue.start) * cue.speed
                            pushUndo(); project.cues?[i].setVolumePoint(at: sourceTime, value: Double(value) / 100)
                            persist(); refreshPreview()
                        }
                    }
                    Button("키프레임 전체 삭제", role: .destructive) {
                        guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                        pushUndo(); project.cues?[i].volumePoints = nil; persist(); refreshPreview()
                    }.disabled(cue.volumePoints?.isEmpty != false)
                }.disabled(playhead < cue.start || playhead >= (studioTracks.first(where: { $0.id == .cue(id) })?.end ?? cue.start))
                Button("분할") {
                    guard let i = project.cues?.firstIndex(where: { $0.id == id }),
                          let end = audioSourceEnds[cue.file], let (left, right) = cue.split(at: playhead, sourceEnd: end) else { return }
                    pushUndo()
                    project.cues?.replaceSubrange(i...i, with: [left, right])
                    selectedTrack = .cue(right.id)
                    persist(); refreshPreview()
                }.disabled(audioSourceEnds[cue.file].flatMap { cue.split(at: playhead, sourceEnd: $0) } == nil)
                Button("복제") {
                    guard let end = audioSourceEnds[cue.file] else { return }
                    let sourceLength = min(cue.length ?? max(0, end - cue.sourceStart), max(0, end - cue.sourceStart))
                    let nextStart = cue.start + sourceLength / max(0.25, cue.speed)
                    guard nextStart < project.duration - 0.01 else { return }
                    var copy = cue
                    copy.id = UUID()
                    copy.start = nextStart
                    addCue(copy)
                }.disabled(audioSourceEnds[cue.file].map { end in
                    let sourceLength = min(cue.length ?? max(0, end - cue.sourceStart), max(0, end - cue.sourceStart))
                    return cue.start + sourceLength / max(0.25, cue.speed) >= project.duration - 0.01
                } ?? true)
                Button("삭제", role: .destructive) {
                    pushUndo(); project.cues?.removeAll { $0.id == id }; selectedTrack = nil; persist(); refreshPreview()
                }
                }.disabled(cue.locked == true)
            }
        }.buttonStyle(.bordered)
    }

    private func applyPitch(to cue: AudioCue, semitones: Double) {
        applyAudioProcessing(to: cue, semitones: semitones, noiseReduction: cue.noiseReduction ?? 0)
    }

    private func applyNoiseReduction(to cue: AudioCue, amount: Double) {
        applyAudioProcessing(to: cue, semitones: cue.pitchSemitones ?? 0, noiseReduction: amount)
    }

    private func applyAudioProcessing(to cue: AudioCue, semitones: Double, noiseReduction: Double) {
        guard !processingPitch, cue.locked != true else { return }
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
        selectedTrack = .cue(cue.id)
        overlaySelection = nil; pipSelection = nil
        activeTool = "오디오"; inspectorOpen = true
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
        guard !preparingRecording, recorder == nil else { return }
        preparingRecording = true
        defer { preparingRecording = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            importError = "설정에서 마이크 접근을 허용해 주세요."
            return
        }
        guard scenePhase == .active else { return }
        pausePlayback()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let file = library.projectFile("voice_\(UUID()).m4a", projectID: project.id)
            let recording = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1
            ])
            guard recording.record() else { throw ProjectError.cannotReadSelectedMedia }
            recordingStart = playhead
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
        try? AVAudioSession.sharedInstance().setCategory(.playback)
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

    private func snapshot() -> EditorSnapshot { EditorSnapshot(clips: project.clips, canvas: project.canvas, titleOverlay: project.titleOverlay, sparkleOverlay: project.sparkleOverlay, cues: project.cues, musicStart: project.musicStart, musicFile: project.musicFile, overlays: project.overlays, videoLayers: project.videoLayers, timelineTrackOrder: project.timelineTrackOrder, name: project.name) }
    private func pushUndo(_ state: EditorSnapshot? = nil) { history.append(state ?? snapshot()); if history.count > 50 { history.removeFirst() }; redoHistory.removeAll() }
    private func undo() { guard let state = history.popLast() else { return }; redoHistory.append(snapshot()); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview() }
    private func redo() { guard let state = redoHistory.popLast() else { return }; history.append(snapshot()); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview() }

    private func splitSelected() {
        guard let clip = selectedClip else { return }
        guard let local = localTime(global: playhead, clipID: clip.id), canCut(clip, margin: 0.12),
              let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo(); var left = clip; left.end = local; left.transitionOut = nil; left.transitionTarget = nil; left.transitionDuration = nil; left.transitionBefore = nil; left.transitionAfter = nil; var right = clip; right.id = UUID(); right.start = local; right.fadeIn = nil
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
        if previewLoading || player.currentItem == nil || clip.fadeIn == true || clip.visualEffect != nil || clip.additionalEffects?.isEmpty == false || clip.transitionOut != nil || incomingTransition { refreshPreview() }
    }

    private func setSelectedSpeed(_ speed: Double) {
        guard let clip = selectedClip, abs(clip.speed - speed) > 0.001 else { return }
        if !isAdjustingSpeed {
            pausePlayback(); pushUndo(); isAdjustingSpeed = true
            speedOriginal = (clip.id, clipStart(clip), clip.duration)
        }
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        let factor = min(2, max(0.25, clip.speed)) / min(2, max(0.25, speed))
        if let start = project.clips[index].effectStart { project.clips[index].effectStart = start * factor }
        if let end = project.clips[index].effectEnd { project.clips[index].effectEnd = end * factor }
        if let effects = project.clips[index].additionalEffects {
            project.clips[index].additionalEffects = effects.map { effect in
                var result = effect; result.start *= factor; result.end *= factor; return result
            }
        }
        project.clips[index].speed = speed
    }

    @State private var isAdjustingSpeed = false
    @State private var speedOriginal: (id: UUID, start: Double, duration: Double)?

    private func finishAdjustingSpeed() {
        if let original = speedOriginal, let clip = project.clips.first(where: { $0.id == original.id }) {
            project.shiftLayers(startingAt: original.start + original.duration, by: clip.duration - original.duration)
        }
        speedOriginal = nil
        isAdjustingSpeed = false
        persist(); refreshPreview()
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
            activeTool = "자르기"
            playhead = insertionTime
            persist()
            refreshPreview()
        } catch {
            importError = error.localizedDescription
        }
    }

    private func duplicateClip(_ clip: EditClip) {
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo()
        var copy = clip
        copy.id = UUID()
        project.shiftLayers(startingAt: clipStart(clip) + clip.duration, by: clip.duration)
        project.clips.insert(copy, at: index + 1)
        selectedClipID = copy.id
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
        wantsPlayback = false
        player.pause()
    }

    private func seek(by delta: Double) { seek(to: playhead + delta) }
    private func seek(to value: Double) {
        timelineViewportOffset = 0
        pausePlayback()
        playhead = min(project.duration, max(0, value))
        guard !previewLoading else { return }
        seekPreview()
    }

    private func seekPreview(playAfter: Bool = false) {
        let token = UUID()
        seekGeneration = token
        guard let item = player.currentItem else { isSeeking = false; return }
        isSeeking = true
        item.cancelPendingSeeks()
        player.seek(to: CMTime(seconds: playhead, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                guard seekGeneration == token else { return }
                isSeeking = false
                if playAfter && wantsPlayback {
                    if finished { player.play() } else { pausePlayback() }
                }
            }
        }
    }

    private func togglePlayback() {
        if wantsPlayback || player.timeControlStatus != .paused {
            pausePlayback()
            let stoppedAt = player.currentTime().seconds
            if stoppedAt.isFinite && !isSeeking { playhead = min(project.duration, max(0, stoppedAt)) }
        } else {
            guard player.currentItem != nil, !previewLoading else { return }
            do { try configurePlaybackAudio() }
            catch { importError = "오디오 재생을 시작하지 못했습니다: \(error.localizedDescription)"; return }
            timelineViewportOffset = 0
            wantsPlayback = true
            if playhead >= project.duration - 0.02 { playhead = 0; seekPreview(playAfter: true) }
            else if isSeeking { seekPreview(playAfter: true) }
            else { player.play() }
        }
    }

    private func refreshPreview() {
        previewTask?.cancel()
        pausePlayback()
        seekGeneration = UUID()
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
            previewLoading = false
            return
        }
        previewLoading = true
        var snapshot = project
        // 편집 경계는 유지하되 연속된 원본 구간은 디코더에서 하나로 읽습니다.
        snapshot.clips = PreviewClipOptimizer.coalesced(project.clips)
        previewTask = Task { @MainActor in
            do {
                let result = try await CompositionBuilder.make(project: snapshot, library: library, quality: .p720)
                try Task.checkCancellation()
                let item = AVPlayerItem(asset: result.composition)
                previewCanvas = result.videoComposition.renderSize
                item.audioMix = result.audioMix
                item.videoComposition = result.videoComposition
                player.replaceCurrentItem(with: item)
                player.actionAtItemEnd = .pause
                seekPreview()
                previewLoading = false
                if playerTimeObserver == nil {
                    playerTimeObserver = player.addPeriodicTimeObserver(
                        forInterval: CMTime(value: 1, timescale: 30), queue: .main
                    ) { time in
                        MainActor.assumeIsolated {
                            guard !previewLoading, !isSeeking, time.seconds.isFinite else { return }
                            if wantsPlayback && player.timeControlStatus == .playing {
                                playhead = min(project.duration, max(0, time.seconds))
                            }
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                player.replaceCurrentItem(with: nil)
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
