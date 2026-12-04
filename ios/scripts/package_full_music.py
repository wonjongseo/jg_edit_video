#!/usr/bin/env python3
"""Full 빌드에 선택된 원본 BGM과 해당 카탈로그만 포함합니다."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil


def selected_catalog(source, selection):
    """원본 순서/ID/메타데이터 유지. 빈 목록도 유효합니다."""
    document = json.loads((source / "catalog.json").read_text(encoding="utf-8"))
    by_name = {}
    for track in document["tracks"]:
        path = Path(track["file"])
        if path.parent != Path("full_m4a") or path.suffix != ".m4a" or path.name in by_name:
            raise ValueError(f"원본 BGM 파일 경로/중복 오류: {path}")
        by_name[path.name] = track
    enabled = set()
    for number, raw in enumerate(selection.read_text(encoding="utf-8-sig").splitlines(), 1):
        name = raw.strip()
        if not name or name.startswith("#"):
            continue
        if name not in by_name:
            raise ValueError(f"{selection}:{number}: 등록되지 않은 BGM 파일명: {name}")
        if name in enabled:
            raise ValueError(f"{selection}:{number}: BGM 중복 선택: {name}")
        enabled.add(name)
    return {**document, "tracks": [track for name, track in by_name.items() if name in enabled]}


def remove_output(path):
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.exists():
        shutil.rmtree(path)


def stage(source, selection, destination, mode):
    # 소스와 설정 파일에는 절대 쓰지 않습니다. 빌드 산출물 폴더만 정리합니다.
    source, selection = source.resolve(), selection.resolve()
    resolved = destination.resolve()
    if (destination.name != "BuiltInMusic" or resolved == source or source in resolved.parents
            or resolved in source.parents or source.parent in resolved.parents or selection == resolved or resolved in selection.parents
            or destination.is_symlink()):
        raise ValueError("BGM 빌드 출력 경로가 안전하지 않습니다.")
    if mode == "lite":
        remove_output(destination)
        print("Lite: Full BGM 제외 (ResourcesLite의 대표 5곡 유지)")
        return
    if mode != "full":
        raise ValueError(f"지원하지 않는 빌드 모드: {mode}")
    document = selected_catalog(source, selection)
    tracks = document["tracks"]
    # 잘못된 선택 또는 원본 훼손 발견 시 기존 산출물을 변경하기 전에 실패합니다.
    for track in tracks:
        data = (source / track["file"]).read_bytes()
        if len(data) != track["bytes"] or hashlib.sha256(data).hexdigest() != track["sha256"]:
            raise ValueError(f"원본 BGM 바이트 불일치: {track['file']}")
    audio = destination / "full_m4a"
    catalog = destination / "catalog.json"
    if audio.is_symlink() or catalog.is_symlink():
        raise ValueError("BGM 출력에 심볼릭 링크가 있습니다.")
    audio.mkdir(parents=True, exist_ok=True)
    expected = {Path(track["file"]).name for track in tracks}
    # 증분 빌드에서도 이전에 포함했던 비선택 음원을 실제로 제거합니다.
    for path in destination.iterdir():
        if path.name not in {"full_m4a", "catalog.json"}:
            remove_output(path)
    for path in audio.iterdir():
        if path.name not in expected:
            remove_output(path)
    for track in tracks:
        path = destination / track["file"]
        if path.is_symlink():
            path.unlink()
        if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != track["sha256"]:
            shutil.copyfile(source / track["file"], path)
    # 카탈로그와 물리 파일 목록을 동일하게 유지하고, 변동 없는 파일은 다시 쓰지 않습니다.
    manifest = (json.dumps(document, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    if not catalog.is_file() or catalog.read_bytes() != manifest:
        catalog.write_bytes(manifest)
    total = sum(track["bytes"] for track in tracks)
    print(f"Full: 선택 BGM {len(tracks)}곡 / {total / 1024**2:.2f} MiB")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--selection", type=Path, required=True)
    parser.add_argument("--destination", type=Path, required=True)
    parser.add_argument("--mode", choices=("full", "lite"), required=True)
    args = parser.parse_args()
    try:
        stage(args.source, args.selection, args.destination, args.mode)
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit(f"error: BGM 빌드 리소스 준비 실패: {error}")


if __name__ == "__main__":
    main()
