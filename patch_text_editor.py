#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Video Editor iOS 타임라인 스크럽 미리보기 최적화.
기준: 89f4e77 (Full/Lite 빌드 설정).
프로젝트 루트에서 python3 patch_smooth_timeline_scrubbing.py 실행.
--check: 파일 변경 없이 검사 / --reverse: 이 패치만 롤백.
"""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import zlib

SHA256 = '59b64b4967b6b675d3f232555407f91329684604de9794ca6021ab0483ecbace'
DATA = (
    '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'
)

def git(root, *args, data=None):
    return subprocess.run(["git", "-C", str(root), *args], input=data,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)

def fail(message, result=None):
    print(message, file=sys.stderr)
    if result is not None:
        print(result.stderr.decode(errors="replace"), file=sys.stderr)
    return 1

def main():
    parser = argparse.ArgumentParser(description="타임라인 스크럽 미리보기 최적화")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--reverse", action="store_true")
    parser.add_argument("--root", default=".", help="프로젝트 루트")
    args = parser.parse_args()
    try:
        found = git(Path(args.root).expanduser().resolve(), "rev-parse", "--show-toplevel")
    except OSError as ex:
        return fail("Git 프로젝트를 열 수 없습니다: " + str(ex))
    if found.returncode:
        return fail("Git 프로젝트 루트에서 실행해 주세요.", found)
    root = Path(found.stdout.decode().strip())
    if not (root / "ios/VideoEditApp/Views/EditorView.swift").is_file():
        return fail("JG Video Editor iOS 프로젝트가 아닙니다.")
    patch = zlib.decompress(base64.b64decode(DATA))
    if hashlib.sha256(patch).hexdigest() != SHA256:
        return fail("패치 데이터가 손상되었습니다. 다시 다운로드해 주세요.")
    reverse = git(root, "apply", "--reverse", "--check", data=patch)
    if args.reverse:
        if reverse.returncode:
            return fail("롤백할 수 없습니다. 파일을 수정하지 않았습니다.", reverse)
        result = git(root, "apply", "--reverse", data=patch)
        if result.returncode:
            return fail("롤백 실패", result)
        print("타임라인 스크럽 미리보기 패치만 롤백했습니다.")
        return 0
    if not reverse.returncode:
        print("이미 패치가 적용되어 있습니다. 파일을 변경하지 않았습니다.")
        return 0
    check = git(root, "apply", "--check", data=patch)
    if check.returncode:
        return fail("패치를 적용할 수 없습니다. 파일을 수정하지 않았습니다.", check)
    if args.check:
        print("적용 가능: 파일을 수정하지 않았습니다.")
        return 0
    result = git(root, "apply", data=patch)
    if result.returncode:
        return fail("패치 적용 실패", result)
    print("타임라인 스크럽 미리보기 최적화 완료. Xcode에서 다시 빌드하세요.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
