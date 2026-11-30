#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""FRAME iOS 템플릿 설정, 프로젝트 생성 및 편집 도구 복귀 개선.
기준: 026c894 (unify apply-to-all controls across editing tools).
프로젝트 루트에서 python3 patch_frame_templates_and_navigation.py 실행.
--check: 파일 변경 없이 검사 / --reverse: 이 패치만 롤백.
"""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import zlib

SHA256 = '339eaca974d439597714eeb1b273acd570e0565b8f7e3302d9234898d45f1888'
DATA = (
    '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'
    '+P8DYLdlPA=='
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
    parser = argparse.ArgumentParser(description="FRAME 템플릿 및 편집 화면 이동 개선")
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
        print("FRAME 템플릿 및 편집 화면 이동 개선 패치만 롤백했습니다.")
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
    print("FRAME 템플릿 및 편집 화면 이동 개선 완료. Xcode에서 다시 빌드하세요.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
