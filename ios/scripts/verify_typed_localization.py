#!/usr/bin/env python3
"""QA-45: typed copy, stable feature IDs, and compatibility boundaries."""
from pathlib import Path
import json
import re
import subprocess
import sys
from verify_korean_display_routes import swift_tokens

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
source = (app / "AppString.swift").read_text()
records = json.loads((app / "LocalizationKeys.json").read_text())
members = {r["member"]: r["key"] for r in records.values()}
subprocess.run([sys.executable, str(ios / "scripts/generate_app_strings.py"), "--check"], check=True)

# Search aliases intentionally include multilingual user search terms. Developer
# logs are not display text. Do not allow arbitrary new Korean source strings.
expected_search_and_logs = {
    "Models/StickerCatalogModels.swift": 7,
    "Models/StickerPack.swift": 1,
    "Models/AudioCatalog.swift": 2,
    "Models/ProjectLibrary.swift": 3,
}
seen = {}
files = lines = typed_references = 0
for path in sorted(app.rglob("*.swift")):
    text = path.read_text()
    files += 1
    lines += len(text.splitlines())
    if path.name == "AppString.swift":
        continue
    for token in swift_tokens(text):
        if token.string and re.search(r"[가-힣]", token.value):
            relative = str(path.relative_to(app))
            line = text[text.rfind("\n", 0, token.start)+1:text.find("\n", token.end)]
            assert relative in expected_search_and_logs and "l10n-ignore:" in line, (relative, token.value)
            seen[relative] = seen.get(relative, 0) + 1
    for name in re.findall(r"\bAppString\.(\w+)", text):
        assert name in members, (path, name)
        typed_references += 1
    assert not re.search(r'FrameLocalization\.(?:text|format|catalogText)\(\s*"', text), path
    # No stable app key may be passed straight through as a literal UI string.
    assert not re.search(r'\b(?:Text|Button|Label)\(\s*(?:verbatim:\s*)?AppString\.\w+\.rawValue\s*[,)]', text), path
    for body in re.findall(r"var titleKey: AppString \{(.*?)\n\s*\}\n\s*\}", text, re.S):
        for name in re.findall(r"return \.(\w+)", body):
            assert name in members, (path, name)
assert seen == expected_search_and_logs, seen

def check(path, markers):
    text = (app / path).read_text()
    for marker in markers:
        assert marker in text, (path, marker)

check("Models/EditClip.swift", [
    "enum AdvancedTimeAction: String, Codable, Identifiable, CaseIterable",
    "case curve, reverse, freeze",
    "var derivedEditType: AdvancedTimeAction?",
    "AdvancedTimeAction(rawValue: value)",
    "set { derivedEditLabel = newValue?.rawValue }",
])
check("Views/EditorVideoEditing.swift", [
    "mainClipAction(.speedCurve,", "selectedVideoTargets.contains { $0.derivedEditType == .curve }",
    "selectedVideoTargets.contains { $0.derivedEditType == .reverse }", "selectedVideoTargets.contains { $0.derivedEditType == .freeze }",
    "func mainClipAction(_ title: AppString",
])
check("Views/EditorView.swift", [
    "@State var activeTool: EditorPrimaryTool = .trim",
    *[f"@State var {name}: EditorPanelTab" for name in (
        "textTab", "stickerTab", "animationTab", "motionTab", "transitionTab",
        "canvasTab", "canvasBackgroundTab", "colorTab", "textColorTarget", "stickerColorTarget")],
])
check("Models/AudioCue.swift", ["originalLabelPrefix = \"original_audio:\"", "originalLabel(index: Int)", "detachedStorageSuffix", "AppString.originalVideoAudio.legacyKey"])
check("Models/AudioCatalog.swift", ["legacySoundIDs", "map(canonicalID)", 'id: "sfx-\\(index)"'])
check("Models/EditorHistory.swift", ["enum EffectVerb: Equatable", "enum Operation", "scope == .clipAnimation"])
tests = (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()
for test in ["testTypedLocalizationRoundTripsLegacyAndNewIDs",
             "testTypedAudioAndAnimationPreferencesPreserveLegacyIDs"]:
    assert "func " + test in tests
print(f"QA-45 typed localization: {files} Swift files / {lines} lines, {typed_references} named references, "
      f"{len(members)} stable keys; {sum(seen.values())} explicit search/log literals, legacy ID and route checks passed.")
