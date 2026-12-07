"""QA-70 키프레임 상세 화면의 실제 호출 경계 및 회귀 등록을 검사합니다."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[1]
motion = (root / "VideoEditApp/Views/EditorMotion.swift").read_text()
editor = (root / "VideoEditApp/Views/EditorView.swift").read_text()
tests = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()

def boundary(source, name):
    assert re.search(r"@inline\(never\)\s+(?:private )?func " + name + r"\(", source), name

boundary(editor, "editorWorkspaceRoute")
assert "let workspace = editorWorkspaceRoute(size: modeSize)" in editor
for name in (
    "motionDetailLayout", "makeMotionDetailPanel", "motionSelectedTabContent",
    "makeMotionDetailPreview", "makeMotionTransformControls", "motionAutoKeyControls",
    "motionPositionControls", "motionBasicTransformControls", "motionAnchorControls",
    "motionDetailedPropertyControls", "motionColorControls", "motionPositionSlider", "motionSlider",
    "motionChannelKeyButton", "makeMotionPropertyWorkspace", "motionPropertyLanes",
    "motionPropertyLane", "makeMotionBatchControls", "motionBatchActions", "motionBatchTiming",
    "motionBatchPresets", "makeMotionCurveControls", "motionCurvePresets",
    "makeMotionCustomCurveControls", "motionCurrentCurveControls", "motionBezierControls",
    "motionGraphControls", "makeMotionSegmentGraph"
):
    boundary(motion, name)
for name in ("MotionSectionStack", "MotionPropertySliderRow", "MotionDetailPanelContent"):
    body = motion.split("private struct " + name + ": View", 1)[1].split("\n}\n", 1)[0]
    assert "EditorView" not in body, name
assert "return AnyView(MotionPropertySliderRow(" in motion
selection = motion.split("private func motionSelectedTabContent()", 1)[1].split("private func motionDetailTabs()", 1)[0]
assert "if motionTab == .properties { return motionTransformControls }" in selection
assert "if motionTab == .curve { return motionCurveControls }" in selection
assert "return motionPropertyWorkspace" in selection
assert "let previewContent = motionDetailPreview" in motion and "let panelContent: AnyView" in motion
assert "func testOverlayKeyframeRuntimeMount()" in tests
test = tests.split("func testKeyframeWorkspaceAllTabsRuntimeMount()", 1)[1].split("// 자막 전처리", 1)[0]
for fragment in ("[false, true, false, true]", "host.view.window === window",
                 "mountedTabs.dropFirst(previousCount).contains(tab)", "saved.clips.first?.mainMotion",
                 "history.undo.count", "history.redo.count", "Data(contentsOf: destination)"):
    assert fragment in test, fragment
assert workflow.count("-only-testing:VideoEditAppTests/EditorPerformanceTests/testKeyframeWorkspaceAllTabsRuntimeMount") == 2
assert workflow.count("github.ref_name == 'fix/keyframe-workspace-stack'") >= 2
print("QA-70 keyframe route, independent sections/slider, retained tests and optimized 3-tab host registration: OK; SDK/device separate.")
