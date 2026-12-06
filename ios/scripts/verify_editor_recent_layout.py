#!/usr/bin/env python3
"""QA-27a: 최근 사용/자동 텍스트 너비/홈 썸네일/내보내기 배치의 정적 연결 확인."""
from pathlib import Path
app = Path(__file__).resolve().parents[1] / "VideoEditApp"
def read(name):
    return (app / name).read_text()
history = read("Models/EditorHistory.swift")
caption = read("Views/EditorLayerTools.swift")
recognition = caption.split("func generateCaptions(", 1)[1].split("func applyCaptionReview(", 1)[0]
assert "rememberRecent(" not in recognition and "pushUndo()" not in recognition

assert "case .caption, .translationSource, .translationTarget, .dictation: 5" in history
assert "default: 20" in history and "seen.insert" in history
assert "defaults.set(recording(id, scope: scope, in: data)" in history
for name, marker in [
    ("EditorLayerTools.swift", "rememberRecent(CaptionLanguageCatalog.canonicalIdentifier(review.locale), scope: .caption)"),
    ("EditorSubtitleViews.swift", "if onApply(requested, translated, options)"),
    ("EditorTransitions.swift", "rememberRecent(kind, scope: .transition)"),
    ("EditorEffects.swift", "rememberRecent(effect.kind, scope: .effect)"),
    ("EditorText.swift", "if final != textModeOriginal"),
    ("EditorStickers.swift", "if final != stickerModeOriginal, let selected"),
    ("EditorVideoEditing.swift", "rememberRecent(preset.rawValue, scope: .clipAnimation)"),
    ("EditorMotion.swift", "if save, edited"),
    ("HomeView.swift", "rememberCreatedTemplate(project)"),
]:
    assert marker in read("Views/" + name), (name, marker)
assert "safeAutomaticWidth ? 0.9 : 1" in read("Views/Theme.swift")
assert "min(maxHeight, max(1, minimumHeight, height))" in read("Views/Theme.swift")
home = read("Views/HomeView.swift")
assert ".task(id: thumbnailRequest)" in home
assert "start = clip.physicalSampleTime(clip.start)" in home
assert "actual >= start - frameDuration - Self.epsilon && actual < end" in home
assert "window.accepts(actualTime.seconds)" in home
assert "retained.insertTimeRange(CMTimeRange(start: sampleStart, end: sampleEnd)" in home
assert "try Task.checkCancellation()" in home and "cache.totalCostLimit = 32 * 1024 * 1024" in home
assert "if loadedRequest == request, thumbnail != nil, !thumbnailNeedsRetry { return }" in home
tests = (app.parent / "VideoEditAppTests/ProjectModelTests.swift").read_text()
assert "testProjectThumbnailSampleWindowNeverUsesDeletedIntro" in tests
assert "testProjectThumbnailDecodesTrimmedVideoAndStillCarrier" in tests
sheet = read("Views/ExportSheet.swift")
geometry = sheet.split("private var geometryControls", 1)[1].split("@MainActor", 1)[0]
assert "LazyVGrid" in geometry and "count: 3" in geometry
assert "ScrollView(.horizontal" not in geometry and "ExportQuality.allCases" in geometry
print("QA-27a static wiring checks passed; XCTest, frame accuracy and Apple UI require Xcode/device.")

# QA-02a: 동일 프로젝트 ID에서도 이름/표시 데이터가 갱신되며 썸네일 작업 ID는 유지됩니다.
library = read("Models/ProjectLibrary.swift")
assert "struct HomeProjectCardData: Identifiable, Equatable" in home
assert "let entries = visibleLibraryEntries" in home and "ForEach(entries)" in home and "case .local(let project): localProjectTile(projectCardData(project))" in home and "if let recent = recentCard" in home
assert "ProjectCard(card: card)" in home and "Text(verbatim: card.name)" in home
assert "presenting: renameProjectID" in home and "isPresented: $showProjectNameEditor" in home
assert "library.rename(projectID: projectID, to: projectName)" in home
assert "editingNameProject" not in home
rename = library.split("func rename(projectID:", 1)[1].split("func duplicate(", 1)[0]
assert "projects.firstIndex(where: { $0.id == projectID })" in rename
assert rename.index("guard persistIndex(updated)") < rename.index("projects = updated")
for test in ("testHomeProjectCardUpdatesNameWithoutChangingIdentityOrThumbnail",
             "testHomeRenamePublishesLatestProjectAndPersistsWithoutChangingHistory",
             "testHomeRenameFailedSaveKeepsPreviousNameInPublishedList"):
    assert f"func {test}" in tests
print("QA-02a static home-card content, rename target, persistence and regression-test registration passed.")

# QA-38: 사용자가 철회한 프로젝트 중심 홈 대신 기존 화면을 유지한다.
assert 'Text("STUDIO")' in home and 'Label(AppString.createSomething.localized' in home
assert 'Button { startNewProject() }' in home and '.accessibilityIdentifier("home.importVideos")' in home
assert 'if let recent = recentCard' in home and 'Text(AppString.continueEditing.localized)' in home
assert 'aspectRatio(1.35, contentMode: .fit)' in home
assert 'HomeProjectGridLayout' not in home and 'home.projectGrid' not in home
assert 'importing || syncOpenTask != nil || library.indexLoadFailed' in home
print("QA-38 static original home, recent shortcut and import/sync guard check passed.")
