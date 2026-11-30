#!/usr/bin/env python3
"""iOS 메인 영상 클립 편집 UI 개선 및 속도 편집 확정 적용 패치.

기준 커밋: bb512b5 (feat: add original audio reconnection and improve linked clip UI)
사용: python3 patch_main_clip_editor.py
검사: python3 patch_main_clip_editor.py --check
롤백: python3 patch_main_clip_editor.py --reverse
기존 파일과 충돌하면 패치를 적용하지 않습니다.
"""
import argparse
import base64
import subprocess
import sys
import zlib
from pathlib import Path

PATCH = zlib.decompress(base64.b64decode(
    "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"
))

def git(root, *args, patch=False):
    return subprocess.run(["git", "-C", str(root), *args],
                          input=PATCH if patch else None, capture_output=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", default=".")
    parser.add_argument("--check", action="store_true", help="충돌 검사만 수행")
    parser.add_argument("--reverse", action="store_true", help="이 패치만 롤백")
    args = parser.parse_args()
    result = git(Path(args.project_root).resolve(), "rev-parse", "--show-toplevel")
    if result.returncode:
        sys.exit("Git 프로젝트 폴더에서 실행해 주세요.")
    root = Path(result.stdout.decode().strip())
    direction = ["--reverse"] if args.reverse else []
    opposite = [] if args.reverse else ["--reverse"]
    check = git(root, "apply", "--check", *direction, "-", patch=True)
    if check.returncode:
        if git(root, "apply", "--check", *opposite, "-", patch=True).returncode == 0:
            print("이미 롤백되었습니다." if args.reverse else "이미 적용되었습니다.")
            return
        sys.exit("패치 충돌: 기존 파일은 수정하지 않았습니다.\n" +
                 check.stderr.decode(errors="replace"))
    if args.check:
        print("검사 성공: 적용 가능합니다. 기존 파일은 수정하지 않았습니다.")
        return
    result = git(root, "apply", *direction, "-", patch=True)
    if result.returncode:
        sys.exit(result.stderr.decode(errors="replace"))
    print("롤백 완료." if args.reverse else "영상 클립 편집 UI 및 속도 편집 패치 적용 완료 (iOS).")

if __name__ == "__main__":
    main()
