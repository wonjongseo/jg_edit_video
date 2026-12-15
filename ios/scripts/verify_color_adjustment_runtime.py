#!/usr/bin/env python3
"""필터 조정의 실제 런타임 경계와 기존 조정 기능을 검사합니다."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
view = root / "VideoEditApp/Views"
color = (view / "EditorColor.swift").read_text(encoding="utf-8")
editor = (view / "EditorView.swift").read_text(encoding="utf-8")
effects = (view / "EditorEffects.swift").read_text(encoding="utf-8")
tests = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text(encoding="utf-8")
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text(encoding="utf-8")
for token in (
    "private struct ColorAdjustmentRows: View",
    "ForEach(rows) { row in row.content }",
    "private struct ColorPanelLayout: View",
    "var colorPanel: AnyView",
    "private func colorSelectedPanel() -> AnyView",
    "if selected == .colorAdjust { content = colorAdjustmentPanel() }",
    "let content = colorAdvancedTab ? colorAdvancedContent : colorBasicContent",
    "private func makeColorBasicContent() -> AnyView",
    "private func makeColorAdvancedContent() -> AnyView",
    "private func colorRowVisible(",
    "ColorAdjustmentSafety.value(read(), range: range, fallback: resetValue)",
    "writeColorAdjustment(key, value: value, range: range, normal: normal)",
    "let band = min(5, max(0, hslBand))",
    "guard (0..<5).contains(index), value.isFinite",
    "colorCurveSection(changed:",
    "colorHSLSection(changed:",
    "colorWheelSection()",
    "colorScopeGraphs()",
    "colorAutomaticCorrection()",
    "colorPersonalPanel()",
    "colorFiltersPanel()",
    "guard commitEditorChange(next) else { return }",
    "scheduleColorPreview(immediate: true)",
    "resetAdjustments()",
    "colorRuntimeAppearance",
    "tutorialTargetViewport()",
    "colorFilterBrowser",
    "colorPersonalContent",
):
    assert token in color, token
for key in ("brightness", "exposure", "contrast", "highlights", "shadows", "saturation",
            "vibrance", "warmth", "hue", "sharpness", "vignetteAmount", "dehaze", "grain"):
    assert "key: \\." + key in color, key
assert "if colorDraft != nil { return colorPanel }" in effects
assert "return isolatedEffectPanel()" in effects
assert "DispatchQueue.main.async { beginColorMode() }" in editor
for name in ("testColorAdjustmentAllTabsRuntimeMountAndCommit",
             "testColorAdjustmentSafetyRejectsNonfiniteAndBoundsValues"):
    assert "func " + name in tests
    assert workflow.count("-only-testing:VideoEditAppTests/EditorPerformanceTests/" + name) == 2
for job in ("timeline-runtime-sdk", "editor-phone-runtime-sdk", "mac-release-readiness"):
    condition = workflow.split("  " + job + ":\n", 1)[1].splitlines()[0]
    assert "fix/color-adjustment-runtime-crash" in condition, job
print("Color adjustment runtime source contract passed")
