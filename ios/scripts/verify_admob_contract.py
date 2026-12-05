"""QA-43: build isolation and placement invariants (not a substitute for device QA)."""
from pathlib import Path
import plistlib
import re
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
project = (root / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
app = root / "VideoEditApp"
views = app / "Views"
ads = (views / "FrameAds.swift").read_text()
home = (views / "HomeView.swift").read_text()
editor = (views / "EditorView.swift").read_text()
export = (views / "ExportSheet.swift").read_text()
test = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()

test_app = "ca-app-pub-3940256099942544~1458002511"
live_app = "ca-app-pub-9712392194582442~4405398726"
configs = {}
for settings, name in re.findall(r"isa = XCBuildConfiguration;\s*buildSettings = \{(.*?)\n\s*\};\s*name = ([^;]+);", project, re.S):
    if "FRAME_AD_MODE =" in settings:
        configs[name.strip('"')] = settings
assert set(configs) == {"Debug", "Debug Lite", "Development Lite", "Release", "Release Lite"}
for name, block in configs.items():
    live = name == "Release"
    bundle = "com.wonjongseo.frame" if live else "com.jongseowon.frameeditor" + (".lite" if "Lite" in name else "")
    assert f'FRAME_AD_MODE = {"live" if live else "test"};' in block, name
    assert f'FRAME_ADMOB_APP_ID = "{live_app if live else test_app}";' in block, name
    assert f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};" in block, name
    assert '"FRAME_AD_MODE[sdk=macosx*]" = disabled;' in block
    assert f'"FRAME_ADMOB_APP_ID[sdk=macosx*]" = "{test_app}";' in block
scheme = ET.parse(root / "VideoEditApp.xcodeproj/xcshareddata/xcschemes/VideoEditApp-DevelopmentLite.xcscheme")
assert scheme.find("LaunchAction").attrib["buildConfiguration"] == "Development Lite"
with (app / "Info.plist").open("rb") as f:
    info = plistlib.load(f)
assert info["GADApplicationIdentifier"] == "$(FRAME_ADMOB_APP_ID)"
assert info["FrameAdMode"] == "$(FRAME_AD_MODE)"
ids = [item["SKAdNetworkIdentifier"] for item in info["SKAdNetworkItems"]]
assert len(ids) >= 50 and len(set(ids)) == len(ids)
assert all(re.fullmatch(r"[a-z0-9]{10}\.skadnetwork", value) for value in ids)
assert 'kind = exactVersion; version = 13.13.0;' in project
assert 'platformFilter = ios; productRef' in project
assert 'productName = GoogleMobileAds;' in project
assert project.count("FrameAds.swift in Sources") == 2
for unit in ("2934735716", "2435281174", "3986624511", "4411468910"):
    assert f"ca-app-pub-3940256099942544/{unit}" in ads
for unit in ("4854001613", "9723184914", "6513346451"):
    assert f"ca-app-pub-9712392194582442/{unit}" in ads
assert 'mode == "live", bundleID == releaseBundle, appID == liveAppID' in ads
assert 'XCTestConfigurationFilePath' in ads and 'FRAME_DISABLE_ADS' in ads
assert 'ConsentInformation.shared.canRequestAds' in ads and 'ConsentForm.loadAndPresentIfRequired' in ads
assert 'window.windowScene?.activationState == .foregroundActive' in ads
assert 'count > 0 ? min(4, count) : nil' in ads
assert 'searchText.isEmpty, let index = FrameAdLayoutPolicy.homeInsertionIndex' in home
assert 'FrameHomeNativeSlot(suspended: !idleHome || syncManualBusy || sync.running || sync.cycleRunning || backup.busy)' in home
assert 'FrameEditorBannerLayout(size: modeSize' in editor
assert 'enabled: !showExport && !showFullPreview && !textSoftwareKeyboardVisible' in editor
assert 'timelineThumbnailWorkBusy)' in editor
assert 'let spacing: CGFloat = 20' in ads and 'size.height > size.width' in ads
assert 'height + spacing <= size.height * 0.16' in ads
assert 'FrameAds.shared.clearPrefetch()' in editor
assert 'guard resultID != nil, delivered, !consumed' in ads
assert export.count('adGate.consume()') == 1 and export.count("presentInterstitial(from:") == 1
assert 'if completed { adGate.recordDelivery(result: resultID) }' in export
assert re.search(r'try await exporter.saveToPhotos\(url\)\s+savedToPhotos = true\s+adGate.recordDelivery', export)
assert re.search(r'guard !Task.isCancelled else \{ return \}\s+adGate.rendered\(\)', export)
assert 'func finishResult(' in export and 'completion()' in ads
assert 'guard ready, generation == prefetchGeneration' in ads
for name in ("testFrameAdConfigurationNeverUsesLiveIDsInDevelopment", "testExportInterstitialConsumesOnlyDeliveredUniqueResults", "testFrameAdLayoutOmitsEmptyHomeAndConstrainedEditor"):
    assert f"func {name}(" in test
print("QA-43 AdMob configuration, placement and delivery contracts: OK")
