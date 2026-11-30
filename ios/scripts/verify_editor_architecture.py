#!/usr/bin/env python3
"""기능별 Swift 소스가 Xcode 앱 타깃에 등록되어 있는지 정적으로 검사한다."""
from pathlib import Path
import re
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
pbx = (root / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
app = root / "VideoEditApp"
group_files = list((app / "Views").glob("Editor*.swift"))
group_files += [app / "Models" / name for name in ("EditClip.swift", "AudioCue.swift", "VideoLayer.swift", "Project.swift", "EditorHistory.swift", "TimelineModels.swift")]
group_files += [app / "Media" / name for name in ("CompositionBuilder.swift", "AudioCompositionBuilder.swift", "FrameRenderPipeline.swift", "FrameCompositor.swift", "EditorPausedFrameRenderer.swift", "TransitionRenderer.swift", "VideoEffectRenderer.swift", "CanvasBackgroundRenderer.swift")]
sources = pbx.split("/* Begin PBXSourcesBuildPhase section */", 1)[1].split("/* End PBXSourcesBuildPhase section */", 1)[0]
for path in group_files:
    assert path.is_file(), path
    assert sources.count("/* " + path.name + " in Sources */") == 1, path
scheme = ET.parse(root / "VideoEditApp.xcodeproj/xcshareddata/xcschemes/VideoEditApp-DevelopmentLite.xcscheme").getroot()
assert scheme.find("LaunchAction").get("buildConfiguration") == "Development Lite"
assert scheme.find("ArchiveAction").get("buildConfiguration") == "Release Lite"
assert scheme.find("TestAction").get("buildConfiguration") == "Debug Lite"
assert re.search(r'SWIFT_OPTIMIZATION_LEVEL = "-O";\s*SWIFT_COMPILATION_MODE = incremental;', pbx)
print("Static architecture check passed; Xcode compilation and runtime tests are separate.")
