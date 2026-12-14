"""QA-70 후속: 오디오 키프레임 화면의 호출 경계와 실제 호스트 회귀 등록."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[1]
audio = (root / "VideoEditApp/Views/EditorAudio.swift").read_text()
editor = (root / "VideoEditApp/Views/EditorView.swift").read_text()
tests = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()
for name in ["audioDetailEditorLayout","audioDetailPreview","audioDetailVideo","audioDetailTransport","audioDetailSummary","audioDetailHeader","audioDetailVolumeScope","audioDetailPanel","audioDetailResetContent","audioNonKeyframeControls","audioKeyframeHistoryButtons","audioKeyframeControls","audioKeyframeTimeStrip","audioKeyframeGraph","audioKeyframeVolumeSection","audioKeyframeBalanceSection","audioKeyframeActions"]:
    assert re.search(r"@inline\(never\)\s+(?:private )?func " + name + r"\(", audio), name
for token in ("let previewContent = audioDetailPreview", "let panelContent = audioDetailPanel",
              "tool == .keyframe ? audioKeyframeControls(cue) : audioNonKeyframeControls(cue, tool: tool)",
              "range.sourceLength > 0", "range.end > range.start", "audioKeyframeDraft?.id == cue.id",
              "audioKeyframeRuntimeAppearance?()", "audioKeyframeGraph(draft",
              "audioKeyframeVolumeSection(cue", "audioKeyframeBalanceSection(cue", "audioKeyframeActions(cue",
              "guard !audioBusy, let cue = selectedAudioCue, cue.locked != true",
              "if audioTimelineTool == .keyframe, audioKeyframeDraft?.id == cue.id { return }",
              "$0.setVolumePoint", "$0.setBalancePoint", "audioKeyframeHistory.record",
              "project.storeAudioCueSettings(changed)", "closeAudioDetail(cue)"):
    assert token in audio, token
assert "if let id = initialAudioKeyframeID" in editor
assert "selectTrack(row)\n                toggleAudioTimelineTool(.keyframe)" in editor
for token in ("func testAudioKeyframeWorkspaceRuntimeMount()", "[emptyVoice, keyedVoice, music, effect, emptyVoice, keyedVoice]",
              "audioKeyframeRuntimeAppearance: { mounted = true }", "XCTAssertEqual(saved.cues, project.cues)",
              "XCTAssertEqual(try Data(contentsOf: audioURL), originalAudio)"):
    assert token in tests, token
assert workflow.count("-only-testing:VideoEditAppTests/EditorPerformanceTests/testAudioKeyframeWorkspaceRuntimeMount") == 2
print("Audio keyframe independent render boundaries, draft protection, optimized host registration: OK; SDK/device separate.")
