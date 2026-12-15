#!/usr/bin/env python3
"""Home new-project route, import cancellation and native slot source contract."""
from pathlib import Path
root = Path(__file__).resolve().parents[1] / "VideoEditApp"
paths = ["Views/HomeView.swift","Models/ProjectLibrary.swift","Views/FrameAds.swift"]
checks = [
    [
        "if let step = creationStep {",
        "creationRouteContent",
        ".allowsHitTesting(creationStep == nil)",
        ".accessibilityHidden(creationStep != nil)",
        ".id(step)",
        "onClose: finishCreationRoute",
        "FRAME_HOME_CREATE tap count=",
        "FRAME_HOME_CREATE visible step=",
        "FRAME_HOME_CREATE import start",
        "FRAME_HOME_CREATE saved count=",
        "private func closeSelection()",
        "creationStep = EditorPlatformUI.usesFileMediaPicker ? .source : .media",
        "creationTask?.cancel()",
        "creationMedia = .photos(assets)",
        "queueCreationFiles(urls)",
        "let scoped = urls.filter",
        "scoped.forEach { $0.stopAccessingSecurityScopedResource() }",
        "guard let media else { creationStep = nil; return }",
        "if !Task.isCancelled { activeProject = project }",
        "errorMessage = ProjectLibrary.importFailureDescription(error)",
        "searchText = \"\"",
        "!Task.isCancelled && tutorialAutoStart",
        "creationStep == nil"
    ],
    [
        "NSFileWriteOutOfSpaceError",
        "POSIXErrorCode.ENOSPC",
        "Task.detached(priority: .userInitiated)",
        "try await copyImportFile(from: source, to: destination)",
        "try FileManager.default.moveItem(at: temp, to: dest)",
        "try FileManager.default.moveItem(at: source, to: movieDestination)",
        "guard save(project) else { throw ProjectError.indexSaveFailed }",
        "try? FileManager.default.removeItem(at: folder); throw error"
    ],
    [
        ".allowsHitTesting(loaded && !suspended)",
        "view.clipsToBounds = true",
        "viewIfLoaded?.isUserInteractionEnabled = !suspended && adView != nil",
        "ad.heightAnchor.constraint(equalToConstant: 250)"
    ]
]
for path, tokens in zip(paths, checks):
    source = (root / path).read_text(encoding="utf-8")
    for token in tokens:
        assert token in source, f"{path}: {token}"
home = (root / paths[0]).read_text(encoding="utf-8")
for token in ("showNewTemplate", "openPickerAfterTemplate", "showMacMediaSource", "showPicker", "showCreationSheet", "finishCreationSheet"):
    assert token not in home, token
assert home.index("homeStudioActions") < home.index("ScrollView {")
assert "creationStep == nil, activeProject == nil else" not in home
assert "activeProject = nil" in home
assert "if let onClose { onClose() } else { dismiss() }" in home
print("Home project creation source contract passed")
