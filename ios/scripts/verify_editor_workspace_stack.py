"""QA-62: 편집기 진입의 실제 타입 경계, 일반 도구 및 홈 목적지 회귀."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[1]
view = root / "VideoEditApp/Views"
video = (view / "EditorVideoEditing.swift").read_text()
layout = (view / "EditorTimelineLayout.swift").read_text()
home = (view / "HomeView.swift").read_text()
test = (root / "VideoEditAppTests/EditorPerformanceTests.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()
media = (view / "EditorMediaServices.swift").read_text()

def boundary(source, name):
    assert re.search(r"@inline\(never\)\s+(?:private )?func " + name + r"\(", source), name
for name in ("standardToolPanel", "standardToolPanelContent", "standardToolPanelFrame", "toolPanel",
             "generalToolPanel", "toolNavigation", "globalToolRows", "performGlobalTool",
             "compoundSelectionContent", "compoundAdjustmentContent", "compoundGroupContent",
             "advancedVisualToolContent", "inlineMainDraftContent", "mainToolContent",
             "audioToolContent", "legacyAudioToolContent", "overlayToolContent",
             "pipToolContent", "textCreationToolContent", "layerManagementToolContent",
             "overlayOptionToolContent", "pipOptionToolContent", "standardRoutedToolContent",
             "dedicatedTrackWorkspace", "dedicatedTrackPreview", "mainClipPanel", "mainClipActionsContent",
             "mainClipDetailContent", "mainClipMoreContent"):
    boundary(video, name)
for name in ("responsiveWorkspace", "workspaceGeometryContent", "wideWorkspace", "standardWorkspace",
             "workspacePreviewBase", "workspacePreviewContent", "workspaceTransportContent",
             "workspaceTimelineContent", "workspaceTopBar", "workspaceUpperContent",
             "workspaceLowerContent", "workspaceSideContent"):
    boundary(layout, name)
for name in ("makeEditor", "editingLifecycle"):
    boundary(home, name)
assert "func standardToolPanel(height: CGFloat) -> AnyView" in video
assert "let content = standardToolPanelContent()" in video
assert "return standardToolPanelFrame(content, height: height)" in video
assert "func toolPanel() -> AnyView" in video and "case .navigation: return generalToolPanel()" in video
assert "for item in toolOrder.items(.global)" in video
assert "EditorVideoMenuCatalog.isApplied(title, clip: clip, canvas: canvas)" in video
assert "if let group = selectedCompoundGroup { deleteCompound(group) } else { removeClip(clip) }" in video
toolbar = video.split("private struct EditorGlobalToolNavigation: View", 1)[1].split("// 편집 상태는", 1)[0]
assert "ForEach(rows)" in toolbar and "EditorGlobalToolTile(row: row, action: action)" in toolbar
assert "EditorView" not in toolbar and "EditorToolScrollMemoryBridge(memory: memory" in toolbar
assert ".tutorialHighlight(row.highlighted)" in toolbar and ".disabled(!row.enabled)" in toolbar
assert "HomeEditorDestination(project: project, onEditingChanged:" in home
assert "route.project = reopened" in test and "route.project = nil" in test
assert "XCTAssertNil(globalToolProbe(in: host.view))" in test
assert "XCTAssertFalse(appeared" in test and "try XCTUnwrap(globalToolProbe(in: host.view)" in test
assert "editor-phone-runtime-sdk:" in workflow and 'startswith("iPhone")' in workflow
assert "generic/platform=iOS' CODE_SIGNING_ALLOWED=NO" in workflow
assert "fix/apple-editor-workspace-stack" in workflow and "-configuration 'Development Lite'" in workflow
assert "try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)" in media
assert "defer { try? FileManager.default.removeItem(at: work) }" in media
assert "ExtAudioFileCreateWithURL" in media and "ExtAudioFileDispose" in media
assert 'remaining.contains(where: { $0.hasPrefix("rnnoise_") })' in test
print("QA-62 home/editor/tool type boundaries, native toolbar probe, optimized phone and iPad CI, CAF scratch ownership: static OK.")
