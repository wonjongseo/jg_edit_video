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

    init(documentsDirectory: URL? = nil) {
        let docs = documentsDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Projects", isDirectory: true)
        indexURL = docs.appendingPathComponent("projects.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        loadIndex()
    }

    func mediaURL(for clip: EditClip, projectID: UUID) -> URL {
        root.appendingPathComponent(projectID.uuidString, isDirectory: true).appendingPathComponent(clip.fileName)
    }

    // 로컬 UI 상태를 별도 저장합니다. 프로젝트 수정일·내보내기·Undo에는 영향이 없습니다.
    private func cursorKey(_ id: UUID) -> String { "frame.editor.cursor." + id.uuidString }

    static func boundedEditorCursor(_ value: Double, duration: Double) -> Double {
        guard value.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return min(duration, max(0, value))
    }

    func editorCursor(for project: EditProject) -> Double {
        Self.boundedEditorCursor(UserDefaults.standard.double(forKey: cursorKey(project.id)), duration: project.duration)
    }

    func saveEditorCursor(_ value: Double, for project: EditProject) {
        UserDefaults.standard.set(Self.boundedEditorCursor(value, duration: project.duration), forKey: cursorKey(project.id))
    }

    func soundEffect(_ name: String, projectID: UUID) throws -> String {
        let entry = AudioCatalog.effects.first { $0.title == name } ?? AudioCatalog.effects[0]
        try Self.writeBuiltInAudio(entry, to: projectFile(entry.fileName, projectID: projectID))
        return entry.fileName
    }

    func builtInMusic(_ index: Int, projectID: UUID) throws -> String {
        let entry = AudioCatalog.music[min(AudioCatalog.music.count - 1, max(0, index))]
        try Self.writeBuiltInAudio(entry, to: projectFile(entry.fileName, projectID: projectID))
        return entry.fileName
    }

    // 미리 듣기는 앱 캐시에만 생성하고, 실제 추가할 때 프로젝트 폴더에 저장합니다.
    func prepareAudioAudition(_ entry: AudioCatalogEntry, projectID: UUID) async throws -> URL {
        let projectURL = projectFile(entry.fileName, projectID: projectID)
        if FileManager.default.fileExists(atPath: projectURL.path) { return projectURL }
        let cache = Self.audioAuditionCacheURL(entry)
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.writeBuiltInAudio(entry, to: cache)
        }.value
        return cache
    }

    // 요청한 음원만 백그라운드에서 준비합니다. 이전 프로젝트와 같은 파일명을 유지합니다.
    func prepareBuiltInAudio(_ entry: AudioCatalogEntry, projectID: UUID) async throws -> String {
        let url = projectFile(entry.fileName, projectID: projectID)
        let cached = Self.audioAuditionCacheURL(entry)
        try await Task.detached(priority: .userInitiated) {
            if FileManager.default.fileExists(atPath: url.path) { return }
            if FileManager.default.fileExists(atPath: cached.path) {
                let temp = url.deletingLastPathComponent().appendingPathComponent("audio_tmp_\(UUID().uuidString).caf")
                defer { try? FileManager.default.removeItem(at: temp) }
                do {
                    try FileManager.default.copyItem(at: cached, to: temp)
                    try FileManager.default.moveItem(at: temp, to: url)
                    return
                } catch {
                    if FileManager.default.fileExists(atPath: url.path) { return }
                    // 캐시 삭제 등 실패 시 원본 합성 함수로 복구합니다.
                }
            }
            try Self.writeBuiltInAudio(entry, to: url)
        }.value
        return entry.fileName
    }

    nonisolated private static func audioAuditionCacheURL(_ entry: AudioCatalogEntry) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FrameAudioAuditions", isDirectory: true)
            .appendingPathComponent(entry.fileName)
    }

    nonisolated private static func writeBuiltInAudio(_ entry: AudioCatalogEntry, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { return }
        if entry.kind == .music { try renderMusic(entry, to: url) }
        else { try renderSound(entry, to: url) }
    }

    nonisolated private static func renderSound(_ entry: AudioCatalogEntry, to url: URL) throws {
        let index = entry.index
        let rate = 44100.0
        let duration = entry.duration
        let count = AVAudioFrameCount(rate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let samples = buffer.floatChannelData?[0] else { throw ProjectError.cannotReadSelectedMedia }
        buffer.frameLength = count
        let frequency = index < 8 ? [520.0,880,1800,220,1046,330,660,440][index] : 250.0 + Double((index * 137) % 1150)
        for frame in 0..<Int(count) {
            let t = Double(frame) / rate
            let envelope = min(1,t * 400) * exp(-5 * t / duration)
            let sweep = (index == 3 || (18...22).contains(index)) ? Double(400 + index * 30) * t * t : 0
            let tone = sin(2 * .pi * (frequency*t + sweep)) + 0.3*sin(2 * .pi * frequency*1.5*t)
            samples[frame] = Float(0.55 * envelope * tone)
        }
        try writeAudioBuffer(buffer, format: format, to: url)
    }

    // 기존 합성된 배경 음악의 음색과 멜로디는 변경하지 않습니다.
    nonisolated private static func renderMusic(_ entry: AudioCatalogEntry, to url: URL) throws {
        let index = entry.index
        let rate = 22050.0
        let bpm = entry.bpm ?? 100
        let beat = 60.0 / bpm
        let count = AVAudioFrameCount(rate * beat * 32)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let samples = buffer.floatChannelData?[0] else { throw ProjectError.cannotReadSelectedMedia }
        buffer.frameLength = count
        let scales = [[0, 4, 7, 11], [0, 3, 7, 10], [0, 5, 7, 12]]
        let scale = scales[index % scales.count]
        let root = 130.81 * pow(2.0, Double(index % 12) / 12.0)
        for frame in 0..<Int(count) {
            let t = Double(frame) / rate
            let position = t / beat
            let step = Int(position * 2)
            let phase = (position * 2).truncatingRemainder(dividingBy: 1)
            let note = scale[(step + (step / 8) + index) % scale.count]
            let frequency = root * pow(2.0, Double(note + 12) / 12.0)
            let envelope = min(1.0, phase * 20) * exp(-3 * phase)
            let melody = sin(2 * .pi * frequency * t) * envelope * 0.22
            let bassNote = scale[(Int(position / 4) * 2) % scale.count]
            let bass = sin(2 * .pi * root * pow(2.0, Double(bassNote) / 12.0) * t) * 0.12
            let beatPhase = position.truncatingRemainder(dividingBy: 1)
            let kick = sin(2 * .pi * (50 * t + 20 * beat * (1 - exp(-beatPhase * 8)))) * exp(-beatPhase * 14) * 0.16
            let edge = min(1.0, min(t * 3, (Double(count) / rate - t) * 3))
            samples[frame] = Float((melody + bass + kick) * max(0, edge))
        }
        try writeAudioBuffer(buffer, format: format, to: url)
    }

    // 쓰기 중 취소/실패 시 불완전한 파일을 재사용하지 않습니다.
    nonisolated private static func writeAudioBuffer(_ buffer: AVAudioPCMBuffer, format: AVAudioFormat, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent("audio_tmp_\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            let file = try AVAudioFile(forWriting: temporary, settings: format.settings)
            try file.write(from: buffer)
        }
        do { try FileManager.default.moveItem(at: temporary, to: url) }
        catch {
            guard FileManager.default.fileExists(atPath: url.path) else { throw error }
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
        StickerGIFLibrary.url(name) ?? projectFile(name, projectID: projectID)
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

    private func saveHistory(_ history: EditorHistory, projectID: UUID) {
        do {
            let data = try JSONEncoder.projectEncoder.encode(EditorHistory(undo: Array(history.undo.suffix(50)), redo: Array(history.redo.suffix(50)), revision: history.revision))
            try data.write(to: historyURL(for: projectID), options: .atomic)
            historySaveFailed = false
        } catch {
            historySaveFailed = true
            print("실행 취소 기록 저장 실패: \(error)")
        }
    }

    private func historyURL(for projectID: UUID) -> URL {
        root.appendingPathComponent("history_\(projectID.uuidString).json")
    }

    func createProject(from urls: [URL], template: ProjectTemplateChoice? = nil, addTitle: Bool = false) async throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var project = EditProject(name: "새 프로젝트", clips: [])
        let folder = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        do {
            project.clips = try await importClips(from: urls, projectID: project.id)
            if let template { project = template.applying(to: project, addTitle: addTitle, isNew: true) }
            save(project)
            return project
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }

    // Finder/파일 앱의 원본은 수정하지 않습니다. 새로 복사한 파일만 실패 시 제거합니다.
    func importClips(from urls: [URL], projectID: UUID) async throws -> [EditClip] {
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
                    let duration = try await StillImageMovieWriter.write(imageData: Data(contentsOf: source), to: destination)
                    guard duration.isFinite, duration > 0 else { throw ProjectError.cannotReadSelectedMedia }
                    clips.append(EditClip(fileName: destination.lastPathComponent, sourceDuration: duration, end: duration))
                } else {
                    let asset = AVURLAsset(url: source)
                    guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw ProjectError.cannotReadSelectedMedia }
                    let range = try await video.load(.timeRange)
                    let start = range.start.seconds, end = range.end.seconds
                    guard start.isFinite, end.isFinite, end - start > 0.02 else { throw ProjectError.cannotReadSelectedMedia }
                    let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
                    let destination = folder.appendingPathComponent("clip_\(UUID().uuidString).\(ext)")
                    created.append(destination)
                    try FileManager.default.copyItem(at: source, to: destination)
                    clips.append(EditClip(fileName: destination.lastPathComponent, sourceDuration: end, start: start, end: end))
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
        var project = EditProject(name: "새 프로젝트", clips: [])
        project.clips = try await importClips(from: items, projectID: project.id)
        if let template { project = template.applying(to: project, addTitle: addTitle, isNew: true) }
        save(project)
        return project
    }

    func createProject(fromAssets assets: [PHAsset], template: ProjectTemplateChoice? = nil, addTitle: Bool = false) async throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var project = EditProject(name: "새 프로젝트", clips: [])
        project.clips = try await importClips(fromAssets: assets, projectID: project.id)
        if let template { project = template.applying(to: project, addTitle: addTitle, isNew: true) }
        save(project)
        return project
    }

    func importClips(fromAssets assets: [PHAsset], projectID: UUID) async throws -> [EditClip] {
        let folder = root.appendingPathComponent(projectID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var created: [URL] = []
        do {
            var clips: [EditClip] = []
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
                    if asset.mediaType == .video {
                        let source = AVURLAsset(url: temp)
                        guard let track = try await source.loadTracks(withMediaType: .video).first else { throw ProjectError.cannotReadSelectedMedia }
                        let range = try await track.load(.timeRange)
                        guard range.start.seconds.isFinite, range.end.seconds.isFinite, range.duration.seconds > 0.02 else { throw ProjectError.cannotReadSelectedMedia }
                        let name = "clip_\(UUID().uuidString).\(temp.pathExtension)"
                        let dest = folder.appendingPathComponent(name)
                        created.append(dest)
                        try FileManager.default.copyItem(at: temp, to: dest)
                        clips.append(EditClip(fileName: name, sourceDuration: range.end.seconds, start: range.start.seconds, end: range.end.seconds))
                    } else {
                        let name = "clip_\(UUID().uuidString).mp4"
                        let dest = folder.appendingPathComponent(name)
                        created.append(dest)
                        _ = try await StillImageMovieWriter.write(imageData: Data(contentsOf: temp), to: dest)
                        let generated = AVURLAsset(url: dest)
                        guard let track = try await generated.loadTracks(withMediaType: .video).first else { throw ProjectError.cannotReadSelectedMedia }
                        let duration = try await track.load(.timeRange).duration.seconds
                        guard duration.isFinite, duration > 0 else { throw ProjectError.cannotReadSelectedMedia }
                        clips.append(EditClip(fileName: name, sourceDuration: duration, end: duration))
                    }
                } catch {
                    try? FileManager.default.removeItem(at: temp)
                    throw error
                }
            }
            guard !clips.isEmpty else { throw ProjectError.noPlayableMedia }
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
                    try FileManager.default.copyItem(at: source, to: movieDestination)
                    clips.append(EditClip(fileName: movieName, sourceDuration: duration, start: start, end: duration))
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
                    clips.append(EditClip(fileName: name, sourceDuration: duration, end: duration))
                }
            }
            guard !clips.isEmpty else { throw ProjectError.noPlayableMedia }
            try Task.checkCancellation()
            return clips
        } catch {
            for file in createdFiles { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    @discardableResult
    func save(_ project: EditProject, history: EditorHistory? = nil) -> Bool {
        var updated = project
        updated.modifiedAt = .now
        if history != nil { updated.historyRevision = UUID() }
        if let index = projects.firstIndex(where: { $0.id == updated.id }) { projects[index] = updated; projects.insert(projects.remove(at: index), at: 0) }
        else { projects.insert(updated, at: 0) }
        guard persistIndex() else { return false }
        if var history {
            history.revision = updated.historyRevision
            saveHistory(history, projectID: updated.id)
        }
        return true
    }

    func rename(_ project: EditProject, to name: String) {
        var updated = project
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "새 프로젝트" : name
        save(updated)
    }

    func duplicate(_ project: EditProject) throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var copy = project
        copy.id = UUID()
        copy.name = "\(project.name) 복사본"
        copy.createdAt = .now
        copy.modifiedAt = .now
        let sourceFolder = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        let destinationFolder = root.appendingPathComponent(copy.id.uuidString, isDirectory: true)
        try FileManager.default.copyItem(at: sourceFolder, to: destinationFolder)
        save(copy)
        return copy
    }

    func delete(_ project: EditProject) {
        guard !indexLoadFailed else { indexSaveFailed = true; return }
        let previousProjects = projects
        projects.removeAll { $0.id == project.id }
        guard persistIndex() else {
            projects = previousProjects
            return
        }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(project.id.uuidString))
        try? FileManager.default.removeItem(at: historyURL(for: project.id))
        UserDefaults.standard.removeObject(forKey: cursorKey(project.id))
    }

    func retryLoadIndex() {
        loadIndex()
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
            print("프로젝트 목록 읽기 실패: \(error)")
        }
    }

    @discardableResult
    private func persistIndex() -> Bool {
        guard !indexLoadFailed else { indexSaveFailed = true; return false }
        do {
            let data = try JSONEncoder.projectEncoder.encode(projects)
            try data.write(to: indexURL, options: .atomic)
            indexSaveFailed = false
            return true
        } catch {
            indexSaveFailed = true
            print("프로젝트 저장 실패: \(error)")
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
    var errorDescription: String? {
        switch self {
        case .noPlayableMedia: "재생할 수 있는 영상 또는 사진을 가져오지 못했습니다."
        case .cannotReadSelectedMedia: "선택한 항목을 읽을 수 없습니다. 다른 영상이나 사진을 선택해 주세요."
        case .projectIndexUnavailable: "프로젝트 목록을 읽지 못했습니다. 기존 프로젝트를 보호하기 위해 새 프로젝트 저장을 중지했습니다."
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
