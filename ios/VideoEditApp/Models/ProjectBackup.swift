import Foundation
import CryptoKit
import UniformTypeIdentifiers
import zlib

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
        let header = try readExact(handle, count: magic.count)
        if header.starts(with: [0x50, 0x4b, 0x03, 0x04]) {
            return try AndroidProjectZIP.restore(handle, size: size, staging: staging, progress: progress)
        }
        guard header == magic else { throw ProjectBackupError.invalid }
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

// Android의 ZIP 백업을 검증한 뒤 Apple의 기존 원자적 설치 경로에 전달합니다.
private enum AndroidProjectZIP {
    private static let manifestCap = 16 * 1024 * 1024
    private static let mediaCap: UInt64 = 20 * 1024 * 1024 * 1024

    private struct Entry {
        let name: String
        let method: UInt32
        let flags: UInt32
        let crc: UInt32
        let compressed: UInt64
        let original: UInt64
        let offset: UInt64
    }

    static func restore(_ handle: FileHandle, size: UInt64, staging: URL,
                        progress: (UInt64, UInt64) -> Void) throws -> ProjectBackupRestore {
        let (entries, directoryOffset) = try readDirectory(handle, size: size)
        guard let metadata = entries.first(where: { $0.name == "project.json" }),
              metadata.original <= UInt64(manifestCap) else { throw ProjectBackupError.invalid }
        var json = Data()
        try extract(metadata, from: handle, before: directoryOffset) { json.append($0) }
        let (project, history, cursor) = try decode(json)
        let expected = ProjectBackupInput.requiredFiles(project: project, history: history)
        let media = entries.filter { $0.name != "project.json" }
        let names = Set(media.map { String($0.name.dropFirst(6)) })
        guard names == expected else { throw ProjectBackupError.missing }
        var total: UInt64 = 0
        for entry in media {
            guard entry.original <= mediaCap - total else { throw ProjectBackupError.invalid }
            total += entry.original
        }
        try ProjectBackupIO.ensureSpace(total, at: staging.deletingLastPathComponent())

        let manager = FileManager.default
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        var complete = false
        defer { if !complete { try? manager.removeItem(at: staging) } }
        var sources: [String: URL] = [:]
        var done: UInt64 = 0
        for entry in media {
            let name = String(entry.name.dropFirst(6))
            let url = staging.appendingPathComponent(name)
            guard manager.createFile(atPath: url.path, contents: nil) else { throw ProjectBackupError.storage }
            let output = try FileHandle(forWritingTo: url)
            defer { try? output.close() }
            try extract(entry, from: handle, before: directoryOffset) { data in
                try output.write(contentsOf: data)
                done += UInt64(data.count)
                progress(done, total)
            }
            try output.synchronize()
            sources[name] = url
        }
        let input = ProjectBackupInput(project: project, history: history, cursor: cursor, sources: sources)
        let manifest = try ProjectBackupIO.build(input, deviceID: UUID(), consume: { _, _ in })
        try Task.checkCancellation()
        complete = true
        return ProjectBackupRestore(manifest: manifest, directory: staging)
    }

    private static func readDirectory(_ handle: FileHandle, size: UInt64) throws -> ([Entry], UInt64) {
        guard size >= 22 else { throw ProjectBackupError.invalid }
        let tailSize = Int(min(size, 65_557))
        try handle.seek(toOffset: size - UInt64(tailSize))
        let tail = try ProjectBackupIO.readExact(handle, count: tailSize)
        guard let footer = (0...(tailSize - 22)).reversed().first(where: {
            field(tail, $0, 4) == 0x06054b50 && $0 + 22 + Int(field(tail, $0 + 20, 2)) == tailSize
        }) else { throw ProjectBackupError.invalid }
        let footerOffset = size - UInt64(tailSize - footer)
        let count32 = field(tail, footer + 10, 2)
        let size32 = field(tail, footer + 12, 4)
        let offset32 = field(tail, footer + 16, 4)
        guard field(tail, footer + 4, 4) == 0, field(tail, footer + 8, 2) == count32
        else { throw ProjectBackupError.invalid }

        var count = UInt64(count32)
        var directorySize = UInt64(size32)
        var offset = UInt64(offset32)
        var directoryEnd = footerOffset
        if footerOffset >= 20 {
            try handle.seek(toOffset: footerOffset - 20)
            let locator = try ProjectBackupIO.readExact(handle, count: 20)
            if field(locator, 0, 4) == 0x07064b50 {
                let extendedOffset = field64(locator, 8)
                guard field(locator, 4, 4) == 0, field(locator, 16, 4) == 1,
                      extendedOffset <= footerOffset - 20, footerOffset - 20 - extendedOffset >= 56
                else { throw ProjectBackupError.invalid }
                try handle.seek(toOffset: extendedOffset)
                let record = try ProjectBackupIO.readExact(handle, count: 56)
                let recordSize = field64(record, 4)
                guard field(record, 0, 4) == 0x06064b50, recordSize >= 44,
                      recordSize == footerOffset - 20 - extendedOffset - 12,
                      field(record, 16, 4) == 0, field(record, 20, 4) == 0,
                      field64(record, 24) == field64(record, 32)
                else { throw ProjectBackupError.invalid }
                count = field64(record, 32)
                directorySize = field64(record, 40)
                offset = field64(record, 48)
                directoryEnd = extendedOffset
                guard count32 == UInt16.max || count == count32,
                      size32 == UInt32.max || directorySize == size32,
                      offset32 == UInt32.max || offset == offset32
                else { throw ProjectBackupError.invalid }
            }
        }
        guard (1...4097).contains(count), offset <= directoryEnd, directorySize == directoryEnd - offset
        else { throw ProjectBackupError.invalid }

        try handle.seek(toOffset: offset)
        var entries: [Entry] = []
        var names = Set<String>()
        for _ in 0..<Int(count) {
            let position = try handle.offset()
            guard position <= directoryEnd, directoryEnd - position >= 46 else { throw ProjectBackupError.invalid }
            let item = try ProjectBackupIO.readExact(handle, count: 46)
            let flags = field(item, 8, 2)
            let method = field(item, 10, 2)
            let nameLength = Int(field(item, 28, 2))
            let extraLength = Int(field(item, 30, 2))
            let commentLength = UInt64(field(item, 32, 2))
            let compressed32 = field(item, 20, 4)
            let original32 = field(item, 24, 4)
            let localOffset32 = field(item, 42, 4)
            guard field(item, 0, 4) == 0x02014b50, field(item, 34, 2) == 0,
                  flags & ~UInt32(0x080e) == 0, [0, 8].contains(method), (1...261).contains(nameLength),
                  UInt64(nameLength + extraLength) + commentLength <= directoryEnd - position - 46
            else { throw ProjectBackupError.invalid }
            let nameData = try ProjectBackupIO.readExact(handle, count: nameLength)
            guard let name = String(data: nameData, encoding: .utf8),
                  name == "project.json" || (name.hasPrefix("media/") && ProjectBackupIO.safeName(String(name.dropFirst(6)))),
                  names.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted
            else { throw ProjectBackupError.invalid }
            let extra = try ProjectBackupIO.readExact(handle, count: extraLength)
            let (original, compressed, localOffset) = try entrySizes(extra, original32, compressed32, localOffset32)
            guard original > 0, original <= mediaCap, localOffset < offset else { throw ProjectBackupError.invalid }
            try handle.seek(toOffset: try handle.offset() + commentLength)
            entries.append(Entry(name: name, method: method, flags: flags, crc: field(item, 16, 4),
                                 compressed: compressed, original: original, offset: localOffset))
        }
        guard try handle.offset() == directoryEnd else { throw ProjectBackupError.invalid }
        return (entries, offset)
    }

    private static func entrySizes(_ extra: Data, _ original: UInt32, _ compressed: UInt32,
                                   _ offset: UInt32) throws -> (UInt64, UInt64, UInt64) {
        let legacy = [original, compressed, offset]
        if !legacy.contains(UInt32.max) { return (UInt64(original), UInt64(compressed), UInt64(offset)) }
        var position = 0
        while position + 4 <= extra.count {
            let id = field(extra, position, 2)
            let end = position + 4 + Int(field(extra, position + 2, 2))
            guard end <= extra.count else { throw ProjectBackupError.invalid }
            if id == 1 {
                var next = position + 4
                let values = try legacy.map { value -> UInt64 in
                    if value != UInt32.max { return UInt64(value) }
                    guard end - next >= 8 else { throw ProjectBackupError.invalid }
                    defer { next += 8 }
                    return field64(extra, next)
                }
                return (values[0], values[1], values[2])
            }
            position = end
        }
        throw ProjectBackupError.invalid
    }

    private static func extract(_ entry: Entry, from handle: FileHandle, before limit: UInt64,
                                consume: (Data) throws -> Void) throws {
        guard entry.offset < limit, limit - entry.offset >= 30 else { throw ProjectBackupError.invalid }
        try handle.seek(toOffset: entry.offset)
        let local = try ProjectBackupIO.readExact(handle, count: 30)
        let nameLength = Int(field(local, 26, 2))
        guard field(local, 0, 4) == 0x04034b50, field(local, 6, 2) == entry.flags,
              field(local, 8, 2) == entry.method, nameLength == entry.name.utf8.count,
              try ProjectBackupIO.readExact(handle, count: nameLength) == Data(entry.name.utf8)
        else { throw ProjectBackupError.invalid }
        let start = try handle.offset() + UInt64(field(local, 28, 2))
        guard start <= limit, entry.compressed <= limit - start else { throw ProjectBackupError.invalid }
        try handle.seek(toOffset: start)
        var written: UInt64 = 0
        var crc = crc32(0, nil, 0)
        func emit(_ data: Data) throws {
            written += UInt64(data.count)
            guard written <= entry.original else { throw ProjectBackupError.invalid }
            crc = data.withUnsafeBytes { crc32(crc, $0.bindMemory(to: UInt8.self).baseAddress, uInt(data.count)) }
            try consume(data)
        }

        var remaining = entry.compressed
        if entry.method == 0 {
            while remaining > 0 {
                let data = try ProjectBackupIO.readExact(handle, count: Int(min(remaining, 65_536)))
                remaining -= UInt64(data.count)
                try emit(data)
            }
        } else {
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
            else { throw ProjectBackupError.invalid }
            defer { inflateEnd(&stream) }
            var output = [UInt8](repeating: 0, count: 65_536)
            var ended = false
            while remaining > 0 && !ended {
                var data = try ProjectBackupIO.readExact(handle, count: Int(min(remaining, 65_536)))
                remaining -= UInt64(data.count)
                try data.withUnsafeMutableBytes { input in
                    stream.next_in = input.bindMemory(to: UInt8.self).baseAddress
                    stream.avail_in = uInt(input.count)
                    repeat {
                        try Task.checkCancellation()
                        let capacity = output.count
                        let status = output.withUnsafeMutableBufferPointer { buffer in
                            stream.next_out = buffer.baseAddress
                            stream.avail_out = uInt(capacity)
                            return inflate(&stream, remaining == 0 ? Z_FINISH : Z_NO_FLUSH)
                        }
                        let count = capacity - Int(stream.avail_out)
                        if count > 0 { try emit(Data(output.prefix(count))) }
                        ended = status == Z_STREAM_END
                        guard ended || status == Z_OK || (status == Z_BUF_ERROR && count > 0)
                        else { throw ProjectBackupError.invalid }
                    } while !ended && (stream.avail_in > 0 || remaining == 0)
                }
            }
            guard ended, remaining == 0, stream.avail_in == 0 else { throw ProjectBackupError.invalid }
        }
        guard written == entry.original, crc == entry.crc else { throw ProjectBackupError.invalid }
    }

    private static func field(_ data: Data, _ offset: Int, _ count: Int) -> UInt32 {
        (0..<count).reduce(UInt32(0)) { $0 | UInt32(data[offset + $1]) << ($1 * 8) }
    }

    private static func field64(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(field(data, offset, 4)) | UInt64(field(data, offset + 4, 4)) << 32
    }

    private static func decode(_ data: Data) throws -> (EditProject, EditorHistory, Double) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["format"] as? String == "frame-project-backup",
              let version = root["version"] as? Int, (1...2).contains(version),
              let project = root["project"] as? [String: Any], project["schemaVersion"] as? Int == 1,
              let idString = project["id"] as? String, let id = UUID(uuidString: idString),
              let name = project["name"] as? String
        else { throw ProjectBackupError.invalid }
        let allowed: Set<String> = ["id", "schemaVersion", "name", "createdAt", "modifiedAt", "clips",
            "textOverlays", "audio", "videoLayers", "exportOptions", "proxySources", "canvasRatio", "multicamGroups",
            "defaultTextPosition", "recentTemplateId", "tracks", "compoundGroups"]
        guard Set(project.keys).isSubset(of: allowed) else { throw ProjectBackupError.invalid }
        try requireEmpty(project, ["textOverlays", "videoLayers", "multicamGroups", "compoundGroups"])
        var laneIDs: [String: UUID] = [:]
        let (cues, trackOrder) = try audio(project, laneIDs: &laneIDs)
        let defaultExport: [String: Any] = ["height": 1080, "fpsLimit": 0, "bitrateMbps": 12, "codec": "h264", "colorMode": "sdr"]
        if let export = project["exportOptions"] as? [String: Any] {
            try requireDefaults(export, defaultExport)
        }
        let revision = UUID()
        let model = EditProject(id: id, name: name, historyRevision: revision, clips: try clips(project),
                                canvas: project["canvasRatio"] as? String, cues: cues, timelineTrackOrder: trackOrder,
                                recentTemplateID: project["recentTemplateId"] as? String,
                                defaultTextPosition: try position(project))
        var history = EditorHistory(revision: revision)
        let cursor: Double
        if version == 2 {
            guard let state = root["history"] as? [String: Any], let saved = root["cursor"] as? Double,
                  saved.isFinite, saved >= 0 else { throw ProjectBackupError.invalid }
            func snapshots(_ key: String) throws -> [EditorSnapshot] {
                guard let list = state[key] as? [[String: Any]], list.count <= 50 else { throw ProjectBackupError.invalid }
                return try list.map { item in
                    let supported: Set<String> = ["clips", "textOverlays", "audio", "videoLayers", "exportOptions", "canvasRatio",
                        "multicamGroups", "defaultTextPosition", "recentTemplateId", "tracks", "compoundGroups", "proxySources"]
                    guard Set(item.keys).isSubset(of: supported) else { throw ProjectBackupError.invalid }
                    try requireEmpty(item, ["textOverlays", "videoLayers", "multicamGroups", "compoundGroups"])
                    if let export = item["exportOptions"] as? [String: Any] { try requireDefaults(export, defaultExport) }
                    let (savedCues, savedOrder) = try audio(item, fallback: project, laneIDs: &laneIDs)
                    return EditorSnapshot(clips: try clips(item), canvas: item["canvasRatio"] as? String ?? model.canvas,
                                          cues: savedCues, timelineTrackOrder: savedOrder,
                                          recentTemplateID: item["recentTemplateId"] as? String ?? model.recentTemplateID,
                                          defaultTextPosition: try position(item) ?? model.defaultTextPosition, name: name)
                }
            }
            history.undo = try snapshots("undo")
            history.redo = try snapshots("redo")
            cursor = saved
        } else {
            cursor = 0
        }
        return (model, history, min(cursor, model.duration))
    }

    private static func audio(_ json: [String: Any], fallback: [String: Any] = [:],
                              laneIDs: inout [String: UUID]) throws -> ([AudioCue]?, [String]?) {
        let rawAudio = json["audio"] ?? fallback["audio"] ?? []
        let rawTracks = json["tracks"] ?? fallback["tracks"] ?? [:]
        guard let items = rawAudio as? [[String: Any]], items.count <= 4096,
              let tracks = rawTracks as? [String: Any],
              Set(tracks.keys).isSubset(of: ["assignments", "states", "order"]),
              let assignments = (tracks["assignments"] ?? [:]) as? [String: String],
              let states = (tracks["states"] ?? [:]) as? [String: Any], states.isEmpty,
              let order = (tracks["order"] ?? []) as? [String]
        else { throw ProjectBackupError.invalid }

        var ids = Set<UUID>()
        var rawIDs: [String] = []
        var cues = try items.map { item -> AudioCue in
            let supported: Set<String> = ["id", "fileName", "name", "sourceDuration", "sourceStart", "sourceEnd",
                "start", "speed", "volume", "noiseThreshold", "pitchSemitones", "fadeIn", "fadeOut",
                "voice", "duckUnderVoice", "gainKeys"]
            guard Set(item.keys).isSubset(of: supported),
                  let rawID = item["id"] as? String, let id = UUID(uuidString: rawID), ids.insert(id).inserted,
                  let file = item["fileName"] as? String, ProjectBackupIO.safeName(file),
                  let label = item["name"] as? String, let duration = item["sourceDuration"] as? Double, duration.isFinite
            else { throw ProjectBackupError.invalid }
            let sourceStart = item["sourceStart"] as? Double ?? 0
            let sourceEnd = item["sourceEnd"] as? Double ?? duration
            let start = item["start"] as? Double ?? 0
            let speed = item["speed"] as? Double ?? 1
            let volume = item["volume"] as? Double ?? 1
            let fadeIn = item["fadeIn"] as? Double ?? 0
            let fadeOut = item["fadeOut"] as? Double ?? 0
            let length = sourceEnd - sourceStart
            guard sourceStart >= 0, length > 0, sourceEnd <= duration, start.isFinite, start >= 0,
                  (0.25...4).contains(speed), (0...1).contains(volume),
                  fadeIn >= 0, fadeOut >= 0, fadeIn + fadeOut <= length / speed,
                  (item["noiseThreshold"] as? Double ?? 0) == 0,
                  (item["pitchSemitones"] as? Double ?? 0) == 0, (item["duckUnderVoice"] as? Bool ?? false) == false,
                  let keys = (item["gainKeys"] ?? []) as? [[String: Double]]
            else { throw ProjectBackupError.invalid }

            var cue = AudioCue(id: id, file: file, label: label, start: start, sourceStart: sourceStart,
                               length: length, speed: speed, volume: Float(volume))
            cue.fadeInDuration = fadeIn > 0 ? fadeIn : nil
            cue.fadeOutDuration = fadeOut > 0 ? fadeOut : nil
            cue.kind = item["voice"] as? Bool == true ? "voice" : nil
            var keyTimes = Set<Double>()
            cue.volumePoints = try keys.isEmpty ? nil : keys.map { key in
                guard Set(key.keys) == ["time", "gain"], let time = key["time"], let gain = key["gain"],
                      (sourceStart...sourceEnd).contains(time), (0...volume).contains(gain), keyTimes.insert(time).inserted
                else { throw ProjectBackupError.invalid }
                return AudioVolumePoint(sourceTime: time, value: volume == 0 ? 0 : gain / volume)
            }
            rawIDs.append(rawID)
            return cue
        }

        guard Set(assignments.keys).isSubset(of: Set(rawIDs)), Set(order).count == order.count
        else { throw ProjectBackupError.invalid }
        var rows: [String: [Int]] = [:]
        var rowOrder: [String] = []
        let indices = cues.indices.sorted {
            let first = assignments[rawIDs[$0]] != nil
            let second = assignments[rawIDs[$1]] != nil
            if first != second { return first }
            if cues[$0].start != cues[$1].start { return cues[$0].start < cues[$1].start }
            return $0 < $1
        }
        func fits(_ index: Int, _ row: String) -> Bool {
            let cue = cues[index]
            let end = cue.start + (cue.length ?? 0) / cue.speed
            return rows[row, default: []].allSatisfy { existing in
                let other = cues[existing]
                let otherEnd = other.start + (other.length ?? 0) / other.speed
                return end <= other.start + 0.000001 || otherEnd <= cue.start + 0.000001
            }
        }
        for index in indices {
            let row: String
            if let assigned = assignments[rawIDs[index]] {
                guard assigned.hasPrefix("audio:"), fits(index, assigned) else { throw ProjectBackupError.invalid }
                row = assigned
            } else {
                var number = 0
                while !fits(index, "audio:\(number)") { number += 1 }
                row = "audio:\(number)"
            }
            if rows[row] == nil { rowOrder.append(row) }
            rows[row, default: []].append(index)
            let lane = laneIDs[row] ?? UUID()
            laneIDs[row] = lane
            cues[index].trackID = lane
        }
        guard order.allSatisfy({ rows[$0] != nil }) else { throw ProjectBackupError.invalid }
        let orderedIDs = (order + rowOrder.filter { !order.contains($0) }).compactMap { laneIDs[$0] }
        return (cues.isEmpty ? nil : cues, orderedIDs.isEmpty ? nil : orderedIDs.map { TrackKind.cue($0).storageID })
    }

    private static func requireEmpty(_ json: [String: Any], _ keys: [String]) throws {
        for key in keys where json[key] != nil {
            guard (json[key] as? [Any])?.isEmpty == true else { throw ProjectBackupError.invalid }
        }
    }

    private static func requireDefaults(_ json: [String: Any], _ defaults: [String: Any]) throws {
        for (key, value) in json {
            guard let expected = defaults[key] as? NSObject, expected.isEqual(value)
            else { throw ProjectBackupError.invalid }
        }
    }

    private static func position(_ json: [String: Any]) throws -> ProjectTextPosition? {
        guard let value = json["defaultTextPosition"] else { return nil }
        guard let fields = value as? [String: Any], let x = fields["x"] as? Double, let y = fields["y"] as? Double,
              let position = ProjectTextPosition(x: x, y: y) else { throw ProjectBackupError.invalid }
        return position
    }

    private static func clips(_ json: [String: Any]) throws -> [EditClip] {
        guard let entries = json["clips"] as? [[String: Any]], (1...4096).contains(entries.count)
        else { throw ProjectBackupError.invalid }
        var ids = Set<UUID>()
        return try entries.map { item in
            let supported: Set<String> = ["id", "fileName", "sourceDuration", "start", "end", "speed",
                "appearance", "isImage", "originalAudioDetached"]
            guard Set(item.keys).isSubset(of: supported), item["isImage"] as? Bool != true
            else { throw ProjectBackupError.invalid }
            guard let rawID = item["id"] as? String, let id = UUID(uuidString: rawID), ids.insert(id).inserted,
                  let file = item["fileName"] as? String, ProjectBackupIO.safeName(file),
                  let duration = item["sourceDuration"] as? Double, let start = item["start"] as? Double,
                  let end = item["end"] as? Double, let speed = item["speed"] as? Double,
                  duration.isFinite, start >= 0, end > start, end <= duration, (0.25...10).contains(speed)
            else { throw ProjectBackupError.invalid }
            var clip = EditClip(id: id, fileName: file, sourceDuration: duration, start: start, end: end, speed: speed)
            clip.originalAudioDetached = item["originalAudioDetached"] as? Bool
            if var appearance = item["appearance"] as? [String: Any] {
                let pose = appearance.removeValue(forKey: "pose") as? [String: Any] ?? [:]
                var staticPose = pose
                let rotation = staticPose.removeValue(forKey: "rotation") as? Double ?? 0
                try requireDefaults(staticPose, ["x": 0, "y": 0, "scale": 1, "anchorX": 0.5, "anchorY": 0.5,
                                                "scaleX": 1, "scaleY": 1, "opacity": 1])
                let mirror = appearance.removeValue(forKey: "mirror") as? Bool ?? false
                let volume = appearance.removeValue(forKey: "volume") as? Double ?? 1
                guard rotation.isFinite, (-360...360).contains(rotation), (0...2).contains(volume)
                else { throw ProjectBackupError.invalid }
                try requireDefaults(appearance, ["keys": [], "fillCanvas": false, "filter": "none", "brightness": 0,
                    "contrast": 0, "lutIntensity": 1, "blur": 0, "mosaic": 0, "mosaicRegions": [], "mask": "none",
                    "animationIn": "none", "animationOut": "none", "animationSeconds": 0.5, "animationLoop": "none",
                    "transition": "none", "transitionSeconds": 0.5, "fadeIn": 0, "fadeOut": 0, "noiseThreshold": 0,
                    "pitchSemitones": 0, "originalGainKeys": [], "videoEffects": []])
                clip.rotationDegrees = rotation == 0 ? nil : rotation
                clip.mirrored = mirror ? true : nil
                clip.volume = volume == 1 ? nil : Float(volume)
            }
            return clip
        }
    }
}
