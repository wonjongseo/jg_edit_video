#!/usr/bin/env python3
"""Static guard for the Android editor workspace order (not a pixel/UI test)."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = (root / "app/src/main/java/com/jongseowon/frameeditor/MainActivity.kt").read_text()
start = source.index("val normalWorkspace:")
stop = source.index("AdvancedEditorTools(project, selected", start)
workspace = source[start:stop]
portrait_start = workspace.index("} else Column(Modifier.fillMaxSize().background(Background))")
landscape, portrait = workspace[:portrait_start], workspace[portrait_start:]
for mode, block in (("landscape", landscape), ("portrait", portrait)):
    order = ("playbackControls(", "toolbar()", "toolPanel(", "timelinePanel(")
    for item in order:
        assert block.count(item) == 1, (mode, item)
    assert [block.index(item) for item in order] == sorted(block.index(item) for item in order), mode
    assert "Modifier.weight(1f)" in block if mode == "landscape" else "Modifier.fillMaxWidth().weight(1f-previewFraction)" in block
assert source.count("AdvancedEditorTools(project, selected") == 1
assert "editorContent=normalWorkspace" in source
print("Android portrait and landscape: shared editor host, transport, tools, timeline order passed")
