import AVFoundation
import Photos
import UIKit

@MainActor
final class VideoExporter: ObservableObject {
    @Published var progress: Double = 0
    @Published var isExporting = false
    private var session: AVAssetExportSession?

    private var cancellationRequested = false

    func cancel() {
        cancellationRequested = true
        session?.cancelExport()
    }

    func export(project: EditProject, library: ProjectLibrary, quality: ExportQuality) async throws -> URL {
        cancellationRequested = false
        isExporting = true; progress = 0
        defer { isExporting = false; session = nil }
        let result = try await CompositionBuilder.make(project: project, library: library, quality: quality, includeOverlays: true)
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
        exporter.audioMix = result.audioMix
        exporter.videoComposition = result.videoComposition
        exporter.shouldOptimizeForNetworkUse = true
        let polling = Task { @MainActor in
            while !Task.isCancelled && exporter.status != .completed && exporter.status != .failed && exporter.status != .cancelled {
                if exporter.status == .exporting { progress = Double(exporter.progress) }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        await exporter.export()
        polling.cancel()
        guard exporter.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            if exporter.status == .cancelled { throw CancellationError() }
            throw exporter.error ?? ExportError.exportFailed
        }
        progress = 1
        session = nil
        return output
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

