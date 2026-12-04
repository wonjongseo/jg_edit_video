import Foundation
import SwiftUI

@MainActor
final class ProjectSyncCoordinator: ObservableObject {
    @Published private(set) var ledger = ProjectSyncLedger()
    @Published private(set) var graphs: [UUID: ProjectSyncGraph] = [:]
    @Published private(set) var uploaded = Set<UUID>()
    @Published private(set) var available = false
    @Published private(set) var running = false
    private(set) var runningAutomatically = false
    @Published private(set) var cycleRunning = false
    @Published private var projectWork = ProjectSyncWorkGate()
    @Published private var uploadObservations: [UUID: ProjectSyncUploadState] = [:]
    @Published private var projectFailures: [UUID: String] = [:]
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastCheckedAt: Date?
    private let ledgerURL: URL
    private var damaged = false
    private var epoch = UUID()
    private var observer: NSObjectProtocol?
    private var cache: [UUID: ProjectSyncRevision] = [:]
    private var nextAttempt = Date.distantPast
    private var lastProcessed: UUID?

    init(directory: URL? = nil) {
        let folder = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        ledgerURL = folder.appendingPathComponent("FRAME-sync-ledger.json")
        if FileManager.default.fileExists(atPath: ledgerURL.path) {
            do { ledger = try JSONDecoder.projectDecoder.decode(ProjectSyncLedger.self, from: Data(contentsOf: ledgerURL)) }
            catch { damaged = true; errorMessage = error.localizedDescription }
        }
        checkAccount()
        observer = NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkAccount() }
        }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func sameAccount() -> Bool {
        guard let current = FileManager.default.ubiquityIdentityToken, let data = ledger.account,
              let old = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) else { return false }
        return current.isEqual(old)
    }
    private func checkAccount() {
        let valid = !damaged && sameAccount()
        if !valid && (available || !graphs.isEmpty || !cache.isEmpty) {
            epoch = UUID()
            cache.removeAll(); graphs.removeAll(); uploaded.removeAll(); uploadObservations.removeAll(); projectFailures.removeAll(); lastCheckedAt = nil
        }
        if available != valid { available = valid }
    }
    private func requireAccount(_ expected: UUID? = nil) throws {
        checkAccount()
        if let expected, expected != epoch { throw CancellationError() }
        guard available, ledger.enabled else { throw ProjectBackupError.unavailable }
    }
    private func commit(_ state: ProjectSyncLedger) throws {
        guard !damaged else { throw ProjectBackupError.invalid }
        try JSONEncoder.projectEncoder.encode(state).write(to: ledgerURL, options: .atomic)
        ledger = state
    }
    private func change(_ id: UUID, _ body: (inout ProjectSyncLink) -> Void) throws {
        var state = ledger
        var link = state.links[id] ?? ProjectSyncLink()
        body(&link); state.links[id] = link
        try commit(state)
    }

    var enabled: Bool { ledger.enabled && available && !damaged }
    var preferences: ProjectSyncPreferences { ledger.syncPreferences }
    var automaticEnabled: Bool { ledger.automaticEnabled }
    var lastSyncedAt: Date? { ledger.links.values.compactMap(\.lastSyncedAt).max() }
    func requestAutomaticCheck() { nextAttempt = .distantPast }
    func updatePreferences(_ value: ProjectSyncPreferences, backup: ProjectBackupCoordinator) throws {
        guard !damaged, !running || runningAutomatically else { throw ProjectBackupError.busy }
        var state = ledger
        guard state.syncPreferences != value else { return }
        state.preferences = value
        try commit(state)
        if runningAutomatically {
            // 설정 변경 전에 시작한 작업의 늦은 결과도 적용하지 않습니다.
            epoch = UUID()
            if backup.automatic { backup.cancel() }
        }
        requestAutomaticCheck()
    }

    private func automaticPermitted(_ backup: ProjectBackupCoordinator) -> Bool {
        enabled && backup.syncAutomaticWorkPermitted(preferences)
    }
    private func transferPermitted(_ backup: ProjectBackupCoordinator, automatic: Bool) -> Bool {
        automatic ? automaticPermitted(backup) : enabled && backup.syncBlockReason(preferences, automatic: false) == nil
    }
    func automaticWaitReason(_ backup: ProjectBackupCoordinator) -> String? {
        if preferences.mode == .manual { return "수동 동기화 대기" }
        if let reason = backup.syncBlockReason(preferences, automatic: true) { return reason }
        if backup.foregroundOperationActive || backup.automaticBackupRunning || (backup.busy && !runningAutomatically) {
            return "다른 작업 종료 대기"
        }
        return nil
    }
    private func requireManualConditions(_ backup: ProjectBackupCoordinator) throws {
        if let reason = backup.syncBlockReason(preferences, automatic: false) {
            throw ProjectSyncPolicyError(key: reason)
        }
    }
    var hiddenIDs: Set<UUID> { Set(ledger.links.filter { $0.value.trashDate != nil }.map(\.key)) }
    func linked(_ id: UUID) -> Bool { ledger.projectEnabled(id) }
    func paused(_ id: UUID) -> Bool { ledger.links[id]?.isPaused == true }
    // 명시적 다운로드/충돌 확정/삭제 같은 작업 중에는 잠금을 유지하되,
    // 정규 동기화 사이클의 프로젝트 설정은 진행 중에도 바꿀 수 있습니다.
    var canChangeProjectSettings: Bool { enabled && (!running || cycleRunning) }
    func projectError(_ id: UUID) -> String? { projectFailures[id] }
    func trashed(_ id: UUID) -> Bool { ledger.links[id]?.trashDate != nil }
    func conflict(_ id: UUID) -> Bool {
        guard let graph = graphs[id], graph.complete else { return false }
        return graph.heads.count > 1
    }

    // 새 Apple 계정은 사용자 재동의 시에만 연결. 이전 계정의 로컬 데이터는 전부 로컬 전용으로 보존.
    func setEnabled(_ value: Bool) throws {
        var state = ledger
        if value {
            guard let current = FileManager.default.ubiquityIdentityToken else { throw ProjectBackupError.unavailable }
            if !sameAccount() {
                state.links.removeAll(); state.detached.removeAll()
                state.account = try NSKeyedArchiver.archivedData(withRootObject: current, requiringSecureCoding: false)
                cache.removeAll(); graphs.removeAll(); uploaded.removeAll(); uploadObservations.removeAll(); projectFailures.removeAll(); lastCheckedAt = nil; epoch = UUID()
            }
        }
        state.enabled = value
        if !value { epoch = UUID(); uploadObservations.removeAll(); projectFailures.removeAll() }
        try commit(state); checkAccount()
    }

    func setLinked(_ projectID: UUID, value: Bool) throws {
        try requireAccount()
        guard canChangeProjectSettings else { throw ProjectBackupError.busy }
        var state = ledger
        state.setProjectEnabled(projectID, value: value)
        try commit(state)
    }

    func deleteLocally(_ project: EditProject) throws {
        guard linked(project.id), !running else { throw ProjectBackupError.busy }
        try change(project.id) { link in
            link.pendingRestore = false; link.pendingDelete = true; link.trashDate = .now
        }
    }

    func undoLocalDelete(_ id: UUID) throws {
        guard let link = ledger.links[id], !running else { throw ProjectBackupError.busy }
        try change(id) { value in
            if link.pendingDelete && link.pendingRevision?.deleted != true {
                value.pendingDelete = false; value.trashDate = nil
            } else {
                value.pendingRestore = true; value.pendingDelete = false; value.trashDate = nil
            }
        }
    }

    func hasRemoteUpdate(_ project: EditProject) -> Bool {
        guard enabled, linked(project.id), let link = ledger.links[project.id], let graph = graphs[project.id],
              graph.complete, graph.heads.count == 1, let head = graph.heads.first,
              !head.deleted, head.id != link.base, uploaded.contains(head.id) else { return false }
        return !link.pendingDelete && !link.pendingRestore && link.pendingRevision == nil
    }

    func stateKey(_ project: EditProject) -> String {
        let id = project.id
        let link = ledger.links[id]
        if let status = ProjectSyncStatus.preliminary(link: link, enabled: enabled,
            working: projectWork.permits(id), upload: uploadObservations[id], failed: projectFailures[id] != nil) {
            return status.rawValue
        }
        guard let link else { return ProjectSyncStatus.notLinked.rawValue }
        if conflict(id) { return ProjectSyncStatus.conflict.rawValue }
        if link.pendingDelete || link.pendingRestore || link.pendingRevision != nil { return ProjectSyncStatus.waiting.rawValue }
        guard let base = link.base, let graph = graphs[id], graph.complete,
              let head = graph.heads.first else { return ProjectSyncStatus.waiting.rawValue }
        if head.id != base { return ProjectSyncStatus.remoteUpdate.rawValue }
        if !uploaded.contains(base) { return ProjectSyncStatus.waiting.rawValue }
        guard let fingerprint = link.fingerprint else { return ProjectSyncStatus.waiting.rawValue }
        // 지속적인 UI 갱신에서 파일 I/O는 하지 않음. 실제 변경 여부는 작업 루프에서 검증한다.
        if fingerprints[id] != fingerprint || observedProjects[id] != SyncProjectStamp(project) { return ProjectSyncStatus.waiting.rawValue }
        return ProjectSyncStatus.complete.rawValue
    }
    @Published private var fingerprints: [UUID: String] = [:]
    private var observedProjects: [UUID: SyncProjectStamp] = [:]

    func cloudOnly(library: ProjectLibrary) -> [ProjectSyncRevision] {
        guard enabled else { return [] }
        let locals = Set(library.projects.map(\.id))
        return graphs.values.compactMap { graph in
            guard graph.complete, graph.heads.count == 1, let head = graph.heads.first, !head.deleted,
                  (!locals.contains(head.projectID) || (trashed(head.projectID) && ledger.links[head.projectID]?.pendingDelete == false)), !ledger.detached.contains(head.projectID), !paused(head.projectID) else { return nil }
            return head
        }.sorted { $0.createdAt > $1.createdAt }
    }

    // 메타데이터 검색은 메인 런루프, 읽기는 기존 백업 utility 작업 큐. 다운로드는 작은 revision header만.
    private func discover(backup: ProjectBackupCoordinator, automatic: Bool) async throws -> [URL] {
        try Task.checkCancellation()
        if automatic && !automaticPermitted(backup) { throw CancellationError() }
        if !automatic { try requireManualConditions(backup) }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope, NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K ENDSWITH %@", NSMetadataItemFSNameKey, ProjectSyncIO.suffix)
        guard query.start() else { throw ProjectBackupError.unavailable }
        defer { query.stop() }
        try await Task.sleep(for: .milliseconds(400))
        let start = Date()
        while query.isGathering {
            try Task.checkCancellation()
            if automatic && !automaticPermitted(backup) { throw CancellationError() }
            guard Date().timeIntervalSince(start) < 15 else { throw ProjectBackupError.uploadPending }
            try await Task.sleep(for: .milliseconds(250))
        }
        try Task.checkCancellation()
        if automatic && !automaticPermitted(backup) { throw CancellationError() }
        query.disableUpdates()
        return query.results.compactMap { ($0 as? NSMetadataItem)?.value(forAttribute: NSMetadataItemURLKey) as? URL }
    }

    private func refreshHeaders(backup: ProjectBackupCoordinator, automatic: Bool) async throws {
        try requireAccount()
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        let urls = try await discover(backup: backup, automatic: automatic)
        try requireAccount(accountEpoch)
        let known = cache
        let verified = uploaded
        let result = try await backup.transfer("동기화 목록 확인 중…", automatic: automatic, requireBackupEnabled: false,
                                               syncPermission: { self.transferPermitted(backup, automatic: automatic) }) { _ -> SyncHeaderResult in
            let root = try ProjectSyncIO.root(account: account)
            let folder = ProjectSyncIO.recordDirectory(root)
            let local = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            // 목록에서 한번 본 immutable header는 보존. 일시적인 누락을 원격 삭제로 해석하지 않는다.
            var records = known
            var uploaded = verified
            var candidates: [String: URL] = [:]
            for url in urls + local where url.lastPathComponent.hasSuffix(ProjectSyncIO.suffix) &&
                url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                candidates[url.lastPathComponent] = url
            }
            for url in candidates.values {
                try Task.checkCancellation()
                guard let id = UUID(uuidString: String(url.lastPathComponent.dropLast(ProjectSyncIO.suffix.count))) else { continue }
                let record: ProjectSyncRevision
                if let cached = records[id] { record = cached }
                else { record = try ProjectSyncIO.readRevision(url); records[id] = record }
                if !uploaded.contains(id), try ProjectBackupCloud.uploaded(url) { uploaded.insert(id) }
            }
            return SyncHeaderResult(records: records, uploaded: uploaded)
        }
        try requireAccount(accountEpoch)
        if automatic && !automaticPermitted(backup) { throw CancellationError() }
        cache = result.records; uploaded = result.uploaded
        graphs = Dictionary(grouping: cache.values, by: \.projectID).mapValues { ProjectSyncGraph(Array($0)) }
        lastCheckedAt = .now
    }

    func refresh(backup: ProjectBackupCoordinator) async throws {
        guard !backup.editing else { throw ProjectBackupError.editingActive }
        guard !running else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; defer { running = false }
        try await refreshHeaders(backup: backup, automatic: false)
        errorMessage = nil
    }

    // 수동 백업/동기화/다운로드 요청 전체를 직렬화합니다. 자동 작업의 실제 종료까지 기다리되
    // 수동 작업, 편집 중인 프로젝트, 또는 다른 창의 수동 작업을 강제로 취소하지 않습니다.
    func performForeground<T>(backup: ProjectBackupCoordinator, operation: @MainActor () async throws -> T) async throws -> T {
        try await backup.withForegroundOperation {
            try await waitForHandoff(backup: backup)
            guard !backup.editing else { throw ProjectBackupError.editingActive }
            return try await operation()
        }
    }

    private func waitForHandoff(backup: ProjectBackupCoordinator, allowsEditing: Bool = false) async throws {
        try await ProjectCloudHandoff.waitUntilReady {
            ProjectCloudHandoff.decision(editing: backup.editing, syncRunning: running,
                syncAutomatic: runningAutomatically, backupRunning: backup.automaticBackupRunning,
                transferBusy: backup.busy, transferAutomatic: backup.automatic, allowsEditing: allowsEditing)
        }
        try Task.checkCancellation()
    }

    // 계정/프로젝트별 연결 설정은 로컬 ledger 변경입니다. 편집 세션을 해제하지 않고 변경할 수 있으며
    // 미디어 전송·로컬 설치·원격 삭제는 여전히 편집 중 금지입니다.
    func updateEnabled(_ value: Bool, backup: ProjectBackupCoordinator) async throws {
        try await backup.withForegroundOperation(allowsEditing: true) {
            try await waitForHandoff(backup: backup, allowsEditing: true)
            try setEnabled(value)
            errorMessage = nil
            if value { nextAttempt = .distantPast }
            // 수동 모드의 ON은 로컬 설정만 변경하며 그 자체로 조회/전송을 시작하지 않습니다.
        }
    }

    // 다른 프로젝트의 전송이나 수동 백업은 취소하지 않습니다. 원자 저장이 성공한 뒤
    // 현재 작업의 대상 ID가 일치할 때만 해당 동기화 전송의 취소를 요청합니다.
    func updateLinked(_ projectID: UUID, value: Bool, backup: ProjectBackupCoordinator) throws {
        try setLinked(projectID, value: value)
        uploadObservations.removeValue(forKey: projectID)
        projectFailures.removeValue(forKey: projectID)
        if !value, projectWork.interrupt(projectID) {
            backup.cancel()
        }
        nextAttempt = .distantPast
    }

    private func checkProjectWork(_ id: UUID) throws {
        try Task.checkCancellation()
        guard linked(id), projectWork.permits(id) else { throw ProjectSyncWorkInterruption.paused }
    }

    private func withProjectWork<T>(_ id: UUID, operation: @MainActor () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        guard linked(id) else { throw ProjectSyncWorkInterruption.paused }
        projectWork.begin(id)
        defer { projectWork.finish() }
        do {
            let result = try await operation()
            try checkProjectWork(id)
            projectFailures.removeValue(forKey: id)
            return result
        } catch {
            // 전역 작업/화면 취소와 해당 프로젝트의 OFF를 구분합니다.
            if Task.isCancelled { throw CancellationError() }
            if !projectWork.permits(id) || !linked(id) { throw ProjectSyncWorkInterruption.paused }
            if error is CancellationError { throw error }
            projectFailures[id] = error.localizedDescription
            throw ProjectSyncProjectFailure(underlying: error)
        }
    }

    // 프로젝트 로컬 변경을 감지하기 위한 작은 메타데이터/파일 stamp만 읽음. 파일 본체는 utility 큐에서.
    private func input(_ project: EditProject, library: ProjectLibrary) throws -> (ProjectBackupInput, String) {
        let input = try library.backupInput(for: project.id)
        let fingerprint = try ProjectSyncIO.fingerprint(input)
        observedProjects[project.id] = SyncProjectStamp(input.project)
        if fingerprints[project.id] != fingerprint { fingerprints[project.id] = fingerprint }
        return (input, fingerprint)
    }

    private func stageLocal(_ input: ProjectBackupInput, fingerprint: String, link: ProjectSyncLink,
                            graph: ProjectSyncGraph?, backup: ProjectBackupCoordinator, automatic: Bool) async throws {
        try checkProjectWork(input.project.id)
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        let base = graph?.revisions.first { $0.id == (link.contentRevision ?? link.base) }
        if link.base != nil && base == nil { throw ProjectBackupError.uploadPending }
        let parents = link.base.map { [$0] } ?? []
        let device = backup.deviceID
        let manifest = try await backup.transfer("동기화 데이터 준비 중…", automatic: automatic, requireBackupEnabled: false,
                                                 syncPermission: { self.transferPermitted(backup, automatic: automatic) }) { progress in
            let root = try ProjectSyncIO.root(account: account)
            let old = try base.map { try ProjectSyncIO.readManifest($0, root: root) }
            return try ProjectSyncIO.stage(input, device: device, previous: old, root: root, progress: progress)
        }
        try requireAccount(accountEpoch)
        try checkProjectWork(input.project.id)
        uploadObservations.removeValue(forKey: input.project.id)
        // 먼저 로컬 ledger에 pending 의도를 원자 저장. 실제 파일 업로드가 끝나기 전 새 header를 공개하지 않는다.
        let revision = ProjectSyncRevision(projectID: manifest.project.id, deviceID: device, parents: parents,
                                           name: manifest.project.name, bytes: manifest.logicalBytes, manifestID: manifest.id)
        try change(manifest.project.id) { $0.pendingRevision = revision; $0.pendingFingerprint = fingerprint }
    }

    private func flush(_ id: UUID, link: ProjectSyncLink, backup: ProjectBackupCoordinator, automatic: Bool) async throws -> Bool {
        try checkProjectWork(id)
        guard let record = link.pendingRevision else { return false }
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        let state = try await backup.transfer("동기화 업로드 확인 중…", automatic: automatic, requireBackupEnabled: false,
                                              syncPermission: { self.transferPermitted(backup, automatic: automatic) }) { _ -> ProjectSyncUploadState in
            let root = try ProjectSyncIO.root(account: account)
            let url = ProjectSyncIO.recordURL(record.id, root: root)
            if !ProjectBackupCloud.exists(url) {
                let manifest = try ProjectSyncIO.readManifest(record, root: root)
                let state = try ProjectBackupCloud.syncUploadState(manifest, root: root)
                guard state == .uploaded else { return state }
            }
            try Task.checkCancellation()
            try ProjectSyncIO.writeRevision(record, root: root)
            return try ProjectBackupCloud.syncUploadState(url)
        }
        try requireAccount(accountEpoch)
        try checkProjectWork(id)
        // header가 클라우드에 실제 게시되기 전까지는 pending을 유지.
        if uploadObservations[id] != state { uploadObservations[id] = state }
        guard state == .uploaded else { return false }
        // 로컬 ledger를 먼저 확정. 네트워크/프로세스 종료 시 동일 id로 재시도.
        try change(id) { value in
            if record.deleted {
                value.contentRevision = value.contentRevision ?? value.base
            } else { value.contentRevision = record.id }
            value.base = record.id
            value.fingerprint = link.pendingFingerprint
            value.lastSyncedAt = .now
            value.pendingRevision = nil; value.pendingFingerprint = nil
            if record.deleted { value.pendingDelete = false; value.trashDate = value.pendingRestore ? nil : record.createdAt }
            else if value.pendingRestore { value.pendingRestore = false; value.trashDate = nil }
        }
        uploadObservations.removeValue(forKey: id)
        cache[record.id] = record; uploaded.insert(record.id)
        graphs[id] = ProjectSyncGraph(cache.values.filter { $0.projectID == id })
        return true
    }

    private func stageMarker(_ source: ProjectSyncRevision, parents: [UUID], deleted: Bool, fingerprint: String?,
                             backup: ProjectBackupCoordinator) throws {
        let record = ProjectSyncRevision(projectID: source.projectID, deviceID: backup.deviceID, parents: parents,
                                         name: source.name, bytes: source.bytes, manifestID: source.manifestID, deleted: deleted)
        try change(source.projectID) { $0.pendingRevision = record; $0.pendingFingerprint = fingerprint }
    }

    // 오프라인/동시에 수정한 경우 base 가지에서 새 버전을 만든다. 원격 head를 부모로 몰래 채택하지 않는다.
    private func synchronizeOne(library: ProjectLibrary, backup: ProjectBackupCoordinator, automatic: Bool) async throws -> UUID? {
        try requireAccount()
        if automatic && !automaticPermitted(backup) { throw CancellationError() }
        guard !backup.editing, !library.indexLoadFailed, !library.indexSaveFailed else { throw ProjectBackupError.busy }
        let sorted = ledger.activeProjectIDs
        let split = lastProcessed.flatMap { sorted.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let ids = Array(sorted.dropFirst(split)) + Array(sorted.prefix(split))
        for id in ids {
            try Task.checkCancellation()
            if automatic && !automaticPermitted(backup) { throw CancellationError() }
            guard !backup.editing else { throw CancellationError() }
            guard linked(id), let link = ledger.links[id], link.pendingRevision != nil else { continue }
            lastProcessed = id
            do {
                if try await withProjectWork(id, operation: { try await flush(id, link: link, backup: backup, automatic: automatic) }) { return id }
            } catch ProjectSyncWorkInterruption.paused { continue }
        }
        for id in ids {
            try Task.checkCancellation()
            if automatic && !automaticPermitted(backup) { throw CancellationError() }
            guard !backup.editing else { throw CancellationError() }
            guard linked(id), let link = ledger.links[id], link.pendingRevision == nil,
                   let project = library.projects.first(where: { $0.id == id }) else { continue }
            let graph = graphs[id]
            guard graph?.complete != false else { continue }
            if let base = link.base, graph?.revisions.contains(where: { $0.id == base }) != true { continue }
            lastProcessed = id
            do {
                let worked = try await withProjectWork(id) {
                    let (input, fingerprint) = try input(project, library: library)
                    let dirty = link.fingerprint != fingerprint
                    if dirty {
                        try await stageLocal(input, fingerprint: fingerprint, link: link, graph: graph, backup: backup, automatic: automatic)
                        return true
                    }
                    if let base = graph?.revisions.first(where: { $0.id == link.base }) {
                        if link.pendingDelete {
                            try stageMarker(base, parents: [base.id], deleted: true, fingerprint: fingerprint, backup: backup); return true
                        }
                        if link.pendingRestore {
                            try await stageLocal(input, fingerprint: fingerprint, link: link, graph: graph, backup: backup, automatic: automatic)
                            return true
                        }
                    }
                    if let graph, graph.heads.count == 1, let head = graph.heads.first, head.deleted,
                       head.id == link.base, uploaded.contains(head.id), link.trashDate != nil, !head.inTrash {
                        // 로컬 trash 30일 경과. 동일 삭제 head가 여전히 유효하고 백업된 깨끗한 데이터만 제거.
                        library.delete(project)
                        return true
                    }
                    guard let graph, graph.heads.count == 1, let head = graph.heads.first, head.id != link.base,
                          let base = link.base, graph.descends(head.id, from: base), uploaded.contains(head.id) else { return false }
                    if head.deleted {
                        // dirty 검사와 조상 확인을 통과한 경우에만 휴지통 처리. 파일을 즉시 삭제하지 않는다.
                        try change(id) { $0.contentRevision = $0.contentRevision ?? $0.base; $0.base = head.id; $0.trashDate = head.createdAt; $0.lastSyncedAt = .now }
                        return true
                    }
                    // 기본 자동 모드는 기존 미디어만 사용하며 자동 다운로드 ON/명시적 실행은 새 미디어도 설치합니다.
                    if try await apply(head, library: library, backup: backup,
                                       allowDownload: !automatic || preferences.autoDownload, automatic: automatic) != nil { return true }
                    return false
                }
                if worked { return id }
            } catch ProjectSyncWorkInterruption.paused { continue }
        }
        return nil
    }

    func run(library: ProjectLibrary, backup: ProjectBackupCoordinator) async {
        requestAutomaticCheck()
        while !Task.isCancelled {
            do {
                checkAccount()
                if automaticPermitted(backup), !running, !backup.busy, !library.indexLoadFailed, !library.indexSaveFailed,
                   Date() >= nextAttempt {
                    nextAttempt = Date().addingTimeInterval(30)
                    runningAutomatically = true; running = true; cycleRunning = true
                    defer { cycleRunning = false; running = false; runningAutomatically = false }
                    try await refreshHeaders(backup: backup, automatic: true)
                    let processed = try await synchronizeOne(library: library, backup: backup, automatic: true)
                    if processed == nil && preferences.autoDownload,
                       let head = cloudOnly(library: library).first(where: { revision in
                           uploaded.contains(revision.id) && !library.projects.contains(where: { $0.id == revision.projectID })
                       }) {
                        try await downloadAutomatically(head, library: library, backup: backup)
                    }
                    // 준비된 작업 및 이미 OS에 전달한 업로드의 확인을 빠르게 이어갑니다.
                    if processed != nil || ledger.links.values.contains(where: { !$0.isPaused && $0.pendingRevision != nil }) {
                        nextAttempt = Date().addingTimeInterval(5)
                    }
                    errorMessage = nil
                }
                try await Task.sleep(for: .seconds(2))
            } catch is CancellationError { if Task.isCancelled { return }; try? await Task.sleep(for: .seconds(1)) }
            catch is ProjectSyncProjectFailure {
                // 프로젝트별 실패는 해당 행에서 설명합니다. 계정/목록 조회 실패만 전역에 표시합니다.
                errorMessage = nil; nextAttempt = Date().addingTimeInterval(60)
            }
            catch { errorMessage = error.localizedDescription; nextAttempt = Date().addingTimeInterval(60) }
        }
    }

    func syncNow(library: ProjectLibrary, backup: ProjectBackupCoordinator) async throws {
        guard !running, !backup.busy, !backup.editing else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; cycleRunning = true
        defer { cycleRunning = false; running = false }
        try await refreshHeaders(backup: backup, automatic: false)
        // 한 번 누르면 연결된 모든 프로젝트를 대상으로 실행합니다. 업로드가 늦어도 다시 누를 필요가 없습니다.
        while true {
            try Task.checkCancellation()
            try requireAccount()
            try requireManualConditions(backup)
            guard !backup.editing else { throw ProjectBackupError.editingActive }
            if try await synchronizeOne(library: library, backup: backup, automatic: false) != nil { continue }
            guard ledger.activeProjectIDs.contains(where: { ledger.links[$0]?.pendingRevision != nil }) else { break }
            try await Task.sleep(for: .seconds(3))
        }
        errorMessage = nil
    }

    private func downloadAutomatically(_ head: ProjectSyncRevision, library: ProjectLibrary, backup: ProjectBackupCoordinator) async throws {
        guard automaticPermitted(backup), preferences.autoDownload, !paused(head.projectID) else { return }
        if linked(head.projectID) {
            _ = try await withProjectWork(head.projectID) {
                try await apply(head, library: library, backup: backup, allowDownload: true, automatic: true)
            }
        } else {
            // 최초 다운로드 전에는 연결 ledger를 만들지 않습니다. 성공한 원자 설치에서만 연결합니다.
            _ = try await apply(head, library: library, backup: backup, allowDownload: true, automatic: true)
        }
    }

    // 사용자 요청 또는 안전한 metadata-only 자동 업데이트에서 호출. 작업 완료까지 기존 로컬 데이터 보존.
    private func apply(_ head: ProjectSyncRevision, library: ProjectLibrary, backup: ProjectBackupCoordinator,
                       allowDownload: Bool, automatic: Bool) async throws -> EditProject? {
        try requireAccount()
        if cycleRunning && linked(head.projectID) { try checkProjectWork(head.projectID) }
        guard !paused(head.projectID) else { throw ProjectSyncWorkInterruption.paused }
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        guard !head.deleted, uploaded.contains(head.id), !backup.editing,
              graphs[head.projectID]?.heads == [head] else { throw ProjectBackupError.uploadPending }
        let existing = library.projects.first { $0.id == head.projectID }
        let link = ledger.links[head.projectID]
        var sources: [String: URL] = [:]
        var prior: ProjectSyncRevision?
        var expected: String?
        if let existing {
            guard let link, let fp = link.fingerprint, !link.pendingDelete, !link.pendingRestore, link.pendingRevision == nil,
                  let base = link.base, let graph = graphs[head.projectID], graph.complete, graph.heads.count == 1,
                  graph.descends(head.id, from: base) else { throw ProjectBackupError.changed }
            let local = try input(existing, library: library)
            guard fp == local.1 else { throw ProjectBackupError.changed }
            expected = local.1; sources = local.0.sources; prior = graph.revisions.first { $0.id == (link.contentRevision ?? base) }
        }
        let reuse = sources, previous = prior
        let staging = library.backupStagingURL()
        defer { try? FileManager.default.removeItem(at: staging) }
        let restored = try await backup.transfer("프로젝트 동기화 중…", automatic: automatic, requireBackupEnabled: false,
                                                 syncPermission: { self.transferPermitted(backup, automatic: automatic) }) { progress in
            let root = try ProjectSyncIO.root(account: account)
            let manifest = try ProjectSyncIO.readManifest(head, root: root)
            let base = try previous.map { try ProjectSyncIO.readManifest($0, root: root) }
            return try ProjectSyncIO.prepare(manifest, base: base, sources: reuse, root: root, staging: staging,
                                             allowDownload: allowDownload, progress: progress)
        }
        try requireAccount(accountEpoch)
        try Task.checkCancellation()
        if automatic && !automaticPermitted(backup) { throw CancellationError() }
        if cycleRunning && ledger.links[head.projectID] != nil { try checkProjectWork(head.projectID) }
        guard !paused(head.projectID), !backup.editing, let restored else { return nil }
        // 전송 중 로컬 이름 변경/삭제/편집 시작 등이 있었다면 설치 금지.
        if let expected {
            guard let current = library.projects.first(where: { $0.id == head.projectID }),
                  try input(current, library: library).1 == expected,
                  ledger.links[head.projectID] == link else { throw ProjectBackupError.changed }
        } else if library.projects.contains(where: { $0.id == head.projectID }) { throw ProjectBackupError.changed }
        let project: EditProject
        if existing != nil { project = try library.installSyncUpdate(restored) }
        else { project = try library.installBackup(restored) }
        let fp = try input(project, library: library).1
        guard project.id == head.projectID else { throw ProjectBackupError.changed }
        try change(project.id) { $0 = ProjectSyncLink(base: head.id, fingerprint: fp, contentRevision: head.id, lastSyncedAt: .now) }
        return project
    }

    func open(_ projectID: UUID, library: ProjectLibrary, backup: ProjectBackupCoordinator) async throws -> EditProject {
        guard !running else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; defer { running = false }
        if let local = library.projects.first(where: { $0.id == projectID }), !trashed(projectID) {
            // 현재 로컬 편집 가능 상태를 오프라인/충돌에서도 유지. 알려진 안전한 원격 업데이트만 요청 다운로드.
            guard enabled, linked(projectID), let graph = graphs[projectID], graph.complete, graph.heads.count == 1,
                  let head = graph.heads.first, !head.deleted, let link = ledger.links[projectID], head.id != link.base,
                  link.pendingRevision == nil, !link.pendingDelete, !link.pendingRestore,
                  link.fingerprint == (try? input(local, library: library).1) else { return local }
            if let updated = try await withProjectWork(projectID, operation: {
                try await apply(head, library: library, backup: backup, allowDownload: true, automatic: false)
            }) { return updated }
            return local
        }
        try requireAccount()
        guard !paused(projectID), !ledger.detached.contains(projectID),
              let graph = graphs[projectID], graph.complete, graph.heads.count == 1,
              let head = graph.heads.first, !head.deleted,
              let downloaded = try await apply(head, library: library, backup: backup, allowDownload: true, automatic: false) else {
            throw ProjectBackupError.uploadPending
        }
        return downloaded
    }

    // 충돌 해결 시 선택한 payload와 모든 확인한 head를 부모로 하는 merge revision을 기록한다.
    // 선택하지 않은 버전은 삭제하지 않고 이전 버전 목록에서 언제든 복사본으로 가져올 수 있다.
    func resolve(_ selected: ProjectSyncRevision, restoring: Bool = false, library: ProjectLibrary,
                 backup: ProjectBackupCoordinator) async throws {
        guard !running else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; defer { running = false }
        try await refreshHeaders(backup: backup, automatic: false)
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        guard !paused(selected.projectID), let graph = graphs[selected.projectID], graph.complete, graph.heads.contains(selected),
              graph.heads.allSatisfy({ uploaded.contains($0.id) }),
              (restoring ? (selected.inTrash && graph.heads.count == 1) : graph.heads.count > 1) else { throw ProjectBackupError.changed }
        if let local = library.projects.first(where: { $0.id == selected.projectID }) {
            guard let link = ledger.links[selected.projectID], link.pendingRevision == nil,
                  !link.pendingDelete, !link.pendingRestore, let fingerprint = link.fingerprint,
                  let actual = try? input(local, library: library).1, actual == fingerprint else {
                throw ProjectBackupError.changed
            }
        }
        let record = ProjectSyncRevision(projectID: selected.projectID, deviceID: backup.deviceID,
            parents: graph.heads.map(\.id), name: selected.name, bytes: selected.bytes,
            manifestID: selected.manifestID, deleted: restoring ? false : selected.deleted)
        try await backup.transfer("동기화 버전 확정 중…", requireBackupEnabled: false, syncPermission: { self.transferPermitted(backup, automatic: false) }) { _ in
            let root = try ProjectSyncIO.root(account: account)
            let manifest = try ProjectSyncIO.readManifest(selected, root: root)
            guard try ProjectBackupCloud.complete(manifest, root: root) else { throw ProjectBackupError.uploadPending }
            try ProjectSyncIO.writeRevision(record, root: root)
        }
        try requireAccount(accountEpoch)
        cache[record.id] = record
        graphs[record.projectID] = ProjectSyncGraph(cache.values.filter { $0.projectID == record.projectID })
    }

    func deleteRemote(_ selected: ProjectSyncRevision, library: ProjectLibrary, backup: ProjectBackupCoordinator) async throws {
        guard !running, !backup.editing, !paused(selected.projectID), !library.projects.contains(where: { $0.id == selected.projectID }) else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; defer { running = false }
        try await refreshHeaders(backup: backup, automatic: false)
        let accountEpoch = epoch
        guard let account = ledger.account, !selected.deleted,
              graphs[selected.projectID]?.heads == [selected], uploaded.contains(selected.id) else { throw ProjectBackupError.changed }
        let record = ProjectSyncRevision(projectID: selected.projectID, deviceID: backup.deviceID, parents: [selected.id],
            name: selected.name, bytes: selected.bytes, manifestID: selected.manifestID, deleted: true)
        try await backup.transfer("동기화 버전 확정 중…", requireBackupEnabled: false, syncPermission: { self.transferPermitted(backup, automatic: false) }) { _ in
            let root = try ProjectSyncIO.root(account: account)
            // 이미 게시된 payload를 참조하는 삭제 marker만 기록. 미디어를 다운로드하지 않는다.
            try ProjectSyncIO.writeRevision(record, root: root)
        }
        try requireAccount(accountEpoch)
        cache[record.id] = record
        graphs[record.projectID] = ProjectSyncGraph(cache.values.filter { $0.projectID == record.projectID })
    }

    func copyVersion(_ record: ProjectSyncRevision, library: ProjectLibrary, backup: ProjectBackupCoordinator) async throws -> EditProject {
        try requireAccount()
        guard !running, uploaded.contains(record.id) else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; defer { running = false }
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        let staging = library.backupStagingURL()
        defer { try? FileManager.default.removeItem(at: staging) }
        let result = try await backup.transfer("프로젝트 복원 중…", requireBackupEnabled: false, syncPermission: { self.transferPermitted(backup, automatic: false) }) { progress in
            let root = try ProjectSyncIO.root(account: account)
            let manifest = try ProjectSyncIO.readManifest(record, root: root)
            return try ProjectBackupCloud.restore(manifest, root: root, staging: staging, progress: progress)
        }
        try requireAccount(accountEpoch); try Task.checkCancellation()
        guard !backup.editing else { throw ProjectBackupError.busy }
        return try library.installBackup(result, forceCopy: true)
    }
}

private struct ProjectSyncProjectFailure: LocalizedError {
    let underlying: Error
    var errorDescription: String? { underlying.localizedDescription }
}
private struct ProjectSyncPolicyError: LocalizedError {
    let key: String
    var errorDescription: String? { FrameLocalization.text(key) }
}

private struct SyncHeaderResult: Sendable {
    let records: [UUID: ProjectSyncRevision]
    let uploaded: Set<UUID>
}

private struct SyncProjectStamp: Equatable {
    let modifiedAt: Date
    let historyRevision: UUID?
    let name: String
    init(_ project: EditProject) {
        modifiedAt = project.modifiedAt; historyRevision = project.historyRevision; name = project.name
    }
}
