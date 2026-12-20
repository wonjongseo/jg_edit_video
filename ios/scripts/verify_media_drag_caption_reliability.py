#!/usr/bin/env python3
"""QA-47: picker routing, drag selection, shared audio path and caption recovery.
Python checks do not compile Swift or measure Apple recognition/gesture behavior.
"""
from pathlib import Path
ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
def read(path):
    return (app / path).read_text()
home = read("Views/HomeView.swift")
editor = read("Views/EditorView.swift")
theme = read("Views/Theme.swift")
media = read("Views/EditorMediaServices.swift")
composition = read("Media/CompositionBuilder.swift")
layer = read("Views/EditorLayerTools.swift")
review = read("Views/EditorSubtitleViews.swift")
model = read("Models/SubtitleModels.swift")
assert "usesFileMediaPicker: Bool { isDesktop }" in theme
assert "@State private var filter: MediaLibraryFilter = .videos" in home
assert "Image(systemName: \"ellipsis\")" in home and "onCompletion: acceptFiles" in home
assert "MediaSelectionView(onFilesSelect:" in home
assert "onFilesSelect: { urls, preset, ratio in" in editor and "Task { await appendFileMedia(urls) }" in editor
assert "if let requiredCount, urls.count != requiredCount" in home
assert "guard dragSelection == nil" in home and "start = touch.location(in: probe)" in home
assert "abs(direction.x) > abs(direction.y)" in home
assert "scroll.panGestureRecognizer.isEnabled = false" in home
assert "scroll?.panGestureRecognizer.isEnabled = panWasEnabled" in home
assert "shouldBeRequiredToFailBy otherGestureRecognizer" in home
assert "TimelineTrackHeaderHoldBridge.edgeStep" not in home
assert "session.baseline.compactMap" in home and "LazyHStack(spacing: 10)" in home
assert "let core: Range<Double>" in media and "maximumChunkDuration - 2 * overlap" in media
assert "core.contains(midpoint)" in media and "recognizeModernWithTimeout" in media
assert "group.cancelAll()" in media and "requiresOnDeviceRecognition = true" in media
assert "run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self]" in media
assert "originalSucceeded" in media and "result.failures.append(failure(" in media
assert "case .downloadingLanguage:" in media and "stage?(.downloadingLanguage)" in media
mixed = media.split("static func transcribeMix(", 1)[1].split("private static func finalized(", 1)[0]
assert mixed.count("prepare(locale: locale, stage: stage)") == 1
assert mixed.count("CompositionBuilder.makeAudioOnly(") == 1
assert "transcribe(clips:" not in mixed and "recognizeAudio(url: temporary" in mixed
audio_only = composition.split("static func makeAudioOnly(", 1)[1].split("// 큰 옵셔널", 1)[0]
assert "CompositionClipTiming.main(" in audio_only and "CompositionClipTiming.pip(" in audio_only
assert "AudioCompositionBuilder.make(" in audio_only
# Trailing silence must preserve the project clock on an actual audio track.
# A composition-level empty range can be discarded when there is no video track.
clock = audio_only.split("if composition.duration < cursor", 1)[1].split("let audibleRanges", 1)[0]
for token in ("tracks(withMediaType: .audio)", "tracks.max(by:", "addMutableTrack(withMediaType: .audio",
              "clockTrack.segments", "timeMapping.target.end", "if end < cursor",
              "AVCompositionTrackSegment(", "CMTimeRange(start: end, end: cursor)"):
    assert token in clock, token
assert "clockTrack.segments = segments +" in clock
assert "insertEmptyTimeRange" not in clock
assert "guard !segment.isEmpty else { return nil }" in audio_only
assert "duration: cursor, audibleRanges: audibleRanges" in audio_only
assert "addMutableTrack(withMediaType: .video" not in audio_only
assert "FrameRasterStore" not in audio_only and "CubeLUT" not in audio_only
assert layer.count("retryRanges: ranges") == 2
assert "captionReviewBase == editorProject" in layer
assert "CaptionReviewRow.appendingRecognized(result.cues, to: rows)" in review
assert "confirmPartialApply" in review and "retryTask?.cancel()" in review
assert "row.original" in model and "old.text == cue.text" in model

# Independent reference-model edge cases covering all anchors/directions, caps, excluded IDs,
# contiguous 43-second cores and bounded 45-second context across long videos.
def drag(visible, baseline, anchor, end, limit):
    i, j = visible.index(anchor), visible.index(end)
    crossed = visible[i:j+1] if i <= j else visible[j:i+1][::-1]
    if anchor in baseline:
        return [x for x in baseline if x not in crossed]
    new = [x for x in crossed if x not in baseline]
    return baseline + (new if limit is None else new[:max(0, limit-len(baseline))])

count = 0
for n in (1, 2, 4, 12):
    ids = list(range(n))
    for anchor in ids:
        for end in ids:
            for baseline in ([], [-1], [-1,anchor], ids[::2]):
                for limit in (None, 1, 2, 20):
                    output = drag(ids, baseline, anchor, end, limit)
                    assert len(output) == len(set(output))
                    assert (-1 in output) == (-1 in baseline)
                    if anchor in baseline:
                        assert output == [x for x in baseline if x not in ids[min(anchor,end):max(anchor,end)+1]]
                    else:
                        assert output[:len(baseline)] == baseline
                        if limit is not None: assert len(output) <= max(limit,len(baseline))
                    count += 1

windows = 0
for start in (0, 0.03, 3, 43.5):
    for duration in (.01, 1, 43, 44, 45, 86, 121, 900, 7200):
        end = start + duration
        pos = start
        while pos < end:
            stop = min(end, pos + 43)
            lower, upper = max(start,pos-1), min(end,stop+1)
            assert lower <= pos < stop <= upper
            assert upper-lower <= 45.000001
            pos = stop
            windows += 1
        assert pos == end

tests = (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()
for name in ("testMediaDragSelectionOrderReversalAndLayoutCount",
             "testCaptionOverlappingRecognitionWindowOwnershipAndRetryContext",
             "testCaptionRetryPreservesEditedAndExcludedRows", "testSharedCaptionCompositionClipTiming",
             "testCompositionUsesOneOriginalAudioPathBeforeAndAfterDetach"):
    assert "func " + name in tests
# Keep the independent SDK duration and mute checks: source tokens alone cannot
# prove AVFoundation retains trailing empty edits.
audio_test = tests.split("func testCompositionUsesOneOriginalAudioPathBeforeAndAfterDetach()", 1)[1].split("\n    func ", 1)[0]
assert "XCTAssertEqual(directAudio.composition.duration.seconds, directAudio.duration.seconds" in audio_test
assert "XCTAssertEqual(mutedAudio.composition.duration.seconds, mutedAudio.duration.seconds" in audio_test
assert "XCTAssertTrue(mutedAudio.audibleRanges.isEmpty)" in audio_test
print(f"QA-47 static picker/caption/audio recovery, {count} drag cases and {windows} bounded recognition windows passed; Apple XCTest/device remain required.")
