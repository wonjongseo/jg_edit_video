"""QA-41: Apple speech form, shared overlays and conversion routing (XCTest separate)."""
from pathlib import Path

base = Path(__file__).resolve().parents[1]
app = base / "VideoEditApp"
def read(name): return (app / name).read_text()

layer = read("Views/EditorLayerTools.swift")
speech = read("Views/EditorSubtitleViews.swift")
view = read("Views/EditorView.swift")
writer = read("Views/EditorMediaServices.swift")
text = read("Views/EditorText.swift")
sticker = read("Views/EditorStickers.swift")
motion = read("Views/EditorMotion.swift")
models = read("Models/VisualMotionModels.swift")
animation = read("Models/StickerCatalogModels.swift")
timeline = read("Views/EditorTimeline.swift")

assert 'ForEach(["한국어", "English", "日本語"]' not in layer
assert "AVSpeechSynthesisVoice.speechVoices()" in speech
assert 'struct SpeechGenerationView: View' in speech and 'Picker(AppString.language.localized' in speech and 'Picker(AppString.voice.localized' in speech
assert '.sheet(item: $speechGenerationItem)' in view
assert 'AVSpeechSynthesisVoice(identifier: voiceIdentifier)' in writer
assert 'beginTextMode(item, tab: .transform)' in layer
assert 'contextualOptionButton(.opacity' not in layer
assert 'overlayTransformControls(item, includePosition: true)' in text
assert 'overlayTransformControls(item, includePosition: false)' in sticker
assert 'overlayAnimationPanel(item, sticker: false)' in text
assert 'overlayAnimationPanel(item, sticker: true)' in sticker
assert 'EditorResetRow {' in sticker and 'EditorControlTab(title: tab' in sticker
begin = motion.split("func beginMotionEditor(",1)[1].split("func finishMotionEditor(",1)[0]
make = motion.split("func makeMotionDraft(", 1)[1].split("func beginMotionEditor(", 1)[0]
assert "convertedAnimationTracks" in make and "draft.generatedOverlayBaseline = tracks" in make
assert "draft.convertsOverlayAnimation = true" in make
assert "!draft.convertsOverlayAnimation" in begin
assert "if save, edited" in motion and "draft.generatedOverlayBaseline.map" in motion
assert 'if convertsOverlayAnimation {' in models
assert 'items[i].animationIn = nil; items[i].animationOut = nil; items[i].animationLoop = nil' in models
assert 'includeStickerMotion: false' in animation and 'maxKeys = 16000' in animation
assert 'old.filter { $0.time < lower || $0.time > upper } + points' in animation
assert 'TimelineVisualKeyTimes.displayMarkers(visible' in timeline
tests = (base / "VideoEditAppTests/ProjectModelTests.swift").read_text()
for name in ["testOverlayAnimationConversionMatchesRenderedPoseAndPreservesUnrelatedKeys",
             "testOverlayAnimationConversionKeepsSplitPhaseAndUnwrappedRotation",
             "testDenseAnimationMarkersCoalesceOnlyAtDisplayScale",
             "testOverlayTransformResetKeepsOtherChannelsAndStickerPosition"]:
    assert "func " + name in tests
print("QA-41 static speech language/voice, overlay UI sharing, draft conversion and dense marker routing passed; Apple XCTest/runtime separate.")
