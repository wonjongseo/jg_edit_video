#!/usr/bin/env python3
"""QA-52: build configuration and diagnostic UI separation; device builds are separate."""
from pathlib import Path
import re
import xml.etree.ElementTree as ET

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
root = ios.parent
flag = "FRAME_DEBUG_DIAGNOSTICS"
pbx = (ios / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
# 프로젝트/앱/테스트에 같은 이름의 구성이 있으므로 플래그가 실제 존재하는
# 모든 블록을 독립적으로 확인한다. 앱 설정은 프로젝트 플래그를 덮어쓰지 않는다.
blocks = re.findall(r'([A-F0-9]+) /\* ([^*]+) \*/ = \{\s*isa = XCBuildConfiguration;\s*buildSettings = \{(.*?)\n\s*\};\s*name = [^;]+;\s*\};', pbx, re.S)
expected = {"Debug", "Debug Lite", "Development Lite", "Development Lite NoAds"}
assert {name for _, name, body in blocks if flag in body} == expected
assert sum(flag in body for _, _, body in blocks) == 4
assert all("$(inherited)" in body for _, _, body in blocks if flag in body)
for name in expected:
    assert any(name == config and flag in body for _, config, body in blocks)
for _, name, body in blocks:
    if "SWIFT_ACTIVE_COMPILATION_CONDITIONS" in body:
        assert (flag in body) == (name in expected), name
scheme_dir = ios / "VideoEditApp.xcodeproj/xcshareddata/xcschemes"
schemes = {
    "VideoEditApp": "Debug",
    "VideoEditApp-DebugLite": "Debug Lite",
    "VideoEditApp-DevelopmentLite": "Development Lite",
    "VideoEditApp-DevelopmentLite-NoAds": "Development Lite NoAds",
    "VideoEditApp-Release": "Release",
    "VideoEditApp-ReleaseLite": "Release Lite",
}
for name, config in schemes.items():
    scheme = ET.parse(scheme_dir / f"{name}.xcscheme").getroot()
    assert scheme.find("LaunchAction").get("buildConfiguration") == config
    if name == "VideoEditApp-DevelopmentLite-NoAds":
        assert scheme.find("ArchiveAction").get("buildConfiguration") == config
        assert all(entry.get("buildForArchiving") == "NO" for entry in scheme.findall(".//BuildActionEntry"))
    else:
        assert scheme.find("ArchiveAction").get("buildConfiguration") in {"Release", "Release Lite"}

def with_debug(source, enabled):
    # 이 기능의 단일 조건부 블록만 평가한다. 기존 플랫폼 조건은 유지한다.
    return re.sub(r"(?m)^\s*#if " + flag + r"\s*\n(.*?)^\s*#endif[^\n]*\n", lambda m: m[1] if enabled else "", source, flags=re.S)

editor = (app / "Views/EditorView.swift").read_text()
sheet = (app / "Views/ExportSheet.swift").read_text()
menu_labels = ["copyEditingPerformanceLog", "resetEditingPerformanceLog"]
export_labels = ["valueCompositionRequestsCompletedPositionValue", "peakSampledMemoryValue", "exportBenchmarkResults", "copyMeasurementResults"]
for source, labels in [(editor, menu_labels), (sheet, export_labels)]:
    development, release = with_debug(source, True), with_debug(source, False)
    for label in labels:
        assert f"AppString.debugOnlyLabel.format(AppString.{label}." in development, label
        assert f"AppString.{label}." not in release, label
    assert "UIPasteboard.general.string" in development
    assert "UIPasteboard.general.string" not in release
assert "interactionMetrics.reset()" in with_debug(editor, True)
assert "interactionMetrics.reset()" not in with_debug(editor, False)
release_sheet = with_debug(sheet, False)
for retained in ["exporter.benchmark.resultSummary", "actualSizeVsSource", "benchmark.targetSizeExceeded",
                 "exporter.storageWarning", "exporter.thermalWarning", "exporter.progress", "elapsedValueWrittenValue", "save(outputURL)"]:
    assert retained in release_sheet, retained
assert "exporter.benchmark.diagnosticsSummary" not in release_sheet
assert "exporter.benchmark.diagnosticsSummary" in with_debug(sheet, True)
exporter = (app / "Media/VideoExporter.swift").read_text()
result = exporter.split("var resultSummary: String {", 1)[1].split("var diagnosticsSummary", 1)[0]
for retained in ["width", "height", "actualFPS", "duration", "bytes", "videoFormat", "videoBitrateMbps"]:
    assert retained in result
for hidden in ["memoryLabel", "thermal", "renderRequests", "preparationSeconds", "encodingSeconds", "validationSeconds", "sourceTransfer"]:
    assert hidden not in result
assert 'var summary: String { [resultSummary, diagnosticsSummary].joined' in exporter
session = (app / "Views/EditorSessionState.swift").read_text()
assert "mainQueue.start()" in with_debug(session, True)
assert "mainQueue.start()" not in with_debug(session, False)
assert "benchmark.observe(memory: ExportBenchmark.currentMemory()" in with_debug(exporter, True)
assert "benchmark.observe(memory: ExportBenchmark.currentMemory()" not in with_debug(exporter, False)
assert "switch ProcessInfo.processInfo.thermalState" in with_debug(exporter, False)
assert "activity.observe(progress:" in with_debug(exporter, False)
assert "testExportResultSeparatesUserInformationFromDiagnostics" in (ios / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
for path in app.glob("*.lproj/Localizable.strings"):
    assert re.search(r'^"ui.debug_only_label" = "%@[^"]+";', path.read_text(), re.M), path

android = root / "android/app"
assert "buildConfig = true" in (android / "build.gradle.kts").read_text()
main = (android / "src/main/java/com/jongseowon/frameeditor/MainActivity.kt").read_text()
renderer = (android / "src/main/java/com/jongseowon/frameeditor/media/MediaRenderer.kt").read_text()
assert "if (BuildConfig.DEBUG && exportProgress.peakPssBytes > 0)" in main
assert "val diagnostics = if (BuildConfig.DEBUG) exportProgress.diagnosticsSummary else null" in main
assert "if (diagnostics != null)" in main and "R.string.export_copy_measurements" in main
assert 'exportResultSummary = exportProgress.summary' in main
assert "if (exportResultSummary == null) exporterPicker.launch(exportName)" in main
assert "Text(summary)" in main and "exporterPicker.launch(exportName)" in main
assert "val diagnostics = if (BuildConfig.DEBUG)" in renderer
assert "summary = summary, diagnosticsSummary = diagnostics" in renderer
assert "if (!BuildConfig.DEBUG || (!force && now < nextSample)) return" in renderer
res = android / "src/main/res"
resources = list(res.glob("values*/export_diagnostics.xml"))
assert len(resources) == 7
def resource_formats(path):
    xml = ET.parse(path).getroot()
    assert len(xml.find("string-array")) == 7
    return {node.get("name"): re.findall(r'%\d+\$[.\d]*[sdf]', node.text or "") for node in xml.findall("string")}
baseline = resource_formats(res / "values/export_diagnostics.xml")
for path in resources:
    assert resource_formats(path) == baseline, path
print("QA-52 development-only diagnostics: six Apple schemes, archive isolation, result and warning retention, Android build variants, seven localization formats passed.")
