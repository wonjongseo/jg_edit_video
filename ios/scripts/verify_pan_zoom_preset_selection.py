#!/usr/bin/env python3
"""QA-75: Pan & Zoom 프리셋 표시가 실제 A/B와 연결되는 소스 계약."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
model = (root / "VideoEditApp/Models/VisualMotionModels.swift").read_text()
view = (root / "VideoEditApp/Views/EditorMotion.swift").read_text()
tests = (root / "VideoEditAppTests/ProjectModelTests.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()

settings = model.split("struct PanZoomSettings: Equatable {", 1)[1].split("struct DraftEditHistory", 1)[0]
selection = settings.split("var selectedPreset: VisualMotionPreset? {", 1)[1].split("init(draft:", 1)[0]
for required in ("VisualMotionPreset.allCases.first", "preset.endpoints", "value.position.x - preset.position.x",
                 "value.position.y - preset.position.y", "value.scale - preset.scale",
                 "matches(first,a) && matches(last,b)"):
    assert required in selection, required

button = view.split("private struct PanZoomPresetButton: View {", 1)[1].split("private struct MotionSectionStack", 1)[0]
for required in ("selected ? AppTheme.accent", "strokeBorder(selected ?", 'Image(systemName: "checkmark.circle.fill")',
                 "if selected", ".accessibilityAddTraits(selected ? .isSelected : [])",
                 'accessibilityIdentifier("editor.panZoom.preset.'):
    assert required in button, required
panel = view.split("var panZoomPanel: some View {", 1)[1].split("var motionEditorHeader", 1)[0]
for required in ("let selectedPreset = settings.selectedPreset",
                 "PanZoomPresetButton(preset: preset, selected: selectedPreset == preset)",
                 "next.choose(preset); updatePanZoom(next)", "next.first = next.last; next.last = a",
                 "EditorRecentUsage.prioritized"):
    assert required in panel, required
assert "panZoomSettings = settings" in view.split("func updatePanZoom", 1)[1].split("var panZoomPanel", 1)[0]
assert "func testPanZoomPresetSelectionMatchesFramingAndRoundTrip" in tests
assert "fix/pan-zoom-preset-selection" in workflow
assert workflow.count("-only-testing:VideoEditAppTests/ProjectModelTests/testPanZoomPresetSelectionMatchesFramingAndRoundTrip") == 2
print("QA-75 Pan & Zoom preset selection source contract passed")
