#!/usr/bin/env python3
"""QA-48: 출시 아이콘 원본, RGB 검정 여백, 마스크 안전 영역 및 타깃 연결 검증."""
import math
import re
import xml.etree.ElementTree as ET

from generate_app_icons import ROOT, CATALOG, ANDROID, MAC_SIZES, design, outputs, pixels_from_png

background, shapes = design()
assert background == "#000000"
assert [color for color, _ in shapes] == ["#FFFFFF"] * 4 + ["#7958E9"]
assert all(math.hypot(x - 512, y - 512) * 72 / 1024 <= 33
           for _, points in shapes for x, y in points), "Android 66dp 마스크 안전 영역"

count = 0
for path, expected in outputs():
    actual = path.read_bytes()
    if path.suffix != ".png":
        assert actual == expected, path
        continue
    size, data = pixels_from_png(actual)
    assert (size, data) == pixels_from_png(expected), path
    assert path.stem == f"AppIcon-{size}", path
    stride = 3 * size
    assert data[:stride] == data[-stride:] == bytes(stride), path
    assert all(data[i:i+3] == data[i+stride-3:i+stride] == b"\0\0\0"
               for i in range(0, len(data), stride)), path
    assert b"\xff\xff\xff" in data and bytes.fromhex("7958E9") in data, path
    count += 1
assert count == len({1024, *(size * scale for size in MAC_SIZES for scale in (1, 2))})
assert {p.name for p in (CATALOG / "AppIcon.appiconset").glob("*.png")} == {
    f"AppIcon-{size}.png" for size in {1024, *(size * scale for size in MAC_SIZES for scale in (1, 2))}
}

pbx = (ROOT / "ios/VideoEditApp.xcodeproj/project.pbxproj").read_text()
ref = re.search(r'([A-F0-9]{24}) /\* Assets\.xcassets \*/ = \{isa = PBXFileReference; lastKnownFileType = folder\.assetcatalog; path = Assets\.xcassets;', pbx)
assert ref, "앱 아이콘 에셋 파일 참조"
build = re.search(r'([A-F0-9]{24}) /\* Assets\.xcassets in Resources \*/ = \{isa = PBXBuildFile; fileRef = ' + ref[1], pbx)
assert build, "앱 아이콘 빌드 파일"
app_group = pbx.split("C00000000000000000000002 /* VideoEditApp */ = {", 1)[1].split("sourceTree =", 1)[0]
assert f"{ref[1]} /* Assets.xcassets */," in app_group
resources = pbx.split("F00000000000000000000002 /* Resources */ = {", 1)[1].split("};", 1)[0]
assert f"{build[1]} /* Assets.xcassets in Resources */," in resources
app_configs = [block for block in re.findall(r'isa = XCBuildConfiguration;\s*buildSettings = \{(.*?)\n\s*\};', pbx, flags=re.S)
               if "INFOPLIST_FILE = VideoEditApp/Info.plist;" in block]
assert len(app_configs) == 5
assert all("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;" in block and "SUPPORTS_MACCATALYST = YES;" in block for block in app_configs)
assert pbx.count("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;") == 5

ns = "{http://schemas.android.com/apk/res/android}"
application = ET.parse(ANDROID.parent / "AndroidManifest.xml").getroot().find("application")
assert application.get(ns + "icon") == application.get(ns + "roundIcon") == "@mipmap/ic_launcher"
adaptive = ET.parse(ANDROID / "mipmap-anydpi-v26/ic_launcher.xml").getroot()
assert adaptive.tag == "adaptive-icon"
assert adaptive.find("background").get(ns + "drawable") == "@color/frame_icon_background"
assert adaptive.find("foreground").get(ns + "drawable") == "@drawable/ic_launcher_foreground"
print(f"QA-48 app icon: {count} RGB sizes, black full bleed, 5 Apple configs, Mac slots, Android adaptive/manifest passed.")
