from pathlib import Path
app = Path(__file__).resolve().parents[1] / "VideoEditApp"
def read(path): return (app / path).read_text()
library = read("Models/ProjectLibrary.swift")
save = library.split("func save(_ project:", 1)[1].split("// 이름 변경", 1)[0]
assert save.index("stageHistory(") < save.index("persistIndex(candidate)") < save.index("projects = candidate")
assert "recoverHistoryTransaction(updated.id)" in save
assert "recoverHistoryTransactions()" in library
persist = read("Views/EditorPersistence.swift")
assert "guard persist() else" in persist and "project = before; history = beforeUndo; redoHistory = beforeRedo" in persist
for file in ["EditorEffects", "EditorColor", "EditorCanvas", "EditorTransitions", "EditorMotion", "EditorVideoEditing", "EditorLayerTools"]:
    assert "guard commitEditorChange(" in read("Views/" + file + ".swift"), file
for file in ["EditorText", "EditorStickers"]:
    assert "guard commitOverlayWorkspace(" in read("Views/" + file + ".swift"), file
video = read("Views/EditorVideoEditing.swift")
assert "compoundStaticChannel = channel" in video
more = video.split("func compoundGroupMore", 1)[1].split("func ungroupCompound", 1)[0]
assert "beginEffectMode" not in more and ".p1Ungroup" in more
# QA-66: a collapsed clip is the target, not an implicit route into its members.
assert "Picker(" not in more and "beginCompoundWorkspace(" not in more and "compoundMoreScope" not in more
assert "mainClipMoreControls(prepare: {})" in more
assert "selectedCompoundScope" in video and "selectedVideoTargets" in video
assert "commitEditorChange(next)" in video
assert "scope.curveSegments(curve, for: segment)" in video and "scope.members.reversed()" in video
assert "next.clips != project.clips" in video
assert "func applyCompoundSmartEdit" in read("Models/Project.swift")
assert "draft.sourceSet" in read("Views/EditorMosaicWorkspace.swift")
assert "style.baseMotion != nil" in read("Media/FrameRenderPipeline.swift")
for panel in ["ReframeKeyListPanel", "StabilizationSettingsPanel"]:
    body = video.split("struct " + panel, 1)[1].split("\n}\n", 1)[0]
    assert "P1DetailWorkspace" in body and "EditorLayerValueSlider" in body and "NavigationStack" not in body
creation = read("Views/EditorMulticamCreation.swift")
assert "EditorWorkspaceHeader" in creation and "EditorLayerValueSlider" in creation and "NavigationStack" not in creation
mosaic = read("Views/EditorMosaicWorkspace.swift")
assert "EditorWorkspaceHeader" in mosaic and "EditorLayerValueSlider" in mosaic and "NavigationStack" not in mosaic
assert "pendingCanvas == canvasDraft" in video
assert "tutorialTipRequest != request" in read("Views/EditorView.swift")
assert "tutorialTipRequest?.topic(in: tutorialTipScope)" in read("Views/EditorView.swift")
print("QA-57 editor commit, compound static style, shared P1 controls and contextual tutorial route checks passed; SDK/device separate.")

assert "@MainActor func destination() -> (String, URL)" in video, "QA-66 compound output URL must be created on the main actor"
