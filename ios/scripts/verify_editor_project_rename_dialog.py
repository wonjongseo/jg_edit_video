#!/usr/bin/env python3
"""QA-02a: editor project rename presentation must survive workspace relayout."""
from pathlib import Path

editor = (Path(__file__).resolve().parents[1] / "VideoEditApp/Views/EditorView.swift").read_text()
presenter = editor.split("private func editorMediaContent(", 1)[1].split("private func ", 1)[0]
button = editor.split("var projectNameButton: some View {", 1)[1].split("func saveProjectName()", 1)[0]
pipeline = editor.split("private func makeEditorContent()", 1)[1].split("private func ", 1)[0]
save = editor.split("func saveProjectName()", 1)[1].split("var topBar:", 1)[0]
assert editor.count(".alert(AppString.renameProject.localized") == 1
assert ".background {\n            Color.clear.frame(width: 1, height: 1)\n                .alert(AppString.renameProject.localized, isPresented: $showProjectNameEditor)" in presenter
assert "content = editorMediaContent(content)" in pipeline
assert "TextField(AppString.projectName.localized, text: $projectNameDraft)" in presenter
assert "Button(AppString.cancel.localized, role: .cancel) {}" in presenter
assert "Button(AppString.save.localized) { saveProjectName() }" in presenter
assert ".disabled(projectNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)" in presenter
assert ".alert(" not in button
assert "projectNameDraft = project.name" in button and "showProjectNameEditor = true" in button
assert "pausePlayback()" in button
assert "guard !name.isEmpty, name != project.name" in save
assert save.index("pushUndo()") < save.index("project.name = name") < save.index("persist()")
print("QA-02a editor rename stable presentation and save contract: OK; device interaction separate.")
