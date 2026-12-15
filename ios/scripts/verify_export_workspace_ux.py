#!/usr/bin/env python3
"""QA-23i: Apple 내보내기 UI 구조 및 기존 동작 보존 계약."""
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / "VideoEditApp/Views/ExportSheet.swift").read_text(encoding="utf-8")
required = [
    "projectSummary.id(ScrollAnchor.settingsTop)",
    "if isShowingResultOrProgress",
    "exportActions.id(ScrollAnchor.exportActions)",
    "if analysis == nil { sourceInformation }",
    "sourceAnalysisWarnings(analysis)",
    "geometryControls.disabled(controlsLocked)",
    "quickCompressionControls.disabled(controlsLocked)",
    "DisclosureGroup(isExpanded: $showAdvancedEncoding)",
    "if analysis != nil { sourceInformation }",
    "ProjectThumbnailLoader.image(for: request)",
    "try Task.checkCancellation()",
    "quickCompressionCard(.economy",
    "quickCompressionCard(.balanced",
    "quickCompressionCard(.high",
    "settings.mode = mode",
    "settings.megabitsPerSecond = nil",
    "settings.targetMegabytes = nil",
    "ExportCompressionMode.allCases",
    "ExportColorMode.allCases",
    "ExportVideoCodec.allCases",
    "Circle().trim(from: 0",
    "exporter.progressLabel",
    "exporter.storageWarning",
    "exporter.thermalWarning",
    "exporter.benchmark.resultSummary",
    "adGate.recordDelivery",
    "AppString.saveToFiles.localized",
    "AppString.saveToPhotos.localized",
    "AppString.share_ab8864.localized",
    "AppString.changeSettingsAndExportAgain.localized",
    "scrollProxy.scrollTo(ScrollAnchor.settingsTop",
    "scrollProxy.scrollTo(ScrollAnchor.exportActions",
    "plan.transfer != .none",
    "FrameLocalization.byteCount(plan.estimatedBytes, style: .file)"
]
for token in required:
    assert token in source, f"missing export workspace contract: {token}"
assert source.count("AppString.estimatedFileSize.localized") == 1, "duplicate setup size estimate"
body = source[source.index("    var body: some View"):source.index("    // 기존 홈 썸네일")]
assert body.index("geometryControls.disabled") < body.index("quickCompressionControls.disabled") < body.index("DisclosureGroup")
assert body.index("exportActions.id") < body.index("geometryControls.disabled")
assert "if !exporter.isExporting && outputURL == nil && exportTask == nil" in body
card = source[source.index("    private func quickCompressionCard"):source.index("    private var exportStartFooter")]
for token in ("settings.mode = mode", "settings.megabitsPerSecond = nil", "settings.targetMegabytes = nil", ".isSelected"):
    assert token in card
for token in ("adGate.rendered()", "adGate.consume()", "exporter.cancel()", "exporter.saveToPhotos(url)", "exporter.export(project:"):
    assert token in source
print("QA-23i export workspace static contract passed")
