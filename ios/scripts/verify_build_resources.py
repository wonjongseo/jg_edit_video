#!/usr/bin/env python3
"""소스의 Lite 원본 ID 및 선택된 .app의 실제 리소스를 검사합니다."""
import argparse
from collections import Counter
import hashlib
import json
import plistlib
import re
from pathlib import Path

from package_full_music import selected_catalog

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

def verify_music(folder, expected):
    document = catalog(folder, "catalog.json")
    require(document == expected, f"음악 카탈로그 불일치: {folder}")
    require(document["schema_version"] == 1 and document["pack_id"] == "frame_original_bgm_v1", "음악 팩 형식 오류")
    tracks = document["tracks"]
    require(len({row["id"] for row in tracks}) == len(tracks), "음악 ID 중복")
    require(len({row["file"] for row in tracks}) == len(tracks), "음악 파일명 중복")
    require({str(p.relative_to(folder)) for p in folder.rglob("*.m4a")} == {row["file"] for row in tracks},
            f"음악 파일 누락/추가: {folder}")
    total = 0
    for track in tracks:
        relative = Path(track["file"])
        require(relative.parent == Path("full_m4a") and relative.name.startswith("frame_bgm_"), "음악 파일 경로 오류")
        require(track["id"].startswith("frame_original_bgm_v1_") and track["type"] == "music", "음악 ID/형식 오류")
        require(track["bpm"] > 0 and track["duration_seconds"] > 0, "음악 길이/BPM 오류")
        require(all(set(track[field]) == {"ko", "ja", "en", "zh-Hans", "es", "fr", "de"} and
                    all(isinstance(value, str) and value.strip() for value in track[field].values())
                    for field in ("title", "category")),
                "음악 제목/카테고리 번역 누락")
        data = (folder / relative).read_bytes()
        require(len(data) == track["bytes"] and hashlib.sha256(data).hexdigest() == track["sha256"],
                f"음악 원본 바이트 불일치: {relative}")
        total += len(data)
    return total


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
    full_music = catalog(source / "BuiltInMusic", "catalog.json")
    lite_music = catalog(lite / "BuiltInMusic", "catalog.json")
    selected_music = selected_catalog(source / "BuiltInMusic", source.parent / "FullMusicSelection.txt")
    full_tracks = full_music["tracks"]
    counts = Counter(t["category_id"] for t in full_tracks)
    require(len(full_tracks) == 100 and len(counts) == 20 and set(counts.values()) == {5},
            "Full 음악은 20개 카테고리 각 5곡")
    edition = full_music.get("edition")
    require(edition in {"original_100", "original_studio_100"}, "알 수 없는 BGM 에디션")
    numbers = range(101, 201) if edition == "original_studio_100" else range(1, 101)
    require([t["id"] for t in full_tracks] == [f"frame_original_bgm_v1_{n:02}" for n in numbers],
            "100곡 원본 ID 또는 정렬 순서 변경")
    require(all(len({json.dumps(t["category"], sort_keys=True) for t in full_tracks if t["category_id"] == key}) == 1
                for key in counts), "동일 분류의 언어별 표시 이름 불일치")
    require(len(lite_music["tracks"]) == 5 and len({t["category_id"] for t in lite_music["tracks"]}) == 5,
            "Lite 음악은 대표 5곡")
    require(all(t in full_music["tracks"] for t in lite_music["tracks"]), "Lite 음악은 Full과 동일한 원본 ID/메타데이터")
    lite_numbers = ("101", "106", "116", "126", "136") if edition == "original_studio_100" else ("01", "05", "07", "11", "15")
    require({t["id"] for t in lite_music["tracks"]} == {"frame_original_bgm_v1_" + n for n in lite_numbers},
            "Lite 선별 음악 변경")
    full_music_bytes = verify_music(source / "BuiltInMusic", full_music)
    lite_music_bytes = verify_music(lite / "BuiltInMusic", lite_music)
    pbx = (source.parent / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
    require("/* BuiltInMusic in Resources */" not in pbx and
            "/* BuiltInMusic */ = {isa = PBXFileReference; lastKnownFileType = folder;" in pbx,
            "Full BGM 원본 폴더는 프로젝트에만 등록하고 자동 전체 복사하지 않아야 합니다.")
    # Xcode object ID는 고정 사양이 아닙니다. 실제 정의 및 연결을 검사하고 중복 ID 회귀를 차단합니다.
    definitions = re.findall(r"(?m)^\t\t([0-9A-Fa-f]{24})\s*(?:/\*[^\n]*?\*/\s*)?=\s*\{", pbx)
    require(len(definitions) == len(set(definitions)), "Xcode 프로젝트 객체 ID 중복")
    phases = re.findall(r"(?m)^\s*([0-9A-Fa-f]{24})\s*/\* Package Selected Full BGM \*/\s*=\s*\{\s*isa = PBXShellScriptBuildPhase;", pbx)
    require(len(phases) == 1, "선택 BGM 빌드 단계 정의 오류")
    require(re.search(r"/\* Resources \*/,\s+" + re.escape(phases[0]) + r"\s*/\* Package Selected Full BGM \*/,", pbx) and
            "$(SRCROOT)/FullMusicSelection.txt" in pbx and
            "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/BuiltInMusic" in pbx and
            "package_full_music.py" in pbx and
            pbx.count("FRAME_BGM_MODE = full;") == 2 and pbx.count("FRAME_BGM_MODE = lite;") == 4,
            "선택 BGM 리소스 빌드 단계/모드 등록 오류")
    require(pbx.count('EXCLUDED_SOURCE_FILE_NAMES = ("$(inherited)", StickerPack.json, BuiltInGIFs, BuiltInMusic, BuiltInSounds, );') == 4,
            "Lite 4개 빌드의 Full 음악·효과음 제외 누락")
    require(pbx.count('EXCLUDED_SOURCE_FILE_NAMES = ("$(inherited)", ResourcesLite, );') == 2,
            "Full 2개 빌드의 Lite 제외 누락")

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
    print(f"Full 원본: BGM {len(full_music['tracks'])}곡 {full_music_bytes / 1024**2:.2f} MiB / Lite: BGM {len(lite_music['tracks'])}곡 {lite_music_bytes / 1024**2:.2f} MiB")
    print(f"Full 선택: BGM {len(selected_music['tracks'])}곡 {sum(t['bytes'] for t in selected_music['tracks']) / 1024**2:.2f} MiB")

    if args.app:
        require(args.mode is not None, "--app과 --mode를 함께 지정하세요.")
        bundle = args.app
        # Catalyst의 리소스 위치도 동일한 검사 대상으로 처리합니다.
        if (bundle / "Contents/Info.plist").is_file():
            info_path = bundle / "Contents/Info.plist"
            bundle = bundle / "Contents/Resources"
        else:
            info_path = bundle / "Info.plist"
        with info_path.open("rb") as handle:
            info = plistlib.load(handle)
        is_lite = args.mode == "lite"
        expected_stickers = lite_stickers if is_lite else full_stickers
        expected_gifs = lite_gifs if is_lite else full_gifs
        resource_root = bundle / "ResourcesLite" if is_lite else bundle
        require(info["CFBundleIdentifier"].endswith(".lite") == is_lite, "앱 Bundle ID 모드 불일치")
        if is_lite:
            require(not (bundle / "StickerPack.json").exists() and not (bundle / "BuiltInGIFs").exists() and not (bundle / "BuiltInMusic").exists() and not (bundle / "BuiltInSounds").exists(),
                    "Lite 앱에 Full 리소스가 들어 있습니다.")
        else:
            require(not (bundle / "ResourcesLite").exists(), "Full 앱에 Lite 리소스가 들어 있습니다.")
        require(catalog(resource_root, "StickerPack.json") == expected_stickers, "앱 스티커 카탈로그 불일치")
        verify_gifs(resource_root / "BuiltInGIFs", expected_gifs)
        verify_music(resource_root / "BuiltInMusic", lite_music if is_lite else selected_music)
        expected_sfx_root = (lite if is_lite else source) / "BuiltInSounds"
        actual_sfx_root = resource_root / "BuiltInSounds"
        require((actual_sfx_root / "catalog.json").read_bytes() == (expected_sfx_root / "catalog.json").read_bytes(),
                "앱 효과음 카탈로그 불일치")
        require((actual_sfx_root / "SOURCES.md").read_bytes() == (expected_sfx_root / "SOURCES.md").read_bytes(),
                "앱 효과음 출처 불일치")
        expected_files = {f.name: f for f in (expected_sfx_root / "full_m4a").iterdir()}
        actual_files = {f.name: f for f in (actual_sfx_root / "full_m4a").iterdir()}
        require(expected_files.keys() == actual_files.keys(), "앱 효과음 포함 파일 불일치")
        for name, actual in actual_files.items():
            require(actual.read_bytes() == expected_files[name].read_bytes(), f"앱 효과음 바이트 불일치: {name}")
        print(f"{args.mode.upper()} 앱 번들 검사 통과: {bundle}")
    print("리소스 검사 통과")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit(f"리소스 검사 실패: {error}")
