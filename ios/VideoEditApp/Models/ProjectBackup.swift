import Foundation
import CryptoKit
import UniformTypeIdentifiers

// 공통 교환 포맷: UTF-8 JSON manifest + 원본 바이트 스트림. 플랫폼 고유 경로를 저장하지 않습니다.
extension UTType {
    static let frameProject = UTType(exportedAs: "com.jongseowon.frameeditor.project", conformingTo: .data)
}

enum ProjectBackupError: LocalizedError {
    case unavailable, invalid, missing, changed, storage, busy, editingActive, uploadPending, unsupportedAssets
    var errorDescription: String? {
        let key: String
        switch self {
        case .unavailable: key = AppString.icloudBackupIsUnavailable.rawValue
        case .invalid: key = AppString.theBackupFileIsCorruptedOrItsVersionIsUnsupported.rawValue
        case .missing: key = AppString.aMediaFileRequiredForTheBackupIsMissing.rawValue
        case .changed: key = AppString.theProjectChangedDuringBackupTryAgain.rawValue
        case .storage: key = AppString.notEnoughStorageForBackupOrRestore.rawValue
        case .busy: key = AppString.anotherBackupOrRestoreIsInProgress.rawValue
        case .editingActive: key = AppString.finishEditingAndReturnHomeToRunSyncAndBackupTasks.rawValue
        case .uploadPending: key = AppString.theIcloudUploadIsNotComplete.rawValue
        case .unsupportedAssets: key = AppString.thisBuildLacksARequiredBuiltInStickerRestoreInTheFullBuild.rawValue
        }
        return FrameLocalization.text(key)
    }
}

struct ProjectBackupChunk: Codable, Equatable, Hashable, Sendable {
    let hash: String
    let length: Int
}

struct ProjectBackupFile: Codable, Equatable, Sendable {
    let name: String
    let length: UInt64
    let modified: Double
    let chunks: [ProjectBackupChunk]
}

struct ProjectBackupManifest: Codable, Identifiable, @unchecked Sendable {
    let formatVersion: Int
    let id: UUID
    let deviceID: UUID
    let createdAt: Date
    let project: EditProject
    let history: EditorHistory
    let cursor: Double
    let files: [ProjectBackupFile]

    var logicalBytes: UInt64 {
        files.reduce(0) { partial, file in
            let (sum, overflow) = partial.addingReportingOverflow(file.length)
            return overflow ? UInt64.max : sum
        }
    }

    var uniqueChunks: Set<ProjectBackupChunk> { Set(files.flatMap(\.chunks)) }

    func validate() throws {
        guard formatVersion == 1, project.schemaVersion == 1, !project.clips.isEmpty,
              cursor.isFinite, cursor >= 0, history.revision == project.historyRevision,
              files.count <= 100_000, logicalBytes < UInt64(Int64.max) else { throw ProjectBackupError.invalid }
        var names = Set<String>()
        var exactNames = Set<String>()
        var hashLengths: [String: Int] = [:]
        for file in files {
            guard ProjectBackupIO.safeName(file.name), file.modified.isFinite, file.length > 0,
                  names.insert(file.name.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  exactNames.insert(file.name).inserted, !file.chunks.isEmpty else { throw ProjectBackupError.invalid }
            var count: UInt64 = 0
            for chunk in file.chunks {
                guard ProjectBackupIO.safeHash(chunk.hash), (1...ProjectBackupIO.chunkSize).contains(chunk.length),
                      count <= file.length, UInt64(chunk.length) <= file.length - count else { throw ProjectBackupError.invalid }
                if let old = hashLengths[chunk.hash], old != chunk.length { throw ProjectBackupError.invalid }
                hashLengths[chunk.hash] = chunk.length
                count += UInt64(chunk.length)
            }
            guard count == file.length else { throw ProjectBackupError.invalid }
        }
        guard ProjectBackupInput.requiredFiles(project: project, history: history).isSubset(of: exactNames) else {
            throw ProjectBackupError.missing
        }
    }
}

// Codable 프로젝트 모델은 값 복사본이며 URL은 읽기 전용입니다. 메인 액터에서 캡처 후 작업 큐로 전달.
struct ProjectBackupInput: @unchecked Sendable {
    let project: EditProject
    let history: EditorHistory
    let cursor: Double
    let sources: [String: URL]

    static func requiredFiles(project: EditProject, history: EditorHistory) -> Set<String> {
        var result = Set<String>()
        func collect(_ clips: [EditClip], _ layers: [VideoLayer]?, _ cues: [AudioCue]?, _ overlays: [CanvasOverlay]?, _ music: String?) {
            for clip in clips + (layers ?? []).map(\.clip) {
                result.insert(clip.fileName)
                if let name = clip.interpolationOriginalFile { result.insert(name) }
                for angle in clip.multicam?.angles ?? [] { result.insert(angle.file) }
                if let name = clip.backgroundFile { result.insert(name) }
                if let name = clip.lutFile { result.insert(name) }
            }
            for cue in cues ?? [] {
                result.insert(cue.file)
                if let name = cue.pitchOriginalFile { result.insert(name) }
            }
            for overlay in overlays ?? [] {
                if let name = overlay.gifFile { result.insert(name) }
                if let name = overlay.fontFile { result.insert(name) }
            }
            if let music { result.insert(music) }
        }
        collect(project.clips, project.videoLayers, project.cues, project.overlays, project.musicFile)
        for snapshot in history.undo + history.redo {
            collect(snapshot.clips, snapshot.videoLayers, snapshot.cues, snapshot.overlays, snapshot.musicFile)
        }
        return result
    }
}

// UI actor는 불변 스냅샷과 경로만 제공하고, 반복적인 Undo JSON 및 파일 검사는 작업 큐에서 실행 가능.
struct ProjectBackupInputRequest: @unchecked Sendable {
    let project: EditProject
    let cursor: Double
    let folder: URL
    let historyURL: URL

    func load() throws -> ProjectBackupInput {
        try Task.checkCancellation()
        var history = EditorHistory()
        if let data = try? Data(contentsOf: historyURL),
           let decoded = try? JSONDecoder.projectDecoder.decode(EditorHistory.self, from: data),
           decoded.revision == project.historyRevision {
            history = EditorHistory(undo: Array(decoded.undo.suffix(50)), redo: Array(decoded.redo.suffix(50)), revision: decoded.revision)
        }
        guard history.revision == project.historyRevision else { throw ProjectBackupError.invalid }
        var names = ProjectBackupInput.requiredFiles(project: project, history: history)
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for url in urls where url.lastPathComponent.hasPrefix("font_") && ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            names.insert(url.lastPathComponent)
        }
        var sources: [String: URL] = [:]
        for name in names {
            try Task.checkCancellation()
            guard ProjectBackupIO.safeName(name) else { throw ProjectBackupError.invalid }
            let local = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: local.path) { sources[name] = local }
            else if let builtIn = StickerGIFLibrary.url(name) { sources[name] = builtIn }
            else { throw ProjectBackupError.missing }
        }
        return ProjectBackupInput(project: project, history: history, cursor: cursor, sources: sources)
    }
}

struct ProjectBackupRestore: @unchecked Sendable {
    let manifest: ProjectBackupManifest
    // 복원 검증이 끝난 임시 디렉터리. 설치 실패/취소 시 호출자가 제거합니다.
    let directory: URL
}

enum ProjectBackupIO {
    static let chunkSize = 8 * 1024 * 1024
    static let manifestLimit = 128 * 1024 * 1024
    static let magic = Data("FRAMEPK1".utf8)
    static let footerSize = 48

    static func safeName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255 &&
            !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
            !name.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }

    static func safeHash(_ hash: String) -> Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func stamp(_ url: URL) throws -> (length: UInt64, modified: Double) {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0,
              let date = info.contentModificationDate else { throw ProjectBackupError.missing }
        return (UInt64(size), date.timeIntervalSince1970)
    }

    static func manifestData(_ manifest: ProjectBackupManifest) throws -> Data {
        try manifest.validate()
        let data = try JSONEncoder.projectEncoder.encode(manifest)
        guard data.count <= manifestLimit else { throw ProjectBackupError.invalid }
        return data
    }

    static func decodeManifest(_ data: Data) throws -> ProjectBackupManifest {
        guard data.count <= manifestLimit else { throw ProjectBackupError.invalid }
        let manifest = try JSONDecoder.projectDecoder.decode(ProjectBackupManifest.self, from: data)
        try manifest.validate()
        return manifest
    }

    static func readExact(_ handle: FileHandle, count: Int) throws -> Data {
        var result = Data()
        while result.count < count {
            try Task.checkCancellation()
            guard let part = try handle.read(upToCount: count - result.count), !part.isEmpty else { throw ProjectBackupError.invalid }
            result.append(part)
        }
        return result
    }

    static func ensureSpace(_ bytes: UInt64, at url: URL) throws {
        let capacity = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let capacity, capacity >= 0, UInt64(capacity) < bytes { throw ProjectBackupError.storage }
    }

    // 한 번에 하나의 청크만 메모리에 읽고 해시화. 변경되지 않은 파일은 로컬 stamp와 기존 청크 목록 재사용.
    static func build(_ input: ProjectBackupInput, deviceID: UUID, previous: ProjectBackupManifest? = nil,
                      canReuse: (ProjectBackupChunk) throws -> Bool = { _ in false },
                      consume: (ProjectBackupChunk, Data) throws -> Void,
                      progress: (UInt64, UInt64) -> Void = { _, _ in }) throws -> ProjectBackupManifest {
        var stamps: [String: (length: UInt64, modified: Double)] = [:]
        var total: UInt64 = 0
        for (name, url) in input.sources {
            try Task.checkCancellation()
            guard safeName(name) else { throw ProjectBackupError.invalid }
            let stamp = try Self.stamp(url)
            let (sum, overflow) = total.addingReportingOverflow(stamp.length)
            guard !overflow, sum < UInt64(Int64.max) else { throw ProjectBackupError.invalid }
            total = sum; stamps[name] = stamp
        }
        let prior = Dictionary(uniqueKeysWithValues: (previous?.files ?? []).map { ($0.name, $0) })
        var files: [ProjectBackupFile] = []
        var done: UInt64 = 0
        for name in input.sources.keys.sorted() {
            try Task.checkCancellation()
            guard let source = input.sources[name], let stamp = stamps[name] else { throw ProjectBackupError.missing }
            if let old = prior[name], old.length == stamp.length, old.modified == stamp.modified,
               try old.chunks.allSatisfy(canReuse) {
                files.append(old); done += stamp.length; progress(done, total)
                continue
            }
            let handle = try FileHandle(forReadingFrom: source)
            var chunks: [ProjectBackupChunk] = []
            var remaining = stamp.length
            do {
                defer { try? handle.close() }
                while remaining > 0 {
                    try Task.checkCancellation()
                    let chunk = try autoreleasepool {
                        let data = try readExact(handle, count: Int(min(UInt64(chunkSize), remaining)))
                        let chunk = ProjectBackupChunk(hash: digest(data), length: data.count)
                        try consume(chunk, data)
                        return chunk
                    }
                    chunks.append(chunk)
                    remaining -= UInt64(chunk.length); done += UInt64(chunk.length)
                    progress(done, total)
                }
            }
            let final = try Self.stamp(source)
            guard final.length == stamp.length, final.modified == stamp.modified else { throw ProjectBackupError.changed }
            files.append(ProjectBackupFile(name: name, length: stamp.length, modified: stamp.modified, chunks: chunks))
        }
        // 재사용한 파일도 최종 stamp가 그대로인지 검사합니다.
        for (name, source) in input.sources {
            let final = try stamp(source)
            guard let old = stamps[name], final.length == old.length, final.modified == old.modified else { throw ProjectBackupError.changed }
        }
        let manifest = ProjectBackupManifest(formatVersion: 1, id: UUID(), deviceID: deviceID, createdAt: .now,
            project: input.project, history: input.history, cursor: input.cursor, files: files)
        try manifest.validate()
        return manifest
    }

    // FRAMEPK1 + 파일 이름 순서의 원본 바이트 + manifest JSON + BE UInt64 JSON 길이 + SHA256(JSON) + FRAMEPK1.
    // 동영상 재압축 없음, 64비트 파일 크기. 중단 시 .partial 제거, 완성 전 파일 공개 금지.
    static func export(_ input: ProjectBackupInput, to directory: URL, deviceID: UUID,
                       progress: (UInt64, UInt64) -> Void) throws -> URL {
        var total: UInt64 = 0
        for source in input.sources.values {
            let (sum, overflow) = total.addingReportingOverflow(try stamp(source).length)
            guard !overflow else { throw ProjectBackupError.invalid }
            total = sum
        }
        guard total < UInt64(Int64.max) else { throw ProjectBackupError.invalid }
        try ensureSpace(total + UInt64(manifestLimit + footerSize), at: directory)
        let token = UUID().uuidString
        let partial = directory.appendingPathComponent(".FRAME-\(token).partial")
        let target = directory.appendingPathComponent("FRAME-\(token).frameproject")
        guard FileManager.default.createFile(atPath: partial.path, contents: nil) else { throw ProjectBackupError.storage }
        defer { try? FileManager.default.removeItem(at: partial) }
        let handle = try FileHandle(forWritingTo: partial)
        do {
            defer { try? handle.close() }
            try handle.write(contentsOf: magic)
            let manifest = try build(input, deviceID: deviceID, consume: { _, data in try handle.write(contentsOf: data) }, progress: progress)
            let metadata = try manifestData(manifest)
            try handle.write(contentsOf: metadata)
            var size = UInt64(metadata.count).bigEndian
            try handle.write(contentsOf: withUnsafeBytes(of: &size) { Data($0) })
            try handle.write(contentsOf: Data(SHA256.hash(data: metadata)))
            try handle.write(contentsOf: magic)
            try handle.synchronize()
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: partial, to: target)
        return target
    }

    static func restoreArchive(_ archive: URL, staging: URL, progress: (UInt64, UInt64) -> Void) throws -> ProjectBackupRestore {
        _ = try stamp(archive)
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= UInt64(magic.count + footerSize) else { throw ProjectBackupError.invalid }
        try handle.seek(toOffset: 0)
        guard try readExact(handle, count: magic.count) == magic else { throw ProjectBackupError.invalid }
        try handle.seek(toOffset: size - UInt64(footerSize))
        let length = try readExact(handle, count: 8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let expectedHash = try readExact(handle, count: 32)
        guard try readExact(handle, count: magic.count) == magic,
              length <= UInt64(manifestLimit), length <= size - UInt64(magic.count + footerSize) else { throw ProjectBackupError.invalid }
        let offset = size - UInt64(footerSize) - length
        try handle.seek(toOffset: offset)
        let metadata = try readExact(handle, count: Int(length))
        guard Data(SHA256.hash(data: metadata)) == expectedHash else { throw ProjectBackupError.invalid }
        let manifest = try decodeManifest(metadata)
        guard manifest.logicalBytes == offset - UInt64(magic.count) else { throw ProjectBackupError.invalid }
        try handle.seek(toOffset: UInt64(magic.count))
        return try restore(manifest, staging: staging, read: { chunk in try readExact(handle, count: chunk.length) }, progress: progress)
    }

    static func restore(_ manifest: ProjectBackupManifest, staging: URL,
                        read: (ProjectBackupChunk) throws -> Data, progress: (UInt64, UInt64) -> Void) throws -> ProjectBackupRestore {
        try manifest.validate()
        let total = manifest.logicalBytes
        try ensureSpace(total, at: staging.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: staging) } }
        var done: UInt64 = 0
        for file in manifest.files {
            try Task.checkCancellation()
            let target = staging.appendingPathComponent(file.name)
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw ProjectBackupError.storage }
            let handle = try FileHandle(forWritingTo: target)
            do {
                defer { try? handle.close() }
                for chunk in file.chunks {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        let data = try read(chunk)
                        guard data.count == chunk.length, digest(data) == chunk.hash else { throw ProjectBackupError.invalid }
                        try handle.write(contentsOf: data)
                    }
                    done += UInt64(chunk.length); progress(done, total)
                }
                try handle.synchronize()
            }
        }
        try Task.checkCancellation()
        complete = true
        return ProjectBackupRestore(manifest: manifest, directory: staging)
    }
}
