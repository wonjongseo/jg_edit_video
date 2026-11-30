#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""FRAME iOS 공통 목록 탐색 상태 유지 및 편집 메뉴 개선.
기준: 438cbe7 (add template settings and improve editor navigation).
프로젝트 루트에서 python3 patch_frame_editor_browse_state.py 실행.
--check: 파일 변경 없이 검사 / --reverse: 이 패치만 롤백.
"""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import zlib

SHA256 = '49156f448f667befe536f03501fc3d43b3060ba712f9866cd0fbdbe59a860656'
DATA = (
    'eNrtvW1zHMeRIPydv6I1q3PMBAbNeQMwGJmCQVKUGJYsBklrLx6K4WjMNIheDqbh6Rm+WEYEJUF6aJE+UWvCgiSAC91SFuWjbyER'
    'kqhbej/sj7m4wDT+w5OZVdVd3V39NgDkfe4OIXFmuus1KysrMytfOtbiojY5ecUaaMbx+Zdf+sXFC/pyR1vwvx+zeh3zhjZdn1qY'
    'qrV1vd7o1Mx2R6tWKtONxrHJyUm55rGJiYlA7Z/9TJucLte1ielyta797GfHtEntwnVrcXD85/aga/WOn4IK7p2t0ZM198G90Qf3'
    'NXfjbfePu2XN/edn7trW3pNn2ujxU3dtE9/tr2/uffsXeD36fFNzH3zkrn0Nj0Z3HurYrnvnobu9qe19+3h/Y01z3317/91N95Nb'
    '2uhfnvJn++t/Gf35K3drjbdJb5/s7j3Zdj++B7+x7ui7NanN/ft3Rw/+2/6Hz7T5c2ep+NYzd2t39PTu6J8ej/702N3a0Nwvb7mf'
    '3dPcz3f2vt7VRjsf8kLu2rb7wcPRF8+0/U/W3a2notmJYxN/93famfPzr72k7T35dv/9b7X9//LU/fIj7Zf/GV9Cr+/ec9/9HZ9C'
    'EYY8+nyLelq/7W6vu9tvQ2t8MtrZ02Vtb+cWQOS4u/aUAPPBw/23H48+fwhA/GF3/727MD8YKhT75hY0y6C7tr3/7hZ09JcSAfb+'
    'GtR0t7f2P3gqBgOtue9taKMPP4Futb2nO+4fv+VT0NiQYNGOszYRnqMvv4AHOAABxQ3oWIPyoy+eBnoAYNNKA4i2xUIhmEZrG9jN'
    'l7dgoh9ACQatSSwBg0EAu9u3AZj3R1/tupvPaK6wFh9+sr8O/azf1fbfeQjLOfrD5ujLu9Dxf+NtwHDfc+9scrjxEeOqfboD/R13'
    'd2/DBzSruZ+IsXmgwjWXoYjjZFWj4+Qj29rV3HceIw58eQt/A17BPEd3Ho/ubWDbox9u+2ukuZtr7g8bOJfRl7exxpcwNljkd98W'
    'rxAyv//vOJY/hDqFfv4CKD+6t+ljgxj9n2B1P1tjKIMYLXf05Nu972956Dipjf7xITwHLAI40Mp8+TauDJsPIMv3j9z37xKebMA2'
    'fawBxBAn9j+8BxXg/Te7OBmc2pNbe9/8lfB9e531LzfFe8YZYU9PnvJVFGjl/ul3sE64kff/+DsBrT+/N9r+gS/L6Lvb++tr7qf3'
    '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'
    '0GADlQDcJq9R1kQTpWP/H5Dxo7s='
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
    parser = argparse.ArgumentParser(description="FRAME 편집 메뉴 탐색 상태 및 복귀 경로 개선")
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
        print("FRAME 편집 메뉴 탐색 상태 및 복귀 경로 개선 패치만 롤백했습니다.")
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
    print("FRAME 편집 메뉴 탐색 상태 및 복귀 경로 개선 완료. Xcode에서 다시 빌드하세요.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
