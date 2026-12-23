import Foundation
import SwiftUI
import AVFoundation
import PhotosUI
import Photos
import UniformTypeIdentifiers

@MainActor
final class ProjectLibrary: ObservableObject {
    @Published private(set) var indexSaveFailed = false
    @Published private(set) var indexLoadFailed = false
    @Published private(set) var historySaveFailed = false
    @Published private(set) var projects: [EditProject] = []
    private let root: URL
    private let indexURL: URL
    private let photoSourceRoot: URL
    private let tutorialPractice: Bool

    init(documentsDirectory: URL? = nil, tutorialPractice: Bool = false) {
        self.tutorialPractice = tutorialPractice
        let docs = documentsDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Projects", isDirectory: true)
        indexURL = docs.appendingPathComponent("projects.json")
        // Device-local provenance; never include PhotoKit identifiers in projects or cloud packages.
        photoSourceRoot = docs.appendingPathComponent(".frame-photo-sources", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // 이전 실행의 미완료 복원 전용 staging만 정리합니다. 실제 프로젝트는 건드리지 않습니다.
        if let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix(".restore-") &&
                UUID(uuidString: String(item.lastPathComponent.dropFirst(".restore-".count))) != nil {
                try? FileManager.default.removeItem(at: item)
            }
        }
        loadIndex()
        recoverHistoryTransactions()
        recoverSyncUpdates()
        if documentsDirectory == nil {
            let auditionDirectory = Self.audioAuditionDirectory()
            Task.detached(priority: .utility) {
                Self.removeRetiredAudioAuditions(in: auditionDirectory)
            }
        }
    }

    func mediaURL(for clip: EditClip, projectID: UUID) -> URL {
        root.appendingPathComponent(projectID.uuidString, isDirectory: true).appendingPathComponent(clip.fileName)
    }

    private func photoSourceURL(projectID: UUID, fileName: String) -> URL? {
        guard !tutorialPractice, fileName.hasPrefix("clip_"), !fileName.contains("/"),
              !fileName.contains("\\"), fileName == URL(fileURLWithPath: fileName).lastPathComponent else { return nil }
        return photoSourceRoot.appendingPathComponent(projectID.uuidString, isDirectory: true)
            .appendingPathComponent(fileName).appendingPathExtension("json")
    }

    private func rememberPhotoSource(_ identifier: String, fileName: String, projectID: UUID) {
        guard !identifier.isEmpty, let url = photoSourceURL(projectID: projectID, fileName: fileName) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var directory = photoSourceRoot
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try JSONEncoder().encode(identifier).write(to: url, options: .atomic)
        } catch {
            // Missing provenance must never prevent ordinary non-destructive editing.
            try? FileManager.default.removeItem(at: url)
        }
    }

    func photoSourceIdentifier(for clip: EditClip, projectID: UUID) -> String? {
        guard !clip.isStillImage, let url = photoSourceURL(projectID: projectID, fileName: clip.fileName),
              let bytes = try? Data(contentsOf: url),
              let identifier = try? JSONDecoder().decode(String.self, from: bytes),
              !identifier.isEmpty else { return nil }
        return identifier
    }

    enum PhotoSourceDeletionError: Error { case unavailable }

    // Only called after the user selects the destructive Photos option.
    // PhotoKit supplies the system confirmation; no name/date-based matching.
    func deletePhotoSource(for clip: EditClip, projectID: UUID) async throws {
        guard let identifier = photoSourceIdentifier(for: clip, projectID: projectID) else { throw PhotoSourceDeletionError.unavailable }
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized || status == .limited else { throw PhotoSourceDeletionError.unavailable }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
        guard result.count == 1, let asset = result.firstObject, asset.mediaType == .video,
              asset.localIdentifier == identifier, asset.canPerform(.delete) else { throw PhotoSourceDeletionError.unavailable }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        }
        if let url = photoSourceURL(projectID: projectID, fileName: clip.fileName) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // 로컬 UI 상태를 별도 저장합니다. 프로젝트 수정일·내보내기·Undo에는 영향이 없습니다.
    private func cursorKey(_ id: UUID) -> String { "frame.editor.cursor." + id.uuidString }

    private func timelineZoomKey(_ id: UUID) -> String { "frame.editor.timelineZoom." + id.uuidString }

    func editorTimelineZoom(for project: EditProject) -> EditorTimelineZoomPreference? {
        guard !tutorialPractice, let data = UserDefaults.standard.data(forKey: timelineZoomKey(project.id)) else { return nil }
        return (try? JSONDecoder().decode(EditorTimelineZoomPreference.self, from: data))?.validated
    }

    func saveEditorTimelineZoom(_ preference: EditorTimelineZoomPreference, for project: EditProject) {
        guard !tutorialPractice, let value = preference.validated, let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: timelineZoomKey(project.id))
    }

    static func boundedEditorCursor(_ value: Double, duration: Double) -> Double {
        guard value.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return min(duration, max(0, value))
    }

    func editorCursor(for project: EditProject) -> Double {
        tutorialPractice ? 0 : Self.boundedEditorCursor(UserDefaults.standard.double(forKey: cursorKey(project.id)), duration: project.duration)
    }

    func saveEditorCursor(_ value: Double, for project: EditProject) {
        guard !tutorialPractice else { return }
        UserDefaults.standard.set(Self.boundedEditorCursor(value, duration: project.duration), forKey: cursorKey(project.id))
    }

    // 음악 및 실제 녹음 효과음은 번들 파일을 직접 미리 듣습니다. 프로젝트는 변경하지 않습니다.
    func prepareAudioAudition(_ entry: AudioCatalogEntry, projectID: UUID) async throws -> URL {
        guard let url = AudioCatalog.resourceURL(for: entry) else { throw ProjectError.cannotReadSelectedMedia }
        return url
    }

    // 요청한 파일만 원자적으로 프로젝트에 복사합니다. 기존 프로젝트/백업 파일은 덮어쓰지 않습니다.
    func prepareBuiltInAudio(_ entry: AudioCatalogEntry, projectID: UUID) async throws -> String {
        guard let source = AudioCatalog.resourceURL(for: entry) else { throw ProjectError.cannotReadSelectedMedia }
        let destination = projectFile(entry.fileName, projectID: projectID)
        try await Task.detached(priority: .userInitiated) {
            if FileManager.default.fileExists(atPath: destination.path) { return }
            let temp = destination.deletingLastPathComponent().appendingPathComponent("audio_tmp_\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: temp) }
            try FileManager.default.copyItem(at: source, to: temp)
            do { try FileManager.default.moveItem(at: temp, to: destination) }
            catch {
                guard FileManager.default.fileExists(atPath: destination.path) else { throw error }
            }
        }.value
        return entry.fileName
    }

    nonisolated private static func audioAuditionDirectory() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FrameAudioAuditions", isDirectory: true)
    }

    // 과거 합성 미리 듣기 캐시만 제거합니다. 프로젝트 미디어 또는 다른 파일에 접근하지 않습니다.
    nonisolated static func removeRetiredAudioAuditions(in directory: URL) {
        let names = (0..<50).map { "frame_bgm_v2_\($0).caf" } + (0..<58).map { "frame_sfx_\($0).caf" }
        for name in names {
            let url = directory.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func importMusic(_ source: URL, projectID: UUID) async throws -> String {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              try await track.load(.timeRange).duration.seconds > 0 else {
            throw ProjectError.cannotReadSelectedMedia
        }
        let name = "music_\(UUID().uuidString).\(source.pathExtension)"
        try FileManager.default.copyItem(at: source, to: projectFile(name, projectID: projectID))
        return name
    }

    // 내장 GIF는 앱 리소스에서 바로 읽고 사용자 가져오기 파일은 계속 프로젝트에 보관합니다.
    func stickerMediaURL(_ name: String, projectID: UUID) -> URL {
        let local = projectFile(name, projectID: projectID)
        return FileManager.default.fileExists(atPath: local.path) ? local : (StickerGIFLibrary.url(name) ?? local)
    }

    func projectFile(_ name: String, projectID: UUID) -> URL {
        root.appendingPathComponent(projectID.uuidString, isDirectory: true).appendingPathComponent(name)
    }

    // 내 필터는 프로젝트가 삭제되어도 다른 프로젝트에서 재사용할 수 있습니다.
    // 복사된 LUT는 초안에서 취소되거나 다른 프로젝트로 전환되어도 유효합니다.
    @Published private(set) var copiedColorGrade: ClipColorGrade?
    private var copiedColorLUT: Data?

    func copyColorGrade(_ grade: ClipColorGrade, projectID: UUID) throws {
        let data = try grade.lutFile.map { try Data(contentsOf: projectFile($0, projectID: projectID)) }
        if let data { _ = try CubeLUT.parse(data) }
        var portable = grade; portable.lutFile = nil
        copiedColorLUT = data; copiedColorGrade = portable
    }

    func pasteColorGrade(projectID: UUID) throws -> ClipColorGrade? {
        guard var grade = copiedColorGrade else { return nil }
        if let data = copiedColorLUT {
            let name = "lut_\(UUID().uuidString).cube"
            try data.write(to: projectFile(name, projectID: projectID), options: .atomic)
            grade.lutFile = name
        }
        return grade
    }

    func renameColorPreset(_ preset: SavedColorPreset, name: String) throws -> SavedColorPreset {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        let changed = SavedColorPreset(id: preset.id, name: String(title.prefix(40)), createdAt: preset.createdAt,
                                       grade: preset.grade, hasLUT: preset.hasLUT)
        let url = colorPresetDirectory.appendingPathComponent(preset.id.uuidString + ".json")
        try JSONEncoder().encode(changed).write(to: url, options: .atomic)
        return changed
    }

    private var colorPresetDirectory: URL { indexURL.deletingLastPathComponent().appendingPathComponent("ColorPresets", isDirectory: true) }

    func colorPresetLUTURL(_ preset: SavedColorPreset) -> URL? {
        preset.hasLUT ? colorPresetDirectory.appendingPathComponent(preset.id.uuidString + ".cube") : nil
    }

    func loadColorPresets() -> [SavedColorPreset] {
        let files = (try? FileManager.default.contentsOfDirectory(at: colorPresetDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url -> SavedColorPreset? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(SavedColorPreset.self, from: data)
        }.sorted { $0.createdAt > $1.createdAt }
    }

    func saveColorPreset(name: String, grade: ClipColorGrade, projectID: UUID) throws -> SavedColorPreset {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        let id = UUID()
        try FileManager.default.createDirectory(at: colorPresetDirectory, withIntermediateDirectories: true)
        var portable = grade
        portable.lutFile = nil
        let preset = SavedColorPreset(id: id, name: String(title.prefix(40)), createdAt: Date(),
                                      grade: portable, hasLUT: grade.lutFile != nil)
        let metadata = colorPresetDirectory.appendingPathComponent(id.uuidString + ".json")
        let lutURL = colorPresetLUTURL(preset)
        do {
            if let name = grade.lutFile, let lutURL {
                let data = try Data(contentsOf: projectFile(name, projectID: projectID))
                _ = try CubeLUT.parse(data)
                try data.write(to: lutURL, options: .atomic)
            }
            try JSONEncoder().encode(preset).write(to: metadata, options: .atomic)
            return preset
        } catch {
            if let lutURL { try? FileManager.default.removeItem(at: lutURL) }
            throw error
        }
    }

    func materializeColorPreset(_ preset: SavedColorPreset, projectID: UUID) throws -> ClipColorGrade {
        var grade = preset.grade
        if let url = colorPresetLUTURL(preset) {
            let data = try Data(contentsOf: url)
            _ = try CubeLUT.parse(data)
            let name = "lut_\(UUID().uuidString).cube"
            try data.write(to: projectFile(name, projectID: projectID), options: .atomic)
            grade.lutFile = name
        }
        return grade
    }

    func deleteColorPreset(_ preset: SavedColorPreset) throws {
        try FileManager.default.removeItem(at: colorPresetDirectory.appendingPathComponent(preset.id.uuidString + ".json"))
        if let url = colorPresetLUTURL(preset) { try? FileManager.default.removeItem(at: url) }
    }

    func loadHistory(projectID: UUID) -> EditorHistory {
        let url = historyURL(for: projectID)
        guard let data = try? Data(contentsOf: url),
              let history = try? JSONDecoder.projectDecoder.decode(EditorHistory.self, from: data) else { return EditorHistory() }
        guard let project = projects.first(where: { $0.id == projectID }),
              history.revision == project.historyRevision else { return EditorHistory() }
        return EditorHistory(undo: Array(history.undo.suffix(50)), redo: Array(history.redo.suffix(50)), revision: history.revision)
    }

    // 인덱스가 게시되기 전에 이전 이력을 보존합니다. 종료 시 인덱스 revision으로
    // 완료/원복을 판정하므로 신규 인덱스와 이전 Undo 기록이 섞이지 않습니다.
    private func historyJournal(for id: UUID) -> URL {
        root.appendingPathComponent(".history-journal-" + id.uuidString, isDirectory: true)
    }

    private func recoverHistoryTransaction(_ id: UUID) throws {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        let manager = FileManager.default
        let journal = historyJournal(for: id)
        guard manager.fileExists(atPath: journal.path) else { return }
        let marker = journal.appendingPathComponent("revision")
        if manager.fileExists(atPath: marker.path) {
            let revision = try JSONDecoder().decode(UUID.self, from: Data(contentsOf: marker))
            if projects.first(where: { $0.id == id })?.historyRevision != revision {
                let previous = journal.appendingPathComponent("previous")
                let destination = historyURL(for: id)
                if manager.fileExists(atPath: previous.path) {
                    try Data(contentsOf: previous).write(to: destination, options: .atomic)
                } else if manager.fileExists(atPath: destination.path) {
                    try manager.removeItem(at: destination)
                }
            }
        }
        try manager.removeItem(at: journal)
    }

    private func recoverHistoryTransactions() {
        guard !indexLoadFailed,
              let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent.hasPrefix(".history-journal-") {
            guard let id = UUID(uuidString: String(item.lastPathComponent.dropFirst(".history-journal-".count))) else { continue }
            do { try recoverHistoryTransaction(id) }
            catch { historySaveFailed = true; indexSaveFailed = true }
        }
    }

    private func stageHistory(_ history: EditorHistory, projectID: UUID, revision: UUID) throws {
        try recoverHistoryTransaction(projectID)
        let manager = FileManager.default
        let journal = historyJournal(for: projectID)
        let destination = historyURL(for: projectID)
        try manager.createDirectory(at: journal, withIntermediateDirectories: false)
        if manager.fileExists(atPath: destination.path) {
            try manager.copyItem(at: destination, to: journal.appendingPathComponent("previous"))
        }
        let data = try JSONEncoder.projectEncoder.encode(EditorHistory(undo: Array(history.undo.suffix(50)), redo: Array(history.redo.suffix(50)), revision: revision))
        try JSONEncoder().encode(revision).write(to: journal.appendingPathComponent("revision"), options: .atomic)
        try data.write(to: destination, options: .atomic)
    }

    private func historyURL(for projectID: UUID) -> URL {
        root.appendingPathComponent("history_\(projectID.uuidString).json")
    }

    // 저장 공간 오류를 시스템 언어에 의존하지 않고 앱 언어로 전달합니다.
    static func importFailureDescription(_ error: Error) -> String {
        var current: NSError? = error as NSError
        for _ in 0..<8 {
            guard let value = current else { break }
            if (value.domain == NSCocoaErrorDomain && value.code == NSFileWriteOutOfSpaceError) ||
                (value.domain == NSPOSIXErrorDomain && value.code == Int(POSIXErrorCode.ENOSPC.rawValue)) {
                return AppString.insufficientStorage.localized
            }
            current = value.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return error.localizedDescription
    }

    // 긴 영상 복사 중에도 홈 UI의 메인 액터를 점유하지 않습니다.
    private func copyImportFile(from source: URL, to destination: URL) async throws {
        try Task.checkCancellation()
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            try FileManager.default.copyItem(at: source, to: destination)
            try Task.checkCancellation()
        }
        try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
        try Task.checkCancellation()
    }

    func createProject(from urls: [URL], template: ProjectTemplateChoice? = nil, addTitle: Bool = false) async throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var project = EditProject(name: AppString.newProject.localized, clips: [])
        let folder = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        do {
            project.clips = try await importClips(from: urls, projectID: project.id)
            try Task.checkCancellation()
            if let template { project = template.applying(to: project, addTitle: addTitle, isNew: true) }
            guard save(project) else { throw ProjectError.indexSaveFailed }
            return project
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }

    // Finder/파일 앱의 원본은 수정하지 않습니다. 새로 복사한 파일만 실패 시 제거합니다.
    func importClips(from urls: [URL], projectID: UUID, maximumStillDimension: Int = 1920) async throws -> [EditClip] {
        let folder = root.appendingPathComponent(projectID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var created: [URL] = []
        do {
            var clips: [EditClip] = []
            for source in urls {
                try Task.checkCancellation()
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                let type = try? source.resourceValues(forKeys: [.contentTypeKey]).contentType
                if type?.conforms(to: .image) == true {
                    let destination = folder.appendingPathComponent("clip_\(UUID().uuidString).mp4")
                    created.append(destination)
                    let duration = try await StillImageMovieWriter.write(imageData: Data(contentsOf: source), to: destination, maximumDimension:maximumStillDimension)
                    guard duration.isFinite, duration > 0 else { throw ProjectError.cannotReadSelectedMedia }
                    clips.append(EditClip.photo(fileName: destination.lastPathComponent, duration: duration))
                } else {
                    let asset = AVURLAsset(url: source)
                    guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw ProjectError.cannotReadSelectedMedia }
                    let range = try await video.load(.timeRange)
                    let start = range.start.seconds, end = range.end.seconds
                    guard start.isFinite, end.isFinite, end - start > 0.02 else { throw ProjectError.cannotReadSelectedMedia }
                    let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
                    let destination = folder.appendingPathComponent("clip_\(UUID().uuidString).\(ext)")
                    created.append(destination)
                    try await copyImportFile(from: source, to: destination)
                    clips.append(EditClip(fileName: destination.lastPathComponent, sourceDuration: end, start: start, end: end, stillImage: false))
                }
            }
            try Task.checkCancellation()
            guard !clips.isEmpty else { throw ProjectError.noPlayableMedia }
            return clips
        } catch {
            for url in created { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    func createProject(from items: [PhotosPickerItem], template: ProjectTemplateChoice? = nil, addTitle: Bool = false) async throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var project = EditProject(name: AppString.newProject.localized, clips: [])
        let folder = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        do {
            project.clips = try await importClips(from: items, projectID: project.id)
            try Task.checkCancellation()
            if let template { project = template.applying(to: project, addTitle: addTitle, isNew: true) }
            guard save(project) else { throw ProjectError.indexSaveFailed }
            return project
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }

    func createProject(fromAssets assets: [PHAsset], template: ProjectTemplateChoice? = nil, addTitle: Bool = false) async throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var project = EditProject(name: AppString.newProject.localized, clips: [])
        let folder = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        do {
            project.clips = try await importClips(fromAssets: assets, projectID: project.id)
            try Task.checkCancellation()
            if let template { project = template.applying(to: project, addTitle: addTitle, isNew: true) }
            guard save(project) else { throw ProjectError.indexSaveFailed }
            return project
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }

    func importClips(fromAssets assets: [PHAsset], projectID: UUID) async throws -> [EditClip] {
        let folder = root.appendingPathComponent(projectID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var created: [URL] = []
        do {
            var clips: [EditClip] = []
            var photoSources: [(String, String)] = []
            for asset in assets {
                try Task.checkCancellation()
                let resources = PHAssetResource.assetResources(for: asset)
                guard let resource = resources.first(where: { asset.mediaType == .video ? $0.type == .video || $0.type == .fullSizeVideo : $0.type == .photo || $0.type == .fullSizePhoto }) else { throw ProjectError.cannotReadSelectedMedia }
                let ext = URL(fileURLWithPath: resource.originalFilename).pathExtension
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext.isEmpty ? (asset.mediaType == .video ? "mov" : "jpg") : ext)
                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = true
                do {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        PHAssetResourceManager.default().writeData(for: resource, toFile: temp, options: options) { error in
                            if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                        }
                    }
                    defer { try? FileManager.default.removeItem(at: temp) }
                    try Task.checkCancellation()
                    if asset.mediaType == .video {
                        let source = AVURLAsset(url: temp)
                        guard let track = try await source.loadTracks(withMediaType: .video).first else { throw ProjectError.cannotReadSelectedMedia }
                        let range = try await track.load(.timeRange)
                        guard range.start.seconds.isFinite, range.end.seconds.isFinite, range.duration.seconds > 0.02 else { throw ProjectError.cannotReadSelectedMedia }
                        let name = "clip_\(UUID().uuidString).\(temp.pathExtension)"
                        let dest = folder.appendingPathComponent(name)
                        created.append(dest)
                        // 선택한 사진 보관함 영상은 이미 임시 복사본이므로 이동해 추가 공간을 점유하지 않습니다.
                        try FileManager.default.moveItem(at: temp, to: dest)
                        clips.append(EditClip(fileName: name, sourceDuration: range.end.seconds, start: range.start.seconds, end: range.end.seconds, stillImage: false))
                        photoSources.append((name, asset.localIdentifier))
                    } else {
                        let name = "clip_\(UUID().uuidString).mp4"
                        let dest = folder.appendingPathComponent(name)
                        created.append(dest)
                        _ = try await StillImageMovieWriter.write(imageData: Data(contentsOf: temp), to: dest)
                        let generated = AVURLAsset(url: dest)
                        guard let track = try await generated.loadTracks(withMediaType: .video).first else { throw ProjectError.cannotReadSelectedMedia }
                        let duration = try await track.load(.timeRange).duration.seconds
                        guard duration.isFinite, duration > 0 else { throw ProjectError.cannotReadSelectedMedia }
                        clips.append(EditClip.photo(fileName: name, duration: duration))
                    }
                } catch {
                    try? FileManager.default.removeItem(at: temp)
                    throw error
                }
            }
            try Task.checkCancellation()
            guard !clips.isEmpty else { throw ProjectError.noPlayableMedia }
            for (file, identifier) in photoSources { rememberPhotoSource(identifier, fileName: file, projectID: projectID) }
            return clips
        } catch {
            for url in created { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    func importClips(from items: [PhotosPickerItem], projectID: UUID) async throws -> [EditClip] {
        let folder = root.appendingPathComponent(projectID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var createdFiles: [URL] = []
        do {
            var clips: [EditClip] = []
            var photoSources: [(String, String)] = []
            for (index, item) in items.enumerated() {
                try Task.checkCancellation()
                let name = "clip_\(index)_\(UUID().uuidString).mp4"
                let destination = folder.appendingPathComponent(name)
                if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    guard let transferable = try await item.loadTransferable(type: ImportedMovie.self) else {
                        throw ProjectError.cannotReadSelectedMedia
                    }
                    let source = transferable.url
                    defer { try? FileManager.default.removeItem(at: source) }
                    let asset = AVURLAsset(url: source)
                    guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw ProjectError.cannotReadSelectedMedia }
                    let range = try await video.load(.timeRange)
                    let start = range.start.seconds, duration = range.end.seconds
                    guard start.isFinite, duration.isFinite, duration - start > 0.02 else { throw ProjectError.cannotReadSelectedMedia }
                    let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
                    let movieName = "clip_\(index)_\(UUID().uuidString).\(ext)"
                    let movieDestination = folder.appendingPathComponent(movieName)
                    createdFiles.append(movieDestination)
                    try FileManager.default.moveItem(at: source, to: movieDestination)
                    clips.append(EditClip(fileName: movieName, sourceDuration: duration, start: start, end: duration, stillImage: false))
                    if let identifier = item.itemIdentifier { photoSources.append((movieName, identifier)) }
                } else {
                    guard let imageData = try await item.loadTransferable(type: Data.self) else {
                        throw ProjectError.cannotReadSelectedMedia
                    }
                    createdFiles.append(destination)
                    _ = try await StillImageMovieWriter.write(imageData: imageData, to: destination)
                    let generatedAsset = AVURLAsset(url: destination)
                    guard let generatedTrack = try await generatedAsset.loadTracks(withMediaType: .video).first else {
                        throw ProjectError.cannotReadSelectedMedia
                    }
                    let duration = try await generatedTrack.load(.timeRange).duration.seconds
                    guard duration.isFinite, duration > 0 else { throw ProjectError.cannotReadSelectedMedia }
                    clips.append(EditClip.photo(fileName: name, duration: duration))
                }
            }
            guard !clips.isEmpty else { throw ProjectError.noPlayableMedia }
            try Task.checkCancellation()
            for (file, identifier) in photoSources { rememberPhotoSource(identifier, fileName: file, projectID: projectID) }
            return clips
        } catch {
            for file in createdFiles { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    @discardableResult
    func save(_ project: EditProject, history: EditorHistory? = nil) -> Bool {
        guard !indexLoadFailed else { indexSaveFailed = true; return false }
        do { try recoverHistoryTransaction(project.id) }
        catch { historySaveFailed = true; indexSaveFailed = true; return false }
        var updated = project
        updated.modifiedAt = .now
        if let history {
            let revision = UUID()
            updated.historyRevision = revision
            do { try stageHistory(history, projectID: updated.id, revision: revision) }
            catch {
                historySaveFailed = true; indexSaveFailed = true
                print("실행 취소 기록 저장 실패: \(error)") // l10n-ignore: 내부 개발 로그
                // 이전 revision으로 복구할 수 없으면 journal을 남겨 재시도합니다.
                try? recoverHistoryTransaction(updated.id)
                return false
            }
        }
        var candidate = projects
        candidate.removeAll { $0.id == updated.id }
        candidate.insert(updated, at: 0)
        guard persistIndex(candidate) else {
            if history != nil {
                do { try recoverHistoryTransaction(updated.id) }
                catch { historySaveFailed = true }
            }
            return false
        }
        projects = candidate
        if history != nil {
            historySaveFailed = false
            // index와 이력이 이미 확정되었으므로 journal 제거 실패는 다음 실행에서 정리합니다.
            try? recoverHistoryTransaction(updated.id)
        }
        return true
    }

    // 이름 변경은 현재 저장된 프로젝트의 메타데이터만 수정합니다.
    // 오래된 카드의 스냅샷으로 최신 편집을 덮어쓰거나 삭제된 프로젝트를 되살리지 않습니다.
    @discardableResult
    func rename(projectID: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !indexLoadFailed, !trimmed.isEmpty,
              let index = projects.firstIndex(where: { $0.id == projectID }) else { return false }
        guard projects[index].name != trimmed else { return true }
        var updated = projects
        var project = updated.remove(at: index)
        project.name = trimmed
        project.modifiedAt = .now
        updated.insert(project, at: 0)
        // 저장 성공 후에만 새 목록을 게시하여 카드·검색·정렬을 갱신합니다.
        guard persistIndex(updated) else { return false }
        projects = updated
        return true
    }

    func duplicate(_ project: EditProject) throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var copy = project
        copy.id = UUID()
        copy.name = AppString.valueCopy.format( String(describing: project.name))
        copy.createdAt = .now
        copy.modifiedAt = .now
        let sourceFolder = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        let destinationFolder = root.appendingPathComponent(copy.id.uuidString, isDirectory: true)
        do {
            try FileManager.default.copyItem(at: sourceFolder, to: destinationFolder)
            guard save(copy) else { throw ProjectError.indexSaveFailed }
            return copy
        } catch {
            // 복제 실패 시 이 작업에서 만든 UUID 디렉터리만 제거합니다.
            try? FileManager.default.removeItem(at: destinationFolder)
            throw error
        }
    }

    func delete(_ project: EditProject) {
        do { try recoverHistoryTransaction(project.id) }
        catch { historySaveFailed = true; indexSaveFailed = true; return }
        guard !indexLoadFailed else { indexSaveFailed = true; return }
        let candidate = projects.filter { $0.id != project.id }
        guard persistIndex(candidate) else { return }
        projects = candidate
        try? FileManager.default.removeItem(at: root.appendingPathComponent(project.id.uuidString))
        try? FileManager.default.removeItem(at: historyURL(for: project.id))
        try? FileManager.default.removeItem(at: photoSourceRoot.appendingPathComponent(project.id.uuidString, isDirectory: true))
        UserDefaults.standard.removeObject(forKey: cursorKey(project.id))
        UserDefaults.standard.removeObject(forKey: timelineZoomKey(project.id))
    }

    // DATA-003: 동기화 코디네이터의 최신 원격 검증 이후에만 호출한다.
    // 로컬 목록에서 빠지는 작업도 기존 sync journal의 원복 규칙을 사용한다.
    func removeSyncedLocalCopy(_ project: EditProject) throws {
        try recoverHistoryTransaction(project.id)
        guard !indexLoadFailed, !indexSaveFailed,
              projects.contains(where: { $0.id == project.id }) else { throw ProjectBackupError.changed }
        let manager = FileManager.default
        let local = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        let history = historyURL(for: project.id)
        let journal = root.appendingPathComponent(".sync-journal-" + UUID().uuidString, isDirectory: true)
        let priorMedia = journal.appendingPathComponent("media", isDirectory: true)
        let priorHistory = journal.appendingPathComponent("history.json")
        try manager.createDirectory(at: journal, withIntermediateDirectories: false)
        do {
            try JSONEncoder.projectEncoder.encode(project).write(to: journal.appendingPathComponent("project.json"), options: .atomic)
            if manager.fileExists(atPath: history.path) { try manager.copyItem(at: history, to: priorHistory) }
            try manager.moveItem(at: local, to: priorMedia)
            if manager.fileExists(atPath: history.path) { try manager.removeItem(at: history) }
            let remaining = projects.filter { $0.id != project.id }
            guard persistIndex(remaining) else { throw ProjectError.projectIndexUnavailable }
            try Data([1]).write(to: journal.appendingPathComponent("committed"), options: .atomic)
            projects = remaining
            // 커서는 이 기기의 재편집 위치로 보존한다.
            try? manager.removeItem(at: journal)
        } catch {
            do { try rollbackSyncJournal(journal) }
            catch { indexSaveFailed = true }
            throw error
        }
    }

    // 백업 전에는 확정 저장된 모델과 같은 revision의 Undo/Redo만 캡처합니다.
    func backupInput(for projectID: UUID) throws -> ProjectBackupInput {
        try backupInputRequest(for: projectID).load()
    }

    func backupInputRequest(for projectID: UUID) throws -> ProjectBackupInputRequest {
        try recoverHistoryTransaction(projectID)
        guard !indexLoadFailed, !indexSaveFailed,
              let project = projects.first(where: { $0.id == projectID }) else { throw ProjectError.projectIndexUnavailable }
        return ProjectBackupInputRequest(project: project, cursor: editorCursor(for: project),
            folder: root.appendingPathComponent(projectID.uuidString, isDirectory: true), historyURL: historyURL(for: projectID))
    }

    // 기존 프로젝트 root와 같은 volume에 받은 데이터만 설치하여 대량 미디어 재복사 방지.
    func backupStagingURL() -> URL {
        root.appendingPathComponent(".restore-" + UUID().uuidString, isDirectory: true)
    }

    @discardableResult
    func installBackup(_ restored: ProjectBackupRestore, forceCopy: Bool = false) throws -> EditProject {
        guard !indexLoadFailed, !indexSaveFailed else { throw ProjectError.projectIndexUnavailable }
        try restored.manifest.validate()
        let staging = restored.directory.standardizedFileURL
        guard staging.deletingLastPathComponent() == root.standardizedFileURL,
              staging.lastPathComponent.hasPrefix(".restore-") else { throw ProjectBackupError.invalid }
        var project = restored.manifest.project
        try requireSupportedSyncAssets(restored.manifest)
        let manager = FileManager.default
        let conflicts = forceCopy || projects.contains { $0.id == project.id } ||
            manager.fileExists(atPath: root.appendingPathComponent(project.id.uuidString).path) ||
            manager.fileExists(atPath: historyURL(for: project.id).path)
        if conflicts {
            project.id = UUID()
            project.name += " (" + AppString.copy_1cbca9.localized + ")"
            project.createdAt = .now
        }
        let previous = projects
        let destination = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        let historyDestination = historyURL(for: project.id)
        var installed = false
        do {
            try manager.moveItem(at: staging, to: destination)
            installed = true
            let historyData = try JSONEncoder.projectEncoder.encode(restored.manifest.history)
            try historyData.write(to: historyDestination, options: .atomic)
            projects.insert(project, at: 0)
            guard persistIndex() else { throw ProjectError.projectIndexUnavailable }
            saveEditorCursor(restored.manifest.cursor, for: project)
            return project
        } catch {
            projects = previous
            if installed {
                try? manager.removeItem(at: destination)
                try? manager.removeItem(at: historyDestination)
            }
            throw error
        }
    }

    private func requireSupportedSyncAssets(_ manifest: ProjectBackupManifest) throws {
        let snapshots = manifest.history.undo + manifest.history.redo
        let overlays = (manifest.project.overlays ?? []) + snapshots.flatMap { $0.overlays ?? [] }
        if overlays.contains(where: { item in
            item.gifFile == nil && item.text == nil && item.stickerPackID != nil && StickerPackLibrary.design(item.stickerPackID) == nil
        }) { throw ProjectBackupError.unsupportedAssets }
    }

    // 다운로드된 검증 파일과 기존 immutable 미디어의 hard link로 구성한 staging을 교체.
    // 작업 도중 종료되면 journal을 이용해 이전 프로젝트/이력/폴더를 복구한다.
    func installSyncUpdate(_ restored: ProjectBackupRestore) throws -> EditProject {
        try restored.manifest.validate()
        try requireSupportedSyncAssets(restored.manifest)
        let updated = restored.manifest.project
        try recoverHistoryTransaction(updated.id)
        guard !indexLoadFailed, !indexSaveFailed,
              let index = projects.firstIndex(where: { $0.id == updated.id }),
              restored.directory.standardizedFileURL.deletingLastPathComponent() == root.standardizedFileURL,
              restored.directory.lastPathComponent.hasPrefix(".restore-") else { throw ProjectBackupError.invalid }
        let manager = FileManager.default
        let previous = projects
        let original = previous[index]
        let local = root.appendingPathComponent(updated.id.uuidString, isDirectory: true)
        let history = historyURL(for: updated.id)
        let journal = root.appendingPathComponent(".sync-journal-" + UUID().uuidString, isDirectory: true)
        let priorMedia = journal.appendingPathComponent("media", isDirectory: true)
        let priorHistory = journal.appendingPathComponent("history.json")
        let metadata = journal.appendingPathComponent("project.json")
        let committed = journal.appendingPathComponent("committed")
        try manager.createDirectory(at: journal, withIntermediateDirectories: false)
        do {
            // 기존 원본 파일 디렉터리는 journal로 이동하기 전까지 건드리지 않는다.
            try JSONEncoder.projectEncoder.encode(original).write(to: metadata, options: .atomic)
            if manager.fileExists(atPath: history.path) { try manager.copyItem(at: history, to: priorHistory) }
            try manager.moveItem(at: local, to: priorMedia)
            try manager.moveItem(at: restored.directory, to: local)
            try JSONEncoder.projectEncoder.encode(restored.manifest.history).write(to: history, options: .atomic)
            projects[index] = updated
            guard persistIndex() else { throw ProjectError.projectIndexUnavailable }
            try Data([1]).write(to: committed, options: .atomic)
            saveEditorCursor(restored.manifest.cursor, for: updated)
            try? manager.removeItem(at: journal)
            return updated
        } catch {
            // marker 없는 journal은 재시작 시에도 복구 가능하도록 실패 시 그대로 남긴다.
            do { try rollbackSyncJournal(journal) }
            catch { indexSaveFailed = true }
            throw error
        }
    }

    private func rollbackSyncJournal(_ journal: URL) throws {
        let manager = FileManager.default
        let priorMedia = journal.appendingPathComponent("media", isDirectory: true)
        if manager.fileExists(atPath: journal.appendingPathComponent("committed").path) {
            try manager.removeItem(at: journal); return
        }
        if !manager.fileExists(atPath: priorMedia.path) {
            // 이전 폴더 이동 이전 실패/종료: 기존 프로젝트는 그대로다.
            try manager.removeItem(at: journal); return
        }
        let project = try JSONDecoder.projectDecoder.decode(EditProject.self, from: Data(contentsOf: journal.appendingPathComponent("project.json")))
        let local = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        let history = historyURL(for: project.id)
        let priorHistory = journal.appendingPathComponent("history.json")
        // 이전 index/이력부터 복구한다. 중간 종료 시 priorMedia를 보존해 재시도 가능.
        if manager.fileExists(atPath: priorHistory.path) {
            try Data(contentsOf: priorHistory).write(to: history, options: .atomic)
        } else if manager.fileExists(atPath: history.path) { try manager.removeItem(at: history) }
        if let index = projects.firstIndex(where: { $0.id == project.id }) { projects[index] = project }
        else { projects.insert(project, at: 0) }
        guard persistIndex() else { throw ProjectError.projectIndexUnavailable }
        if manager.fileExists(atPath: local.path) { try manager.removeItem(at: local) }
        try manager.moveItem(at: priorMedia, to: local)
        try manager.removeItem(at: journal)
    }

    private func recoverSyncUpdates() {
        guard !indexLoadFailed,
              let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent.hasPrefix(".sync-journal-") &&
            UUID(uuidString: String(item.lastPathComponent.dropFirst(".sync-journal-".count))) != nil {
            do { try rollbackSyncJournal(item) }
            catch { indexSaveFailed = true; break }
        }
    }

    func retryLoadIndex() {
        loadIndex()
        recoverSyncUpdates()
    }

    private func loadIndex() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else {
            indexLoadFailed = false
            return
        }
        do {
            let data = try Data(contentsOf: indexURL)
            let decoded = try JSONDecoder.projectDecoder.decode([EditProject].self, from: data)
            // 누락 미디어가 있는 프로젝트도 목록에 남깁니다.
            projects = decoded
            indexLoadFailed = false
        } catch {
            // 읽을 수 없는 기존 목록은 새 빈 목록으로 덮어쓰지 않습니다.
            indexLoadFailed = true
            print("프로젝트 목록 읽기 실패: \(error)") // l10n-ignore: 내부 개발 로그
        }
    }

    @discardableResult
    private func persistIndex(_ candidate: [EditProject]? = nil) -> Bool {
        guard !indexLoadFailed else { indexSaveFailed = true; return false }
        do {
            let data = try JSONEncoder.projectEncoder.encode(candidate ?? projects)
            try data.write(to: indexURL, options: .atomic)
            indexSaveFailed = false
            return true
        } catch {
            indexSaveFailed = true
            print("프로젝트 저장 실패: \(error)") // l10n-ignore: 내부 개발 로그
            return false
        }
    }
}

struct ImportedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("picked_\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return ImportedMovie(url: destination)
        }
    }
}

enum ProjectError: LocalizedError {
    case noPlayableMedia
    case cannotReadSelectedMedia
    case projectIndexUnavailable
    case indexSaveFailed
    var errorDescription: String? {
        switch self {
        case .noPlayableMedia: AppString.couldNotImportAPlayableVideoOrPhoto.localized
        case .cannotReadSelectedMedia: AppString.cannotReadTheSelectedItemChooseAnotherVideoOrPhoto.localized
        case .indexSaveFailed: AppString.couldNotSaveProjectChangesCheckStorageAndRetry.localized
        case .projectIndexUnavailable: AppString.couldNotReadProjectsNewProjectSavingIsDisabledToProtectExist_2f2d9d.localized
        }
    }
}

extension JSONEncoder {
    static var projectEncoder: JSONEncoder {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return encoder
    }
}
extension JSONDecoder {
    static var projectDecoder: JSONDecoder { let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder }
}
