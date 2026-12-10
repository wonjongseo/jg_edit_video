"""QA-43: build isolation and placement invariants (not a substitute for device QA)."""
from pathlib import Path
import json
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
assert set(configs) == {"Debug", "Debug Lite", "Development Lite", "Development Lite NoAds", "Release", "Release Lite"}
for name, block in configs.items():
    live = name == "Release"
    bundle = "com.wonjongseo.frame" if live else "com.jongseowon.frameeditor" + (".lite" if "Lite" in name else "")
    expected_mode = "disabled" if name == "Development Lite NoAds" else ("live" if live else "test")
    assert f"FRAME_AD_MODE = {expected_mode};" in block, name
    assert f'FRAME_ADMOB_APP_ID = "{live_app if live else test_app}";' in block, name
    assert f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};" in block, name
    assert '"FRAME_AD_MODE[sdk=macosx*]" = disabled;' in block
    assert f'"FRAME_ADMOB_APP_ID[sdk=macosx*]" = "{test_app}";' in block
scheme = ET.parse(root / "VideoEditApp.xcodeproj/xcshareddata/xcschemes/VideoEditApp-DevelopmentLite.xcscheme")
assert scheme.find("LaunchAction").attrib["buildConfiguration"] == "Development Lite"
noads = ET.parse(root / "VideoEditApp.xcodeproj/xcshareddata/xcschemes/VideoEditApp-DevelopmentLite-NoAds.xcscheme")
for action in ("LaunchAction", "TestAction", "ProfileAction", "AnalyzeAction", "ArchiveAction"):
    assert noads.find(action).attrib["buildConfiguration"] == "Development Lite NoAds"
assert all(entry.attrib["buildForArchiving"] == "NO" for entry in noads.findall(".//BuildActionEntry"))
assert noads.find(".//EnvironmentVariables") is None
# The only app setting difference is the persisted ad mode, not signing, resources or identity.
assert configs["Development Lite NoAds"] == configs["Development Lite"].replace("FRAME_AD_MODE = test;", "FRAME_AD_MODE = disabled;")
assert 'if mode == "test", appID == testAppID' in ads
assert 'return resolve(mode: Bundle.main.object(forInfoDictionaryKey: "FrameAdMode")' in ads
with (app / "Info.plist").open("rb") as f:
    info = plistlib.load(f)
assert info["GADApplicationIdentifier"] == "$(FRAME_ADMOB_APP_ID)"
assert info["FrameAdMode"] == "$(FRAME_AD_MODE)"
ids = [item["SKAdNetworkIdentifier"] for item in info["SKAdNetworkItems"]]
assert len(ids) >= 50 and len(set(ids)) == len(ids)
assert all(re.fullmatch(r"[a-z0-9]{10}\.skadnetwork", value) for value in ids)
assert 'kind = exactVersion; version = 13.13.0;' in project
assert "video.shouldStartMuted = true" in ads and ".startMuted" not in ads
assert 'platformFilter = ios; productRef' in project
assert 'productName = GoogleMobileAds;' in project
assert project.count("FrameAds.swift in Sources") == 2

# Resolve the same checked-in dependency graph on fresh Xcode installations.
lock = json.loads((root / "VideoEditApp.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved").read_text())
assert lock["version"] in (2, 3)
pins = {pin["identity"]: pin for pin in lock["pins"]}
assert set(pins) == {
    "swift-package-manager-google-mobile-ads",
    "swift-package-manager-google-user-messaging-platform",
}
for identity, version, revision in (
    ("swift-package-manager-google-mobile-ads", "13.13.0", "1e305d74a0edcc8d74f7f2cae7a267e36d722ca2"),
    ("swift-package-manager-google-user-messaging-platform", "3.1.0", "13b248eaa73b7826f0efb1bcf455e251d65ecb1b"),
):
    pin = pins[identity]
    assert pin["kind"] == "remoteSourceControl"
    assert pin["location"] == f"https://github.com/googleads/{identity}.git"
    assert pin["state"] == {"version": version, "revision": revision}
# Check the whole project → package → product → target/framework phase chain.
package_ref = re.search(r'([A-F0-9]{24}) /\* XCRemoteSwiftPackageReference [^*]+\*/ = \{\s*isa = XCRemoteSwiftPackageReference;\s*repositoryURL = "([^"]+)";', project)
assert package_ref and package_ref[2] == pins["swift-package-manager-google-mobile-ads"]["location"]
assert re.search(r"packageReferences = \(\s*" + package_ref[1] + r"\s*/\*", project)
product_ref = re.search(r"([A-F0-9]{24}) /\* GoogleMobileAds \*/ = \{\s*isa = XCSwiftPackageProductDependency;\s*package = " + package_ref[1] + r"[^;]*;\s*productName = GoogleMobileAds;", project)
assert product_ref
assert re.search(r"packageProductDependencies = \(\s*" + product_ref[1] + r"\s*/\*", project)
build_ref = re.search(r"([A-F0-9]{24}) /\* GoogleMobileAds in Frameworks \*/ = \{isa = PBXBuildFile; platformFilter = ios; productRef = " + product_ref[1], project)
assert build_ref
phase_ref = re.search(r"([A-F0-9]{24}) /\* Frameworks \*/ = \{\s*isa = PBXFrameworksBuildPhase;\s*buildActionMask = [0-9]+;\s*files = \(\s*" + build_ref[1], project)
assert phase_ref
target = re.search(r"isa = PBXNativeTarget;(?:(?!isa = PBXNativeTarget;).)*?name = VideoEditApp;", project, re.S)
assert target and phase_ref[1] in target[0]
print("QA-43b package pin and target product reference graph: OK")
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
assert 'enabled: !isTutorialPractice && !showExport && !showFullPreview && !textSoftwareKeyboardVisible' in editor
editor_banner = editor.split("AnyView(FrameEditorBannerLayout(size: modeSize,", 1)[1].split("AnyView(responsiveWorkspace(size: available))", 1)[0]
assert "suspended: scenePhase != .active || !editorViewVisible)" in editor_banner
assert "timelineThumbnailWorkBusy" not in editor_banner and "wantsPlayback" not in editor_banner
banner_policy = ads.split("enum FrameAdLayoutPolicy {", 1)[1].split("#if !targetEnvironment(macCatalyst)", 1)[0]
assert "standardBannerSize = CGSize(width: 320, height: 50)" in banner_policy
assert "bannerSpacing: CGFloat = 20" in banner_policy and "minimumEditorHeight: CGFloat = 230" in banner_policy
assert "bannerFits(standardBannerSize, in: size)" in banner_policy
assert "size.height > size.width" not in banner_policy
assert "size.height - banner.height - bannerSpacing >= minimumEditorHeight" in banner_policy
layout = ads.split("struct FrameEditorBannerLayout: View {", 1)[1].split("private struct FrameBannerAdSurface", 1)[0]
assert "if enabled, FrameAdLayoutPolicy.bannerAllowed(size: size), let mode = FrameAdConfiguration.mode" in layout
assert "return (false, AdSizeBanner)" in layout and "FrameAdLayoutPolicy.bannerFits(candidate.size, in: size)" in layout
assert "currentOrientationAnchoredAdaptiveBanner" in layout
assert "content(available).frame(height: available.height)" in layout and "Color.clear.frame(height: spacing).allowsHitTesting(false)" in layout
assert "@State private var reserve" not in layout and "let bannerSuspended = suspended || !ads.ready" in layout
assert "height + spacing <= size.height * 0.16" not in layout
assert "guard !requested, !banner.isHidden, viewIfLoaded?.window != nil, FrameAds.shared.ready" in ads
# Independent geometry samples include phone/tablet, both orientations and a tiny split window.
for width, height, allowed, adaptive in (
    (320, 600, True, False), (390, 750, True, False), (667, 300, True, False),
    (844, 390, True, False), (820, 1080, True, True), (1080, 720, True, True),
    (320, 300, True, False), (319, 720, False, False), (844, 299, False, False)
):
    assert (width >= 320 and height - 50 - 20 >= 230) == allowed
    assert (width >= 600 and height >= 560) == adaptive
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
