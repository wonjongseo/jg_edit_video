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
import CoreImage
import CoreVideo

// 탭의 재사용 PCM 메모리를 독립 버퍼에 복사합니다. Catalyst와 iOS 공통 채널 API만 사용합니다.
enum TextDictationPCMBufferCopy {
    static func supports(_ format: AVAudioFormat) -> Bool {
        switch format.commonFormat {
        case .pcmFormatFloat32, .pcmFormatInt16, .pcmFormatInt32: return true
        default: return false
        }
    }

    static func copy(_ source: AVAudioPCMBuffer, to destination: AVAudioPCMBuffer) -> Bool {
        guard source !== destination, source.format == destination.format,
              supports(source.format), source.frameLength <= source.frameCapacity,
              source.frameLength <= destination.frameCapacity else { return false }
        let channels = Int(source.format.channelCount)
        guard channels > 0 else { return false }
        let interleaved = source.format.isInterleaved
        let stride = interleaved ? channels : 1
        guard source.stride == stride, destination.stride == stride else { return false }
        let (samples, overflow) = Int(source.frameLength).multipliedReportingOverflow(by: stride)
        guard !overflow else { return false }
        let previousLength = destination.frameLength
        destination.frameLength = source.frameLength
        guard samples > 0 else { return true }
        // 인터리브는 첫 채널 포인터에서 전체 프레임을, 비인터리브는 채널별로 복사합니다.
        let buffers = interleaved ? 1 : channels
        let copied: Bool
        switch source.format.commonFormat {
        case .pcmFormatFloat32:
            copied = copySamples(source.floatChannelData, destination.floatChannelData, buffers: buffers, samples: samples)
        case .pcmFormatInt16:
            copied = copySamples(source.int16ChannelData, destination.int16ChannelData, buffers: buffers, samples: samples)
        case .pcmFormatInt32:
            copied = copySamples(source.int32ChannelData, destination.int32ChannelData, buffers: buffers, samples: samples)
        default:
            copied = false
        }
        if !copied { destination.frameLength = previousLength }
        return copied
    }

    private static func copySamples<T>(_ source: UnsafePointer<UnsafeMutablePointer<T>>?,
                                       _ destination: UnsafePointer<UnsafeMutablePointer<T>>?,
                                       buffers: Int, samples: Int) -> Bool {
        guard let source, let destination else { return false }
        for index in 0..<buffers {
            destination[index].update(from: UnsafePointer(source[index]), count: samples)
        }
        return true
    }
}

// 텍스트 받아쓰기는 녹음 파일·오디오 트랙을 만들지 않고 현재 초안에만 문자열을 반영합니다.
enum TextDictationPolicy {
    static func appending(_ transcript: String, to original: String) -> String {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return original }
        guard !original.isEmpty else { return text }
        return original + (original.last?.isWhitespace == true ? "" : " ") + text
    }

    static func requestedLocale(_ identifier: String) -> Locale {
        // Locale.current는 지역/숫자 형식의 언어일 수 있으므로 시스템 언어는 선호 언어를 사용합니다.
        Locale(identifier: identifier.isEmpty ? (Locale.preferredLanguages.first ?? Locale.current.identifier) : identifier)
    }

    static func errorMessage(_ error: Error) -> String {
        let ns = error as NSError
        if (ns.domain == "kLSRErrorDomain" && ns.code == 201) ||
            (ns.localizedDescription.localizedCaseInsensitiveContains("Siri") &&
             ns.localizedDescription.localizedCaseInsensitiveContains("disabled")) {
            return AppString.siriOrDictationIsDisabledOnThisDeviceCheckKeyboardDictationA_4b4f6a.localized
        }
        return AppString.onDeviceDictationCouldNotFinishValue.format( ns.localizedDescription)
    }
}

// 최신 엔진의 결과는 전체 문자열이 아니라 시간 범위별 확정/미확정 문구입니다.
// 수정된 가설과 무음(빈 결과)으로 같은 범위의 미확정 결과를 교체합니다.
struct TextDictationTranscript {
    private struct Piece {
        let range: Range<Double>?
        let text: String
    }
    // 확정 결과는 전달 순서대로 보존하고, 미확정 결과만 갱신합니다.
    private var finalized: [Piece] = []
    private var pending: [Piece] = []
    private let separator: String
    init(locale: Locale) {
        let language = locale.language.languageCode?.identifier
        separator = language == "ja" || language == "zh" ? "" : " "
    }
    mutating func apply(_ text: String, start: Double, end: Double, final: Bool) -> String {
        let range: Range<Double>? = start.isFinite && end.isFinite && end > start ? start..<end : nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let piece = Piece(range: range, text: trimmed)
        if let range {
            let overlaps: (Piece) -> Bool = { $0.range?.overlaps(range) == true }
            // 이미 확정된 구간으로 늦게 들어온 미확정 결과는 무시합니다.
            if !final && finalized.contains(where: overlaps) { return value }
            pending.removeAll { $0.range == nil || overlaps($0) }
            if final {
                // 같은 확정 구간의 재전달은 중복 추가하지 않습니다.
                if let index = finalized.firstIndex(where: { $0.range == range }) {
                    if !trimmed.isEmpty { finalized[index] = piece }
                } else if !trimmed.isEmpty && !finalized.contains(where: overlaps) {
                    finalized.append(piece)
                }
            } else if !trimmed.isEmpty {
                pending.append(piece)
            }
        } else {
            // 중간 결과의 시간 정보가 아직 비어 있어도 텍스트 입력은 즉시 표시합니다.
            // 시간 미확정 가설은 이전 미확정 가설을 교체하고, 다음 확정 결과에 병합합니다.
            pending.removeAll()
            if !trimmed.isEmpty {
                if final { finalized.append(piece) }
                else { pending.append(piece) }
            }
        }
        return value
    }
    var value: String {
        let orderedPending = pending.sorted {
            ($0.range?.lowerBound ?? .infinity) < ($1.range?.lowerBound ?? .infinity)
        }
        return (finalized + orderedPending).map(\.text).joined(separator: separator)
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, macCatalyst 26.0, *)
private enum TextDictationModernModule: Sendable {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    var module: any SpeechModule {
        switch self {
        case .speech(let value): return value
        case .dictation(let value): return value
        }
    }

    static func select(locale: Locale) async -> Self? {
        if SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            return .speech(SpeechTranscriber(locale: supported, transcriptionOptions: [],
                                             reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange]))
        }
        if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            // 텍스트 입력 세션은 최대 60초입니다. 긴 녹음용 모델 설정과 달리
            // 짧은 실시간 받아쓰기 프리셋은 빈번한 결과 확정을 요청합니다.
            return .dictation(DictationTranscriber(locale: supported, preset: .progressiveShortDictation))
        }
        return nil
    }

    @MainActor
    func collect(_ receive: (String, CMTimeRange, Bool) -> Void) async throws {
        switch self {
        case .speech(let transcriber):
            for try await result in transcriber.results {
                try Task.checkCancellation()
                receive(String(result.text.characters), result.range, result.isFinal)
            }
        case .dictation(let transcriber):
            for try await result in transcriber.results {
                try Task.checkCancellation()
                receive(String(result.text.characters), result.range, result.isFinal)
            }
        }
    }
}

// AVAudioConverter의 입력 콜백은 동기 호출입니다. 한 PCM 버퍼를 한 번만 공급합니다.
@available(iOS 26.0, macCatalyst 26.0, *)
private final class TextDictationConversionInput: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard let buffer else { status.pointee = .noDataNow; return nil }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
    }
}

// 탭의 재사용 버퍼를 직접 AsyncStream에 보관하지 않습니다. 독립 PCM 버퍼로 변환하고
// 동시 호출을 직렬화하며 입력 대기열이 가득 찬 경우 음성 손실을 숨기지 않고 종료합니다.
@available(iOS 26.0, macCatalyst 26.0, *)
private final class TextDictationAudioBridge: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let onFailure: @Sendable (String) -> Void
    private var failed = false

    init?(source: AVAudioFormat, format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation,
          onFailure: @escaping @Sendable (String) -> Void) {
        let canCopy = source == format && TextDictationPCMBufferCopy.supports(format)
        let converter = canCopy ? nil : AVAudioConverter(from: source, to: format)
        guard canCopy || converter != nil else { return nil }
        self.converter = converter; self.format = format; self.input = input; self.onFailure = onFailure
    }

    func tap() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in append(buffer) }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !failed, buffer.frameLength > 0, buffer.format.sampleRate > 0 else { return }
        let capacity = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard capacity.isFinite, capacity > 0, capacity <= Double(UInt32.max),
              let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)) else {
            fail(AppString.couldNotPrepareMicrophoneAudioBuffer.rawValue); return
        }
        if let converter {
            let provider = TextDictationConversionInput(buffer)
            var conversionError: NSError?
            let status = converter.convert(to: converted, error: &conversionError) { _, outStatus in
                provider.next(outStatus)
            }
            guard status != .error else {
                fail(AppString.couldNotConvertMicrophoneAudioFormat.rawValue); return
            }
        } else {
            guard TextDictationPCMBufferCopy.copy(buffer, to: converted) else {
                fail(AppString.couldNotCopyMicrophoneAudioBuffer.rawValue); return
            }
        }
        if converted.frameLength > 0 {
            switch input.yield(AnalyzerInput(buffer: converted)) {
            case .dropped: fail(AppString.speechRecognitionWasTooSlowAndStoppedTryAgain.rawValue)
            case .terminated: failed = true
            case .enqueued: break
            @unknown default: break
            }
        }
    }

    // 호출자는 lock을 소유합니다.
    private func fail(_ message: String) {
        failed = true
        input.finish()
        onFailure(message)
    }
}
#endif

@MainActor
final class TextDictationController: ObservableObject {
    enum Phase: Equatable { case idle, preparing, listening, finishing }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var preparationStatus = AppString.preparingPermissionsAndMicrophone.rawValue
    @Published private(set) var lastError: String?
    var isBusy: Bool { phase != .idle }
    private var token: UUID?
    private var preparation: Task<Void, Never>?
    private var ending: Task<Void, Never>?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var modernCollector: Task<Void, Error>?
    private var modernAnalysis: Task<Void, Never>?
    private var modernEndInput: (() -> Void)?
    private var modernCancel: (() -> Void)?
    private var tapInstalled = false
    private var ownsAudioSession = false
    private var original = ""
    private var receivedSpeech = false
    private var update: ((String) -> Void)?
    private var report: ((String) -> Void)?
    private var restoreAudio: (() -> Void)?

    static func supportedLanguages() async -> [CaptionLanguageCatalog.Entry] {
        let legacy = SFSpeechRecognizer.supportedLocales()
        let offline = legacy.filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
        var modern: [String] = []
        #if compiler(>=6.2)
        if #available(iOS 26.0, macCatalyst 26.0, *) {
            if SpeechTranscriber.isAvailable {
                modern += (await SpeechTranscriber.supportedLocales).map(\.identifier)
            }
            modern += (await DictationTranscriber.supportedLocales).map(\.identifier)
        }
        #endif
        return CaptionLanguageCatalog.entries(legacy: legacy.map(\.identifier),
            legacyOffline: offline.map(\.identifier), modern: modern)
            .sorted {
                if $0.offline != $1.offline { return $0.offline }
                let a = FrameLocalization.currentLocale.localizedString(forIdentifier: $0.id) ?? $0.id
                let b = FrameLocalization.currentLocale.localizedString(forIdentifier: $1.id) ?? $1.id
                return a.localizedStandardCompare(b) == .orderedAscending
            }
    }

    func clearError() { lastError = nil }

    func start(original: String, localeIdentifier: String, onUpdate: @escaping (String) -> Void,
               onError: @escaping (String) -> Void, restoreAudio: @escaping () -> Void) {
        guard !isBusy else { return }
        let id = UUID()
        token = id; self.original = original; update = onUpdate; report = onError
        self.restoreAudio = restoreAudio; receivedSpeech = false; lastError = nil
        phase = .preparing; preparationStatus = AppString.checkingMicrophonePermission.rawValue
        preparation = Task { [weak self] in
            guard let self else { return }
            let microphonePermission = await AVAudioApplication.requestRecordPermission()
            guard self.token == id, !Task.isCancelled else { return }
            guard microphonePermission else {
                self.fail(AppString.allowMicrophoneAccessInSettings.rawValue, id: id); return
            }
            let locale = TextDictationPolicy.requestedLocale(localeIdentifier)
            do {
                #if compiler(>=6.2)
                if #available(iOS 26.0, macCatalyst 26.0, *) {
                    self.preparationStatus = AppString.preparingOnDeviceSpeechRecognition.rawValue
                    // 최신 공개 API는 구형 Siri 음성 인식 권한 요청을 필요로 하지 않습니다.
                    if let module = await TextDictationModernModule.select(locale: locale) {
                        try self.checkSession(id)
                        try await self.startModern(module, locale: locale, id: id)
                        return
                    }
                    try self.checkSession(id)
                }
                #endif
                try await self.startLegacy(locale: locale, useSystemLanguage: localeIdentifier.isEmpty, id: id)
            } catch is CancellationError {
                if self.token == id { self.cancel() }
            } catch {
                self.fail(TextDictationPolicy.errorMessage(error), id: id)
            }
        }
    }

    private func checkSession(_ id: UUID) throws {
        try Task.checkCancellation()
        guard token == id else { throw CancellationError() }
    }

    private func prepareMicrophone() throws -> (AVAudioEngine, AVAudioFormat) {
        let session = AVAudioSession.sharedInstance()
        ownsAudioSession = true
        try session.setCategory(.playAndRecord, mode: .measurement)
        try session.setActive(true)
        let engine = AVAudioEngine()
        self.engine = engine
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "FRAME.Dictation", code: 1, userInfo: [NSLocalizedDescriptionKey: AppString.noMicrophoneInputIsAvailable.localized])
        }
        return (engine, format)
    }

    private func beginListening(_ engine: AVAudioEngine, id: UUID) throws {
        tapInstalled = true
        try checkSession(id)
        engine.prepare()
        try engine.start()
        preparation = nil; phase = .listening
        ending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard let self, self.token == id else { return }
            self.stop()
        }
    }

    private func startLegacy(locale: Locale, useSystemLanguage: Bool, id: UUID) async throws {
        preparationStatus = AppString.checkingSpeechRecognitionPermission.rawValue
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try checkSession(id)
        guard permission == .authorized else {
            fail(permission == .restricted ?
                AppString.speechRecognitionIsRestrictedOnThisDeviceCheckSystemSettings_12eaf9.rawValue :
                AppString.allowSpeechRecognitionInSettings.rawValue, id: id)
            return
        }
        let supported = SFSpeechRecognizer.supportedLocales().filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
        let key = CaptionLanguageCatalog.canonicalIdentifier(locale.identifier).lowercased()
        let exact = supported.first { CaptionLanguageCatalog.canonicalIdentifier($0.identifier).lowercased() == key }
        // 시스템 언어에 지역 코드가 없는 경우 같은 언어의 지원 지역을 사용합니다. 다른 언어로는 전환하지 않습니다.
        let equivalent = useSystemLanguage ? supported.sorted { $0.identifier < $1.identifier }.first {
            locale.language.languageCode != nil && $0.language.languageCode == locale.language.languageCode
        } : nil
        guard let selected = exact ?? equivalent,
              let recognizer = SFSpeechRecognizer(locale: selected), recognizer.supportsOnDeviceRecognition else {
            let name = FrameLocalization.currentLocale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
            fail(AppString.onDeviceSpeechRecognitionForValueIsUnavailableCheckKeyboardD_297db0.format( String(describing: name)), id: id)
            return
        }
        guard recognizer.isAvailable else {
            fail(AppString.speechRecognitionIsDisabledOrRestrictedCheckSiriDictationAnd_a516b9.rawValue, id: id)
            return
        }
        let (engine, format) = try prepareMicrophone()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        self.request = request; self.recognizer = recognizer
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let message = error.map(TextDictationPolicy.errorMessage)
            Task { @MainActor [weak self] in
                guard let self, self.token == id else { return }
                if let text { self.receive(text, id: id) }
                if final { self.finish(id) }
                else if let message {
                    if self.phase == .finishing && self.receivedSpeech { self.finish(id) }
                    else { self.fail(message, id: id) }
                }
            }
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.legacyTap(request))
        try beginListening(engine, id: id)
    }

    private nonisolated static func legacyTap(_ request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, macCatalyst 26.0, *)
    private func startModern(_ selected: TextDictationModernModule, locale: Locale, id: UUID) async throws {
        let modules: [any SpeechModule] = [selected.module]
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try checkSession(id)
            preparationStatus = AppString.downloadingLanguageModelFirstSetup.rawValue
            try await installation.downloadAndInstall()
        }
        try checkSession(id)
        preparationStatus = AppString.preparingSpeechRecognitionModel.rawValue
        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw NSError(domain: "FRAME.Dictation", code: 2, userInfo: [NSLocalizedDescriptionKey: AppString.noSupportedRecognitionAudioFormat.localized])
        }
        try checkSession(id)
        let analyzer = SpeechAnalyzer(modules: modules)
        modernCancel = { Task { await analyzer.cancelAndFinishNow() } }
        try await analyzer.prepareToAnalyze(in: analyzerFormat)
        try checkSession(id)
        // 모델 다운로드가 끝날 때까지 마이크를 열지 않습니다.
        let (engine, sourceFormat) = try prepareMicrophone()
        let (sequence, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(96))
        guard let bridge = TextDictationAudioBridge(source: sourceFormat, format: analyzerFormat, input: input,
            onFailure: { [weak self] message in Task { @MainActor in self?.fail(message, id: id) } }) else {
            input.finish()
            throw NSError(domain: "FRAME.Dictation", code: 3, userInfo: [NSLocalizedDescriptionKey: AppString.couldNotPrepareMicrophoneFormatConversion.localized])
        }
        modernEndInput = { input.finish() }
        let collector = Task { [weak self] in
            var transcript = TextDictationTranscript(locale: locale)
            do {
                try await selected.collect { text, range, final in
                    guard let self, self.token == id else { return }
                    let value = transcript.apply(text, start: range.start.seconds, end: range.end.seconds, final: final)
                    self.receive(value, id: id)
                }
            } catch {
                if !Task.isCancelled { self?.fail(TextDictationPolicy.errorMessage(error), id: id) }
                throw error
            }
        }
        modernCollector = collector
        // 파일 전체 분석과 달리 라이브 마이크는 오디오가 들어오는 즉시 독립적으로 분석합니다.
        try await analyzer.start(inputSequence: sequence)
        try checkSession(id)
        modernAnalysis = Task { [weak self] in
            do {
                // 입력이 닫히기 전에도 collector는 결과를 받아 초안에 반영합니다.
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                try await collector.value
                guard let self, self.token == id, !Task.isCancelled else { return }
                self.modernCancel = nil
                self.finish(id)
            } catch {
                if !Task.isCancelled { self?.fail(TextDictationPolicy.errorMessage(error), id: id) }
            }
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: sourceFormat, block: bridge.tap())
        try beginListening(engine, id: id)
    }
    #endif

    private func receive(_ text: String, id: UUID) {
        guard token == id else { return }
        receivedSpeech = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        update?(TextDictationPolicy.appending(text, to: original))
    }

    private func finish(_ id: UUID) {
        guard token == id else { return }
        if receivedSpeech { cancel() }
        else { fail(AppString.noSpeechRecognizedTryAgain.rawValue, id: id) }
    }

    func stop() {
        guard phase == .listening, let id = token else {
            if phase == .preparing { cancel() }
            return
        }
        phase = .finishing
        ending?.cancel()
        stopCapture()
        ending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.token == id else { return }
            self.finish(id)
        }
    }

    func cancel() {
        // 권한 팝업/다운로드 완료·오래된 인식 결과가 새 초안으로 들어가지 않도록 무효화합니다.
        token = nil
        preparation?.cancel(); preparation = nil
        ending?.cancel(); ending = nil
        stopCapture()
        recognition?.cancel()
        modernCollector?.cancel(); modernCollector = nil
        modernAnalysis?.cancel(); modernAnalysis = nil
        modernCancel?(); modernCancel = nil
        request = nil; recognition = nil; recognizer = nil; engine = nil
        original = ""; receivedSpeech = false; update = nil; report = nil; restoreAudio = nil
        lastError = nil; phase = .idle
    }

    private func stopCapture() {
        if let engine {
            engine.stop()
            if tapInstalled { engine.inputNode.removeTap(onBus: 0) }
        }
        tapInstalled = false
        modernEndInput?(); modernEndInput = nil
        if ownsAudioSession {
            request?.endAudio()
            ownsAudioSession = false
            restoreAudio?()
        }
    }

    private func fail(_ message: String, id: UUID) {
        guard token == id else { return }
        let handler = report
        cancel()
        let localized = FrameLocalization.text(message)
        lastError = localized
        handler?(localized)
    }
}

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
        case .itemFailed: AppString.couldNotPreparePreviewVideo.localized
        case .timedOut: AppString.previewPreparationTimedOut.localized
        }
    }
}

enum CaptionRecognitionError: LocalizedError {
    case permission, unavailable, voiceUnavailable, audioExport, projectChanged, noAudio, noSpeech, timedOut
    var errorDescription: String? {
        switch self {
        case .permission: return AppString.automaticCaptionsRequireSpeechRecognitionPermission.localized
        case .unavailable: return AppString.onDeviceSpeechRecognitionForTheSelectedLanguageIsUnavailable_ff339d.localized
        case .voiceUnavailable: return AppString.voiceForTheSelectedLanguageIsUnavailableOnThisDevice.localized
        case .audioExport: return AppString.couldNotReadVideoSpeechForAutomaticCaptions.localized
        case .projectChanged: return AppString.videoChangedDuringCaptionGenerationResultsWereNotApplied.localized
        case .noAudio: return AppString.theMainVideoHasNoReadableAudioTrackCheckThatItContainsSpeech.localized
        case .timedOut: return AppString.speechRecognitionTimedOutTryAgain.localized
        case .noSpeech: return AppString.noSpeechRecognizedInTheVideoCheckThatOriginalSpeechIsAudible_59810c.localized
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

    static func chunks(from: Double, to: Double, maximumDuration: Double = CaptionRecognitionPolicy.maximumChunkDuration) -> [Range<Double>] {
        guard from.isFinite, to.isFinite, to > from, maximumDuration.isFinite, maximumDuration > 0 else { return [] }
        var result: [Range<Double>] = []
        var start = from
        while start < to {
            let end = min(to, start + maximumDuration)
            guard end > start else { break }
            result.append(start..<end)
            start = end
        }
        return result
    }

    struct RecognitionWindow: Equatable {
        let core: Range<Double>
        let input: Range<Double>
    }

    static let overlap: Double = 1
    static func recognitionWindows(core: Range<Double>, context: Range<Double>) -> [RecognitionWindow] {
        guard core.lowerBound.isFinite, core.upperBound.isFinite,
              context.lowerBound.isFinite, context.upperBound.isFinite else { return [] }
        let lower = max(core.lowerBound, context.lowerBound)
        let upper = min(core.upperBound, context.upperBound)
        guard upper > lower else { return [] }
        let length = maximumChunkDuration - 2 * overlap
        return chunks(from: lower, to: upper, maximumDuration: length).map { window in
            let readStart = max(context.lowerBound, window.lowerBound - overlap)
            let readEnd = min(context.upperBound, window.upperBound + overlap)
            return RecognitionWindow(core: window, input: readStart..<readEnd)
        }
    }

    // 실제 인식 구간의 중앙 시각이 속한 core가 그 단어/구절의 소유자입니다.
    // 중첩 입력을 읽더라도 같은 구절을 두 번 적용하지 않으며 실제 타임스탬프는 보존합니다.
    static func ownedSegments(_ segments: [(String, Double, Double)], inputStart: Double,
                              core: Range<Double>) -> [(String, Double, Double)] {
        segments.filter { _, time, duration in
            guard time.isFinite, duration.isFinite, time >= 0, duration >= 0 else { return false }
            let midpoint = inputStart + time + duration / 2
            return core.contains(midpoint)
        }
    }

    // 재시도 범위만 읽되 원래 사용자가 지정한 범위를 벗어나지 않습니다.
    static func workRanges(_ requested: [Range<Double>]?, in scope: Range<Double>) -> [Range<Double>] {
        guard let requested else { return [scope] }
        let sorted = requested.compactMap { range -> Range<Double>? in
            let start = max(scope.lowerBound, range.lowerBound)
            let end = min(scope.upperBound, range.upperBound)
            return start.isFinite && end.isFinite && end > start ? start..<end : nil
        }.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Double>] = []
        for range in sorted {
            if let previous = merged.last, range.lowerBound <= previous.upperBound {
                merged[merged.count - 1] = previous.lowerBound..<max(previous.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        return merged
    }

    // 프로젝트 시간의 선택 범위를 원본 트림/배속에 정확히 대응합니다.
    static func scope(_ requested: Range<Double>?, duration: Double) -> Range<Double>? {
        guard duration.isFinite, duration > 0 else { return nil }
        guard let requested else { return 0..<duration }
        guard requested.lowerBound.isFinite, requested.upperBound.isFinite else { return nil }
        let start = max(0, requested.lowerBound), end = min(duration, requested.upperBound)
        return end > start ? start..<end : nil
    }

    static func sourceSlice(clip: EditClip, cursor: Double, scope: Range<Double>) -> Range<Double>? {
        let rate = min(10, max(0.25, clip.speed))
        guard cursor.isFinite, clip.start.isFinite, clip.end.isFinite, clip.duration.isFinite else { return nil }
        let a = max(cursor, scope.lowerBound), b = min(cursor + clip.duration, scope.upperBound)
        guard b > a else { return nil }
        let from = max(clip.start, clip.start + (a - cursor) * rate)
        let to = min(clip.end, clip.start + (b - cursor) * rate)
        return to > from ? from..<to : nil
    }

    static func cues(segments: [(String, Double, Double)], sourceStart: Double, sourceEnd: Double,
                     clipStart: Double, clipDuration: Double, speed: Double, cursor: Double,
                     locale: String, shortSegments: Bool = false) -> [SubtitleCue] {
        let rate = min(10, max(0.25, speed))
        let language = locale.lowercased()
        let compactScript = language.hasPrefix("ja") || language.hasPrefix("zh")
        let chunkEnd = min(cursor + clipDuration, cursor + (sourceEnd - clipStart) / rate)
        var output: [SubtitleCue] = []
        for (raw, time, duration) in segments.sorted(by: { $0.1 < $1.1 }) {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard time.isFinite, duration.isFinite, time >= 0, !text.isEmpty else { continue }
            let start = max(cursor, cursor + (sourceStart - clipStart + time) / rate)
            let end = min(chunkEnd, start + max(0.1, duration / rate))
            guard start.isFinite, end.isFinite, end > start else { continue }
            if !shortSegments, let last = output.last, start >= last.start, start - last.end <= 0.45,
               end - last.start <= 4, last.text.count + text.count <= (compactScript ? 32 : 64),
               ![".", "!", "?", "。", "！", "？"].contains(where: { last.text.hasSuffix($0) }) {
                let punctuation = text.first.map { ",.!?;:、。！？：；）】」』".contains($0) } ?? false
                output[output.count - 1] = SubtitleCue(start: last.start, end: max(last.end, end),
                    text: last.text + (compactScript || punctuation ? "" : " ") + text)
            } else {
                output.append(SubtitleCue(start: start, end: end, text: text))
            }
        }
        return nonOverlapping(output)
    }

    // Recognition can return overlapping segments. Keep text and genuine timestamps while
    // ensuring one automatic caption is active at a time.
    static func nonOverlapping(_ cues: [SubtitleCue]) -> [SubtitleCue] {
        var result: [SubtitleCue] = []
        for var cue in cues.sorted(by: { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }) {
            guard cue.start.isFinite, cue.end.isFinite, cue.end > cue.start, !cue.text.isEmpty else { continue }
            if var last = result.last, cue.start < last.end {
                if last.text == cue.text {
                    last.end = max(last.end,cue.end)
                    result[result.count-1] = last
                    continue
                }
                let boundary = min(last.end,cue.end)
                if cue.start > last.start && cue.end > last.end {
                    last.end = cue.start+(boundary-cue.start)/2
                    cue.start = last.end
                    result[result.count-1] = last
                } else {
                    // Contained/simultaneous words cannot be split without invented time.
                    last.end = max(last.end,cue.end)
                    last.text += "\n" + cue.text
                    result[result.count-1] = last
                    continue
                }
            }
            result.append(cue)
        }
        return result
    }
}

// 자동 자막과 RNNoise가 공유하는 CAF 파일 설정. 처리 버퍼는 planar Float32로 유지합니다.
private enum PCMFileSettings {
    static func interleavedFloat32(_ format: AVAudioFormat) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
         AVNumberOfChannelsKey: Int(format.channelCount), AVLinearPCMBitDepthKey: 32,
         AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
         AVLinearPCMIsNonInterleaved: false]
    }
}

// Speech-only preprocessing: no changes to the project's original audio or timeline.
// A bounded 45-second chunk is read twice with small buffers; no external models or APIs.
enum CaptionAudioConditioner {
    struct Profile: Equatable {
        let gain: Float
        let gateFloor: Float
        let usable: Bool
    }

    static func profile(levels: [Float], peak: Float) -> Profile {
        let sorted = levels.filter { $0.isFinite && $0 >= 0 }.sorted()
        guard !sorted.isEmpty, peak.isFinite, peak > 0.0001 else {
            return Profile(gain: 1, gateFloor: 0, usable: false)
        }
        let low = sorted[Int(Double(sorted.count - 1) * 0.2)]
        let high = sorted[Int(Double(sorted.count - 1) * 0.9)]
        // Do not amplify near-silence or aggressively gate steady speech.
        guard high > 0.00015 else { return Profile(gain: 1, gateFloor: 0, usable: false) }
        let gain = min(6, max(0.25, min(0.14 / high, 0.92 / peak)))
        let gate = low > 0.0002 && low < high * 0.35 ? min(low * 1.5, high * 0.18) : 0
        return Profile(gain: gain, gateFloor: gate, usable: true)
    }

    static func gateGain(level: Float, floor: Float) -> Float {
        guard floor > 0 else { return 1 }
        // Keep at least half of quiet audio rather than deleting syllables.
        return 0.5 + 0.5 * min(1, max(0, (level - floor * 0.5) / floor))
    }

    private struct HighPass {
        var lastInput: Float = 0
        var lastOutput: Float = 0
        let alpha: Float
        mutating func apply(_ value: Float) -> Float {
            let input = value.isFinite ? value : 0
            let output = alpha * (lastOutput + input - lastInput)
            lastInput = input; lastOutput = output
            return output
        }
    }

    static func render(source: URL, destination: URL) throws -> Bool {
        let input = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = input.processingFormat
        guard input.length > 0, format.sampleRate > 0, format.channelCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                  frameCapacity: AVAudioFrameCount(max(1, min(8192, Int(format.sampleRate * 0.02))))) else { return false }
        let channels = Int(format.channelCount)
        let alpha = Float(exp(-2 * Double.pi * 75 / format.sampleRate))
        func filters() -> [HighPass] { Array(repeating: HighPass(alpha: alpha), count: channels) }
        var filter = filters()
        var levels: [Float] = []
        var peak: Float = 0
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            var energy: Double = 0
            let count = Int(buffer.frameLength)
            for c in 0..<channels {
                for i in 0..<count {
                    let x = filter[c].apply(data[c][i])
                    peak = max(peak, abs(x)); energy += Double(x) * Double(x)
                }
            }
            levels.append(Float(sqrt(energy / Double(count * channels))))
        }
        let settings = profile(levels: levels, peak: peak)
        guard settings.usable else { return false }
        input.framePosition = 0
        filter = filters()
        guard input.length < Int64.max / Int64(max(1, channels * 4)) - 64 * 1024 * 1024 else { throw AudioPitchError.unsupported }
        try VideoExporter.checkAvailableSpace(destination.deletingLastPathComponent(),
            minimum: input.length * Int64(channels * 4) + 64 * 1024 * 1024)
        let output = try AVAudioFile(forWriting: destination, settings: PCMFileSettings.interleavedFloat32(format),
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        var index = 0
        var previousGate: Float = 1
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            let count = Int(buffer.frameLength)
            let targetGate = gateGain(level: levels[min(index, levels.count - 1)], floor: settings.gateFloor)
            for c in 0..<channels {
                for i in 0..<count {
                    let fraction = Float(i + 1) / Float(count)
                    let gate = previousGate + (targetGate - previousGate) * fraction
                    data[c][i] = max(-0.98, min(0.98, filter[c].apply(data[c][i]) * settings.gain * gate))
                }
            }
            previousGate = targetGate
            index += 1
            try output.write(from: buffer)
        }
        return output.length == input.length
    }
}

// 한 구간의 콜백, 사용자 취소, 타임아웃이 경쟁해도 continuation을 정확히 한 번 완료합니다.
final class CaptionRecognitionGate: @unchecked Sendable {
    typealias Segments = [(String, Double, Double)]
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Segments, Error>?
    private var task: SFSpeechRecognitionTask?
    private var outcome: Result<Segments, Error>?

    func install(_ continuation: CheckedContinuation<Segments, Error>) -> Bool {
        lock.lock()
        if let outcome {
            lock.unlock()
            continuation.resume(with: outcome)
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    func attach(_ task: SFSpeechRecognitionTask) {
        lock.lock()
        if outcome != nil {
            lock.unlock()
            task.cancel()
        } else {
            self.task = task
            lock.unlock()
        }
    }

    func finish(_ result: Result<Segments, Error>, cancelTask: Bool = false) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = result
        let waiter = continuation, running = task
        continuation = nil; task = nil
        lock.unlock()
        if cancelTask { running?.cancel() }
        waiter?.resume(with: result)
    }

    func cancel() { finish(.failure(CancellationError()), cancelTask: true) }
}

enum CaptionRecognitionStage {
    case preparingLanguage, downloadingLanguage, preparingAudio, recognizing, retrying

    var titleKey: AppString {
        switch self {
        case .preparingLanguage: return .checkingSupportedLanguages
        case .downloadingLanguage: return .downloadingLanguageModelFirstSetup
        case .preparingAudio: return .autoCaptionsPreparingAudio
        case .recognizing: return .autoCaptionsRecognizingSpeech
        case .retrying: return .retryingCaptionRange
        }
    }
}

@MainActor
enum OnDeviceCaptions {
    private struct RecognitionContext {
        let recognizer: SFSpeechRecognizer?
        let modernLocale: Locale?
    }

    private static func prepare(locale: String, stage: ((CaptionRecognitionStage) -> Void)?) async throws -> RecognitionContext {
        stage?(.preparingLanguage)
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard permission == .authorized else { throw CaptionRecognitionError.permission }
        let requested = Locale(identifier: locale)
        let canonical = CaptionLanguageCatalog.canonicalIdentifier(locale).lowercased()
        let legacyLocales = SFSpeechRecognizer.supportedLocales()
            .filter { CaptionLanguageCatalog.canonicalIdentifier($0.identifier).lowercased() == canonical }
            .sorted { $0.identifier < $1.identifier }
        let recognizer = (legacyLocales + [requested]).lazy.compactMap { candidate -> SFSpeechRecognizer? in
            guard let legacy = SFSpeechRecognizer(locale: candidate),
                  legacy.supportsOnDeviceRecognition, legacy.isAvailable else { return nil }
            return legacy
        }.first
        var modernLocale: Locale?
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            do { modernLocale = try await prepareModernLocale(requested, stage: stage) }
            catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                if recognizer == nil { throw error }
            }
        }
        #endif
        guard recognizer != nil || modernLocale != nil else { throw CaptionRecognitionError.unavailable }
        return RecognitionContext(recognizer: recognizer, modernLocale: modernLocale)
    }

    private static func failure(_ range: Range<Double>, _ error: Error) -> CaptionFailedRange {
        let detail = error as NSError
        return CaptionFailedRange(range: range, detail: detail.localizedDescription + " (" + detail.domain + " " + String(detail.code) + ")")
    }

    // 한 코어에서 복구 가능한 엔진/디코드 실패는 한 번만 다시 시도합니다.
    private static func retryWindow<T: Sendable>(stage: ((CaptionRecognitionStage) -> Void)?,
                                      operation: @MainActor () async throws -> T) async throws -> T {
        do { return try await operation() }
        catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            stage?(.retrying)
            try await Task.sleep(for: .milliseconds(250))
            return try await operation()
        }
    }

    static func transcribe(clips: [EditClip], projectID: UUID, library: ProjectLibrary, locale: String,
                           shortSegments: Bool = false, range: Range<Double>? = nil,
                           retryRanges: [Range<Double>]? = nil, stage: ((CaptionRecognitionStage) -> Void)? = nil,
                           progress: ((Double, Double) -> Void)? = nil) async throws -> CaptionRecognitionResult {
        let fullDuration = clips.reduce(0.0) { $0 + $1.duration }
        guard let selection = CaptionRecognitionPolicy.scope(range, duration: fullDuration) else { throw CaptionRecognitionError.noAudio }
        let work = CaptionRecognitionPolicy.workRanges(retryRanges, in: selection)
        let total = work.reduce(0.0) { $0 + $1.upperBound - $1.lowerBound }
        let context = try await prepare(locale: locale, stage: stage)
        var result = CaptionRecognitionResult()
        var hasAudio = false
        var completed = 0.0
        stage?(.preparingAudio)
        progress?(0, total)

        for selectedRange in work {
            var cursor = 0.0
            let base = completed
            func report(_ position: Double) {
                progress?(min(total, base + max(0, min(selectedRange.upperBound, position) - selectedRange.lowerBound)), total)
            }
            for clip in clips {
                try Task.checkCancellation()
                let clipEnd = cursor + clip.duration
                defer { cursor = clipEnd; report(cursor) }
                guard let slice = CaptionRecognitionPolicy.sourceSlice(clip: clip, cursor: cursor, scope: selectedRange),
                      let paddedScope = CaptionRecognitionPolicy.sourceSlice(clip: clip, cursor: cursor, scope: selection),
                      !clip.isStillImage else { continue }
                let rate = min(10, max(0.25, clip.speed))
                func timeline(_ source: Double) -> Double { cursor + (source - clip.start) / rate }
                let affectedStart = max(selectedRange.lowerBound, timeline(slice.lowerBound))
                let affectedEnd = min(selectedRange.upperBound, timeline(slice.upperBound))
                guard affectedEnd > affectedStart else { continue }
                let affected = affectedStart..<affectedEnd
                do {
                    stage?(.preparingAudio)
                    let url = library.mediaURL(for: clip, projectID: projectID)
                    guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(clip.fileName) }
                    let asset = AVURLAsset(url: url)
                    guard let source = try await asset.loadTracks(withMediaType: .audio).first else { continue }
                    let available = try await source.load(.timeRange)
                    let lower = max(slice.lowerBound, available.start.seconds)
                    let upper = min(slice.upperBound, available.end.seconds)
                    let contextLower = max(paddedScope.lowerBound, available.start.seconds)
                    let contextUpper = min(paddedScope.upperBound, available.end.seconds)
                    guard upper > lower, contextUpper > contextLower else { continue }
                    let windows = CaptionRecognitionPolicy.recognitionWindows(core: lower..<upper, context: contextLower..<contextUpper)
                    for window in windows {
                        try Task.checkCancellation()
                        let a = CMTimeMaximum(available.start, CMTime(seconds: window.input.lowerBound, preferredTimescale: 60000))
                        let b = CMTimeMinimum(available.end, CMTime(seconds: window.input.upperBound, preferredTimescale: 60000))
                        guard a < b else { continue }
                        hasAudio = true
                        let failedRange = timeline(window.core.lowerBound)..<timeline(window.core.upperBound)
                        do {
                            let segments = try await retryWindow(stage: stage) {
                                stage?(.preparingAudio)
                                return try await transcribeChunk(source: source, range: CMTimeRange(start: a, end: b),
                                    recognizer: context.recognizer, modernLocale: context.modernLocale, shortSegments: shortSegments, stage: stage)
                            }
                            try Task.checkCancellation()
                            let owned = CaptionRecognitionPolicy.ownedSegments(segments, inputStart: a.seconds, core: window.core)
                            result.cues.append(contentsOf: CaptionRecognitionPolicy.cues(segments: owned,
                                sourceStart: a.seconds, sourceEnd: b.seconds, clipStart: clip.start,
                                clipDuration: clip.duration, speed: clip.speed, cursor: cursor, locale: locale, shortSegments: shortSegments))
                        } catch is CancellationError { throw CancellationError() }
                        catch {
                            try Task.checkCancellation()
                            result.failures.append(failure(failedRange, error))
                        }
                        report(timeline(window.core.upperBound))
                    }
                } catch is CancellationError { throw CancellationError() }
                catch {
                    try Task.checkCancellation()
                    result.failures.append(failure(affected, error))
                }
            }
            completed += selectedRange.upperBound - selectedRange.lowerBound
            progress?(completed, total)
        }
        if retryRanges == nil && !hasAudio && result.failures.isEmpty { throw CaptionRecognitionError.noAudio }
        return try finalized(result, selection: selection, isRetry: retryRanges != nil)
    }

    // 오디오 전용 합성을 한 번만 만들고 각 인식 코어를 직접 읽습니다.
    // 원본/분리 음원/PIP/내레이션/BGM/음량 및 페이드 계산은 출력과 동일한 AudioCompositionBuilder를 사용합니다.
    static func transcribeMix(project: EditProject, library: ProjectLibrary, locale: String,
                              shortSegments: Bool, range: Range<Double>? = nil,
                              retryRanges: [Range<Double>]? = nil, stage: ((CaptionRecognitionStage) -> Void)? = nil,
                              progress: ((Double, Double) -> Void)? = nil) async throws -> CaptionRecognitionResult {
        guard let scope = CaptionRecognitionPolicy.scope(range, duration: project.duration) else { throw CaptionRecognitionError.noAudio }
        let context = try await prepare(locale: locale, stage: stage)
        stage?(.preparingAudio)
        let mix = try await CompositionBuilder.makeAudioOnly(project: project, library: library)
        try Task.checkCancellation()
        guard let selection = CaptionRecognitionPolicy.scope(scope, duration: mix.duration.seconds) else { throw CaptionRecognitionError.noAudio }
        let work = CaptionRecognitionPolicy.workRanges(retryRanges, in: selection)
        let total = work.reduce(0.0) { $0 + $1.upperBound - $1.lowerBound }
        var completed = 0.0
        var result = CaptionRecognitionResult()
        var hasAudio = false
        progress?(0, total)
        for selectedRange in work {
            for window in CaptionRecognitionPolicy.recognitionWindows(core: selectedRange, context: selection) {
                try Task.checkCancellation()
                let length = window.core.upperBound - window.core.lowerBound
                if mix.hasAudio(in: window.core) {
                    hasAudio = true
                    do {
                        let segments = try await retryWindow(stage: stage) {
                            stage?(.preparingAudio)
                            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("caption_mix_\(UUID().uuidString).m4a")
                            defer { try? FileManager.default.removeItem(at: temporary) }
                            try await exportMixedAudio(result: mix, to: temporary, start: window.input.lowerBound,
                                duration: window.input.upperBound - window.input.lowerBound)
                            try Task.checkCancellation()
                            return try await recognizeAudio(url: temporary, recognizer: context.recognizer,
                                modernLocale: context.modernLocale, shortSegments: shortSegments, stage: stage)
                        }
                        let owned = CaptionRecognitionPolicy.ownedSegments(segments, inputStart: window.input.lowerBound, core: window.core)
                        result.cues.append(contentsOf: CaptionRecognitionPolicy.cues(segments: owned,
                            sourceStart: window.input.lowerBound, sourceEnd: window.input.upperBound,
                            clipStart: 0, clipDuration: mix.duration.seconds, speed: 1, cursor: 0, locale: locale, shortSegments: shortSegments))
                    } catch is CancellationError { throw CancellationError() }
                    catch {
                        try Task.checkCancellation()
                        result.failures.append(failure(window.core, error))
                    }
                }
                completed += length
                progress?(min(total, completed), total)
            }
        }
        if retryRanges == nil && !hasAudio && result.failures.isEmpty { throw CaptionRecognitionError.noAudio }
        return try finalized(result, selection: selection, isRetry: retryRanges != nil)
    }

    private static func finalized(_ input: CaptionRecognitionResult, selection: Range<Double>, isRetry: Bool) throws -> CaptionRecognitionResult {
        try Task.checkCancellation()
        var result = input
        result.failures = input.failures.compactMap { failed in
            let start = max(selection.lowerBound, failed.range.lowerBound)
            let end = min(selection.upperBound, failed.range.upperBound)
            return end > start ? CaptionFailedRange(range: start..<end, detail: failed.detail) : nil
        }
        result.cues = CaptionRecognitionPolicy.nonOverlapping(input.cues.compactMap { cue in
            let start = max(selection.lowerBound, cue.start)
            let end = min(selection.upperBound, cue.end)
            return end > start ? SubtitleCue(start: start, end: end, text: cue.text) : nil
        })
        if !isRetry && result.cues.isEmpty && result.failures.isEmpty { throw CaptionRecognitionError.noSpeech }
        return result
    }

    static func exportMixedAudio(project: EditProject, library: ProjectLibrary, to url: URL,
                                 start: Double, duration: Double) async throws {
        let result = try await CompositionBuilder.makeAudioOnly(project: project, library: library)
        try await exportMixedAudio(result: result, to: url, start: start, duration: duration)
    }

    private static func exportMixedAudio(result: AudioOnlyCompositionResult, to url: URL,
                                         start: Double, duration: Double) async throws {
        try Task.checkCancellation()
        guard start.isFinite, duration.isFinite, duration > 0,
              !result.audibleRanges.isEmpty else { throw CaptionRecognitionError.noAudio }
        guard let exporter = AVAssetExportSession(asset: result.composition, presetName: AVAssetExportPresetAppleM4A),
              exporter.supportedFileTypes.contains(.m4a) else { throw CaptionRecognitionError.audioExport }
        exporter.outputURL = url; exporter.outputFileType = .m4a
        exporter.audioMix = result.audioMix.inputParameters.isEmpty ? nil : result.audioMix
        let from = CMTime(seconds: max(0, start), preferredTimescale: 60000)
        let end = CMTimeMinimum(result.duration, CMTime(seconds: start + duration, preferredTimescale: 60000))
        guard end > from else { throw CaptionRecognitionError.noAudio }
        exporter.timeRange = CMTimeRange(start: from, end: end)
        try await MainActorAssetExportOperation(exporter).run()
        try Task.checkCancellation()
        guard exporter.status == .completed else { throw exporter.error ?? CaptionRecognitionError.audioExport }
    }

    private static func transcribeChunk(source: AVAssetTrack, range: CMTimeRange,
                                        recognizer: SFSpeechRecognizer?, modernLocale: Locale?, shortSegments: Bool = false,
                                        stage: ((CaptionRecognitionStage) -> Void)? = nil) async throws -> [(String, Double, Double)] {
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
        try await MainActorAssetExportOperation(exporter).run()
        try Task.checkCancellation()
        guard exporter.status == .completed else { throw exporter.error ?? CaptionRecognitionError.audioExport }

        return try await recognizeAudio(url: temporary, recognizer: recognizer, modernLocale: modernLocale,
            shortSegments: shortSegments, stage: stage)
    }

    private static func recognizeAudio(url temporary: URL, recognizer: SFSpeechRecognizer?, modernLocale: Locale?,
                                       shortSegments: Bool, stage: ((CaptionRecognitionStage) -> Void)?) async throws -> [(String, Double, Double)] {
        let cleaned = FileManager.default.temporaryDirectory.appendingPathComponent("caption_clean_\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: cleaned) }
        // Keep CPU-heavy PCM operations off the editor's main actor.
        let conditioning = Task.detached(priority: .userInitiated) {
            try CaptionAudioConditioner.render(source: temporary, destination: cleaned)
        }
        let usable: Bool
        do {
            usable = try await withTaskCancellationHandler {
                try await conditioning.value
            } onCancel: { conditioning.cancel() }
        } catch is CancellationError { throw CancellationError() }
        catch { usable = false }
        try Task.checkCancellation()

        // Prefer enhanced audio, but retry the untouched source when it produces no speech.
        // A missing/failed modern engine falls back to the legacy on-device recognizer.
        let candidates = usable ? [cleaned, temporary] : [temporary]
        var lastError: Error?
        var originalSucceeded = false
        stage?(.recognizing)
        // 최신 엔진을 우선하고 실제 단어별 시간 속성을 사용합니다. 구형 기기는 Apple 온디바이스 엔진만 사용합니다.
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), let modernLocale {
            for url in candidates {
                do {
                    let result = try await recognizeModernWithTimeout(url: url, locale: modernLocale)
                    try Task.checkCancellation()
                    if !result.isEmpty { return result }
                    if url == temporary { originalSucceeded = true }
                } catch is CancellationError { throw CancellationError() }
                catch { lastError = error }
            }
        }
        #endif
        if let recognizer {
            for url in candidates {
                do {
                    let result = try await recognizeLegacy(url: url, recognizer: recognizer)
                    try Task.checkCancellation()
                    if !result.isEmpty { return result }
                    if url == temporary { originalSucceeded = true }
                } catch is CancellationError { throw CancellationError() }
                catch { lastError = error }
            }
        }
        // 원본 음원 인식이 정상 종료된 무음은 이후 보조 엔진 오류로 뒤집지 않습니다.
        // 전처리 음원만 무음이고 원본이 실패했다면 실제 실패로 남깁니다.
        if originalSucceeded { return [] }
        if let lastError { throw lastError }
        throw CaptionRecognitionError.unavailable
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func prepareModernLocale(_ requested: Locale, stage: ((CaptionRecognitionStage) -> Void)?) async throws -> Locale? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else { return nil }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [], attributeOptions: [.audioTimeRange])
        // Apple-managed language assets are downloaded only when needed; no developer-hosted models.
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            stage?(.downloadingLanguage)
            try await installation.downloadAndInstall()
            try Task.checkCancellation()
        }
        return locale
    }

    @available(iOS 26.0, *)
    private static func recognizeModernWithTimeout(url: URL, locale: Locale) async throws -> [(String, Double, Double)] {
        try await withThrowingTaskGroup(of: [(String, Double, Double)].self) { group in
            group.addTask { try await recognizeModern(url: url, locale: locale) }
            group.addTask {
                try await Task.sleep(for: .seconds(120))
                throw CaptionRecognitionError.timedOut
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CaptionRecognitionError.unavailable }
            return result
        }
    }

    @available(iOS 26.0, *)
    private static func recognizeModern(url: URL, locale: Locale) async throws -> [(String, Double, Double)] {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [], attributeOptions: [.audioTimeRange])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task { () throws -> [(String, Double, Double)] in
            var segments: [(String, Double, Double)] = []
            for try await result in transcriber.results {
                try Task.checkCancellation()
                guard result.isFinal else { continue }
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                var timed: [(String, Double, Double)] = []
                var completeTiming = true
                for run in result.text.runs {
                    let word = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if word.isEmpty { continue }
                    guard let range = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self],
                          range.start.seconds.isFinite, range.duration.seconds.isFinite, range.duration.seconds > 0 else {
                        completeTiming = false; break
                    }
                    timed.append((word, range.start.seconds, range.duration.seconds))
                }
                // 누락된 시간 속성에 가짜 단어 시간을 생성하지 않습니다.
                if completeTiming && !timed.isEmpty { segments.append(contentsOf: timed) }
                else { segments.append((text, result.range.start.seconds, result.range.duration.seconds)) }
            }
            return segments.sorted { $0.1 < $1.1 }
        }
        do {
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                let file = try AVAudioFile(forReading: url)
                if let end = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: end)
                    try Task.checkCancellation()
                    return try await collector.value
                }
                await analyzer.cancelAndFinishNow()
                collector.cancel()
                return []
            } onCancel: {
                collector.cancel()
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
    #endif

    private static func recognizeLegacy(url: URL, recognizer: SFSpeechRecognizer) async throws -> [(String, Double, Double)] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        let gate = CaptionRecognitionGate()
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            gate.finish(.failure(CaptionRecognitionError.timedOut), cancelTask: true)
        }
        defer { timeout.cancel() }
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    guard gate.install(continuation) else { return }
                    let task = recognizer.recognitionTask(with: request) { result, error in
                        // 같은 콜백에서 유효한 최종 결과를 오류보다 우선합니다.
                        if let result, result.isFinal, !result.bestTranscription.segments.isEmpty {
                            gate.finish(.success(result.bestTranscription.segments.map { ($0.substring, $0.timestamp, $0.duration) }))
                        } else if let error {
                            gate.finish(.failure(error), cancelTask: true)
                        } else if result?.isFinal == true {
                            gate.finish(.success([]))
                        }
                    }
                    gate.attach(task)
                }
            } onCancel: { gate.cancel() }
        } catch {
            try Task.checkCancellation()
            if CaptionRecognitionPolicy.isNoSpeech(error) { return [] }
            // 실제 서비스/권한/파일 오류까지 음성 없음으로 숨기지 않습니다.
            throw error
        }
    }
}

enum ObjectTrackingError: LocalizedError {
    case unavailable, lost, changed, workerStopping, lostAt(Double), readFailedAt(Double), stalledAt(Double)
    var errorDescription: String? {
        switch self {
        case .unavailable: return AppString.couldNotReadTheVideoSegmentToTrack.localized
        case .lost: return AppString.couldNotKeepTrackingTheSubjectPlaceTheLayerAtItsCenterAndTryAgain.localized
        case .changed: return AppString.projectChangedDuringTrackingResultsWereNotApplied.localized
        case .workerStopping: return AppString.subjectTrackingWorkerStopping.localized
        case .lostAt(let time): return AppString.subjectTrackingLostAt.format(time.timeLabel)
        case .readFailedAt(let time): return AppString.subjectTrackingReadFailedAt.format(time.timeLabel)
        case .stalledAt(let time): return AppString.subjectTrackingStalledAt.format(time.timeLabel)
        }
    }
}

// 실제 관측 사이의 짧은 손실만 제한적으로 연결합니다. 긴 미확인 구간이나 컷을
// 다른 피사체에 임의 연결하지 않고, 추적 전체의 저장을 중단합니다.
enum ObjectTrackingRecoveryPolicy {
    static let frameRate: Int32 = 15
    static let maxDecodedGap = 0.25
    static let maxRecoveryGap = 1.2
    static let stallSeconds = 30.0
    static let checkpointInterval = 20.0
    static let checkpointPTSTolerance = 0.002

    static func checkpointTarget(from: Double, to: Double) -> Double {
        min(to, from + checkpointInterval)
    }

    static func isCheckpointFrame(_ time: Double, expected: Double) -> Bool {
        time.isFinite && expected.isFinite && abs(time - expected) <= checkpointPTSTolerance
    }

    static func canCheckpoint(time: Double, target: Double, lastConfirmed: Double,
                              hasMissing: Bool, hasPending: Bool) -> Bool {
        time >= target && time == lastConfirmed && !hasMissing && !hasPending
    }

    static func canRecover(lastConfirmed: Double, at time: Double) -> Bool {
        lastConfirmed.isFinite && time.isFinite && time >= lastConfirmed && time - lastConfirmed <= maxRecoveryGap + 0.000001
    }

    static func plausible(_ candidate: CGRect, from last: CGRect, elapsed: Double) -> Bool {
        guard let a = MosaicGeometry.valid(last), let b = MosaicGeometry.valid(candidate), elapsed.isFinite,
              elapsed >= 0, elapsed <= maxRecoveryGap + 0.000001 else { return false }
        let displacement = hypot(a.midX - b.midX, a.midY - b.midY)
        let limit = min(0.65, max(0.12, max(a.width, a.height) * 1.25) + CGFloat(elapsed * 0.45))
        let areaRatio = b.width * b.height / (a.width * a.height)
        return displacement <= limit && areaRatio >= 0.20 && areaRatio <= 5
    }

    static func complete(lastDecoded: Double, lastConfirmed: Double, until end: Double) -> Bool {
        lastDecoded.isFinite && lastConfirmed.isFinite && end.isFinite && lastConfirmed <= lastDecoded && lastDecoded <= end &&
            end - lastDecoded <= maxDecodedGap && end - lastConfirmed <= maxDecodedGap
    }
}

// OS 디코더/Vision 취소가 오래 걸려도 이전 워커와 새로운 분석을 겹쳐 실행하지 않습니다.
private final class SubjectTrackingWorkerGate: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    func acquire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !active else { return false }
        active = true; return true
    }
    func release() {
        lock.lock(); active = false; lock.unlock()
    }
}

// 모자이크처럼 확인된 실제 PTS와 외형만 다음 분석 구간으로 넘깁니다.
private struct ObjectTrackingCheckpoint: Sendable {
    let time: Double
    let box: CGRect
    let initialTemplate: MosaicPatch?
    let recentTemplate: MosaicPatch?
    let frameDescriptor: MosaicPatch
    let scene: MosaicPatch?
}
private struct ObjectTrackingChunk: Sendable {
    let points: [MotionPoint]
    let checkpoint: ObjectTrackingCheckpoint?
    let finished: Bool
}

enum ObjectTracker {
    private static let workerGate = SubjectTrackingWorkerGate()

    static func normalizedRegion(center: CGPoint, boxSize: Double) -> CGRect {
        let width = min(0.8, max(0.05, boxSize.isFinite ? boxSize : 0.2))
        let x = center.x.isFinite ? center.x : 0.5
        let y = center.y.isFinite ? center.y : 0.5
        return CGRect(x: min(1 - width, max(0, x - width / 2)),
                      y: min(1 - width, max(0, y - width / 2)), width: width, height: width)
    }

    // 진행률은 실제 처리한 합성 타임라인 PTS. 취소 시 reader와 Vision 요청 모두 중단합니다.
    static func analyze(asset: AVAsset, videoComposition: AVVideoComposition,
                        from: Double, to: Double, center: CGPoint, boxSize: Double,
                        progress: @escaping @MainActor (Double) -> Void) async throws -> [MotionPoint] {
        guard from.isFinite, to.isFinite, from >= 0, to > from + 0.05, center.x.isFinite, center.y.isFinite else { throw ObjectTrackingError.unavailable }
        var checkpoint: ObjectTrackingCheckpoint?
        var positions: [MotionPoint] = []
        var reported = 0.0
        func report(_ time: Double) async {
            reported = max(reported, min(0.99, max(0, (time - from) / (to - from))))
            await progress(reported)
        }

        while true {
            try Task.checkCancellation()
            let start = checkpoint?.time ?? from
            let target = ObjectTrackingRecoveryPolicy.checkpointTarget(from: start, to: to)
            var completed: ObjectTrackingChunk?
            var failure: Error = ObjectTrackingError.readFailedAt(start)
            for attempt in 0..<2 {
                try Task.checkCancellation()
                guard workerGate.acquire() else { throw ObjectTrackingError.workerStopping }
                let job = MosaicChunkJob<ObjectTrackingChunk>(start: start)
                let prior = checkpoint
                let cpuVision = attempt == 1
                let worker = Task.detached(priority: .userInitiated) {
                    let outcome: Result<ObjectTrackingChunk, Error>
                    do {
                        outcome = .success(try readChunk(asset: asset, videoComposition: videoComposition,
                            from: start, target: target, to: to, center: center, boxSize: boxSize,
                            prior: prior, cpuVision: cpuVision, job: job))
                    } catch { outcome = .failure(error) }
                    workerGate.release()
                    job.finish(outcome)
                }
                do {
                    completed = try await withTaskCancellationHandler {
                        while true {
                            try Task.checkCancellation()
                            let (result, heartbeat, position) = job.snapshot()
                            if let result { return try result.get() }
                            if ProcessInfo.processInfo.systemUptime - heartbeat > ObjectTrackingRecoveryPolicy.stallSeconds {
                                throw ObjectTrackingError.stalledAt(position)
                            }
                            await report(position)
                            try await Task.sleep(for: .milliseconds(200))
                        }
                    } onCancel: {
                        job.cancel()
                        worker.cancel()
                    }
                } catch {
                    job.cancel(); worker.cancel()
                    try Task.checkCancellation()
                    if error is CancellationError { throw error }
                    failure = error
                    // 취소 전 워커가 살아 있으면 두 번째 AV/Vision 작업을 시작하지 않습니다.
                    for _ in 0..<12 where job.snapshot().0 == nil {
                        try await Task.sleep(for: .milliseconds(250))
                    }
                    guard job.snapshot().0 != nil else { throw failure }
                }
                if completed != nil { break }
            }
            guard let completed else { throw failure }
            try Task.checkCancellation()
            let last = positions.last?.time ?? -Double.infinity
            positions.append(contentsOf: completed.points.filter { $0.time > last + 0.000001 })
            if completed.finished {
                guard !positions.isEmpty, positions.last?.time == to else { throw ObjectTrackingError.readFailedAt(start) }
                await progress(1)
                return positions
            }
            guard let next = completed.checkpoint, next.time > start else { throw ObjectTrackingError.readFailedAt(start) }
            checkpoint = next
            await report(next.time)
        }
    }

    // 구간 단위 순차 합성 디코딩: 경계에서 짧은 손실이 이어지면 확인될 때까지 제한적으로 연장합니다.
    // 모자이크의 대체 경로와 같이 첫 실패 구간만 BGRA/CPU Vision·소프트웨어 CI로 다시 분석합니다.
    private static func readChunk(asset: AVAsset, videoComposition: AVVideoComposition,
                                  from: Double, target: Double, to: Double, center: CGPoint, boxSize: Double,
                                  prior: ObjectTrackingCheckpoint?, cpuVision: Bool,
                                  job: MosaicChunkJob<ObjectTrackingChunk>) throws -> ObjectTrackingChunk {
        guard let analysisComposition = videoComposition.mutableCopy() as? AVMutableVideoComposition else {
            throw ObjectTrackingError.unavailable
        }
        analysisComposition.frameDuration = CMTime(value: 1, timescale: ObjectTrackingRecoveryPolicy.frameRate)
        let tracks = asset.tracks(withMediaType: .video)
        guard !tracks.isEmpty else { throw ObjectTrackingError.unavailable }
        let reader = try AVAssetReader(asset: asset)
        // 사용자 합성기는 BGRA 계약 유지, 기본 합성만 YUV→BGRA 대체 경로.
        let pixelFormat = !cpuVision && analysisComposition.customVideoCompositorClass == nil
            ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: tracks,
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        output.videoComposition = analysisComposition
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ObjectTrackingError.unavailable }
        reader.add(output)
        let readEnd = min(to, target + ObjectTrackingRecoveryPolicy.maxRecoveryGap + ObjectTrackingRecoveryPolicy.maxDecodedGap)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 60000),
                                       end: CMTime(seconds: readEnd, preferredTimescale: 60000))
        try job.install(reader)
        defer { if reader.status == .reading { reader.cancelReading() } }
        guard reader.startReading() else { throw ObjectTrackingError.readFailedAt(from) }

        let region = normalizedRegion(center: center, boxSize: boxSize)
        let initial = CGRect(x: region.minX, y: 1 - region.maxY, width: region.width, height: region.height)
        let offset = CGPoint(x: center.x - region.midX, y: center.y - region.midY)
        let context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: cpuVision])
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var request: VNTrackObjectRequest?
        var sequence = VNSequenceRequestHandler()
        var initialTemplate = prior?.initialTemplate
        var recentTemplate = prior?.recentTemplate
        var previousScene = prior?.scene
        var lastDescriptor = prior?.frameDescriptor
        var lastBox = prior?.box ?? initial
        var lastDecoded = -Double.infinity
        var lastConfirmed = from
        var firstMissing: Double?
        var pendingRecovery: (box: CGRect, time: Double)?
        var lastGlobalSearch = -Double.infinity
        var result: [MotionPoint] = []

        func seed(_ box: CGRect, frame: CGImage, time: Double) throws {
            sequence = VNSequenceRequestHandler()
            let next = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: box))
            next.trackingLevel = .accurate
            next.usesCPUOnly = cpuVision
            try job.performVision([next], at: time) { try sequence.perform([next], on: frame) }
            if let observed = next.results?.first as? VNDetectedObjectObservation,
               observed.confidence >= 0.3, MosaicGeometry.valid(observed.boundingBox) != nil { next.inputObservation = observed }
            request = next
        }
        func point(_ box: CGRect, time: Double) -> MotionPoint {
            MotionPoint(time: time, x: min(1, max(0, box.midX + offset.x)),
                        y: min(1, max(0, 1 - box.midY + offset.y)), easing: "linear")
        }
        func process(_ sample: CMSampleBuffer, time: Double) throws {
            try job.check()
            guard let pixels = CMSampleBufferGetImageBuffer(sample) else { throw ObjectTrackingError.readFailedAt(time) }
            let image = CIImage(cvPixelBuffer: pixels)
            guard !image.extent.isEmpty,
                  let frame = context.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: colorSpace),
                  let patch = MosaicPatchFrame(frame) else { throw ObjectTrackingError.readFailedAt(time) }
            let scene = patch.descriptor(MosaicGeometry.unit)
            let cut = scene.flatMap { current in previousScene.map { current.distance(to: $0) > 0.26 } } ?? false
            previousScene = scene
            if result.isEmpty {
                guard time - from <= ObjectTrackingRecoveryPolicy.maxDecodedGap else { throw ObjectTrackingError.readFailedAt(from) }
                if let prior {
                    // 경계의 같은 실제 프레임을 읽고 외형을 검증한 뒤에만 이전 상자로 재시드.
                    guard ObjectTrackingRecoveryPolicy.isCheckpointFrame(time, expected: prior.time),
                          let descriptor = patch.descriptor(prior.box),
                          descriptor.distance(to: prior.frameDescriptor) < 0.20 else {
                        throw ObjectTrackingError.readFailedAt(prior.time)
                    }
                    lastDescriptor = descriptor
                    do { try seed(prior.box, frame: frame, time: time) }
                    catch { try job.check(); throw ObjectTrackingError.lostAt(time) }
                    result.append(point(prior.box, time: prior.time))
                } else {
                    initialTemplate = patch.descriptor(initial); recentTemplate = initialTemplate
                    lastDescriptor = initialTemplate
                    do { try seed(initial, frame: frame, time: time) }
                    catch { try job.check(); throw ObjectTrackingError.lostAt(time) }
                    result.append(MotionPoint(time: from, x: center.x, y: center.y, easing: "linear"))
                }
                lastConfirmed = time
                return
            }

            if cut { request = nil; pendingRecovery = nil }
            let referenceBox = pendingRecovery?.box ?? lastBox
            let referenceTime = pendingRecovery?.time ?? lastConfirmed
            if let active = request {
                do {
                    try job.performVision([active], at: time) { try sequence.perform([active], on: frame) }
                    if let observation = active.results?.first as? VNDetectedObjectObservation,
                       observation.confidence >= 0.50,
                       let box = MosaicGeometry.valid(observation.boundingBox),
                       ObjectTrackingRecoveryPolicy.plausible(box, from: referenceBox, elapsed: time - referenceTime),
                       let descriptor = patch.descriptor(box),
                       ((recentTemplate.map { $0.distance(to: descriptor) < 0.23 } ?? true) ||
                        initialTemplate.map { $0.distance(to: descriptor) < 0.27 } == true) {
                        // 재탐색은 다음 실제 프레임의 Vision 관측에서도 확인한 뒤에 기록합니다.
                        if let recovered = pendingRecovery {
                            guard ObjectTrackingRecoveryPolicy.canRecover(lastConfirmed: lastConfirmed, at: recovered.time),
                                  ObjectTrackingRecoveryPolicy.canRecover(lastConfirmed: lastConfirmed, at: time) else {
                                throw ObjectTrackingError.lostAt(firstMissing ?? time)
                            }
                            result.append(point(recovered.box, time: recovered.time))
                        }
                        result.append(point(box, time: time))
                        pendingRecovery = nil; firstMissing = nil
                        lastBox = box; lastConfirmed = time; lastDescriptor = descriptor
                        active.inputObservation = observation
                        if observation.confidence >= 0.75 && descriptor.textured { recentTemplate = descriptor }
                        return
                    }
                } catch {
                    try job.check()
                    if let failure = error as? ObjectTrackingError { throw failure }
                    // 일시적 Vision 오류도 재탐색 경로에서 확인합니다.
                }
            }
            request = nil; pendingRecovery = nil
            if firstMissing == nil { firstMissing = time }
            guard ObjectTrackingRecoveryPolicy.canRecover(lastConfirmed: lastConfirmed, at: time) else {
                throw ObjectTrackingError.lostAt(firstMissing ?? time)
            }
            var match: MosaicPatchMatch = .none
            if !cut, let recentTemplate {
                match = patch.reacquire(template: recentTemplate, last: lastBox,
                                        referenceSize: lastBox.size, global: false, excluding: [])
            }
            if case .none = match, let initialTemplate, time - lastGlobalSearch >= 0.20 {
                lastGlobalSearch = time
                match = patch.reacquire(template: initialTemplate, last: lastBox,
                                        referenceSize: initial.size, global: true, excluding: [])
            }
            if case .match(let candidate) = match, let box = MosaicGeometry.valid(candidate),
               ObjectTrackingRecoveryPolicy.plausible(box, from: lastBox, elapsed: time - lastConfirmed) {
                do {
                    try seed(box, frame: frame, time: time)
                    pendingRecovery = (box, time)
                } catch { try job.check(); request = nil }
            }
        }

        while true {
            try job.check()
            let hadFrame = try autoreleasepool { () throws -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return false }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard time.isFinite else { throw ObjectTrackingError.readFailedAt(max(from, lastDecoded)) }
                if time < from - 0.000001 || time >= readEnd { return true }
                if time <= lastDecoded + 0.000001 { return true }
                if lastDecoded.isFinite, time - lastDecoded > ObjectTrackingRecoveryPolicy.maxDecodedGap {
                    throw ObjectTrackingError.readFailedAt(lastDecoded)
                }
                try process(sample, time: time)
                lastDecoded = time
                job.heartbeat(time)
                return true
            }
            if !hadFrame { break }
            // 의도적인 구간 종료는 마지막 실제 관측만 넘기며 다음 구간에서 중복 키를 제거합니다.
            if target < to, to - lastDecoded > 0.000001, ObjectTrackingRecoveryPolicy.canCheckpoint(time: lastDecoded, target: target,
                lastConfirmed: lastConfirmed, hasMissing: firstMissing != nil, hasPending: pendingRecovery != nil),
               let descriptor = lastDescriptor {
                try job.check()
                return ObjectTrackingChunk(points: result,
                    checkpoint: ObjectTrackingCheckpoint(time: lastDecoded, box: lastBox,
                        initialTemplate: initialTemplate, recentTemplate: recentTemplate,
                        frameDescriptor: descriptor, scene: previousScene), finished: false)
            }
        }
        try job.check()
        guard reader.status == .completed else { throw ObjectTrackingError.readFailedAt(max(from, lastDecoded)) }
        guard readEnd == to, !result.isEmpty, lastDecoded.isFinite, to - lastDecoded <= ObjectTrackingRecoveryPolicy.maxDecodedGap else {
            throw ObjectTrackingError.readFailedAt(max(from, lastDecoded))
        }
        guard firstMissing == nil, pendingRecovery == nil,
              ObjectTrackingRecoveryPolicy.complete(lastDecoded: lastDecoded, lastConfirmed: lastConfirmed, until: to) else {
            throw ObjectTrackingError.lostAt(firstMissing ?? lastConfirmed)
        }
        // 마지막 실제 관측에서 표시 종료까지는 같은 위치를 유지해 외부 수동 키의 영향을 막습니다.
        if var last = result.last, last.time < to {
            last.time = to
            result.append(last)
        }
        return ObjectTrackingChunk(points: result, checkpoint: nil, finished: true)
    }
}

enum AudioPitchError: LocalizedError {
    case unsupported, rendering, changed
    var errorDescription: String? {
        switch self {
        case .unsupported: return AppString.thisAudioFileDoesNotSupportVoiceEffects.localized
        case .rendering: return AppString.couldNotCreateTheModifiedAudioFile.localized
        case .changed: return AppString.audioChangedModifiedResultWasNotApplied.localized
        }
    }
}

enum AudioPitchRenderer {
    static func render(source: URL, destination: URL, semitones: Double, noiseReduction: Double,
                       progress: (Double) -> Void = { _ in }) throws {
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
            try Task.checkCancellation()
            progress(min(1, max(0, Double(engine.manualRenderingSampleTime) / Double(input.length))))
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

enum SpeechRatePolicy {
    static func utteranceRate(_ multiplier: Double) -> Float {
        let safe = multiplier.isFinite ? min(1.5, max(0.5, multiplier)) : 1
        return min(AVSpeechUtteranceMaximumSpeechRate,
                   max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * Float(safe)))
    }
}

final class SpeechFileWriter {
    private let synthesizer = AVSpeechSynthesizer()
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var finished = false

    func render(text: String, voiceIdentifier: String, destination: URL, rateMultiplier: Double = 1) async throws {
        guard let voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier) else { throw CaptionRecognitionError.voiceUnavailable }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = SpeechRatePolicy.utteranceRate(rateMultiplier)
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

// RNNoise v0.1.1 runs its bundled trained RNN locally at 48 kHz.
// One frame of overlap-add latency is removed; the last frame is flushed.
actor NeuralSpeechRenderer {
    static let shared = NeuralSpeechRenderer()

    private func decodeSource(_ source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw AudioPitchError.unsupported
        }
        let range = try await track.load(.timeRange)
        let end = range.end.seconds
        guard end.isFinite, end > 0 else { throw AudioPitchError.unsupported }
        let reader = try AVAssetReader(asset: asset)
        let input = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false])
        input.alwaysCopiesSampleData = false
        guard reader.canAdd(input) else { throw AudioPitchError.unsupported }
        reader.add(input)
        guard reader.startReading() else { throw reader.error ?? AudioPitchError.rendering }
        defer { reader.cancelReading() }
        var file: ExtAudioFileRef?
        defer { if let file { ExtAudioFileDispose(file) } }
        var format: AVAudioFormat?
        var written: Int64 = 0
        var target: Int64 = 0
        func writeSilence(_ frames: Int64) throws {
            guard let file, let format else { throw AudioPitchError.rendering }
            var remaining = frames
            while remaining > 0 {
                try Task.checkCancellation()
                let count = AVAudioFrameCount(min(4096, remaining))
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
                      let data = buffer.floatChannelData else { throw AudioPitchError.rendering }
                buffer.frameLength = count
                for ch in 0..<Int(format.channelCount) {
                    for i in 0..<Int(count) { data[ch][i] = 0 }
                }
                let status = ExtAudioFileWrite(file, buffer.frameLength, buffer.audioBufferList)
                guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
                written += Int64(count); remaining -= Int64(count)
            }
        }
        while let sample = input.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let description = CMSampleBufferGetFormatDescription(sample),
                  let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  stream.mSampleRate.isFinite, stream.mSampleRate > 0,
                  (1...8).contains(stream.mChannelsPerFrame),
                  let block = CMSampleBufferGetDataBuffer(sample) else { throw AudioPitchError.unsupported }
            let rate = stream.mSampleRate, channels = Int(stream.mChannelsPerFrame)
            if format == nil {
                guard end * rate < Double(Int64.max / 64),
                      let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                             channels: stream.mChannelsPerFrame, interleaved: false) else {
                    throw AudioPitchError.unsupported
                }
                target = Int64((end * rate).rounded())
                let required = target * Int64(channels) * 4
                try VideoExporter.checkAvailableSpace(destination.deletingLastPathComponent(), minimum: required + 64 * 1024 * 1024)
                format = pcm
                // CAF는 Core Audio의 생성/닫기 계약을 사용합니다. 빈 파일을 먼저
                // 만들거나 AVAudioFile이 존재하지 않는 파일을 제거하게 하지 않습니다.
                guard let disk = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                    channels: stream.mChannelsPerFrame, interleaved: true) else { throw AudioPitchError.unsupported }
                var created: ExtAudioFileRef?
                var diskASBD = disk.streamDescription.pointee
                let createStatus = ExtAudioFileCreateWithURL(destination as CFURL, kAudioFileCAFType,
                    &diskASBD, nil, AudioFileFlags.eraseFile.rawValue, &created)
                guard createStatus == noErr, let created else {
                    throw NSError(domain: NSOSStatusErrorDomain, code: Int(createStatus))
                }
                file = created
                var clientASBD = pcm.streamDescription.pointee
                let clientStatus = ExtAudioFileSetProperty(created, kExtAudioFileProperty_ClientDataFormat,
                    UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &clientASBD)
                guard clientStatus == noErr else {
                    throw NSError(domain: NSOSStatusErrorDomain, code: Int(clientStatus))
                }
            }
            guard let file, let format, abs(format.sampleRate - rate) < 0.01,
                  Int(format.channelCount) == channels else { throw AudioPitchError.unsupported }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds * rate
            guard pts.isFinite, abs(pts) < Double(Int64.max / 64) else { throw AudioPitchError.rendering }
            let position = Int64(pts.rounded())
            if position > written { try writeSilence(min(target - written, position - written)) }
            if written >= target { break }
            let frames = CMSampleBufferGetNumSamples(sample)
            guard frames > 0, frames <= 1_048_576, frames <= Int.max / (channels * 4) else { throw AudioPitchError.rendering }
            let skip = Int(min(Int64(frames), max(0, written - position)))
            let count = Int(min(Int64(frames - skip), target - written))
            if count <= 0 { continue }
            var bytes = [Float](repeating: 0, count: count * channels)
            let status = bytes.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: skip * channels * 4, dataLength: raw.count,
                                           destination: raw.baseAddress!)
            }
            guard status == noErr,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                  let data = buffer.floatChannelData else { throw AudioPitchError.rendering }
            buffer.frameLength = AVAudioFrameCount(count)
            for ch in 0..<channels {
                for i in 0..<count { let value = bytes[i * channels + ch]; data[ch][i] = value.isFinite ? value : 0 }
            }
            let writeStatus = ExtAudioFileWrite(file, buffer.frameLength, buffer.audioBufferList)
            guard writeStatus == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(writeStatus)) }
            written += Int64(count)
        }
        try Task.checkCancellation()
        guard file != nil, written > 0, reader.status == .completed || written >= target else {
            throw reader.error ?? AudioPitchError.rendering
        }
        if written < target { try writeSilence(target - written) }
        if let open = file {
            file = nil
            let closeStatus = ExtAudioFileDispose(open)
            guard closeStatus == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(closeStatus)) }
        }
    }

    // 파일 출력은 실제 PCM 포맷의 Core Audio writer로 닫은 뒤에만 게시합니다.
    // destination은 호출자가 새로 예약한 경로이며 원본/기존 파일을 덮어쓰지 않습니다.
    private final class CAFWriter {
        private var file: ExtAudioFileRef?
        init(url: URL, format: AVAudioFormat) throws {
            guard let disk = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                           sampleRate: format.sampleRate, channels: format.channelCount,
                                           interleaved: true) else { throw AudioPitchError.unsupported }
            var diskASBD = disk.streamDescription.pointee
            var clientASBD = format.streamDescription.pointee
            var created: ExtAudioFileRef?
            let status = ExtAudioFileCreateWithURL(url as CFURL, kAudioFileCAFType, &diskASBD,
                                                   nil, 0, &created)
            guard status == noErr, let created else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
            }
            let client = ExtAudioFileSetProperty(created, kExtAudioFileProperty_ClientDataFormat,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &clientASBD)
            guard client == noErr else {
                ExtAudioFileDispose(created)
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(client))
            }
            file = created
        }
        func write(_ buffer: AVAudioPCMBuffer) throws {
            guard let file, buffer.frameLength > 0 else { throw AudioPitchError.rendering }
            let status = ExtAudioFileWrite(file, buffer.frameLength, buffer.audioBufferList)
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
        func close() throws {
            guard let open = file else { return }
            file = nil
            let status = ExtAudioFileDispose(open)
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
        deinit { if let file { ExtAudioFileDispose(file) } }
    }

    func render(source: URL, destination: URL, residual: Bool,
                progress: @Sendable (Double) async -> Void) async throws {
        try Task.checkCancellation()
        let manager = FileManager.default
        guard source.standardizedFileURL != destination.standardizedFileURL,
              !manager.fileExists(atPath: destination.path) else { throw AudioPitchError.rendering }
        let work = destination.deletingLastPathComponent().appendingPathComponent("rnnoise_\(UUID())", isDirectory: true)
        try manager.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: work) }
        let temporary = work.appendingPathComponent("input.caf")
        let decoded = work.appendingPathComponent("decode.caf")
        let staged = work.appendingPathComponent("output.caf")
        var stage = "source"
        do {
            let input: AVAudioFile
            // PCM 전용 컨테이너는 AVAsset의 비디오/트랙 메타데이터 조회 없이 실제 파일로 읽습니다.
            // MOV/MP4 등은 기존 PTS/무음 보정 디코더를 반드시 통과합니다.
            let pcmExtensions = ["caf", "wav", "wave", "aif", "aiff", "aifc", "flac"]
            if pcmExtensions.contains(source.pathExtension.lowercased()),
               let direct = try? AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false),
               direct.length > 0 {
                input = direct
            } else {
                stage = "decode"
                let asset = AVURLAsset(url: source)
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw AudioPitchError.unsupported }
                let trackRange = try await track.load(.timeRange)
                let hasVideo = !(try await asset.loadTracks(withMediaType: .video)).isEmpty
                if !hasVideo, abs(trackRange.start.seconds) < 0.000001,
                   let direct = try? AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false),
                   direct.length > 0 {
                    input = direct
                } else {
                    try await decodeSource(source, to: decoded)
                    input = try AVAudioFile(forReading: decoded, commonFormat: .pcmFormatFloat32, interleaved: false)
                }
            }
            stage = "format"
            let inputFormat = input.processingFormat
            let inputLength = input.length
            guard inputLength > 0, inputFormat.sampleRate.isFinite, inputFormat.sampleRate > 0,
                  (1...8).contains(inputFormat.channelCount),
                  let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                             channels: inputFormat.channelCount, interleaved: false) else {
                throw AudioPitchError.unsupported
            }
            let expectedFrames = Double(inputLength) * format.sampleRate / inputFormat.sampleRate
            guard expectedFrames.isFinite, expectedFrames >= 1,
                  expectedFrames < Double(Int64.max / 64) else { throw AudioPitchError.unsupported }
            let expectedCount = AVAudioFramePosition(expectedFrames.rounded())
            let bytes = expectedCount * Int64(format.channelCount) * 4
            try VideoExporter.checkAvailableSpace(work, minimum: bytes * (inputFormat.sampleRate == format.sampleRate ? 1 : 2) + 64 * 1024 * 1024)

            let normalized: AVAudioFile
            if inputFormat.sampleRate == format.sampleRate {
                normalized = input
            } else {
                stage = "resample"
                guard let converter = AVAudioConverter(from: inputFormat, to: format),
                      let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
                    throw AudioPitchError.rendering
                }
                let output = try CAFWriter(url: temporary, format: format)
                var readError: Error?
                var end = false
                var idle = 0
                var written: AVAudioFramePosition = 0
                while true {
                    try Task.checkCancellation()
                    converted.frameLength = 0
                    var conversionError: NSError?
                    let status = converter.convert(to: converted, error: &conversionError) { packets, state in
                        // AVAudioFile은 EOF에 다시 read하면 nilError를 던질 수 있습니다.
                        // 실제 남은 프레임만 요청하고 EOF는 converter에 명시합니다.
                        let remaining = max(0, inputLength - input.framePosition)
                        if end || remaining == 0 { end = true; state.pointee = .endOfStream; return nil }
                        guard packets > 0 else { state.pointee = .noDataNow; return nil }
                        let count = AVAudioFrameCount(min(Int64(packets), remaining, 65_536))
                        guard let data = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: count) else {
                            readError = AudioPitchError.rendering; state.pointee = .endOfStream; return nil
                        }
                        do {
                            try input.read(into: data, frameCount: count)
                            guard data.frameLength > 0 else {
                                readError = AudioPitchError.rendering
                                state.pointee = .endOfStream; return nil
                            }
                            state.pointee = .haveData; return data
                        } catch {
                            readError = error; state.pointee = .endOfStream; return nil
                        }
                    }
                    if let readError { throw readError }
                    if let conversionError { throw conversionError }
                    if status == .error { throw AudioPitchError.rendering }
                    if converted.frameLength > 0 {
                        let kept = min(Int64(converted.frameLength), max(0, expectedCount - written))
                        if kept > 0 {
                            converted.frameLength = AVAudioFrameCount(kept)
                            try output.write(converted); written += kept
                        }
                        idle = 0
                    } else { idle += 1 }
                    if status == .endOfStream { break }
                    guard idle < 20 else { throw AudioPitchError.rendering }
                }
                // 프레임 반올림의 1샘플 차이만 허용합니다. 실제 입력 손실은 성공으로 저장하지 않습니다.
                guard abs(written-expectedCount) <= 1 else { throw AudioPitchError.rendering }
                if written < expectedCount {
                    guard let channelData = converted.floatChannelData else { throw AudioPitchError.rendering }
                    converted.frameLength = 1
                    for channel in 0..<Int(format.channelCount) { channelData[channel][0] = 0 }
                    try output.write(converted)
                }
                try output.close()
                normalized = try AVAudioFile(forReading: temporary, commonFormat: .pcmFormatFloat32, interleaved: false)
                guard normalized.length == expectedCount else { throw AudioPitchError.rendering }
            }
            stage = "inference"
            try await process(normalized, format: normalized.processingFormat, destination: staged, residual: residual) {
                await progress(min(0.99, $0 * 0.99))
            }
            try Task.checkCancellation()
            stage = "verify"
            // 명시적으로 닫힌 파일을 재조회하고, 크기·채널·길이가 맞을 때만 완성본 이동.
            do {
                let verified = try AVAudioFile(forReading: staged)
                guard verified.length == expectedCount,
                      verified.processingFormat.sampleRate == 48_000,
                      verified.processingFormat.channelCount == format.channelCount else { throw AudioPitchError.rendering }
            }
            guard !manager.fileExists(atPath: destination.path) else { throw AudioPitchError.rendering }
            try manager.moveItem(at: staged, to: destination)
            await progress(1)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let underlying = error as NSError
            // 오류의 실제 단계/도메인/코드 유지; 실패를 성공이나 무음 파일로 대체하지 않습니다.
            print("RNNoise \(stage): \(underlying.domain) (\(underlying.code)): \(underlying)") // l10n-ignore: 내부 개발 로그
            throw error
        }
    }

    private func process(_ input: AVAudioFile, format: AVAudioFormat, destination: URL, residual: Bool,
                         progress: @Sendable (Double) async -> Void) async throws {
        let frameSize = Int(rnnoise_get_frame_size())
        let channels = Int(format.channelCount)
        guard frameSize == 480, input.length > 0,
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameSize)),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameSize))
        else { throw AudioPitchError.rendering }
        var states: [OpaquePointer] = []
        defer { for state in states { rnnoise_destroy(state) } }
        for _ in 0..<channels {
            guard let state = rnnoise_create(nil) else { throw AudioPitchError.rendering }
            states.append(state)
        }
        let output = try CAFWriter(url: destination, format: format)
        let inputLength = input.length
        var previous = Array(repeating: [Float](repeating: 0, count: frameSize), count: channels)
        var previousCount = 0
        var written: AVAudioFramePosition = 0
        while written < inputLength {
            try Task.checkCancellation()
            inputBuffer.frameLength = 0
            let remaining = max(0, inputLength - input.framePosition)
            if remaining > 0 {
                try input.read(into: inputBuffer, frameCount: AVAudioFrameCount(min(AVAudioFramePosition(frameSize), remaining)))
            }
            let count = Int(inputBuffer.frameLength)
            guard remaining == 0 || count > 0 else { throw AudioPitchError.rendering }
            guard let source = inputBuffer.floatChannelData, let destination = outputBuffer.floatChannelData else {
                throw AudioPitchError.rendering
            }
            outputBuffer.frameLength = AVAudioFrameCount(previousCount)
            for channel in 0..<channels {
                var scaled = [Float](repeating: 0, count: frameSize)
                var filtered = scaled
                for index in 0..<count {
                    let value = source[channel][index]
                    scaled[index] = value.isFinite ? max(-1, min(1, value)) * 32768 : 0
                }
                _ = filtered.withUnsafeMutableBufferPointer { destination in
                    scaled.withUnsafeBufferPointer { source in
                        rnnoise_process_frame(states[channel], destination.baseAddress!, source.baseAddress!)
                    }
                }
                for index in 0..<previousCount {
                    let speech = filtered[index] / 32768
                    let value = residual ? previous[channel][index] - speech : speech
                    destination[channel][index] = value.isFinite ? max(-1, min(1, value)) : 0
                }
                for index in 0..<count { previous[channel][index] = source[channel][index] }
            }
            if previousCount > 0 {
                try output.write(outputBuffer)
                written += AVAudioFramePosition(previousCount)
            }
            previousCount = count
            if (written > 0 && written % 48000 < 480) || written == inputLength {
                await progress(Double(written) / Double(inputLength))
            }
            if count == 0 && previousCount == 0 && written < inputLength { throw AudioPitchError.rendering }
        }
        try output.close()
        guard written == inputLength else { throw AudioPitchError.rendering }
    }
}
