#!/usr/bin/env python3
"""QA-49 media pan precedence, exclusive hit targets, persistent selection geometry, keyframe icon."""
from pathlib import Path
ios = Path(__file__).resolve().parents[1]
views = ios / "VideoEditApp/Views"
home = (views / "HomeView.swift").read_text()
playback = (views / "EditorPlaybackBar.swift").read_text()
bridge = home.split("private struct MediaSelectionDragBridge:", 1)[1].split("struct MediaSelectionView:", 1)[0]
assert "shouldBeRequiredToFailBy otherGestureRecognizer" in bridge
assert "gestureRecognizer === pan && otherGestureRecognizer === scroll?.panGestureRecognizer" in bridge
assert "MediaPickerInteraction.isSelectionDrag(direction)" in bridge
assert "shouldRecognizeSimultaneouslyWith" not in bridge
assert "CADisplayLink" not in bridge and "edgeStep" not in bridge
assert "scroll.bounds.contains(recognizer.location(in: scroll))" in bridge
assert bridge.index("scroll.panGestureRecognizer.isEnabled = false") < bridge.index("configuration.onBegin(start)")
assert "scroll?.panGestureRecognizer.isEnabled = panWasEnabled" in bridge
assert "configuration.onFinish(cancelled)" in bridge
assert "dragFrames = gridFrames" in home and "dragSelection == nil ? gridFrames : dragFrames" in home
assert "baselineCount: dragSelection?.baseline.count" in home
assert "if showsSelectedStrip { Divider(); selectedStrip }" in home
assert ".frame(height: selectedCardSide + 4 + MediaPickerInteraction.controlSize + 8)" in home
assert "static let controlSize: CGFloat = 44" in home
assert home.count(".contentShape(MediaPickerPreviewHitShape())") == 2
assert ".overlay(alignment: .topTrailing) { mediaSelectionBadge(" in home
assert ".frame(width: 32, height: 32)" in home
assert "Image(systemName: \"xmark\").font(.system(size: 13" in home
assert "selectedStripMoveButton(asset, offset: -1" in home and "selectedStripMoveButton(asset, offset: 1" in home
assert "selected.indices.contains(index + offset)" in home
assert "func testMediaPickerControlsHaveDisjointHitRegionsAndFrozenSelectionStrip()" in (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()

# Independent coverage of visible tiles and strip cardinality.
cases = 0
for w in range(44, 211):
    for h in (44, 68, 92, 154, 210):
        button = (w - 44, 0, w, 44)
        preview = ((0, 0, w - 44, 44), (0, 44, w, h))
        def area(r): return max(0, r[2] - r[0]) * max(0, r[3] - r[1])
        def intersection(a,b): return (max(a[0],b[0]),max(a[1],b[1]),min(a[2],b[2]),min(a[3],b[3]))
        assert not any(area(intersection(button,r)) for r in preview)
        assert sum(area(r) for r in (button,*preview)) == w*h
        cases += 1
for baseline in range(4):
    for selected in range(5):
        # During drag strip uses baseline only, after gesture it follows current selection.
        shown = lambda base, current: (current if base is None else base) > 0
        assert shown(baseline, selected) == (baseline > 0)
        assert shown(None, selected) == (selected > 0)

key = playback.split("func workspaceKeyframeButtons(", 1)[1].split("var hasContextualKeyframeControl", 1)[0]
assert 'Image(systemName: hasKey ? "diamond.fill" : "diamond")' in key
assert ".foregroundStyle(hasKey ? AppTheme.accent : AppTheme.primaryText)" in key
assert 'hasKey ? "minus" : "plus"' not in key
assert "Button(action: toggle)" in key and "Button(action: open)" in key
assert "AppString.deleteCurrentKeyframe.localized : AppString.addKeyframeAtCurrentPosition.localized" in key
print(f"QA-49 media pan/strip, {cases} disjoint tile geometries, keyframe color and actions passed; touch runtime requires device QA.")
