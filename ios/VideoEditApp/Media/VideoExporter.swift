import AVFoundation
import CoreVideo
import Photos
import UIKit
import Darwin
import VideoToolbox
import AudioToolbox

// 실제 기기 측정값. 최대 메모리는 주기적으로 관측된 프로세스 footprint이며
// 시스템 전체/GPU 전용 메모리나 이론 피크로 해석하지 않습니다.
struct ExportBenchmark: Equatable {
    var preparationSeconds = 0.0
    var encodingSeconds = 0.0
    var validationSeconds = 0.0
    var peakSampledMemory: Int64 = 0
    var highestThermalState = 0
    var renderRequests = 0
    var meanRenderSeconds = 0.0
    var longestRenderSeconds = 0.0
    var p50RenderMS = 0.0, p95RenderMS = 0.0
    var width = 0, height = 0
    var actualFPS = 0.0, duration = 0.0
    var bytes: Int64 = 0
    var videoFormat = ""
    var videoBitrateMbps = 0.0
    var targetVideoBitrateMbps = 0.0
    var sourceBytes: Int64? = nil
    var expectedBytes: Int64? = nil
    var sourceTransfer: ExportSourceTransfer = .none
    var reusedVideoSamples = false
    var inputWaitSeconds = 0.0
    var targetSizeExceeded = false

    mutating func observe(memory: Int64?, thermalState: Int) {
        if let memory { peakSampledMemory = max(peakSampledMemory, memory) }
        highestThermalState = max(highestThermalState, thermalState)
    }

    var memoryLabel: String {
        peakSampledMemory > 0 ? FrameLocalization.byteCount(peakSampledMemory, style: .memory) : AppString.unavailable.localized
    }
    // 출시 화면의 실제 결과와 개발 계측 정보를 분리한다.
    var resultSummary: String {
        let output = FrameLocalization.byteCount(bytes, style: .file)
        return [
            AppString.resultValueValueValueFpsValueSValue.format(String(width), String(height), actualFPS, duration, output),
            videoFormat + " · " + String(format: "%.2f", videoBitrateMbps) + " Mbps"
        ].joined(separator: "\n")
    }

    var diagnosticsSummary: String {
        let thermal = FrameLocalization.text([AppString.normal_35688a.rawValue,AppString.caution.rawValue,AppString.high.rawValue,AppString.critical.rawValue][min(3, max(0, highestThermalState))])
        let speed = encodingSeconds > 0 ? duration / encodingSeconds : 0
        let route = sourceTransfer == .copyMP4 ? AppString.copyOriginalNoReEncoding.localized :
            (sourceTransfer == .remuxMP4 ? AppString.keepSourceStreamsNoReEncoding.localized : AppString.encodingAtTargetBitrate.localized)
        let render = renderRequests > 0 ? AppString.valueCompositionRequestsMeanValueMsP50ValueMsP95ValueMsMaxValueMs.format( renderRequests, meanRenderSeconds*1000, p50RenderMS, p95RenderMS, longestRenderSeconds*1000) : AppString.systemCompositionNoCustomRequests.localized
        return [
            reusedVideoSamples ? AppString.reuseVideoMixAudio.localized : route,
            AppString.encoderInputWait.format(inputWaitSeconds),
            AppString.targetVideoBitrate.localized + " " + String(format: "%.2f", targetVideoBitrateMbps) + " Mbps",
            AppString.preparationValueSEncodingWaitValueSValidationValueS.format( preparationSeconds, encodingSeconds, validationSeconds),
            AppString.encodingSpeedValueRealTimePeakObservedMemoryValueHighestTher_25ce0d.format( speed, memoryLabel, thermal),
            render
        ].joined(separator: "\n")
    }

    var summary: String { [resultSummary, diagnosticsSummary].joined(separator: "\n") }

    static func currentMemory() -> Int64? {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS, info.phys_footprint <= UInt64(Int64.max) else { return nil }
        return Int64(info.phys_footprint)
    }
}

// 실제 작업 상태와 인코더의 진행률을 분리합니다. 준비/검증을 가짜 퍼센트로 표시하지 않습니다.
enum ExportStage: Equatable {
    case preparing(String)
    case waiting
    case encoding
    case validating
    case cancelling
    case finished

    var title: String {
        switch self {
        case .preparing(let detail): return FrameLocalization.text(detail)
        case .waiting: return AppString.preparingEncoder.localized
        case .encoding: return AppString.exportingVideo.localized
        case .validating: return AppString.validatingOutput.localized
        case .cancelling: return AppString.cancellingAndCleaningUp.localized
        case .finished: return AppString.exportComplete.localized
        }
    }
}

// 0%의 정수 반올림과 실제 무진행을 구별합니다. 장시간 대기는 실패로 단정하지 않습니다.
struct ExportActivity: Equatable {
    private(set) var progress: Double = 0
    private(set) var bytes: Int64 = 0
    private(set) var renderedRequests = 0
    private(set) var lastActivity: TimeInterval
    init(now: TimeInterval) { lastActivity = now }

    mutating func observe(progress value: Double, bytes newBytes: Int64, renderedRequests: Int = 0, now: TimeInterval) {
        let next = value.isFinite ? min(1, max(0, value)) : progress
        if next > progress || newBytes > bytes || renderedRequests > self.renderedRequests { lastActivity = now }
        progress = max(progress, next)
        bytes = max(bytes, newBytes)
        self.renderedRequests = max(self.renderedRequests, renderedRequests)
    }

    func isWaiting(now: TimeInterval, threshold: TimeInterval = 90) -> Bool {
        now - lastActivity >= threshold
    }

    var percent: String {
        if progress >= 1 { return "100%" }
        if progress > 0 && progress < 0.001 { return AppString.lessThan01.localized }
        return String(format: "%.1f%%", floor(min(progress, 0.999) * 1000) / 10)
    }
}

// AVAssetExportSession은 Sendable이 아니므로 취소 핸들러에 세션을 직접 전달하지 않습니다.
// 시작/종료/취소를 같은 MainActor에서 직렬화합니다. SDK의 레거시 export API(iOS 17 포함)
// 자체는 비동기로 인코딩하며 메인 스레드에서 파일 인코딩을 수행하지 않습니다.
@MainActor
final class MainActorAssetExportOperation {
    private let beginExport: (@escaping @Sendable () -> Void) -> Void
    private let cancelExport: () -> Void
    private var running = false

    convenience init(_ exporter: AVAssetExportSession) {
        self.init(begin: { completion in exporter.exportAsynchronously(completionHandler: completion) },
                  cancel: { exporter.cancelExport() })
    }

    // 완료 및 취소 순서를 실제 인코더와 독립적으로 회귀 검증할 수 있습니다.
    init(begin: @escaping (@escaping @Sendable () -> Void) -> Void,
         cancel: @escaping () -> Void) {
        beginExport = begin
        cancelExport = cancel
    }

    func run() async throws {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            running = true
            defer { running = false }
            // 시작을 동기 등록한 뒤에만 actor를 양보합니다. 시작 전 취소 경쟁을 방지합니다.
            await withCheckedContinuation { (completion: CheckedContinuation<Void, Never>) in
                beginExport { completion.resume() }
            }
            try Task.checkCancellation()
        } onCancel: {
            // @Sendable 핸들러는 Sendable인 actor-isolated 객체만 캡처합니다.
            Task { @MainActor in self.cancelIfRunning() }
        }
    }

    private func cancelIfRunning() {
        guard running else { return }
        cancelExport()
    }
}

@MainActor
final class VideoExporter: ObservableObject {
    @Published private(set) var progress: Double = 0
    @Published private(set) var isExporting = false
    @Published private(set) var stage: ExportStage = .preparing(AppString.checkingMedia.rawValue)
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var writtenBytes: Int64 = 0
    @Published private(set) var composedRequests = 0
    @Published private(set) var composedTime: Double = 0
    @Published private(set) var waitingForProgress = false
    @Published private(set) var estimatedBytes: Int64?
    @Published private(set) var storageWarning: String?
    @Published private(set) var thermalWarning: String?
    @Published private(set) var benchmark = ExportBenchmark()

    private var session: AVAssetExportSession?
    private var advancedEncodingTask: Task<Void, Error>?
    private var cancellationRequested = false
    private var backgroundExpired = false
    private var diskExhausted = false
    private var preparationTask: Task<CompositionResult, Error>?
    private var analysisTask: Task<ExportSourceAnalysis, Error>?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var exportID = UUID()
    private let reserve: Int64 = 128 * 1024 * 1024

    var progressLabel: String {
        var activity = ExportActivity(now: 0)
        activity.observe(progress: progress, bytes: writtenBytes, now: 0)
        return activity.percent
    }

    func cancel() {
        guard isExporting else { return }
        cancellationRequested = true
        stage = .cancelling
        preparationTask?.cancel(); analysisTask?.cancel()
        session?.cancelExport()
        advancedEncodingTask?.cancel()
    }

    private func endBackgroundTask() {
        #if !targetEnvironment(macCatalyst)
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        #endif
    }

    private func checkCancellation() throws {
        if backgroundExpired { throw ExportError.backgroundInterrupted }
        if diskExhausted { throw ExportError.insufficientDiskSpace }
        if cancellationRequested { throw CancellationError() }
        try Task.checkCancellation()
    }

    func export(project: EditProject, library: ProjectLibrary, quality: ExportQuality?, frameRate: Int = 30, settings: ExportVideoSettings = ExportVideoSettings(), sourceAnalysis: ExportSourceAnalysis? = nil, sharedSources: CompositionBuilder.SourceCache? = nil) async throws -> URL {
        try Task.checkCancellation()
        guard !isExporting else { throw ExportError.exportFailed }
        guard settings.isValid else { throw ExportError.unsupportedVideoSettings }
        guard [0, 24, 25, 30, 50, 60].contains(frameRate) else { throw ExportError.unsupportedFrameRate }
        cancellationRequested = false; backgroundExpired = false; diskExhausted = false
        isExporting = true; stage = .preparing(AppString.checkingMedia.rawValue); progress = 0
        elapsed = 0; writtenBytes = 0; composedRequests = 0; composedTime = 0; waitingForProgress = false
        benchmark = ExportBenchmark()
        exportID = UUID()
        let currentID = exportID
        let telemetry = ExportRenderTelemetry()
        estimatedBytes = nil; storageWarning = nil; thermalWarning = nil
        let start = ProcessInfo.processInfo.systemUptime
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FRAME-Exports-v2", isDirectory: true)
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        // 이전 비정상 종료 파일만 정리. 다른 임시 파일, 원본 및 프로젝트는 건드리지 않습니다.
        Self.removeAbandonedExports(in: directory)
        let backgroundWork = FrameContinuedWork(title: AppString.exportVideo.localized, gpu: true,
            progress: { [weak self] in self?.progress }, cancel: { [weak self] in
                guard let self, self.isExporting, self.exportID == currentID else { return }
                self.backgroundExpired = true
                self.cancel()
            })
        #if !targetEnvironment(macCatalyst)
        let wasIdleDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        if !backgroundWork.isProtected {
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "FRAME export cleanup") { [weak self] in // l10n-ignore: 내보내기 백그라운드 작업 식별자
            Task { @MainActor in
                guard let self, self.isExporting, self.exportID == currentID else { return }
                self.backgroundExpired = true
                self.cancel()
                self.endBackgroundTask()
            }
        }
        }
        #endif
        var output: URL?
        var succeeded = false
        var activity = ExportActivity(now: start)
        var nextDiskCheck = start
        #if FRAME_DEBUG_DIAGNOSTICS
        var nextMemoryCheck = start
        #endif
        var lastStage = stage
        // 합성 준비를 포함하여 시간과 실제 인코더/파일 상태를 갱신합니다.
        let polling = Task { @MainActor in
            while !Task.isCancelled {
                let now = ProcessInfo.processInfo.systemUptime
                elapsed = max(0, now - start)
                let bytes: Int64 = output.flatMap { url in
                    (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
                } ?? 0
                writtenBytes = max(writtenBytes, bytes)
                if !cancellationRequested, let exporter = session {
                    switch exporter.status {
                    case .exporting:
                        if stage != .validating { stage = .encoding }
                        let raw = Double(exporter.progress)
                        if raw.isFinite { progress = max(progress, min(0.999, raw)) }
                    case .waiting, .unknown:
                        if stage != .validating { stage = .waiting }
                    default: break
                    }
                }
                if stage != lastStage {
                    activity = ExportActivity(now: now)
                    lastStage = stage
                }
                let render = telemetry.snapshot()
                composedRequests = render.count; composedTime = render.time
                #if FRAME_DEBUG_DIAGNOSTICS
                if now >= nextMemoryCheck {
                    nextMemoryCheck = now + 2
                    benchmark.observe(memory: ExportBenchmark.currentMemory(), thermalState: ProcessInfo.processInfo.thermalState.rawValue)
                }
                #endif
                activity.observe(progress: progress, bytes: bytes, renderedRequests: render.count, now: now)
                waitingForProgress = !cancellationRequested && stage != .validating &&
                    activity.isWaiting(now: now)
                switch ProcessInfo.processInfo.thermalState {
                case .serious, .critical: thermalWarning = AppString.theDeviceIsHotProcessingMaySlowDown.rawValue
                default: thermalWarning = nil
                }
                if now >= nextDiskCheck, !cancellationRequested {
                    nextDiskCheck = now + 5
                    if let capacity = Self.availableSpace(directory), capacity < reserve {
                        diskExhausted = true
                        cancel()
                    }
                }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { break }
            }
        }
        defer {
            if succeeded { backgroundWork.succeed() }
            backgroundWork.finish()
            polling.cancel()
            preparationTask?.cancel(); preparationTask = nil
            analysisTask?.cancel(); analysisTask = nil
            if !succeeded, let output { try? manager.removeItem(at: output) }
            endBackgroundTask()
            #if !targetEnvironment(macCatalyst)
            UIApplication.shared.isIdleTimerDisabled = wasIdleDisabled
            #endif
            advancedEncodingTask?.cancel(); advancedEncodingTask = nil
            isExporting = false; session = nil
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.checkAvailableSpace(directory, minimum: reserve)
        // 사용자에게 표시한 source-aware 계획과 실제 인코더에 동일한 크기/프레임/bitrate를 전달.
        let analysis: ExportSourceAnalysis
        let currentSource = project.clips.first.map { library.mediaURL(for: $0, projectID: project.id) }
        if let sourceAnalysis, sourceAnalysis.projectID == project.id,
           sourceAnalysis.originalURL == nil || sourceAnalysis.originalURL == currentSource,
           sourceAnalysis.reusableVideoURL == nil || sourceAnalysis.reusableVideoURL == currentSource,
           sourceAnalysis.originalURL == nil || ExportSourceAnalyzer.isUnedited(project),
           sourceAnalysis.reusableVideoURL == nil || ExportSourceAnalyzer.hasUneditedVideo(project) {
            analysis = sourceAnalysis
        } else {
            let task = Task { @MainActor in try await ExportSourceAnalyzer.analyze(project: project, library: library) }
            analysisTask = task
            do {
                analysis = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            } catch { try checkCancellation(); throw error }
            analysisTask = nil
        }
        try checkCancellation()
        var plan = try ExportPlan.make(analysis: analysis, canvas: project.canvas, quality: quality, frameRate: frameRate, settings: settings)
        estimatedBytes = plan.estimatedBytes
        if plan.estimatedBytes > max(0, (Self.availableSpace(directory) ?? Int64.max) - reserve) {
            storageWarning = AppString.storageMayBeInsufficientActualFileSizeDependsOnTheVideoContent.rawValue
        }
        let safeName = project.name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = directory.appendingPathComponent("\(String(safeName.prefix(80)).isEmpty ? "FRAME" : String(safeName.prefix(80)))-\(UUID().uuidString).mp4")
        output = destination
        let encodingStart: TimeInterval
        var expectsAudio = analysis.hasAudio

        if let source = plan.sourceURL, plan.transfer != .none {
            benchmark.preparationSeconds = ProcessInfo.processInfo.systemUptime - start
            encodingStart = ProcessInfo.processInfo.systemUptime
            let (minimum, overflow) = plan.estimatedBytes.addingReportingOverflow(reserve)
            guard !overflow else { throw ExportError.unsupportedVideoSettings }
            try Self.checkAvailableSpace(directory, minimum: minimum)
            stage = .encoding
            if plan.transfer == .copyMP4 {
                let reportProgress: @Sendable (Double) -> Void = { [weak self] value in
                        Task { @MainActor [weak self] in
                            guard let self, self.isExporting, self.exportID == currentID, !self.cancellationRequested,
                                  self.stage == .encoding else { return }
                            self.progress = max(self.progress, min(0.999, value))
                        }
                }
                let task = Task.detached(priority: .userInitiated) {
                    try ExportSourceAnalyzer.copyOriginal(source, to: destination, progress: reportProgress)
                }
                advancedEncodingTask = task
                do { try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() }) }
                catch { try checkCancellation(); throw error }
                advancedEncodingTask = nil
            } else {
                guard let passthrough = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetPassthrough),
                      passthrough.supportedFileTypes.contains(.mp4) else { throw ExportError.unsupportedVideoSettings }
                passthrough.outputURL = destination
                passthrough.outputFileType = .mp4
                passthrough.shouldOptimizeForNetworkUse = false
                session = passthrough
                do { try await MainActorAssetExportOperation(passthrough).run() }
                catch { try checkCancellation(); throw error }
                guard passthrough.status == .completed else { throw passthrough.error ?? ExportError.exportFailed }
            }
            try checkCancellation()
        } else {
            let initialPlan = plan
            let builder = Task { @MainActor in
                try await CompositionBuilder.make(project: project, library: library, quality: quality ?? .p1080,
                    includeOverlays: true, frameRate: frameRate, preparationProgress: { [weak self] message in
                        guard let self, !self.cancellationRequested else { return }
                        self.stage = .preparing(message)
                    }, exportTelemetry: telemetry, exportColor: settings.color, outputPlan: initialPlan, sharedSources: sharedSources)
            }
            preparationTask = builder
            let result: CompositionResult
            do {
                result = try await withTaskCancellationHandler(operation: { try await builder.value }, onCancel: { builder.cancel() })
            } catch { try checkCancellation(); throw error }
            preparationTask = nil
            try checkCancellation()
            benchmark.preparationSeconds = ProcessInfo.processInfo.systemUptime - start
            encodingStart = ProcessInfo.processInfo.systemUptime
            expectsAudio = !result.composition.tracks(withMediaType: .audio).isEmpty
            // 합성이 실제 생성한 길이/오디오 유무에 따라 같은 공식으로 최종 예산만 재확정.
            plan = try ExportPlan.make(analysis: analysis, canvas: project.canvas, quality: quality, frameRate: frameRate, settings: settings,
                                       actualDuration: result.composition.duration.seconds, actualHasAudio: expectsAudio)
            guard plan.transfer == .none, result.videoComposition.renderSize == plan.size else { throw ExportError.outputSettingsMismatch }
            estimatedBytes = plan.estimatedBytes
            if let available = Self.availableSpace(directory), plan.estimatedBytes > max(0, available - reserve) {
                // 평균 bitrate는 보장된 용량이 아니므로 시작을 오판으로 차단하지 않고 경고/실시간 용량 검사.
                storageWarning = AppString.storageMayBeInsufficientActualFileSizeDependsOnTheVideoContent.rawValue
            } else { storageWarning = nil }
            stage = .waiting
            let job = ConfiguredVideoEncoding(result: result, destination: destination, settings: settings, plan: plan)
            let task = Task.detached(priority: .userInitiated) { [weak self] in
                try await job.encode { value in
                    Task { @MainActor [weak self] in
                        guard let self, self.isExporting, self.exportID == currentID,
                              !self.cancellationRequested, self.stage != .validating, self.stage != .finished else { return }
                        self.stage = .encoding
                        self.progress = max(self.progress, min(0.999, value))
                    }
                }
            }
            advancedEncodingTask = task
            do { try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() }) }
            catch { try checkCancellation(); throw error }
            advancedEncodingTask = nil
            try checkCancellation()
            benchmark.reusedVideoSamples = job.reusedVideoSamples
            benchmark.inputWaitSeconds = job.inputWaitSeconds
        }
        benchmark.sourceBytes = plan.sourceBytes
        benchmark.expectedBytes = plan.estimatedBytes
        benchmark.targetVideoBitrateMbps = Double(plan.videoBitrate) / 1_000_000
        benchmark.sourceTransfer = plan.transfer
        stage = .validating
        let validationStart = ProcessInfo.processInfo.systemUptime
        benchmark.encodingSeconds = validationStart - encodingStart
        waitingForProgress = false
        let asset = AVURLAsset(url: destination)
        guard try await asset.load(.isPlayable) else { throw ExportError.outputSettingsMismatch }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ExportError.exportFailed }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let dimensions = CGRect(origin: .zero, size: size).applying(transform).standardized.size
        let expected = plan.size
        let formats = try await track.load(.formatDescriptions)
        guard let outputFormat = formats.first,
              CMFormatDescriptionGetMediaSubType(outputFormat) == settings.codec.mediaSubtype else {
            throw ExportError.outputSettingsMismatch
        }
        let outputCharacteristics = try await track.load(.mediaCharacteristics)
        if settings.color.isHDR {
            let transfer = CMFormatDescriptionGetExtension(outputFormat, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            let primaries = CMFormatDescriptionGetExtension(outputFormat, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String
            guard transfer == settings.color.formatTransfer,
                  primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String),
                  outputCharacteristics.contains(.containsHDRVideo) else { throw ExportError.outputSettingsMismatch }
        } else if outputCharacteristics.contains(.containsHDRVideo) {
            throw ExportError.outputSettingsMismatch
        }
        let outputFPS = try await track.load(.nominalFrameRate)
        let outputDuration = try await track.load(.timeRange).duration.seconds
        let expectedDuration = plan.duration
        let durationTolerance = max(2.0 / plan.fps, 0.01)
        if expectsAudio {
            guard let audio = try await asset.loadTracks(withMediaType: .audio).first,
                  try await audio.load(.timeRange).duration.seconds > 0 else { throw ExportError.outputSettingsMismatch }
        }
        try checkCancellation()
        guard abs(dimensions.width - expected.width) <= 2, abs(dimensions.height - expected.height) <= 2,
              outputFPS.isFinite, abs(Double(outputFPS) - plan.fps) <= 0.5,
              outputDuration.isFinite, expectedDuration.isFinite,
              abs(outputDuration - expectedDuration) <= durationTolerance,
              ((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0 else {
            throw ExportError.outputSettingsMismatch
        }
        let render = telemetry.snapshot()
        benchmark.renderRequests = render.count
        benchmark.meanRenderSeconds = render.meanRenderSeconds
        benchmark.longestRenderSeconds = render.longestRenderSeconds
        benchmark.p50RenderMS = render.p50MS
        benchmark.p95RenderMS = render.p95MS
        benchmark.width = Int(dimensions.width); benchmark.height = Int(dimensions.height)
        benchmark.actualFPS = Double(outputFPS); benchmark.duration = outputDuration
        benchmark.videoFormat = settings.codec.title + " · " + settings.color.title
        benchmark.videoBitrateMbps = Double(try await track.load(.estimatedDataRate)) / 1_000_000
        benchmark.bytes = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        if plan.transfer == .copyMP4 && benchmark.bytes != plan.estimatedBytes { throw ExportError.outputSettingsMismatch }
        benchmark.targetSizeExceeded = plan.targetBytes.map { benchmark.bytes > $0 } ?? false
        benchmark.validationSeconds = ProcessInfo.processInfo.systemUptime - validationStart
        #if FRAME_DEBUG_DIAGNOSTICS
        benchmark.observe(memory: ExportBenchmark.currentMemory(), thermalState: ProcessInfo.processInfo.thermalState.rawValue)
        #endif
        progress = 1; stage = .finished; succeeded = true
        return destination
    }

    nonisolated static func availableSpace(_ directory: URL) -> Int64? {
        guard let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else { return nil }
        return values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map { Int64($0) }
    }

    nonisolated static func checkAvailableSpace(_ directory: URL, minimum: Int64) throws {
        if let available = availableSpace(directory), available < minimum { throw ExportError.insufficientDiskSpace }
    }

    nonisolated static func removeAbandonedExports(in directory: URL, now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-86400)
        for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where url.pathExtension == "mp4" {
            if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               modified < cutoff { try? FileManager.default.removeItem(at: url) }
        }
    }

    func saveToPhotos(_ url: URL) async throws {
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else { throw PhotosSaveError.permissionDenied }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}

enum PhotosSaveError: LocalizedError {
    case permissionDenied
    var errorDescription: String? { AppString.permissionToSaveToPhotosIsRequired.localized }
}

// 합성 결과는 이 작업에서만 읽고 인코더는 단일 백그라운드 작업이 소유합니다.
// video/audio를 한 샘플씩 공급해 전체 프레임이나 PCM을 메모리에 보관하지 않습니다.
private final class ConfiguredVideoEncoding: @unchecked Sendable {
    private(set) var reusedVideoSamples = false
    private(set) var inputWaitSeconds = 0.0
    private let result: CompositionResult
    private let destination: URL
    private let settings: ExportVideoSettings
    private let plan: ExportPlan

    init(result: CompositionResult, destination: URL, settings: ExportVideoSettings, plan: ExportPlan) {
        self.result = result; self.destination = destination; self.settings = settings; self.plan = plan
    }

    func encode(progress: @escaping @Sendable (Double) -> Void) async throws {
        if let url = plan.reusableVideoURL {
            do {
                try await write(compressedSource: url, progress: progress)
                reusedVideoSamples = true
                return
            } catch {
                try Task.checkCancellation()
                // 압축 샘플을 MP4에 기록할 수 없는 원본은 동일 설정으로 다시 합성한다.
                let manager = FileManager.default
                if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
            }
        }
        try await write(compressedSource: nil, progress: progress)
    }

    private func write(compressedSource: URL?, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        let composition = result.composition
        let duration = composition.duration
        let reader = try AVAssetReader(asset: composition)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = false
        var complete = false
        defer {
            if !complete { reader.cancelReading(); writer.cancelWriting() }
        }
        let hdr = settings.color.isHDR
        let videoOutput: AVAssetReaderOutput
        let videoInput: AVAssetWriterInput
        if let url = compressedSource {
            let source = AVURLAsset(url: url)
            let sources = try await source.loadTracks(withMediaType: .video)
            let videoTracks = composition.tracks(withMediaType: .video)
            guard sources.count == 1, let original = sources.first, videoTracks.count == 1,
                  let track = videoTracks.first else { throw ExportError.unsupportedVideoSettings }
            let formats = try await original.load(.formatDescriptions)
            guard formats.count == 1, let format = formats.first,
                  CMFormatDescriptionGetMediaSubType(format) == settings.codec.mediaSubtype else {
                throw ExportError.unsupportedVideoSettings
            }
            let originalRange = try await original.load(.timeRange)
            guard originalRange.start == .zero,
                  abs(originalRange.duration.seconds - duration.seconds) <= 1.0 / 600 else {
                throw ExportError.unsupportedVideoSettings
            }
            videoOutput = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
            videoInput.transform = try await original.load(.preferredTransform)
        } else {
            let pixelFormat = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            let rendered = AVAssetReaderVideoCompositionOutput(videoTracks: composition.tracks(withMediaType: .video),
                videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
            rendered.videoComposition = result.videoComposition
            videoOutput = rendered
            let size = result.videoComposition.renderSize
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: plan.videoBitrate,
                AVVideoExpectedSourceFrameRateKey: Int(plan.fps.rounded())
            ]
            if hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
            if settings.codec == .h264 {
                compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
                compression[AVVideoH264EntropyModeKey] = AVVideoH264EntropyModeCABAC
            }
            let properties: [String: Any] = [
                AVVideoCodecKey: settings.codec.avCodec,
                AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: compression,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: settings.color.transferFunction,
                    AVVideoYCbCrMatrixKey: hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2
                ]
            ]
            guard writer.canApply(outputSettings: properties, forMediaType: .video) else { throw ExportError.unsupportedVideoSettings }
            videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: properties)
        }
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw ExportError.unsupportedVideoSettings }
        reader.add(videoOutput)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw ExportError.unsupportedVideoSettings }
        writer.add(videoInput)
        var audioOutput: AVAssetReaderAudioMixOutput?
        var audioInput: AVAssetWriterInput?
        let tracks = composition.tracks(withMediaType: .audio)
        if !tracks.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: tracks,
                audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000,
                                AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
                                AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
            output.audioMix = result.audioMix
            output.alwaysCopiesSampleData = false
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: plan.audioBitrate
            ])
            input.expectsMediaDataInRealTime = false
            guard reader.canAdd(output), writer.canAdd(input) else { throw ExportError.unsupportedVideoSettings }
            reader.add(output); writer.add(input)
            audioOutput = output; audioInput = input
        }
        guard writer.startWriting() else { throw writer.error ?? ExportError.unsupportedVideoSettings }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else { throw reader.error ?? ExportError.exportFailed }
        var videoFinished = false, audioFinished = audioOutput == nil
        var lastProgress = ProcessInfo.processInfo.systemUptime
        progress(0)
        while !videoFinished || !audioFinished {
            try Task.checkCancellation()
            guard writer.status == .writing, reader.status != .failed, reader.status != .cancelled else {
                throw writer.error ?? reader.error ?? ExportError.exportFailed
            }
            var advanced = false
            if !videoFinished, videoInput.isReadyForMoreMediaData {
                let time: Double? = try autoreleasepool {
                    guard let sample = videoOutput.copyNextSampleBuffer() else { return nil }
                    if hdr && compressedSource == nil {
                        guard let buffer = CMSampleBufferGetImageBuffer(sample),
                              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange else {
                            throw ExportError.unsupportedVideoSettings
                        }
                    }
                    guard videoInput.append(sample) else { throw writer.error ?? ExportError.exportFailed }
                    return CMSampleBufferGetPresentationTimeStamp(sample).seconds
                }
                if let time {
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - lastProgress >= 0.4 { progress(max(0, min(0.999, time / duration.seconds))); lastProgress = now }
                } else { videoFinished = true; videoInput.markAsFinished() }
                advanced = true
            }
            if !audioFinished, let audioOutput, let audioInput, audioInput.isReadyForMoreMediaData {
                let appended = try autoreleasepool {
                    guard let sample = audioOutput.copyNextSampleBuffer() else { return false }
                    guard audioInput.append(sample) else { throw writer.error ?? ExportError.exportFailed }
                    return true
                }
                if !appended { audioFinished = true; audioInput.markAsFinished() }
                advanced = true
            }
            // 인코더가 샘플을 받을 준비가 될 때까지 대기합니다. 메인 스레드나 큰 큐를 사용하지 않습니다.
            if !advanced {
                #if FRAME_DEBUG_DIAGNOSTICS
                let waitStart = ProcessInfo.processInfo.systemUptime
                #endif
                try await Task.sleep(for: .milliseconds(3))
                #if FRAME_DEBUG_DIAGNOSTICS
                inputWaitSeconds += ProcessInfo.processInfo.systemUptime - waitStart
                #endif
            }
        }
        try Task.checkCancellation()
        guard reader.status == .completed else { throw reader.error ?? ExportError.exportFailed }
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? ExportError.exportFailed }
        complete = true
    }
}
