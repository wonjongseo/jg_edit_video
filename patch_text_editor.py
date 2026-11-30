#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""FRAME iOS 타임라인 화면 전환 버튼, 클립 복제 및 정지 프레임 개선.
기준: 438cbe7 (add template settings and improve editor navigation).
프로젝트 루트에서 python3 patch_frame_timeline_duplicate_freeze.py 실행.
--check: 파일 변경 없이 검사 / --reverse: 이 패치만 롤백.
"""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import zlib

SHA256 = '915a5e91bb8bf10df2709c72e48de01b54c7e90c3d60664c5d1058a8152d0851'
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
    parser = argparse.ArgumentParser(description="FRAME 타임라인 트림 조작·복제·정지 프레임 개선")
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
        return fail("FRAME iOS 프로젝트가 아닙니다.")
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
        print("FRAME 타임라인 트림 조작·복제·정지 프레임 개선 패치만 롤백했습니다.")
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
    print("FRAME 타임라인 트림 조작·복제·정지 프레임 개선 완료. Xcode에서 다시 빌드하세요.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
