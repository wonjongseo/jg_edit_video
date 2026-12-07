"""QA-75: 재생 시간 하단 여백과 자동 키의 현재 시각 단일 기록."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = root / "VideoEditApp"
views = app / "Views"
timeline = (views / "EditorTimelineLayout.swift").read_text()
playback = (views / "EditorPlaybackBar.swift").read_text()
motion = (views / "EditorMotion.swift").read_text()
model = (app / "Models/VisualMotionModels.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()

assert "static let workspaceTimeBottomPadding: CGFloat = 6" in timeline
assert "workspaceTransportButtonHeight + 18 + workspaceTimeBottomPadding" in timeline
assert "workspaceTransportButtonHeight + 16 + workspaceTimeBottomPadding" in timeline
assert "height - transport" in timeline
layout = playback.split("struct WorkspacePlaybackToolbarLayout: View", 1)[1]
assert ".frame(height: 16)\n                .padding(.bottom, EditorAdaptiveLayout.workspaceTimeBottomPadding)" in layout
assert layout.index("time.frame(maxWidth: .infinity, alignment: .center)") > layout.index("trailing.frame(")
# 첫 키와 다음 키의 값 유지/보간은 실제 기존 렌더 모델을 사용합니다.
assert "if time <= first.time { return CGPoint(x: first.x, y: first.y) }" in model
assert "if time >= last.time { return CGPoint(x: last.x, y: last.y) }" in model
setter = model.split("mutating func setKey(", 1)[1].split("mutating func add(", 1)[0]
assert "setKey(.positionX, time: time" in setter and "setKey(.positionY, time: time" in setter
assert setter.count("points.append(MotionPoint(time:time") == 1
assert "anchor" not in setter and "previous?.easing" in setter
prop = model.split("mutating func setPropertyKey(", 1)[1].split("// 미리보기 옆 버튼", 1)[0]
assert "guard contains(global)" in prop and "guard autoKey || existing != nil" in prop
assert "existing ?? snappedStorageTime(global, frameDuration: frameDuration)" in prop
assert "tracks.setKey(channel, time: time, point: point)" in prop
assert "storageRange.lowerBound" not in prop and "tracks.set(" not in prop
assert "key(at: global, frameDuration: frameDuration, channel: .positionX)" in prop
assert "key(at: global, frameDuration: frameDuration, channel: .positionY)" in prop
change = motion.split("func changeMotion(", 1)[1].split("func addMotionKey(", 1)[0]
assert "draft.setPropertyKey(channel, point: point, at: playhead" in change
assert "autoKey: motionAutoKeyEnabled" in change
assert "storageRange.lowerBound" not in change and "tracks.set(" not in change
assert "draft.setCompoundStatic" in change and "updatePanZoom(settings)" in change
assert 'replaceMotionDraft(draft, group: "property:' in change and "playhead = draft.globalTime(time)" in change
assert "motionChannelKeyButton(" in motion and "draft.tracks.setKey(channel, time: time, point: point)" in motion
# 값 붙여넣기의 기존 앞부분 유지 정책과 별도 A/B 동작은 이 변경과 분리합니다.
paste = model.split("mutating func pasteValues(", 1)[1].split("func times(for", 1)[0]
assert "anchor: origin" in paste
tests = (root / "VideoEditAppTests/ProjectModelTests.swift").read_text()
host = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
assert "toolbar.maxY - readout.maxY, 6, accuracy: 0.5" in host
for name in ("testQA75PropertySliderCreatesOnlyCursorKeyAcrossTargets", "testQA75PropertySliderPreservesExistingAndHiddenKeysAndIndependentAxes"):
    assert "func " + name in tests
    assert workflow.count("-only-testing:VideoEditAppTests/ProjectModelTests/" + name) == 2
assert "fix/playback-spacing-single-motion-key" in workflow
print("QA-75 시간 하단 6pt·커서 단일 자동 키·기존 위치/곡선 보존 및 회귀 등록: OK (SDK 별도).")
