#!/usr/bin/env python3
"""QA-51: mode-free global tool navigation and independent scroll memory."""
from pathlib import Path
import re

ios = Path(__file__).resolve().parents[1]
views = ios / "VideoEditApp/Views"
editor = (views / "EditorView.swift").read_text()
video = (views / "EditorVideoEditing.swift").read_text()
browse = (views / "EditorBrowseState.swift").read_text()
audio = (views / "EditorAudioComponents.swift").read_text()
app = ios / "VideoEditApp"
# Legacy preference/selector must have no executable path, including accessibility values.
for file in app.rglob("*.swift"):
    if file.name == "AppString.swift":
        continue
    source = file.read_text()
    assert "editorToolMode" not in source, file
    assert "visibleTools" not in source, file
    assert 'Label("PRO"' not in source, file
catalog = video.split("static let globalTools:", 1)[1].split("static let moreVisualTabs:", 1)[0]
tools = re.findall(r'\("(?:[^"]+)",\s*\.([A-Za-z]+)\)', catalog)
assert tools == ["trim", "audio", "text", "sticker", "videoLayer", "filters", "effects", "canvas", "capture", "drawing"]
nav = video.split("func toolNavigation() -> AnyView", 1)[1].split("// MARK:", 1)[0]
view = video.split("private struct EditorGlobalToolNavigation: View", 1)[1].split("// 편집 상태는", 1)[0]
assert "for item in toolOrder.items(.global)" in nav and "ForEach(rows)" in view
assert "chooseTool(title)" in nav and "performGlobalTool($0)" in nav
assert "EditorToolScrollMemoryBridge(memory: memory, scope: EditorBrowseMemory.globalToolScope)" in view
assert "if rememberToolScroll" in view
assert 'static let globalToolScope = "global.tools"' in browse
assert "EditorToolScrollMemoryBridge(memory: memory, scope: scope)" in audio
assert "configuration.scope" in browse and "configuration.mode" not in browse
assert "scroll.isDragging || scroll.isDecelerating" in browse
assert "memory.toolOffset(for: configuration.scope)" in browse
assert "memory.rememberToolOffset(value, for: configuration.scope)" in browse
assert 'accessibilityIdentifier("editor.projectMenu")' in editor
assert "showEditingTemplates = true" in editor and "showEditorPreferences = true" in editor
tests = (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()
assert "func testBottomToolOffsetRestoresGlobalAndTrackScopesIndependentlyBySession()" in tests
assert "XCTAssertEqual(orderedGlobal, [.trim, .audio, .text, .sticker, .videoLayer, .filters, .effects, .canvas, .capture, .drawing])" in tests
print("QA-51 all 10 tools, removal of mode gate, independent scroll, existing menu actions: OK")
