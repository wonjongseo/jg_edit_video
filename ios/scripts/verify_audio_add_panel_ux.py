#!/usr/bin/env python3
"""Audio add panel: centered header, compact audition dock, preserved editing."""
from pathlib import Path

app = Path(__file__).resolve().parents[1] / "VideoEditApp"
audio = (app / "Views/EditorAudio.swift").read_text()
theme = (app / "Views/Theme.swift").read_text()
header = audio.split("var audioAddHeader: some View {", 1)[1].split("var audioAddPage", 1)[0]
shared = theme.split("struct EditorWorkspaceHeader<", 1)[1].split("// 전체 적용 행", 1)[0]
assert "sideWidth: audioTab == .home ? 44 : 88" in header
assert "Color.clear.accessibilityHidden(true).allowsHitTesting(false)" in header
assert shared.count(".frame(width: sideWidth, height: 44") == 2
assert "insertAtValue" not in header
assert "AppString.detachAudioFromTheVideo.localized : nil" in header
assert "action: closeAudioMode" in header and "action: audioBack" in header
dock = audio.split("var audioAuditionDock: some View {", 1)[1].split("func stopAudioAudition()", 1)[0]
assert ".frame(height: 58)" in dock and ".frame(height: 44)" in dock
assert "audioAuditionDockWaveform" not in audio
assert "AudioWaveformScrubber" not in dock
assert "playAudioAudition(entry)" in dock and "insertAudioAsset(entry)" in dock
assert "Button(action: stopAudioAudition)" in dock
assert "editor.audio.previewDock" in dock
assert "let start = audioAddStart, projectID = project.id" in audio
assert "if waveformDisplayEnabled, let range = audioRange(cue)" in audio
print("Audio add header and compact audition dock source contracts: OK; Apple SDK/device separate.")
