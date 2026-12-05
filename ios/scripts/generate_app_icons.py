#!/usr/bin/env python3
"""공통 SVG 원본으로 Apple/Android 출시 아이콘을 생성합니다 (표준 라이브러리만 사용)."""
import argparse
import json
import math
from pathlib import Path
import struct
import xml.etree.ElementTree as ET
import zlib

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "branding/frame-app-icon.svg"
CATALOG = ROOT / "ios/VideoEditApp/Assets.xcassets"
ANDROID = ROOT / "android/app/src/main/res"
NS = "http://www.w3.org/2000/svg"
MAC_SIZES = (16, 32, 128, 256, 512)
SUPERSAMPLE = 4


def design():
    svg = ET.parse(SOURCE).getroot()
    assert svg.get("viewBox") == "0 0 1024 1024"
    background = svg.find(f"{{{NS}}}rect")
    assert background.get("width") == background.get("height") == "1024"
    assert background.get("fill") == "#000000"
    shapes = []
    for polygon in svg.findall(f"{{{NS}}}polygon"):
        points = [tuple(map(int, pair.split(","))) for pair in polygon.get("points").split()]
        color = polygon.get("fill")
        assert len(points) >= 3 and all(0 < x < 1024 and 0 < y < 1024 for x, y in points)
        shapes.append((color, points))
    assert len(shapes) == 5
    return background.get("fill"), shapes


def rgb(color):
    return bytes.fromhex(color[1:])


def raster(size, background, shapes):
    """폴리곤을 서브픽셀 면적 샘플링하여 불투명 RGB로 렌더링."""
    pixels = bytearray(rgb(background) * size * size)
    ss = SUPERSAMPLE
    scale = size * ss / 1024
    for color, points in shapes:
        coords = [(x * scale, y * scale) for x, y in points]
        edges = list(zip(coords, coords[1:] + coords[:1]))
        cr, cg, cb = rgb(color)
        first_y = int(min(y for _, y in coords) // ss)
        last_y = min(size, math.ceil(max(y for _, y in coords) / ss))
        for y in range(first_y, last_y):
            spans = []
            for sample in range(ss):
                sy = y * ss + sample + 0.5
                crossings = sorted(
                    ax + (sy - ay) * (bx - ax) / (by - ay)
                    for (ax, ay), (bx, by) in edges
                    if min(ay, by) <= sy < max(ay, by)
                )
                for left, right in zip(crossings[::2], crossings[1::2]):
                    lo = max(0, math.ceil(left - 0.5))
                    hi = min(size * ss, math.ceil(right - 0.5))
                    if lo < hi:
                        spans.append((lo, hi))
            if not spans:
                continue
            min_x = min(a for a, _ in spans) // ss
            max_x = (max(b for _, b in spans) + ss - 1) // ss
            for x in range(min_x, max_x):
                area = sum(max(0, min(b, (x + 1) * ss) - max(a, x * ss)) for a, b in spans)
                if area:
                    i = 3 * (y * size + x)
                    pixels[i:i+3] = bytes((v * area + ss * ss // 2) // (ss * ss) for v in (cr, cg, cb))
    return bytes(pixels)


def png(size, pixels):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    stride = size * 3
    scanlines = b"".join(b"\0" + pixels[y * stride:(y + 1) * stride] for y in range(size))
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"sRGB", b"\0")
            + chunk(b"IDAT", zlib.compress(scanlines, 9))
            + chunk(b"IEND", b""))


def pixels_from_png(data):
    """생성 PNG의 RGB/무알파/CRC/필터 0 계약을 확인."""
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    i, parts, size = 8, [], None
    while i < len(data):
        length = struct.unpack_from(">I", data, i)[0]
        kind = data[i+4:i+8]
        value = data[i+8:i+8+length]
        assert zlib.crc32(kind + value) == struct.unpack_from(">I", data, i+8+length)[0]
        i += length + 12
        if kind == b"IHDR":
            w, h, depth, mode, compression, filt, interlace = struct.unpack(">IIBBBBB", value)
            assert w == h and (depth, mode, compression, filt, interlace) == (8, 2, 0, 0, 0)
            size = w
        elif kind == b"IDAT":
            parts.append(value)
        elif kind == b"IEND":
            assert i == len(data)
            break
    assert size and parts
    decoded = zlib.decompress(b"".join(parts))
    stride = 1 + 3 * size
    assert len(decoded) == size * stride and all(decoded[p] == 0 for p in range(0, len(decoded), stride))
    return size, b"".join(decoded[p+1:p+stride] for p in range(0, len(decoded), stride))


def path_data(points):
    return "M" + " L".join(f"{x},{y}" for x, y in points) + " Z"


def android_vector(background, shapes, adaptive):
    viewport = 1536 if adaptive else 1024
    text = [
        '<?xml version="1.0" encoding="utf-8"?>',
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"',
        f'    android:width="{108 if adaptive else 48}dp" android:height="{108 if adaptive else 48}dp"',
        f'    android:viewportWidth="{viewport}" android:viewportHeight="{viewport}">',
    ]
    if adaptive:
        # 108dp 레이어 중 중앙 72dp에 SVG 원본을 대응시켜 홈 화면 마스크 안전 영역 보존.
        text.append('    <group android:translateX="256" android:translateY="256">')
    else:
        text.append(f'    <path android:fillColor="{background}" android:pathData="M0,0 L1024,0 L1024,1024 L0,1024 Z"/>')
    indent = "        " if adaptive else "    "
    for color, points in shapes:
        text.append(f'{indent}<path android:fillColor="{color}" android:pathData="{path_data(points)}"/>')
    if adaptive:
        text.append("    </group>")
    text.append("</vector>")
    return ("\n".join(text) + "\n").encode()


def outputs():
    background, shapes = design()
    images = []
    ios_set = CATALOG / "AppIcon.appiconset"
    info = {"author": "xcode", "version": 1}
    yield CATALOG / "Contents.json", (json.dumps({"info": info}, indent=2) + "\n").encode()
    # iOS/iPadOS 17+는 1024px 단일 아이콘에서 필요한 크기를 생성.
    images.append({"filename": "AppIcon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"})
    for size in MAC_SIZES:
        for scale in (1, 2):
            images.append({"filename": f"AppIcon-{size * scale}.png", "idiom": "mac", "size": f"{size}x{size}", "scale": f"{scale}x"})
    yield ios_set / "Contents.json", (json.dumps({"images": images, "info": info}, indent=2) + "\n").encode()
    for size in sorted({1024, *(s * scale for s in MAC_SIZES for scale in (1, 2))}):
        yield ios_set / f"AppIcon-{size}.png", png(size, raster(size, background, shapes))
    yield ANDROID / "drawable/ic_launcher_foreground.xml", android_vector(background, shapes, True)
    yield ANDROID / "mipmap-anydpi/ic_launcher.xml", android_vector(background, shapes, False)
    yield ANDROID / "mipmap-anydpi-v26/ic_launcher.xml", b"""<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/frame_icon_background"/>
    <foreground android:drawable="@drawable/ic_launcher_foreground"/>
</adaptive-icon>
"""
    yield ANDROID / "values/icon_colors.xml", b"""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="frame_icon_background">#000000</color>
</resources>
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    for path, expected in outputs():
        if args.check:
            actual = path.read_bytes()
            if path.suffix == ".png":
                assert pixels_from_png(actual) == pixels_from_png(expected), path
            else:
                assert actual == expected, path
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(expected)
    print("FRAME app icon assets " + ("verified" if args.check else "generated"))


if __name__ == "__main__":
    main()
