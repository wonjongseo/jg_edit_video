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

    func soundEffect(_ name: String, projectID: UUID) throws -> String {
        let options = ["팝","차임","클릭","스윕","띵","통통","알림","카운트"] + [
            "버튼 톡", "메뉴 선택", "토글 켜기", "토글 끄기", "확인 클릭",
            "맑은 종", "작은 종", "유리 종", "반짝 차임", "두 번 울림",
            "빠른 이동", "부드러운 이동", "상승 바람", "하강 바람", "짧은 스침",
            "통통 공", "가벼운 팝", "거품 팝", "높은 팝", "낮은 팝",
            "새 알림", "메시지", "주의 알림", "도착 알림", "완료 알림",
            "게임 시작", "점수 획득", "성공", "실패", "레벨 상승",
            "심장 박동", "긴장 신호", "낮은 울림", "미스터리", "서스펜스",
            "밝은 축하", "축포", "기쁨", "반짝임", "환호 신호",
            "카운트 하나", "카운트 둘", "카운트 셋", "준비", "출발",
            "로봇 신호", "디지털 펄스", "전자음", "레이저", "우주 신호"
        ]
        let index = options.firstIndex(of: name) ?? 0
        let filename = "frame_sfx_\(index).caf"
        let url = projectFile(filename, projectID: projectID)
        if FileManager.default.fileExists(atPath: url.path) { return filename }
        let rate = 44100.0
        let duration = index < 8 ? [0.16,0.8,0.05,0.55,0.45,0.32,0.65,0.42][index] : 0.12 + Double(index % 6) * 0.08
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
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
            return filename
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    // 외부 샘플 없이 합성한 짧은 배경 음악입니다.
    func builtInMusic(_ index: Int, projectID: UUID) throws -> String {
        let index = max(0, min(index, 49))
        let filename = "frame_bgm_v2_\(index).caf"
        let url = projectFile(filename, projectID: projectID)
        if FileManager.default.fileExists(atPath: url.path) { return filename }
        let rate = 22050.0
        let bpm = [90.0, 104, 120, 76, 110, 128, 96, 84, 116, 100, 140, 72][index % 12] + Double(index / 12) * 2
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
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
            return filename
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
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

    func projectFile(_ name: String, projectID: UUID) -> URL {
        root.appendingPathComponent(projectID.uuidString, isDirectory: true).appendingPathComponent(name)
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

    func createProject(from urls: [URL]) async throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        let project = EditProject(name: "새 프로젝트", clips: [])
        let folder = root.appendingPathComponent(project.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            var clips: [EditClip] = []
            for (index, source) in urls.enumerated() {
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                let asset = AVURLAsset(url: source)
                guard let video = try await asset.loadTracks(withMediaType: .video).first else { continue }
                let range = try await video.load(.timeRange)
                let start = range.start.seconds, duration = range.end.seconds
                guard start.isFinite, duration.isFinite, duration - start > 0.02 else { continue }
                let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
                let name = "clip_\(index)_\(UUID().uuidString).\(ext)"
                try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
                clips.append(EditClip(fileName: name, sourceDuration: duration, start: start, end: duration))
            }
            guard !clips.isEmpty else { throw ProjectError.noPlayableMedia }
            var result = project; result.clips = clips; save(result); return result
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }

    func createProject(from items: [PhotosPickerItem]) async throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var project = EditProject(name: "새 프로젝트", clips: [])
        project.clips = try await importClips(from: items, projectID: project.id)
        save(project)
        return project
    }

    func createProject(fromAssets assets: [PHAsset]) async throws -> EditProject {
        guard !indexLoadFailed else { throw ProjectError.projectIndexUnavailable }
        var project = EditProject(name: "새 프로젝트", clips: [])
        project.clips = try await importClips(fromAssets: assets, projectID: project.id)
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
