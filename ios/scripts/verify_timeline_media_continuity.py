#!/usr/bin/env python3
"""QA-91 source contracts and independent numerical cases; not an Apple SDK test."""
from pathlib import Path
import math
import random

root = Path(__file__).resolve().parents[1]
view = (root / "VideoEditApp/Views/EditorPreviewComponents.swift").read_text()
audio = (root / "VideoEditApp/Media/AudioWaveform.swift").read_text()
tests = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()
for marker in (
    "TimelineThumbnailGrid.pixelSpan(cell: cell", "cachedOverlapping(url: url",
    "excluding: Set(cells.map(\\.id))", "prefetchCells: limited ? 1 : 2",
    "prefetch ? 160 : 0", "TimelineThumbnailCache.cached(url: url",
    "TimelineWaveformWindow.tiles(start: sourceStart", "TimelineWaveformCache.cachedCoverage",
    "coverage.insert(partial, visible: visible)", "coverage.insert(value, visible: visible)",
    "let overlapping = waves.filter", "guard let peak = coverage.peak",
    "static let byteLimit = 768 * 1024", "width / 2048", "pendingPath",
    'source + "|display-v2|"', "timelineDisplay: true", "TimelineDecodeGate(limit:1)",
):
    assert marker in view, marker
for marker in (
    "vDSP_vflt16", "vDSP_maxmgv", "bytes.loadUnaligned", "if timelineDisplay",
    "stride(from: 0, to: frames, by: 4)", "timelineDisplay ? 0.25 : 0.75",
):
    assert marker in audio, marker
for name in (
    "testTimelineMediaContinuityGeometryAndWaveformCoverage",
    "testTimelinePCMFullPeakMatchesScalarReference",
    "testTimelineWaveformTileCacheRetainsAdjacentCoverage",
    "testClipThumbnailStripRendersRealVideoPixels",
    "testBusyTimelineThumbnailCacheFillsAndReusesValidRepresentative",
):
    assert "func " + name in tests and workflow.count(name) >= 2, name

rng = random.Random(91)
cases = 0
for _ in range(3000):
    length = 10 ** rng.uniform(-2, 4.1)
    start = rng.uniform(0, 10620)
    bucket = max(15, 2 ** math.ceil(math.log2(length / 3)))
    first = math.floor(start / bucket) * bucket
    tiles = []
    while not tiles or tiles[-1][1] < start + length:
        tiles.append((first, first + bucket))
        first += bucket
    assert len(tiles) <= 4 and tiles[0][0] <= start and tiles[-1][1] >= start + length
    assert all(a[1] == b[0] for a, b in zip(tiles, tiles[1:]))
    width, offset, scale = rng.uniform(1, 1e6), rng.uniform(-200, 1e6), rng.choice((1, 2, 3))
    step = length / 13
    bounds = [round(((i*step)/length*width-offset)*scale)/scale for i in range(14)]
    spans = list(zip(bounds, bounds[1:]))
    assert all(a[1] == b[0] for a, b in zip(spans, spans[1:]))
    assert all(a <= b for a, b in spans)
    cases += 1

# Grouped bin boundaries vs every single interleaved PCM frame, including negative
# non-zero offset, bin jumps, fractional rounding, and signed Int16 minimum.
for _ in range(1200):
    frames, channels, bins = rng.randint(1, 200), rng.choice((1, 2, 4)), rng.randint(1, 80)
    first, step = rng.uniform(-4, 5), rng.choice((0.0001, 0.1, 0.25, 0.5, 1, 3.7))
    pcm = [rng.randint(-32768, 32767) for _ in range(frames * channels)]
    expected = [0] * bins
    for frame in range(frames):
        pos = first + frame * step
        if 0 <= pos < bins:
            k = int(pos)
            expected[k] = max(expected[k], max(map(abs, pcm[frame*channels:(frame+1)*channels])))
    grouped = [0] * bins
    frame = min(frames, max(0, math.ceil(-first/step)))
    while frame > 0 and first + (frame-1)*step >= 0:
        frame -= 1
    while frame < frames:
        pos = first + frame*step
        if pos < 0:
            frame += 1
            continue
        if pos >= bins:
            break
        k = int(pos)
        end = min(frames, max(frame+1, math.ceil((k+1-first)/step)))
        while end > frame+1 and first+(end-1)*step >= k+1:
            end -= 1
        while end < frames and first+end*step < k+1:
            end += 1
        grouped[k] = max(grouped[k], max(map(abs, pcm[frame*channels:end*channels])))
        frame = end
    assert grouped == expected
    cases += 1
print(f"QA-91 thumbnail/waveform continuity source contracts and {cases} numerical cases passed; actual Apple SDK and device rendering remain separate.")
