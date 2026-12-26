#!/usr/bin/env python3
"""QA-37 source/routing checks; the Swift fixtures and Translation model need Apple SDK."""
from pathlib import Path

ios = Path(__file__).resolve().parents[1]
app = ios / "VideoEditApp"
model = (app / "Models/SubtitleModels.swift").read_text()
overlay = (app / "Models/OverlayModels.swift").read_text()
sheet = (app / "Views/EditorSubtitleViews.swift").read_text()
editor = (app / "Views/EditorView.swift").read_text()
tools = (app / "Views/EditorLayerTools.swift").read_text()
timeline = (app / "Views/EditorTimeline.swift").read_text()
tests = (ios / "VideoEditAppTests/ProjectModelTests.swift").read_text()

# Optional metadata only: legacy group IDs remain valid and are not guessed.
assert "var subtitleTranslationSourceID: UUID? = nil" in overlay
assert "copy.subtitleTranslationSourceID = item.id" in model
assert "copy.subtitleTranslationGroup = group" in model
assert "copy.textTrackID = translatedRow" in model
assert "groupRows[row] ?? UUID()" in model
assert "item.subtitleRole != \"source\", item.subtitleRole != \"caption\"" in model
assert "original.interval(duration: duration) == member.interval(duration: duration)" in model
assert "Set(sources.map(\\.id)).count == sources.count" in model
assert "SubtitleTranslationPolicy.validResults" in model
assert "return current.filter { !ids.contains($0.id) }" in model
assert "case .ungroup: copy.subtitleTranslationGroup = nil" in model
assert "default: guard !group.anyLocked else { return nil }" in model

# Actual input to the on-device translator is one joined window, not merely a batch
# of independent requests. Every response boundary must validate before staging.
window = model.split("struct SubtitleContextWindow", 1)[1].split("struct SubtitleTranslationGroup", 1)[0]
for term in ("maxItems = 6", "maxUTF8Bytes = 3600", "maxGap = 2.0",
             "Dictionary(grouping: items)", "knownLanguages.count <= 1", "gap < -0.000001",
             "Self.canMark(value)", "range(of: Self.marker(index)", "result[items[index].id] = value"):
    assert term in window, term
run = sheet.split("private func translate(_ session:", 1)[1].split("private func cancelRequest()", 1)[0]
assert 'SubtitleContextWindow.plan(batch.filter { SubtitleLineLayout.lines($0.text ?? "").count == 1 }, rows: rows' in run
assert 'let multiline = batch.filter { SubtitleLineLayout.lines($0.text ?? "").count > 1 }' in run
assert "session.translate(line)" in run
assert "translatedLines.append(line); continue" in run
assert 'translatedLines.joined(separator: "\\n")' in run
assert 'SubtitleLineLayout.singleLine(results[item.id] ?? "")' in run
assert run.index("translatedLines.joined") < run.index("SubtitleContextWindow.plan")
assert "testTranslationLineLayoutPreservesExplicitEmptyLines" in tests
assert "session.translate(marked)" in run
assert run.index("window.decode(response.targetText)") < run.index("results.merge(matched)")
assert "translateIndividually(window.items, session: session, attempt: attempt)" in run
assert "activeAttempt == attempt" in run and "Task.checkCancellation()" in run
assert "session.translate(batch: requests)" in run
assert "clientIdentifier: $0.id.uuidString" in run
assert "batch.allSatisfy" in run and "ready = true; activeAttempt = nil" in run
assert "onApply(requested, translated, options)" in sheet
assert "private var useContext = true" in sheet

# Apply must be visible without scrolling a long result list, and invalid results cannot commit.
translation = sheet.split("struct SubtitleTranslationView: View", 1)[1].split("private struct SubtitleTranslationTaskHost", 1)[0]
form = translation.split("private var translationForm:", 1)[1].split("private var translationFooter:", 1)[0]
footer = translation.split("private var translationFooter:", 1)[1].split("private var setup:", 1)[0]
assert "applyToTimeline" not in form
assert "Divider()\n                translationFooter" in translation
assert "applyToTimeline" in footer and ".disabled(!canApplyTranslation)" in footer
assert "guard canApplyTranslation else { return }" in translation
android = ios.parent / "android/app/src/main/java/com/jongseowon/frameeditor"
android_sheet = (android / "SubtitleTools.kt").read_text().split("internal fun TranslationDialog", 1)[1]
assert "LazyColumn(Modifier.weight(1f).fillMaxWidth()" in android_sheet
assert "items(result,key={it.id})" in android_sheet and "result.take(30)" not in android_sheet
assert android_sheet.index("items(result,key={it.id})") < android_sheet.index("TranslationApplyFooter(enabled = canApply)")
assert "selectedIds" in android_sheet and "translationSource" in android_sheet and "translationTarget" in android_sheet
assert "TranslationApplyFooter(enabled = canApply)" in android_sheet
assert "confirmButton = {}" in android_sheet
assert "result.all { it.text.isNotBlank() }" in android_sheet
assert "project.applyTranslation(originals,result.map{it.text},target,keepOriginal,group)" in android_sheet
assert "if(updated==null||!save(updated))" in android_sheet
android_groups = (android / "model/SubtitleGroups.kt").read_text()
assert "retranslationSources(group)" in android_groups
assert "subtitleSourceId=item.id" in android_groups
assert "permitsTrackEdit(it)" in android_groups
assert "SubtitleTranslationEngine.translate" in android_sheet

# All destructive group mutations share a single undo/persistence boundary, and
# an index failure restores both editor data and undo/redo state.
commit = tools.split("private func commitSubtitleOverlays(", 1)[1].split("func openSubtitleGroups", 1)[0]
assert commit.index("pushUndo()") < commit.index("project.overlays = next") < commit.index("let saved = persist()")
assert commit.count("pushUndo()") == 1
assert "project = before; history = beforeUndo; redoHistory = beforeRedo" in commit
assert "if !saved && library.indexSaveFailed" in commit
assert "SubtitleGroupPolicy.replacing" in tools
assert "SubtitleGroupPolicy.applying" in tools
assert "group.exportCues(duration: project.duration)" in tools
assert "showSubtitleGroups = false" in tools
assert "private func editorSubtitlePresentationContent(_ content: AnyView) -> AnyView" in editor
assert "SubtitleGroupManager(items: project.canvasOverlays" in editor
assert "openSubtitleTranslation(replacementGroup: group)" in editor
assert "!showSubtitleGroups" in timeline
# Group management must exist outside the Apple Translation availability fence.
assert sheet.index("#endif\n\n// 번역 모델") < sheet.index("struct SubtitleGroupManager")

for name in (
    "testContextWindowsKeepTrackLanguageTimeAndScopeBoundaries",
    "testContextWindowBoundedAndRejectsChangedOrAmbiguousMarkers",
    "testTranslationGroupsTrackSourceIDsAndKeepOriginalRowsSeparate",
    "testGroupActionsAreAtomicAndProtectOriginalsAndOtherGroups",
    "testGroupRetranslationReplacesOnlyTextsAndRejectsStaleOrAmbiguousSources",
    "testGroupRetranslationUsesIdentityRatherThanResultOrder",
    "testLegacyTranslationGroupsDoNotGuessOriginalLinksAndCanBeManaged",
):
    assert "func " + name + "(" in tests, name

print("QA-37 context batching, UUID mapping, fallback, group isolation and persistence routing passed; Apple runtime/XCTest remain separate.")
