#!/usr/bin/env python3
"""QA-76: Pan & Zoom 프리셋 표시가 실제 A/B와 연결되는 소스 계약."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
model = (root / "VideoEditApp/Models/VisualMotionModels.swift").read_text()
view = (root / "VideoEditApp/Views/EditorMotion.swift").read_text()
tests = (root / "VideoEditAppTests/ProjectModelTests.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()

settings = model.split("struct PanZoomSettings: Equatable {", 1)[1].split("struct DraftEditHistory", 1)[0]
selection = settings.split("static func matchesFraming", 1)[1].split("init(draft:", 1)[0]
for required in ("VisualMotionPreset.allCases", "PanZoomIntensity.allCases", "preset.endpoints(intensity:",
                 "value.position.x - position.x", "value.position.y - position.y", "value.scale - scale",
                 "Self.matchesFraming(first", "Self.matchesFraming(last"):
    assert required in selection, required

button = view.split("private struct PanZoomPresetButton: View {", 1)[1].split("private struct MotionSectionStack", 1)[0]
for required in ("selected ? AppTheme.accent", "strokeBorder(selected ?", 'Image(systemName: "checkmark.circle.fill")',
                 "if selected", ".accessibilityAddTraits(selected ? .isSelected : [])",
                 'accessibilityIdentifier("editor.panZoom.preset.'):
    assert required in button, required
panel = view.split("struct PanZoomPresetBrowser: View",1)[1].split("private struct MotionSectionStack",1)[0]
callbacks = view.split("private func makePanZoomPresetBrowser",1)[1].split("var panZoomPanel:",1)[0]
for required in ("let selectedPreset = settings.selectedPreset",
                 "PanZoomPresetButton(preset:preset,selected:selectedPreset == preset)",
                 "EditorRecentUsage.prioritized"):
    assert required in panel, required
actions = view.split("enum PanZoomBrowserAction {",1)[1].split("private struct PanZoomPresetButton",1)[0]
assert "next.choose(preset,intensity:intensity)" in actions
assert "next.exchangeEndpoints()" in actions
assert "action.applying(to:settings,in:draft)" in callbacks
assert "updatePanZoom(next)" in callbacks
assert "panZoomSettings = settings" in view.split("func updatePanZoom", 1)[1].split("var panZoomPanel", 1)[0]
assert "func testPanZoomPresetSelectionMatchesFramingAndRoundTrip" in tests
assert "fix/pan-zoom-preset-selection" in workflow
assert workflow.count("-only-testing:VideoEditAppTests/ProjectModelTests/testPanZoomPresetSelectionMatchesFramingAndRoundTrip") == 2
print("QA-76 Pan & Zoom preset selection source contract passed")
