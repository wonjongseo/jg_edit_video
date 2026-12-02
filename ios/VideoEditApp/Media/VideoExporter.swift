import AVFoundation
import Photos
import UIKit

@MainActor
final class VideoExporter: ObservableObject {
    @Published var progress: Double = 0
    @Published var isExporting = false
    @Published private(set) var isPreparing = false
    private var session: AVAssetExportSession?

    private var cancellationRequested = false

    func cancel() {
        cancellationRequested = true
        session?.cancelExport()
    }

    func export(project: EditProject, library: ProjectLibrary, quality: ExportQuality, frameRate: Int = 30) async throws -> URL {
        try Task.checkCancellation()
        guard !isExporting else { throw ExportError.exportFailed }
        cancellationRequested = false
        isExporting = true; isPreparing = true; progress = 0
        defer { isExporting = false; isPreparing = false; session = nil }
        try Self.checkAvailableSpace(FileManager.default.temporaryDirectory, minimum: 64 * 1024 * 1024)
        let result = try await CompositionBuilder.make(project: project, library: library, quality: quality, includeOverlays: true, frameRate: frameRate)
        try Task.checkCancellation()
        guard !cancellationRequested else { throw CancellationError() }
        let composition = result.composition
        guard let exporter = AVAssetExportSession(asset: composition, presetName: quality.presetName),
              exporter.supportedFileTypes.contains(.mp4) else {
            throw ExportError.unsupportedQuality(quality.title)
        }
        session = exporter
        let safeName = project.name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName.isEmpty ? "FRAME" : safeName)-\(UUID().uuidString).mp4")
        exporter.outputURL = output
        exporter.outputFileType = .mp4
        exporter.audioMix = result.audioMix.inputParameters.isEmpty ? nil : result.audioMix
        exporter.videoComposition = result.videoComposition
        exporter.shouldOptimizeForNetworkUse = true
        // The estimate can be unavailable for complex compositions. Do not downscale or
        // guess a bitrate; leave additional filesystem failures to AVFoundation.
        let estimate = exporter.estimatedOutputFileLength
        let reserve: Int64 = 64 * 1024 * 1024
        try Self.checkAvailableSpace(output.deletingLastPathComponent(), minimum: max(reserve, estimate > 0 && estimate <= Int64.max-reserve ? estimate+reserve : reserve))
        isPreparing = false
        let polling = Task { @MainActor in
            while !Task.isCancelled && exporter.status != .completed && exporter.status != .failed && exporter.status != .cancelled {
                if exporter.status == .exporting { progress = Double(exporter.progress) }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        defer { polling.cancel() }
        await withTaskCancellationHandler(operation: { await exporter.export() }, onCancel: { exporter.cancelExport() })
        polling.cancel()
        if cancellationRequested || Task.isCancelled {
            try? FileManager.default.removeItem(at: output)
            throw CancellationError()
        }
        guard exporter.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            if exporter.status == .cancelled { throw CancellationError() }
            throw exporter.error ?? ExportError.exportFailed
        }
        do {
            let asset = AVURLAsset(url: output)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ExportError.exportFailed }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let dimensions = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            let expected = result.videoComposition.renderSize
            let outputFPS = try await track.load(.nominalFrameRate)
            let outputDuration = try await track.load(.timeRange).duration.seconds
            let expectedDuration = result.composition.duration.seconds
            let durationTolerance = max(2.0 / Double(frameRate), 0.01)
            try Task.checkCancellation()
            guard !cancellationRequested else { throw CancellationError() }
            guard abs(dimensions.width - expected.width) <= 2, abs(dimensions.height - expected.height) <= 2,
                  outputFPS.isFinite, abs(Double(outputFPS) - Double(frameRate)) <= 0.5,
                  outputDuration.isFinite, expectedDuration.isFinite,
                  abs(outputDuration - expectedDuration) <= durationTolerance else {
                throw ExportError.outputSettingsMismatch
            }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        progress = 1
        session = nil
        return output
    }

    nonisolated static func checkAvailableSpace(_ directory: URL, minimum: Int64) throws {
        if let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let available = values.volumeAvailableCapacityForImportantUsage, available < minimum {
            throw ExportError.insufficientDiskSpace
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
    var errorDescription: String? { "사진 보관함 저장 권한이 필요합니다." }
}

