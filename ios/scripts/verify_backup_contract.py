#!/usr/bin/env python3
"""Verify static DATA-002 wiring, not Xcode compilation or iCloud behavior."""
from pathlib import Path
import plistlib
import re

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
pbx = (ios / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
model = (app / "Models/ProjectBackup.swift").read_text()
cloud = (app / "Models/ProjectBackupCloud.swift").read_text()
library = (app / "Models/ProjectLibrary.swift").read_text()
view = (app / "Views/ProjectBackupView.swift").read_text()
home = (app / "Views/HomeView.swift").read_text()
tests = (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()
container = "iCloud.com.jongseowon.frameeditor"

for source in ("ProjectBackup.swift", "ProjectBackupCloud.swift", "ProjectBackupView.swift"):
    assert pbx.count(f"{source} in Sources") == 2, f"Source registration: {source}"
# All six app configurations, including Development Lite NoAds, must keep iCloud signing.
for config in ("Debug", "Release", "Debug Lite", "Release Lite", "Development Lite", "Development Lite NoAds"):
    blocks = re.findall(r"/\* " + re.escape(config) + r" \*/ = \{(.*?)\n\t\t\};", pbx, re.S)
    app_blocks = [block for block in blocks if "CODE_SIGN_ENTITLEMENTS = VideoEditApp/iOS.entitlements;" in block]
    assert len(app_blocks) == 1, config
    assert '"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]" = VideoEditApp/MacCatalyst.entitlements;' in app_blocks[0], config
assert pbx.count("CODE_SIGN_ENTITLEMENTS = VideoEditApp/iOS.entitlements;") == 6
assert pbx.count('CODE_SIGN_ENTITLEMENTS[sdk=macosx*]') == 6
for file in ("iOS.entitlements", "MacCatalyst.entitlements"):
    entitlements = plistlib.loads((app / file).read_bytes())
    assert entitlements["com.apple.developer.icloud-container-identifiers"] == [container]
    assert entitlements["com.apple.developer.ubiquity-container-identifiers"] == [container]
    assert entitlements["com.apple.developer.icloud-services"] == ["CloudDocuments"]
    if file.startswith("Mac"):
        assert entitlements["com.apple.security.device.audio-input"] is True
assert container in cloud
info = plistlib.loads((app / "Info.plist").read_bytes())
declaration = info["UTExportedTypeDeclarations"][0]
assert declaration["UTTypeIdentifier"] == "com.jongseowon.frameeditor.project"
assert declaration["UTTypeTagSpecification"]["public.filename-extension"] == ["frameproject"]
for expected in ("chunkSize = 8 * 1024 * 1024", 'Data("FRAMEPK1".utf8)', "footerSize = 48",
                 "SHA256.hash(data: metadata)", "try Task.checkCancellation()", "readExact",
                 "history.revision == project.historyRevision", "isSymbolicLink", "safeName",
                 "manifest.logicalBytes == offset", "digest(data) == chunk.hash"):
    assert expected in model, expected
for expected in ("NSFileCoordinator", "NSMetadataQueryUbiquitousDataScope", "ubiquitousItemIsUploadedKey",
                 "ubiquitousItemUploadingErrorKey", "Task.detached", "NWPathMonitor", "powerAllowed",
                 "editorSessions.isEmpty", "timeIntervalSince($0.modifiedAt) >= 30", "consentKey",
                 "NSUbiquityIdentityDidChange", "previous: previous", "removeAllCloudBackups"):
    assert expected in cloud, expected
for expected in ("func backupInput", "func installBackup", "project.id = UUID()", "historyDestination", "persistIndex()"):
    assert expected in library, expected
for expected in ("backup.autoLoop", "autoBackupAllowed", "setEditing", ".onOpenURL", "ProjectBackupView"):
    assert expected in home, expected
for expected in ("ShareLink", ".fileImporter", "[.folder]", "showConsent", "restoreVersion", "removeAllCloudBackups"):
    assert expected in view, expected
# Folder export stays separate; both native FRAMEPK1 and Android ZIP must be restorable.
assert re.search(r"allowedContentTypes:\s*choosingFolder\s*\?\s*\[\.folder\]\s*:\s*\[\.frameProject,\s*\.zip\]", view)
assert "backup.restoreArchive(url, library: library)" in view
assert "return try AndroidProjectZIP.restore(handle, size: size, staging: staging, progress: progress)" in model
for test in ("testAndroidZIPRestoresVideoHistoryAndRejectsUnsupportedEdits", "testAndroidZIP64RestoresIndependentAudio",
             "testBackupArchiveRoundTripPreservesHistoryMediaAndCollision", "testBackupIncrementalReuseAndChunkDeduplication",
             "testBackupArchiveRejectsDamagedMediaAndManifest", "testBackupRejectsTraversalAndMissingReferencedFiles",
             "testLocalCloudChunkStoreDeduplicatesAndRestoresWithoutReportingUpload"):
    assert f"func {test}" in tests
print("DATA-002 source/format/entitlement/restore routing check passed; Xcode and real iCloud tests are separate.")
