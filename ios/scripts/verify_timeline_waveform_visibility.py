#!/usr/bin/env python3
"""QA-93: 표시 비활성 시 실제 파형 작업 구조를 생성하지 않고 기존 편집/분석은 보존."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
app = root / "VideoEditApp"
def read(name): return (app / name).read_text()
model=read("Models/TimelineModels.swift")
editor=read("Views/EditorView.swift")
timeline=read("Views/EditorTimeline.swift")
preview=read("Views/EditorPreviewComponents.swift")
audio=read("Views/EditorAudio.swift")
components=read("Views/EditorAudioComponents.swift")
multicam=read("Views/EditorMulticamCreation.swift")
assert 'static let preferenceKey = "editor.waveformDisplayEnabled"' in model
assert 'static let defaultEnabled = false' in model.split('enum TimelineWaveformDisplay',1)[1].split('}',1)[0]
assert 'Toggle(isOn: $waveformDisplayEnabled)' in timeline
assert timeline.count('if waveformDisplayEnabled {') >= 2
assert 'if !enabled { TimelineWaveformCache.cancelDisplayWork() }' in editor
wrapper=preview.split('struct AudioWaveformView: View {',1)[1].split('private struct AudioWaveformRenderer:',1)[0]
assert 'if waveformDisplayEnabled {' in wrapper and 'AudioWaveformRenderer(' in wrapper
assert 'Canvas(' not in wrapper and '.task(' not in wrapper
cancel=preview.split('static func cancelDisplayWork()',1)[1].split('static func sourceKey',1)[0]
for token in ('pending.removeAll()', 'active.forEach { $0.cancel() }','values.removeAllObjects()', 'recent.removeAllObjects()'): assert token in cancel
assert 'let stillActive = pending[cacheID]?.id == entry.id' in preview
assert 'Task.isCancelled || !stillActive ? nil : result' in preview
assert 'if waveformDisplayEnabled, let range = audioRange(cue)' in audio
assert 'if waveformDisplayEnabled, infos.indices.contains(i)' in multicam
assert 'if waveformDisplayEnabled {' in components and 'Capsule().fill(AppTheme.accent)' in components
assert 'TimelineAudioAnnotationsView' in timeline and 'SpatialTapGesture' in timeline
assert 'AudioWaveform.analyzeSelection' in read("Views/EditorVideoEditing.swift")
assert 'func read(url:' in read("Media/AudioWaveform.swift") or 'static func read(' in read("Media/AudioWaveform.swift")
workflow=(root.parent / ".github/workflows/apple-localization.yml").read_text()
assert workflow.count("'fix/timeline-waveform-visibility'") == 2
assert workflow.count("'fix/timeline-waveform-visibility-main'") == 2
assert workflow.count("testTimelineWaveformTileCacheRetainsAdjacentCoverage") == 2
print("QA-93 display-only preference, conditional canvas/task, cancellation + memory eviction, waveform-free scrubber and preserved analysis: OK; Apple SDK/runtime separate.")
