#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Video Editor iOS 편집 헤더 체크/X 아이콘 통일.
기준: f95c2f3 (스티커/GIF 확장).
프로젝트 루트에서 python3 patch_editor_confirmation_icons.py 실행.
--check: 파일 변경 없이 검사 / --reverse: 이 패치만 롤백.
"""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import zlib

SHA256 = '467379848e9dfe5a4d9c74324d3792240a7e0c1876c624867cd3eae8536a1e57'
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
    parser = argparse.ArgumentParser(description="편집 헤더 체크/X 아이콘 통일")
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
    if not (root / "ios/VideoEditApp/Views/Theme.swift").is_file():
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
        print("편집 헤더 아이콘 패치만 롤백했습니다.")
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
    print("편집 헤더 체크/X 아이콘 통일 완료. Xcode에서 다시 빌드하세요.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
