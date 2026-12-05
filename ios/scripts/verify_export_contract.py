#!/usr/bin/env python3
"""Source-aware export contract checks; Apple build/media execution is separate."""
from pathlib import Path
import math
import re

root = Path(__file__).resolve().parents[1]
src = root / "VideoEditApp"
analyzer = (src / "Media/ExportSourceAnalyzer.swift").read_text()
plan = (src / "Models/ExportQuality.swift").read_text()
exporter = (src / "Media/VideoExporter.swift").read_text()
builder = (src / "Media/CompositionBuilder.swift").read_text()
sheet = (src / "Views/ExportSheet.swift").read_text()
tests = (root / "VideoEditAppTests/ProjectModelTests.swift").read_text()
runtime = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
pbx = (root / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
assert "ExportSourceAnalyzer.swift in Sources" in pbx
assert "cache[request.url]" in analyzer and ".estimatedDataRate" in analyzer
assert "neutral == clip" in analyzer and "fullSource" in analyzer
assert "8 * 1024 * 1024" in analyzer and "Task.checkCancellation()" in analyzer
assert "fileBytes(source) == total" in analyzer
assert "profile.geometryScale(areaRatio: areaRatio, fpsRatio: fpsRatio)" in plan
assert "pow(areaRatio, areaRatio > 1 ? Self.areaGrowthExponent : Self.reductionExponent)" in plan
assert "pow(fpsRatio, fpsRatio > 1 ? Self.fpsGrowthExponent : Self.reductionExponent)" in plan
assert "let areaRatio = Double(outputSize.width * outputSize.height) / pixels" in plan
assert "let fpsRatio = outputFPS /" in plan
assert "min(1, outputFPS" not in plan and "let budget = Double(source)" not in plan
assert "return videoBitrate * geometry * format * profile.multiplier" in plan
assert "settings.hasFixedBitrate ? .balanced : settings.mode" in plan
assert "let sameFPS = frameRate == 0" in plan
assert "estimatedStorageBudget" not in exporter and "func targetBitrate(" not in plan
assert "bitrateLimit" in plan and "recommendedVideoBitrate" in plan
assert "bitrateWarnings(plan)" in sheet and "AppString.fixedBitrateAndTargetSizeDoNotIncreaseAutomaticallyWhenResol_b7171e" in sheet
assert "settings.mode == .targetSize" in plan and "Double(targetLimit)" in plan
assert "settings.codec == analysis.sourceCodec" in plan and "settings.color == analysis.sourceColor" in plan
assert "AVAssetExportPresetPassthrough" in exporter and "copyOriginal" in exporter
assert "AVVideoAverageBitRateKey: plan.videoBitrate" in exporter
assert "AVEncoderBitRateKey: plan.audioBitrate" in exporter
assert "actualDuration: result.composition.duration.seconds" in exporter
assert "outputPlan?.frameDuration" in builder
assert "ExportPlan.make" in sheet and "sourceAnalysis: analysis" in sheet
assert "benchmark.targetSizeExceeded" in sheet and "AppString.estimatedSizeVsSource" in sheet
assert "testSourceAwareExportPlanForCompressed60FPSOriginal" in tests
assert "testOriginalTransferExcludesEditedClips" in tests
assert "testSourceAwareExporterOriginalAndReencodedOutput" in runtime
print("QA-23f static source-aware planning, bounded transfer, actual encoder and UX contract checks passed; Xcode/device checks remain separate.")


# Apple SDK가 없는 환경에서도 실제 Swift 정책 상수를 읽어 독립 수치 모델로 회귀 행렬을 검증.
# Swift/XCTest 및 AVFoundation 실행을 대체하지 않는다.
def constant(name):
    match = re.search(rf"static let {name} = ([0-9_.]+)", plan)
    assert match, name
    return float(match.group(1).replace("_", ""))

area_exp = constant("areaGrowthExponent")
fps_exp = constant("fpsGrowthExponent")
down_exp = constant("reductionExponent")
codec_ratio = constant("hevcRatio")
hdr_ratio = constant("hdrRatio")
min_rate = int(constant("minimumBitrate"))
max_rate = int(constant("maximumBitrate"))
modes = {"economy": 0.65, "original": 1.0, "balanced": 1.0, "high": 1.5}
for name, multiplier in modes.items():
    assert re.search(rf"case [^:\n]*\.{name}[^:\n]*: Self\(multiplier: {multiplier}\)", plan)
assert all(0 < x <= 1 for x in (area_exp, fps_exp, down_exp, codec_ratio))
assert hdr_ratio > 1
assert "let codecScale = (outputCodec == .hevc ? hevcRatio : 1) /" in plan
assert "let colorScale = (outputColor == .hdrHLG ? hdrRatio : 1) /" in plan
assert "return Double(size.width * size.height) * fps * 0.075 * format" in plan
assert "if still { return fallback * 0.18 * profile.multiplier }" in plan

def fmt(codec, color):
    return (codec_ratio if codec == "hevc" else 1) * (hdr_ratio if color == "hdr" else 1)

def source_rate(source, edge, fps, codec, color, mode):
    width, height, src_fps, src_rate, src_codec, src_color, still = source
    out_height = max(2, int(edge * 860 / 1528 + 0.5) & ~1)
    area = edge * out_height
    mult = modes[mode]
    if src_rate is None or still:
        return area * fps * 0.075 * fmt(codec, color) * mult * (0.18 if still else 1)
    area_ratio = area / (width * height)
    fps_ratio = fps / (src_fps or 30)
    return (src_rate * area_ratio ** (area_exp if area_ratio > 1 else down_exp)
            * fps_ratio ** (fps_exp if fps_ratio > 1 else down_exp)
            * fmt(codec, color) / fmt(src_codec, src_color) * mult)

def bounded(value):
    return int(max(min_rate, min(max_rate, value)))

def bytes_for(rate, audio, seconds):
    return math.ceil((rate + audio) * seconds / 8 * 1.02)

edges = [854, 1280, 1920, 2048, 3840]
fps_choices = [24, 25, 30, 50, 60]
inputs = [
    (1528, 860, 60, 1_431_000, "hevc", "sdr", False),
    (1528, 860, 60, 1_431_000, "hevc", "hdr", False),
    (1528, 860, 60, 1_431_000, "h264", "sdr", False),
    (1920, 1080, 30, None, None, None, False),
    (1528, 860, 30, None, None, None, True),
    (1528, 860, None, 1_431_000, None, None, False),
    (1528, 860, 60, 1000, "hevc", "sdr", False),
    (1528, 860, 60, 150_000_000, "hevc", "sdr", False),
]
formats = [("h264", "sdr"), ("hevc", "sdr"), ("hevc", "hdr")]
plans = 0
for src in inputs:
    for mode in modes:
        for codec, color in formats:
            grid = [[source_rate(src, edge, fps, codec, color, mode) for fps in fps_choices] for edge in edges]
            plans += len(edges) * len(fps_choices)
            for sequence in [*grid, *zip(*grid)]:
                for before, after in zip(sequence, sequence[1:]):
                    assert before < after, (src, mode, codec, color, before, after)
                    assert bounded(before) <= bounded(after)
                    if min_rate <= before <= max_rate and min_rate <= after <= max_rate:
                        assert bounded(before) < bounded(after)

src = inputs[0]
seconds = 3520  # 합성 길이; 실제 사용자 영상 정보 아님
two_k = bounded(source_rate(src, 2048, 60, "hevc", "hdr", "balanced"))
four_k = bounded(source_rate(src, 3840, 60, "hevc", "hdr", "balanced"))
four_k_sdr = bounded(source_rate(src, 3840, 60, "hevc", "sdr", "balanced"))
assert 0 < two_k < four_k and four_k > 1_431_000
assert math.isclose(four_k / four_k_sdr, hdr_ratio, rel_tol=1e-6)
assert math.isclose(source_rate(src, 3840, 60, "hevc", "hdr", "economy") /
                    source_rate(src, 3840, 60, "hevc", "hdr", "balanced"), 0.65)
assert math.isclose(source_rate(src, 3840, 60, "hevc", "hdr", "high") /
                    source_rate(src, 3840, 60, "hevc", "hdr", "balanced"), 1.5)
# 이전 사용자 사례도 단순 고정 해상도 기준의 불필요한 대용량으로 재현하지 않는다.
old_seconds = 3864
original_bytes = 699_500_000
h264_source = (1528, 860, 60, original_bytes * 8 / old_seconds - 128_000, "h264", "sdr", False)
old_case_rate = bounded(source_rate(h264_source, 1920, 30, "h264", "sdr", "balanced"))
assert bytes_for(old_case_rate, 128_000, old_seconds) < original_bytes
# 사용자가 지정한 고정 비트레이트/용량은 해상도와 관계없이 동일 예산을 사용.
target = 500_000_000
target_rate = math.floor(target * 8 / seconds / 1.02)
assert target - 1_000_000 <= bytes_for(target_rate, 0, seconds) <= target
assert "video = (Double(targetLimit) * 8 / duration / 1.02) - Double(audio)" in plan
assert "video = rate * 1_000_000" in plan
assert "testAdaptiveExportResolutionFPSColorAndCodecMatrix" in tests
assert "testAdaptiveExportFixedPoliciesAndBitrateBounds" in tests
assert "Double(autoPlan.videoBitrate) / 1_000_000" in runtime
print(f"QA-23g numerical policy model: {plans} combinations passed, synthetic HEVC 1.431 Mbps input: "
      f"2K60 HLG {two_k / 1e6:.3f} Mbps / {bytes_for(two_k, 128000, seconds)/1e6:.1f} MB, "
      f"4K60 HLG {four_k / 1e6:.3f} Mbps / {bytes_for(four_k, 128000, seconds)/1e6:.1f} MB; "
      f"previous H.264 synthetic test 1080p30 {bytes_for(old_case_rate, 128000, old_seconds)/1e6:.1f} MB.")

# QA-23h: 진행 UI에 안정적인 스크롤 대상, 시작 이벤트에만 이동, 축소 모션 및 문구 제거.
assert "ScrollViewReader { scrollProxy in" in sheet
assert "exportActions.id(ScrollAnchor.exportActions)" in sheet
assert ".onChange(of: exporter.isExporting) { _, exporting in" in sheet
assert "guard exporting else { return }" in sheet
assert "scrollProxy.scrollTo(ScrollAnchor.exportActions, anchor: .top)" in sheet
assert ".accessibilityReduceMotion" in sheet and "withAnimation(reduceMotion ? nil" in sheet
assert ".onChange(of: exporter.progress)" not in sheet
assert "영상은 기기 안에서 처리됩니다. 인터넷 연결이 필요하지 않습니다." not in sheet
assert ".presentationCornerRadius(" not in sheet
print("QA-23h static export start scroll and reduced-motion contract passed; actual SwiftUI layout/device remains untested.")
