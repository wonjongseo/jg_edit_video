#!/usr/bin/env python3
"""QA-23i: Apple 내보내기 UI 구조 및 기존 동작 보존 계약."""
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / "VideoEditApp/Views/ExportSheet.swift").read_text(encoding="utf-8")
required = [
    "}.id(ScrollAnchor.settingsTop)",
    "CompositionBuilder.make(project: project, library: library",
    "quality: .p720, includeOverlays: true",
    "forceCustomVideoComposition: true, exportColor: .sdr",
    "item.videoComposition = result.videoComposition",
    "item.audioMix = result.audioMix",
    "EditorPausedFrameRenderer.shared.frame(",
    "EditorPlayerView(player: session.player)",
    "Slider(value: Binding",
    "session.player.seek(to:",
    "player.replaceCurrentItem(with: nil)",
    "await exportPreview.drain()",
    "await EditorPausedFrameRenderer.shared.releaseCaches()",
    "exportSettingRow(AppString.resolution",
    "exportSettingRow(AppString.frameRate",
    "exportSettingRow(AppString.codec",
    "Toggle(isOn: Binding",
    "settings.color = preferredHDR",
    "settings.codec = .hevc",
    "if codec == .h264 { settings.color = .sdr }",
    "EditorBackButton(label: AppString.closeExport.rawValue)",
    "if isShowingResultOrProgress",
    "exportActions.id(ScrollAnchor.exportActions)",
    "if analysis == nil { sourceInformation }",
    "sourceAnalysisWarnings(analysis)",
    "geometryControls.disabled(controlsLocked)",
    "quickCompressionControls.disabled(controlsLocked)",
    "DisclosureGroup(isExpanded: $showAdvancedEncoding)",
    "if analysis != nil { sourceInformation }",
    "ExportPlaybackPreview(session: exportPreview)",
    "try Task.checkCancellation()",
    "quickCompressionCard(.economy",
    "quickCompressionCard(.balanced",
    "quickCompressionCard(.high",
    "settings.mode = mode",
    "settings.megabitsPerSecond = nil",
    "settings.targetMegabytes = nil",
    "ExportCompressionMode.allCases",
    "ForEach([ExportColorMode.hdrHLG, .hdrPQ])",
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
body = source[source.index("    var body: some View"):source.index("    private var quickCompressionControls:")]
assert body.index("geometryControls.disabled") < body.index("quickCompressionControls.disabled") < body.index("DisclosureGroup")
assert body.index("exportActions.id") < body.index("geometryControls.disabled")
assert "if !exporter.isExporting && outputURL == nil && exportTask == nil" in body
card = source[source.index("    private func quickCompressionCard"):source.index("    private var exportStartFooter")]
for token in ("settings.mode = mode", "settings.megabitsPerSecond = nil", "settings.targetMegabytes = nil", ".isSelected"):
    assert token in card
for token in ("adGate.rendered()", "adGate.consume()", "exporter.cancel()", "exporter.saveToPhotos(url)", "exporter.export(project:"):
    assert token in source
assert "ProjectThumbnailLoader" not in source
assert "qualityCard(" not in source
footer = source[source.index("    private var exportStartFooter"):source.index("    private var exportEncodingSummary")]
assert footer.index("exportPreview.stop()") < footer.index("await exportPreview.drain()") < footer.index("await render()")
assert "if !Task.isCancelled" in footer
assert "generation == request" in source and "session.player.currentItem === item" in source
print("QA-23i/23j export workspace static contract passed")
