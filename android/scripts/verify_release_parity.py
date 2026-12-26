#!/usr/bin/env python3
"""Validate the release ledger and localization, without claiming device parity."""
from pathlib import Path
import argparse
import re
import sys
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[2]
ledger = root / "android/RELEASE_PARITY_LEDGER.md"
rows = []
for line in ledger.read_text(encoding="utf-8").splitlines():
    if re.match(r"^\| P[012]-\d+ \|", line):
        fields = [v.strip() for v in line.strip("|").split("|")]
        assert len(fields) == 7, line
        rows.append(fields)
ids = [r[0] for r in rows]
assert len(ids) == len(set(ids))
assert set(r[1] for r in rows) == {"P0", "P1", "P2"}
assert len(rows) >= 27
for r in rows:
    assert r[5] in {"OPEN", "PARTIAL", "PENDING", "READY", "EXCLUDED"}, r
    assert r[3] and r[4] and r[6], r
    if r[5] == "EXCLUDED":
        assert r[0] == "P1-17" and "User decision 2026-12-26" in r[6], r
    if r[5] == "READY":
        assert re.search(r"evidence:.*[0-9a-f]{7,40}", r[6], re.I), f"READY row lacks commit evidence: {r[0]}"
res = root / "android/app/src/main/res"
names = ["values", "values-en", "values-ja", "values-zh-rCN", "values-es", "values-fr", "values-de"]
base = set()
for filename in ("advanced_parity_05.xml", "apple_parity_07.xml"):
    expected = None
    for locale in names:
        xml = ET.parse(res / locale / filename).getroot()
        keys = [x.attrib["name"] for x in xml if x.tag == "string"]
        assert len(keys) == len(set(keys)), f"Duplicate key: {locale}/{filename}"
        assert all((x.text or "").strip() for x in xml if x.tag == "string"), locale
        if expected is None:
            expected = set(keys)
        else:
            assert set(keys) == expected, f"Locale mismatch: {locale}/{filename}"
    assert not base.intersection(expected), f"Duplicate new keys: {filename}"
    base.update(expected)
for k in ("chroma_sample", "lut_import", "lut_intensity", "font_import", "font_custom",
          "export_color", "multicam_live", "compound_edit_members", "export_channel", "audio_pitch"):
    assert "frame_" + k in base
parser = argparse.ArgumentParser()
parser.add_argument("--require-ready", action="store_true")
args = parser.parse_args()
excluded = [r for r in rows if r[5] == "EXCLUDED"]
assert [r[0] for r in excluded] == ["P1-17"], "Only Android cloud sync is excluded by user decision"
unresolved = [r for r in rows if r[5] not in {"READY", "EXCLUDED"}]
print(f"Parity ledger: {len(rows)} rows, {len(unresolved)} required unresolved, {len(excluded)} excluded; {len(base)} resource keys across {len(names)} locales.")
for r in unresolved:
    print(f"{r[0]} {r[5]}: {r[2]}")
if args.require_ready and unresolved:
    sys.exit("Release parity gate: unresolved requirements; do not label fully equivalent.")
