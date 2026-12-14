#!/usr/bin/env python3
"""Audio add panel: centered header, row controls, resize-stable browsing."""
from pathlib import Path

app = Path(__file__).resolve().parents[1] / "VideoEditApp"
audio = (app / "Views/EditorAudio.swift").read_text()
theme = (app / "Views/Theme.swift").read_text()
browse = (app / "Views/EditorBrowseState.swift").read_text()
components = (app / "Views/EditorAudioComponents.swift").read_text()
header = audio.split("var audioAddHeader: some View {", 1)[1].split("var audioAddPage", 1)[0]
shared = theme.split("struct EditorWorkspaceHeader<", 1)[1].split("// 전체 적용 행", 1)[0]
assert "sideWidth: audioTab == .home ? 44 : 88" in header
assert "Color.clear.accessibilityHidden(true).allowsHitTesting(false)" in header
assert shared.count(".frame(width: sideWidth, height: 44") == 2
assert "insertAtValue" not in header
assert "AppString.detachAudioFromTheVideo.localized : nil" in header
assert "action: closeAudioMode" in header and "action: audioBack" in header
panel = audio.split("var audioModePanel: some View {", 1)[1].split("var audioAddHeader", 1)[0]
catalog = audio.split("var audioCollection: some View {", 1)[1].split("func audioCatalogTile", 1)[0]
row = audio.split("func audioCatalogTile", 1)[1].split("func stopAudioAudition()", 1)[0]
bridge = browse.split("struct EditorAudioCatalogScrollBridge:", 1)[1]
assert "audioAuditionDock" not in audio
assert "editor.audio.previewDock" not in audio
assert "audioCollection" in panel
assert "playAudioAudition(entry)" in row and "insertAudioAsset(entry)" in row
assert "toggleAudioFavorite(entry.id)" in row
assert "pause.fill" in row and "play.fill" in row
assert "audioPreviewTime = audition.currentTime" not in panel
assert "if !audition.isPlaying" in panel
assert "EditorAudioCatalogScrollBridge(memory: browseMemory, key: key)" in catalog
assert "validIDs:" not in catalog and ".id(key)" not in catalog
assert "scrollDismissesKeyboard" in catalog
assert "var audioOffsets: [EditorBrowseKey: CGFloat]" in browse
assert "self.key != key" in bridge and "memory.audioOffset(for: key)" in bridge
assert "change.oldValue?.size != change.newValue?.size" in bridge
assert "guard !detached, !resizing, !restoring, !pendingRestore" in bridge
assert "viewport == scroll.bounds.size" in bridge
assert "target.setContentOffset" in bridge and "animated: false" in bridge
assert "clampedAudioOffset(desiredOffset" in bridge
assert "memory.rememberAudioOffset(desiredOffset, for: key)" in bridge
assert ".environment(\\.editorPanelResizing, resizing)" in components
assert "let start = audioAddStart, projectID = project.id" in audio
assert "if waveformDisplayEnabled, let range = audioRange(cue)" in audio
print("Audio catalog row controls and resize-stable scroll source contracts: OK; Apple SDK/device separate.")
