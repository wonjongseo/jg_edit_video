#!/usr/bin/env python3
"""QA-96 데스크톱 작업 공간/키보드 계약. 실제 Apple SDK/입력 및 성능은 별도."""
from pathlib import Path
root = Path(__file__).resolve().parents[1] / "VideoEditApp" / "Views"
def read(name):
    return (root / (name + ".swift")).read_text()
layout = read("EditorTimelineLayout")
timeline = read("EditorTimeline")
editor = read("EditorView")
video = read("EditorVideoEditing")
play = read("EditorPlayback")
assert "if size.width >= 1040 && size.height >= 500" in layout
assert "MacEditorWorkspace(size: size" in layout and "timeline(timeHeight)" in layout
for region in ("Sidebar", "Inspector", "Timeline"):
    assert "editor.mac.resize" + region in layout
for pref in ("sidebarFraction", "inspectorFraction", "timelineFraction"):
    assert 'editor.mac.' + pref in editor
assert "selectMainTimelineClip(clip)" in video and "openMainMediaPickerAtPlayhead()" in video
assert "guard macCanEditTimeline else { return .ignored }" in timeline
assert ".onKeyPress(phases: .down)" in timeline
for command in ('"s"', '"i"', '"c"', '"v"', '"b", "d"', '"a"', '"j"', '"k"', '"l"', '.delete', '.escape'):
    assert command in timeline
assert "macReverseTask?.cancel(); macReverseTask = nil" in play
assert "(!wantsPlayback || macReversePreviewActive)" in play
assert "item.canPlayReverse" in timeline and "startMacReversePreview(item)" in timeline
assert "playhead + motionFrameDuration" in read("EditorPlaybackBar")
# 독립 기하 모델: 허용 창/저장 비율/드래그 극단에서도 음수와 영역 겹침 금지.
count = 0
for w in (1040, 1200, 1440, 1920, 2560):
    for h in (500, 650, 900, 1440):
        for a in (0.12, 0.17, 0.30):
            for b in (0.20, 0.27, 0.42):
                for delta in (-10000, -80, 0, 80, 10000):
                    width, budget = w - 24, h - 48 - 12
                    left = min(width * .30, max(150, width*a + delta))
                    right = min(width - left - 300, max(240, width*b - delta))
                    middle = width-left-right
                    time = min(budget-180, max(150, budget*.38-delta))
                    assert left >= 150 and right >= 240 and middle >= 300
                    assert time >= 150 and budget-time >= 180
                    assert abs(left+right+middle+24-w) < 1e-6
                    count += 1
print(f"QA-96 static Mac routes and {count} reference geometry cases passed; SDK and device separate.")
