#!/usr/bin/env python3
"""DATA-003 static integration checks; not a substitute for actual Apple builds/device tests."""
from pathlib import Path
import re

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
            "ProjectBackupCloud.uploaded(url)", "contentRevision", "graph.descends", "link.fingerprint != fingerprint",
            "graph.heads.map", "try input(current", "backup.editing", "requireBackupEnabled: false",
            "try change", "copyVersion", "deleteRemote", "undoLocalDelete", "lastProcessed", "syncNow"):
    assert key in sync, key
assert sync.index("guard try ProjectBackupCloud.complete(manifest") < sync.index("try ProjectSyncIO.writeRevision(record")
for key in ("installSyncUpdate", "rollbackSyncJournal", "recoverSyncUpdates", ".sync-journal-", "forceCopy", "persistIndex()"):
    assert key in library, key
for key in ("automaticTransferAllowed", "canStart()", "excluded()", "requireBackupEnabled", "editorSessions.isEmpty"):
    assert key in backup, key
for key in ("autoSyncAllowed", "sync.run", "sync.hiddenIDs", "sync.deleteLocally", "sync.stateKey", "sync.cloudOnly",
            "sync.open", "openLocalProject", "ProjectSyncView"):
    assert key in home, key
assert ".environmentObject(sync)" in application
for key in ("sync.setEnabled", "sync.setLinked", "sync.resolve", "sync.copyVersion", "sync.deleteRemote", "sync.undoLocalDelete"):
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
