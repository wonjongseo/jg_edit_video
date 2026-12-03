#!/usr/bin/env python3
"""Check registered FRAME language resources and report remaining UI literals.

This is a resource/coverage check, not a translation or UI layout test.
New languages are discovered from the actual .lproj folders.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
app = root / 'VideoEditApp'
project = (root / 'VideoEditApp.xcodeproj/project.pbxproj').read_text()
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--report-missing', action='store_true')
args = parser.parse_args()

entry = re.compile(r'^("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");$')
placeholder = re.compile(r'%(?:(\d+)\$)?(?:[-+ 0#]*\d*(?:\.\d+)?)?(lld|ld|llu|lu|d|u|f|@|s)')
permissions = {'NSSpeechRecognitionUsageDescription', 'NSMicrophoneUsageDescription',
               'NSPhotoLibraryAddUsageDescription', 'NSPhotoLibraryUsageDescription'}

def load(path):
    result = {}
    for i, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
        line = line.strip()
        if not line or line.startswith(('/*', '//')):
            continue
        match = entry.fullmatch(line)
        assert match, f'{path}:{i}: invalid strings entry'
        key, value = map(json.loads, match.groups())
        assert key not in result, f'{path}:{i}: duplicate key {key}'
        assert value.strip(), f'{path}:{i}: empty translation'
        result[key] = value
    return result

def formats(value):
    return Counter(match[1] for match in placeholder.findall(value.replace('%%', '')))

languages = sorted(p.name.removesuffix('.lproj') for p in app.glob('*.lproj'))
assert {'ko', 'en', 'ja', 'zh-Hans', 'es', 'fr', 'de'}.issubset(languages)
base = load(app / 'ko.lproj/Localizable.strings')
for language in languages:
    folder = app / f'{language}.lproj'
    entries = load(folder / 'Localizable.strings')
    assert entries.keys() == base.keys(), f'{language}: different set of keys'
    for key, value in entries.items():
        assert formats(key) == formats(value), f'{language}: placeholder mismatch: {key} -> {value}'
        if language != 'ko' and re.search('[가-힣]', key):
            assert key != value, f'{language}: untranslated resource: {key}'
    assert load(folder / 'InfoPlist.strings').keys() == permissions, f'{language}: permission keys'
    for resource in ('Localizable.strings', 'InfoPlist.strings'):
        assert f'{language}.lproj/{resource}' in project, f'{language}: unregistered {resource}'
    print(f'{language}: {len(entries)} UI keys, {len(permissions)} permission keys')
known_regions = project.split('knownRegions = (', 1)[1].split(');', 1)[0]
assert all(re.search(r'(?<![\w-])' + re.escape(language) + r'(?![\w-])', known_regions) for language in languages)
assert all(f'{resource} in Resources' in project for resource in ('Localizable.strings', 'InfoPlist.strings'))

# Coverage is deliberately informational until all legacy UI, formatted strings and catalogs are migrated.
direct = re.compile(r'(?:Text|Button|Label|Toggle|Picker|Section|TextField|EditorWorkspaceHeader|EditorActionSection|mainClipAction|EditorActionTile)\((?:title: )?"([^"\\\n]+)"')
missing = set()
for source in (app / 'Views').glob('*.swift'):
    for key in direct.findall(source.read_text()):
        if re.search('[가-힣]', key) and key not in base:
            missing.add(key)
print(f'Resource check passed; {len(missing)} distinct unmatched direct Korean UI literals in this scan (dynamic strings and catalogs require separate review).')
if args.report_missing:
    for key in sorted(missing):
        print(f'  {key}')
