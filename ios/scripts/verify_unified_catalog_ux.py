#!/usr/bin/env python3
"""QA-10/QA-12/QA-14/QA-17b: 공통 카탈로그 탐색과 기존 편집 경로."""
from pathlib import Path
import json
import re

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
views = app / "Views"
theme, color, effect, sticker, audio, components, editor, layout, sample = [
    (views / name).read_text(encoding="utf-8") for name in (
        "Theme.swift", "EditorColor.swift", "EditorEffects.swift", "EditorStickers.swift",
        "EditorAudio.swift", "EditorAudioComponents.swift", "EditorView.swift",
        "EditorTimelineLayout.swift", "EditorSampleComponents.swift")
]
workflow = (ios.parent / ".github/workflows/apple-localization.yml").read_text(encoding="utf-8")
tests = (ios / "VideoEditAppTests/EditorPerformanceTests.swift").read_text(encoding="utf-8")
for source in (color, effect, sticker, audio):
    assert "EditorCatalogBar(" in source
    assert "EditorCatalogCardChrome(selected: selected" in source
    assert "toggleCatalogExpansion(" in source or "toggleCatalogExpansion(" in effect
for source in (color, sticker):
    assert "LazyVGrid" in source
    assert "EditorCatalogMetrics.columns(width: width" in source
for source in (color, effect, sticker):
    assert "EditorCatalogEmptyState" in source
assert "LazyVStack(spacing: EditorCatalogMetrics.gap)" in effect
assert "LazyVGrid" not in effect
assert "colorCatalogFooter" in color and "colorStrengthControl" in color
assert "changeColorScope(all: true)" in color and "colorScopeSheet = true" in color
assert "colorSelectedPanel()" in color and "makeColorAdjustmentContent()" in color
assert "autoplay: fxSampleAutoplay && selected && focused" in effect and "catalogTile: true" in effect
assert "catalogTile ? nil : EditorPlatformUI.sample(124)" in sample
assert "chooseEffect(entry.id)" in effect and "beginAdditionalEffect()" in effect
assert "showAppliedEffects()" in effect and "returnToEffectBrowser()" in effect
assert "Text(FrameLocalization.text(entry.detail))" in effect
assert "stickerThumbnail(entry)" in sticker and "entry.apply(to: &item)" in sticker
assert "EditorCatalogFavoriteButton" in color and "EditorCatalogFavoriteButton" in sticker
assert "EditorCatalogFavoriteButton" in audio
assert "AudioEditorTab.sources" in audio and "var audioAddHome: some View" in audio
assert "LazyVStack(alignment: .leading" in audio and "EditorAudioCatalogScrollBridge(memory: browseMemory, key: key)" in audio
assert "playAudioAudition(entry)" in audio and "insertAudioAsset(entry)" in audio
assert "toggleAudioFavorite(entry.id)" in audio and "stopAudioAudition()" in audio
assert "expandedCatalogPages: Set<String>" in editor
assert "catalogPanelFractions: [String: Double]" in editor
assert "landscape ? 0.66 : 0.74" in theme
assert 'page + (landscape ? ".side" : ".stack")' in theme
assert "catalogPriority ? 0.88" in components
assert "maximum: sticker ? 12 : 2" in theme
assert "EditorCatalogMetrics.columns(width: width)" in color
assert "draft.toggleCatalogEffect(kind)" in effect
assert "draft.choose(kind, replacing: replacing)" in effect
assert "effectDraft?.effects.contains(where: { $0.kind == entry.id })" in effect
assert 'Label(AppString.addEffect.localized' not in effect
assert 'checkmark.circle.fill' in effect
assert "effectBrowseID = nil" in effect
model = (app / "Models/VideoEffectDraft.swift").read_text(encoding="utf-8")
assert "mutating func toggleCatalogEffect" in model
assert "effects.removeAll { $0.kind == kind }" in model
assert "return choose(kind)" in model
assert "EditorCatalogMetrics.columns(width: width, sticker: true)" in sticker
for source in (effect, sticker, audio):
    assert "catalogPriority: page != nil" in source
    assert "defaultFraction: catalogDefaultFraction(page" in source
assert "if effectAppliedTab { tabs }" in effect
assert "stickerCollectionTools" in sticker and "stickerTab != .collection" in sticker
assert "flat: true" in audio
assert "catalogSplitFraction" in theme and "saveSharedDetailFraction(value, landscape: landscape)" in theme
assert "landscapeOverride ?? EditorAdaptiveLayout.isLandscape(size)" in components
assert "macWorkspaceLayout.usesDesktop" in layout and "macWorkspaceLayoutMenu()" in editor
assert "macWorkspaceLayout == .horizontal" in theme
assert "case .soundEffects: beginAudioMode(tab: .effects)" in editor
assert "func testUnifiedCatalogAdaptiveColumnsAndExpansionRuntime" in tests
assert workflow.count("-only-testing:VideoEditAppTests/EditorPerformanceTests/testUnifiedCatalogAdaptiveColumnsAndExpansionRuntime") == 2
manifest = json.loads((app / "LocalizationKeys.json").read_text(encoding="utf-8"))
for member in ("catalogExpandList", "catalogRestorePreview", "macWorkspaceLayout", "macWorkspaceAutomatic",
               "macWorkspaceDesktop", "macWorkspaceHorizontal", "macWorkspaceLayoutHint"):
    key = next(value["key"] for value in manifest.values() if value["member"] == member)
    for language in ("ko", "en", "ja", "zh-Hans", "es", "fr", "de"):
        resource = (app / f"{language}.lproj/Localizable.strings").read_text(encoding="utf-8")
        assert len(re.findall(r'^"' + re.escape(key) + r'"\s*=', resource, re.M)) == 1, (key, language)
print("Unified catalog source contracts passed; SDK/runtime results are separate.")
