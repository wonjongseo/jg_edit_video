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
    ("EditorStickers.swift", "if keep && final != stickerModeOriginal"),
    ("EditorVideoEditing.swift", "rememberRecent(preset.rawValue, scope: .clipAnimation)"),
    ("EditorMotion.swift", "if save, draft.hasChanges"),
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
assert "if loadedRequest == request, thumbnail != nil { return }" in home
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
assert "ForEach(visibleEntries)" in home and "visibleLibraryEntries(entries)" in home
assert "localProjectTile(projectCardData(project), isMostRecent: project.id == recentID)" in home
assert "ProjectCard(card: card, isMostRecent: isMostRecent)" in home and "Text(card.name)" in home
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


# QA-02b: 단일 프로젝트 목록/단일 생성 버튼, 적응 폭 및 동기화/메뉴 진입 보존.
home_view = home.split("struct HomeView: View", 1)[1].split("enum HomeProjectGridLayout", 1)[0]
for decoration in ('Text("STUDIO")', 'CREATE SOMETHING', '당신의 순간,', 'frame(height: 196)', 'recentCard'):
    assert decoration not in home_view, decoration
assert home_view.count("Button { startNewProject() }") == 1
assert "EditorPlatformUI.control(50, 54)" in home_view and "AppTheme.accentForeground" in home_view
assert 'accessibilityIdentifier("home.importVideos")' in home_view
assert 'accessibilityIdentifier("home.settings")' in home_view
assert 'accessibilityIdentifier("home.recentProjects")' in home_view
assert "sync.syncNow(library: library, backup: backup)" in home_view
assert "syncRoute = HomeSyncRoute()" in home_view and "syncOpenTask?.cancel()" in home_view
assert "importing || syncOpenTask != nil || library.indexLoadFailed" in home_view
assert "if library.indexLoadFailed" in home_view and "library.retryLoadIndex()" in home_view
assert "libraryEntries" in home_view and "visibleLibraryEntries(entries)" in home_view
assert "library.projects.filter { !sync.trashed($0.id) }" in home_view
assert "recentLocalID(in: localProjects)" in home_view
assert "isMostRecent: project.id == recentID" in home_view
assert "case .remote(let revision): remoteProjectTile(revision)" in home_view
assert "case .conflict(let revision): conflictProjectTile(revision)" in home_view
assert "HomeProjectGridLayout.columnCount(" in home_view and "dynamicTypeSize.isAccessibilitySize" in home_view
assert "count: columnCount" in home_view and "LazyVGrid(columns: columns" in home_view
assert "static let thumbnailAspectRatio: CGFloat = 16.0 / 9.0" in home
assert home.count(".aspectRatio(HomeProjectGridLayout.thumbnailAspectRatio, contentMode: .fit)") == 2
assert home.count('Label("이어서 편집", systemImage: "play.fill")') == 1
assert "if isMostRecent {" in home
assert "Task.checkCancellation()" in home and ".task(id: thumbnailRequest)" in home
for test in ("testHomeGridAdaptsToWindowAndAccessibilitySize", "testHomeRecentLocalIDIsUniqueAndStableAcrossSortAndTies"):
    assert f"func {test}" in tests
project = (app.parent / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
assert "ProjectModelTests.swift in Sources" in project
# Swift의 열 수 계산과 같은 수치 모델: 모든 가용 폭에서 빈 배열/최소 폭 미달 다열 없음.
def columns(width, minimum):
    return max(1, int((width + 12) // (minimum + 12)))
checked = 0
for minimum in (136, 168, 192, 260):
    for width in range(0, 1321):
        n = columns(width, minimum)
        assert n >= 1
        assert n == 1 or (width - (n - 1) * 12) / n >= minimum
        assert width < (n + 1) * minimum + n * 12
        checked += 1
assert [columns(w, 136) for w in (288, 358, 398)] == [2, 2, 2]
assert columns(736, 168) == 4 and columns(1272, 192) == 6 and columns(288, 260) == 1
print(f"QA-02b static home layout/action checks and {checked} width-model cases passed; SDK/UI verification pending.")
