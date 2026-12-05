#!/usr/bin/env python3
"""Generate constant declarations from the fixed localization manifest."""
from pathlib import Path
import argparse
import json
import re

app = Path(__file__).resolve().parents[1] / "VideoEditApp"
parser = argparse.ArgumentParser()
parser.add_argument("--check", action="store_true")
args = parser.parse_args()
records = list(json.loads((app / "LocalizationKeys.json").read_text()).values())
assert len({r["key"] for r in records}) == len(records)
assert len({r["member"] for r in records}) == len(records)
for record in records:
    assert re.fullmatch(r"[a-z][a-z0-9_.]*", record["key"])
    assert re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_]*", record["member"])
header = 'import Foundation\n\n// 생성 파일: LocalizationKeys.json의 고정된 키를 사용합니다.\n// 번역 문구를 바꿔도 키와 Swift 호출부는 변경하지 않습니다.\nstruct AppString: Hashable, Sendable {\n    let rawValue: String\n    private init(_ rawValue: String) { self.rawValue = rawValue }\n\n    var localized: String { FrameLocalization.text(self) }\n\n    func localized(language: String?, bundle: Bundle = .main) -> String {\n        FrameLocalization.text(self, language: language, bundle: bundle)\n    }\n\n    func format(_ arguments: CVarArg..., language: String? = nil, bundle: Bundle = .main) -> String {\n        FrameLocalization.format(self, arguments: arguments, language: language, bundle: bundle)\n    }\n\n    // 기존 데이터만 읽을 때 사용. 신규 편집 상태/표시 키에는 사용하지 않습니다.\n    var legacyKey: String { FrameLocalization.legacyKey(for: rawValue) ?? rawValue }\n}\n\nextension AppString {\n'
body = "".join(f'    static let {r["member"]} = AppString("{r["key"]}")\n'
               for r in sorted(records, key=lambda r: r["member"]))
output = header + body + "}\n"
target = app / "AppString.swift"
if args.check:
    assert target.read_text() == output, "AppString.swift is out of date; run generate_app_strings.py"
else:
    target.write_text(output)
print(f"AppString generated contract: {len(records)} keys")
