"""QA-74: 타임라인 표시 메뉴의 단일 책임과 기존 설정 경로 회귀."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = root / "VideoEditApp"
views = app / "Views"
timeline = (views / "EditorTimeline.swift").read_text()
editor = (views / "EditorView.swift").read_text()
home = (views / "HomeView.swift").read_text()
layout = (views / "EditorTimelineLayout.swift").read_text()
playback = (views / "EditorPlaybackBar.swift").read_text()
menu = timeline.split("func timelineSettingsMenu(", 1)[1].split("// 실제 반환 타입", 1)[0]
header = timeline.split("func timelineHeaderOptions(", 1)[1].split("func timelineZoomMenu(", 1)[0]
zoom = timeline.split("func timelineZoomActions(", 1)[1].split("func timelineHeaderOptions(", 1)[0]

# 일반 폭에서 기본 표시 조작은 네 가지이며, 좁은 폭/드래그에서는 줌만 추가한다.
assert menu.count("Toggle(") == 2
assert "Toggle(isOn: $waveformDisplayEnabled)" in menu
assert menu.count("Menu {") == 3
assert menu.count("Button {") == 2
assert menu.count("Section(") == 1
assert "Toggle(isOn: $timelineFocused)" in menu
assert "Label(AppString.timelineFocusMode.localized" in menu
assert "Label(AppString.timelineTrackHeight.localized" in menu
assert "Label(AppString.timelineGroupDisplay.localized" in menu
assert "setTimelineDensity(value)" in menu and "toggleTimelineGroup(group)" in menu
assert "timelineDensity == value" in menu and "timelineCollapsedGroups.contains(group)" in menu
assert "collapsedGroupsAreHiddenOnlyOnTheTimelineCompositionAndExpor_787b70" in menu
assert "accessibilityLabel(AppString.timelineDisplaySettings.localized)" in menu
assert "editorPointerHelp(AppString.timelineDisplaySettings.rawValue)" in menu
for removed in ("keyframeSnapEnabled", "keyframeSnapStrength", "keyframeSnapping", "currentValueTotalValue", "playhead.timeLabel", "editorDuration.timeLabel", "trackControls", "timelineHeaderExpandedPreference", "showTimelineManager", "zoomInTimeline"):
    assert removed not in menu, removed
assert menu.count("timelineZoomActions()") == 1 and "if showZoom { timelineZoomActions() }" in menu
assert "layout.showsQuickZoom && trackDrag == nil" in playback
assert "timelineSettingsMenu(showZoom: !quickZoom," in playback
assert "if quickZoom {" in playback
assert zoom.count("Button { zoomTimeline(") == 3
assert "zoomTimeline(by: 1, fit: true)" in zoom
# 트랙 헤더 및 홈/편집기 편집 환경에서 기존 조작이 그대로 가능해야 한다.
assert "timelineHeaderExpandedPreference = !header.expanded" in header
assert "showTimelineManager = true" in header
assert "Toggle(AppString.keyframeSnapping.localized, isOn: $keyframeSnap)" in home
assert "Picker(AppString.keyframeSnapStrength.localized, selection: $keyframeSnapStrength)" in home
assert "}.disabled(!keyframeSnap)" in home
assert "FrameEditingPreferencesView(fromEditor: true)" in editor
for key in ("TimelineKeyframeSnap.preferenceKey", "TimelineKeyframeSnapStrength.preferenceKey"):
    assert "@AppStorage(" + key + ")" in home and "@AppStorage(" + key + ")" in editor
assert "@State var timelineFocused = false" in editor
assert "timelineContent(compact: compact, streamlined: true)" in layout or "timelineContent(compact: compact, streamlined:true)" in layout or "timelineContent(compact:compact,streamlined:true)" in layout
for lang in ("ko", "en", "ja", "de", "es", "fr", "zh-Hans"):
    strings = (app / (lang + ".lproj") / "Localizable.strings").read_text()
    assert strings.count('"ui.timeline_focus_mode" = "') == 1, lang
assert 'static let timelineFocusMode = AppString("ui.timeline_focus_mode")' in (app / "AppString.swift").read_text()
print("QA-74 메뉴 중복 제거·표시 조작·줌 대안·설정 경로·7개 언어 정적 회귀: OK.")
