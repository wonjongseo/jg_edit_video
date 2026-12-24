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
    private let catalogURL: URL
    private let catalogQueue = DispatchQueue(label: "frame.sync.catalog", qos: .utility) // l10n-ignore: 내부 DispatchQueue 식별자
    private var initialCatalogTask: Task<SyncCatalogRestore?, Never>?
    private var damaged = false
    private var epoch = UUID()
    private var observer: NSObjectProtocol?
    private var cache: [UUID: ProjectSyncRevision] = [:]
    private var nextAttempt = Date.distantPast
    private var lastProcessed: UUID?
    private var quietChecks = 0
    private var lastFingerprintCheck: [UUID: Date] = [:]

    init(directory: URL? = nil) {
        let folder = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        ledgerURL = folder.appendingPathComponent("FRAME-sync-ledger.json")
        catalogURL = folder.appendingPathComponent("FRAME-sync-catalog.json")
        if FileManager.default.fileExists(atPath: ledgerURL.path) {
            do { ledger = try JSONDecoder.projectDecoder.decode(ProjectSyncLedger.self, from: Data(contentsOf: ledgerURL)) }
            catch { damaged = true; errorMessage = error.localizedDescription }
        }
        checkAccount()
        // 수동 모드 재실행에서도 마지막으로 확인한 목록을 네트워크 요청 없이 보여준다.
        if available, let account = ledger.account {
            let url = catalogURL
            initialCatalogTask = Task.detached(priority: .utility) {
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size <= 16 * 1024 * 1024,
                      let data = try? Data(contentsOf: url), data.count <= 16 * 1024 * 1024,
                      let saved = try? JSONDecoder.projectDecoder.decode(SyncCatalog.self, from: data),
                      saved.account == account else { return nil }
                return SyncCatalogRestore(catalog: saved,
                    graphs: Dictionary(grouping: saved.records.values, by: \.projectID).mapValues { ProjectSyncGraph(Array($0)) })
            }
            Task { @MainActor [weak self] in await self?.loadInitialCatalog() }
        }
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

    private func persistCatalog() {
        guard let account = ledger.account, let checkedAt = lastCheckedAt else { return }
        let snapshot = SyncCatalog(account: account, records: cache, uploaded: uploaded, checkedAt: checkedAt)
        let url = catalogURL
        catalogQueue.async {
            guard let data = try? JSONEncoder.projectEncoder.encode(snapshot), data.count <= 16 * 1024 * 1024 else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private func loadInitialCatalog() async {
        guard let task = initialCatalogTask else { return }
        let restored = await task.value
        guard initialCatalogTask != nil else { return }
        initialCatalogTask = nil
        guard available, let restored, restored.catalog.account == ledger.account,
              cache.isEmpty, lastCheckedAt == nil else { return }
        cache = restored.catalog.records
        uploaded = restored.catalog.uploaded.intersection(cache.keys)
        graphs = restored.graphs
        lastCheckedAt = restored.catalog.checkedAt
    }

    var enabled: Bool { ledger.enabled && available && !damaged }
    var preferences: ProjectSyncPreferences { ledger.syncPreferences }
    var automaticEnabled: Bool { ledger.automaticEnabled }
    var lastSyncedAt: Date? { ledger.links.values.compactMap(\.lastSyncedAt).max() }
    func requestAutomaticCheck() {
        quietChecks = 0
        // 연속 이름 변경/저장 이벤트를 한 번으로 합칩니다.
        nextAttempt = .now.addingTimeInterval(1)
    }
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
        if preferences.mode == .manual { return AppString.waitingForManualSync.rawValue }
        if let reason = backup.syncBlockReason(preferences, automatic: true) { return reason }
        if backup.foregroundOperationActive || backup.automaticBackupRunning || (backup.busy && !runningAutomatically) {
            return AppString.waitingForAnotherOperationToFinish.rawValue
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
    func setEnabled(_ value: Bool, selected: Set<UUID> = [], connectNew: Bool? = nil) throws {
        var state = ledger
        if value {
            guard let current = FileManager.default.ubiquityIdentityToken else { throw ProjectBackupError.unavailable }
            if !sameAccount() {
                state.links.removeAll(); state.detached.removeAll()
                state.localStorageExceptions = nil
                state.account = try NSKeyedArchiver.archivedData(withRootObject: current, requiringSecureCoding: false)
                cache.removeAll(); graphs.removeAll(); uploaded.removeAll(); uploadObservations.removeAll(); projectFailures.removeAll(); lastCheckedAt = nil; epoch = UUID()
                lastFingerprintCheck.removeAll()
            }
            if let connectNew {
                var preferences = state.syncPreferences
                preferences.autoConnectNew = connectNew
                state.preferences = preferences
            }
            for id in selected { state.setProjectEnabled(id, value: true) }
        }
        state.enabled = value
        if !value { epoch = UUID(); uploadObservations.removeAll(); projectFailures.removeAll() }
        try commit(state); checkAccount()
    }

    var needsInitialSelection: Bool { !sameAccount() || ledger.syncPreferences.autoConnectNew == nil }
    var usesCurrentAccount: Bool { sameAccount() }

    // 생성/복제 직후에만 적용한다. 기존 로컬 프로젝트나 복원본을 몰래 공유하지 않는다.
    func connectCreatedProject(_ id: UUID) throws {
        guard enabled else { return }
        var state = ledger
        state.connectNewProject(id)
        guard state.links != ledger.links else { return }
        try commit(state)
        requestAutomaticCheck()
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

    func stateKey(_ project: EditProject) -> ProjectSyncStatus {
        let id = project.id
        let link = ledger.links[id]
        if let status = ProjectSyncStatus.preliminary(link: link, enabled: enabled,
            working: projectWork.permits(id), upload: uploadObservations[id], failed: projectFailures[id] != nil) {
            return status
        }
        guard let link else { return .notLinked }
        if conflict(id) { return .conflict }
        if link.pendingDelete || link.pendingRestore || link.pendingRevision != nil { return .waiting }
        guard let base = link.base, let graph = graphs[id], graph.complete,
              let head = graph.heads.first else { return .waiting }
        if head.id != base { return .remoteUpdate }
        if !uploaded.contains(base) { return .waiting }
        guard let fingerprint = link.fingerprint else { return .waiting }
        // 지속적인 UI 갱신에서 파일 I/O는 하지 않음. 실제 변경 여부는 작업 루프에서 검증한다.
        if fingerprints[id] != fingerprint || observedProjects[id] != SyncProjectStamp(project) { return .waiting }
        return .complete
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
        query.predicate = NSPredicate(format: "%K ENDSWITH %@", NSMetadataItemFSNameKey, ProjectSyncIO.suffix) // l10n-ignore: 메타데이터 조회 조건식
        guard query.start() else { throw ProjectBackupError.unavailable }
        defer { query.stop() }
        try await Task.sleep(for: .milliseconds(400))
        let start = Date()
        while query.isGathering {
            try Task.checkCancellation()
            if automatic && !automaticPermitted(backup) { throw CancellationError() }
            guard Date().timeIntervalSince(start) < 45 else { throw ProjectBackupError.uploadPending }
            try await Task.sleep(for: .milliseconds(250))
        }
        try Task.checkCancellation()
        if automatic && !automaticPermitted(backup) { throw CancellationError() }
        query.disableUpdates()
        return query.results.compactMap { ($0 as? NSMetadataItem)?.value(forAttribute: NSMetadataItemURLKey) as? URL }
    }

    private func refreshHeaders(backup: ProjectBackupCoordinator, automatic: Bool) async throws {
        await loadInitialCatalog()
        try requireAccount()
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        // iOS must resolve the ubiquity container before starting NSMetadataQuery.
        // Resolve it off the main actor and keep the account/transfer policy checks.
        let root = try await backup.transfer(AppString.checkingSyncList.rawValue, automatic: automatic, requireBackupEnabled: false,
                                             syncPermission: { self.transferPermitted(backup, automatic: automatic) }) { _ -> URL in
            let root = try ProjectSyncIO.root(account: account)
            try FileManager.default.createDirectory(at: ProjectSyncIO.recordDirectory(root), withIntermediateDirectories: true)
            return root
        }
        try requireAccount(accountEpoch)
        let urls = try await discover(backup: backup, automatic: automatic)
        try requireAccount(accountEpoch)
        let known = cache
        let verified = uploaded
        let result = try await backup.transfer(AppString.checkingSyncList.rawValue, automatic: automatic, requireBackupEnabled: false,
                                               syncPermission: { self.transferPermitted(backup, automatic: automatic) }) { _ -> SyncHeaderResult in
            // Revalidate the account before touching the previously resolved container.
            _ = try ProjectSyncIO.root(account: account)
            let folder = ProjectSyncIO.recordDirectory(root)
            let local = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            // 목록에서 한번 본 immutable header는 보존. 일시적인 누락을 원격 삭제로 해석하지 않는다.
            var records = known
            var uploaded = verified
            var candidates: [String: (url: URL, promised: Bool)] = [:]
            for url in local where ProjectSyncIO.isRevisionURL(url, in: folder) {
                candidates[url.lastPathComponent] = (url, false)
            }
            // Prefer metadata-query URLs, which can represent cloud-only files.
            for url in urls where ProjectSyncIO.isRevisionURL(url, in: folder) {
                candidates[url.lastPathComponent] = (url, true)
            }
            for candidate in candidates.values {
                try Task.checkCancellation()
                let url = candidate.url
                guard let id = UUID(uuidString: String(url.lastPathComponent.dropLast(ProjectSyncIO.suffix.count))) else { continue }
                let record: ProjectSyncRevision
                if let cached = records[id] { record = cached }
                else {
                    record = try ProjectSyncIO.readRevision(url, promised: candidate.promised)
                    records[id] = record
                }
                if !uploaded.contains(id), try ProjectBackupCloud.uploaded(url, promised: candidate.promised) { uploaded.insert(id) }
            }
            return SyncHeaderResult(records: records, uploaded: uploaded,
                graphs: records == known ? nil : Dictionary(grouping: records.values, by: \.projectID).mapValues { ProjectSyncGraph(Array($0)) })
        }
        try requireAccount(accountEpoch)
        if automatic && !automaticPermitted(backup) { throw CancellationError() }
        let catalogChanged = cache != result.records || uploaded != result.uploaded || lastCheckedAt == nil
        if cache != result.records {
            cache = result.records
            if let updatedGraphs = result.graphs { graphs = updatedGraphs }
        }
        if uploaded != result.uploaded { uploaded = result.uploaded }
        lastCheckedAt = .now
        if catalogChanged { persistCatalog() }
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
    func updateEnabled(_ value: Bool, backup: ProjectBackupCoordinator, selected: Set<UUID> = [], connectNew: Bool? = nil) async throws {
        try await backup.withForegroundOperation(allowsEditing: true) {
            try await waitForHandoff(backup: backup, allowsEditing: true)
            try setEnabled(value, selected: selected, connectNew: connectNew)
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
        requestAutomaticCheck()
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
            projectFailures[id] = syncErrorDescription(error)
            throw ProjectSyncProjectFailure(underlying: error)
        }
    }

    // 프로젝트 로컬 변경을 감지하기 위한 작은 메타데이터/파일 stamp만 읽음. 파일 본체는 utility 큐에서.
    private func input(_ project: EditProject, library: ProjectLibrary) throws -> (ProjectBackupInput, String) {
        let input = try library.backupInput(for: project.id)
        let fingerprint = try ProjectSyncIO.fingerprint(input)
        observedProjects[project.id] = SyncProjectStamp(input.project)
        lastFingerprintCheck[project.id] = .now
        if fingerprints[project.id] != fingerprint { fingerprints[project.id] = fingerprint }
        return (input, fingerprint)
    }

    private func prepareInput(_ project: EditProject, library: ProjectLibrary) async throws -> (ProjectBackupInput, String) {
        let request = try library.backupInputRequest(for: project.id)
        let task = Task.detached(priority: .utility) {
            let input = try request.load()
            return (input, try ProjectSyncIO.fingerprint(input))
        }
        let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        try Task.checkCancellation()
        guard library.projects.first(where: { $0.id == project.id }) == result.0.project,
              !library.indexLoadFailed, !library.indexSaveFailed else { throw ProjectBackupError.changed }
        observedProjects[project.id] = SyncProjectStamp(result.0.project)
        lastFingerprintCheck[project.id] = .now
        if fingerprints[project.id] != result.1 { fingerprints[project.id] = result.1 }
        return result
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
        let manifest = try await backup.transfer(AppString.preparingSyncData.rawValue, automatic: automatic, requireBackupEnabled: false,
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
                                           name: manifest.project.name, bytes: manifest.logicalBytes, manifestID: manifest.id,
                                           deviceKind: backup.syncDeviceKind)
        try change(manifest.project.id) { $0.pendingRevision = revision; $0.pendingFingerprint = fingerprint }
    }

    private func flush(_ id: UUID, link: ProjectSyncLink, backup: ProjectBackupCoordinator, automatic: Bool) async throws -> Bool {
        try checkProjectWork(id)
        guard let record = link.pendingRevision else { return false }
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        let state = try await backup.transfer(AppString.checkingIcloudStorage.rawValue, automatic: automatic, requireBackupEnabled: false,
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
            name: source.name, bytes: source.bytes, manifestID: source.manifestID, deleted: deleted,
            deviceKind: backup.syncDeviceKind)
        try change(source.projectID) { $0.pendingRevision = record; $0.pendingFingerprint = fingerprint }
    }

    // 오프라인/동시에 수정한 경우 base 가지에서 새 버전을 만든다. 원격 head를 부모로 몰래 채택하지 않는다.
    private func synchronizeOne(library: ProjectLibrary, backup: ProjectBackupCoordinator, automatic: Bool, target: UUID? = nil) async throws -> UUID? {
        try requireAccount()
        if automatic && !automaticPermitted(backup) { throw CancellationError() }
        guard !backup.editing, !library.indexLoadFailed, !library.indexSaveFailed else { throw ProjectBackupError.busy }
        let sorted = ledger.activeProjectIDs.filter { target == nil || $0 == target }
        let split = lastProcessed.flatMap { sorted.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let ids = Array(sorted.dropFirst(split)) + Array(sorted.prefix(split))
        var firstFailure: ProjectSyncProjectFailure?
        for id in ids {
            await Task.yield()
            try Task.checkCancellation()
            if automatic && !automaticPermitted(backup) { throw CancellationError() }
            guard !backup.editing else { throw CancellationError() }
            guard linked(id), let link = ledger.links[id], link.pendingRevision != nil else { continue }
            lastProcessed = id
            do {
                if try await withProjectWork(id, operation: { try await flush(id, link: link, backup: backup, automatic: automatic) }) { return id }
            } catch ProjectSyncWorkInterruption.paused { continue }
            catch let failure as ProjectSyncProjectFailure {
                if firstFailure == nil { firstFailure = failure }
                continue
            }
        }
        for id in ids {
            await Task.yield()
            try Task.checkCancellation()
            if automatic && !automaticPermitted(backup) { throw CancellationError() }
            guard !backup.editing else { throw CancellationError() }
            guard linked(id), let link = ledger.links[id], link.pendingRevision == nil,
                   let project = library.projects.first(where: { $0.id == id }) else { continue }
            let graph = graphs[id]
            guard graph?.complete != false else { continue }
            if let base = link.base, graph?.revisions.contains(where: { $0.id == base }) != true { continue }
            // 동일 로컬 저장본/동일 원격 head는 짧은 목록 조회마다 파일·Undo를 재검사하지 않는다.
            // 원격 적용/삭제/명시 실행에는 항상 직접 fingerprint를 확인한다.
            if automatic, !link.pendingDelete, !link.pendingRestore, link.trashDate == nil,
               let base = link.base, graph?.heads.first?.id == base, graph?.heads.count == 1,
               observedProjects[id] == SyncProjectStamp(project), fingerprints[id] == link.fingerprint,
               let checked = lastFingerprintCheck[id], Date().timeIntervalSince(checked) < 300 { continue }
            lastProcessed = id
            do {
                let worked = try await withProjectWork(id) {
                    let (input, fingerprint) = try await prepareInput(project, library: library)
                    try checkProjectWork(id)
                    if automatic && !automaticPermitted(backup) { throw CancellationError() }
                    guard !backup.editing else { throw CancellationError() }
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
                    // 이미 연결된 프로젝트는 보관 방식과 무관하게 원본까지 양방향 자동 갱신.
                    if try await apply(head, library: library, backup: backup,
                                       allowDownload: true, automatic: automatic) != nil { return true }
                    return false
                }
                if worked { return id }
            } catch ProjectSyncWorkInterruption.paused { continue }
            catch let failure as ProjectSyncProjectFailure {
                if firstFailure == nil { firstFailure = failure }
                continue
            }
        }
        if let firstFailure { throw firstFailure }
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
                    var installedRemote = false
                    if processed == nil && preferences.autoDownload,
                       let head = cloudOnly(library: library).first(where: { revision in
                           ledger.shouldKeepRemote(revision.projectID) && uploaded.contains(revision.id) &&
                           !library.projects.contains(where: { $0.id == revision.projectID })
                       }) {
                        try await downloadAutomatically(head, library: library, backup: backup)
                        installedRemote = true
                    }
                    // 준비된 작업 및 이미 OS에 전달한 업로드의 확인을 빠르게 이어갑니다.
                    if processed != nil || installedRemote || ledger.links.values.contains(where: { !$0.isPaused && $0.pendingRevision != nil }) {
                        quietChecks = 0
                        nextAttempt = Date().addingTimeInterval(5)
                    } else {
                        quietChecks = min(quietChecks + 1, 3)
                        // 유휴 상태에서는 30→60→120초. 변경 이벤트는 즉시 재예약.
                        nextAttempt = Date().addingTimeInterval(Double(30 * (1 << max(0, quietChecks - 1))))
                    }
                    errorMessage = nil
                }
                try await Task.sleep(for: .seconds(2))
            } catch is CancellationError { if Task.isCancelled { return }; try? await Task.sleep(for: .seconds(1)) }
            catch is ProjectSyncProjectFailure {
                // 프로젝트별 실패는 해당 행에서 설명합니다. 계정/목록 조회 실패만 전역에 표시합니다.
                errorMessage = nil; nextAttempt = Date().addingTimeInterval(15)
            }
            catch { errorMessage = syncErrorDescription(error); nextAttempt = Date().addingTimeInterval(15) }
        }
    }

    func syncNow(library: ProjectLibrary, backup: ProjectBackupCoordinator, projectID: UUID? = nil) async throws {
        guard !running, !backup.busy, !backup.editing else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; cycleRunning = true
        defer { cycleRunning = false; running = false }
        try await refreshHeaders(backup: backup, automatic: false)
        // Keep the durable pending revision when the OS has not completed an upload.
        // A manual request must not lock the UI indefinitely.
        var stallWatch = ProjectSyncStallWatch()
        while true {
            try Task.checkCancellation()
            try requireAccount()
            try requireManualConditions(backup)
            guard !backup.editing else { throw ProjectBackupError.editingActive }
            if try await synchronizeOne(library: library, backup: backup, automatic: false, target: projectID) != nil {
                stallWatch.progress()
                continue
            }
            guard ledger.activeProjectIDs.contains(where: { (projectID == nil || $0 == projectID) && ledger.links[$0]?.pendingRevision != nil }) else { break }
            if stallWatch.expired() {
                requestAutomaticCheck()
                throw ProjectBackupError.uploadPending
            }
            try await Task.sleep(for: .seconds(3))
        }
        errorMessage = nil
    }

    private func downloadAutomatically(_ head: ProjectSyncRevision, library: ProjectLibrary, backup: ProjectBackupCoordinator) async throws {
        guard automaticPermitted(backup), ledger.shouldKeepRemote(head.projectID) else { return }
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
            let local = try await prepareInput(existing, library: library)
            try requireAccount(accountEpoch)
            guard !backup.editing, ledger.links[head.projectID] == link else { throw ProjectBackupError.changed }
            guard fp == local.1 else { throw ProjectBackupError.changed }
            expected = local.1; sources = local.0.sources; prior = graph.revisions.first { $0.id == (link.contentRevision ?? base) }
        }
        let reuse = sources, previous = prior
        let staging = library.backupStagingURL()
        defer { try? FileManager.default.removeItem(at: staging) }
        let restored = try await backup.transfer(AppString.syncingProject.rawValue, automatic: automatic, requireBackupEnabled: false,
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
        var state = ledger
        state.links[project.id] = ProjectSyncLink(base: head.id, fingerprint: fp, contentRevision: head.id, lastSyncedAt: .now)
        state.setStorageException(project.id, false)
        try commit(state)
        return project
    }

    func open(_ projectID: UUID, library: ProjectLibrary, backup: ProjectBackupCoordinator) async throws -> EditProject {
        guard !running else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; defer { running = false }
        try await refreshHeaders(backup: backup, automatic: false)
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

    // 로컬 파일 제거는 원격 삭제와 독립. 최신 단일 head와 실제 cloud payload를 검증한 후만 제거.
    func canRemoveLocalCopy(_ projectID: UUID) -> Bool {
        guard enabled, linked(projectID), let link = ledger.links[projectID],
              !link.pendingDelete, !link.pendingRestore, link.pendingRevision == nil, link.trashDate == nil,
              let head = graphs[projectID]?.heads.first, graphs[projectID]?.heads.count == 1,
              !head.deleted, head.id == link.base, uploaded.contains(head.id) else { return false }
        return true
    }

    func removeLocalCopy(_ projectID: UUID, library: ProjectLibrary, backup: ProjectBackupCoordinator) async throws {
        guard !running, !backup.editing else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; defer { running = false }
        try await refreshHeaders(backup: backup, automatic: false)
        guard canRemoveLocalCopy(projectID), let link = ledger.links[projectID],
              let project = library.projects.first(where: { $0.id == projectID }),
              let head = graphs[projectID]?.heads.first, let account = ledger.account,
              let fp = link.fingerprint, try input(project, library: library).1 == fp else {
            throw ProjectSyncPolicyError(key: AppString.onlyFullySyncedUpToDateProjectsCanBeRemovedFromThisDevice.rawValue)
        }
        let accountEpoch = epoch
        try await backup.transfer(AppString.verifyingSyncedData.rawValue, requireBackupEnabled: false,
                                  syncPermission: { self.transferPermitted(backup, automatic: false) }) { _ in
            let root = try ProjectSyncIO.root(account: account)
            let manifest = try ProjectSyncIO.readManifest(head, root: root)
            guard try ProjectBackupCloud.complete(manifest, root: root) else { throw ProjectBackupError.uploadPending }
        }
        try requireAccount(accountEpoch)
        try Task.checkCancellation()
        guard !backup.editing, ledger.links[projectID] == link, canRemoveLocalCopy(projectID),
              let current = library.projects.first(where: { $0.id == projectID }),
              try input(current, library: library).1 == fp else { throw ProjectBackupError.changed }
        // 예외를 먼저 원자 저장하면 중간 종료에도 자동으로 다시 가져오지 않는다.
        var state = ledger
        state.setStorageException(projectID, true)
        try commit(state)
        try library.removeSyncedLocalCopy(current)
        lastFingerprintCheck.removeValue(forKey: projectID)
        observedProjects.removeValue(forKey: projectID)
        fingerprints.removeValue(forKey: projectID)
    }

    // 충돌 해결 시 선택한 payload와 모든 확인한 head를 부모로 하는 merge revision을 기록한다.
    // 선택하지 않은 버전은 삭제하지 않고 이전 버전 목록에서 언제든 복사본으로 가져올 수 있다.
    func resolve(_ selected: ProjectSyncRevision, restoring: Bool = false, library: ProjectLibrary,
                 backup: ProjectBackupCoordinator, expectedHeads: [ProjectSyncRevision]? = nil) async throws {
        guard !running else { throw ProjectBackupError.busy }
        try requireManualConditions(backup)
        running = true; defer { running = false }
        try await refreshHeaders(backup: backup, automatic: false)
        let accountEpoch = epoch
        guard let account = ledger.account else { throw ProjectBackupError.unavailable }
        guard !paused(selected.projectID), let graph = graphs[selected.projectID], graph.complete, graph.heads.contains(selected),
              expectedHeads == nil || expectedHeads == graph.heads,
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
            manifestID: selected.manifestID, deleted: restoring ? false : selected.deleted, deviceKind: backup.syncDeviceKind)
        try await backup.transfer(AppString.confirmingSyncVersion.rawValue, requireBackupEnabled: false, syncPermission: { self.transferPermitted(backup, automatic: false) }) { _ in
            let root = try ProjectSyncIO.root(account: account)
            let manifest = try ProjectSyncIO.readManifest(selected, root: root)
            guard try ProjectBackupCloud.complete(manifest, root: root) else { throw ProjectBackupError.uploadPending }
            try ProjectSyncIO.writeRevision(record, root: root)
        }
        try requireAccount(accountEpoch)
        cache[record.id] = record
        graphs[record.projectID] = ProjectSyncGraph(cache.values.filter { $0.projectID == record.projectID })
    }

    // 주 버전 외의 편집 head를 별도 로컬 프로젝트로 보관한 뒤 확정한다.
    func resolveKeepingCopies(_ selected: ProjectSyncRevision, library: ProjectLibrary, backup: ProjectBackupCoordinator,
                              expectedHeads: [ProjectSyncRevision]) async throws {
        try await refresh(backup: backup)
        guard let graph = graphs[selected.projectID], graph.complete, graph.heads.count > 1,
              expectedHeads == graph.heads,
              graph.heads.contains(selected), !selected.deleted, !paused(selected.projectID),
              graph.heads.allSatisfy({ uploaded.contains($0.id) }) else { throw ProjectBackupError.changed }
        if let local = library.projects.first(where: { $0.id == selected.projectID }) {
            guard let link = ledger.links[selected.projectID], link.pendingRevision == nil,
                  !link.pendingDelete, !link.pendingRestore,
                  let fp = link.fingerprint, try input(local, library: library).1 == fp else { throw ProjectBackupError.changed }
        }
        for head in graph.heads where head.id != selected.id && !head.deleted {
            try Task.checkCancellation()
            _ = try await copyVersion(head, library: library, backup: backup)
        }
        // 새 가지가 생겼다면 복사하지 않은 가지까지 합치지 않는다.
        try await resolve(selected, library: library, backup: backup, expectedHeads: graph.heads)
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
            name: selected.name, bytes: selected.bytes, manifestID: selected.manifestID, deleted: true,
            deviceKind: backup.syncDeviceKind)
        try await backup.transfer(AppString.confirmingSyncVersion.rawValue, requireBackupEnabled: false, syncPermission: { self.transferPermitted(backup, automatic: false) }) { _ in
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
        let result = try await backup.transfer(AppString.restoringProject.rawValue, requireBackupEnabled: false, syncPermission: { self.transferPermitted(backup, automatic: false) }) { progress in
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
    var errorDescription: String? { syncErrorDescription(underlying) }
}

// DATA-002의 공통 오류를 동기화 화면에서 백업 용어로 노출하지 않는다.
func syncErrorDescription(_ error: Error) -> String {
    guard let failure = error as? ProjectBackupError else { return error.localizedDescription }
    let key: String
    switch failure {
    case .unavailable: key = AppString.icloudSyncIsUnavailable.rawValue
    case .invalid: key = AppString.syncDataIsDamagedOrUsesAnUnsupportedVersion.rawValue
    case .missing: key = AppString.mediaRequiredForSyncCouldNotBeFound.rawValue
    case .changed: key = AppString.theProjectHasChangedSyncAgain.rawValue
    case .storage: key = AppString.notEnoughStorageSpaceToSync.rawValue
    case .busy: key = AppString.waitingForAnotherOperationToFinish.rawValue
    case .uploadPending: key = AppString.savingToIcloudHasNotFinished.rawValue
    case .editingActive, .unsupportedAssets: return error.localizedDescription
    }
    return FrameLocalization.text(key)
}
private struct ProjectSyncPolicyError: LocalizedError {
    let key: String
    var errorDescription: String? { FrameLocalization.text(key) }
}

private struct SyncHeaderResult: Sendable {
    let records: [UUID: ProjectSyncRevision]
    let uploaded: Set<UUID>
    let graphs: [UUID: ProjectSyncGraph]?
}

private struct SyncCatalog: Codable, Sendable {
    let account: Data
    let records: [UUID: ProjectSyncRevision]
    let uploaded: Set<UUID>
    let checkedAt: Date
}
private struct SyncCatalogRestore: Sendable {
    let catalog: SyncCatalog
    let graphs: [UUID: ProjectSyncGraph]
}

private struct SyncProjectStamp: Equatable {
    let modifiedAt: Date
    let historyRevision: UUID?
    let name: String
    init(_ project: EditProject) {
        modifiedAt = project.modifiedAt; historyRevision = project.historyRevision; name = project.name
    }
}
