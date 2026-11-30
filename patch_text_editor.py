#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Video Editor iOS 타임라인 오버레이 실시간 미리보기 수정.
기준: f95c2f3 (체크 아이콘 패치와도 호환).
프로젝트 루트에서 python3 patch_overlay_timeline_live_preview.py 실행.
--check: 파일 변경 없이 검사 / --reverse: 이 패치만 롤백.
"""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import zlib

SHA256 = 'da8e6646c7a9f88349a6f956f4f4bb31140f9e27e3ce5834bf0c215bdb9a96a9'
DATA = (
    'eNrNWv9v28YV/91/xcUICnKmaEm2ZVlo6rpOnAZN0KBJs2FeUNDkybqVIjmS8pelBpxWHdLE29LNXtLODrwhnRGgw9wkRT0s2x9k'
    '0v/D3jseJZKiZDnFgPEHkby79+7u3Xuf94UyWL1OCoVl5hNtnNne+C1mUPuSwfw5xxm/ZhvU9Mavu/Yvqe6r3iqr+2RpuHEjzDLo'
    'GjGMSrlcKamqblRnpqYMUioWK5OTI4VCYdgZR8bGxoae9e23SWGqOKlUyBjeSjMEWjzfbek+mdesFc17f4W6prZeI/O2oS2ZVCFX'
    'DGr5rM6it0u/amk+PpI7IyS+bEfTmb9+zfaZbZELxGvAZNSQUu1yNH5jhIyM4cP4OAn+uBs8eXz8wxEJ/nEU/O3b4MXL46PD8KtN'
    'En6/G/71cxLub4ZPvgkfPSTHh1+Fe9D+YPf4sE1OfncUHnxJjn/YDf8J7W0YeDf8+tnJzrPgwb3gwVO1M0X454fBiyMkDV5sHj//'
    '98nO4/AA+OzcD3dfBc8OgbIdPn9Jwr2Xwe+B1SsS7GwFB1vk5NOnJ9vtYP9e+KTNZ+ADsjPUW5ZONMcx15m1fJM1qcks+oFmLVPp'
    'I+LiHSRp2h41eOObF+0WyO4thTTtFaBYcO0mcVy6wuyWd8PXXL9GoiGzMim8lT4TkPhYLPEVzSXMp00UNjXr3Q5WJyb10zyThHwM'
    'EKqwACr5di1apULqsJRamk7ukm0QUCaay2iFeQwWzLdyIeKmmvYqdd+xW5bRn+BD0CqzQ9FynB6Kje6jS/2Wa3H6qBH6In3iJ+Cx'
    'X1OJWUTn8gKRX74BLZEI+WNSW1E+1FimMHeTWVJEo64yw28ogoPaoGy54ctpolWg8OmaTy5cIBasfTZi8xNSVMvTpNbDjfdUK0p3'
    'WHVSHjEGgsotRle9cXyzXXzuDyv5IwWwVJbodKk8qapLGq1MlfRTgKUPrz7Q0mc0gkulXERwwVtpEsHFcdmK5tMYZG66mv7xRVdb'
    'jg8EFZlaRqz23UaTagZYSI28Y9vmLOES7/YCtvlaTASdRVCHjsk/fhpsb8Mv2mz4FRj/YxIcfBFsbXJkgd7n3K73XqZg5/gQMIJD'
    'wMnOrjD38ZP7MOAVAeA4ftEOvnlFwk+/zQEaroQG8xww08j6jZarIerFa4x0sRcJkiYlbFfsPGtswgRikLmm+Q3Vd1mzCUDrRdDB'
    'b0okT/hRYjHxm9IVqXiA/s4q4yd5kPml5kYAifYy5PSrzG8wmKqoqmpmOnAK6Bfw9I6PNo9fvQS83wz3j+Cw4GQ4Rn/9jIRfb4fP'
    '/x4++VzInpxsbSFihzvfcYR+dEiCP8Cpt/dPPtsjeN6f3eWnfLgdbG6Ff4ITbRMgDL45Av57APvoWWLX0fEL97+PzxY1ulyZnkGV'
    'Lleq00q5lHCYXQOoEfxNYsxGr7M7+Qx8WTvYexXuHeFyg7vt4P42V7mde+hx0NE82E0pKGpcsL8V/HY7OLib493QQ/1lN9zfAz0d'
    '/9Ay7PG5W9dBB6nLWWc93g4I6V9Pw/Yu6vrxi/1wfyd4+BgeSPibh3xNj9ro/whaQPA8WhV3wcHD9NyxWXPFtyP/tGC7sYJcRzdC'
    'V8EHImLX0n5ssGdbbmmuwe3AQJgAxI0hQ+EtKjMQf1UxqcRdCjNk4aCSniKpwcjQdtkyszR0OhGV5VN3RTMTxuqIcCnHHKKFaUue'
    'FPNJuDlSiBbHTUAmb4KSF/EqKWkjJmkGXa8XMwC7SZIPsSvuP2FLnLwPBg3YVoKzmh/IiAChG7HUorlinOp4w64EwBlCk9x11Sml'
    'QQB3Ig0RCgAuezGlEbeTKtHk8aPQqTig1ZPDPbWpOSCm/pp4vijHguuEDsn1CEoxHLDMbtIeq75ModV31z+AnVMX5gO5rq0TZo2k'
    'jhhwXGxvPhkNvEWKSqYjCjOinnOi66otwFm8X3Jd242FfEdgUrWqTAMmTZdKcB8OkuLr5xDb6R9LmsmWrSaE9jWi+rZzNTpMOY8C'
    'r3nbtF1VhzN38wfApjVjRbN0atxiXkszwWTrnVDpjTfEKWZbzwnB83bMWXij17BXF1qmKY4D29DVIQrMm8y5crEjD+Iw513NMkzq'
    'SenoT+JSrxER2EWirom7jNpQyNsH6M4lTW9IwyhdnZk+6kHWxtOcMqrepSL9rvNFtcEMyLvIOcS/FhcKqPBQiKXqtuVrzPIkFJmY'
    'Fc2BzM4SBIcGHLVMPvmESHmyp6BCoAgxMoOccV5DlvOXuwEaE8FS1gqSF+KUB5pJjeu2x0SWGKWF123YlOqIZknkJvisEA3Oa8Am'
    'IGnRTHMJtBnPnDOS1moRlK0pZF08rsPaudVUS9PcaqqTxTNbzYZad7XmKUqVL4Du5tZqEWKomK8IVBgnZb7URIdABejJcEyo7IYK'
    'W7dXvXeZf5N6eGLS8FaDJqa1DGbHh55vm+B5rWjlPVYbGUJHZ+p1UMHsIB0hI9OYiC6H3UCcMCTX9X+2KTLgOidpus9W6E1IY5Bk'
    'tJOejCI/yN5hFmrM4crnwdLPdabim4n9GCeP+pKmqNrWfIN7abtei53YNbhfBpm2XDrH50Yb/QjMib/0GGoU2JwTvemAY4NbzsRU'
    'cUYpFcnYxNRE+Uyms5F+HS6P6MYRIpmII6NuRsFjnXRasaw58kieqWTSqgvp6OVO2g0MkWWdbXmDkq7esKyQs/7/pdAwFzs9ODxb'
    'aNnJfEhPpuDHgaWNuYGpWbRGbvio51fhWSECXecvL5i2BhtxHK/zxtOGZFjGNXO6WkFMn6gWK0p1SMX0YPd6g7j2KiYTiQ5dA93v'
    'ZBaoNOD4annWwvui+pvTLzZwPV9abVCX1u5wF4rWz4yNbKayeDsbiiRD8hUeS/Gyiaei+DwJzq1P+tJzFnI6MulUBimWsvoHy8he'
    'zq0+COo+y+p0DxOnyFm5QyR3qsx5bpsQ+grWpa5iozd7RpHnARNn32dzaCpNbU0qKtEoHbxPYjciAzlfHIu6ozxI4OdMaUopTYCa'
    'zkxUlJkh1dRpeQ3M6SX59VW3kAnReQevEHZlKIhiAV7BbiFFvqGOHHmw1xs1A9uonBqnKLlxdc9si3wdt/sUonGHUTLdy65TjD7b'
    'RKcUql+LWd8idu+iM5XwH38WPaWFPFTKLjwvWek79sIZywJJNZjtHmFcDRgUGYDgPAbWOxgVBtbOMYzsfPDin794S98K+sDx8Qe6'
    'YtUoFTVVXaprxSWtNLiOPphjfjV9MA2vqRd5ARJvU7ymXudFLN3UPI/0ENbIz+bxYV7zUl89oHXO86jr4xc8U4pAKk60Fh1Mnm5n'
    'P9FFPhuYxSf/fiJhnHdt4OctsDXI6kRG9lMIK+yWz0NSTCJFnUuSk2rHvZAgABWbUovpvhhToa9UznYK9U4ViyT8KFODyPrJw+Dg'
    'i1GFrGFgM8XTKn5PWH6NlDrv3HhrZEI+c5kwJ1Sq2y6RRHRF1xwe1N+K5pHBzMmiVFSLPGP1qKwQqYwLw9weXyr9uwqlDF3itcea'
    'k/XAU+LFnCKmCBxzqpNKfoVj0DV07T8/ODkb8ORsJsM9o/4DApXO8pRIlD+eUbci0ym/9OrIcLPAGcUF76EI0DIECT4OJso6MVLo'
    '8ZIKVis0XYet6dy6ojJ1P76XXQqxv3sT8OB9NzlJkmOxH/VV6nm9pAmtJH1UKbOvU61YISXQy4neb1+d0vVAJHyPUsebM8336Dov'
    'EnlzlnH5ysIV68a6pSMkztvNJvNzUBBR1wNtX0zUwiSMOGsoZw5jkwLGKrDK3lGTYlRVjCrLt/uCWR5mgl/uhcvIK9TE8oa1fU/X'
    'THotTQoxgM9FnG1P/TPkrDMNhnPYwDKrLzATxDPqaU3HpCo0jGZQPpEHxeCRDzeToBrVNNwk9Z1/wBa2nGDWHRB3dgNdwbHewyvf'
    'iLtYcepQVexc6W5KtJxOGp36LOYx0i942gMatwjSnL59OnHi8F+TQ1pTXpNJSq3OyKMjsTgoipRyCIIcaCmVBahMyTGExJ9s+T8K'
    '8A9JJ1/u4vfe4Pl2uNvGT63B4fbxf47wc2z6z0ePSbh/L9iK//3E/we1ux8ebGa/CA8MATJVrJLw9lOd+lChnKhW8QAjWauCHaUn'
    'EfxON6Acf939OJgjV8F4oFgnTicf9hjj8QkVHp4orbXD06UUdXiy08w7/a8o9FcXqa/pDWrEoTivM3OHxasm8ecYSc7+QyrhOEb1'
    'Fq3F76PpYc2Wx/R4DH8ZHfkv5xehcg=='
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
    parser = argparse.ArgumentParser(description="타임라인 오버레이 실시간 미리보기")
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
        print("타임라인 오버레이 미리보기 패치만 롤백했습니다.")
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
    print("타임라인 오버레이 실시간 미리보기 완료. Xcode에서 다시 빌드하세요.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
