"""Static contract for user-initiated continued processing; real device testing is separate."""
from pathlib import Path
import plistlib

app = Path(__file__).resolve().parents[1] / "VideoEditApp"
def read(path):
    return (app / path).read_text(encoding="utf-8")

info = plistlib.loads((app / "Info.plist").read_bytes())
assert "$(PRODUCT_BUNDLE_IDENTIFIER).frame-work.*" in info["BGTaskSchedulerPermittedIdentifiers"]
assert "processing" in info["UIBackgroundModes"]
gpu = "com.apple.developer.background-tasks.continued-processing.gpu"
assert plistlib.loads((app / "iOS.entitlements").read_bytes())[gpu] is True
assert gpu not in plistlib.loads((app / "MacCatalyst.entitlements").read_bytes())
coordinator = read("VideoEditAppApp.swift")
for marker in ("#if compiler(>=6.2) && !targetEnvironment(macCatalyst)", "guard enabled, #available(iOS 26.0, *)",
               "BGContinuedProcessingTaskRequest", "request.strategy = .fail",
               "BGTaskScheduler.supportedResources.contains(.gpu)", "task.expirationHandler",
               "task.progress.completedUnitCount", "task.setTaskCompleted(success:", "cancelWorker?()",
               "cancel(taskRequestWithIdentifier: identifier)"):
    assert marker in coordinator, marker
for path, count in {
    "Media/VideoExporter.swift": 1, "Views/EditorLayerTools.swift": 2,
    "Views/EditorSubtitleViews.swift": 1, "Views/EditorMosaicWorkspace.swift": 2,
    "Views/EditorVideoEditing.swift": 3, "Views/EditorAudio.swift": 3,
}.items():
    source = read(path)
    assert source.count("FrameContinuedWork(title:") == count, path
    assert source.count(".succeed()") >= count and source.count(".finish()") >= count, path
editor = read("Views/EditorView.swift")
for lease, worker in (("captionBackgroundWork", "captionRecognitionTask"),
                      ("subjectBackgroundWork", "subjectTrackingTask"),
                      ("advancedBackgroundWork", "advancedTask"),
                      ("audioProcessingBackgroundWork", "audioProcessingTask")):
    assert f"if {lease}?.isProtected != true {{ {worker}?.cancel() }}" in editor
assert "if !backgroundWork.isProtected" in read("Media/VideoExporter.swift")
assert "if analysisBackgroundWork?.isProtected != true" in read("Views/EditorMosaicWorkspace.swift")
assert "retryBackgroundWork?.isProtected != true" in read("Views/EditorSubtitleViews.swift")
assert "onCancel: { worker.cancel() }" in read("Views/EditorAudio.swift")
print("Continued processing wiring and fallback contracts: OK (not a signed-device test).")
