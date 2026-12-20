#!/usr/bin/env python3
"""Camcorder VHS: catalog, shared renderer, persisted draft controls and 7 locales."""
from pathlib import Path
import json
import re

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
def read(name):
    return (app / name).read_text()

catalog = read("Models/VideoEffectModels.swift")
draft = read("Models/VideoEffectDraft.swift")
clip = read("Models/EditClip.swift")
renderer = read("Media/VideoEffectRenderer.swift")
pipeline = read("Media/FrameRenderPipeline.swift")
sample = read("Media/VideoEffectSampleCache.swift")
ui = read("Views/EditorEffects.swift")
ids = re.findall(r'Entry\(id: "([^"]+)"', catalog)
assert len(ids) == len(set(ids)) == 121
assert {"camcorder_vhs", "vhs", "retro", "rgb_split", "viewfinder"} <= set(ids)
assert 'case "camcorder_vhs": return camcorderVHS(camcorder ?? .sample)' in renderer
for token in ("channelSplit(shift)", "CIRandomGenerator", "CITextImageGenerator",
              "settings.showFrame", "settings.showREC", "settings.stampLines",
              "unit(time * 1.0) < 0.65", "settings.noiseAmount"):
    assert token in renderer, token
assert "Date()" not in renderer
assert "camcorder: activeEffect.camcorder" in pipeline
assert "camcorder: style.camcorder" in pipeline
assert "VideoEffectRenderer.apply(kind" in sample
assert "var camcorder: CamcorderVHSSettings? = nil" in catalog and "var camcorder: CamcorderVHSSettings? = nil" in clip
for token in ("setCamcorder", "style.camcorder = effects.first?", "primary.kind != \"camcorder_vhs\"",
              "$0.camcorder == copy.camcorder"):
    assert token in draft, token
for token in ("camcorderSettings(effect)", "DatePicker(", "camcorderBinding", "scheduleEffectPreview()",
              "showREC", "showDate", "showTime", "showFrame", "noise"):
    assert token in ui, token
keys = ("camcorder_vhs", "camcorder_vhs_detail", "camcorder_show_date", "camcorder_show_time",
        "camcorder_timestamp", "camcorder_noise")
manifest = json.loads(read("LocalizationKeys.json"))
for key in keys:
    assert manifest["ui." + key]["key"] == "ui." + key
    for locale in ("ko", "en", "ja", "de", "es", "fr", "zh-Hans"):
        assert read(locale + ".lproj/Localizable.strings").count('"ui.' + key + '" = ') == 1
tests = (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()
workflow = (ios.parent / ".github/workflows/apple-localization.yml").read_text()
for name in ("testCamcorderVHSSettingsRoundTripAndDraftIsolation", "testCamcorderVHSOverlayControlsAndIntensity"):
    assert "func " + name in tests and name in workflow
print("Camcorder VHS: catalog, renderer, persistent controls, seven locales, SDK registration: OK; Apple SDK/device separate.")
