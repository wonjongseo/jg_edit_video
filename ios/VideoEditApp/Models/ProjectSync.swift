import Foundation

// DATA-003: 동기화는 백업과 별개인 변경 불가능한 버전 DAG. 시계는 UI/휴지통에만 사용.
struct ProjectSyncRevision: Codable, Identifiable, Equatable, Sendable {
    static let format = 1
    let formatVersion: Int
    let id: UUID
    let projectID: UUID
    let deviceID: UUID
    let deviceKind: String?
    let parents: [UUID]
    let createdAt: Date
    let name: String
    let bytes: UInt64
    let manifestID: UUID
    let deleted: Bool

    init(id: UUID = UUID(), projectID: UUID, deviceID: UUID, parents: [UUID], name: String,
         bytes: UInt64, manifestID: UUID, deleted: Bool = false, createdAt: Date = .now, deviceKind: String? = nil) {
        formatVersion = Self.format; self.id = id; self.projectID = projectID; self.deviceID = deviceID
        self.parents = parents; self.name = name; self.bytes = bytes; self.manifestID = manifestID
        self.deleted = deleted; self.createdAt = Date(timeIntervalSince1970: floor(createdAt.timeIntervalSince1970))
        self.deviceKind = deviceKind
    }

    func validate() throws {
        guard formatVersion == Self.format, !name.isEmpty, name.utf8.count <= 16_384,
              bytes < UInt64(Int64.max), parents.count <= 1024,
              Set(parents).count == parents.count, !parents.contains(id),
              createdAt.timeIntervalSince1970.isFinite, !deleted || !parents.isEmpty else { throw ProjectBackupError.invalid }
    }

    var inTrash: Bool { deleted && Date().timeIntervalSince(createdAt) < 30 * 86_400 }
    var displayDevice: String {
        // 개인 기기명은 전송하지 않으며 이전 버전은 식별자로 표시한다.
        if let deviceKind, ["iPhone", "iPad", "Mac"].contains(deviceKind) { return deviceKind }
        return String(deviceID.uuidString.prefix(8))
    }
}

struct ProjectSyncGraph: Sendable, Identifiable, Equatable {
    var id: UUID? { revisions.first?.projectID }
    let revisions: [ProjectSyncRevision]
    let complete: Bool
    let heads: [ProjectSyncRevision]

    init(_ items: [ProjectSyncRevision]) {
        // 미조회 부모, 중복 ID, 다른 프로젝트 부모, 순환은 결코 삭제/최신 버전으로 해석하지 않는다.
        var byID: [UUID: ProjectSyncRevision] = [:]
        var valid = true
        for item in items {
            if (try? item.validate()) == nil || byID[item.id] != nil { valid = false }
            byID[item.id] = item
        }
        let projectID = items.first?.projectID
        var waiting: [UUID: Int] = [:]
        var children: [UUID: [UUID]] = [:]
        var referenced = Set<UUID>()
        var queue: [UUID] = []
        for item in byID.values {
            if item.projectID != projectID { valid = false }
            waiting[item.id] = item.parents.count
            if item.parents.isEmpty { queue.append(item.id) }
            for parent in item.parents {
                if byID[parent]?.projectID != item.projectID { valid = false }
                children[parent, default: []].append(item.id)
                referenced.insert(parent)
            }
        }
        var cursor = 0
        while cursor < queue.count {
            let parent = queue[cursor]; cursor += 1
            for child in children[parent] ?? [] {
                waiting[child, default: 0] -= 1
                if waiting[child] == 0 { queue.append(child) }
            }
        }
        complete = valid && queue.count == byID.count
        revisions = items.sorted { $0.createdAt > $1.createdAt }
        heads = complete ? items.filter { !referenced.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString } : []
    }

    // 변경 순서는 createdAt 비교가 아니라 조상 관계로만 확정한다.
    func descends(_ revision: UUID, from base: UUID) -> Bool {
        guard complete else { return false }
        let byID = Dictionary(uniqueKeysWithValues: revisions.map { ($0.id, $0) })
        var pending = [revision], visited = Set<UUID>()
        while let id = pending.popLast() {
            if id == base { return true }
            if visited.insert(id).inserted { pending.append(contentsOf: byID[id]?.parents ?? []) }
        }
        return false
    }
}

struct ProjectSyncLink: Codable, Equatable, Sendable {
    var base: UUID? = nil
    var fingerprint: String? = nil
    // 삭제 head와 실제 기기에 남은 미디어의 기준 버전은 다를 수 있다.
    var contentRevision: UUID? = nil
    var trashDate: Date? = nil
    var pendingDelete = false
    var pendingRestore = false
    var pendingRevision: ProjectSyncRevision? = nil
    var pendingFingerprint: String? = nil
    // 기존 ledger에 이 키가 없어도 활성 상태로 읽습니다.
    var paused: Bool? = nil
    var lastSyncedAt: Date? = nil
    var isPaused: Bool { paused == true }
}

enum ProjectSyncMode: String, Codable, CaseIterable, Hashable {
    case automatic, manual
}

// 백업과 독립된 기기별 설정. 기존 ledger에는 키가 없어도 자동 모드로 읽습니다.
struct ProjectSyncPreferences: Codable, Equatable {
    var mode: ProjectSyncMode = .automatic
    var wifiOnly = true
    var chargingOnly = false
    // v1.1.85 저장 키 유지. 이제 신규 원격 프로젝트를 미리 보관할지에만 적용.
    var autoDownload = false
    var autoConnectNew: Bool? = nil
    var connectsNewProjects: Bool { autoConnectNew == true }

    // OS/네트워크 상태는 호출자가 공급하므로 정책 자체를 기기 없이 검증할 수 있습니다.
    func waitReason(editing: Bool, connected: Bool, unmetered: Bool, lowPower: Bool,
                    hot: Bool, charging: Bool, supportsCharging: Bool, automatic: Bool) -> String? {
        if editing { return AppString.waitingForEditingToFinish.rawValue }
        if !connected { return AppString.waitingForANetworkConnection.rawValue }
        if wifiOnly && !unmetered { return AppString.waitingForWiFi.rawValue }
        if automatic && lowPower { return AppString.waitingForLowPowerModeToEnd.rawValue }
        if automatic && hot { return AppString.waitingForDeviceToCoolDown.rawValue }
        if chargingOnly && supportsCharging && !charging { return AppString.waitingForCharging.rawValue }
        return nil
    }
}

struct ProjectSyncLedger: Codable {
    var enabled = false
    var account: Data? = nil
    var links: [UUID: ProjectSyncLink] = [:]
    var detached: Set<UUID> = []
    var preferences: ProjectSyncPreferences? = nil
    // 명시적 로컬 제거는 공유 해제가 아니며 자동 보관에서도 제외합니다.
    var localStorageExceptions: Set<UUID>? = nil
    var syncPreferences: ProjectSyncPreferences { preferences ?? ProjectSyncPreferences() }
    var automaticEnabled: Bool { enabled && syncPreferences.mode == .automatic }
    func shouldKeepRemote(_ id: UUID) -> Bool {
        automaticEnabled && syncPreferences.autoDownload &&
            !(localStorageExceptions ?? []).contains(id) &&
            !detached.contains(id) && links[id]?.isPaused != true
    }
    mutating func setStorageException(_ id: UUID, _ excluded: Bool) {
        var ids = localStorageExceptions ?? []
        if excluded { ids.insert(id) } else { ids.remove(id) }
        localStorageExceptions = ids
    }

    mutating func connectNewProject(_ id: UUID) {
        guard enabled, syncPreferences.connectsNewProjects, links[id] == nil,
              !detached.contains(id) else { return }
        setProjectEnabled(id, value: true)
    }

    func projectEnabled(_ id: UUID) -> Bool { links[id]?.isPaused == false }
    var activeProjectIDs: [UUID] {
        links.keys.filter { projectEnabled($0) }.sorted { $0.uuidString < $1.uuidString }
    }

    // OFF는 삭제/연결 초기화가 아니라 보존된 가지의 일시 중지입니다.
    mutating func setProjectEnabled(_ id: UUID, value: Bool) {
        if value {
            detached.remove(id)
            var link = links[id] ?? ProjectSyncLink()
            link.paused = nil
            links[id] = link
        } else if var link = links[id] {
            link.paused = true
            links[id] = link
        }
    }
}

// 한 번에 하나의 프로젝트 작업만 수행하며 OFF→ON이 빠르게 이어져도
// 취소된 이전 작업이 새 상태의 ledger를 확정하지 못하도록 합니다.
struct ProjectSyncWorkGate: Equatable {
    private(set) var projectID: UUID?
    private(set) var interrupted = false

    mutating func begin(_ id: UUID) {
        projectID = id; interrupted = false
    }
    mutating func interrupt(_ id: UUID) -> Bool {
        guard projectID == id else { return false }
        interrupted = true
        return true
    }
    func permits(_ id: UUID) -> Bool { projectID == id && !interrupted }
    mutating func finish() { projectID = nil; interrupted = false }
}

enum ProjectSyncWorkInterruption: Error { case paused }

enum ProjectSyncUploadState: Equatable, Sendable {
    case waiting, uploading, uploaded

    // 모든 파일이 확인되기 전에는 완료/다운로드 가능으로 확정하지 않습니다.
    static func combined(_ lhs: Self, _ rhs: Self) -> Self {
        if lhs == .uploading || rhs == .uploading { return .uploading }
        if lhs == .waiting || rhs == .waiting { return .waiting }
        return .uploaded
    }
}

enum ProjectSyncStatus: String {
    case notLinked
    case paused
    case syncing
    case failed
    case waiting
    case conflict
    case remoteUpdate
    case complete
    var titleKey: AppString {
        switch self {
        case .notLinked: return .excludedFromSync
        case .paused: return .syncPaused
        case .syncing: return .syncing
        case .failed: return .syncFailed
        case .waiting: return .waitingToSync
        case .conflict: return .reviewEditVersions
        case .remoteUpdate: return .syncNeeded
        case .complete: return .synced
        }
    }
    var displayKey: String { titleKey.rawValue }

    static func preliminary(link: ProjectSyncLink?, enabled: Bool, working: Bool,
                            upload: ProjectSyncUploadState?, failed: Bool) -> Self? {
        guard let link else { return .notLinked }
        if !enabled || link.isPaused { return .paused }
        if working { return .syncing }
        if failed { return .failed }
        if link.pendingRevision != nil, upload == .uploading { return .syncing }
        return nil
    }
}

// Bound an explicit sync request without discarding staged revisions.
struct ProjectSyncStallWatch {
    private var lastProgress: Date
    let timeout: TimeInterval

    init(now: Date = .now, timeout: TimeInterval = 120) {
        self.lastProgress = now
        self.timeout = timeout
    }

    mutating func progress(now: Date = .now) { lastProgress = now }
    func expired(now: Date = .now) -> Bool { now.timeIntervalSince(lastProgress) >= timeout }
}

enum ProjectSyncIO {
    static let suffix = ".framesync.json"
    static let recordLimit = 256 * 1024

    // DATA-002 전체 백업 삭제로 동기화 데이터가 사라지지 않도록 독립 저장소를 사용.
    static func root(account: Data) throws -> URL {
        guard let token = FileManager.default.ubiquityIdentityToken,
              let expected = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(account), token.isEqual(expected),
              let container = FileManager.default.url(forUbiquityContainerIdentifier: ProjectBackupCloud.containerID) else {
            throw ProjectBackupError.unavailable
        }
        let folder = container.appendingPathComponent("FrameSyncV1", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func recordDirectory(_ root: URL) -> URL { root.appendingPathComponent("Revisions", isDirectory: true) }
    static func recordURL(_ id: UUID, root: URL) -> URL { recordDirectory(root).appendingPathComponent(id.uuidString + suffix) }
    static func manifestURL(_ id: UUID, root: URL) -> URL { root.appendingPathComponent(id.uuidString + ProjectBackupCloud.suffix) }

    static func fingerprint(_ input: ProjectBackupInput) throws -> String {
        struct FileStamp: Encodable { let name: String; let length: UInt64; let modified: Double }
        struct Signature: Encodable { let project: EditProject; let files: [FileStamp] }
        let files = try input.sources.keys.sorted().map { name -> FileStamp in
            try Task.checkCancellation()
            guard let url = input.sources[name] else { throw ProjectBackupError.missing }
            let stamp = try ProjectBackupIO.stamp(url)
            return FileStamp(name: name, length: stamp.length, modified: stamp.modified)
        }
        return ProjectBackupIO.digest(try JSONEncoder.projectEncoder.encode(Signature(project: input.project, files: files)))
    }

    static func isRevisionURL(_ url: URL, in folder: URL) -> Bool {
        url.lastPathComponent.hasSuffix(suffix) &&
            url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
    }

    static func readRevision(_ url: URL, promised: Bool = false) throws -> ProjectSyncRevision {
        let revision = try JSONDecoder.projectDecoder.decode(ProjectSyncRevision.self,
            from: ProjectBackupCloud.read(url, maximumBytes: recordLimit, promised: promised))
        try revision.validate()
        guard url.lastPathComponent == revision.id.uuidString + suffix else { throw ProjectBackupError.invalid }
        return revision
    }

    static func readManifest(_ record: ProjectSyncRevision, root: URL) throws -> ProjectBackupManifest {
        let manifest = try ProjectBackupIO.decodeManifest(ProjectBackupCloud.read(manifestURL(record.manifestID, root: root), maximumBytes: ProjectBackupIO.manifestLimit))
        guard manifest.id == record.manifestID, manifest.project.id == record.projectID, manifest.logicalBytes == record.bytes else {
            throw ProjectBackupError.invalid
        }
        return manifest
    }

    static func writeRevision(_ record: ProjectSyncRevision, root: URL) throws {
        try record.validate()
        let data = try JSONEncoder.projectEncoder.encode(record)
        guard data.count <= recordLimit else { throw ProjectBackupError.invalid }
        let url = recordURL(record.id, root: root)
        if ProjectBackupCloud.exists(url) {
            guard try readRevision(url) == record else { throw ProjectBackupError.invalid }
        } else { try ProjectBackupCloud.write(data, to: url) }
    }

    static func stage(_ input: ProjectBackupInput, device: UUID, previous: ProjectBackupManifest?, root: URL,
                      progress: (UInt64, UInt64) -> Void) throws -> ProjectBackupManifest {
        try ProjectBackupCloud.stage(input, deviceID: device, previous: previous, root: root, progress: progress)
    }

    static func equalMedia(_ lhs: ProjectBackupFile, _ rhs: ProjectBackupFile) -> Bool {
        lhs.length == rhs.length && lhs.chunks == rhs.chunks
    }

    // 기본 버전과 동일한 immutable 파일은 로컬에서 재사용. 변경된 파일만 내려받는다.
    // 연결된 로컬 프로젝트는 변경 미디어도 가져옵니다. 원격 전용 프로젝트는 보관 정책에 따라 설치.
    static func prepare(_ manifest: ProjectBackupManifest, base: ProjectBackupManifest?, sources: [String: URL],
                        root: URL, staging: URL, allowDownload: Bool,
                        progress: (UInt64, UInt64) -> Void) throws -> ProjectBackupRestore? {
        try manifest.validate()
        let old = Dictionary(uniqueKeysWithValues: (base?.files ?? []).map { ($0.name, $0) })
        var reusable: [String: URL] = [:]
        for file in manifest.files {
            if let prefix = old[file.name], equalMedia(file, prefix), let source = sources[file.name],
               let stamp = try? ProjectBackupIO.stamp(source), stamp.length == file.length {
                reusable[file.name] = source
            }
        }
        if !allowDownload && reusable.count != manifest.files.count { return nil }
        let needed = manifest.files.filter { reusable[$0.name] == nil }.reduce(UInt64(0)) { $0 + $1.length }
        try ProjectBackupIO.ensureSpace(needed, at: staging.deletingLastPathComponent())
        let manager = FileManager.default
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        var completed = false
        defer { if !completed { try? manager.removeItem(at: staging) } }
        var done: UInt64 = 0
        for file in manifest.files {
            try Task.checkCancellation()
            let target = staging.appendingPathComponent(file.name)
            if let source = reusable[file.name] {
                // 동일 볼륨의 immutable 원본을 hard link. 실패하면 실제 복사 대신 안전하게 중단(자동) 또는 수동 검증 다운로드.
                do { try manager.linkItem(at: source, to: target); continue }
                catch { if !allowDownload { return nil } }
                try ProjectBackupIO.ensureSpace(file.length, at: staging.deletingLastPathComponent())
            }
            guard manager.createFile(atPath: target.path, contents: nil) else { throw ProjectBackupError.storage }
            let handle = try FileHandle(forWritingTo: target)
            do {
                defer { try? handle.close() }
                for chunk in file.chunks {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        let data = try ProjectBackupCloud.read(ProjectBackupCloud.chunkURL(chunk, root: root), maximumBytes: chunk.length)
                        guard data.count == chunk.length, ProjectBackupIO.digest(data) == chunk.hash else { throw ProjectBackupError.invalid }
                        try handle.write(contentsOf: data)
                    }
                    done += UInt64(chunk.length); progress(done, max(needed, done))
                }
                try handle.synchronize()
            }
            // 내려받은 immutable 원본의 stamp를 보존해 다음 편집에서 전체 파일 재해시를 방지.
            try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: file.modified)], ofItemAtPath: target.path)
        }
        try Task.checkCancellation()
        completed = true
        return ProjectBackupRestore(manifest: manifest, directory: staging)
    }
}
