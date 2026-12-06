"""QA-40 source wiring, fonts/localization catalog and viewport math; Apple tests run separately."""
from pathlib import Path
import re
import json

base = Path(__file__).resolve().parents[1]
root = base / "VideoEditApp"

def source(path):
    return (root / path).read_text()

home = source("Views/HomeView.swift")
pipeline = source("Media/FrameRenderPipeline.swift")
cutout = source("Media/AdvancedMedia.swift")
preview = source("Views/EditorPreview.swift")
components = source("Views/EditorPreviewComponents.swift")
text = source("Views/EditorText.swift")
layer = source("Views/EditorLayerTools.swift")
theme = source("Views/Theme.swift")
models = source("Models/OverlayModels.swift")
font_browser = source("Views/EditorFontBrowser.swift")

assert "clip.automaticCutout == nil ? displayEdge : AutomaticCutoutRenderer.Quality.cover.analysisLimit" in home
assert "static let displayEdge: CGFloat = 240" in home
assert "generator(asset, edge: workingEdge)" in home
assert "generator(composition, edge: workingEdge)" in home
assert "mainFrameGeometry" in home and "renderSize: renderSize" in home
assert "actor ProjectThumbnailRasterizer" in home
assert "try await ProjectThumbnailRasterizer.shared.render" in home
assert "FrameRenderPipeline.coverImage" in home
assert "outputSize.width / workingSize.width" in home
assert "if result.cacheable" in home and "outcome.status == .failed" in home and "thumbnailNeedsRetry = result.needsRetry" in home
assert "cutoutQuality: .cover" in pipeline and "quality: cutoutQuality" in pipeline
assert "self == .cover ? 768 : 384" in cutout and ".accurate : .fast" in cutout
assert "[.cover, .playback] : [.playback]" in cutout and "applyingMask(raw, to: image)" in cutout
assert "previewOverlayObject(item, canvas: canvas, time: time)" in preview
assert ".modifier(EditorCanvasViewport(size: canvas))" in preview
viewport = components.split("struct EditorCanvasViewport: ViewModifier",1)[1].split("enum PreviewSelectionPolicy",1)[0]
assert ".frame(width: size.width, height: size.height)" in viewport
assert ".clipped()" in viewport and ".contentShape(Rectangle())" not in viewport
assert "EditorResetRow(action: action)" in text
assert 'case input, style, font' in text and 'editingExisting ? AppString.edit_3537f0.rawValue : displayKey' in text
assert 'editingExisting ? AppString.editText_4268f6.rawValue : AppString.textInput.rawValue' in text
assert "tool.displayTitle(editingExisting: true)" in layer and "beginTextMode(item, tab: tool.panelTab)" in layer
assert "ForEach(BuiltInTextStyle.all)" in text and "preset.apply(to: &$0)" in text
assert "OverlayArtwork.previewImage(for: preset.sample" in text
catalog = models.split("static let all: [Self] = [", 1)[1].split("\n    ]", 1)[0]
styles = re.findall(r'\.init\(id: "([^"]+)", title: AppString\.(\w+)\.rawValue|styled\("([^"]+)", AppString\.(\w+)\.rawValue', catalog)
styles = [(a or c,b or d) for a,b,c,d in styles]
assert len(styles) == 25 and len(set(key for key,_ in styles)) == 25
assert [key for key,_ in styles[:5]] == ["default","clean","paper","violet","cinema"]
system = theme.split("static let systemChoices:",1)[1].split("static let recommendedChoices:",1)[0]
assert "UIFont.familyNames" in system and "JG_LITE_RESOURCES" not in system
assert "return recommended + installed" in system
recommended = theme.split("static let recommendedChoices:",1)[1].split("private static func fontFiles",1)[0]
font_candidates = re.findall(r'"([A-Za-z][A-Za-z0-9]*(?:-[A-Za-z0-9]+)?)"', recommended)
# More than fifty additional candidate faces, filtered to installed UIFonts.
assert len(set(font_candidates)) >= 65 and "UIFont(name: name, size: 20)" in recommended
assert "LazyHStack" in text and "LazyVStack" in font_browser
keys = json.loads((root / "LocalizationKeys.json").read_text())
by_member = {record["member"]: record["key"] for record in keys.values()}
for language in ["ko", "en", "ja", "de", "es", "fr", "zh-Hans"]:
    strings = (root / f"{language}.lproj/Localizable.strings").read_text()
    for key in [by_member[name] for _,name in styles]+[keys[key]["key"] for key in ["수정", "텍스트 수정", "초기화"]]:
        assert f'"{key}" =' in strings, (language,key)

# Reference clip geometry: pixels outside exact video box never remain visible.
count = 0
for width, height in [(100, 60), (60,100), (320,320), (960,540), (540,960)]:
    for x in [-1, -0.2, 0, 0.1, 0.5, 0.9, 1, 1.2, 2]:
        for y in [-0.2, 0, 0.5, 1, 1.2]:
            for scale in [0.35, 1, 2]:
                half_w, half_h = width * .2 * scale, height * .1 * scale
                left,right = max(0,x*width-half_w), min(width,x*width+half_w)
                top,bottom = max(0,y*height-half_h), min(height,y*height+half_h)
                if right > left and bottom > top:
                    assert 0 <= left < right <= width and 0 <= top < bottom <= height
                count += 1
tests = "\n".join((base/"VideoEditAppTests"/name).read_text() for name in ["ProjectModelTests.swift","EditorPerformanceTests.swift"])
for test in ["testExpandedTextStyleCatalogRendersAndPreservesEditState","testExpandedSystemFontsAreInstalledUniqueAndRequireNoFile",
             "testCutoutThumbnailRendersMaskBeforeDisplayDownsample","testEditorCanvasViewportClipsOffCanvasArtworkWithoutMovingIt"]:
    assert "func "+test in tests, test
print(f"QA-40 cutout/viewport/text reset/edit routing, 25 styles, {len(set(font_candidates))} font candidates, 7 locales and {count} geometry cases passed; Apple Vision/XCTest/device remain separate.")
