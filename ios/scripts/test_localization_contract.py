#!/usr/bin/env python3
"""Exercise the strict localization gate against deliberately broken fixtures."""
from pathlib import Path
import shutil
import json
import subprocess
import sys
import tempfile
import unittest

IOS = Path(__file__).resolve().parents[1]


class LocalizationContractTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for source in (IOS / 'VideoEditApp').rglob('*'):
            if source.is_file() and source.suffix in {'.swift', '.strings', '.json'}:
                self.copy(source)
        for relative in ('VideoEditApp.xcodeproj/project.pbxproj',
                         'scripts/verify_localizations.py',
                         'scripts/localization_existing_debt.json'):
            self.copy(IOS / relative)
        self.keys = json.loads((self.root / 'VideoEditApp/LocalizationKeys.json').read_text())
        self.english = self.root / 'VideoEditApp/en.lproj/Localizable.strings'

    def copy(self, source):
        dest = self.root / source.relative_to(IOS)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, dest)

    def run_gate(self):
        return subprocess.run(
            [sys.executable, str(self.root / 'scripts/verify_localizations.py'), '--strict-complete'],
            capture_output=True, text=True)

    def replace_entry(self, key, replacement):
        key = self.keys[key]['key']
        if replacement:
            replacement = replacement.replace(replacement.split(' = ')[0], f'"{key}"', 1)
        lines = self.english.read_text(encoding='utf-8').splitlines()
        matches = [i for i, line in enumerate(lines) if line.startswith(f'"{key}" = ')]
        self.assertEqual(len(matches), 1)
        lines[matches[0]] = replacement
        self.english.write_text('\n'.join(lines) + '\n', encoding='utf-8')

    def assert_rejected(self, diagnostic):
        result = self.run_gate()
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn(diagnostic, result.stderr + result.stdout)

    def test_complete_resources_accepted(self):
        result = self.run_gate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Legacy unresolved candidates: 0', result.stdout)

    def test_missing_key_rejected(self):
        self.replace_entry('오디오 확인 중… %@/%@', '')
        self.assert_rejected('different set of keys')

    def test_placeholder_mismatch_rejected(self):
        self.replace_entry('오디오 확인 중… %@/%@', '"오디오 확인 중… %@/%@" = "Checking %@";')
        self.assert_rejected('placeholder mismatch')

    def test_untranslated_value_rejected(self):
        self.replace_entry('오디오 확인 중… %@/%@', '"오디오 확인 중… %@/%@" = "오디오 확인 중… %@/%@";')
        self.assert_rejected('untranslated resource')

    def test_new_ui_literal_rejected(self):
        (self.root / 'VideoEditApp/RegressionFixture.swift').write_text(
            'let view = Text("새 미등록 회귀 문구")\n', encoding='utf-8')
        self.assert_rejected('NEW untranslated candidate')

    def test_export_color_labels_registered(self):
        for folder in (self.root / 'VideoEditApp').glob('*.lproj'):
            entries = (folder / 'Localizable.strings').read_text(encoding='utf-8')
            self.assertIn('"export.color.hdr" = "HDR";', entries)
            self.assertIn('"export.color.sdr" = "SDR";', entries)

    def test_unregistered_english_ui_literal_rejected(self):
        (self.root / 'VideoEditApp/RegressionFixture.swift').write_text(
            'let view = Text("Unregistered export warning")\n', encoding='utf-8')
        self.assert_rejected('NEW untranslated candidate')

    def test_neutral_numeric_interpolation_accepted(self):
        (self.root / 'VideoEditApp/RegressionFixture.swift').write_text(
            r'let view = Text("\(width) × \(height)")' + '\n', encoding='utf-8')
        result = self.run_gate()
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)


if __name__ == '__main__':
    unittest.main()
