#!/usr/bin/env python3
"""QA-81: 프리셋 직접 선택과 구도 조작/최근 사용을 분리하는 계약."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
view = (root / "VideoEditApp/Views/EditorMotion.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()
tests = (root / "VideoEditAppTests/ProjectModelTests.swift").read_text()
browser = view.split("struct PanZoomPresetBrowser: View", 1)[1].split("private struct MotionSectionStack", 1)[0]
action = view.split("enum PanZoomBrowserAction {", 1)[1].split("private struct PanZoomPresetButton", 1)[0]
recent = action.split("func recentApplications", 1)[1]
assert "case .intensity, .curve, .exchange: return current" in recent
assert "case .select(let preset, _): id = preset.rawValue" in recent
assert "case .custom(let preset): id = preset.id.uuidString" in recent
assert "case .reset: return current.filter { $0.scope != .panZoom }" in recent
assert "perform(.exchange)" in browser and "perform(.intensity(strength))" in browser
assert "perform(.reset)" in browser and "EditorResetLabel()" in browser
assert "AppString.panZoomExchangeEndpoints.localized" in browser
assert 'Button("A ↔ B"' not in browser and "AppString.panZoomRemove.localized" not in browser
assert browser.index("presetActions\n            categoryTabs") < browser.index("private var categoryTabs")
assert "let selectedPreset = settings.selectedPreset" in browser
assert "action.recentApplications(motionRecentApplications,draft:updated)" in view
finish = view.split("func finishMotionEditor", 1)[1].split("var motionFrameDuration", 1)[0]
assert finish.index("if save, edited") < finish.index("rememberRecent(application.id") < finish.index("motionRecentApplications = []")
assert finish.index("guard commitEditorChange(updated) else { return }") < finish.index("rememberRecent(application.id")
name = "testQA81PanZoomExchangeDoesNotRecordRecentPreset"
assert "func " + name in tests
assert workflow.count("-only-testing:VideoEditAppTests/ProjectModelTests/" + name) == 2
print("QA-81 Pan & Zoom action labels, explicit selection and recent-use isolation contracts passed")
