#!/usr/bin/env python3
"""Text stickers: catalog geometry, identity, shared rendering and browsing."""
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "VideoEditApp"
full = json.loads((root / "StickerPack.json").read_text())
lite = json.loads((root / "ResourcesLite/StickerPack.json").read_text())
by_id = {m["id"]: m for m in full}
assert len(by_id) == len(full) == 225 and len(lite) == 10
text_motifs = [m for m in full if any("text" in l for l in m["layers"])]
assert len(text_motifs) == 33
for m in text_motifs:
    for l in (l for l in m["layers"] if "text" in l):
        x, y, w, h = l["box"]
        assert min(x, y) >= 0 and min(w, h) > 0 and x+w <= 100 and y+h <= 100, m["id"]
        if m["id"] not in ("reaction-sleep", "reaction-confused"):
            assert l["textBackgroundRole"] in ("primary", "secondary", "ink", "cream"), m["id"]
assert all(m == by_id[m["id"]] for m in lite)
assert by_id["vlog-myday"]["layers"][2]["text"] == "MY DAY"
assert by_id["extra2-clap"]["layers"][3]["path"] == "M 25 73 L 75 73 M 25 79 L 52 79"
art = (root / "Views/StickerPackArtwork.swift").read_text()
for token in ("CTLineGetBoundsWithOptions", "CTLineDraw", "context.textMatrix = .identity",
              "context.scaleBy(x: scale, y: -scale)", "textContrast", "score($0) >= 4.5",
              "kCTStrokeWidthAttributeName as String)] = -9.0", "layer.textBackgroundRole"):
    assert token in art, token
ui = (root / "Views/EditorStickers.swift").read_text()
assert "let posterSize = min(EditorPlatformUI.sample(64), max(1, tileWidth - 8))" in ui
assert ".frame(width: posterSize, height: posterSize)" in ui
assert "width: 144, height: 144" in ui
assert "StickerPackArtwork.draw" in (root / "Views/Theme.swift").read_text()
print("33 text motifs / Full-Lite geometry, contrast and shared text renderer contracts: OK; Apple SDK/device separate.")
