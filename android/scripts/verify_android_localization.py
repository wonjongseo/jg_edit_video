#!/usr/bin/env python3
"""Check all Android app string resources and guard literal UI labels.

Stable route IDs, persisted model keys, diagnostic codes, user text and media
names are intentionally outside the direct-label rule. This is not a proof
of visual or linguistic correctness; instrumented and device QA are separate.
"""
from pathlib import Path
import collections
import re
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1] / "app/src/main"
res = root / "res"
locales = ("values", "values-en", "values-ja", "values-zh-rCN", "values-es", "values-fr", "values-de")
format_token = re.compile(r"%(\d+\$)?[-#+ 0,(]*\d*(?:\.\d+)?[tT]?[a-zA-Z]")
def read(locale):
    result = {}
    for path in sorted((res / locale).glob("*.xml")):
        for node in ET.parse(path).getroot():
            if node.tag != "string" or node.get("translatable") == "false":
                continue
            name = node.attrib["name"]
            assert name not in result, (locale, "duplicate", name)
            assert "".join(node.itertext()).strip(), (locale, "empty", name)
            result[name] = "".join(node.itertext())
    return result
def tokens(s):
    # Strip escaped literal percent before looking for Java format arguments.
    return collections.Counter(format_token.findall(s.replace("%%", "")))
base = read("values")
for locale in locales[1:]:
    current = read(locale)
    missing = base.keys() - current.keys()
    extra = current.keys() - base.keys()
    assert not missing and not extra, (locale, "missing", sorted(missing), "extra", sorted(extra))
    for key, value in base.items():
        # Compare actual specifiers (including the argument position and type).
        if key.startswith("l10n_"):
            pattern = re.compile(r"%\d+\$[-#+ 0,(]*\d*(?:\.\d+)?[tT]?[a-zA-Z]")
            assert collections.Counter(pattern.findall(value)) == collections.Counter(pattern.findall(current[key])), (locale, key)
src = root / "java"
refs = set()
direct = re.compile(r'\b(?:Text|RangeControl|KeyValueSlider|ExportOptionRow|LanguageMenu|onError|onFailure)\s*\(\s*"((?:\\.|[^"\\])*)"')
allowed = {"FRAME", "FRAME ", "X", "Y", "Aa", "Mbps", "×", "✓", "⏮", "▶", "⏭", "A ↔ B", "#RRGGBB"}
violations = []
for path in sorted(src.rglob("*.kt")):
    text = path.read_text(encoding="utf-8")
    refs.update(re.findall(r"R\.string\.(l10n_[a-zA-Z0-9_]+)", text))
    for match in direct.finditer(text):
        value = match.group(1)
        if value in allowed or "$" in value or not re.search(r"[A-Za-z가-힣]", value):
            continue
        if value.startswith("◆ ") or value in ("PIP", "FPS"):
            continue
        violations.append(f"{path.relative_to(root)}:{text.count(chr(10), 0, match.start())+1}: {value}")
assert refs <= base.keys(), sorted(refs - base.keys())
assert not violations, "\n".join(violations)
new_keys = {key for key in base if key.startswith("l10n_")}
assert len(new_keys) >= 301
print(f"Android localization: {len(base)} string keys across {len(locales)} locales; {len(new_keys)} new keys, direct UI label guard passed.")
