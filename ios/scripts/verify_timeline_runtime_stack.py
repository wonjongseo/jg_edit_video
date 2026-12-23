"""QA-58: 타임라인 런타임 타입 경계 및 기존 기능 연결의 정적 계약."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
timeline = (root / "VideoEditApp/Views/EditorTimeline.swift").read_text()
layout = (root / "VideoEditApp/Views/EditorTimelineLayout.swift").read_text()
test = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()

def section(begin, end):
    return timeline.split(begin, 1)[1].split(end, 1)[0]

def ordered(source, *parts):
    index = 0
    for part in parts:
        index = source.index(part, index) + len(part)

for name in (
    "timelineContent", "timelineContentBase", "timelineContentGeometry",
    "timelineKeyboardContent", "timelineSettingsContent", "timelineMoveTask",
    "timelineTrimTask", "timelineScrubLifecycle", "timelineLanes",
    "timelineLaneScrollView", "timelineLaneStack", "timelineMainLane",
    "timelineAuxiliaryLane", "timelineNewLaneFooter", "timelineLanePreferences",
    "timelineLaneBridgeView", "timelineLaneBackground", "timelineLaneKnownRows",
    "timelineLaneSelection", "timelineLaneMotion", "timelineLaneAudioReveal", "studioRuler",
):
    assert (f"@inline(never)\n    func {name}(" in timeline
            or f"@inline(never)\n    private func {name}(" in timeline), name

root_content = section("func timelineContent(", "private func timelineContentBase(")
ordered(root_content, "var content = timelineContentBase(", "content = timelineKeyboardContent(content)",
        "content = timelineSettingsContent(content)", "content = timelineMoveTask(content)",
        "content = timelineTrimTask(content)", "content = timelineScrubLifecycle(content)", "return content")
scroll_reader = section("func timelineLanes(", "private func timelineLaneScrollView(")
ordered(scroll_reader, "var content = timelineLaneScrollView(", "content = timelineLaneKnownRows(content,",
        "content = timelineLaneSelection(content,", "content = timelineLaneMotion(content,",
        "content = timelineLaneAudioReveal(content,", "return content")
scroll = section("private func timelineLaneScrollView(", "private func timelineLaneStack(")
ordered(scroll, "ScrollView(.vertical)", "var content = timelineLaneStack(", "content = timelineLanePreferences(content)",
        "let bridge = timelineLaneBridgeView(", "content = timelineLaneBackground(content, bridge: bridge)",
        "return content", ".scrollIndicators(.visible)", ".scrollBounceBehavior(.basedOnSize, axes: .vertical)")
stack = section("private func timelineLaneStack(", "private func timelineMainLane(")
ordered(stack, "LazyVStack(spacing: trackLaneSpacing)", "timelineMainLane(", '.id("motion-main-lane")',
        "ForEach(Array(rows.enumerated()), id: \\.element.id)", "timelineAuxiliaryLane(", ".id(row.id)",
        "if isDraggingTextBetweenRows", "timelineNewLaneFooter(", '.coordinateSpace(name: "timeline.trackContent")')
assert "let allRows = studioLanes" in stack
assert "cache.internalGroup == compoundInternalGroup" in timeline and "cache.compoundAudioRows" in timeline
assert "timelineCollapsedGroups.contains(timelineGroup($0))" in stack
assert "AnyView(content.background(alignment: .topLeading) { bridge })" in timeline
assert "func timelineInteractionBridge(width: CGFloat, labelWidth: CGFloat, pps: CGFloat) -> TimelineTrackHeaderHoldBridge" in timeline
bridge = section("private func timelineLaneBridgeView(", "private func timelineLaneBackground(")
ordered(bridge, "let bridge = timelineInteractionBridge(", ".frame(width: 1, height: 1)",
        ".allowsHitTesting(false)", ".accessibilityHidden(true)")
prefs = section("private func timelineLanePreferences(", "private func timelineLaneBridgeView(")
assert "TimelineTrackHeaderFramesKey.self" in prefs and "TimelineTextClipFramesKey.self" in prefs
assert "timelineHeldClip == nil && timelinePanTrim == nil" in prefs
for token in ("scrollProxy.scrollTo(lane.id)", 'scrollProxy.scrollTo("motion-main-lane", anchor: .top)',
              "studioLanes.first(where: { $0.clips.contains(where: { $0.id == .pip(id) }) })",
              "scrollProxy.scrollTo(lane.id, anchor: .center)",
              "scrollProxy.scrollTo(TrackKind.cue(cue.laneID), anchor: .bottom)",
              ".task(id: timelineMovingID)", ".task(id: timelineTrimScroll?.id)"):
    assert token in timeline, token
for token in ("scroll.addGestureRecognizer(hold)", "scroll.addGestureRecognizer(horizontalPan)",
              "scroll.isDirectionalLockEnabled = true", "coordinator.detach()"):
    assert token in layout, token
assert "testEditorRuntimeMountAndReopenWithMedia" in test
assert "bridgeProbe(in: host.view)" in test and "mixed.groupMainClips(" in test
assert "recognizers.filter { $0 is UILongPressGestureRecognizer }.count, 1" in test
assert "recognizers.filter { $0 is UIPanGestureRecognizer }.count, 1" in test
assert "XCTAssertNil(bridgeProbe(in: host.view))" in test
assert "timeline-runtime-sdk:" in workflow and "-configuration 'Development Lite'" in workflow and 'startswith("iPad")' in workflow
print("QA-58 timeline runtime type boundaries, sequential modifier stages, scroll identity, native gesture and optimized iPad smoke-test registration: OK; actual SDK/device verification separate.")
