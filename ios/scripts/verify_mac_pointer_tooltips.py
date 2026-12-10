#!/usr/bin/env python3
"""Mac pointer tooltip settings, scope and shared shortcut contract."""
from pathlib import Path
import json

app = Path(__file__).resolve().parents[1] / "VideoEditApp"
views = app / "Views"
theme = (views / "Theme.swift").read_text()
bar = (views / "EditorPlaybackBar.swift").read_text()
timeline = (views / "EditorTimeline.swift").read_text()
editor = (views / "EditorView.swift").read_text()
home = (views / "HomeView.swift").read_text()
tiles = (views / "EditorAudioComponents.swift").read_text()
assert 'static let defaultDelay = 1.5' in theme
assert 'static let delays: [Double] = [1.0, 1.5, 2.0, 2.5, 3.0]' in theme
assert '#if targetEnvironment(macCatalyst)\n        modifier(MacPointerTooltipModifier' in theme
assert 'Task.sleep(nanoseconds:' in theme and 'guard !Task.isCancelled' in theme
assert 'if !inside { visible = false }' in theme
assert '.onDisappear { hovering = false; visible = false }' in theme
assert 'isUserInteractionEnabled = false' in theme and 'accessibilityElementsHidden = true' in theme
assert '.editorPointerHelp(title)' in tiles
for name in ('undo', 'redo'):
    assert f'EditorShortcutHint.{name}.key, modifiers: EditorShortcutHint.{name}.modifiers' in bar
    assert f'shortcut: .{name}' in bar
for name in ('playPause', 'previousFrame', 'nextFrame'):
    assert f'EditorShortcutHint.{name}.key' in timeline
    assert f'shortcut: .{name}' in bar
assert 'EditorShortcutHint.export.key, modifiers: EditorShortcutHint.export.modifiers' in editor
assert 'shortcut: .export' in editor
assert 'guard canHandleTimelineKeyboard' in timeline
assert 'requiresTimelineFocus' in theme and 'macTooltipTimelineFocus' in theme
assert 'Toggle(AppString.macPointerTooltips.localized' in home
assert 'Picker(AppString.macTooltipDelay.localized' in home
assert 'pointerTooltipDelay = MacPointerTooltipPreferences.defaultDelay' in home
keys = json.loads((app / "LocalizationKeys.json").read_text())
expected = {entry['key'] for entry in keys.values() if entry['key'].startswith('editor.mac.tooltip.')}
assert len(expected) == 13
for locale in ('ko', 'en', 'ja', 'zh-Hans', 'es', 'fr', 'de'):
    strings = (app / f'{locale}.lproj/Localizable.strings').read_text()
    assert all(f'"{key}" =' in strings for key in expected), locale
print('Mac delayed tooltip scope, cancellation, settings, shared keys and seven locales: OK; actual hover and Apple SDK separate.')
