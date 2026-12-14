#!/usr/bin/env python3
"""Audio-only speech and dictation routing; actual Apple audio requires SDK/device."""
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "VideoEditApp"
def read(name): return (root / "Views" / name).read_text()
audio = read("EditorAudio.swift")
components = read("EditorAudioComponents.swift")
speech = read("EditorSubtitleViews.swift")
media = read("EditorMediaServices.swift")
view = read("EditorView.swift")
playback = read("EditorPlayback.swift")
assert "[.music, .effects, .speech, .record, .importFile, .favorites]" in components
assert "self == .extract ? .importFile : self" in components
assert "case .importFile, .extract: audioImportPanel" in audio
assert "audioExtractPanel" not in audio
assert 'audioImportKind = "extracted"; showMusicPicker = true' in audio
assert "return [UTType.movie]" in view
panel = speech.split("struct AudioSpeechGenerationPanel: View", 1)[1].split("struct SpeechGenerationView: View", 1)[0]
for token in ("dictation.start(original: draft", "onUpdate: { draft = $0 }", "text: $draft",
              "TextDictationLanguagePicker", "dictation.stop()", "dictation.cancel()",
              "rateMultiplier: rate", "onGenerate(draft, voiceID, rate)", "editor.audioSpeech.microphone"):
    assert token in panel, token
generation = audio.split("func generateStandaloneSpeech(", 1)[1].split("func videoHasOriginalAudio", 1)[0]
assert "let start = audioAddStart" in generation
assert "SpeechFileWriter()" in generation and "rateMultiplier: rateMultiplier" in generation
assert "addCue(AudioCue(" in generation and 'kind: "voice"' in generation
assert "CanvasOverlay(" not in generation and "project.overlays" not in generation
assert "project.id == projectID, audioMode, audioTab == .speech" in generation
assert "removeItem(at: destination)" in generation
assert "utterance.rate = SpeechRatePolicy.utteranceRate(rateMultiplier)" in speech
assert "utterance.rate = SpeechRatePolicy.utteranceRate(rateMultiplier)" in media
assert "!audioSpeechDictation.isBusy" in playback
assert "audioSpeechDictation.cancel(); audioSpeechAudition.stop()" in view
print("Audio-only speech, six sources, import extraction, dictation and playback contracts: OK; SDK/device separate.")
