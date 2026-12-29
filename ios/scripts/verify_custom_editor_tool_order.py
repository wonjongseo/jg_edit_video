#!/usr/bin/env python3
"""QA-53: stable IDs, catalog ownership, preferences and editor routing."""
from pathlib import Path
import re
import xml.etree.ElementTree as ET
import random

ios = Path(__file__).resolve().parents[1]
views = ios / "VideoEditApp/Views"
android = ios.parent / "android/app/src/main"
kotlin = android / "java/com/jongseowon/frameeditor"
order = (views / "EditorToolOrder.swift").read_text()
editor = (views / "EditorView.swift").read_text()
video = (views / "EditorVideoEditing.swift").read_text()
layers = (views / "EditorLayerTools.swift").read_text()
audio = (views / "EditorAudio.swift").read_text()
home = (views / "HomeView.swift").read_text()
android_order = (kotlin / "EditorToolOrder.kt").read_text()
main = (kotlin / "MainActivity.kt").read_text()
advanced = (kotlin / "AdvancedEditorTools.kt").read_text()

def between(source, first, last):
    return source.split(first, 1)[1].split(last, 1)[0]

groups = between(order, "enum EditorToolOrderGroup:", "var id:")
assert re.findall(r"\bcase\s+([^\n]+)", groups)[0].split(", ") == [
    "global", "mainVideo", "textCreation", "text", "sticker", "audio", "videoLayer", "pipVideo", "drawing"]
catalog = between(order, "static let groups:", "static func items")
assert ".global: EditorVideoMenuCatalog.globalTools.map" in catalog
assert '.mainVideo: [photoDuration, extra(.editCompoundMembers' in catalog
assert 'extra(.multiSelect, .p1MultiSelect' in catalog
assert 'ForEach(toolOrder.items(.mainVideo))' in video
assert 'tool != .delete || compoundInternalGroup != nil' in video
assert ".pipVideo: [photoDuration] + video" in catalog
assert ".text: Array(textTools.prefix(1)) + [extra(.splitText, .split," in catalog and "+ Array(textTools.dropFirst()) + [duplicate, delete, more]" in catalog
expected = {
    "textCreation": ["autoCaptions", "translateCaptions", "importSrt", "exportSrt"],
    "sticker": ["changeSticker", "splitSticker", "transformSticker", "animateSticker", "trackSticker"],
    "audio": ["splitAudio", "speedAudio", "volumeAudio", "fadeAudio", "unlink", "relink", "voiceNoise"],
    "videoLayer": ["addPip", "layout", "manageLayers"],
    "drawing": ["splitDrawing", "editDrawing", "transformSticker", "animateSticker", "drawingKeyframes"],
}
for group, ids in expected.items():
    part = re.split(r"\n\s*\.\w+:|\n\s*\]", catalog.split(f".{group}:", 1)[1], maxsplit=1)[0]
    assert re.findall(r"extra\(\.(\w+),", part) == ids, group
    if group == "drawing":
        # Drawing uses a direct keyframe entry and a single More action.
        assert re.fullmatch(
            r"\s*\[\s*extra\([^)]*\)\s*(?:,\s*extra\([^)]*\)\s*){4},\s*more\s*\]\s*", part
        ), "drawing must contain exactly five direct tools followed by More"
        drawing_routes = between(layers, "private func drawingContextualActions", "private func orderedOverlayAction")
        assert "ForEach(toolOrder.items(.drawing))" in drawing_routes
        assert "case .extra(.drawingKeyframes):" in drawing_routes
        assert "beginMotionEditor(target: .overlay(item.id))" in drawing_routes
        assert "case .extra(.more):" in drawing_routes
        assert "contextualMoreTrack = .overlay(item.id)" in drawing_routes

assert '"primary." + tool.rawValue' in order and '"video." + tool.rawValue' in order and '"text." + tool.rawValue' in order
assert "JSONDecoder().decode([String: [String]].self" in order and "JSONEncoder().encode(updated)" in order
assert "seen.insert(id).inserted" in order and "ordered + catalog.filter" in order
assert '@AppStorage(EditorToolOrder.preferenceKey)' in editor
assert '.onChange(of: toolOrderData, initial: true)' in editor
assert "for item in toolOrder.items(.global)" in video and "ForEach(rows)" in video and "chooseTool(title)" in video
assert "selectedVideoDelete), selectedTrack == nil, let clip" in video
assert "ForEach(toolOrder.items(layer == nil ? .mainVideo : .pipVideo))" in video
assert "clip.isStillImage || isLegacyPhotoCandidate(clip)" in video
assert "performSharedVideoTool(tool, clip: clip, layer: layer)" in video
assert "ForEach(toolOrder.items(.videoLayer))" in video
assert "ForEach(toolOrder.items(.textCreation))" in layers
assert "ForEach(toolOrder.items(isText ? .text : .sticker))" in layers
assert "case .extra(.splitSticker):" in layers
assert "splitDrawingOverlay(item)" in layers
assert "SubtitleTranslationSupport.isAvailable" in layers
assert "ForEach(toolOrder.items(.audio))" in audio
assert "if !linked, let owner = project.detachedOriginalOwner(for: cue)" in audio
assert "NavigationLink { EditorToolOrderSettingsView() }" in home
assert ".onMove { from, to in" in order and ".environment(\\.editMode, .constant(.active))" in order
assert "stored = Data()" in order and "data(replacing: group, with: nil)" in order
assert "EditorToolOrder.swift in Sources" in (ios / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
assert len(re.findall(r"@AppStorage\(EditorToolOrder.preferenceKey\)", order)) == 2
assert "editor.tools.customOrder.v1" in android_order
assert "private val resolved" in android_order
assert "(migrated.mapNotNull(byID::get) + defaults).distinct()" in android_order
assert '"ALIGNMENT" -> AndroidToolbarTool.TEXT_BOX.name' in android_order
assert '"KEYFRAMES", "TIME" -> AndroidToolbarTool.TEXT_ADVANCED.name' in android_order
assert "AndroidToolOrderDialog(toolOrder" in main
assert "AndroidToolOrder.decode(preferences.getString(" in main
assert "putString(AndroidToolOrder.PREFERENCE_KEY, order.encode())" in main
assert main.count("AdvancedEditorTools(project, selected, playhead, repository, toolOrder") == 1
assert "editorContent=normalWorkspace" in main
assert main.count("toolPanel(project, selected, activeTool, toolOrder") == 2
assert "toolOrder.items(if (draft.sticker) AndroidToolOrderGroup.STICKER else AndroidToolOrderGroup.TEXT)" in main
assert "if(contextual)toolOrder.items(AndroidToolOrderGroup.VIDEO)else toolOrder.items(AndroidToolOrderGroup.GLOBAL)" in advanced
assert "items.forEach { entry ->" in advanced
assert "onBasicAction(entry)" in advanced
assert main.count('contextual = activeTool == "편집"') + main.count('contextual=activeTool=="편집"') == 1
assert main.count("toolbar()") == 2
assert "toolOrder.items(AndroidToolOrderGroup.GLOBAL)" in advanced
assert "detectDragGestures" in android_order and "change.consume()" in android_order
assert "draft.replacing(active, null)" in android_order
android_defaults = {
    "GLOBAL": "EDIT AUDIO TEXT STICKER PIP FILTER EFFECTS CANVAS CAPTURE DRAWING",
    "VIDEO": "PHOTO_DURATION SPLIT SPEED VIDEO_ROTATE VIDEO_CROP VIDEO_SCALE VIDEO_POSITION VIDEO_OPACITY ANIMATION MASK DUPLICATE MORE DELETE",
    "TEXT": "INPUT STYLE FONT COLOR TEXT_BACKGROUND TEXT_SPACING TEXT_OUTLINE TEXT_SHADOW TEXT_BOX TEXT_ADVANCED ANIMATION",
    "STICKER": "ADJUST ANIMATION KEYFRAMES TIME",
}
for group, ids in android_defaults.items():
    line = next(line for line in android_order.splitlines() if line.strip().startswith(group + "(R.string.tool_order_group_"))
    assert re.findall(r"AndroidToolbarTool\.(\w+)", line) == ids.split()
    assert len(ids.split()) == len(set(ids.split()))
refs = set(re.findall(r"R.string.(tool_order_\w+)", android_order + main + advanced))
for locale in ("values", "values-en", "values-ja", "values-zh-rCN", "values-fr", "values-de", "values-es"):
    keys = {node.attrib["name"]: node.text for node in ET.parse(android / "res" / locale / "tool_order.xml").getroot()}
    assert refs == keys.keys() and all(keys.values()), locale

# Photo duration is conditional on real photo media and reaches the saved model.
assert "AndroidToolbarTool.PHOTO_DURATION && selected?.isImage!=true" in advanced
assert "project.withPhotoDuration(clip.id,seconds)" in advanced
assert "PhotoDurationDialog" in advanced

# New canvas tools must be localized and routed, not merely present in the order.
assert "CANVAS(R.string.parity_canvas)" in android_order
assert "FIT_SIZE(R.string.canvas_framing)" in android_order
assert "R.string.canvas_framing" in advanced
assert 'AndroidToolbarTool.CANVAS -> "비율"' in advanced
assert 'AndroidToolbarTool.FIT_SIZE -> "크기"' in advanced
assert 'CanvasRatioWorkspace(project,repository,playhead.toDouble()' in advanced
assert 'if(commit(draft)){tool=null;true}else false' in advanced
assert 'draft=draft.copy(fillCanvas=it=="fill")' in advanced
for locale in ("values", "values-en", "values-ja", "values-zh-rCN", "values-fr", "values-de", "values-es"):
    keys = {node.attrib["name"]: node.text for node in ET.parse(android / "res" / locale / "parity_canvas.xml").getroot()}
    assert all(keys.get(key) for key in ("parity_canvas", "parity_size", "parity_original", "parity_apply", "parity_fit", "parity_fill")), locale

# Added Android tools must lead to the actual existing renderer, not placeholder menus.
assert 'TEXT(R.string.parity_ui_text)' in android_order
assert 'FILTER(R.string.parity_ui_filter)' in android_order
assert 'MOSAIC(R.string.parity_ui_mosaic)' in android_order
assert 'AndroidToolbarTool.TEXT -> TextButton' in advanced and 'onText()' in advanced
assert 'AndroidToolbarTool.FILTER -> "필터"' in advanced
assert 'AndroidToolbarTool.MOSAIC -> "모자이크"' in advanced
assert 'AndroidFilterGrid(draft.filter,source=filterSample){draft=draft.copy(filter=it,lutFile=null)}' in advanced
assert 'FilterModeThumbnail(source,id,' in advanced
assert 'draft = draft.copy(mosaic = it)' in advanced
assert 'parity_completion_mosaic_full' in advanced
assert 'advanced_tracking_notice' in advanced and 'pendingTracking' in advanced and 'advanced_approve_tracking' in advanced
assert 'draft.copy(mosaicRegions=' in advanced
codec = (kotlin / "data/EditorFeatureCodec.kt").read_text()
composition = (kotlin / "media/ProjectComposition.kt").read_text()
assert 'put("mosaicRegions"' in codec and 'mosaicRegions = json.optJSONArray' in codec
assert 'a.mosaicRegions.take(8)' in composition and 'MosaicEffect(it.strength,it,clip.start,clip.speed,clip.timeMap)' in composition
parity_refs = set(re.findall(r"R.string.(parity_ui_\w+)", android_order + main + advanced + (kotlin / "SharedAudioLibrary.kt").read_text()))
for locale in ("values", "values-en", "values-ja", "values-zh-rCN", "values-fr", "values-de", "values-es"):
    keys = {node.attrib["name"]: node.text for node in ET.parse(android / "res" / locale / "parity_ui.xml").getroot()}
    assert parity_refs <= keys.keys() and all(keys.values()), locale
assert (android.parent / "androidTest/java/com/jongseowon/frameeditor/AndroidUiParityTest.kt").is_file()

# 참조 정규화 모델: 저장 순서는 보존, 삭제/중복 제외, 신규 항목은 마지막에 추가.
# 실제 플랫폼 구현의 단위 테스트는 SDK 환경에서 별도 실행한다.
rng = random.Random(53)
count = 0
for ids in android_defaults.values():
    defaults = ids.split()
    for _ in range(256):
        stored = rng.choices(defaults + ["obsolete"], k=rng.randrange(0, 2*len(defaults)+1))
        known = list(dict.fromkeys(x for x in stored if x in defaults))
        normalized = known + [x for x in defaults if x not in known]
        assert sorted(normalized) == sorted(defaults)
        assert normalized[:len(known)] == known
        assert list(dict.fromkeys(normalized + defaults + ["NEW"])) == normalized + ["NEW"]
        count += 1
tests = (ios / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
assert "testToolOrderPreservesIndependentGroupsAndRestoresDefaults" in tests
assert "testToolOrderRemovesUnknownAndDuplicateIDsAndAppendsAddedTools" in tests
assert (android.parent / "test/java/com/jongseowon/frameeditor/EditorToolOrderTest.kt").is_file()
print(f"QA-53 all tool-order groups, default ownership, settings routes, 7 Android locales, {count} reference order cases and unit test registration: OK; platform runtime separate.")
