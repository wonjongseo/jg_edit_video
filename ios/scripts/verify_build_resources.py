#!/usr/bin/env python3
"""소스의 Lite 원본 ID 및 선택된 .app의 실제 리소스를 검사합니다."""
import argparse
import json
import plistlib
from pathlib import Path

source = Path(__file__).resolve().parent.parent / "VideoEditApp"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def catalog(folder, relative):
    with (folder / relative).open(encoding="utf-8") as handle:
        return json.load(handle)


def verify_gifs(folder, expected):
    rows = catalog(folder, "catalog.json")
    require(rows == expected, f"GIF 카탈로그 불일치: {folder}")
    names = {entry["file"] for entry in rows}
    require(len(names) == len(rows), f"GIF 파일명 중복: {folder}")
    require({p.name for p in folder.glob("*.gif")} == names, f"GIF 누락/추가: {folder}")
    return sum((folder / name).stat().st_size for name in names)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, help="빌드된 VideoEditApp.app 경로")
    parser.add_argument("--mode", choices=("lite", "full"), help="--app 사용 시 기대 모드")
    args = parser.parse_args()
    lite = source / "ResourcesLite"
    full_stickers = catalog(source, "StickerPack.json")
    lite_stickers = catalog(lite, "StickerPack.json")
    full_gifs = catalog(source / "BuiltInGIFs", "catalog.json")
    lite_gifs = catalog(lite / "BuiltInGIFs", "catalog.json")

    require(len(lite_stickers) == 10, "Lite 모티프는 10종이어야 합니다.")
    require(len(lite_gifs) == 5, "Lite GIF는 5개이어야 합니다.")
    require(len({m["id"] for m in lite_stickers}) == len(lite_stickers), "Lite 모티프 ID 중복")
    require(all(m in full_stickers for m in lite_stickers), "Lite 모티프가 원본과 다릅니다.")
    require(all(g in full_gifs for g in lite_gifs), "Lite GIF 메타데이터가 원본과 다릅니다.")
    full_bytes = verify_gifs(source / "BuiltInGIFs", full_gifs)
    lite_bytes = verify_gifs(lite / "BuiltInGIFs", lite_gifs)
    for entry in lite_gifs:
        name = entry["file"]
        require((lite / "BuiltInGIFs" / name).read_bytes() == (source / "BuiltInGIFs" / name).read_bytes(),
                f"원본과 다른 GIF: {name}")
    print(f"Full: 모티프 {len(full_stickers)}종, GIF {len(full_gifs)}개, GIF {full_bytes / 1024**2:.2f} MiB")
    print(f"Lite: 모티프 {len(lite_stickers)}종, GIF {len(lite_gifs)}개, GIF {lite_bytes / 1024**2:.2f} MiB")

    if args.app:
        require(args.mode is not None, "--app과 --mode를 함께 지정하세요.")
        bundle = args.app
        with (bundle / "Info.plist").open("rb") as handle:
            info = plistlib.load(handle)
        is_lite = args.mode == "lite"
        expected_stickers = lite_stickers if is_lite else full_stickers
        expected_gifs = lite_gifs if is_lite else full_gifs
        resource_root = bundle / "ResourcesLite" if is_lite else bundle
        require(info["CFBundleIdentifier"].endswith(".lite") == is_lite, "앱 Bundle ID 모드 불일치")
        if is_lite:
            require(not (bundle / "StickerPack.json").exists() and not (bundle / "BuiltInGIFs").exists(),
                    "Lite 앱에 Full 리소스가 들어 있습니다.")
        else:
            require(not (bundle / "ResourcesLite").exists(), "Full 앱에 Lite 리소스가 들어 있습니다.")
        require(catalog(resource_root, "StickerPack.json") == expected_stickers, "앱 스티커 카탈로그 불일치")
        verify_gifs(resource_root / "BuiltInGIFs", expected_gifs)
        print(f"{args.mode.upper()} 앱 번들 검사 통과: {bundle}")
    print("리소스 검사 통과")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit(f"리소스 검사 실패: {error}")
