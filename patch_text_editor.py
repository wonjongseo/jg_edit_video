#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Video Editor iOS 중복 편집 도구 정리.
기준: 89f4e77 (Full/Lite 빌드 설정).
프로젝트 루트에서 python3 patch_compact_editor_tool_panel.py 실행.
--check: 파일 변경 없이 검사 / --reverse: 이 패치만 롤백.
"""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import zlib

SHA256 = '9099b58f505ede7dbf771e8a2fa55a3d900a30817e103c1acc7f329d2b676f33'
DATA = (
    'eNrNWt1v29YVf/dfcaMVBTmLjJw4jaPUdZ0PoN6S1KiyPu3lirySbkORxL2UHNcVkCAekCZY0wDOkg1O4IekaYsG8Bpny7buZX/K'
    'HorBov+HncsPiZJ4ScmRs/HBFi8vz+fvnHvuuTRprYY0rU49hI9Thx//lJrEuWhSb9l14Yas8ePizmHit87XaM1D1XFnzlDbJNfR'
    'e2apdua0qeunF6rzxpkamiuV3pufn9E0bXyuM7OzsxNw/vBDpM2fXjhTPDmHZoMfp0oIBrnHWoaH+vPLSPxFGzMovlzCOOWeop5F'
    'jNQY4Y1VRtowSVHDSZ0ZNDMrfhw/jg4ePOre/RZ1v9vqfrnnP/za39xG/vOb/s595D/cQ/7tR8h/crt7ZwsdfPXaf34fde9t7r/6'
    'QQz4T+93X75CB/e3/bvbQMd/fgP5D+74d151797u3n2qh0xcRtvYI6iNGeLEIoZHzBWbu/DDYR+3CbPwehmdx3Yb8+h2CdSZjdWp'
    'tzAzETY82iZXHcdCi4uocPC73/t3nh7ceV1AX3wx/FA8ubvr/+NpARGLE7QBdvBazEY2tUD5HuVo1GXOZyCMbiRF4HqNMu4lBRHX'
    'OyWdmoKJE06rBApRx0bvvosUeOqR6x46tihYqWKeIhVc7VOOZIJ/oyZrYH7esQXZFrZ6dlsOmPIyOicIJ4QE9HhGI2mRxEMDgzUS'
    'IhTBVo9u+rduou7Obf/xnv+HvUJ5UOHIRoA6Mkynb+b0d2TOjszTf8ckNdyyvHQqNQwuTDUVGjZVndiEYUtovYptYpURd5pkJD4+'
    'rXjYuKZwFxvUrpdRSU0+FRetoaYjDHyB4VrszuFJ4lq21wV1JZy9YlvUJgFrdUZLzutEQBwc/SgQZHhUXCtNXCcKX+ceaV7BTVJG'
    'HigVYVJZaxAGQxsCjXMCVQlvd9QlvYSWllCBW5BmmN5wGP0cAIQt/WRBHWUlLr0GExQ95Kdw+jlQnztRRGuE1hteGemcNGnVsUxV'
    'hamM1JnTss2Kt24RBXLY1QZpEh0bBrG9FA5XAbvDYeA/+br7bG//9W4BLfVAGGaYAionFFInkG2UNTjSIh4AjBuMukGcLvZxCQQv'
    'JJ5spBsnEL/wr7+i3yoJOmohXbK5LBNxYji2idm6oKnqAi2XaJN6ypzEMYFzhGE5p1VqUW/9Eq4SSyn4mzsHtx5D9n7R/f678oho'
    'g5EUoQ+MkZlMhnPdAERn00Q7OpjOSq0xTajOSv19SACmEpwQhFLV3xIQpfynA8ahRD58VSArE6Y0qX2J2HWvUUbzEgLnWp4nDIZo'
    'b31xia17Tr0OqqqAekuIV84y6SiAB4iJ3GQ0SJs5tm46a7ZITb2Blissz+AtZY2aQtKTC0XUiFBxsiTTO82EI1zDKgtBGRbkyHJv'
    '5OCrn/y/PRKDKfQ7uotNExY1JRFPRUBrylxA5SBXiZkqBnMsK1jlBojyhrPGV2yTGhgoQCUSLNRqlrXj1ZIOJZ48zMmU6j+AwsID'
    'QWD4VB6xGr1OzArEiNKnVg7qmyKKycTKyDyYlxGaxKStphrDI8bE/II6kxIH2lgxoL0B/rW3j33tCHGvjYl5LQfv2ptjXZsM59q0'
    'MK5NB9/aVLE96JcZlHEr6oQruE3rWFhmJs2bSX31KlQh4UrWX8T6Y2q4XV44MVdcOAnb5YX5UvHUiZzt8uj+gY7srlL3Dx8N7R/A'
    'S8NIALDJC94NWSwrvUL45l73m3/G9TDgL/BGELAQEdygnAMMC8AWGQ3H4QEbJcFDTUsrATyqAaewHNCrDoPai5irzIFkI0oi3aPg'
    '/vyaPqBlUo6rFjGV3g7aoi7XKb/YdL31YGPeMqlzrsXXR8CRZ66/b3V/3IQdZra54lkyUzGQCtuQDwNbVUmd2mGj4bJjBjlyEiuN'
    'ZZx8zR497W5twd9UzeLUMYyxBWmy6UMnoov8v2zt794YsYVrtXjfDMvCM9lWmCZeOpOa6eBP3+6//AmUEKWzwFWiZj4vbjcyVsRA'
    'w4u1GsyOVcxZDKNKNuQat7qCUlvw1rFlheS4bkDC8dT93e3RuHQxu2YRXshMz2+wm+1MwxudkVbHIVtrGe2QMTJkArpy/kuJuxjW'
    'oiboSYHCrYcU6+mOcHGLk1ULr4sVRJF4K9MwEcTE7ikAWNDtk4RR1IIMXqjAinaNsMx3cr2c2ubIkDVdrMvEbilhxwxQUz+P3bAJ'
    'sBSuVff+iMS/518i/9Zjf/PPotv77xvfhOZPPpebOZmdDh5s7796IfqLIgNFbEnMVLEcWOiF46452q8/KWSmpJjkRcjrlDdyCBJb'
    '+01lPII/P3z28/YP//n+SQ7Jz7D2q1U5yU5/XUwxL4RUvFqaLRZUP+j9RVSSo/AXuI2pJQgq9OMKmlvQS0X0y7GsHnmw++Nt/+GL'
    'QCtRyVZaVY96FrnKsM0tHDUkRIWYZaXBFf+YpGluiHqTil4SGmyGi/44jDSoaULtfSziFw6CZa8RszfYkfdRslAu3fZNFemZm8vD'
    'o30sspMifiyik6NeSvawyJcSzET/WNodIgIy6f7voyCjd5ZUvPLJVQTLpb/zGkrCcEswqPtK03WYR1hP8dFyflw39WDfW6sFd3/n'
    'hv/kWX7QBAVei3AQRGrOJlQS3mXsim4HLPNI+wDFepxvkSXYueW7LTxHFK8P2T+sMQMvLYbPxe8iOib+6R6jzabAcQMzEIIwDvt6'
    'KNTWGjBVVDiEL9vmFbImmqhc7e1+Mk8es2wBJRxhbWzFwsT3SuyO8kgcqWNrH9HSW65L2Dmxd0Yf9EctZy0ePZT40eyEaxTuYeaV'
    '01gUEbHNcppIxcAZ5eBvjmodnQsUm2GkBczQ++iduehnjsw8EvSCY7SaUFqByStDQ0ooSk8lqNwMndiGqOAEatUcAZMhd/H6QMiN'
    'lUgnTzGdlCajpNF4xAlDO1Sy0I44UWj/50lCO5IEoR11ctDeemLQDp0UtKNNCNphkoF2FIlAGyMJRMeTQbgsZn4MM3CiO7XPYEBO'
    'WdSLnn0cauK18CuM/G1Prz0g66CmnTmn7dEFdzV3V5TXlen5MFAmqvMWozQKZXEy3UTD2UfJka+kH9hsZJbUKSYdr5aeulnzS+23'
    'Z9qcujoCes/UoQ4TrbQSEmkxmnJMqGaep6T1mYc+7JpCw07+wVISJ6srq3GzLnM9H2rDnUXhyU/wdeQlvN5LjWeDvLlsmqsBgsZN'
    'mDSoV4CgbOfpAusGwaa89SJizYokiSm0e+LxJWladKnbT4md7KpGkOpjIriVSCTBVfDKZWxDEIoFSrQ7xu4qAqd0zGd/+JPh7syY'
    'fkOXj1MwT+D2rCQ5Rddn735T3X+YDJUGA8n3CxIojJF08k5tHmwebO6KhSF5VHNMunLH+affOBPvo+7uPdR9uefvPBhZYwzcJAyD'
    '9S1RZSeO9RzLYfFhT96yIT8S6fS/kP4viEbqLw=='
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
    parser = argparse.ArgumentParser(description="중복 편집 도구 정리")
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
        print("중복 편집 도구 정리 패치만 롤백했습니다.")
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
    print("중복 편집 도구 정리 완료. Xcode에서 다시 빌드하세요.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
