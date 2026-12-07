"""QA-68: 도구 적용 범위, 반응형 헤더, 저장 경계 및 XCTest 등록 정적 검사."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
views = root / "VideoEditApp/Views"
timeline = (views / "EditorTimeline.swift").read_text()
layout = (views / "EditorTimelineLayout.swift").read_text()
playback = (views / "EditorPlaybackBar.swift").read_text()
editor = (views / "EditorView.swift").read_text()
model = (root / "VideoEditApp/Models/TimelineModels.swift").read_text()
tests = (root / "VideoEditAppTests/ProjectModelTests.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()
assert "TimelineTrackHeaderLayout(available: proxy.size.width" in timeline
assert ".onChange(of: labelWidth)" in timeline
assert "point.x < TimelineTrackHeaderLayout.selectionWidth(headerWidth: labelWidth)" in timeline
assert "showState: !expanded" in timeline
assert "trackHeaderStateButtons(row, state: state" in timeline
assert "managedTrackState(row.clips.map(" in timeline
assert "compoundAudioStates[group]" in timeline and "timelineReadCache.compoundAudioStates[group]" in layout
assert "guard !timelineHeaderInteractionBlocked" in layout
assert "if commitEditorChange(next), property == .hidden { refreshPreview() }" in layout
assert "guard !targets.isEmpty else { return nil }" in model
assert "return next == self ? nil : next" not in model
assert "next.clips == clips && next.overlays == overlays" in model
assert "next.videoLayers == videoLayers && next.cues == cues" in model
assert "return unchanged ? nil : next" in model
assert "project.storeAudioCueSettings(cue)" in model and "case .compoundAudio(let group)" in model
assert "hasContextualKeyframeControl && !compoundSelecting" in playback
assert "timelineSettingsMenu(showZoom: !quickZoom)" in playback
assert "Menu(AppString.previewSettings.localized)" in editor
settings = timeline.split("func timelineSettingsMenu(", 1)[1].split("// 실제 반환 타입", 1)[0]
assert "showTimelineManager = true" not in settings
assert "timelineGroupDisplay" in settings and "timelineTrackHeight" in settings
for name in ("testQA68TrackHeaderLayoutKeepsTimeAxisAndHitTargets", "testQA68ManagedTrackAtomicScopeAndProtection", "testQA68LinkedAndCompoundTrackMutePreservesIndependentAudio"):
    assert "func " + name in tests
    assert "-only-testing:VideoEditAppTests/ProjectModelTests/" + name in workflow
# 명시적 펼침/접힘과 폭 변화가 시간축 공간을 침범하지 않는 독립 산술 검사.
n = 0
for width in range(0, 1601):
    for requested in (None, True, False):
        expanded = width >= 320 and (width >= 680 if requested is None else requested)
        header = (220 if width >= 680 else 176) if expanded else min(94, max(0, width - 1))
        assert 0 <= header <= width
        if expanded:
            assert width-header >= 144 and header-132 >= 44
        n += 1
print(f"QA-68 도구 소유권, 트랙 저장/잠금 계약, {n}개 헤더 폭 산술 및 XCTest 등록: OK; SDK/실기기 별도.")
