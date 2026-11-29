#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Edit Video iOS: 스티커 편집 패널 크기 조절만 적용합니다.

기준: patch_sticker_editor.py 적용 상태.
patch_sticker_panel_size.py 적용 여부와 관계없이 설치 가능합니다.
이전 patch_sticker_resize_timing.py를 적용했다면 먼저 --reverse로 되돌리세요.

세로 화면 기본 35:65, 가로 화면 기본 45:55.
손잡이 드래그, 두 번 탭하여 초기화, 조절한 비율 자동 저장.
시간 탭/표시 시간/애니메이션/기존 스티커 기능은 수정하지 않습니다.

    python3 patch_sticker_panel_resize.py --check
    python3 patch_sticker_panel_resize.py
    python3 patch_sticker_panel_resize.py --reverse

--reverse는 고정 35:65 패널(가로 고정 45:55) 버전으로 복원합니다.
충돌 시 파일을 수정하지 않으며 네트워크 요청, 커밋, 푸시를 하지 않습니다.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

BASE_COMMIT = "dc66eae + patch_sticker_editor.py"
PATCH = r'''diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index 5431a78..6660cd7 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -601,6 +601,23 @@ private struct TextFontBrowser: View {
     }
 }
 
+// 스티커 편집 패널의 크기는 화면 크기에 비례하고, 작은 화면에서는 양쪽의 최소 공간을 우선합니다.
+enum StickerPanelLayout {
+    static func fraction(_ stored: Double, available: CGFloat, landscape: Bool, translation: CGFloat = 0) -> CGFloat {
+        let fallback = landscape ? 0.55 : 0.65
+        let defaultValue = CGFloat(fallback)
+        let safe = stored.isFinite ? CGFloat(stored) : defaultValue
+        guard available.isFinite, available > 0 else { return defaultValue }
+        let minimumPanel: CGFloat = landscape ? 280 : 220
+        let minimumPreview: CGFloat = landscape ? 160 : 125
+        let minimum = min(defaultValue, max(0.4, minimumPanel / available))
+        let maximum = max(minimum, min(landscape ? 0.75 : 0.8, 1 - minimumPreview / available))
+        let base = min(maximum, max(minimum, safe))
+        let movement = translation.isFinite ? translation / available : 0
+        return min(maximum, max(minimum, base - movement))
+    }
+}
+
 struct EditorView: View {
     @EnvironmentObject private var library: ProjectLibrary
     @Environment(\.dismiss) private var dismiss
@@ -709,6 +726,9 @@ struct EditorView: View {
     @State private var stickerImportError: String?
     @AppStorage("stickerRecentIDs") private var stickerRecent = ""
     @AppStorage("stickerFavoriteIDs") private var stickerFavorites = ""
+    @AppStorage("stickerPortraitPanelFraction") private var stickerPortraitPanelFraction = 0.65
+    @AppStorage("stickerLandscapePanelFraction") private var stickerLandscapePanelFraction = 0.55
+    @GestureState private var stickerResizeTranslation: CGFloat = 0
     @State private var textMode = false
     @State private var textModeOriginal: [CanvasOverlay] = []
     @State private var textModeHistory: [EditorSnapshot] = []
@@ -994,18 +1014,7 @@ struct EditorView: View {
                         VStack(spacing: 0) { AnyView(canvasPreview).frame(maxWidth: .infinity).frame(height: editingPreviewSize.height > 0 ? min(editingPreviewSize.height, geometry.size.height * 0.65) : geometry.size.height * 0.4); playbackBar; Spacer(minLength: 0); AnyView(canvasPanel) }
                     }
                 } else if stickerMode {
-                    if geometry.size.width > geometry.size.height {
-                        HStack(spacing: 0) {
-                            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
-                            AnyView(stickerModePanel()).frame(width: geometry.size.width * 0.55)
-                        }
-                    } else {
-                        VStack(spacing: 0) {
-                            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
-                            // 고정 높이 제한 없이 스티커 목록과 편집 옵션에 충분한 공간을 배정합니다.
-                            AnyView(stickerModePanel()).frame(height: geometry.size.height * 0.65)
-                        }
-                    }
+                    stickerEditorLayout(size: geometry.size)
                 } else if textMode {
                     if geometry.size.width > geometry.size.height {
                         HStack(spacing: 0) { AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity); AnyView(textModePanel(scrollOptions: true)).frame(width: geometry.size.width * 0.43) }
@@ -3189,6 +3198,84 @@ struct EditorView: View {
         stickerFavorites = items.joined(separator: "|")
     }
 
+    // 핸들의 폭/높이를 제외한 공간을 기준으로 비율을 유지합니다.
+    private func stickerEditorLayout(size: CGSize) -> some View {
+        let landscape = size.width > size.height
+        let available = max(0, (landscape ? size.width : size.height) - 24)
+        let fraction = stickerPanelFraction(landscape: landscape, available: available, translation: stickerResizeTranslation)
+        let panel = available * fraction
+        let previewSize = available - panel
+        return Group {
+            if landscape {
+                HStack(spacing: 0) {
+                    AnyView(preview).frame(width: previewSize).frame(maxHeight: .infinity)
+                    stickerResizeHandle(landscape: true, available: available)
+                    AnyView(stickerModePanel()).frame(width: panel).frame(maxHeight: .infinity)
+                }
+            } else {
+                VStack(spacing: 0) {
+                    AnyView(preview).frame(height: previewSize).frame(maxWidth: .infinity)
+                    stickerResizeHandle(landscape: false, available: available)
+                    AnyView(stickerModePanel()).frame(height: panel).frame(maxWidth: .infinity)
+                }
+            }
+        }
+    }
+
+    private func stickerPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
+        let defaultFraction: Double = landscape ? 0.55 : 0.65
+        let stored = landscape ? stickerLandscapePanelFraction : stickerPortraitPanelFraction
+        return StickerPanelLayout.fraction(stored.isFinite ? stored : defaultFraction, available: available,
+                                           landscape: landscape, translation: translation)
+    }
+
+    private func setStickerPanelFraction(_ fraction: CGFloat, landscape: Bool) {
+        if landscape { stickerLandscapePanelFraction = Double(fraction) }
+        else { stickerPortraitPanelFraction = Double(fraction) }
+    }
+
+    private func stickerResizeHandle(landscape: Bool, available: CGFloat) -> some View {
+        let fraction = stickerPanelFraction(landscape: landscape, available: available, translation: stickerResizeTranslation)
+        return Capsule().fill(AppTheme.secondaryText.opacity(0.8))
+            .frame(width: landscape ? 4 : 36, height: landscape ? 36 : 4)
+            .frame(width: landscape ? 24 : nil, height: landscape ? nil : 24)
+            .frame(maxWidth: landscape ? 24 : .infinity, maxHeight: landscape ? .infinity : 24)
+            .background(AppTheme.surface)
+            .contentShape(Rectangle())
+            .gesture(
+                DragGesture(minimumDistance: 3, coordinateSpace: .global)
+                    .updating($stickerResizeTranslation) { value, state, transaction in
+                        transaction.animation = nil
+                        state = landscape ? value.translation.width : value.translation.height
+                    }
+                    .onEnded { value in
+                        let translation = landscape ? value.translation.width : value.translation.height
+                        setStickerPanelFraction(stickerPanelFraction(landscape: landscape, available: available,
+                                                                    translation: translation), landscape: landscape)
+                    }
+            )
+            .onTapGesture(count: 2) {
+                setStickerPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape)
+            }
+            .accessibilityElement(children: .ignore)
+            .accessibilityLabel("스티커 편집 패널 크기")
+            .accessibilityValue("\(Int((fraction * 100).rounded()))퍼센트")
+            .accessibilityHint(landscape ? "좌우로 드래그하여 조절, 두 번 탭하여 기본 크기" : "상하로 드래그하여 조절, 두 번 탭하여 기본 크기")
+            .accessibilityAdjustableAction { direction in
+                let change: CGFloat
+                switch direction {
+                case .increment: change = -available * 0.05
+                case .decrement: change = available * 0.05
+                @unknown default: return
+                }
+                setStickerPanelFraction(stickerPanelFraction(landscape: landscape, available: available,
+                                                            translation: change), landscape: landscape)
+            }
+            .accessibilityAction(named: Text("기본 크기로 복원")) {
+                setStickerPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape)
+            }
+    }
+
     private func stickerModePanel() -> some View {
         VStack(spacing: 0) {
             HStack(spacing: 8) {
diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index 90d5b1c..6b50486 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -172,6 +172,18 @@ final class ProjectModelTests: XCTestCase {
         XCTAssertNil(clip.effectRange(in: 0..<2))
     }
 
+    func testStickerPanelFractionClampsAndRespondsToDrag() {
+        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false), 0.65, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: -70), 0.75, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: 700), 0.4, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: -700), 0.8, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(0.55, available: 800, landscape: true, translation: -80), 0.65, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(.nan, available: 700, landscape: false), 0.65, accuracy: 0.0001)
+        let compact = StickerPanelLayout.fraction(0.8, available: 400, landscape: false)
+        XCTAssertGreaterThanOrEqual(400 * compact, 220)
+        XCTAssertGreaterThanOrEqual(400 * (1 - compact), 125)
+    }
+
     func testStickerCatalogSearchFavoritesAndReplacement() throws {
         let entries = StickerCatalog.entries
         XCTAssertEqual(entries.count, Set(entries.map(\.id)).count)
'''

PATCH_ORIGINAL_STICKER = r'''diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index 90d5b1c..6b50486 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -172,6 +172,18 @@ final class ProjectModelTests: XCTestCase {
         XCTAssertNil(clip.effectRange(in: 0..<2))
     }
 
+    func testStickerPanelFractionClampsAndRespondsToDrag() {
+        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false), 0.65, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: -70), 0.75, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: 700), 0.4, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: -700), 0.8, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(0.55, available: 800, landscape: true, translation: -80), 0.65, accuracy: 0.0001)
+        XCTAssertEqual(StickerPanelLayout.fraction(.nan, available: 700, landscape: false), 0.65, accuracy: 0.0001)
+        let compact = StickerPanelLayout.fraction(0.8, available: 400, landscape: false)
+        XCTAssertGreaterThanOrEqual(400 * compact, 220)
+        XCTAssertGreaterThanOrEqual(400 * (1 - compact), 125)
+    }
+
     func testStickerCatalogSearchFavoritesAndReplacement() throws {
         let entries = StickerCatalog.entries
         XCTAssertEqual(entries.count, Set(entries.map(\.id)).count)
diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -598,6 +598,23 @@
             .navigationBarTitleDisplayMode(.inline)
             .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
         }
+    }
+}
+
+// 스티커 편집 패널의 크기는 화면 크기에 비례하고, 작은 화면에서는 양쪽의 최소 공간을 우선합니다.
+enum StickerPanelLayout {
+    static func fraction(_ stored: Double, available: CGFloat, landscape: Bool, translation: CGFloat = 0) -> CGFloat {
+        let fallback = landscape ? 0.55 : 0.65
+        let defaultValue = CGFloat(fallback)
+        let safe = stored.isFinite ? CGFloat(stored) : defaultValue
+        guard available.isFinite, available > 0 else { return defaultValue }
+        let minimumPanel: CGFloat = landscape ? 280 : 220
+        let minimumPreview: CGFloat = landscape ? 160 : 125
+        let minimum = min(defaultValue, max(0.4, minimumPanel / available))
+        let maximum = max(minimum, min(landscape ? 0.75 : 0.8, 1 - minimumPreview / available))
+        let base = min(maximum, max(minimum, safe))
+        let movement = translation.isFinite ? translation / available : 0
+        return min(maximum, max(minimum, base - movement))
     }
 }
 
@@ -709,6 +726,9 @@
     @State private var stickerImportError: String?
     @AppStorage("stickerRecentIDs") private var stickerRecent = ""
     @AppStorage("stickerFavoriteIDs") private var stickerFavorites = ""
+    @AppStorage("stickerPortraitPanelFraction") private var stickerPortraitPanelFraction = 0.65
+    @AppStorage("stickerLandscapePanelFraction") private var stickerLandscapePanelFraction = 0.55
+    @GestureState private var stickerResizeTranslation: CGFloat = 0
     @State private var textMode = false
     @State private var textModeOriginal: [CanvasOverlay] = []
     @State private var textModeHistory: [EditorSnapshot] = []
@@ -994,17 +1014,7 @@
                         VStack(spacing: 0) { AnyView(canvasPreview).frame(maxWidth: .infinity).frame(height: editingPreviewSize.height > 0 ? min(editingPreviewSize.height, geometry.size.height * 0.65) : geometry.size.height * 0.4); playbackBar; Spacer(minLength: 0); AnyView(canvasPanel) }
                     }
                 } else if stickerMode {
-                    if geometry.size.width > geometry.size.height {
-                        HStack(spacing: 0) {
-                            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
-                            AnyView(stickerModePanel()).frame(width: geometry.size.width * 0.45)
-                        }
-                    } else {
-                        VStack(spacing: 0) {
-                            AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
-                            AnyView(stickerModePanel()).frame(height: min(400, geometry.size.height * 0.52))
-                        }
-                    }
+                    stickerEditorLayout(size: geometry.size)
                 } else if textMode {
                     if geometry.size.width > geometry.size.height {
                         HStack(spacing: 0) { AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity); AnyView(textModePanel(scrollOptions: true)).frame(width: geometry.size.width * 0.43) }
@@ -3188,6 +3198,84 @@
         stickerFavorites = items.joined(separator: "|")
     }
 
+    // 핸들의 폭/높이를 제외한 공간을 기준으로 비율을 유지합니다.
+    private func stickerEditorLayout(size: CGSize) -> some View {
+        let landscape = size.width > size.height
+        let available = max(0, (landscape ? size.width : size.height) - 24)
+        let fraction = stickerPanelFraction(landscape: landscape, available: available, translation: stickerResizeTranslation)
+        let panel = available * fraction
+        let previewSize = available - panel
+        return Group {
+            if landscape {
+                HStack(spacing: 0) {
+                    AnyView(preview).frame(width: previewSize).frame(maxHeight: .infinity)
+                    stickerResizeHandle(landscape: true, available: available)
+                    AnyView(stickerModePanel()).frame(width: panel).frame(maxHeight: .infinity)
+                }
+            } else {
+                VStack(spacing: 0) {
+                    AnyView(preview).frame(height: previewSize).frame(maxWidth: .infinity)
+                    stickerResizeHandle(landscape: false, available: available)
+                    AnyView(stickerModePanel()).frame(height: panel).frame(maxWidth: .infinity)
+                }
+            }
+        }
+    }
+
+    private func stickerPanelFraction(landscape: Bool, available: CGFloat, translation: CGFloat = 0) -> CGFloat {
+        let defaultFraction: Double = landscape ? 0.55 : 0.65
+        let stored = landscape ? stickerLandscapePanelFraction : stickerPortraitPanelFraction
+        return StickerPanelLayout.fraction(stored.isFinite ? stored : defaultFraction, available: available,
+                                           landscape: landscape, translation: translation)
+    }
+
+    private func setStickerPanelFraction(_ fraction: CGFloat, landscape: Bool) {
+        if landscape { stickerLandscapePanelFraction = Double(fraction) }
+        else { stickerPortraitPanelFraction = Double(fraction) }
+    }
+
+    private func stickerResizeHandle(landscape: Bool, available: CGFloat) -> some View {
+        let fraction = stickerPanelFraction(landscape: landscape, available: available, translation: stickerResizeTranslation)
+        return Capsule().fill(AppTheme.secondaryText.opacity(0.8))
+            .frame(width: landscape ? 4 : 36, height: landscape ? 36 : 4)
+            .frame(width: landscape ? 24 : nil, height: landscape ? nil : 24)
+            .frame(maxWidth: landscape ? 24 : .infinity, maxHeight: landscape ? .infinity : 24)
+            .background(AppTheme.surface)
+            .contentShape(Rectangle())
+            .gesture(
+                DragGesture(minimumDistance: 3, coordinateSpace: .global)
+                    .updating($stickerResizeTranslation) { value, state, transaction in
+                        transaction.animation = nil
+                        state = landscape ? value.translation.width : value.translation.height
+                    }
+                    .onEnded { value in
+                        let translation = landscape ? value.translation.width : value.translation.height
+                        setStickerPanelFraction(stickerPanelFraction(landscape: landscape, available: available,
+                                                                    translation: translation), landscape: landscape)
+                    }
+            )
+            .onTapGesture(count: 2) {
+                setStickerPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape)
+            }
+            .accessibilityElement(children: .ignore)
+            .accessibilityLabel("스티커 편집 패널 크기")
+            .accessibilityValue("\(Int((fraction * 100).rounded()))퍼센트")
+            .accessibilityHint(landscape ? "좌우로 드래그하여 조절, 두 번 탭하여 기본 크기" : "상하로 드래그하여 조절, 두 번 탭하여 기본 크기")
+            .accessibilityAdjustableAction { direction in
+                let change: CGFloat
+                switch direction {
+                case .increment: change = -available * 0.05
+                case .decrement: change = available * 0.05
+                @unknown default: return
+                }
+                setStickerPanelFraction(stickerPanelFraction(landscape: landscape, available: available,
+                                                            translation: change), landscape: landscape)
+            }
+            .accessibilityAction(named: Text("기본 크기로 복원")) {
+                setStickerPanelFraction(landscape ? 0.55 : 0.65, landscape: landscape)
+            }
+    }
+
     private func stickerModePanel() -> some View {
         VStack(spacing: 0) {
             HStack(spacing: 8) {
'''

def run_git(root: Path, args: list[str], data: bytes | None = None):
    return subprocess.run(
        ["git", "-C", str(root), *args],
        input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description="JG Edit Video 스티커 편집 패널 크기 조절")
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
        'ios/VideoEditApp/Views/EditorView.swift',
        'ios/VideoEditAppTests/ProjectModelTests.swift',
    )
    if not all((root / path).is_file() for path in targets):
        print("jg_edit_video의 프로젝트 파일을 찾을 수 없습니다.", file=sys.stderr)
        return 1
    data = PATCH.encode("utf-8")
    flags = ["apply", "--whitespace=nowarn"]
    if args.reverse:
        flags.append("--reverse")
    check = run_git(root, flags + ["--check", "-"], data)
    if check.returncode and not args.reverse:
        # 고정 35:65 패치를 적용하지 않은 기존 스티커 편집기에도 설치할 수 있습니다.
        if not run_git(root, ["apply", "--reverse", "--check", "-"], data).returncode:
            print("이미 패치가 적용되어 있습니다.")
            return 0
        data = PATCH_ORIGINAL_STICKER.encode("utf-8")
        check = run_git(root, flags + ["--check", "-"], data)
    if check.returncode:
        print("패치 충돌: 파일은 변경하지 않았습니다.", file=sys.stderr)
        print(f"기준: {BASE_COMMIT}", file=sys.stderr)
        print(check.stderr.decode(errors="replace"), file=sys.stderr)
        return 1
    if args.check:
        print("패치 적용 가능 (변경 없음).")
        return 0
    applied = run_git(root, flags + ["-"], data)
    if applied.returncode:
        print(applied.stderr.decode(errors="replace"), file=sys.stderr)
        return 1
    print("고정 35:65 패널 버전으로 되돌렸습니다." if args.reverse else "스티커 편집 패널 크기 조절 패치 적용 완료.")
    print("수정 파일:")
    for path in targets:
        print(f"  - {path}")
    print("git diff로 변경 내용을 확인하고 Xcode에서 다시 빌드하세요.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
