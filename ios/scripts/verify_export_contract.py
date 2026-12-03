#!/usr/bin/env python3
"""Source-aware export contract checks; Apple build/media execution is separate."""
from pathlib import Path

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
assert "min(1, outputFPS / $0)" in plan and "pow(areaScale, 0.65)" in plan
assert "settings.mode == .targetSize" in plan and "Double(targetLimit)" in plan
assert "settings.codec == analysis.sourceCodec" in plan and "settings.color == analysis.sourceColor" in plan
assert "AVAssetExportPresetPassthrough" in exporter and "copyOriginal" in exporter
assert "AVVideoAverageBitRateKey: plan.videoBitrate" in exporter
assert "AVEncoderBitRateKey: plan.audioBitrate" in exporter
assert "actualDuration: result.composition.duration.seconds" in exporter
assert "outputPlan?.frameDuration" in builder
assert "ExportPlan.make" in sheet and "sourceAnalysis: analysis" in sheet
assert "benchmark.targetSizeExceeded" in sheet and "원본 대비 예상 용량" in sheet
assert "testSourceAwareExportPlanForCompressed60FPSOriginal" in tests
assert "testOriginalTransferExcludesEditedClips" in tests
assert "testSourceAwareExporterOriginalAndReencodedOutput" in runtime
print("QA-23f static source-aware planning, bounded transfer, actual encoder and UX contract checks passed; Xcode/device checks remain separate.")
