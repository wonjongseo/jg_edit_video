#!/usr/bin/env python3
"""Sticker grid width, scroll axes and resize stability source contracts."""
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "VideoEditApp"
ui = (root / "Views/EditorStickers.swift").read_text()
browse = (root / "Views/EditorBrowseState.swift").read_text()
audio = (root / "Views/EditorAudio.swift").read_text()
collection = ui.split("var stickerCollection: some View {", 1)[1].split("func stickerCollectionHeader", 1)[0]
header = ui.split("func stickerCollectionHeader", 1)[1].split("func stickerCollectionTile", 1)[0]
tile = ui.split("func stickerCollectionTile", 1)[1].split("func stickerThumbnail", 1)[0]
for token in ("GeometryReader", "geometry.size.width - 24", "GridItem(.fixed(tileWidth)",
              "ScrollView(.vertical", ".frame(width: width", "EditorAudioCatalogScrollBridge(memory: browseMemory, key: key)",
              "category: browseMemory.sticker.category, search: browseMemory.sticker.query"):
    assert token in collection, token
assert "editorBrowsePosition" not in collection and "Section {" not in collection
assert "ScrollView(.horizontal" in header and 'page: "sticker.categories"), axis: .horizontal' in header
assert "proxy.scrollTo" not in header and "ScrollViewReader" not in header
assert 'page: "sticker.tabs"), axis: .horizontal' in ui
assert "tileWidth - 8" in tile and ".frame(width: tileWidth" in tile
assert "toggleStickerFavorite(entry.id)" in tile and "selectStickerAsset" in tile
assert ".frame(width: 44, height: 44, alignment: .topTrailing)" in tile
assert "var axis: Axis = .vertical" in browse and "let axis: Axis" in browse
assert "self.axis == .horizontal" in browse and "target.contentOffset.x + target.adjustedContentInset.left" in browse
assert "target.contentOffset.y + target.adjustedContentInset.top" in browse
assert "!resizing, !restoring, !pendingRestore" in browse
assert "EditorAudioCatalogScrollBridge(memory: browseMemory, key: key)" in audio
for minimum, maximum in ((84,112), (105,140), (112,150)):
    for panel in range(25, 3001):
        width = max(1, panel - 24)
        spacing = 7
        count = max(1, int((width + spacing) / (minimum + spacing)))
        tile = min(maximum, (width - (count - 1) * spacing) / count)
        assert 0 < tile <= maximum
        assert count * tile + (count - 1) * spacing <= width + 1e-6
print("Sticker grid and independent scroll-axis source contracts: OK; Apple SDK/device separate.")
