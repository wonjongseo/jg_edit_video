#!/usr/bin/env python3
"""QA-92 UI 검토·저장 경계, 탐색/범위/수치 검증 (SDK 및 기기 검증과 분리)."""
from pathlib import Path
import math
root=Path(__file__).resolve().parents[1]
def view(name): return (root/'VideoEditApp/Views'/f'{name}.swift').read_text()
review=view('AdvancedEditorPanels')
assert 'CompositionBuilder.make(project: project, library: library, quality: .p480' in review
assert 'includeOverlays: true' in review and 'item.audioMix = result.audioMix' in review
assert 'player.currentItem?.forwardPlaybackEndTime' in review and 'seekGeneration == seekToken' in review
assert 'player.removeTimeObserver(observer)' in review and '.onDisappear { playback.stop() }' in review
assert 'EditorReviewUXMath.playbackRange(start: seconds' in review
assert 'playback.seek(candidate.lowerBound' in review and 'plan.reviewed(including: included)' in review
assert 'playback.pause(); if let reviewed { onApply(reviewed) }' in review
captions=view('EditorSubtitleViews')
assert 'matchingIDs' in captions and 'row.original.start, playUntil: row.original.end' in captions
assert 'confirmPartialApply = true' in captions and 'onApply(rows)' in captions
assert 'voiceQuery' in captions and 'matchingVoices.filter' in captions
mosaic=view('EditorMosaicWorkspace')
assert mosaic.count('applyChanges()') == 2
assert 'if workspaceStep == .review { applyChanges() }' in mosaic
assert 'workspaceStep = .review' in mosaic and 'frameReady:frameValid && answer?.original==true' in mosaic
tracking=view('EditorLayerTools')
assert 'subjectTrackingReview = SubjectTrackingReview' in tracking
assert 'project == review.base' in tracking and 'commitEditorChange(review.result)' in tracking
export=view('ExportSheet')
assert 'exportStartFooter' in export and 'DisclosureGroup(isExpanded: $showAdvancedEncoding)' in export
assert export.count('onTutorialExportStart()') == 1
assert export.count('exportTask = Task') == 1
assert 'await exportPreview.drain()' in export and 'if !Task.isCancelled { await render() }' in export
home=view('HomeView')
assert '.dropDestination(for: String.self)' in home and 'selected.remove(at:from)' in home
assert 'selectedStripMoveButton' in home
tracks=view('EditorTimelineLayout')
assert 'trackManagerFilter' in tracks and 'trackManagerMainExpanded' in tracks
assert 'moveTrackRow(lane.id, to: index - 1)' in tracks
motion=view('EditorMotion')
assert 'EditorReviewUXMath.motionWindow' in motion and 'motionChangedOnly' in motion
assert '(time-visible.lowerBound)/span' in motion and 'event.translation.width/width)*span/draft.rate' in motion
color=view('EditorColor')
assert 'colorChangedOnly' in color and 'colorActiveControl == title' in color
assert 'hasCurves' in color and 'hasHSL' in color and 'hasWheel' in color
assert view('EditorSampleComponents').count('EditorNumericValueButton(label:AppString.') >= 3
assert 'AudioWaveformGain(cue:current' in view('EditorAudio')
for name in ['EditorAudio','EditorEffects','EditorStickers','EditorTransitions','EditorColor']:
    assert 'EditorCatalogEmptyState' in view(name)
assert 'uxPreviewRecovery' in view('EditorPreview')
assert 'testQA92ReviewPlaybackBoundsAndMotionViewport' in (root/'VideoEditAppTests/EditorPerformanceTests.swift').read_text()
assert 'testQA92ReviewPlaybackBoundsAndMotionViewport' in (root.parent/'.github/workflows/apple-localization.yml').read_text()
# Swift production math와 같은 경계 누적 기준 참조 검사.
count=0
for first in [0,0.321,12,90]:
    for length in [0,0.001,0.1,1,7,120]:
        last=first+length
        for zoom in [1,2,4,8,16]:
            span=(last-first)/zoom
            for center in [first-10,first,first+length*.1,first+length*.5,last,last+10]:
                lower=min(max(first,center-span/2),max(first,last-span))
                upper=max(lower,min(last,lower+span))
                assert first <= lower <= upper <= last
                assert math.isclose(upper-lower,span,abs_tol=1e-10)
                count+=1
for duration in [.0001,.01,.1,1,60,1800]:
    for start in [-10,0,duration/2,duration,duration+1]:
        for end in [-10,0,start+.001,duration,duration+1]:
            lower=min(max(0,start),max(0,duration-.001))
            upper=min(duration,max(lower+.001,end))
            assert 0 <= lower < upper <= duration
            count+=1
print(f'QA-92 review/commit, export, catalog, track and numeric UI source contracts; {count} range/zoom reference cases: OK. Apple SDK/device separate.')
