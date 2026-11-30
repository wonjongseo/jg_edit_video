#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""FRAME iOS 영상 효과 및 실행 취소·다시 실행 스낵바.
기준: 438cbe7 (add template settings and improve editor navigation).
프로젝트 루트에서 python3 patch_frame_editor_snackbar.py 실행.
--check: 파일 변경 없이 검사 / --reverse: 이 패치만 롤백.
"""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import zlib

SHA256 = '1f9f062837f97c6735f4364f867ee847d37d21a40fcc25caf36a690200d7f99f'
DATA = (
    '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'
    'VCeafSVUKFZi7MSI1X3/A3XtZnY='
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
    parser = argparse.ArgumentParser(description="FRAME 작업별 스낵바 알림 개선")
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
        print("FRAME 작업별 스낵바 알림 개선 패치만 롤백했습니다.")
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
    print("FRAME 작업별 스낵바 알림 개선 완료. Xcode에서 다시 빌드하세요.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
