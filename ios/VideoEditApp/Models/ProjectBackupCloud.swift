import Foundation
import SwiftUI
import UIKit
import Network

// iCloud Documents 전용 사용자 저장 공간. 원본은 항상 로컬에 두고, immutable 청크/버전만 업로드합니다.
enum ProjectBackupCloud {
    static let containerID = "iCloud.com.jongseowon.frameeditor"
    static let suffix = ".framebackup.json"
    static let chunkSuffix = ".framechunk"

    static func root() throws -> URL {
        guard FileManager.default.ubiquityIdentityToken != nil,
              let container = FileManager.default.url(forUbiquityContainerIdentifier: containerID) else {
            throw ProjectBackupError.unavailable
        }
        let root = container.appendingPathComponent("FrameBackupV1", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func snapshotURL(_ manifest: ProjectBackupManifest, root: URL) -> URL {
        root.appendingPathComponent(manifest.id.uuidString + suffix)
    }

    // 해시별 폴더로 분산하고 단일 파일은 최대 8MiB. 동일 청크는 프로젝트/버전 간 공유합니다.
    static func chunkURL(_ chunk: ProjectBackupChunk, root: URL) -> URL {
        root.appendingPathComponent(String(chunk.hash.prefix(2)), isDirectory: true)
            .appendingPathComponent(chunk.hash + chunkSuffix)
    }

    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) ||
            (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true
    }

    // NSMetadataQuery returns promised URLs: normal resource values may not exist yet.
    // Never reuse cached upload/download metadata across polling iterations.
    private static func cloudValues(_ url: URL, keys: Set<URLResourceKey>, promised: Bool) throws -> URLResourceValues {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        if promised { return try fresh.promisedItemResourceValues(forKeys: keys) }
        return try fresh.resourceValues(forKeys: keys)
    }

    static func uploaded(_ url: URL, promised: Bool = false) throws -> Bool {
        try syncUploadState(url, promised: promised) == .uploaded
    }

    // 실제 iCloud 파일의 상태만 읽습니다. 준비 완료/시스템 전송 중/전송 대기를 구분합니다.
    static func syncUploadState(_ url: URL, promised: Bool = false) throws -> ProjectSyncUploadState {
        try Task.checkCancellation()
        let values = try cloudValues(url, keys: [.ubiquitousItemIsUploadedKey,
            .ubiquitousItemIsUploadingKey, .ubiquitousItemUploadingErrorKey], promised: promised)
        if let error = values.ubiquitousItemUploadingError { throw error }
        if values.ubiquitousItemIsUploaded == true { return .uploaded }
        if values.ubiquitousItemIsUploading == true { return .uploading }
        return .waiting
    }

    static func syncUploadState(_ manifest: ProjectBackupManifest, root: URL) throws -> ProjectSyncUploadState {
        var state = try syncUploadState(snapshotURL(manifest, root: root))
        for chunk in manifest.uniqueChunks {
            try Task.checkCancellation()
            state = ProjectSyncUploadState.combined(state, try syncUploadState(chunkURL(chunk, root: root)))
        }
        return state
    }

    // iCloud 파일과 OS 동기화 데몬의 접근 조정. 기존 immutable 내용은 덮어쓰지 않습니다.
    static func write(_ data: Data, to url: URL) throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var failure: Error?
        coordinator.coordinate(writingItemAt: url, options: [], error: &coordinationError) { target in
            do {
                if !exists(target) {
                    try ProjectBackupIO.ensureSpace(UInt64(data.count), at: target.deletingLastPathComponent())
                    try data.write(to: target, options: .atomic)
                }
            } catch { failure = error }
        }
        if let error = coordinationError { throw error }
        if let failure { throw failure }
    }

    static func read(_ url: URL, maximumBytes: Int, promised: Bool = false) throws -> Data {
        try Task.checkCancellation()
        let manager = FileManager.default
        // 파일이 클라우드에만 있으면 해당 항목 다운로드를 요청하고 실제 준비 상태를 확인합니다.
        let deadline = Date().addingTimeInterval(180)
        var requested = false
        while true {
            try Task.checkCancellation()
            let values: URLResourceValues?
            do {
                values = try cloudValues(url, keys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey], promised: promised)
            } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
                (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) {
                // The OS may not have materialized a placeholder yet; request the download.
                values = nil
            }
            if let error = values?.ubiquitousItemDownloadingError { throw error }
            if values?.ubiquitousItemDownloadingStatus == .current ||
                (values?.ubiquitousItemDownloadingStatus == nil && manager.fileExists(atPath: url.path)) { break }
            if !requested { try manager.startDownloadingUbiquitousItem(at: url); requested = true }
            guard Date() < deadline else { throw ProjectBackupError.uploadPending }
            Thread.sleep(forTimeInterval: 0.3)
        }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
            result = Result {
                let stamp = try ProjectBackupIO.stamp(target)
                guard stamp.length <= UInt64(maximumBytes) else { throw ProjectBackupError.invalid }
                let handle = try FileHandle(forReadingFrom: target)
                defer { try? handle.close() }
                return try ProjectBackupIO.readExact(handle, count: Int(stamp.length))
            }
        }
        if let error = coordinationError { throw error }
        guard let result else { throw ProjectBackupError.missing }
        return try result.get()
    }

    static func remove(_ url: URL) throws {
        try Task.checkCancellation()
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var failure: Error?
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { target in
            do { if exists(target) { try FileManager.default.removeItem(at: target) } }
            catch { failure = error }
        }
        if let error = coordinationError { throw error }
        if let failure { throw failure }
    }

    static func stage(_ input: ProjectBackupInput, deviceID: UUID, previous: ProjectBackupManifest?,
                      root: URL, progress: (UInt64, UInt64) -> Void) throws -> ProjectBackupManifest {
        let manifest = try ProjectBackupIO.build(input, deviceID: deviceID, previous: previous,
            canReuse: { exists(chunkURL($0, root: root)) },
            consume: { chunk, data in try write(data, to: chunkURL(chunk, root: root)) }, progress: progress)
        try Task.checkCancellation()
        try write(ProjectBackupIO.manifestData(manifest), to: snapshotURL(manifest, root: root))
        return manifest
    }

    static func complete(_ manifest: ProjectBackupManifest, root: URL) throws -> Bool {
        try Task.checkCancellation()
        guard try uploaded(snapshotURL(manifest, root: root)) else { return false }
        for chunk in manifest.uniqueChunks {
            try Task.checkCancellation()
            if try uploaded(chunkURL(chunk, root: root)) == false { return false }
        }
        return true
    }

    static func restore(_ manifest: ProjectBackupManifest, root: URL, staging: URL,
                        progress: (UInt64, UInt64) -> Void) throws -> ProjectBackupRestore {
        try ProjectBackupIO.restore(manifest, staging: staging, read: {
            try read(chunkURL($0, root: root), maximumBytes: $0.length)
        }, progress: progress)
    }
}

struct ProjectBackupStatus: Identifiable {
    let manifest: ProjectBackupManifest
    let uploaded: Bool
    var id: UUID { manifest.id }
}

// 화면 수명과 수동 작업 수명을 별도로 유지합니다. 화면이 먼저 사라져도 수동 작업 종료 전에는 자동 작업이 시작되지 않습니다.
struct ProjectCloudForegroundGate {
    private var sessions = Set<UUID>()
    private var syncSessions = Set<UUID>()
    private(set) var operationActive = false
    var hasPriority: Bool { !sessions.isEmpty || !syncSessions.isEmpty || operationActive }
    var blocksAutomaticSync: Bool { !sessions.isEmpty || operationActive }

    mutating func setSession(_ id: UUID, active: Bool, sync: Bool = false) {
        if sync {
            if active { syncSessions.insert(id) } else { syncSessions.remove(id) }
        } else {
            if active { sessions.insert(id) } else { sessions.remove(id) }
        }
    }

    mutating func acquire() -> Bool {
        guard !operationActive else { return false }
        operationActive = true
        return true
    }

    mutating func release() { operationActive = false }
}

enum ProjectCloudHandoff: Equatable {
    case ready, waiting, blocked, editingActive

    static func decision(editing: Bool, syncRunning: Bool, syncAutomatic: Bool,
                         backupRunning: Bool, transferBusy: Bool, transferAutomatic: Bool,
                         allowsEditing: Bool = false) -> Self {
        if editing && !allowsEditing { return .editingActive }
        if (syncRunning && !syncAutomatic) || (transferBusy && !transferAutomatic) { return .blocked }
        if syncRunning || backupRunning || transferBusy { return .waiting }
        return .ready
    }

    @MainActor static func waitUntilReady(timeout: Duration = .seconds(60),
                                          state: @MainActor () -> Self) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            try Task.checkCancellation()
            switch state() {
            case .ready: return
            case .blocked: throw ProjectBackupError.busy
            case .editingActive: throw ProjectBackupError.editingActive
            case .waiting:
                guard clock.now < deadline else { throw ProjectBackupError.busy }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

@MainActor
final class ProjectBackupCoordinator: ObservableObject {
    nonisolated static let autoKey = "frame.backup.auto"
    nonisolated static let wifiKey = "frame.backup.wifi"
    nonisolated static let chargingKey = "frame.backup.charging"
    private static let deviceKey = "frame.backup.device"
    private static let consentKey = "frame.backup.consent"
    private static let identityKey = "frame.backup.identity"
    let deviceID: UUID
    var syncDeviceKind: String {
        #if targetEnvironment(macCatalyst)
        return "Mac"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }
    private let catalogURL: URL
    private let monitor = NWPathMonitor()
    private let catalogQueue = DispatchQueue(label: "FRAME.backup.catalog", qos: .utility) // l10n-ignore: 백업 큐 식별자
    @Published private(set) var suitableNetwork = false
    @Published private(set) var connectedNetwork = false
    private var cancelWork: (() -> Void)?
    private var operationID: UUID?
    @Published private var editorSessions: Set<UUID> = []
    @Published private var foregroundGate = ProjectCloudForegroundGate()
    @Published private(set) var automaticBackupRunning = false
    private var identityObserver: NSObjectProtocol?
    private var verifiedIDs: Set<UUID> = []
    private var identityEpoch = UUID()
    // 최근 버전 목록은 로컬 캐시에만 보관. iCloud 자체가 백업의 원본입니다.
    private var ownSnapshots: [ProjectBackupManifest] = []
    @Published private(set) var busy = false
    @Published private(set) var progress = 0.0
    @Published private(set) var processedBytes: UInt64 = 0
    @Published private(set) var totalBytes: UInt64 = 0
    @Published private(set) var versions: [ProjectBackupStatus] = []
    @Published private(set) var referencedBytes: UInt64 = 0
    @Published private(set) var status = AppString.waitingForBackup.rawValue
    @Published private(set) var lastError: String?
    @Published private(set) var lastUploaded: Date?
    @Published private(set) var cloudAvailable = false
    @Published private(set) var automatic = false
    private var nextAttempt: Date = .distantPast
    private let suppressedKey = "frame.backup.deletedRevisions"
    private func revision(_ project: EditProject) -> String? {
        (try? JSONEncoder.projectEncoder.encode(project)).map(ProjectBackupIO.digest)
    }

    init() {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: Self.deviceKey), let id = UUID(uuidString: value) { deviceID = id }
        else { let id = UUID(); defaults.set(id.uuidString, forKey: Self.deviceKey); deviceID = id }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        catalogURL = folder.appendingPathComponent("FRAME-backup-index.json")
        if let data = try? Data(contentsOf: catalogURL),
           let decoded = try? JSONDecoder.projectDecoder.decode([ProjectBackupManifest].self, from: data) {
            ownSnapshots = decoded.filter { $0.deviceID == deviceID && (try? $0.validate()) != nil }
        }
        checkIdentity()
        identityObserver = NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkIdentity() }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            let suitable = connected && !path.isExpensive && !path.isConstrained && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
            Task { @MainActor [weak self] in
                self?.connectedNetwork = connected; self?.suitableNetwork = suitable
                // 각 전송의 타이머가 해당 백업/동기화 정책으로 취소를 판단합니다.
            }
        }
        monitor.start(queue: DispatchQueue(label: "FRAME.backup.network", qos: .utility)) // l10n-ignore: 백업 큐 식별자
    }

    deinit {
        monitor.cancel()
        if let identityObserver { NotificationCenter.default.removeObserver(identityObserver) }
    }

    // Apple 계정 변경 후 이전 계정에 대한 동의나 캐시를 새 계정에 적용하지 않습니다.
    private func checkIdentity() {
        let defaults = UserDefaults.standard
        let current = FileManager.default.ubiquityIdentityToken
        let old = defaults.data(forKey: Self.identityKey).flatMap { try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData($0) }
        let same = current?.isEqual(old) == true
        if !same {
            identityEpoch = UUID()
            cancel()
            defaults.set(false, forKey: Self.autoKey); defaults.set(false, forKey: Self.consentKey)
            ownSnapshots.removeAll(); verifiedIDs.removeAll(); versions.removeAll(); referencedBytes = 0; lastUploaded = nil
            cloudAvailable = false
            defaults.removeObject(forKey: suppressedKey)
            let url = catalogURL
            catalogQueue.async { try? FileManager.default.removeItem(at: url) }
            if let current, let data = try? NSKeyedArchiver.archivedData(withRootObject: current, requiringSecureCoding: false) {
                defaults.set(data, forKey: Self.identityKey)
            } else { defaults.removeObject(forKey: Self.identityKey) }
        }
    }

    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.autoKey) && UserDefaults.standard.bool(forKey: Self.consentKey) }
    func setAutoEnabled(_ value: Bool) {
        if value {
            checkIdentity()
            guard FileManager.default.ubiquityIdentityToken != nil else {
                lastError = ProjectBackupError.unavailable.localizedDescription; return
            }
            UserDefaults.standard.set(true, forKey: Self.consentKey)
        }
        UserDefaults.standard.set(value, forKey: Self.autoKey)
        if !value && automatic { cancel() }
    }
    private var networkAllowed: Bool {
        let wifi = UserDefaults.standard.object(forKey: Self.wifiKey) as? Bool ?? true
        return wifi ? suitableNetwork : connectedNetwork
    }
    private var powerAllowed: Bool {
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled,
              ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return false }
        if UserDefaults.standard.bool(forKey: Self.chargingKey) {
            #if targetEnvironment(macCatalyst)
            // 전원 상태를 확인할 수 없는 Catalyst 구성은 충전 전용 자동 작업을 시작하지 않습니다.
            return false
            #else
            UIDevice.current.isBatteryMonitoringEnabled = true
            return [.charging, .full].contains(UIDevice.current.batteryState)
            #endif
        }
        return true
    }
    // 다른 창에서도 관리 화면과 수동 요청이 자동 작업보다 먼저입니다.
    var foregroundOperationActive: Bool { foregroundGate.operationActive }
    var hasForegroundPriority: Bool { foregroundGate.hasPriority }
    var automaticWorkPermitted: Bool { !hasForegroundPriority && editorSessions.isEmpty && networkAllowed && powerAllowed }
    var automaticTransferAllowed: Bool { automaticWorkPermitted && !busy && !automaticBackupRunning }
    // 동기화는 백업의 Wi-Fi/충전 설정과 독립입니다. 동기화 관리 화면은 자동 동기화를 막지 않습니다.
    func syncBlockReason(_ preferences: ProjectSyncPreferences, automatic: Bool) -> String? {
        #if targetEnvironment(macCatalyst)
        let supportsCharging = false
        let charging = false
        #else
        let supportsCharging = true
        if preferences.chargingOnly {
            UIDevice.current.isBatteryMonitoringEnabled = true
        }
        let charging = [.charging, .full].contains(UIDevice.current.batteryState)
        #endif
        return preferences.waitReason(editing: editing, connected: connectedNetwork, unmetered: suitableNetwork,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            hot: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue,
            charging: charging, supportsCharging: supportsCharging, automatic: automatic)
    }
    func syncAutomaticWorkPermitted(_ preferences: ProjectSyncPreferences) -> Bool {
        preferences.mode == .automatic && !foregroundGate.blocksAutomaticSync &&
            !automaticBackupRunning && syncBlockReason(preferences, automatic: true) == nil
    }
    var editing: Bool { !editorSessions.isEmpty }
    func cancel() { cancelWork?() }
    func suspendAutomatic() { if automatic { cancel() } }
    func setManagementSession(_ session: UUID, active: Bool) {
        foregroundGate.setSession(session, active: active)
        if active { suspendAutomatic() }
    }
    func setSyncManagementSession(_ session: UUID, active: Bool) {
        foregroundGate.setSession(session, active: active, sync: true)
        // 백업만 양보시키고 이미 진행 중인 자동 동기화는 중지하지 않습니다.
        if active && automaticBackupRunning { suspendAutomatic() }
    }

    // 여러 번의 transfer/메타데이터 조회 사이에도 자동 작업이 끼어들지 않도록 소유권을 유지합니다.
    func withForegroundOperation<T>(allowsEditing: Bool = false, _ operation: @MainActor () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        guard allowsEditing || editorSessions.isEmpty else { throw ProjectBackupError.editingActive }
        guard foregroundGate.acquire() else { throw ProjectBackupError.busy }
        defer { foregroundGate.release() }
        suspendAutomatic()
        return try await operation()
    }
    func setEditing(_ session: UUID, active: Bool) {
        if active { editorSessions.insert(session); suspendAutomatic() }
        else { editorSessions.remove(session) }
    }

    private func persistCatalog() {
        let snapshots = ownSnapshots
        let destination = catalogURL
        let epoch = identityEpoch
        catalogQueue.async { [weak self] in
            do {
                try JSONEncoder.projectEncoder.encode(snapshots).write(to: destination, options: .atomic)
                var url = destination
                var values = URLResourceValues(); values.isExcludedFromBackup = true
                try? url.setResourceValues(values)
            } catch {
                let message = error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self, self.identityEpoch == epoch else { return }
                    self.lastError = message
                }
            }
        }
    }

    // 한 번에 하나의 작업, 메인 액터 밖에서 I/O 수행. 모든 진입 경로에서 취소를 전달.
    func transfer<T: Sendable>(_ title: String, automatic: Bool = false, requireBackupEnabled: Bool = true,
                                      syncPermission: (@MainActor () -> Bool)? = nil,
                                      operation: @escaping @Sendable (@escaping @Sendable (UInt64, UInt64) -> Void) throws -> T) async throws -> T {
        if !(syncPermission?() ?? (!automatic || automaticWorkPermitted)) { throw CancellationError() }
        guard editorSessions.isEmpty else { throw ProjectBackupError.editingActive }
        guard !busy else { throw ProjectBackupError.busy }
        try Task.checkCancellation()
        let token = UUID()
        let epoch = identityEpoch
        operationID = token; busy = true; self.automatic = automatic
        progress = 0; totalBytes = 0; processedBytes = 0; lastError = nil; status = title
        let task = Task.detached(priority: automatic ? .utility : .userInitiated) { [weak self] in
            let throttle = BackupProgressThrottle()
            // 진행률 게시를 제한하여 큰 프로젝트에서 UI 이벤트 과밀 방지.
            return try operation { done, total in
                let fraction = total == 0 ? 0 : Double(done) / Double(total)
                guard throttle.shouldPublish(fraction) else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.operationID == token else { return }
                    self.processedBytes = done; self.totalBytes = total; self.progress = min(1, fraction)
                }
            }
        }
        cancelWork = { task.cancel() }
        let guardTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                if !(syncPermission?() ?? (!automatic || self.automaticWorkPermitted)) ||
                    (automatic && requireBackupEnabled && !self.enabled) {
                    task.cancel(); return
                }
            }
        }
        defer { guardTask.cancel(); cancelWork = nil; operationID = nil; busy = false; self.automatic = false }
        do {
            let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            guard epoch == identityEpoch, !task.isCancelled else { throw CancellationError() }
            try Task.checkCancellation()
            if !(syncPermission?() ?? (!automatic || automaticWorkPermitted)) { throw CancellationError() }
            status = AppString.operationComplete.rawValue; progress = 1
            return result
        } catch {
            status = error is CancellationError ? AppString.waitingForBackup.rawValue : AppString.backupFailed.rawValue
            if !(error is CancellationError) { lastError = error.localizedDescription }
            throw error
        }
    }

    func backup(_ project: EditProject, library: ProjectLibrary, automatic: Bool = false) async throws {
        guard !busy else { throw ProjectBackupError.busy }
        checkIdentity()
        if automatic && !enabled { throw CancellationError() }
        let input = try library.backupInput(for: project.id)
        let previous = ownSnapshots.filter { $0.project.id == project.id }.max { $0.createdAt < $1.createdAt }
        let id = deviceID
        let manifest = try await transfer(AppString.preparingBackup.rawValue, automatic: automatic) { progress in
            let root = try ProjectBackupCloud.root()
            return try ProjectBackupCloud.stage(input, deviceID: id, previous: previous, root: root, progress: progress)
        }
        ownSnapshots.append(manifest); persistCatalog()
        var suppressed = UserDefaults.standard.dictionary(forKey: suppressedKey) as? [String: String] ?? [:]
        suppressed.removeValue(forKey: manifest.project.id.uuidString)
        UserDefaults.standard.set(suppressed, forKey: suppressedKey)
        status = AppString.waitingForIcloudUpload.rawValue
        cloudAvailable = true
        // 로컬 staging 완료를 실제 클라우드 백업 완료로 표시하지 않습니다.
        try await checkOwnUploads(automatic: automatic)
    }

    // 동일 기기에서 만들어진 최신 완전한 버전이 확인된 뒤에만 오래된 manifest를 정리.
    // 공용 청크는 다른 기기의 미동기화 manifest가 참조할 수 있으므로 자동 삭제하지 않습니다.
    func checkOwnUploads(automatic: Bool = false) async throws {
        guard !busy, !ownSnapshots.isEmpty else { return }
        let snapshots = ownSnapshots
        let verified = verifiedIDs
        let result = try await transfer(AppString.checkingBackupStatus.rawValue, automatic: automatic) { _ -> [UUID] in
            let root = try ProjectBackupCloud.root()
            var done: [UUID] = []
            for manifest in snapshots {
                if verified.contains(manifest.id) { done.append(manifest.id); continue }
                if try ProjectBackupCloud.complete(manifest, root: root) { done.append(manifest.id) }
            }
            return done
        }
        let completed = Set(result)
        verifiedIDs = completed
        lastUploaded = ownSnapshots.filter { completed.contains($0.id) }.map(\.createdAt).max()
        status = ownSnapshots.allSatisfy { completed.contains($0.id) } ? AppString.backupComplete.rawValue : AppString.waitingForIcloudUpload.rawValue
        let groups = Dictionary(grouping: ownSnapshots, by: { $0.project.id })
        let obsolete = groups.values.flatMap { group -> [ProjectBackupManifest] in
            let complete = group.filter { completed.contains($0.id) }.sorted { $0.createdAt > $1.createdAt }
            guard complete.count >= 5, let cutoff = complete.prefix(5).last?.createdAt else { return [] }
            let retained = Set(complete.prefix(5).map(\.id))
            return group.filter { !retained.contains($0.id) && $0.createdAt <= cutoff }
        }
        guard !obsolete.isEmpty else { return }
        let deleted = try await transfer(AppString.checkingBackupStatus.rawValue, automatic: automatic) { _ -> [UUID] in
            let root = try ProjectBackupCloud.root()
            var ids: [UUID] = []
            for item in obsolete {
                try Task.checkCancellation()
                try ProjectBackupCloud.remove(ProjectBackupCloud.snapshotURL(item, root: root))
                ids.append(item.id)
            }
            return ids
        }
        ownSnapshots.removeAll { deleted.contains($0.id) }; verifiedIDs.subtract(deleted); persistCatalog()
        status = ownSnapshots.allSatisfy { completed.contains($0.id) } ? AppString.backupComplete.rawValue : AppString.waitingForIcloudUpload.rawValue
    }

    // 편집기에 들어가면 Home의 task를 취소합니다. 30초 동안 변경이 없는 프로젝트만 처리.
    func autoLoop(library: ProjectLibrary, excluded: @escaping @MainActor () -> Set<UUID> = { [] }, canStart: @escaping @MainActor () -> Bool = { true }) async {
        while !Task.isCancelled {
            do {
                if enabled, canStart(), automaticTransferAllowed, !library.indexLoadFailed, !library.indexSaveFailed,
                   Date() >= nextAttempt {
                    automaticBackupRunning = true
                    defer { automaticBackupRunning = false }
                    nextAttempt = Date().addingTimeInterval(30)
                    let hidden = excluded()
                    let candidates = library.projects.filter { !hidden.contains($0.id) && Date().timeIntervalSince($0.modifiedAt) >= 30 }
                    if let project = candidates.first(where: { candidate in
                        let suppressed = UserDefaults.standard.dictionary(forKey: suppressedKey) as? [String: String] ?? [:]
                        if let digest = revision(candidate), suppressed[candidate.id.uuidString] == digest { return false }
                        guard let last = ownSnapshots.filter({ $0.project.id == candidate.id }).max(by: { $0.createdAt < $1.createdAt }) else { return true }
                        // ISO8601 인코딩 및 저장된 편집 내용 비교. 커서만 이동하면 전체 버전을 만들지 않습니다.
                        return (try? JSONEncoder.projectEncoder.encode(candidate)) != (try? JSONEncoder.projectEncoder.encode(last.project))
                    }) {
                        try await backup(project, library: library, automatic: true)
                    } else if ownSnapshots.contains(where: { !verifiedIDs.contains($0.id) }) { try await checkOwnUploads(automatic: true) }
                }
                try await Task.sleep(for: .seconds(5))
            } catch is CancellationError {
                if Task.isCancelled { return }
            } catch {
                lastError = error.localizedDescription
                nextAttempt = Date().addingTimeInterval(60)
            }
        }
    }

    // iOS의 iCloud 문서 목록은 메타데이터 질의로 조회. 실제 파일은 별도 백그라운드에서 읽습니다.
    private func discover() async throws -> [URL] {
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope, NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K ENDSWITH %@", NSMetadataItemFSNameKey, ProjectBackupCloud.suffix) // l10n-ignore: 메타데이터 조회 조건식
        guard query.start() else { throw ProjectBackupError.unavailable }
        defer { query.stop() }
        try await Task.sleep(for: .milliseconds(400))
        let start = Date()
        while query.isGathering {
            try Task.checkCancellation()
            guard Date().timeIntervalSince(start) < 15 else { throw ProjectBackupError.uploadPending }
            try await Task.sleep(for: .milliseconds(250))
        }
        query.disableUpdates()
        return query.results.compactMap { ($0 as? NSMetadataItem)?.value(forAttribute: NSMetadataItemURLKey) as? URL }
    }

    func refresh() async throws {
        guard !busy else { throw ProjectBackupError.busy }
        let epoch = identityEpoch
        let root = try await transfer(AppString.checkingBackupStatus.rawValue) { _ in try ProjectBackupCloud.root() }
        cloudAvailable = true
        let urls = try await discover().filter { $0.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL }
        guard epoch == identityEpoch else { throw CancellationError() }
        let own = ownSnapshots
        // metadata 질의가 아직 자체 신규 버전을 모르더라도 로컬 staging 항목을 합쳐 표시.
        let result = try await transfer(AppString.checkingBackupStatus.rawValue) { _ -> BackupVersionResult in
            var items = own.filter { ProjectBackupCloud.exists(ProjectBackupCloud.snapshotURL($0, root: root)) }
            var skipped = 0
            for url in urls where !items.contains(where: { ProjectBackupCloud.snapshotURL($0, root: root).lastPathComponent == url.lastPathComponent }) {
                try Task.checkCancellation()
                do {
                    // 목록에서 아직 manifest가 다운로드되지 않았다면 내려받은 뒤 표시.
                    let value = try ProjectBackupIO.decodeManifest(ProjectBackupCloud.read(url, maximumBytes: ProjectBackupIO.manifestLimit, promised: true))
                    guard ProjectBackupCloud.snapshotURL(value, root: root).lastPathComponent == url.lastPathComponent else { throw ProjectBackupError.invalid }
                    items.append(value)
                } catch is CancellationError { throw CancellationError() }
                catch { skipped += 1 }
            }
            var statusError: String?
            let statuses = try items.map { item -> ProjectBackupStatus in
                do { return ProjectBackupStatus(manifest: item, uploaded: try ProjectBackupCloud.complete(item, root: root)) }
                catch is CancellationError { throw CancellationError() }
                catch { statusError = error.localizedDescription; return ProjectBackupStatus(manifest: item, uploaded: false) }
            }
            let unique = Set(items.flatMap { $0.uniqueChunks })
            let bytes = unique.reduce(UInt64(0)) { partial, chunk in
                let (sum, overflow) = partial.addingReportingOverflow(UInt64(chunk.length))
                return overflow ? UInt64.max : sum
            }
            return BackupVersionResult(versions: statuses.sorted { $0.manifest.createdAt > $1.manifest.createdAt }, skipped: skipped,
                                       referencedBytes: bytes, uploadError: statusError)
        }
        versions = result.versions
        referencedBytes = result.referencedBytes
        verifiedIDs = Set(versions.filter(\.uploaded).map(\.id))
        status = versions.contains { !$0.uploaded } ? AppString.waitingForIcloudUpload.rawValue : AppString.backupStatusChecked.rawValue
        if let error = result.uploadError { lastError = error }
        else if result.skipped > 0 { lastError = AppString.someBackupInformationCouldNotBeReadTryAgain.localized }
        lastUploaded = versions.filter(\.uploaded).map { $0.manifest.createdAt }.max()
    }

    func removeVersion(_ version: ProjectBackupStatus) async throws {
        let manifest = version.manifest
        try await transfer(AppString.deletingBackup.rawValue) { _ in
            let root = try ProjectBackupCloud.root()
            try ProjectBackupCloud.remove(ProjectBackupCloud.snapshotURL(manifest, root: root))
        }
        versions.removeAll { $0.id == version.id }; ownSnapshots.removeAll { $0.id == version.id }; verifiedIDs.remove(version.id); persistCatalog()
        if let digest = revision(manifest.project) {
            var suppressed = UserDefaults.standard.dictionary(forKey: suppressedKey) as? [String: String] ?? [:]
            suppressed[manifest.project.id.uuidString] = digest
            UserDefaults.standard.set(suppressed, forKey: suppressedKey)
        }
        // 현재 표시한 목록과 참조 용량을 다시 가져옵니다.
        try await refresh()
    }

    // 사용자 명시 확인 이후에만 전체 iCloud 백업 저장소를 삭제. 로컬 원본/프로젝트는 건드리지 않음.
    func removeAllCloudBackups() async throws {
        setAutoEnabled(false)
        try await transfer(AppString.deletingBackup.rawValue) { _ in
            let root = try ProjectBackupCloud.root()
            try ProjectBackupCloud.remove(root)
        }
        ownSnapshots.removeAll(); verifiedIDs.removeAll(); versions.removeAll(); referencedBytes = 0
        lastUploaded = nil; persistCatalog()
    }

    func export(_ project: EditProject, library: ProjectLibrary, directory: URL) async throws -> URL {
        let input = try library.backupInput(for: project.id)
        let id = deviceID
        return try await transfer(AppString.creatingProjectFile.rawValue) { progress in
            let scoped = directory.startAccessingSecurityScopedResource()
            defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordinationError: NSError?
            var result: Result<URL, Error>?
            coordinator.coordinate(writingItemAt: directory, options: [], error: &coordinationError) { folder in
                result = Result { try ProjectBackupIO.export(input, to: folder, deviceID: id, progress: progress) }
            }
            if let coordinationError { throw coordinationError }
            guard let result else { throw ProjectBackupError.unavailable }
            return try result.get()
        }
    }

    func restoreArchive(_ url: URL, library: ProjectLibrary) async throws -> EditProject {
        let staging = library.backupStagingURL()
        defer { try? FileManager.default.removeItem(at: staging) }
        let result = try await transfer(AppString.restoringProject.rawValue) { progress in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordinationError: NSError?
            var restored: Result<ProjectBackupRestore, Error>?
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { archive in
                restored = Result { try ProjectBackupIO.restoreArchive(archive, staging: staging, progress: progress) }
            }
            if let coordinationError { throw coordinationError }
            guard let restored else { throw ProjectBackupError.missing }
            return try restored.get()
        }
        try Task.checkCancellation()
        return try library.installBackup(result)
    }

    func restoreVersion(_ version: ProjectBackupStatus, library: ProjectLibrary) async throws -> EditProject {
        let staging = library.backupStagingURL()
        defer { try? FileManager.default.removeItem(at: staging) }
        let manifest = version.manifest
        let result = try await transfer(AppString.restoringProject.rawValue) { progress in
            let root = try ProjectBackupCloud.root()
            // 표시용 상태에 의존하지 않고 복원 시 모든 필수 데이터와 해시를 실제 확인.
            return try ProjectBackupCloud.restore(manifest, root: root, staging: staging, progress: progress)
        }
        try Task.checkCancellation()
        return try library.installBackup(result)
    }
}

private struct BackupVersionResult: @unchecked Sendable {
    let versions: [ProjectBackupStatus]
    let skipped: Int
    let referencedBytes: UInt64
    let uploadError: String?
}

// 진행률 콜백은 Sendable이므로 mutable 캡처 대신 lock으로 보호합니다.
private final class BackupProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var previous = 0.0

    func shouldPublish(_ fraction: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard fraction == 1 || fraction - previous >= 0.005 else { return false }
        previous = fraction
        return true
    }
}
