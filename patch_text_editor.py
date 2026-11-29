#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Edit Video 텍스트 글꼴 가져오기 수정 (iOS).

기준 저장소: https://github.com/wonjongseo/jg_edit_video.git
기준 커밋: 93493d4345e9fe26a20eea0a24928cf18bf3bc91
사용법 (저장소 루트에서):
    python3 patch_text_font_import_fix.py --check
    python3 patch_text_font_import_fix.py
또는:
    python3 patch_text_font_import_fix.py --repo /path/to/jg_edit_video
    python3 patch_text_font_import_fix.py --reverse
    python3 patch_text_font_import_fix.py --diff

이전 텍스트 UI, 즉시 반영 및 고급 기능 확장 패치가 적용된 상태에 사용하세요.
애니메이션 수정 패치 적용 여부와 관계없이 사용할 수 있습니다.
기존 수정과 충돌하면 아무 파일도 변경하지 않고 종료합니다.
의존성 설치, 네트워크 접속, 커밋/푸시를 하지 않습니다.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

BASE_COMMIT = "93493d4345e9fe26a20eea0a24928cf18bf3bc91"
PATCH = r'''diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index e876731..8bd20dc 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -495,6 +495,52 @@ private struct TrackDrag {
     var delta: Double = 0
 }
 
+// 글꼴 가져오기 전용 요청입니다. 파일 앱을 연 뒤 선택 대상이 바뀌어도 다른 객체에 적용하지 않습니다.
+private struct FontImportRequest: Identifiable {
+    let id = UUID()
+    let projectID: UUID
+    let overlayID: UUID
+}
+
+// 다른 SwiftUI 파일 가져오기 모디파이어와 충돌하지 않도록 전용 UIKit 선택기를 사용합니다.
+private struct FontDocumentPicker: UIViewControllerRepresentable {
+    let onSelect: (URL) -> Void
+    let onCancel: () -> Void
+
+    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
+
+    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
+        // 일부 파일 제공자는 TTF/OTF를 일반 데이터로 보고합니다.
+        // 실제 형식 검증은 파일을 선택한 뒤 CoreText에서 수행합니다.
+        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.font, .data], asCopy: true)
+        picker.allowsMultipleSelection = false
+        picker.delegate = context.coordinator
+        return picker
+    }
+
+    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
+
+    final class Coordinator: NSObject, UIDocumentPickerDelegate {
+        private let parent: FontDocumentPicker
+        private var completed = false
+
+        init(parent: FontDocumentPicker) { self.parent = parent }
+
+        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
+            guard !completed else { return }
+            completed = true
+            if let url = urls.first { parent.onSelect(url) }
+            else { parent.onCancel() }
+        }
+
+        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
+            guard !completed else { return }
+            completed = true
+            parent.onCancel()
+        }
+    }
+}
+
 private struct TextFontBrowser: View {
     let choices: [TextFontChoice]
     let current: CanvasOverlay
@@ -579,8 +625,9 @@ struct EditorView: View {
     @State private var processingPitch = false
     @State private var generatingSpeech = false
     @State private var generatingCaptions = false
-    @State private var showFontImporter = false
-    @State private var fontTargetOverlayID: UUID?
+    @State private var fontImportRequest: FontImportRequest?
+    @State private var pendingFontImportError: String?
+    @State private var fontImportError: String?
     @State private var importedTextFonts: [TextFontChoice] = []
     @State private var showTextFontBrowser = false
     @State private var textColorTarget = "글자색"
@@ -750,38 +797,30 @@ struct EditorView: View {
                 persist()
             } catch { importError = error.localizedDescription }
         }
-        .fileImporter(isPresented: $showFontImporter, allowedContentTypes: [.font]) { result in
-            defer { fontTargetOverlayID = nil }
-            do {
-                let source = try result.get()
-                let access = source.startAccessingSecurityScopedResource()
-                defer { if access { source.stopAccessingSecurityScopedResource() } }
-                guard let id = fontTargetOverlayID,
-                      let index = project.overlays?.firstIndex(where: { $0.id == id }),
-                      project.overlays?[index].locked != true,
-                      !textMode || editingOverlay == id else { return }
-                let ext = source.pathExtension.lowercased()
-                guard ["ttf", "otf"].contains(ext) else { throw ProjectError.cannotReadSelectedMedia }
-                let name = "font_\(UUID().uuidString).\(ext)"
-                let destination = library.projectFile(name, projectID: project.id)
-                try FileManager.default.copyItem(at: source, to: destination)
-                do {
-                    let fontName = try ProjectFont.register(destination)
-                    let choice = TextFontChoice(title: fontName, name: fontName, file: name)
-                    importedTextFonts.append(choice)
-                    if textMode && editingOverlay == id {
-                        // 완료할 때 한 번에 저장하고 취소하면 선택 이전의 서식으로 돌아갑니다.
-                        selectTextFont(choice)
-                    } else {
-                        pausePlayback(); pushUndo()
-                        project.overlays?[index].fontName = fontName
-                        project.overlays?[index].fontFile = name
-                        persist(); refreshPreview()
-                    }
-                } catch { try? FileManager.default.removeItem(at: destination); throw error }
-            } catch { if (error as? CocoaError)?.code != .userCancelled { importError = error.localizedDescription } }
+        .background {
+            // 독립적인 프레젠테이션 호스트에서 글꼴 선택기와 오류창을 표시합니다.
+            Color.clear
+                .frame(width: 1, height: 1)
+                .sheet(item: $fontImportRequest, onDismiss: {
+                    fontImportError = pendingFontImportError
+                    pendingFontImportError = nil
+                }) { request in
+                    FontDocumentPicker(onSelect: { source in
+                        importTextFont(source, request: request)
+                        fontImportRequest = nil
+                    }, onCancel: {
+                        fontImportRequest = nil
+                    })
+                }
+                .alert("글꼴 가져오기 실패", isPresented: Binding(
+                    get: { fontImportError != nil },
+                    set: { if !$0 { fontImportError = nil } }
+                )) {
+                    Button("확인", role: .cancel) { fontImportError = nil }
+                } message: {
+                    Text(fontImportError ?? "")
+                }
         }
-
         .fileImporter(isPresented: $showLUTImporter, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .plainText, .plainText]) { result in
             do {
                 let source = try result.get()
@@ -2802,12 +2841,56 @@ struct EditorView: View {
         }.frame(height: 83).id(textColorTarget)
     }
 
+    private func beginFontImport(for item: CanvasOverlay) {
+        guard item.text != nil, item.locked != true, fontImportRequest == nil else { return }
+        pausePlayback()
+        textFocused = false
+        pendingFontImportError = nil
+        fontImportError = nil
+        fontImportRequest = FontImportRequest(projectID: project.id, overlayID: item.id)
+    }
+
+    private func importTextFont(_ source: URL, request: FontImportRequest) {
+        guard request.projectID == project.id,
+              let index = project.canvasOverlays.firstIndex(where: { $0.id == request.overlayID }),
+              project.canvasOverlays[index].text != nil,
+              project.canvasOverlays[index].locked != true,
+              !textMode || editingOverlay == request.overlayID else {
+            pendingFontImportError = FontImportError.targetChanged.localizedDescription
+            return
+        }
+        do {
+            let directory = library.projectFile("fonts", projectID: request.projectID).deletingLastPathComponent()
+            let choice = try ProjectFont.importFile(source, into: directory)
+
+            // 새로 가져온 글꼴이 가로 목록의 맨 앞에 표시되도록 합니다.
+            importedTextFonts.removeAll { $0.id == choice.id }
+            importedTextFonts.insert(choice, at: 0)
+            if textMode && editingOverlay == request.overlayID {
+                // 서식 선택은 완료 버튼으로 확정하고 취소 시 기존 서식으로 복원합니다.
+                selectTextFont(choice)
+            } else {
+                var overlays = project.canvasOverlays
+                guard let target = overlays.firstIndex(where: { $0.id == request.overlayID }) else {
+                    throw FontImportError.targetChanged
+                }
+                pushUndo()
+                overlays[target].fontName = choice.name
+                overlays[target].fontFile = choice.file
+                project.overlays = overlays
+                persist()
+            }
+        } catch {
+            pendingFontImportError = error.localizedDescription
+        }
+    }
+
     private func selectTextFont(_ choice: TextFontChoice) {
         updateTextDraft { $0.fontName = choice.name; $0.fontFile = choice.file }
     }
 
     private func quickTextFonts(_ item: CanvasOverlay) -> [TextFontChoice] {
-        var choices = ProjectFont.recommendedChoices + importedTextFonts
+        var choices = [TextFontChoice.system] + importedTextFonts + Array(ProjectFont.recommendedChoices.dropFirst())
         if !choices.contains(where: { $0.matches(item) }), let name = item.fontName {
             choices.insert(TextFontChoice(title: name, name: name, file: item.fontFile), at: 1)
         }
@@ -2822,16 +2905,26 @@ struct EditorView: View {
                         .frame(minHeight: 40)
                 }.foregroundStyle(AppTheme.primaryText)
                 Spacer()
-                Button {
-                    fontTargetOverlayID = item.id
-                    showFontImporter = true
-                } label: {
+                Button { beginFontImport(for: item) } label: {
                     Label("글꼴 가져오기", systemImage: "square.and.arrow.down")
                         .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10)
                         .frame(minHeight: 40).foregroundStyle(AppTheme.accent)
                         .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                 }.accessibilityHint("TTF 또는 OTF 파일 선택")
             }.padding(.horizontal, 12).padding(.top, 4)
+            if let name = item.fontName, item.fontFile != nil {
+                let title = importedTextFonts.first(where: { $0.matches(item) })?.title ?? name
+                HStack(spacing: 5) {
+                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
+                    Text("가져온 글꼴 · \(title)").lineLimit(1)
+                    Spacer(minLength: 0)
+                }.font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
+                if ProjectFont.hasMissingLetterGlyphs(in: item.text ?? "", fontName: name) {
+                    Label("이 글꼴에 없는 문자(예: 한글)는 시스템 글꼴로 표시될 수 있어요.", systemImage: "info.circle")
+                        .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
+                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
+                }
+            }
             ScrollView(.horizontal, showsIndicators: false) {
                 HStack(spacing: 8) {
                     ForEach(quickTextFonts(item)) { choice in
@@ -2841,7 +2934,7 @@ struct EditorView: View {
                         }.frame(maxWidth: 140)
                     }
                 }.padding(.horizontal, 12).padding(.vertical, 5)
-            }
+            }.id(importedTextFonts.first?.id ?? "noImportedFonts")
         }
     }
 
@@ -3474,7 +3567,7 @@ struct EditorView: View {
                     Button("日本語") { generateSpeech(for: item, language: "ja-JP") }
                 }.disabled(generatingSpeech || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                 Menu("글꼴") {
-                    Button("글꼴 가져오기") { fontTargetOverlayID = item.id; showFontImporter = true }
+                    Button("글꼴 가져오기") { beginFontImport(for: item) }
                     Button("시스템") { editOverlay(item) { $0.fontName = nil; $0.fontFile = nil } }
                     ForEach(["HelveticaNeue", "Georgia", "Menlo", "AvenirNext-Bold"], id: \.self) { font in
                         Button(font) { editOverlay(item) { $0.fontName = font; $0.fontFile = nil } }
diff --git a/ios/VideoEditApp/Views/Theme.swift b/ios/VideoEditApp/Views/Theme.swift
index 74323df..7ec9698 100644
--- a/ios/VideoEditApp/Views/Theme.swift
+++ b/ios/VideoEditApp/Views/Theme.swift
@@ -17,7 +17,34 @@ struct TextFontChoice: Identifiable, Equatable {
     }
 }
 
+enum FontImportError: LocalizedError {
+    case unsupportedFormat
+    case invalidFont
+    case nameConflict(String)
+    case cannotActivate(String)
+    case targetChanged
+
+    var errorDescription: String? {
+        switch self {
+        case .unsupportedFormat:
+            return "TTF 또는 OTF 글꼴 파일을 선택해 주세요. ZIP 파일은 먼저 압축을 풀어야 합니다."
+        case .invalidFont:
+            return "읽을 수 없는 글꼴 파일입니다. 파일이 손상되었거나 실제 TTF/OTF 형식이 아닐 수 있습니다."
+        case .nameConflict(let name):
+            return "이미 다른 글꼴이 같은 내부 이름(\(name))으로 등록되어 있습니다. 다른 버전 또는 다른 이름의 글꼴 파일을 선택해 주세요."
+        case .cannotActivate(let name):
+            return "글꼴(\(name))을 등록하지 못했습니다. 다른 TTF/OTF 파일을 선택해 주세요."
+        case .targetChanged:
+            return "글꼴을 적용할 텍스트가 변경되었습니다. 텍스트를 다시 선택해 주세요."
+        }
+    }
+}
+
 enum ProjectFont {
+    // 같은 파일을 다시 열면 CoreText에 반복 등록하지 않습니다.
+    @MainActor private static var activatedNames: [URL: String] = [:]
+    @MainActor private static var activatedSources: [String: URL] = [:]
+    private static let supportedExtensions: Set<String> = ["ttf", "otf"]
     // 사용자 글꼴 등록 전에 시스템 목록을 한 번 읽습니다.
     @MainActor static let systemChoices: [TextFontChoice] = {
         var seen = Set<String>()
@@ -45,29 +72,101 @@ enum ProjectFont {
         }
     }()
 
+    private static func fontFiles(in directory: URL) -> [URL] {
+        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
+        return urls.filter {
+            $0.lastPathComponent.hasPrefix("font_") &&
+                supportedExtensions.contains($0.pathExtension.lowercased()) &&
+                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
+        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
+    }
+
     @MainActor static func importedChoices(in directory: URL) -> [TextFontChoice] {
-        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
-        return urls.filter { $0.lastPathComponent.hasPrefix("font_") && ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
-            .sorted { $0.lastPathComponent < $1.lastPathComponent }
-            .compactMap { url in
-                guard let name = try? register(url) else { return nil }
-                return TextFontChoice(title: name, name: name, file: url.lastPathComponent)
-            }
+        fontFiles(in: directory).compactMap { try? importedChoice(at: $0) }
+    }
+
+    @MainActor private static func importedChoice(at url: URL) throws -> TextFontChoice {
+        let name = try register(url)
+        let font = CTFontCreateWithName(name as CFString, 12, nil)
+        let title = CTFontCopyFullName(font) as String
+        return TextFontChoice(title: title.isEmpty ? name : title, name: name, file: url.lastPathComponent)
+    }
+
+    @MainActor static func importFile(_ source: URL, into directory: URL) throws -> TextFontChoice {
+        let ext = source.pathExtension.lowercased()
+        guard supportedExtensions.contains(ext) else { throw FontImportError.unsupportedFormat }
+
+        // 파일 앱의 복사 모드와 보안 범위 URL 모두 지원하며 원본은 변경하지 않습니다.
+        let access = source.startAccessingSecurityScopedResource()
+        defer { if access { source.stopAccessingSecurityScopedResource() } }
+
+        let manager = FileManager.default
+        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
+
+        // 동일한 파일을 중복 복사하거나 같은 글꼴을 반복 등록하지 않습니다.
+        if let existing = fontFiles(in: directory).first(where: { sameFile($0, source) }) {
+            return try importedChoice(at: existing)
+        }
+
+        let destination = directory.appendingPathComponent("font_\(UUID().uuidString).\(ext)")
+        do {
+            try manager.copyItem(at: source, to: destination)
+            return try importedChoice(at: destination)
+        } catch {
+            try? manager.removeItem(at: destination)
+            throw error
+        }
+    }
+
+    private static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
+        let left = lhs.standardizedFileURL.resolvingSymlinksInPath()
+        let right = rhs.standardizedFileURL.resolvingSymlinksInPath()
+        return left == right || FileManager.default.contentsEqual(atPath: left.path, andPath: right.path)
     }
 
     @MainActor static func register(_ url: URL) throws -> String {
-        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
+        let source = url.standardizedFileURL.resolvingSymlinksInPath()
+        guard FileManager.default.fileExists(atPath: source.path) else { throw FontImportError.invalidFont }
+        if let cached = activatedNames[source], UIFont(name: cached, size: 12) != nil { return cached }
+
+        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(source as CFURL) as? [CTFontDescriptor],
               let descriptor = descriptors.first,
-              let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else {
-            throw ProjectError.cannotReadSelectedMedia
+              let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
+              !name.isEmpty else {
+            throw FontImportError.invalidFont
         }
+
         var error: Unmanaged<CFError>?
-        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error), UIFont(name: name, size: 12) == nil {
-            throw error?.takeRetainedValue() as Error? ?? ProjectError.cannotReadSelectedMedia
+        let registered = CTFontManagerRegisterFontsForURL(source as CFURL, .process, &error)
+        // 실패 시에도 CoreText가 반환한 에러 객체의 소유권을 정리합니다.
+        _ = error?.takeRetainedValue()
+        guard UIFont(name: name, size: 12) != nil else {
+            if registered { CTFontManagerUnregisterFontsForURL(source as CFURL, .process, nil) }
+            throw FontImportError.cannotActivate(name)
+        }
+        if !registered {
+            // 같은 PostScript 이름의 시스템 글꼴을 잘못 사용하여 성공으로 표시하지 않습니다.
+            // 이전 등록 파일 또는 실제 글꼴 URL과 내용이 동일할 때만 재사용합니다.
+            let active = CTFontCreateWithName(name as CFString, 12, nil)
+            let activeURL = CTFontCopyAttribute(active, kCTFontURLAttribute) as? URL
+            let knownURL = activatedSources[name]
+            let sameAsRegistered = [knownURL, activeURL].compactMap { $0 }.contains { sameFile($0, source) }
+            guard sameAsRegistered else { throw FontImportError.nameConflict(name) }
         }
+        activatedNames[source] = name
+        activatedSources[name] = source
         OverlayArtwork.clearLayoutCache()
         return name
     }
+
+    @MainActor static func hasMissingLetterGlyphs(in text: String, fontName: String) -> Bool {
+        let font = CTFontCreateWithName(fontName as CFString, 12, nil)
+        let characters = CTFontCopyCharacterSet(font) as CharacterSet
+        // 공백, 이모지, 구두점에 대한 정상적인 대체 글꼴 사용은 경고하지 않습니다.
+        return text.unicodeScalars.contains {
+            CharacterSet.letters.contains($0) && !characters.contains($0)
+        }
+    }
 }
 
 enum AppTheme {
diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index bbf136e..d0b064c 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -4,6 +4,109 @@ import AVFoundation
 @testable import VideoEditApp
 
 final class ProjectModelTests: XCTestCase {
+    @MainActor
+    func testFontImportValidTTFAndOTFReuseAndRejectInvalidFiles() throws {
+        // 테스트용으로 자체 생성한 사각형 글리프 폰트입니다. 외부 글꼴을 포함하지 않습니다.
+        let ttf = try XCTUnwrap(Data(base64Encoded:
+            """
+            AAEAAAAKAIAAAwAgT1MvMkUARCQAAAEoAAAAYGNtYXAAdABcAAABlAAAADxnbHlmKMbx3QAAAdgAAAA0aGVhZCyw8NgAAACs
+            AAAANmhoZWEFegJcAAAA5AAAACRobXR4BtYAAAAAAYgAAAAMbG9jYQANACcAAAHQAAAACG1heHAABQAGAAABCAAAACBuYW1l
+            aXWfRQAAAgwAAAEIcG9zdAAIACQAAAMUAAAAKAABAAAAAQAAhAEIq18PPPUAAQPoAAAAAOV6VoAAAAAA5XpWgAAoACgCgALQ
+            AAAAAwACAAAAAAAAAAEAAAMg/zgAAAK8AAAAZAJYAAEAAAAAAAAAAAAAAAAAAAADAAEAAAADAAQAAQAAAAAAAgAAAAAAAAAA
+            AAAAAAAAAAAAAwJHAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAA
+            ACAAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACvAAAAV4AAAK8AAAAAAACAAAAAwAAABQAAwABAAAAFAAEACgAAAAG
+            AAQAAQACACAAQf//AAAAIABB////4f/BAAEAAAAAAAAAAAANAA0AGgABAFAAUAJYAlgAAwAANyERIVACCP34UAIIAAEAKAAo
+            AoAC0AADAAA3IREhKAJY/agoAqgAAAAMAJYAAQAAAAAAAQAUAAAAAQAAAAAAAgAHABQAAQAAAAAAAwAUAAAAAQAAAAAABAAU
+            AAAAAQAAAAAABQALABsAAQAAAAAABgAUAAAAAwABBAkAAQAoACYAAwABBAkAAgAOAE4AAwABBAkAAwAoACYAAwABBAkABAAo
+            ACYAAwABBAkABQAWAFwAAwABBAkABgAoACZKR0ltcG9ydFRlc3RCbG9ja1RURlJlZ3VsYXJWZXJzaW9uIDEuMABKAEcASQBt
+            AHAAbwByAHQAVABlAHMAdABCAGwAbwBjAGsAVABUAEYAUgBlAGcAdQBsAGEAcgBWAGUAcgBzAGkAbwBuACAAMQAuADAAAgAA
+            AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAAAAAwAk
+            """, options: .ignoreUnknownCharacters))
+        let otf = try XCTUnwrap(Data(base64Encoded:
+            """
+            T1RUTwAJAIAAAwAQQ0ZGIC8bpEAAAALEAAAAfk9TLzJFAEQkAAABAAAAAGBjbWFwAHQAXAAAAmgAAAA8aGVhZCyy8NgAAACc
+            AAAANmhoZWEFegJcAAAA1AAAACRobXR4BtYAAAAAA0QAAAAMbWF4cAADUAAAAAD4AAAABm5hbWVpdZ87AAABYAAAAQhwb3N0
+            AAMAAAAAAqQAAAAgAAEAAAABAAC4vkarXw889QADA+gAAAAA5XpWgAAAAADlelaAACgAKAKAAtAAAAADAAIAAAAAAAAAAQAA
+            AyD/OAAAArwAAABkAlgAAQAAAAAAAAAAAAAAAAAAAAMAAFAAAAMAAAADAkcBkAAFAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
+            AAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAA/Pz8/AAAAIABBAyD/OAAAAyAAyAAAAAAAAAAAAAAAAAAAACAAAAAAAAwAlgAB
+            AAAAAAABABQAAAABAAAAAAACAAcAFAABAAAAAAADABQAAAABAAAAAAAEABQAAAABAAAAAAAFAAsAGwABAAAAAAAGABQAAAAD
+            AAEECQABACgAJgADAAEECQACAA4ATgADAAEECQADACgAJgADAAEECQAEACgAJgADAAEECQAFABYAXAADAAEECQAGACgAJkpH
+            SW1wb3J0VGVzdEJsb2NrT1RGUmVndWxhclZlcnNpb24gMS4wAEoARwBJAG0AcABvAHIAdABUAGUAcwB0AEIAbABvAGMAawBP
+            AFQARgBSAGUAZwB1AGwAYQByAFYAZQByAHMAaQBvAG4AIAAxAC4AMAAAAAIAAAADAAAAFAADAAEAAAAUAAQAKAAAAAYABAAB
+            AAIAIABB//8AAAAgAEH////h/8EAAQAAAAAAAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAEAQABAQEVSkdJ
+            bXBvcnRUZXN0QmxvY2tPVEYAAQEBGfgbAvgbA/gYBLOz+RT5ZAXgD4v3EhLlEQABAQEVSkdJbXBvcnRUZXN0QmxvY2tPVEYA
+            AAAAAQAiAAMBAQ4RHvlQ29sV+Jz4nPycBg738g75ULOzFfjs+Tz87AYOAAACvAAAAV4AAAK8AAA=
+            """, options: .ignoreUnknownCharacters))
+        let collision = try XCTUnwrap(Data(base64Encoded:
+            """
+            AAEAAAAKAIAAAwAgT1MvMkUARCQAAAEoAAAAYGNtYXAAdABcAAABlAAAADxnbHlmGT553gAAAdgAAAA0aGVhZCzY8NgAAACs
+            AAAANmhoZWEFKgKsAAAA5AAAACRobXR4BtYAAAAAAYgAAAAMbG9jYQANACcAAAHQAAAACG1heHAABQAGAAABCAAAACBuYW1l
+            aXWfRQAAAgwAAAEIcG9zdAAIACQAAAMUAAAAKAABAAAAAQAAo2H4CV8PPPUAAQPoAAAAAOV6VoAAAAAA5XpWgABQACgCgALQ
+            AAAAAwACAAAAAAAAAAEAAAMg/zgAAAK8AAAAtAIIAAEAAAAAAAAAAAAAAAAAAAADAAEAAAADAAQAAQAAAAAAAgAAAAAAAAAA
+            AAAAAAAAAAAAAwJHAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAA
+            ACAAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACvAAAAV4AAAK8AAAAAAACAAAAAwAAABQAAwABAAAAFAAEACgAAAAG
+            AAQAAQACACAAQf//AAAAIABB////4f/BAAEAAAAAAAAAAAANAA0AGgABAFAAUAJYAlgAAwAANyERIVACCP34UAIIAAEAoAAo
+            AoAC0AADAAA3IREhoAHg/iAoAqgAAAAMAJYAAQAAAAAAAQAUAAAAAQAAAAAAAgAHABQAAQAAAAAAAwAUAAAAAQAAAAAABAAU
+            AAAAAQAAAAAABQALABsAAQAAAAAABgAUAAAAAwABBAkAAQAoACYAAwABBAkAAgAOAE4AAwABBAkAAwAoACYAAwABBAkABAAo
+            ACYAAwABBAkABQAWAFwAAwABBAkABgAoACZKR0ltcG9ydFRlc3RCbG9ja1RURlJlZ3VsYXJWZXJzaW9uIDEuMABKAEcASQBt
+            AHAAbwByAHQAVABlAHMAdABCAGwAbwBjAGsAVABUAEYAUgBlAGcAdQBsAGEAcgBWAGUAcgBzAGkAbwBuACAAMQAuADAAAgAA
+            AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAAAAAwAk
+            """, options: .ignoreUnknownCharacters))
+        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
+        let projectDirectory = root.appendingPathComponent("project", isDirectory: true)
+        let secondDirectory = root.appendingPathComponent("second", isDirectory: true)
+        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
+        defer { try? FileManager.default.removeItem(at: root) }
+        let ttfURL = root.appendingPathComponent("Sample.TTF")
+        let otfURL = root.appendingPathComponent("Sample.otf")
+        let collisionURL = root.appendingPathComponent("Conflict.ttf")
+        try ttf.write(to: ttfURL)
+        try otf.write(to: otfURL)
+        try collision.write(to: collisionURL)
+
+        let first = try ProjectFont.importFile(ttfURL, into: projectDirectory)
+        let second = try ProjectFont.importFile(otfURL, into: projectDirectory)
+        XCTAssertEqual(first.name, "JGImportTestBlockTTF")
+        XCTAssertEqual(second.name, "JGImportTestBlockOTF")
+        XCTAssertNotNil(UIFont(name: try XCTUnwrap(first.name), size: 20))
+        XCTAssertNotNil(UIFont(name: try XCTUnwrap(second.name), size: 20))
+        let storedTTF = projectDirectory.appendingPathComponent(try XCTUnwrap(first.file))
+        XCTAssertEqual(try Data(contentsOf: storedTTF), ttf)
+        XCTAssertEqual(try Data(contentsOf: ttfURL), ttf)
+        XCTAssertEqual(try ProjectFont.register(storedTTF), first.name)
+        XCTAssertEqual(try ProjectFont.importFile(ttfURL, into: projectDirectory), first)
+        XCTAssertEqual(ProjectFont.importedChoices(in: projectDirectory).count, 2)
+        // 동일한 파일은 다른 프로젝트에서도 복사 및 등록할 수 있습니다.
+        XCTAssertEqual(try ProjectFont.importFile(ttfURL, into: secondDirectory).name, first.name)
+
+        let name = try XCTUnwrap(first.name)
+        XCTAssertFalse(ProjectFont.hasMissingLetterGlyphs(in: "A A", fontName: name))
+        XCTAssertTrue(ProjectFont.hasMissingLetterGlyphs(in: "A 한글", fontName: name))
+
+        var item = CanvasOverlay(text: "AAAA", x: 0.5, y: 0.5)
+        let size = CGSize(width: 320, height: 100)
+        let before = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: 32).pngData())
+        item.fontName = first.name
+        item.fontFile = first.file
+        let preview = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: 32).pngData())
+        XCTAssertNotEqual(before, preview)
+        XCTAssertEqual(preview, try XCTUnwrap(OverlayArtwork.image(for: item, size: size, fontSize: 32).pngData()))
+        let restored = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
+        XCTAssertEqual(restored.fontName, first.name)
+        XCTAssertEqual(restored.fontFile, first.file)
+
+        // 다른 글꼴이 이미 사용 중인 내부 이름을 갖거나 파일이 손상된 경우 성공으로 처리하지 않습니다.
+        XCTAssertThrowsError(try ProjectFont.importFile(collisionURL, into: projectDirectory))
+        let broken = root.appendingPathComponent("Invalid.ttf")
+        try Data("Not a font".utf8).write(to: broken)
+        XCTAssertThrowsError(try ProjectFont.importFile(broken, into: projectDirectory))
+        let archive = root.appendingPathComponent("Invalid.zip")
+        try Data("Not a font".utf8).write(to: archive)
+        XCTAssertThrowsError(try ProjectFont.importFile(archive, into: projectDirectory))
+        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: projectDirectory.path).count, 2)
+    }
+
+
     // ID는 유지하되 서식 편집마다 SwiftUI가 새 상태로 인식해야 합니다.
     func testEditorProjectStateChangesForEveryTextFormatWithoutChangingProjectID() throws {
         var project = EditProject(name: "텍스트 테스트", clips: [])

'''

def run_git(root: Path, args: list[str], data: bytes | None = None):
    return subprocess.run(
        ["git", "-C", str(root), *args],
        input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description="JG Edit Video 글꼴 가져오기 수정 패치")
    parser.add_argument("--repo", type=Path, default=Path.cwd(), help="저장소 경로 (기본: 현재 디렉터리)")
    parser.add_argument("--check", action="store_true", help="파일을 수정하지 않고 적용 가능 여부 확인")
    parser.add_argument("--reverse", action="store_true", help="패치만 되돌리기")
    parser.add_argument("--diff", action="store_true", help="내장 변경사항 출력")
    args = parser.parse_args()
    if args.diff:
        sys.stdout.write(PATCH)
        return 0
    try:
        found = run_git(args.repo.expanduser().resolve(), ["rev-parse", "--show-toplevel"])
    except OSError as error:
        print(f"Git 실행 실패: {error}", file=sys.stderr)
        return 1
    if found.returncode:
        print("Git 저장소에서 실행하거나 --repo 옵션으로 경로를 지정하세요.", file=sys.stderr)
        return 1
    root = Path(found.stdout.decode().strip())
    targets = (
        "ios/VideoEditApp/Views/EditorView.swift",
        "ios/VideoEditApp/Views/Theme.swift",
        "ios/VideoEditAppTests/ProjectModelTests.swift",
    )
    if not all((root / path).is_file() for path in targets):
        print("jg_edit_video의 프로젝트 파일을 찾을 수 없습니다.", file=sys.stderr)
        return 1
    data = PATCH.encode("utf-8")
    flags = ["apply", "--whitespace=nowarn"]
    if args.reverse:
        flags.append("--reverse")
    check = run_git(root, flags + ["--check", "-"], data)
    if check.returncode:
        if not args.reverse and not run_git(root, ["apply", "--reverse", "--check", "-"], data).returncode:
            print("이미 패치가 적용되어 있습니다.")
            return 0
        print("패치 충돌: 파일은 변경하지 않았습니다.", file=sys.stderr)
        print(f"기준 커밋: {BASE_COMMIT}", file=sys.stderr)
        print(check.stderr.decode(errors="replace"), file=sys.stderr)
        return 1
    if args.check:
        print("패치 적용 가능 (변경 없음).")
        return 0
    applied = run_git(root, flags + ["-"], data)
    if applied.returncode:
        print(applied.stderr.decode(errors="replace"), file=sys.stderr)
        return 1
    print("패치를 되돌렸습니다." if args.reverse else "글꼴 가져오기 수정 패치 적용 완료.")
    print("수정 파일:")
    for path in targets:
        print(f"  - {path}")
    print("git diff로 변경 내용을 확인하고 Xcode에서 다시 빌드하세요.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
