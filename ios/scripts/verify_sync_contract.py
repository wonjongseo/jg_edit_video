#!/usr/bin/env python3
"""DATA-003 static integration checks; not a substitute for actual Apple builds/device tests."""
from pathlib import Path
import re
import json

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
pbx = (ios / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
model = (app / "Models/ProjectSync.swift").read_text()
sync = (app / "Models/ProjectSyncCoordinator.swift").read_text()
backup = (app / "Models/ProjectBackupCloud.swift").read_text()
library = (app / "Models/ProjectLibrary.swift").read_text()
home = (app / "Views/HomeView.swift").read_text()
view = (app / "Views/ProjectSyncView.swift").read_text()
backup_view = (app / "Views/ProjectBackupView.swift").read_text()
application = (app / "VideoEditAppApp.swift").read_text()
tests = (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()

for source in ("ProjectSync.swift", "ProjectSyncCoordinator.swift", "ProjectSyncView.swift"):
    assert pbx.count(f"{source} in Sources") == 2, source
assert "catch let failure { self.error = failure.localizedDescription }" in backup_view
assert "catch { error = error.localizedDescription }" not in backup_view
for key in ("FrameSyncV1", "parents", "queue.count == byID.count", "referenced.contains", "descends", "30 * 86_400",
            "token.isEqual(expected)", "manager.linkItem", "digest(data) == chunk.hash", "!allowDownload", "recordLimit"):
    assert key in model, key
for key in ("pendingRevision", "pendingFingerprint", "try ProjectBackupCloud.complete(manifest", "ProjectSyncIO.writeRevision",
            "ProjectBackupCloud.uploaded(url, promised: candidate.promised)", "contentRevision", "graph.descends", "link.fingerprint != fingerprint",
            "graph.heads.map", "try input(current", "backup.editing", "requireBackupEnabled: false",
            "try change", "copyVersion", "deleteRemote", "undoLocalDelete", "lastProcessed", "syncNow"):
    assert key in sync, key
flush = sync.split("private func flush(", 1)[1].split("private func stageMarker(", 1)[0]
assert flush.index("guard state == .uploaded else { return state }") < flush.index("try ProjectSyncIO.writeRevision(record")
assert flush.index("guard state == .uploaded else { return false }") < flush.index("value.base = record.id")
assert "guard try ProjectBackupCloud.complete(manifest" in sync
for key in ("installSyncUpdate", "rollbackSyncJournal", "recoverSyncUpdates", ".sync-journal-", "forceCopy", "persistIndex()"):
    assert key in library, key
for key in ("automaticTransferAllowed", "canStart()", "excluded()", "requireBackupEnabled", "editorSessions.isEmpty"):
    assert key in backup, key
for key in ("autoSyncAllowed", "sync.run", "sync.hiddenIDs", "sync.deleteLocally", "sync.stateKey", "sync.cloudOnly",
            "sync.open", "openLocalProject", "ProjectSyncView"):
    assert key in home, key
assert ".environmentObject(sync)" in application
for key in ("sync.updateEnabled", "sync.updateLinked", "sync.resolve", "sync.copyVersion", "sync.deleteRemote", "sync.undoLocalDelete"):
    assert key in view, key
for test in ("testSyncConcurrentEditAndDeleteUseAncestryNotClock", "testSyncInvalidGraphNeverSelectsAHead",
             "testSyncHeaderReplayAndTrashExpiry", "testSyncMetadataUpdateReusesLocalFilesAndPreservesProjectIdentity",
             "testSyncDownloadsOnlyChangedMediaAndRejectsCorruption", "testSyncInterruptedReplacementJournalRecoversOriginal"):
    assert f"func {test}" in tests, test
# 동기화 새 UI 문자열은 기존 로케일 세트와 동일하게 등록한다.
keys = set(re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=', (app / "ko.lproj/Localizable.strings").read_text(), re.M))
for source in (model, sync, view):
    for key in re.findall(r'"([^"\n]*[가-힣][^"\n]*)"', source):
        assert key in keys, key
print("DATA-003 static source/graph/transfer/journal/consent/UX checks passed; Xcode/iCloud execution remains separate.")

# QA-26f: 자동 작업 종료 대기 · 다중 창 · 수동 요청의 전체 수명 예약.
for key in ("ProjectCloudForegroundGate", "ProjectCloudHandoff", "foregroundGate.acquire()",
            "defer { foregroundGate.release() }", "automaticBackupRunning = true",
            "defer { automaticBackupRunning = false }", "!task.isCancelled",
            "syncPermission?() ?? (!automatic || automaticWorkPermitted)"):
    assert key in backup, key
assert "automaticWorkPermitted && !busy && !automaticBackupRunning" in backup
assert "if automatic && !automaticPermitted(backup) { throw CancellationError() }" in sync
assert "try await backup.withForegroundOperation" in sync
assert "try await ProjectCloudHandoff.waitUntilReady" in sync
assert "runningAutomatically = true; running = true; cycleRunning = true" in sync
assert "defer { cycleRunning = false; running = false; runningAutomatically = false }" in sync
for screen, method in ((view, "setSyncManagementSession"), (backup_view, "setManagementSession")):
    assert f"backup.{method}(managementSession, active: true)" in screen
    assert f"backup.{method}(managementSession, active: false)" in screen
    assert "try await sync.performForeground(backup: backup, operation:" in screen
    assert "guard operation == nil else { return }" in screen
    assert "operation?.cancel(); backup.cancel()" not in screen
    assert "backup.cancel(); operation?.cancel()" not in screen
assert "try await sync.performForeground(backup: backup)" in home
for test in ("testCloudForegroundGatePreservesPriorityAcrossWindowsAndRequest",
             "testCloudHandoffWaitsForAutomaticSyncAndBackupToFinish",
             "testCloudHandoffNeverInterruptsManualWorkAndCanCancelOrTimeout"):
    assert f"func {test}" in tests, test
print("QA-26f static foreground reservation, cancellation, automatic handoff, and regression-test registration passed.")

# QA-26g: 편집기 설정에서도 로컬 설정 변경 가능, 원격 적용/전송은 계속 보호.
assert "guard allowsEditing || editorSessions.isEmpty" in backup
assert "withForegroundOperation(allowsEditing: true)" in sync
enabled = sync.split("func updateEnabled(", 1)[1].split("func updateLinked(", 1)[0]
assert "refresh(" not in enabled
assert "try setEnabled(value, selected: selected, connectNew: connectNew)" in sync and "try setLinked(projectID, value: value)" in sync
assert "transferLocked: Bool { locked || backup.editing }" in view
assert "start { try await sync.updateEnabled(true, backup: backup, selected: selected, connectNew: newValue) }" in view
assert "start { try await sync.updateEnabled(false, backup: backup) }" in view
assert "try sync.updateLinked(row.id, value: value, backup: backup)" in view
assert "locked: Bool { backup.editing ||" in backup_view
assert "testCloudSettingsCanChangeDuringEditingWithoutUnlockingTransfers" in tests
print("QA-26g static settings/transfer separation and editing regression checks passed.")

# QA-26h: 프로젝트별 pause는 pending/부모 버전을 보존하고 작업 대상이 같을 때만 취소합니다.
assert "var paused: Bool? = nil" in model
assert "func projectEnabled(_ id: UUID)" in model and "var activeProjectIDs" in model
assert "link.paused = true" in model and "link.paused = nil" in model
assert "let sorted = ledger.activeProjectIDs.filter" in sync
assert "guard linked(id), projectWork.permits(id)" in sync
assert "if !value, projectWork.interrupt(projectID)" in sync
assert "projectWork.begin(id)" in sync and "defer { projectWork.finish() }" in sync
assert "catch ProjectSyncWorkInterruption.paused { continue }" in sync
assert "try checkProjectWork(input.project.id)" in sync and "try checkProjectWork(id)" in flush
assert "try Task.checkCancellation()" in flush
assert "if cycleRunning && linked(head.projectID) { try checkProjectWork(head.projectID) }" in sync
assert "if cycleRunning && ledger.links[head.projectID] != nil { try checkProjectWork(head.projectID) }" in sync
assert "guard enabled, linked(projectID)" in sync
assert "guard enabled, linked(project.id)" in sync
assert "ubiquitousItemIsUploadingKey" in backup
assert "ProjectSyncStatus.preliminary" in sync and "projectFailures[id]" in sync
assert "disabled(!sync.canChangeProjectSettings)" in view and "ForEach(projectRows)" in view
manifest = json.loads((app / "LocalizationKeys.json").read_text())
for key in ("동기화 제외", "동기화 중", "동기화 실패", "동기화 일시 중지"):
    assert manifest[key]["member"] in model and manifest[key]["key"] in keys, key
for test in ("testSyncPausePreservesPendingRevisionAndOnlyExcludesTarget",
             "testSyncPauseInterruptsOnlyOwnedWorkAndRejectsLateCompletionAfterResume",
             "testSyncStatusReflectsOnlyVerifiedWorkAndUploadObservations",
             "testSyncResumeReusesAlreadyStagedChunksAfterInterruptedPreparation"):
    assert f"func {test}" in tests, test
print("QA-26h static project pause/resume, upload-state, targeted cancellation and regression-test registration passed.")

# QA-26i: mode, device-local constraints, automatic lifecycle and explicit manual sync.
assert "var preferences: ProjectSyncPreferences? = nil" in model
assert "enabled && syncPreferences.mode == .automatic" in model
assert "var wifiOnly = true" in model and "var chargingOnly = false" in model and "var autoDownload = false" in model
assert "preferences.mode == .automatic && !foregroundGate.blocksAutomaticSync" in backup
assert "var blocksAutomaticSync: Bool { !sessions.isEmpty || operationActive }" in backup
assert "syncPermission" in backup and "self.transferPermitted(backup, automatic:" in sync
assert "sync.preferences.mode == .manual ||" in home
assert "sync.automaticEnabled && scenePhase == .active" in home
assert "if autoSyncAllowed { await sync.run" in home
assert "if autoSyncAllowed { sync.requestAutomaticCheck() }" in home
assert "Date().timeIntervalSince(project.modifiedAt) >= 30" not in sync
assert "requestAutomaticCheck()" in sync
assert "preferences.autoDownload" in sync and "downloadAutomatically(" in sync
assert "allowDownload: true, automatic: automatic" in sync
manual = sync.split("func syncNow(", 1)[1].split("private func downloadAutomatically(", 1)[0]
assert "while true {" in manual and "try Task.checkCancellation()" in manual
assert "try await synchronizeOne" in manual and "pendingRevision != nil" in manual
assert "try await Task.sleep(for: .seconds(3))" in manual
assert "lastSyncedAt = .now" in flush and "lastCheckedAt = .now" in sync
assert "epoch = UUID()" in sync.split("func updatePreferences(", 1)[1].split("private func automaticPermitted(", 1)[0]
for key in ("자동 동기화 (권장)", "수동 동기화", "지금 동기화", "프로젝트 보관 방식",
            "Wi-Fi에서만 동기화", "충전 중에만 동기화", "마지막 동기화", "파일 준비·가져오기 진행률"):
    assert manifest[key]["member"] in view and manifest[key]["key"] in keys, key
for test in ("testSyncModeDefaultsLegacyLedgerAndPersistence",
             "testSyncManagementScreenAllowsAutomaticSyncButBlocksBackupAndManualOverlap",
             "testSyncIndependentNetworkPowerPolicyAndManualMode"):
    assert f"func {test}" in tests, test
print("QA-26i static mode, lifecycle, policy, explicit sync, cancellation and regression-test registration passed.")

# QA-26j: 보관 방식 분리, 통합 목록, 안전한 로컬 제거, 명시 선택 및 유휴 성능.
assert "var autoConnectNew: Bool? = nil" in model and "var localStorageExceptions: Set<UUID>? = nil" in model
assert "ledger.shouldKeepRemote(revision.projectID)" in sync and "ledger.shouldKeepRemote(head.projectID)" in sync
assert "state.setStorageException(project.id, false)" in sync
evict = sync.split("func removeLocalCopy(", 1)[1].split("func resolve(", 1)[0]
assert evict.index("try await refreshHeaders") < evict.index("try ProjectBackupCloud.complete") < evict.index("try library.removeSyncedLocalCopy")
assert evict.index("try input(current") < evict.index("state.setStorageException(projectID, true)") < evict.index("try library.removeSyncedLocalCopy")
assert "try rollbackSyncJournal(journal)" in library.split("func removeSyncedLocalCopy(", 1)[1].split("func backupInput(", 1)[0]
assert "let entries = visibleLibraryEntries" in home and "ForEach(entries)" in home and "HomeLibraryEntry.remote" in home
assert "projectID: card.id" in home and "sync.connectCreatedProject" in home
assert "sync.resolveKeepingCopies" in view and "expectedHeads == nil || expectedHeads == graph.heads" in sync
assert "Task.detached(priority: .utility)" in sync and "request.load()" in sync
assert "lastFingerprintCheck[id]" in sync and "quietChecks" in sync and "await Task.yield()" in sync
assert "saved.account == account" in sync and "catalogQueue.async" in sync
for test in ("testSyncStoragePolicyPreservesLegacyPreferencesAndExplicitExclusion",
             "testSyncRemovesOnlyLocalCopyAndRestoresSameIdentity"):
    assert f"func {test}" in tests, test
print("QA-26j static storage, integrated home, consent, conflict copies, local eviction and adaptive scheduling checks passed.")

# iCloud startup order, cloud-only metadata, per-project failure isolation and bounded manual wait.
headers = sync.split("private func refreshHeaders(", 1)[1].split("func refresh(", 1)[0]
assert headers.index("let root = try await backup.transfer") < headers.index("try await discover(")
assert headers.index("ProjectSyncIO.root(account: account)") < headers.index("try await discover(")
assert "ProjectSyncIO.isRevisionURL" in headers and "promised: candidate.promised" in headers
assert "promisedItemResourceValues" in backup and "removeAllCachedResourceValues()" in backup
assert "let values = try cloudValues" in backup
one = sync.split("private func synchronizeOne(", 1)[1].split("func run(", 1)[0]
assert one.count("catch let failure as ProjectSyncProjectFailure") == 2
assert one.index("if let firstFailure { throw firstFailure }") > one.rindex("catch let failure as ProjectSyncProjectFailure")
assert "stallWatch.progress()" in manual and "stallWatch.expired()" in manual
assert "throw ProjectBackupError.uploadPending" in manual
assert "testSyncManualUploadWaitHasDeadlineAndResetsOnProgress" in tests
assert "testSyncRevisionDiscoveryMatchesDirectoryPathAndRejectsOtherFolders" in tests
print("iCloud initialization/metadata freshness/failure isolation/manual timeout checks passed.")
