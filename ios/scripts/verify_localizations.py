#!/usr/bin/env python3
"""Check registered FRAME languages and block new untranslated copy.

This is a resource/coverage check, not a translation or UI layout test.
New languages are discovered from the actual .lproj folders.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[1]
app = root / 'VideoEditApp'
project = (root / 'VideoEditApp.xcodeproj/project.pbxproj').read_text()
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--report-missing', action='store_true')
parser.add_argument('--strict-complete', action='store_true', help='Fail until every legacy candidate is classified or translated')
parser.add_argument('--baseline-ref', help='Compare legacy inventory with a previous Git revision; it must not grow')
args = parser.parse_args()

entry = re.compile(r'^("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");$')
placeholder = re.compile(r'%(?:(\d+)\$)?(?:[-+ 0#]*\d*(?:\.\d+)?)?(lld|ld|llu|lu|lf|d|u|f|@|s)')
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
    matches = placeholder.findall(value.replace('%%', ''))
    # Explicit positional placeholders may reorder arguments, but changing argument
    # type/order without positional indices is unsafe. Treat %lf and %f equally.
    return sorted((int(position) if position else index, 'f' if kind == 'lf' else kind)
                  for index, (position, kind) in enumerate(matches, 1))

languages = sorted(p.name.removesuffix('.lproj') for p in app.glob('*.lproj'))
assert {'ko', 'en', 'ja', 'zh-Hans', 'es', 'fr', 'de'}.issubset(languages)
base = load(app / 'ko.lproj/Localizable.strings')
manifest = json.loads((app / 'LocalizationKeys.json').read_text(encoding='utf-8'))
canonical = {old: record['key'] for old, record in manifest.items()}
legacy_for_key = {record['key']: old for old, record in manifest.items()}
assert len(canonical) == len(legacy_for_key) == len(base)
assert set(canonical.values()) == set(base), 'Typed manifest and resource keys differ'
assert all(re.fullmatch(r'[a-z][a-z0-9_.]*', key) for key in base), 'Language-dependent resource key'
members = {record['member']: record['key'] for record in manifest.values()}
generated = dict(re.findall(r'static let (\w+) = AppString\("([^"]+)"\)', (app / 'AppString.swift').read_text()))
assert generated == members, 'AppString declaration/manifest mismatch'
assert 'AppString.swift in Sources' in project and 'LocalizationKeys.json in Resources' in project
def registered_key(value):
    return canonical.get(value, value) in base

for language in languages:
    folder = app / f'{language}.lproj'
    entries = load(folder / 'Localizable.strings')
    assert entries.keys() == base.keys(), f'{language}: different set of keys'
    for key, value in entries.items():
        assert formats(base[key] if legacy_for_key[key] == key else legacy_for_key[key]) == formats(value), f'{language}: placeholder mismatch: {key} -> {value}'
        if language != 'ko':
            assert not re.search('[가-힣]', value), f'{language}: untranslated resource: {key}'
    assert load(folder / 'InfoPlist.strings').keys() == permissions, f'{language}: permission keys'
    for resource in ('Localizable.strings', 'InfoPlist.strings'):
        assert f'{language}.lproj/{resource}' in project, f'{language}: unregistered {resource}'
    print(f'{language}: {len(entries)} UI keys, {len(permissions)} permission keys')
known_regions = project.split('knownRegions = (', 1)[1].split(');', 1)[0]
assert all(re.search(r'(?<![\w-])' + re.escape(language) + r'(?![\w-])', known_regions) for language in languages)
assert all(f'{resource} in Resources' in project for resource in ('Localizable.strings', 'InfoPlist.strings'))

# Every new literal that looks like app copy must be translated or explicitly
# identified as non-UI data. Legacy candidates are inventoried without pretending
# that a static scan can distinguish every stored identifier from display text.
# Scan ordinary strings, including interpolated text. Swift comments are skipped.
literal = re.compile(r'"(?:[^"\\\n]|\\.)*"')
korean = re.compile('[가-힣]')
# Also catch English/other-language copy assigned to variables and model fields,
# not just literal arguments to SwiftUI Text.
copy_field = re.compile(r'\b(?:title|detail|message|hint|label|placeholder|caption|subtitle|errorDescription|accessibilityLabel|accessibilityHint)\s*[:=]\s*$')
human_phrase = re.compile(r'[^\W\d_]\s+[^\W\d_]', re.UNICODE)
direct = re.compile(
    r'(?:\b(?:Text|Button|Label|Toggle|Picker|Section|TextField|SecureField|'
    r'EditorWorkspaceHeader|EditorActionSection|mainClipAction|EditorActionTile|'
    r'LocalizedStringKey|FrameLocalization\.(?:text|format|catalogText))|'
    r'\.(?:alert|confirmationDialog|accessibilityLabel|accessibilityHint|'
    r'navigationTitle|help|searchable))\s*\(\s*(?:\w+\s*:\s*)?$')
# Preserve the old narrow gate as a separately reported coverage measure.
direct_static = re.compile(r'(?:Text|Button|Label|Toggle|Picker|Section|TextField|EditorWorkspaceHeader|EditorActionSection|mainClipAction|EditorActionTile)\((?:title: )?"([^"\\\n]+)"')
missing = set()
for source in (app / 'Views').glob('*.swift'):
    missing.update(key for key in direct_static.findall(source.read_text())
                   if korean.search(key) and not registered_key(key))
assert not missing, 'Unregistered direct Korean UI literals: ' + repr(sorted(missing))

def neutral_interpolation(key):
    # 숫자/시간/해상도/코덱 같은 비언어 표시만 허용합니다.
    # 균형 잡힌 괄호 안의 값은 데이터이며, 외부 문구는 등록해야 합니다.
    if r'\(' not in key:
        return False
    fragments = []
    cursor = 0
    while True:
        start = key.find(r'\(', cursor)
        if start < 0:
            fragments.append(key[cursor:])
            break
        fragments.append(key[cursor:start])
        depth = 1
        end = start + 2
        while end < len(key) and depth:
            if key[end] == '(':
                depth += 1
            elif key[end] == ')':
                depth -= 1
            end += 1
        if depth:
            return False
        # Interpolation containing string literals is not automatically neutral.
        if '"' in key[start + 2:end - 1]:
            return False
        cursor = end
    return all(re.fullmatch(r'[\s0-9×·:/%+−°~—.()#-]*', part.replace('MP4', '').replace('FPS', ''))
               for part in fragments)

def registered(key):
    if neutral_interpolation(key):
        return True
    if registered_key(key):
        return True
    # SwiftUI interpolation commonly lowers to these format placeholders.
    if r'\(' in key:
        candidates = [key]
        for _ in range(key.count(r'\(')):
            candidates = [re.sub(r'\\\([^()]*\)', replacement, candidate, count=1)
                          for candidate in candidates for replacement in ('%@', '%lld', '%lf', '%d')
                          if r'\(' in candidate]
            # Avoid exponential expansion on unusually long copy.
            if len(candidates) > 256:
                return False
        return any(registered_key(candidate) for candidate in candidates)
    return False

def collect_candidates():
    found = Counter()
    for source in sorted(app.rglob('*.swift')):
        relative = str(source.relative_to(app))
        # Swift source has ordinary literals and occasionally multiline comments.
        in_comment = False
        for line in source.read_text(encoding='utf-8').splitlines():
            if in_comment:
                if '*/' not in line:
                    continue
                line = line.split('*/', 1)[1]
                in_comment = False
            if line.lstrip().startswith('//'):
                continue
            if line.lstrip().startswith('/*'):
                if '*/' not in line:
                    in_comment = True
                    continue
                line = line.split('*/', 1)[1]
            if re.search(r'//\s*l10n-ignore:\s*\S', line):
                continue
            for match in literal.finditer(line):
                raw = match.group()[1:-1]
                if not raw.strip():
                    continue
                try:
                    key = json.loads(match.group())
                except ValueError:
                    key = raw
                if not key.strip():
                    continue
                is_direct = bool(direct.search(line[:match.start()]))
                if not (korean.search(key) or is_direct or copy_field.search(line[:match.start()]) or human_phrase.search(key)):
                    continue
                if not registered(key):
                    found[(relative, key)] += 1
    for relative in ('StickerPack.json', 'BuiltInGIFs/catalog.json',
                     'ResourcesLite/StickerPack.json', 'ResourcesLite/BuiltInGIFs/catalog.json'):
        for item in json.loads((app / relative).read_text(encoding='utf-8')):
            for field in ('title', 'category'):
                key = item[field]
                if registered_key(key):
                    continue
                for part in key.split(' · '):
                    if not registered_key(part):
                        found[(relative, part)] += 1
    return found

# These known catalog structures have explicit display fields, including single
# English words. Do not permit any missing catalog key as legacy debt.
def catalog_display_keys():
    models = app / 'Models'
    keys = set()
    for catalog in ('ColorFilters.swift', 'VideoEffectModels.swift', 'StickerCatalogModels.swift',
                    'TransitionModels.swift', 'AudioCatalog.swift', 'StickerPack.swift'):
        source = (models / catalog).read_text()
        for member in re.findall(r'AppString\.(\w+)\.rawValue', source):
            assert member in members, f'Missing typed catalog key {member}'
            keys.add(members[member])
    for name in ('ColorFilters.swift', 'VideoEffectModels.swift', 'StickerCatalogModels.swift'):
        source = (models / name).read_text(encoding='utf-8')
        keys.update(re.findall(r'\b(?:title|detail|category):\s*"([^"\\]+)"', source))
        if name != 'StickerCatalogModels.swift':
            category_block = source.split('enum Category:', 1)[1].split('}', 1)[0]
            keys.update(re.findall(r'=\s*"([^"\\]+)"', category_block))
    source = (models / 'ColorFilters.swift').read_text(encoding='utf-8')
    keys.update(re.findall(r'\bgrade\(\s*"[^"]+"\s*,\s*"([^"]+)"', source))
    source = (models / 'TransitionModels.swift').read_text(encoding='utf-8')
    entries = source.split('static let entries:', 1)[1].split('static let categories', 1)[0]
    # The transition tuple is ID, title, detail, category, icon.
    for match in re.findall(r'\.init\("([^"]+)",\s*"([^"]+)",\s*"([^"]+)",\s*"([^"]+)",', entries):
        keys.update(match[1:4])
    source = (models / 'AudioCatalog.swift').read_text(encoding='utf-8')
    source = source.split('static let legacySoundCategories:', 1)[1].split('static let legacyEffects:', 1)[0]
    keys.update(re.findall(r'"([^"]+)"', source))
    source = (models / 'StickerCatalogModels.swift').read_text(encoding='utf-8')
    keys.update(re.findall(r'emojis\("([^"]+)"', source))
    keys.update(re.findall(r'\("[^"]+",\s*"([^"]+)",\s*"[^"]+"\)', source))
    for relative in ('StickerPack.json', 'BuiltInGIFs/catalog.json',
                     'ResourcesLite/StickerPack.json', 'ResourcesLite/BuiltInGIFs/catalog.json'):
        for item in json.loads((app / relative).read_text(encoding='utf-8')):
            keys.update(item[field] for field in ('title', 'category'))
    return keys

catalog_keys = catalog_display_keys()
missing_catalog = sorted(key for key in catalog_keys
                         if not registered_key(key) and not all(registered_key(part) for part in key.split(' · ')))
assert not missing_catalog, 'Unregistered catalog display keys: ' + repr(missing_catalog)
print(f'Catalog display coverage passed: {len(catalog_keys)} distinct display keys.')

# Original BGM has translated display values inside its catalog (not .strings keys).
# Verify both editions directly so new music cannot bypass the language gate.
for relative in ('BuiltInMusic/catalog.json', 'ResourcesLite/BuiltInMusic/catalog.json'):
    tracks = json.loads((app / relative).read_text(encoding='utf-8'))['tracks']
    for track in tracks:
        for field in ('title', 'category'):
            values = track[field]
            assert set(values) == set(languages), f'{relative}: {track["id"]} missing {field} locales'
            assert all(isinstance(value, str) and value.strip() for value in values.values()), (
                f'{relative}: {track["id"]} empty {field} locale')
            assert all(not korean.search(value) for key, value in values.items() if key != 'ko'), (
                f'{relative}: {track["id"]} untranslated {field}')
    print(f'{relative}: {len(tracks)} tracks, {len(languages)} title/category locales.')

candidates = collect_candidates()
baseline_file = Path(__file__).with_name('localization_existing_debt.json')
legacy = Counter({(row['file'], row['key']): row['count']
                  for row in json.loads(baseline_file.read_text(encoding='utf-8'))})
if args.baseline_ref and set(args.baseline_ref) != {'0'}:
    repo = root.parent
    relative = str(baseline_file.relative_to(repo))
    previous_tree = subprocess.run(['git', 'cat-file', '-e', args.baseline_ref + '^{commit}'],
                                   cwd=repo, capture_output=True)
    assert previous_tree.returncode == 0, f'Cannot verify baseline Git reference: {args.baseline_ref}'
    previous_file = subprocess.run(['git', 'show', args.baseline_ref + ':' + relative],
                                   cwd=repo, capture_output=True, text=True)
    if previous_file.returncode == 0:
        previous = Counter({(row['file'], row['key']): row['count']
                            for row in json.loads(previous_file.stdout)})
        assert not legacy - previous, 'Existing localization debt inventory must not grow.'
    else:
        print('Previous revision predates the localization debt inventory.')
new = candidates - legacy
print(f'Resource check passed; {len(missing)} unmatched direct Korean UI literals.')
print(f'Legacy unresolved candidates: {len(candidates - new)} distinct file/key pairs; '
      f'{sum((candidates - new).values())} occurrences (includes non-UI data; manual classification required).')
if args.report_missing or args.strict_complete:
    for (file, key), count in sorted(candidates.items()):
        print(f'  {file}: {key} ({count})')
if new:
    for (file, key), count in sorted(new.items()):
        print(f'NEW untranslated candidate: {file}: {key} (+{count})')
    raise SystemExit('Register translations in every language; for non-UI data only, document // l10n-ignore: reason.')
if args.strict_complete and candidates:
    raise SystemExit('Full coverage gate failed: classify/translate remaining existing candidates.')
print('New localization coverage gate passed.')
