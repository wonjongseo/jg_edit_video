#!/usr/bin/env python3
"""iOS 영상 클립 속도 슬라이더 및 하위 편집 메뉴 복귀 수정.

기준 커밋: cf4026e (feat: redesign video clip editing UI and speed controls)
사용: python3 patch_main_clip_speed_navigation_fix.py
검사: python3 patch_main_clip_speed_navigation_fix.py --check
롤백: python3 patch_main_clip_speed_navigation_fix.py --reverse
충돌 시 기존 파일을 수정하지 않습니다.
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
    print("롤백 완료." if args.reverse else "영상 속도 슬라이더 및 하위 메뉴 복귀 수정 완료 (iOS).")

if __name__ == "__main__":
    main()
