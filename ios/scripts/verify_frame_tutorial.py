#!/usr/bin/env python3
"""QA-54: onboarding, real-editor practice, settings, sandbox isolation."""
from pathlib import Path
import re
import json
import random
import xml.etree.ElementTree as ET

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
views = app / "Views"
android = ios.parent / "android/app/src/main"
kotlin = android / "java/com/jongseowon/frameeditor"
swift = (views / "FrameTutorial.swift").read_text()
editor = (views / "EditorView.swift").read_text()
theme = (views / "Theme.swift").read_text()
home = (views / "HomeView.swift").read_text()
persist = (views / "EditorPersistence.swift").read_text()
playback = (views / "EditorPlayback.swift").read_text()
timeline = (views / "EditorTimeline.swift").read_text()
buttons = (views / "EditorPlaybackBar.swift").read_text()
video = (views / "EditorVideoEditing.swift").read_text()
layers = (views / "EditorLayerTools.swift").read_text()
export = (views / "ExportSheet.swift").read_text()
library = (app / "Models/ProjectLibrary.swift").read_text()
kt = (kotlin / "FrameTutorial.kt").read_text()
main = (kotlin / "MainActivity.kt").read_text()
advanced = (kotlin / "AdvancedEditorTools.kt").read_text()
repo = (kotlin / "data/ProjectRepository.kt").read_text()

# 기존 UI/도구를 실습한다. 고정 좌표를 사용하거나 편집기와 별도의 가짜 버튼에 의존하지 않는다.
assert "EditorView(project: sandbox.project, initialCursor: 0, tutorialLesson: lesson)" in swift
assert ".environmentObject(sandbox.library)" in swift
assert "ProjectLibrary(documentsDirectory: directory, tutorialPractice: true)" in swift
assert "temporaryDirectory.appendingPathComponent" in swift and "deinit { try? FileManager.default.removeItem(at: directory) }" in swift
assert 'Bundle.main.url(forResource: "EffectSample"' in swift and 'Bundle.main.url(forResource: "TransitionSampleB"' in swift
assert "try await library.createProject(from: [first, second])" in swift
assert "private let tutorialPractice: Bool" in library and "guard !tutorialPractice else { return }" in library
assert "guard !tutorialPractice, let value = preference.validated" in library
assert "advanceTutorialAfterSave(saved)" in persist
assert "advanceTutorialAfterSave" not in persist.split("if stickerMode", 1)[1].split("} else {", 2)[0]
assert "advanceTutorialAfterScrub(target)" in playback and timeline.count("advanceTutorialAfterScrub(target)") >= 2
assert ".overlayPreferenceValue(TutorialTargetPreference.self)" in editor
assert "TutorialGuideOverlay" in editor and "TutorialGestureDemonstration" in swift
assert "transformAnchorPreference(key: TutorialTargetPreference.self" in theme
assert "FillStyle(eoFill: true)" not in swift and ".accessibilityHidden(true)" in swift
assert "TutorialFeatureDemo" in swift and "LazyVGrid" in swift
assert "TutorialLesson.allCases.first" in swift and "ProgressView(value: Double(completedCount)" in swift
assert "practiceLessons" in swift and "TutorialFeaturePage(topic: topic, completed: completed" in swift
assert "compact: !practicing" in swift and "practicing && !completed" in swift
assert "tutorialHelpTopic" in editor and "tutorialRoute.helpTopic" in editor
assert "stepFraction: practice.map" in editor
assert 'Image(systemName: "cursorarrow")' in swift
assert "accessibilityReduceMotion" in swift and ".task(id: playing && !reduceMotion)" in swift
assert "advanceTutorialGesture(.zoom" in timeline and "advanceTutorialGesture(.reorder" in persist
assert "advanceTutorialGesture(.ungroup" in video and "advanceTutorialGesture(.mosaicReview" in video
assert "case .mosaic: return [.mosaic, .mosaicReview]" in swift
assert "case .ungroup: return false" in swift
assert "tutorialHighlights(item.command)" in video and "tutorialHighlights(item.command)" in layers
assert "tutorialHighlightsKeyframe" in buttons and "tutorialHighlightsKeyEditor" in buttons
assert ".allowsHitTesting(false).accessibilityHidden(true)" in swift
assert "func tutorialHighlight(_ active: Bool, priority: Int = 0) -> some View" in theme
assert "var tutorialStep: TutorialStep?" in editor
assert "func advanceTutorialAfterScrub(_ time: Double)" in editor and "func offerTutorialTip(_ topic: TutorialTopic)" in editor
keyboard = timeline.split("private func timelineKeyboardContent(", 1)[1].split("private func timelineSettingsContent(", 1)[0]
mac_keyboard = keyboard.split("#if targetEnvironment(macCatalyst)", 1)[1].split("#else", 1)[0]
assert mac_keyboard.count("-> KeyPress.Result in") == 1
assert "handleMacTimelineKey(key)" in mac_keyboard
assert keyboard.replace(mac_keyboard, "").count("-> KeyPress.Result in") == 2
assert timeline.count("-> KeyPress.Result in") == 3
assert "Set<KeyEquivalent>([EditorShortcutHint.playPause.key])" in timeline
assert "Set<KeyEquivalent>([EditorShortcutHint.previousFrame.key, EditorShortcutHint.nextFrame.key])" in timeline
assert "case .basic: return [.scrub, .split, .text]" in swift
assert "case .speed: return [.speed, .curve]" in swift
assert "case .motion: return [.firstKey, .secondKey, .keyMotion]" in swift
assert "left.fileName == right.fileName" in swift and "abs(left.end - right.start) < 0.001" in swift
assert "times.count >= 2" in swift and "abs($0.x - first.x)" in swift
assert "guard saved, var progress = tutorialPractice" in editor
assert "if progress.complete { TutorialPreferences.mark" in editor
assert "TutorialPreferences.enabled(TutorialPreferences.tips)" in editor
assert "offerTutorialTip(.timeline)" not in playback and "offerTutorialTip(.timeline)" not in timeline
assert "offerTutorialTip(.motion)" in buttons
assert "tutorialTipNoticeID" not in editor
assert "showEditorSnackbar(topic.detail" not in editor
assert "TutorialPreferences.mark(topic.id, key: TutorialPreferences.seenTips)" in editor
assert "tutorialAutoIntro && !tutorialIntroSeen && idleHome" in home
assert "TutorialWelcomeView { tutorialIntroSeen = true; showTutorialIntro = false }" in home
assert "if tutorialHomeVisible" in home and "TutorialLessonCenter()" in home and "TutorialSettingsView(includeLessonCenter: true)" in home
assert "for key in [introSeen, completed, seenTips]" in swift
assert all(f"@AppStorage(TutorialPreferences.{key})" in swift for key in ("autoIntro", "home", "tips", "highlights"))
assert "enabled: !isTutorialPractice && !showExport && !showFullPreview && !textSoftwareKeyboardVisible" in editor
assert "adsEnabled: !isTutorialPractice" in editor and "if adsEnabled && adGate.consume()" in export
assert export.count("if adsEnabled { FrameAds.shared.prepareInterstitial() }") == 2
assert "isTutorialPractice || overlayDraftMode" in editor  # practice cannot open real project sync settings
assert "showTutorialIntro && !showTutorialCenter" in home
pbx = (ios / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
assert pbx.count("FrameTutorial.swift in Sources") == 2
# 주석 개수만 확인하지 않고 실제 앱 target의 Sources -> BuildFile -> FileReference -> Views 연결 확인.
target = re.search(r'(?ms)/\* Begin PBXNativeTarget section \*/(.*?)/\* End PBXNativeTarget section \*/', pbx).group(1)
phase = re.search(r'(?ms)/\* Begin PBXSourcesBuildPhase section \*/(.*?)/\* End PBXSourcesBuildPhase section \*/', pbx).group(1)
app_target = re.search(r'(?ms)^\s*[A-F0-9]{24} /\* VideoEditApp \*/ = \{(.*?)^\s*\};', target).group(1)
source_id = re.search(r'([A-F0-9]{24}) /\* Sources \*/', app_target).group(1)
app_phase = re.search(rf'(?ms)^\s*{source_id} /\* Sources \*/ = \{{(.*?)^\s*\}};', phase).group(1)
for name in ("FrameTutorial.swift", "EditorView.swift", "EditorTimeline.swift", "Theme.swift"):
    escaped = re.escape(name)
    build_id, file_id = re.search(rf'([A-F0-9]{{24}}) /\* {escaped} in Sources \*/ = \{{isa = PBXBuildFile; fileRef = ([A-F0-9]{{24}})', pbx).groups()
    assert build_id in app_phase, name
    assert re.search(rf'{file_id} /\* {escaped} \*/ = \{{isa = PBXFileReference;[^}}]*path = {escaped};', pbx), name
    assert (views / name).is_file(), name


# QA-67: requests are created after entering the actual destination, never on the old toolbar.
assert "scope.route.accepts(topic)" in swift and "scope == current ? topic : nil" in swift
assert "tutorialTipRequest?.topic(in: tutorialTipScope)" in editor
assert ".onChange(of: tutorialTipScope)" in editor and ".onChange(of: tutorialInteractionActive)" in editor
for entry, destination in (("beginMainClipSpeed", "mainClipTool = .speed"),
                           ("beginCompoundAdjustment", "compoundAdjustment ="),
                           ("beginAdvancedVisual", "advancedVisualDraft =")):
    body = video.split("func " + entry + "(", 1)[1].split("\n    func ", 1)[0]
    assert body.index(destination) < body.index("offerTutorialTip(.video)"), entry
assert "case (.mainActions, .basic), (.mainSpeed, .video), (.compoundSpeed, .video), (.pipSpeed, .video)" in swift
assert "case .video: return command == .video(.speed)" not in editor
assert "target != nil || practicing" in swift and "visible.width * visible.height >= source.width * source.height * 0.75" in swift
assert "!$0.intersects(target)" in swift and "?? .null" in swift
assert "bounds.midX - neutralWidth / 2" in swift
assert "target != nil || practicing" in swift and "highlightEnabled, !collapsed" in swift
assert "tutorialTargetViewport()" in theme and ".viewports.append(anchor)" in theme
assert "tutorialHighlightEnabled &&" not in editor + video + timeline + buttons
for name in ("EditorSpeedPanel", "AdvancedEditorPanels", "EditorAudio", "EditorCanvas", "EditorColor",
             "EditorEffects", "EditorText", "EditorMotion", "EditorStickers", "EditorSubtitleViews",
             "ExportSheet", "EditorMosaicWorkspace", "EditorMulticamCreation"):
    assert ".tutorialHighlight(" in (views / (name + ".swift")).read_text(), name
for surface in ("caption", "export", "curve", "p1Options"):
    assert "tutorialGuideOverlay(anchors, surface: ." + surface + ")" in editor
footer = export.split("private var exportStartFooter:", 1)[1].split("private var exportEncodingSummary:", 1)[0]
assert footer.index("guard !controlsLocked, plan != nil") < footer.index("onTutorialExportStart()") < footer.index("exportPreview.stop()") < footer.index("exportTask = Task")
assert footer.index("await exportPreview.drain()") < footer.index("await render()")
assert "if !Task.isCancelled" in footer and export.count("onTutorialExportStart()") == 1
assert "testTutorialTipRouteAndVisibleTargetRegression" in (ios / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()

# Android: 실제 동작과 저장소를 분리하고 늦은 편집 콜백은 원래 프로젝트에만 전달한다.
assert 'File(context.cacheDir, "FRAME-Tutorial-" + UUID.randomUUID())' in kt
assert "ProjectRepository(context, directory)" in kt
assert 'File(practiceDirectory ?: context.filesDir, "Projects")' in repo
assert 'File(practiceDirectory ?: context.filesDir, "projects.json")' in repo
assert 'File(practiceDirectory ?: context.cacheDir, "FRAME-Proxies")' in repo
assert "practiceRenderer?.cancel(); sandbox?.close()" in main
assert "practiceProject = null; practiceProgress = null; practiceSandbox = null" in main
assert "if (practiceSandbox?.project?.id == updated.id) practiceProject = updated" in main
assert "else if (current?.id == updated.id) current = updated" in main
assert "if (practiceProgress != null) return@LaunchedEffect" in main
assert "practiceProgress == null && !latestTextDialog.value" in main
assert "repository.saveHistory(updated.id, undoStack.toList(), redoStack.toList())" in main
assert "if (practiceProgress != null) onPracticeSave(updated)" in main
assert "onPracticeScrub(location.time, project)" in main
assert "AndroidToolbarTool.ADD -> TextButton(enabled = practiceProgress == null" in advanced
assert "runCatching { activeRenderer.export" in main and "activeRenderer.cancel(); exporting = false" in main
assert "AndroidPracticeBanner(progress" in main and "AndroidTutorialWelcome" in main
assert "AndroidTutorialCenter(preferences" in main and "AndroidTutorialSettings(preferences" in main
assert "remove(INTRO_SEEN).remove(COMPLETED).remove(SEEN_TIPS)" in kt
assert "if (next.complete) AndroidTutorialPreferences.mark" in main
assert "current?.acceptsSave(project)" in kt and "keys.map { it.pose }.distinct().size >= 2" in kt
assert "left.fileName == right.fileName" in kt and "abs(left.end - right.start) < 0.001" in kt
assert main.count("tutorialTextHighlight = tutorialHighlights && practiceProgress?.current == AndroidTutorialStep.TEXT") == 2
assert "practiceProgress?.current?.highlights(entry)" in advanced and "practiceProgress?.current?.highlights(entry)" in main
assert "pendingTutorialTip" in advanced and "if (tool == null)" in advanced
assert "tutorialTipsEnabled" in main and "seenTutorialTips" in main

# 신규 문자열은 7개 언어에 모두 존재; Android 미지원 Apple 전용 기능은 소개하지 않는다.
manifest = json.loads((app / "LocalizationKeys.json").read_text())
expected = {k.removeprefix("ui.") for k in manifest if k.startswith("ui.tutorial_") and not k.startswith("ui.tutorial_guide_")}
assert len(expected) >= 60
assert all(manifest["ui." + key]["key"] == "ui." + key for key in expected)
refs = set(re.findall(r"R.string.(tutorial_\w+)", kt + main + advanced))
assert refs <= expected
apple_guide_keys = {k for k in manifest if k.startswith("ui.tutorial_guide_")}
assert len(apple_guide_keys) == 12
for locale in ("ko", "en", "ja", "de", "es", "fr", "zh-Hans"):
    raw = (app / (locale + ".lproj") / "Localizable.strings").read_text()
    assert all(raw.count(f'"{key}" = ') == 1 for key in apple_guide_keys)
for locale in ("values", "values-en", "values-ja", "values-zh-rCN", "values-fr", "values-de", "values-es"):
    resources = ET.parse(android / "res" / locale / "tutorials.xml").getroot()
    keys = {node.attrib["name"]: node.text for node in resources}
    assert keys.keys() == expected and all(keys.values()), locale
assert 'R.string.tutorial_help_video_android' in kt
assert "AndroidTutorialStep.CURVE" not in kt

# 기존 번들 3초 샘플을 복사하여 Android에서도 오프라인 실습한다. 신규 대용량 영상 없음.
for ios_name, android_name in (("EffectSample.mp4", "sample_a.mp4"), ("TransitionSampleB.mp4", "sample_b.mp4")):
    source = (app / ios_name).read_bytes()
    copied = (android / "assets/tutorial" / android_name).read_bytes()
    assert source == copied and len(copied) < 100_000 and b"ftyp" in copied[:32]

# 참조 모델: 양쪽 분할 판정, 중복/경계/공백/서로 다른 원본에 대한 검증.
rng = random.Random(54)
count = 0
for _ in range(400):
    length = rng.uniform(1, 20)
    split = rng.uniform(0.2, length - 0.2)
    def accepts(a, b):
        return a[0] == b[0] and a[2]-a[1] > .12 and b[2]-b[1] > .12 and abs(a[2]-b[1]) < .001
    a, b = ("a", 0, split), ("a", split, length)
    assert accepts(a, b)
    assert not accepts(("a", 0, length), ("a", 0, length))
    assert not accepts(a, ("b", split, length))
    assert not accepts(a, ("a", split+.02, length))
    count += 4
tests = (ios / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
for name in ("testTutorialProgressRequiresActualEditsAndDistinctKeys", "testTutorialResetPreservesOtherSettingsAndSemanticToolIDs",
             "testTutorialLibraryUsesSeparateIndexMediaAndCursor", "testTutorialGuideLayoutAndAdvancedPracticeEvidence"):
    assert f"func {name}(" in tests
assert (android.parent / "test/java/com/jongseowon/frameeditor/FrameTutorialTest.kt").is_file()
print(f"QA-54 tutorials, real editor routes, isolated stores, preferences, ads, 7 locales, {count} reference split cases, unit test registration: OK; SDK and runtime separate.")
