#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Edit Video: iOS 오리지널 스티커 20개 테마 추가 패치.

기준 커밋: 219b4f4c98d86d86ed5b7b0176cda356316a7104
기존 87종 + 정적 680종 + 모션 90종 = 857종.
기존 스티커 편집 UI와 패널 비율 설정을 유지합니다.

저장소 루트에서 실행:
    python3 patch_sticker_pack.py --check
    python3 patch_sticker_pack.py
    python3 patch_sticker_pack.py --reverse

별도 패키지 설치, 네트워크, 자동 커밋 또는 푸시가 필요하지 않습니다.
충돌 시 파일을 수정하지 않습니다.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

BASE_COMMIT = "219b4f4"
PATCH = r'''diff --git a/ios/STICKER_PACK.md b/ios/STICKER_PACK.md
new file mode 100644
index 0000000..218fa6e
--- /dev/null
+++ b/ios/STICKER_PACK.md
@@ -0,0 +1,47 @@
+# 오리지널 스티커 팩 (iOS)
+
+기존 스티커 87종을 유지하고, 20개 테마에 원본 모티프 165개,
+정적 스타일 변형 680종, 움직이는 스타일 90종을 추가합니다.
+전체 컬렉션은 857종입니다. 정적 스타일 수는 고유한 원본 그림 수와 다릅니다.
+
+| 테마 | 원본 모티프 | 정적 | 모션 |
+| --- | ---: | ---: | ---: |
+| 감정 | 10 | 50 | 6 |
+| 브이로그 | 10 | 40 | 6 |
+| 말풍선 | 10 | 50 | 6 |
+| 포인트 | 10 | 40 | 6 |
+| 여행 | 10 | 40 | 6 |
+| 음식 | 10 | 40 | 6 |
+| 감성 | 15 | 60 | 6 |
+| 동물 | 10 | 40 | 6 |
+| 기념일 | 10 | 40 | 6 |
+| 크리에이터 | 10 | 40 | 6 |
+| 날씨 | 6 | 24 | 3 |
+| 자연 | 6 | 24 | 3 |
+| 운동 | 6 | 24 | 3 |
+| 음악 | 6 | 24 | 3 |
+| 공부 | 6 | 24 | 3 |
+| 비즈니스 | 6 | 24 | 3 |
+| 뷰티 | 6 | 24 | 3 |
+| 게임·테크 | 6 | 24 | 3 |
+| 가족·육아 | 6 | 24 | 3 |
+| 생활 소품 | 6 | 24 | 3 |
+| 합계 | 165 | 680 | 90 |
+
+## 데이터와 렌더링
+
+- `VideoEditApp/StickerPack.json`은 이 프로젝트를 위해 제작한 벡터 경로와 색상 역할 데이터이며 외부 이미지/아이콘 파일이나 서드파티 라이브러리를 포함하지 않습니다.
+- `Models/StickerPack.swift`는 카탈로그, 스타일과 반복 모션을 관리합니다.
+- `Views/StickerPackArtwork.swift`는 동일 벡터를 해상도에 맞춰 그립니다. 기존 `OverlayArtwork`와 `OverlayAnimationState`가 미리보기와 영상 출력에서 이를 공유합니다.
+- 파스텔, 라인, 입체, 레트로 스타일은 모든 모티프에 제공되며 감정/말풍선에는 다이컷 스타일도 제공됩니다.
+- 움직이는 스티커는 내장 벡터의 위치·크기·회전·투명도를 시간에 따라 변경합니다. 별도의 GIF 파일이 아닙니다.
+- 색상 편집은 주 색상과 테두리를 대상으로 하며 세부 장식 색상은 원본 디자인을 유지합니다.
+- 프로젝트에는 안정적인 디자인 ID를 저장합니다. 출시 후 기존 ID를 삭제하거나 변경하지 마세요.
+- 카테고리, 즐겨찾기, 검색, 최근 사용은 기존 UI 및 저장 구조를 유지합니다. 결제 제한은 추가하지 않았습니다.
+
+## 확인 방법
+
+Xcode에서 VideoEditApp 스킴을 빌드하고 ProjectModelTests를 실행하세요.
+실제 기기에서는 신규 카테고리, 검색/즐겨찾기, 색상/두께 변경,
+움직이는 스티커 선택 및 미리보기, 영상 출력, 기존 프로젝트 재실행을 확인해야 합니다.
+리눅스 작업 환경에서는 벡터 데이터와 패치 적용을 검증할 수 있으나 iOS 빌드/실행은 할 수 없습니다.
diff --git a/ios/VideoEditApp.xcodeproj/project.pbxproj b/ios/VideoEditApp.xcodeproj/project.pbxproj
index 7b5a175..c5de8ef 100644
--- a/ios/VideoEditApp.xcodeproj/project.pbxproj
+++ b/ios/VideoEditApp.xcodeproj/project.pbxproj
@@ -7,6 +7,9 @@
 	objects = {
 
 /* Begin PBXBuildFile section */
+		A00000000000000000000020 /* StickerPack.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000020 /* StickerPack.swift */; };
+		A00000000000000000000021 /* StickerPackArtwork.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000021 /* StickerPackArtwork.swift */; };
+		A00000000000000000000022 /* StickerPack.json in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000022 /* StickerPack.json */; };
 		A0000000000000000000000D /* AudioWaveform.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000016 /* AudioWaveform.swift */; };
 		ABCDEF000000000000000001 = {isa = PBXBuildFile; fileRef = ABCDEF000000000000000002; };
 		A00000000000000000000001 /* VideoEditAppApp.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000001 /* VideoEditAppApp.swift */; };
@@ -34,6 +37,9 @@
 /* End PBXContainerItemProxy section */
 
 /* Begin PBXFileReference section */
+		B00000000000000000000020 /* StickerPack.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = StickerPack.swift; sourceTree = "<group>"; };
+		B00000000000000000000021 /* StickerPackArtwork.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = StickerPackArtwork.swift; sourceTree = "<group>"; };
+		B00000000000000000000022 /* StickerPack.json */ = {isa = PBXFileReference; lastKnownFileType = text.json; path = StickerPack.json; sourceTree = "<group>"; };
 		B00000000000000000000016 /* AudioWaveform.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = AudioWaveform.swift; sourceTree = "<group>"; };
 		ABCDEF000000000000000002 = {isa = PBXFileReference; lastKnownFileType = image.png; path = FrameSparkle.png; sourceTree = "<group>"; };
 		B00000000000000000000001 /* VideoEditAppApp.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = VideoEditAppApp.swift; sourceTree = "<group>"; };
@@ -72,6 +78,7 @@
 				C00000000000000000000006 /* Views */,
 				B00000000000000000000010 /* Info.plist */,
 				ABCDEF000000000000000002,
+				B00000000000000000000022 /* StickerPack.json */,
 			);
 			path = VideoEditApp;
 			sourceTree = "<group>";
@@ -100,6 +107,7 @@
 			isa = PBXGroup;
 			children = (
 				B00000000000000000000002 /* Project.swift */,
+				B00000000000000000000020 /* StickerPack.swift */,
 				B00000000000000000000003 /* ProjectLibrary.swift */,
 			);
 			path = Models;
@@ -109,6 +117,7 @@
 			isa = PBXGroup;
 			children = (
 				B00000000000000000000006 /* Theme.swift */,
+				B00000000000000000000021 /* StickerPackArtwork.swift */,
 				B00000000000000000000007 /* HomeView.swift */,
 				B00000000000000000000008 /* EditorView.swift */,
 				B00000000000000000000009 /* ExportSheet.swift */,
@@ -208,6 +217,7 @@
 			buildActionMask = 2147483647;
 			files = (
 				ABCDEF000000000000000001,
+				A00000000000000000000022 /* StickerPack.json in Resources */,
 			);
 			runOnlyForDeploymentPostprocessing = 0;
 		};
@@ -237,10 +247,12 @@
 				A0000000000000000000000D /* AudioWaveform.swift in Sources */,
 				A00000000000000000000001 /* VideoEditAppApp.swift in Sources */,
 				A00000000000000000000002 /* Project.swift in Sources */,
+				A00000000000000000000020 /* StickerPack.swift in Sources */,
 				A00000000000000000000003 /* ProjectLibrary.swift in Sources */,
 				A00000000000000000000004 /* CompositionBuilder.swift in Sources */,
 				A00000000000000000000005 /* VideoExporter.swift in Sources */,
 				A00000000000000000000006 /* Theme.swift in Sources */,
+				A00000000000000000000021 /* StickerPackArtwork.swift in Sources */,
 				A00000000000000000000007 /* HomeView.swift in Sources */,
 				A00000000000000000000008 /* EditorView.swift in Sources */,
 				A00000000000000000000009 /* ExportSheet.swift in Sources */,
diff --git a/ios/VideoEditApp/Models/Project.swift b/ios/VideoEditApp/Models/Project.swift
index ec202e1..f2e3065 100644
--- a/ios/VideoEditApp/Models/Project.swift
+++ b/ios/VideoEditApp/Models/Project.swift
@@ -102,6 +102,8 @@ struct CanvasOverlay: Codable, Identifiable, Equatable {
     var style: String? = nil
     var sticker: String? = nil
     var shape: String? = nil
+    // 오리지널 디자인 ID만 저장하여 기존 프로젝트와 호환됩니다.
+    var stickerPackID: String? = nil
     var hidden: Bool? = nil
     var locked: Bool? = nil
     var gifFile: String? = nil
@@ -146,9 +148,14 @@ struct CanvasOverlay: Codable, Identifiable, Equatable {
     var safeScale: Double { min(2, max(0.35, scale ?? 1)) }
     var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }
     var safeRotation: Double { rotation ?? 0 }
-    var label: String { text ?? sticker ?? (gifFile != nil ? "이미지·GIF" : shape == nil ? "반짝이" : "도형") }
+    var label: String {
+        text ?? StickerPackLibrary.design(stickerPackID)?.motif.title ?? sticker ?? (gifFile != nil ? "이미지·GIF" : shape == nil ? "반짝이" : "도형")
+    }
+    var hasBuiltInStickerMotion: Bool { text == nil && gifFile == nil && StickerPackLibrary.design(stickerPackID)?.animated == true }
+    var supportsStickerColor: Bool { text == nil && gifFile == nil && (shape != nil || StickerPackLibrary.design(stickerPackID) != nil) }
     var stickerCatalogID: String? {
         guard text == nil, gifFile == nil else { return nil }
+        if let stickerPackID { return "pack:" + stickerPackID }
         if let shape { return "shape:" + shape }
         if let sticker { return "emoji:" + sticker }
         return "sparkle"
@@ -183,9 +190,9 @@ struct CanvasOverlay: Codable, Identifiable, Equatable {
     }
 }
 
-// 기기 기본 이모지 및 직접 그리는 도형만 사용합니다. 별도 다운로드나 서버가 필요하지 않습니다.
+// 기기 기본 이모지, 도형, 앱 내장 오리지널 벡터를 사용합니다. 별도 다운로드나 서버가 필요하지 않습니다.
 struct StickerCatalogEntry: Identifiable, Equatable {
-    enum Kind: Equatable { case emoji(String), shape(String), sparkle }
+    enum Kind: Equatable { case emoji(String), shape(String), illustration(String), sparkle }
     let title: String
     let category: String
     let keywords: String
@@ -195,30 +202,44 @@ struct StickerCatalogEntry: Identifiable, Equatable {
         switch kind {
         case .emoji(let value): return "emoji:" + value
         case .shape(let value): return "shape:" + value
+        case .illustration(let value): return "pack:" + value
         case .sparkle: return "sparkle"
         }
     }
 
+    var animated: Bool {
+        if case .illustration(let id) = kind { return StickerPackLibrary.design(id)?.animated == true }
+        return false
+    }
+
     func matches(search: String) -> Bool {
-        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
-        return query.isEmpty || [id, title, category, keywords].contains { $0.localizedCaseInsensitiveContains(query) }
+        let terms = search.split(whereSeparator: { $0.isWhitespace })
+        let fields = [id, title, category, keywords]
+        return terms.allSatisfy { term in fields.contains { $0.localizedCaseInsensitiveContains(String(term)) } }
     }
 
     func apply(to item: inout CanvasOverlay) {
+        let previous = item.stickerCatalogID
+        // 원본 디자인을 바꿀 때 이전 디자인의 색상이 새 도안을 덮지 않게 합니다.
+        if previous != id && (item.stickerPackID != nil || id.hasPrefix("pack:")) {
+            item.textColor = nil; item.stickerStrokeColor = nil; item.stickerStrokeWidth = nil
+        }
         item.sticker = nil
         item.shape = nil
+        item.stickerPackID = nil
         item.gifFile = nil
         switch kind {
         case .emoji(let value): item.sticker = value
         case .shape(let value): item.shape = value
+        case .illustration(let value): item.stickerPackID = value
         case .sparkle: break
         }
     }
 }
 
 enum StickerCatalog {
-    static let categories = ["인기", "전체", "최근", "즐겨찾기", "도형", "감정", "여행", "포인트", "음식", "동물", "일상"]
-    static let popular = ["emoji:❤️", "emoji:✨", "emoji:🔥", "emoji:😂", "emoji:🎉", "emoji:👍", "emoji:🌈", "shape:arrow", "shape:bubble", "sparkle"]
+    static let categories = ["인기", "전체", "최근", "즐겨찾기", "움직이는", "도형"] + StickerPackLibrary.categories + ["일상"]
+    static let popular = StickerPackLibrary.featured + ["emoji:❤️", "emoji:✨", "emoji:🔥", "emoji:😂", "emoji:🎉", "emoji:👍", "emoji:🌈", "shape:arrow", "shape:bubble", "sparkle"]
 
     private static func emojis(_ category: String, _ values: [(String, String, String)]) -> [StickerCatalogEntry] {
         values.map { StickerCatalogEntry(title: $0.1, category: category, keywords: $0.2, kind: .emoji($0.0)) }
@@ -265,20 +286,23 @@ enum StickerCatalog {
             ("🏠","집","home"), ("📚","책","book"), ("💪","운동","fitness"), ("⏰","시계","clock"),
             ("☀️","태양","sun"), ("🌙","달","moon"), ("☁️","구름","cloud"), ("🎧","헤드폰","headphones")
         ])
-        return result
+        // 기존 등록 ID와 즐겨찾기는 그대로 유지하며 신규 도안을 앞에 표시합니다.
+        return StickerPackLibrary.entries + result
     }()
+    private static let entriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
 
     static func filtered(category: String, search: String, recent: [String], favorites: [String]) -> [StickerCatalogEntry] {
         let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
         let source: [StickerCatalogEntry]
         func ordered(_ ids: [String]) -> [StickerCatalogEntry] {
-            ids.compactMap { id in entries.first { $0.id == id } }
+            ids.compactMap { entriesByID[$0] }
         }
         switch category {
         case "인기": source = query.isEmpty ? ordered(popular) : entries
         case "전체": source = entries
         case "최근": source = ordered(recent)
         case "즐겨찾기": source = ordered(favorites)
+        case "움직이는": source = entries.filter(\.animated)
         default: source = entries.filter { $0.category == category }
         }
         return source.filter { $0.matches(search: query) }
@@ -346,7 +370,7 @@ struct OverlayAnimationState {
         let interval = item.interval(duration: duration)
         let incoming = min(1, max(0, (time - interval.lowerBound) / span(for: item, duration: duration, entering: true)))
         let outgoing = min(1, max(0, (interval.upperBound - time) / span(for: item, duration: duration, entering: false)))
-        var result = OverlayAnimationState()
+        var result = StickerPackLibrary.motion(for: item, elapsed: time - interval.lowerBound)
         func apply(_ kind: String?, _ progress: Double) {
             let remaining = 1 - progress
             let smooth = progress * progress * (3 - 2 * progress)
diff --git a/ios/VideoEditApp/Models/StickerPack.swift b/ios/VideoEditApp/Models/StickerPack.swift
new file mode 100644
index 0000000..08bce39
--- /dev/null
+++ b/ios/VideoEditApp/Models/StickerPack.swift
@@ -0,0 +1,151 @@
+import Foundation
+import CoreGraphics
+
+// 오리지널 벡터 데이터의 색상 역할 및 도형 정보를 저장합니다.
+struct StickerVectorLayer: Decodable {
+    let path: String?
+    let text: String?
+    let box: [Double]?
+    let role: String
+    let line: Bool?
+    let outline: Bool?
+    let width: Double?
+}
+
+struct StickerPackMotif: Decodable {
+    let id: String
+    let title: String
+    let category: String
+    let keywords: String
+    let palette: [String]
+    let layers: [StickerVectorLayer]
+    let motion: String?
+}
+
+enum StickerPackStyle: String, CaseIterable {
+    case pastel, line, glossy, retro, paper, motion
+
+    var title: String {
+        switch self {
+        case .pastel: return "파스텔"
+        case .line: return "라인"
+        case .glossy: return "입체"
+        case .retro: return "레트로"
+        case .paper: return "다이컷"
+        case .motion: return "움직임"
+        }
+    }
+    var keywords: String {
+        switch self {
+        case .pastel: return "pastel cute soft パステル かわいい"
+        case .line: return "line minimal outline ミニマル 線画"
+        case .glossy: return "3D glossy dimensional 立体 光沢"
+        case .retro: return "retro comic pop art レトロ ポップ"
+        case .paper: return "paper diecut scrapbook シール 紙"
+        case .motion: return "animated motion moving animation 애니메이션 움직이는 GIF 動く アニメ"
+        }
+    }
+    var defaultStroke: Double {
+        switch self {
+        case .line: return 0.032
+        case .retro: return 0.035
+        case .glossy, .motion: return 0.017
+        case .pastel, .paper: return 0.023
+        }
+    }
+    var defaultOutline: String { self == .retro ? "2D2133" : "344054" }
+}
+
+struct StickerPackDesign {
+    let motif: StickerPackMotif
+    let style: StickerPackStyle
+    var id: String { motif.id + "." + style.rawValue }
+    var title: String { motif.title + " · " + style.title }
+    var animated: Bool { style == .motion && motif.motion != nil }
+    var entry: StickerCatalogEntry {
+        StickerCatalogEntry(title: title, category: motif.category,
+                            keywords: motif.keywords + " " + style.title + " " + style.keywords,
+                            kind: .illustration(id))
+    }
+}
+
+// Swift 코드/프로젝트 JSON에는 안정적인 디자인 ID만 저장합니다. 그림은 앱에 포함합니다.
+enum StickerPackLibrary {
+    static let categories = ["감정", "브이로그", "말풍선", "포인트", "여행", "음식", "감성", "동물", "기념일", "크리에이터",
+                             "날씨", "자연", "운동", "음악", "공부", "비즈니스", "뷰티", "게임·테크", "가족·육아", "생활 소품"]
+    static let motifs: [StickerPackMotif] = {
+        guard let url = Bundle.main.url(forResource: "StickerPack", withExtension: "json"),
+              let data = try? Data(contentsOf: url),
+              let result = try? JSONDecoder().decode([StickerPackMotif].self, from: data) else {
+            assertionFailure("스티커 팩 리소스를 불러오지 못했습니다.")
+            return []
+        }
+        return result
+    }()
+    // 기본 디자인을 먼저 보여주고 동일 모티프의 다른 스타일이 연속으로 나열되지 않게 합니다.
+    static let designs: [StickerPackDesign] = StickerPackStyle.allCases.flatMap { style in
+        motifs.compactMap { motif -> StickerPackDesign? in
+            if style == .paper && !["감정", "말풍선"].contains(motif.category) { return nil }
+            if style == .motion && motif.motion == nil { return nil }
+            return StickerPackDesign(motif: motif, style: style)
+        }
+    }
+    private static let byID = Dictionary(uniqueKeysWithValues: designs.map { ($0.id, $0) })
+    static let entries = designs.map(\.entry)
+
+    static func design(_ id: String?) -> StickerPackDesign? {
+        guard let id else { return nil }
+        return byID[id]
+    }
+    static let featured = [
+        "reaction-love.pastel", "reaction-laugh.motion", "vlog-vlog.retro", "comic-wow.paper", "accent-arrow.glossy",
+        "accent-sparkle.motion", "travel-camera.pastel", "food-coffee.glossy", "decor-heart.pastel",
+        "decor-polaroid.pastel", "animal-cat.pastel", "season-confetti.motion", "creator-subscribe.retro",
+        "weather-sun.motion", "nature-wave.glossy", "sport-trophy.motion", "music-note.pastel", "study-book.pastel",
+        "work-chart.glossy", "beauty-perfume.pastel", "tech-gamepad.retro", "family-baby.motion", "daily-shopping.pastel"
+    ].filter { byID[$0] != nil }.map { "pack:" + $0 }
+
+    // 원본 모션과 사용자가 추가한 등장/퇴장/반복 효과를 함께 적용합니다.
+    // 영상 내 시간만 사용하므로 미리보기와 출력에서 동일한 움직임을 유지합니다.
+    static func motion(for item: CanvasOverlay, elapsed: Double) -> OverlayAnimationState {
+        var result = OverlayAnimationState()
+        guard item.text == nil, item.gifFile == nil, let design = design(item.stickerPackID),
+              design.animated, let mode = design.motif.motion else { return result }
+        let t = max(0, elapsed.isFinite ? elapsed : 0)
+        let phase = t * 2 * Double.pi
+        let wave = (1 - cos(phase)) / 2
+        let cycle = t.truncatingRemainder(dividingBy: 1)
+        switch mode {
+        case "bounce":
+            let jump = sin(Double.pi * min(1, cycle / 0.68))
+            result.y -= 0.045 * jump * jump
+            result.scale *= 1 + 0.06 * jump
+        case "wiggle":
+            result.rotation += 7 * sin(phase * 2)
+        case "heartbeat":
+            result.scale *= 1 + 0.15 * wave + 0.045 * (1 - cos(phase * 2)) / 2
+        case "float":
+            result.y -= 0.025 * sin(phase)
+            result.rotation += 4 * sin(phase)
+        case "pop":
+            result.scale *= 1 + 0.19 * pow(wave, 3)
+        case "shake":
+            result.x += 0.017 * sin(phase * 4)
+            result.rotation += 4 * sin(phase * 4)
+        case "swing":
+            result.rotation += 15 * sin(phase / 2)
+        case "breathe":
+            result.scale *= 1 + 0.12 * (1 - cos(phase / 2)) / 2
+        case "slide":
+            result.x += 0.045 * sin(phase)
+        case "twinkle":
+            result.opacity = 1 - 0.30 * wave
+            result.scale *= 1 + 0.12 * wave
+            result.rotation += 8 * sin(phase)
+        case "spin":
+            result.rotation += 360 * (t / 3).truncatingRemainder(dividingBy: 1)
+        default: break
+        }
+        return result
+    }
+}
diff --git a/ios/VideoEditApp/StickerPack.json b/ios/VideoEditApp/StickerPack.json
new file mode 100644
index 0000000..d799b7f
--- /dev/null
+++ b/ios/VideoEditApp/StickerPack.json
@@ -0,0 +1,167 @@
+[
+{"id":"reaction-smile","title":"미소","category":"감정","keywords":"미소 smile happy 笑顔 にこにこ","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 31 43 Q 37 35 43 43 M 57 43 Q 63 35 69 43","role":"ink","line":true,"outline":false,"width":3},{"path":"M 38 57 Q 50 72 63 57","role":"ink","line":true,"outline":false,"width":3.4}],"motion":"bounce"},
+{"id":"reaction-laugh","title":"폭소","category":"감정","keywords":"폭소 laugh lol 爆笑 笑う","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 31 43 Q 37 35 43 43 M 57 43 Q 63 35 69 43","role":"ink","line":true,"outline":false,"width":3},{"path":"M 35 56 Q 50 61 65 56 C 64 74 36 76 35 56 Z","role":"ink"},{"path":"M 43 66 Q 50 59 57 66 Q 50 72 43 66 Z","role":"blush","outline":false},{"path":"M 19 49 Q 9 61 19 64 Q 27 58 19 49 Z","role":"blue"},{"path":"M 81 49 Q 91 61 81 64 Q 73 58 81 49 Z","role":"blue"}],"motion":"wiggle"},
+{"id":"reaction-love","title":"하트 눈","category":"감정","keywords":"하트 눈 love heart eyes 大好き ハート","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 37 51.8 C 27.5 45.5 24.5 38.5 30.3 36.0 C 33.5 33.9 36.0 35.5 37 38.4 C 38.0 35.5 40.5 33.9 43.7 36.0 C 49.5 38.5 46.5 45.5 37 51.8 Z","role":"blush"},{"path":"M 63 51.8 C 53.5 45.5 50.5 38.5 56.3 36.0 C 59.5 33.9 62.0 35.5 63 38.4 C 64.0 35.5 66.5 33.9 69.7 36.0 C 75.5 38.5 72.5 45.5 63 51.8 Z","role":"blush"},{"path":"M 38 57 Q 50 72 63 57","role":"ink","line":true,"outline":false,"width":3.4}],"motion":"heartbeat"},
+{"id":"reaction-cry","title":"눈물","category":"감정","keywords":"눈물 cry sad tear 泣く 涙","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 31 43 Q 37 49 43 43 M 57 43 Q 63 49 69 43","role":"ink","line":true,"outline":false,"width":3},{"path":"M 40 66 Q 50 56 60 66","role":"ink","line":true,"outline":false,"width":3.2},{"path":"M 32 49 Q 19 71 32 73 Q 45 71 32 49 Z","role":"blue"},{"path":"M 68 49 Q 55 71 68 73 Q 81 71 68 49 Z","role":"blue"}],"motion":"float"},
+{"id":"reaction-surprise","title":"깜짝","category":"감정","keywords":"깜짝 surprise shock omg びっくり 驚き","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 45 43 C 45 46.87 41.87 50 38 50 C 34.13 50 31 46.87 31 43 C 31 39.13 34.13 36 38 36 C 41.87 36 45 39.13 45 43 Z","role":"white"},{"path":"M 69 43 C 69 46.87 65.87 50 62 50 C 58.13 50 55 46.87 55 43 C 55 39.13 58.13 36 62 36 C 65.87 36 69 39.13 69 43 Z","role":"white"},{"path":"M 41 44 C 41 45.66 39.66 47 38 47 C 36.34 47 35 45.66 35 44 C 35 42.34 36.34 41 38 41 C 39.66 41 41 42.34 41 44 Z","role":"ink","outline":false},{"path":"M 65 44 C 65 45.66 63.66 47 62 47 C 60.34 47 59 45.66 59 44 C 59 42.34 60.34 41 62 41 C 63.66 41 65 42.34 65 44 Z","role":"ink","outline":false},{"path":"M 58 64 C 58 69.52 54.42 74 50 74 C 45.58 74 42 69.52 42 64 C 42 58.48 45.58 54 50 54 C 54.42 54 58 58.48 58 64 Z","role":"ink"},{"path":"M 82 6 L 83.63 14.37 L 92 16 L 83.63 17.63 L 82 26 L 80.37 17.63 L 72 16 L 80.37 14.37 Z","role":"accent"}],"motion":"pop"},
+{"id":"reaction-angry","title":"화남","category":"감정","keywords":"화남 angry mad 怒る イライラ","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 29 36 L 43 44 M 71 36 L 57 44","role":"ink","line":true,"outline":false,"width":4},{"path":"M 41 47 C 41 48.66 39.66 50 38 50 C 36.34 50 35 48.66 35 47 C 35 45.34 36.34 44 38 44 C 39.66 44 41 45.34 41 47 Z","role":"ink","outline":false},{"path":"M 65 47 C 65 48.66 63.66 50 62 50 C 60.34 50 59 48.66 59 47 C 59 45.34 60.34 44 62 44 C 63.66 44 65 45.34 65 47 Z","role":"ink","outline":false},{"path":"M 40 66 Q 50 55 60 66","role":"ink","line":true,"outline":false,"width":3.2},{"path":"M 78 17 L 78 26 M 73 21 L 83 21 M 85 30 L 90 35","role":"accent","line":true,"outline":false,"width":3.5}],"motion":"shake"},
+{"id":"reaction-blush","title":"부끄러움","category":"감정","keywords":"부끄러움 shy blush 照れる 恥ずかしい","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 41.8 43 C 41.8 45.1 40.1 46.8 38 46.8 C 35.9 46.8 34.2 45.1 34.2 43 C 34.2 40.9 35.9 39.2 38 39.2 C 40.1 39.2 41.8 40.9 41.8 43 Z","role":"ink","outline":false},{"path":"M 65.8 43 C 65.8 45.1 64.1 46.8 62 46.8 C 59.9 46.8 58.2 45.1 58.2 43 C 58.2 40.9 59.9 39.2 62 39.2 C 64.1 39.2 65.8 40.9 65.8 43 Z","role":"ink","outline":false},{"path":"M 38 57 Q 50 72 63 57","role":"ink","line":true,"outline":false,"width":3.4},{"path":"M 35 58 C 35 60.76 31.42 63 27 63 C 22.58 63 19 60.76 19 58 C 19 55.24 22.58 53 27 53 C 31.42 53 35 55.24 35 58 Z","role":"blush","outline":false},{"path":"M 81 58 C 81 60.76 77.42 63 73 63 C 68.58 63 65 60.76 65 58 C 65 55.24 68.58 53 73 53 C 77.42 53 81 55.24 81 58 Z","role":"blush","outline":false},{"path":"M 82 29.92 C 73.45 24.25 70.75 17.95 75.97 15.7 C 78.85 13.81 81.1 15.25 82 17.86 C 82.9 15.25 85.15 13.81 88.03 15.7 C 93.25 17.95 90.55 24.25 82 29.92 Z","role":"accent"}],"motion":null},
+{"id":"reaction-cool","title":"멋짐","category":"감정","keywords":"멋짐 cool sunglasses クール サングラス","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 22 37 L 78 37 L 75 48 Q 64 56 54 46 L 46 46 Q 34 56 25 48 Z","role":"ink"},{"path":"M 30 40 L 39 40 M 59 40 L 68 40","role":"white","line":true,"outline":false,"width":2},{"path":"M 38 57 Q 50 72 63 57","role":"ink","line":true,"outline":false,"width":3.4}],"motion":null},
+{"id":"reaction-sleep","title":"졸림","category":"감정","keywords":"졸림 sleepy tired zzz 眠い おやすみ","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 29 43 Q 37 49 45 43 M 55 43 Q 63 49 71 43","role":"ink","line":true,"outline":false,"width":3},{"path":"M 55 64 C 55 67.87 52.76 71 50 71 C 47.24 71 45 67.87 45 64 C 45 60.13 47.24 57 50 57 C 52.76 57 55 60.13 55 64 Z","role":"ink"},{"text":"Zz","box":[70,7,21,24],"role":"accent"}],"motion":null},
+{"id":"reaction-confused","title":"당황","category":"감정","keywords":"당황 confused puzzled question 困惑 はてな","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"primary"},{"path":"M 35 60 C 35 61.66 32.76 63 30 63 C 27.24 63 25 61.66 25 60 C 25 58.34 27.24 57 30 57 C 32.76 57 35 58.34 35 60 Z","role":"blush","outline":false},{"path":"M 75 60 C 75 61.66 72.76 63 70 63 C 67.24 63 65 61.66 65 60 C 65 58.34 67.24 57 70 57 C 72.76 57 75 58.34 75 60 Z","role":"blush","outline":false},{"path":"M 41 43 C 41 45.21 39.21 47 37 47 C 34.79 47 33 45.21 33 43 C 33 40.79 34.79 39 37 39 C 39.21 39 41 40.79 41 43 Z","role":"ink","outline":false},{"path":"M 65 46 C 65 47.66 63.66 49 62 49 C 60.34 49 59 47.66 59 46 C 59 44.34 60.34 43 62 43 C 63.66 43 65 44.34 65 46 Z","role":"ink","outline":false},{"path":"M 31 32 L 44 37 M 56 35 L 69 31","role":"ink","line":true,"outline":false,"width":2.2},{"path":"M 41 64 Q 48 59 61 64","role":"ink","line":true,"outline":false,"width":3},{"text":"?","box":[75,6,20,29],"role":"accent"}],"motion":null},
+{"id":"vlog-vlog","title":"브이로그","category":"브이로그","keywords":"브이로그 vlog video diary ブイログ 日記","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 12 28 L 88 28 L 80 50 L 88 72 L 12 72 L 20 50 Z","role":"primary"},{"path":"M 21 33 L 79 33 M 21 67 L 79 67","role":"white","line":true,"outline":false,"width":1.6},{"text":"VLOG","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":"bounce"},
+{"id":"vlog-today","title":"오늘","category":"브이로그","keywords":"오늘 today daily 今日","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 15 27 L 85 27 L 85 43 Q 72 50 85 57 L 85 73 L 15 73 L 15 57 Q 28 50 15 43 Z","role":"primary"},{"path":"M 28 34 L 72 34 M 28 66 L 72 66","role":"white","line":true,"outline":false,"width":1.6},{"text":"TODAY","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":"pop"},
+{"id":"vlog-daily","title":"일상 기록","category":"브이로그","keywords":"일상 기록 daily life 日常","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 10 30 L 76 30 L 90 50 L 76 70 L 10 70 Z","role":"primary"},{"path":"M 82 50 C 82 51.66 80.66 53 79 53 C 77.34 53 76 51.66 76 50 C 76 48.34 77.34 47 79 47 C 80.66 47 82 48.34 82 50 Z","role":"cream"},{"text":"DAILY","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":"float"},
+{"id":"vlog-weekend","title":"주말","category":"브이로그","keywords":"주말 weekend saturday sunday 週末","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 22 73 C 7 73 6 48 19 43 C 12 23 37 17 49 27 C 62 10 84 24 83 42 C 98 48 94 74 78 73 Z","role":"primary"},{"text":"WEEKEND","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":"swing"},
+{"id":"vlog-ootd","title":"오늘의 코디","category":"브이로그","keywords":"오늘의 코디 ootd outfit fashion 今日のコーデ","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 26 28 L 74 28 Q 92 28 92 46 L 92 54 Q 92 72 74 72 L 26 72 Q 8 72 8 54 L 8 46 Q 8 28 26 28 Z","role":"primary"},{"path":"M 19 34 L 81 34","role":"white","line":true,"outline":false,"width":1.7},{"text":"OOTD","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":"wiggle"},
+{"id":"vlog-night","title":"굿나잇","category":"브이로그","keywords":"굿나잇 good night おやすみ","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 22 73 C 7 73 6 48 19 43 C 12 23 37 17 49 27 C 62 10 84 24 83 42 C 98 48 94 74 78 73 Z","role":"primary"},{"text":"GOOD\nNIGHT","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":"breathe"},
+{"id":"vlog-morning","title":"좋은 아침","category":"브이로그","keywords":"좋은 아침 good morning おはよう","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 22 73 C 7 73 6 48 19 43 C 12 23 37 17 49 27 C 62 10 84 24 83 42 C 98 48 94 74 78 73 Z","role":"primary"},{"text":"GOOD\nMORNING","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":null},
+{"id":"vlog-myday","title":"나의 하루","category":"브이로그","keywords":"나의 하루 my day 私の一日","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 12 28 L 88 28 L 80 50 L 88 72 L 12 72 L 20 50 Z","role":"primary"},{"path":"M 21 33 L 79 33 M 21 67 L 79 67","role":"white","line":true,"outline":false,"width":1.6},{"text":"MY DAY","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":null},
+{"id":"vlog-memories","title":"추억","category":"브이로그","keywords":"추억 memories moments 思い出","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 15 27 L 85 27 L 85 43 Q 72 50 85 57 L 85 73 L 15 73 L 15 57 Q 28 50 15 43 Z","role":"primary"},{"path":"M 28 34 L 72 34 M 28 66 L 72 66","role":"white","line":true,"outline":false,"width":1.6},{"text":"MEMORIES","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":null},
+{"id":"vlog-newday","title":"새로운 하루","category":"브이로그","keywords":"새로운 하루 new day fresh start 新しい一日","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 10 30 L 76 30 L 90 50 L 76 70 L 10 70 Z","role":"primary"},{"path":"M 82 50 C 82 51.66 80.66 53 79 53 C 77.34 53 76 51.66 76 50 C 76 48.34 77.34 47 79 47 C 80.66 47 82 48.34 82 50 Z","role":"cream"},{"text":"NEW DAY","box":[15,34,70,32],"role":"ink"},{"path":"M 16 14 L 17.14 19.86 L 23 21 L 17.14 22.14 L 16 28 L 14.86 22.14 L 9 21 L 14.86 19.86 Z","role":"accent"},{"path":"M 84 72 L 85.14 77.86 L 91 79 L 85.14 80.14 L 84 86 L 82.86 80.14 L 77 79 L 82.86 77.86 Z","role":"secondary"}],"motion":null},
+{"id":"comic-talk","title":"대화 말풍선","category":"말풍선","keywords":"대화 말풍선 speech bubble talk 吹き出し 会話","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 24 21 L 76 21 Q 89 21 89 35 L 89 62 Q 89 76 76 76 L 47 76 L 30 88 L 32 76 L 24 76 Q 11 76 11 62 L 11 35 Q 11 21 24 21 Z","role":"primary"},{"text":"...","box":[20,29,60,40],"role":"ink"}],"motion":"pop"},
+{"id":"comic-think","title":"생각 구름","category":"말풍선","keywords":"생각 구름 thought cloud 考え 吹き出し","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 25 24 C 20 9 47 6 54 19 C 74 7 89 23 85 37 C 101 48 88 67 76 67 C 61 84 34 71 29 73 C 5 72 2 46 18 39 C 12 30 19 24 25 24 Z","role":"primary"},{"path":"M 28 85 C 28 87.21 26.21 89 24 89 C 21.79 89 20 87.21 20 85 C 20 82.79 21.79 81 24 81 C 26.21 81 28 82.79 28 85 Z","role":"primary"},{"path":"M 15 92 C 15 93.1 14.1 94 13 94 C 11.9 94 11 93.1 11 92 C 11 90.9 11.9 90 13 90 C 14.1 90 15 90.9 15 92 Z","role":"primary"},{"text":"...","box":[20,29,60,40],"role":"ink"}],"motion":"float"},
+{"id":"comic-shout","title":"외침","category":"말풍선","keywords":"외침 shout speech 叫ぶ","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 50 8 L 60 23 L 82 13 L 78 33 L 94 39 L 80 51 L 93 69 L 73 72 L 65 92 L 50 80 L 28 91 L 28 72 L 7 66 L 19 51 L 7 34 L 29 32 L 30 14 Z","role":"primary"},{"text":"HEY!","box":[20,29,60,40],"role":"ink"}],"motion":"wiggle"},
+{"id":"comic-wow","title":"와우","category":"말풍선","keywords":"와우 wow exciting わあ すごい","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 50 8 L 60 23 L 82 13 L 78 33 L 94 39 L 80 51 L 93 69 L 73 72 L 65 92 L 50 80 L 28 91 L 28 72 L 7 66 L 19 51 L 7 34 L 29 32 L 30 14 Z","role":"primary"},{"text":"WOW!","box":[20,29,60,40],"role":"ink"}],"motion":"bounce"},
+{"id":"comic-bang","title":"빵!","category":"말풍선","keywords":"빵! bang comic explosion ドン 効果音","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 50 8 L 60 23 L 82 13 L 78 33 L 94 39 L 80 51 L 93 69 L 73 72 L 65 92 L 50 80 L 28 91 L 28 72 L 7 66 L 19 51 L 7 34 L 29 32 L 30 14 Z","role":"primary"},{"text":"BANG!","box":[20,29,60,40],"role":"ink"}],"motion":"shake"},
+{"id":"comic-question","title":"물음표 말풍선","category":"말풍선","keywords":"물음표 말풍선 question what 疑問 はてな","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 19 64 C 5 57 12 37 22 34 C 13 10 44 10 51 22 C 65 9 86 18 82 35 C 98 40 94 62 82 65 C 84 82 60 87 50 78 C 35 89 17 79 19 64 Z","role":"primary"},{"text":"?","box":[20,29,60,40],"role":"ink"}],"motion":"swing"},
+{"id":"comic-shock","title":"충격","category":"말풍선","keywords":"충격 shock surprise 衝撃","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 50 8 L 60 23 L 82 13 L 78 33 L 94 39 L 80 51 L 93 69 L 73 72 L 65 92 L 50 80 L 28 91 L 28 72 L 7 66 L 19 51 L 7 34 L 29 32 L 30 14 Z","role":"primary"},{"text":"!!","box":[20,29,60,40],"role":"ink"}],"motion":null},
+{"id":"comic-whisper","title":"속삭임","category":"말풍선","keywords":"속삭임 whisper secret ひそひそ 秘密","palette":["B9BACD","F0F0F6","666A8D"],"layers":[{"path":"M 19 28 Q 19 15 35 15 L 69 15 Q 87 15 87 33 L 87 56 Q 87 73 69 73 L 58 73 L 61 86 L 44 73 L 35 73 Q 19 73 19 57 Z","role":"primary"},{"text":"psst","box":[20,29,60,40],"role":"ink"}],"motion":null},
+{"id":"comic-oops","title":"이런!","category":"말풍선","keywords":"이런! oops mistake しまった","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 24 21 L 76 21 Q 89 21 89 35 L 89 62 Q 89 76 76 76 L 47 76 L 30 88 L 32 76 L 24 76 Q 11 76 11 62 L 11 35 Q 11 21 24 21 Z","role":"primary"},{"text":"OOPS!","box":[20,29,60,40],"role":"ink"}],"motion":null},
+{"id":"comic-sleep","title":"수면 말풍선","category":"말풍선","keywords":"수면 말풍선 sleep zzz 眠り","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 25 24 C 20 9 47 6 54 19 C 74 7 89 23 85 37 C 101 48 88 67 76 67 C 61 84 34 71 29 73 C 5 72 2 46 18 39 C 12 30 19 24 25 24 Z","role":"primary"},{"path":"M 28 85 C 28 87.21 26.21 89 24 89 C 21.79 89 20 87.21 20 85 C 20 82.79 21.79 81 24 81 C 26.21 81 28 82.79 28 85 Z","role":"primary"},{"path":"M 15 92 C 15 93.1 14.1 94 13 94 C 11.9 94 11 93.1 11 92 C 11 90.9 11.9 90 13 90 C 14.1 90 15 90.9 15 92 Z","role":"primary"},{"text":"Zzz","box":[20,29,60,40],"role":"ink"}],"motion":null},
+{"id":"accent-arrow","title":"굵은 화살표","category":"포인트","keywords":"굵은 화살표 arrow direction pointer 矢印","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 13 43 L 58 43 L 58 23 L 87 50 L 58 77 L 58 57 L 13 57 Z","role":"primary"},{"path":"M 17 19 L 18.14 24.86 L 24 26 L 18.14 27.14 L 17 33 L 15.86 27.14 L 10 26 L 15.86 24.86 Z","role":"accent"}],"motion":"slide"},
+{"id":"accent-curved","title":"곡선 화살표","category":"포인트","keywords":"곡선 화살표 curved arrow 曲線 矢印","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 15 70 C 16 30 42 18 66 36 L 66 21 L 89 45 L 63 64 L 64 48 C 43 35 29 48 28 70 Z","role":"primary"},{"path":"M 19 75 L 30 75","role":"accent","line":true,"outline":false,"width":3}],"motion":"swing"},
+{"id":"accent-check","title":"체크 표시","category":"포인트","keywords":"체크 표시 check tick yes チェック","palette":["B9DC77","ECF7CE","5D9C5F"],"layers":[{"path":"M 83 50 C 83 68.23 68.23 83 50 83 C 31.77 83 17 68.23 17 50 C 17 31.77 31.77 17 50 17 C 68.23 17 83 31.77 83 50 Z","role":"secondary"},{"path":"M 27 50 L 44 67 L 74 33","role":"primary","line":true,"outline":false,"width":11}],"motion":"pop"},
+{"id":"accent-circle","title":"동그라미 표시","category":"포인트","keywords":"동그라미 표시 circle highlight marker 丸 囲み マーカー","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 71 23 C 39 6 12 32 16 57 C 20 82 55 92 77 71 C 99 48 78 18 54 19","role":"primary","line":true,"outline":false,"width":7},{"path":"M 28 81 Q 49 91 71 79","role":"accent","line":true,"outline":false,"width":2}],"motion":"breathe"},
+{"id":"accent-underline","title":"손그림 밑줄","category":"포인트","keywords":"손그림 밑줄 underline stroke highlighter 下線 蛍光ペン","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 11 56 C 34 44 59 58 88 43","role":"primary","line":true,"outline":false,"width":12},{"path":"M 19 69 Q 51 55 83 63","role":"accent","line":true,"outline":false,"width":3.5}],"motion":"wiggle"},
+{"id":"accent-sparkle","title":"트리플 반짝임","category":"포인트","keywords":"트리플 반짝임 sparkle star shine きらきら","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 45 19 L 50.04 44.96 L 76 50 L 50.04 55.04 L 45 81 L 39.96 55.04 L 14 50 L 39.96 44.96 Z","role":"primary"},{"path":"M 77 11 L 79.11 21.89 L 90 24 L 79.11 26.11 L 77 37 L 74.89 26.11 L 64 24 L 74.89 21.89 Z","role":"accent"},{"path":"M 78 63 L 79.46 70.54 L 87 72 L 79.46 73.46 L 78 81 L 76.54 73.46 L 69 72 L 76.54 70.54 Z","role":"secondary"}],"motion":"twinkle"},
+{"id":"accent-target","title":"조준 표시","category":"포인트","keywords":"조준 표시 target focus spotlight 注目 目印","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 82 50 C 82 67.67 67.67 82 50 82 C 32.33 82 18 67.67 18 50 C 18 32.33 32.33 18 50 18 C 67.67 18 82 32.33 82 50 Z","role":"secondary"},{"path":"M 73 50 C 73 62.7 62.7 73 50 73 C 37.3 73 27 62.7 27 50 C 27 37.3 37.3 27 50 27 C 62.7 27 73 37.3 73 50 Z","role":"primary"},{"path":"M 61 50 C 61 56.08 56.08 61 50 61 C 43.92 61 39 56.08 39 50 C 39 43.92 43.92 39 50 39 C 56.08 39 61 43.92 61 50 Z","role":"cream"},{"path":"M 50 9 L 50 24 M 50 76 L 50 91 M 9 50 L 24 50 M 76 50 L 91 50","role":"accent","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"accent-lightning","title":"번개 강조","category":"포인트","keywords":"번개 강조 lightning bolt energy 稲妻 電気","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 53 8 L 26 53 L 47 53 L 39 92 L 78 38 L 56 38 Z","role":"primary"},{"path":"M 79 7 L 80.63 15.37 L 89 17 L 80.63 18.63 L 79 27 L 77.37 18.63 L 69 17 L 77.37 15.37 Z","role":"accent"}],"motion":null},
+{"id":"accent-rays","title":"집중선","category":"포인트","keywords":"집중선 comic emphasis rays 集中線","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 50 8 L 50 36 M 19 18 L 36 40 M 8 50 L 32 50 M 19 82 L 37 63 M 50 92 L 50 68 M 81 82 L 63 63 M 92 50 L 68 50 M 81 18 L 63 40","role":"primary","line":true,"outline":false,"width":6}],"motion":null},
+{"id":"accent-flame","title":"불꽃 포인트","category":"포인트","keywords":"불꽃 포인트 flame fire hot 炎 火","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 52 10 C 63 30 56 38 70 34 C 88 59 75 87 50 89 C 23 89 15 67 29 46 C 29 63 40 56 39 42 C 38 31 44 18 52 10 Z","role":"primary"},{"path":"M 51 50 C 63 63 66 76 51 80 C 37 80 34 66 51 50 Z","role":"secondary"}],"motion":null},
+{"id":"travel-plane","title":"비행기","category":"여행","keywords":"비행기 airplane flight trip 飛行機 旅行","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 45 10 Q 50 6 55 10 L 58 37 L 87 58 L 87 68 L 58 57 L 57 77 L 67 84 L 67 90 L 50 85 L 33 90 L 33 84 L 43 77 L 42 57 L 13 68 L 13 58 L 42 37 Z","role":"primary"},{"path":"M 50 17 L 50 17 Q 53 17 53 20 L 53 28 Q 53 31 50 31 L 50 31 Q 47 31 47 28 L 47 20 Q 47 17 50 17 Z","role":"secondary","outline":false},{"path":"M 15 20 L 26 13 M 11 35 L 22 32","role":"accent","line":true,"outline":false,"width":3}],"motion":"float"},
+{"id":"travel-luggage","title":"캐리어","category":"여행","keywords":"캐리어 luggage suitcase スーツケース","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 44 9 L 56 9 Q 61 9 61 14 L 61 31 Q 61 36 56 36 L 44 36 Q 39 36 39 31 L 39 14 Q 39 9 44 9 Z","role":"accent"},{"path":"M 31 31 L 69 31 Q 79 31 79 41 L 79 76 Q 79 86 69 86 L 31 86 Q 21 86 21 76 L 21 41 Q 21 31 31 31 Z","role":"primary"},{"path":"M 34 40 L 66 40 Q 72 40 72 46 L 72 69 Q 72 75 66 75 L 34 75 Q 28 75 28 69 L 28 46 Q 28 40 34 40 Z","role":"secondary"},{"path":"M 37 35 L 37 82 M 63 35 L 63 82","role":"accent","line":true,"outline":false,"width":3},{"path":"M 36 88 C 36 90.21 34.21 92 32 92 C 29.79 92 28 90.21 28 88 C 28 85.79 29.79 84 32 84 C 34.21 84 36 85.79 36 88 Z","role":"ink"},{"path":"M 72 88 C 72 90.21 70.21 92 68 92 C 65.79 92 64 90.21 64 88 C 64 85.79 65.79 84 68 84 C 70.21 84 72 85.79 72 88 Z","role":"ink"},{"path":"M 49 44 L 60 49 L 55 60 L 45 55 Z","role":"white"}],"motion":"swing"},
+{"id":"travel-map","title":"여행 지도","category":"여행","keywords":"여행 지도 map route 地図 ルート","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 11 25 L 35 13 L 64 25 L 88 13 L 88 75 L 64 87 L 35 75 L 11 87 Z","role":"secondary"},{"path":"M 35 15 L 35 74 M 64 27 L 64 86","role":"accent","line":true,"outline":false,"width":2.5},{"path":"M 20 66 Q 37 36 44 58 Q 61 79 77 37","role":"primary","line":true,"outline":false,"width":5},{"path":"M 80 35 C 80 37.76 77.76 40 75 40 C 72.24 40 70 37.76 70 35 C 70 32.24 72.24 30 75 30 C 77.76 30 80 32.24 80 35 Z","role":"blush"}],"motion":"wiggle"},
+{"id":"travel-camera","title":"카메라","category":"여행","keywords":"카메라 camera photo travel カメラ 写真","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 35 20 L 58 20 Q 64 20 64 26 L 64 29 Q 64 35 58 35 L 35 35 Q 29 35 29 29 L 29 26 Q 29 20 35 20 Z","role":"accent"},{"path":"M 22 31 L 78 31 Q 90 31 90 43 L 90 73 Q 90 85 78 85 L 22 85 Q 10 85 10 73 L 10 43 Q 10 31 22 31 Z","role":"primary"},{"path":"M 24 38 L 76 38 Q 83 38 83 45 L 83 71 Q 83 78 76 78 L 24 78 Q 17 78 17 71 L 17 45 Q 17 38 24 38 Z","role":"secondary"},{"path":"M 72 57 C 72 68.05 63.05 77 52 77 C 40.95 77 32 68.05 32 57 C 32 45.95 40.95 37 52 37 C 63.05 37 72 45.95 72 57 Z","role":"ink"},{"path":"M 66 57 C 66 64.73 59.73 71 52 71 C 44.27 71 38 64.73 38 57 C 38 49.27 44.27 43 52 43 C 59.73 43 66 49.27 66 57 Z","role":"blue"},{"path":"M 52 51 C 52 53.76 49.76 56 47 56 C 44.24 56 42 53.76 42 51 C 42 48.24 44.24 46 47 46 C 49.76 46 52 48.24 52 51 Z","role":"white","outline":false},{"path":"M 72 40 L 77 40 Q 79 40 79 42 L 79 44 Q 79 46 77 46 L 72 46 Q 70 46 70 44 L 70 42 Q 70 40 72 40 Z","role":"yellow"}],"motion":"pop"},
+{"id":"travel-beach","title":"해변","category":"여행","keywords":"해변 beach ocean palm ビーチ 海","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 87 78 C 87 85.73 70.43 92 50 92 C 29.57 92 13 85.73 13 78 C 13 70.27 29.57 64 50 64 C 70.43 64 87 70.27 87 78 Z","role":"cream"},{"path":"M 88 27 C 88 34.18 82.18 40 75 40 C 67.82 40 62 34.18 62 27 C 62 19.82 67.82 14 75 14 C 82.18 14 88 19.82 88 27 Z","role":"yellow"},{"path":"M 40 78 Q 48 46 53 34 L 59 36 Q 52 58 52 78 Z","role":"brown"},{"path":"M 56 34 Q 26 13 15 36 Q 37 27 49 40 Q 27 40 27 55 Q 42 45 54 42 Q 74 42 84 54 Q 84 35 65 36 Q 84 24 77 18 Q 62 19 56 34 Z","role":"green"},{"path":"M 16 76 Q 23 70 30 76 M 62 84 Q 71 79 79 84","role":"primary","line":true,"outline":false,"width":3}],"motion":"breathe"},
+{"id":"travel-tent","title":"캠핑","category":"여행","keywords":"캠핑 tent camping outdoors キャンプ テント","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 9 80 L 50 17 L 91 80 Z","role":"primary"},{"path":"M 50 17 L 50 80 L 91 80 Z","role":"accent"},{"path":"M 50 42 L 30 80 L 70 80 Z","role":"cream"},{"path":"M 50 18 L 58 8 M 50 18 L 42 8","role":"ink","line":true,"outline":false,"width":2.5},{"path":"M 78 14 L 80.38 19.72 L 86.56 20.22 L 81.85 24.25 L 83.29 30.28 L 78 27.05 L 72.71 30.28 L 74.15 24.25 L 69.44 20.22 L 75.62 19.72 Z","role":"yellow"}],"motion":"float"},
+{"id":"travel-mountain","title":"산과 일출","category":"여행","keywords":"산과 일출 mountain sunrise hiking 山 日の出","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 83 30 C 83 39.39 75.39 47 66 47 C 56.61 47 49 39.39 49 30 C 49 20.61 56.61 13 66 13 C 75.39 13 83 20.61 83 30 Z","role":"yellow"},{"path":"M 7 79 L 40 27 L 62 58 L 78 35 L 93 79 Z","role":"primary"},{"path":"M 26 48 L 40 27 L 53 45 L 44 42 L 38 49 Z","role":"white"},{"path":"M 66 52 L 78 35 L 88 55 L 78 49 L 74 54 Z","role":"white"},{"path":"M 14 86 L 87 86","role":"accent","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"travel-pin","title":"위치 핀","category":"여행","keywords":"위치 핀 map location pin gps 地図 位置","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 50 10 C 31 10 20 22 20 41 C 20 59 50 91 50 91 C 50 91 80 59 80 41 C 80 22 69 10 50 10 Z","role":"primary"},{"path":"M 64 40 C 64 47.73 57.73 54 50 54 C 42.27 54 36 47.73 36 40 C 36 32.27 42.27 26 50 26 C 57.73 26 64 32.27 64 40 Z","role":"secondary"},{"path":"M 80 10 L 81.46 17.54 L 89 19 L 81.46 20.46 L 80 28 L 78.54 20.46 L 71 19 L 78.54 17.54 Z","role":"accent"}],"motion":null},
+{"id":"travel-train","title":"기차","category":"여행","keywords":"기차 train railway 電車 鉄道","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 36 12 L 64 12 Q 80 12 80 28 L 80 65 Q 80 81 64 81 L 36 81 Q 20 81 20 65 L 20 28 Q 20 12 36 12 Z","role":"primary"},{"path":"M 33 21 L 67 21 Q 73 21 73 27 L 73 42 Q 73 48 67 48 L 33 48 Q 27 48 27 42 L 27 27 Q 27 21 33 21 Z","role":"secondary"},{"path":"M 50 23 L 50 47","role":"accent","line":true,"outline":false,"width":2.5},{"path":"M 41 65 C 41 68.31 38.31 71 35 71 C 31.69 71 29 68.31 29 65 C 29 61.69 31.69 59 35 59 C 38.31 59 41 61.69 41 65 Z","role":"cream"},{"path":"M 71 65 C 71 68.31 68.31 71 65 71 C 61.69 71 59 68.31 59 65 C 59 61.69 61.69 59 65 59 C 68.31 59 71 61.69 71 65 Z","role":"cream"},{"path":"M 35 80 L 24 91 M 65 80 L 76 91 M 30 86 L 70 86","role":"ink","line":true,"outline":false,"width":4}],"motion":null},
+{"id":"travel-balloon","title":"열기구","category":"여행","keywords":"열기구 hot air balloon sky 熱気球 空","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 81 37 C 81 53.02 67.12 66 50 66 C 32.88 66 19 53.02 19 37 C 19 20.98 32.88 8 50 8 C 67.12 8 81 20.98 81 37 Z","role":"primary"},{"path":"M 50 8 C 68 15 69 55 50 66 C 31 55 32 15 50 8 Z","role":"secondary"},{"path":"M 35 61 L 43 77 M 65 61 L 57 77","role":"ink","line":true,"outline":false,"width":2.4},{"path":"M 43 76 L 57 76 Q 61 76 61 80 L 61 86 Q 61 90 57 90 L 43 90 Q 39 90 39 86 L 39 80 Q 39 76 43 76 Z","role":"brown"},{"path":"M 83 9 L 84.3 15.7 L 91 17 L 84.3 18.3 L 83 25 L 81.7 18.3 L 75 17 L 81.7 15.7 Z","role":"accent"}],"motion":null},
+{"id":"food-coffee","title":"커피","category":"음식","keywords":"커피 coffee latte cafe コーヒー カフェ","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 87 78 C 87 84.08 70.43 89 50 89 C 29.57 89 13 84.08 13 78 C 13 71.92 29.57 67 50 67 C 70.43 67 87 71.92 87 78 Z","role":"secondary"},{"path":"M 29 30 L 72 30 L 68 65 Q 52 82 33 65 Z","role":"primary"},{"path":"M 72 36 C 93 31 94 58 70 59","role":"accent","line":true,"outline":false,"width":6},{"path":"M 71 34 C 71 37.31 61.6 40 50 40 C 38.4 40 29 37.31 29 34 C 29 30.69 38.4 28 50 28 C 61.6 28 71 30.69 71 34 Z","role":"brown"},{"path":"M 50 41.04 C 42.4 36.0 40.0 30.4 44.64 28.4 C 47.2 26.72 49.2 28.0 50 30.32 C 50.8 28.0 52.8 26.72 55.36 28.4 C 60.0 30.4 57.6 36.0 50 41.04 Z","role":"cream","outline":false},{"path":"M 38 23 Q 32 15 39 9 M 52 23 Q 46 15 53 9 M 65 23 Q 59 15 66 9","role":"accent","line":true,"outline":false,"width":2.8}],"motion":"breathe"},
+{"id":"food-cake","title":"케이크","category":"음식","keywords":"케이크 cake dessert birthday ケーキ デザート","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 15 57 L 48 26 L 85 50 L 85 77 L 15 77 Z","role":"secondary"},{"path":"M 15 57 L 48 26 L 85 50 L 52 63 Z","role":"primary"},{"path":"M 15 67 L 85 67","role":"accent","line":true,"outline":false,"width":5},{"path":"M 58 28 C 58 31.87 54.87 35 51 35 C 47.13 35 44 31.87 44 28 C 44 24.13 47.13 21 51 21 C 54.87 21 58 24.13 58 28 Z","role":"blush"},{"path":"M 51 22 Q 60 14 65 19","role":"green","line":true,"outline":false,"width":2.6}],"motion":"bounce"},
+{"id":"food-donut","title":"도넛","category":"음식","keywords":"도넛 donut doughnut dessert ドーナツ","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 85 50 C 85 69.33 69.33 85 50 85 C 30.67 85 15 69.33 15 50 C 15 30.67 30.67 15 50 15 C 69.33 15 85 30.67 85 50 Z","role":"brown"},{"path":"M 50 15 C 69 15 87 32 84 50 C 75 58 71 44 62 51 C 54 62 45 45 37 54 C 27 61 24 48 16 52 C 12 32 26 15 50 15 Z","role":"primary"},{"path":"M 63 50 C 63 57.18 57.18 63 50 63 C 42.82 63 37 57.18 37 50 C 37 42.82 42.82 37 50 37 C 57.18 37 63 42.82 63 50 Z","role":"cream"},{"path":"M 27 32 L 35 35 M 44 23 L 47 30 M 61 24 L 67 28 M 74 36 L 73 43 M 24 48 L 31 45","role":"accent","line":true,"outline":false,"width":3.2}],"motion":"spin"},
+{"id":"food-ramen","title":"라멘","category":"음식","keywords":"라멘 ramen noodle soup ラーメン 麺","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 86 48 C 86 55.18 69.88 61 50 61 C 30.12 61 14 55.18 14 48 C 14 40.82 30.12 35 50 35 C 69.88 35 86 40.82 86 48 Z","role":"cream"},{"path":"M 14 49 L 86 49 Q 78 84 50 85 Q 22 84 14 49 Z","role":"primary"},{"path":"M 26 55 Q 35 49 43 57 Q 51 63 60 54 Q 70 48 77 55","role":"yellow","line":true,"outline":false,"width":3.4},{"path":"M 50 46 C 50 49.31 45.08 52 39 52 C 32.92 52 28 49.31 28 46 C 28 42.69 32.92 40 39 40 C 45.08 40 50 42.69 50 46 Z","role":"white"},{"path":"M 43 46 C 43 48.21 41.21 50 39 50 C 36.79 50 35 48.21 35 46 C 35 43.79 36.79 42 39 42 C 41.21 42 43 43.79 43 46 Z","role":"yellow","outline":false},{"path":"M 48 35 L 82 10 M 55 38 L 89 18","role":"brown","line":true,"outline":false,"width":4}],"motion":"float"},
+{"id":"food-sushi","title":"초밥","category":"음식","keywords":"초밥 sushi japanese food 寿司 すし","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 29 48 L 71 48 Q 83 48 83 60 L 83 66 Q 83 78 71 78 L 29 78 Q 17 78 17 66 L 17 60 Q 17 48 29 48 Z","role":"cream"},{"path":"M 12 43 Q 48 24 87 39 L 88 57 Q 52 42 12 60 Z","role":"primary"},{"path":"M 27 43 L 38 53 M 43 37 L 55 48 M 59 35 L 70 45","role":"white","line":true,"outline":false,"width":3},{"path":"M 46 40 L 53 40 Q 57 40 57 44 L 57 75 Q 57 79 53 79 L 46 79 Q 42 79 42 75 L 42 44 Q 42 40 46 40 Z","role":"ink"}],"motion":"wiggle"},
+{"id":"food-pizza","title":"피자","category":"음식","keywords":"피자 pizza slice ピザ","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 50 87 L 16 25 L 85 25 Z","role":"secondary"},{"path":"M 16 25 Q 50 8 85 25 L 79 36 Q 50 23 22 36 Z","role":"brown"},{"path":"M 50 83 L 25 38 L 75 38 Z","role":"primary"},{"path":"M 53 48 C 53 51.31 50.31 54 47 54 C 43.69 54 41 51.31 41 48 C 41 44.69 43.69 42 47 42 C 50.31 42 53 44.69 53 48 Z","role":"blush"},{"path":"M 63 60 C 63 62.76 60.76 65 58 65 C 55.24 65 53 62.76 53 60 C 53 57.24 55.24 55 58 55 C 60.76 55 63 57.24 63 60 Z","role":"blush"},{"path":"M 44 62 C 44 64.21 42.21 66 40 66 C 37.79 66 36 64.21 36 62 C 36 59.79 37.79 58 40 58 C 42.21 58 44 59.79 44 62 Z","role":"green"}],"motion":"swing"},
+{"id":"food-burger","title":"햄버거","category":"음식","keywords":"햄버거 burger hamburger ハンバーガー","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 14 41 Q 13 16 50 15 Q 87 16 86 41 Z","role":"primary"},{"path":"M 15 46 L 85 46","role":"green","line":true,"outline":false,"width":7},{"path":"M 20 50 L 80 50 Q 86 50 86 56 L 86 59 Q 86 65 80 65 L 20 65 Q 14 65 14 59 L 14 56 Q 14 50 20 50 Z","role":"brown"},{"path":"M 15 58 L 85 58 L 67 68 L 53 62 L 38 68 Z","role":"yellow"},{"path":"M 15 70 L 85 70 Q 85 86 50 86 Q 15 86 15 70 Z","role":"primary"},{"path":"M 33 26 L 36 29 M 50 24 L 53 27 M 66 29 L 69 26","role":"cream","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"food-beer","title":"맥주","category":"음식","keywords":"맥주 beer cheers drink ビール 乾杯","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 26 29 L 70 29 L 70 83 Q 50 89 26 83 Z","role":"secondary"},{"path":"M 78 37 L 81 37 Q 89 37 89 45 L 89 63 Q 89 71 81 71 L 78 71 Q 70 71 70 63 L 70 45 Q 70 37 78 37 Z","role":"primary"},{"path":"M 76 44 L 77 44 Q 81 44 81 48 L 81 60 Q 81 64 77 64 L 76 64 Q 72 64 72 60 L 72 48 Q 72 44 76 44 Z","role":"cream"},{"path":"M 36 41 L 60 41 Q 65 41 65 46 L 65 73 Q 65 78 60 78 L 36 78 Q 31 78 31 73 L 31 46 Q 31 41 36 41 Z","role":"primary"},{"path":"M 46 28 C 46 34.08 41.08 39 35 39 C 28.92 39 24 34.08 24 28 C 24 21.92 28.92 17 35 17 C 41.08 17 46 21.92 46 28 Z","role":"white"},{"path":"M 62 22 C 62 29.18 56.18 35 49 35 C 41.82 35 36 29.18 36 22 C 36 14.82 41.82 9 49 9 C 56.18 9 62 14.82 62 22 Z","role":"white"},{"path":"M 75 28 C 75 34.08 70.08 39 64 39 C 57.92 39 53 34.08 53 28 C 53 21.92 57.92 17 64 17 C 70.08 17 75 21.92 75 28 Z","role":"white"},{"path":"M 41 48 L 41 71 M 55 48 L 55 71","role":"cream","line":true,"outline":false,"width":2}],"motion":null},
+{"id":"food-croissant","title":"크루아상","category":"음식","keywords":"크루아상 croissant pastry bakery クロワッサン パン","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 14 33 Q 30 11 50 19 Q 74 11 86 33 Q 94 58 76 78 Q 68 79 70 64 Q 56 71 50 60 Q 39 71 30 64 Q 31 79 23 78 Q 6 61 14 33 Z","role":"primary"},{"path":"M 29 24 Q 22 43 32 61 M 46 21 Q 39 40 48 59 M 70 24 Q 78 43 68 61","role":"accent","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"food-icecream","title":"아이스크림","category":"음식","keywords":"아이스크림 ice cream summer アイスクリーム","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 30 55 L 70 55 L 50 91 Z","role":"brown"},{"path":"M 37 64 L 57 81 M 63 64 L 44 81","role":"cream","line":true,"outline":false,"width":2},{"path":"M 73 35 C 73 47.7 62.7 58 50 58 C 37.3 58 27 47.7 27 35 C 27 22.3 37.3 12 50 12 C 62.7 12 73 22.3 73 35 Z","role":"primary"},{"path":"M 27 36 L 73 36 Q 83 53 69 57 Q 60 64 51 57 Q 40 64 31 57 Q 18 55 27 36 Z","role":"primary"},{"path":"M 80 12 L 81.46 19.54 L 89 21 L 81.46 22.46 L 80 30 L 78.54 22.46 L 71 21 L 78.54 19.54 Z","role":"accent"}],"motion":null},
+{"id":"decor-heart","title":"하트 리본","category":"감성","keywords":"하트 리본 heart ribbon love ハート リボン","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 50 76.92 C 17.700000000000003 55.5 7.5 31.7 27.22 23.200000000000003 C 38.1 16.06 46.6 21.5 50 31.36 C 53.4 21.5 61.9 16.06 72.78 23.200000000000003 C 92.5 31.7 82.3 55.5 50 76.92 Z","role":"primary"},{"path":"M 36 70 Q 16 78 18 89 L 42 83 L 50 68 Z","role":"accent"},{"path":"M 64 70 Q 84 78 82 89 L 58 83 L 50 68 Z","role":"accent"},{"path":"M 57 70 C 57 73.87 53.87 77 50 77 C 46.13 77 43 73.87 43 70 C 43 66.13 46.13 63 50 63 C 53.87 63 57 66.13 57 70 Z","role":"secondary"}],"motion":"heartbeat"},
+{"id":"decor-star","title":"별빛","category":"감성","keywords":"별빛 little star starlight 星 星明かり","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 47 14 L 56.26 36.26 L 80.29 38.18 L 61.98 53.87 L 67.57 77.32 L 47 64.75 L 26.43 77.32 L 32.02 53.87 L 13.71 38.18 L 37.74 36.26 Z","role":"primary"},{"path":"M 78 7 L 81.17 14.63 L 89.41 15.29 L 83.14 20.67 L 85.05 28.71 L 78 24.4 L 70.95 28.71 L 72.86 20.67 L 66.59 15.29 L 74.83 14.63 Z","role":"accent"},{"path":"M 80 64 L 82.38 69.72 L 88.56 70.22 L 83.85 74.25 L 85.29 80.28 L 80 77.05 L 74.71 80.28 L 76.15 74.25 L 71.44 70.22 L 77.62 69.72 Z","role":"secondary"},{"path":"M 39 48 C 39 50.21 37.66 52 36 52 C 34.34 52 33 50.21 33 48 C 33 45.79 34.34 44 36 44 C 37.66 44 39 45.79 39 48 Z","role":"ink","outline":false},{"path":"M 61 48 C 61 50.21 59.66 52 58 52 C 56.34 52 55 50.21 55 48 C 55 45.79 56.34 44 58 44 C 59.66 44 61 45.79 61 48 Z","role":"ink","outline":false},{"path":"M 42 59 Q 47 65 52 59","role":"ink","line":true,"outline":false,"width":2}],"motion":"twinkle"},
+{"id":"decor-flower","title":"데이지","category":"감성","keywords":"데이지 daisy flower bloom デイジー 花","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 87 50 C 87 57.73 80.73 64 73 64 C 65.27 64 59 57.73 59 50 C 59 42.27 65.27 36 73 36 C 80.73 36 87 42.27 87 50 Z","role":"primary"},{"path":"M 75.5 69.92 C 75.5 77.65 69.23 83.92 61.5 83.92 C 53.77 83.92 47.5 77.65 47.5 69.92 C 47.5 62.19 53.77 55.92 61.5 55.92 C 69.23 55.92 75.5 62.19 75.5 69.92 Z","role":"primary"},{"path":"M 52.5 69.92 C 52.5 77.65 46.23 83.92 38.5 83.92 C 30.77 83.92 24.5 77.65 24.5 69.92 C 24.5 62.19 30.77 55.92 38.5 55.92 C 46.23 55.92 52.5 62.19 52.5 69.92 Z","role":"primary"},{"path":"M 41 50 C 41 57.73 34.73 64 27 64 C 19.27 64 13 57.73 13 50 C 13 42.27 19.27 36 27 36 C 34.73 36 41 42.27 41 50 Z","role":"primary"},{"path":"M 52.5 30.08 C 52.5 37.81 46.23 44.08 38.5 44.08 C 30.77 44.08 24.5 37.81 24.5 30.08 C 24.5 22.35 30.77 16.08 38.5 16.08 C 46.23 16.08 52.5 22.35 52.5 30.08 Z","role":"primary"},{"path":"M 75.5 30.08 C 75.5 37.81 69.23 44.08 61.5 44.08 C 53.77 44.08 47.5 37.81 47.5 30.08 C 47.5 22.35 53.77 16.08 61.5 16.08 C 69.23 16.08 75.5 22.35 75.5 30.08 Z","role":"primary"},{"path":"M 66 50 C 66 58.84 58.84 66 50 66 C 41.16 66 34 58.84 34 50 C 34 41.16 41.16 34 50 34 C 58.84 34 66 41.16 66 50 Z","role":"yellow"},{"path":"M 47 46 C 47 47.1 46.1 48 45 48 C 43.9 48 43 47.1 43 46 C 43 44.9 43.9 44 45 44 C 46.1 44 47 44.9 47 46 Z","role":"ink","outline":false},{"path":"M 57 46 C 57 47.1 56.1 48 55 48 C 53.9 48 53 47.1 53 46 C 53 44.9 53.9 44 55 44 C 56.1 44 57 44.9 57 46 Z","role":"ink","outline":false},{"path":"M 45 55 Q 50 60 55 55","role":"ink","line":true,"outline":false,"width":2}],"motion":"spin"},
+{"id":"decor-ribbon","title":"리본","category":"감성","keywords":"리본 bow ribbon gift リボン 蝶結び","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 47 43 C 20 15 5 23 13 49 C 20 66 39 55 47 48 Z","role":"primary"},{"path":"M 53 43 C 80 15 95 23 87 49 C 80 66 61 55 53 48 Z","role":"primary"},{"path":"M 43 48 L 32 87 L 43 81 L 49 86 L 54 49 Z","role":"accent"},{"path":"M 57 48 L 68 87 L 57 81 L 51 86 L 46 49 Z","role":"accent"},{"path":"M 48 38 L 52 38 Q 57 38 57 43 L 57 51 Q 57 56 52 56 L 48 56 Q 43 56 43 51 L 43 43 Q 43 38 48 38 Z","role":"secondary"}],"motion":"swing"},
+{"id":"decor-masking","title":"마스킹 테이프","category":"감성","keywords":"마스킹 테이프 masking tape journal マスキングテープ","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 10 35 L 87 24 L 83 33 L 91 39 L 86 46 L 92 54 L 88 63 L 12 76 L 17 67 L 10 60 L 15 52 L 8 44 Z","role":"primary"},{"path":"M 25 56.16 C 18.35 51.75 16.25 46.85 20.31 45.1 C 22.55 43.63 24.3 44.75 25 46.78 C 25.7 44.75 27.45 43.63 29.69 45.1 C 33.75 46.85 31.65 51.75 25 56.16 Z","role":"secondary","outline":false},{"path":"M 43 56.16 C 36.35 51.75 34.25 46.85 38.31 45.1 C 40.55 43.63 42.3 44.75 43 46.78 C 43.7 44.75 45.45 43.63 47.69 45.1 C 51.75 46.85 49.65 51.75 43 56.16 Z","role":"secondary","outline":false},{"path":"M 61 56.16 C 54.35 51.75 52.25 46.85 56.31 45.1 C 58.55 43.63 60.3 44.75 61 46.78 C 61.7 44.75 63.45 43.63 65.69 45.1 C 69.75 46.85 67.65 51.75 61 56.16 Z","role":"secondary","outline":false},{"path":"M 78 51.16 C 71.35 46.75 69.25 41.85 73.31 40.1 C 75.55 38.63 77.3 39.75 78 41.78 C 78.7 39.75 80.45 38.63 82.69 40.1 C 86.75 41.85 84.65 46.75 78 51.16 Z","role":"secondary","outline":false}],"motion":"wiggle"},
+{"id":"decor-polaroid","title":"폴라로이드 프레임","category":"감성","keywords":"폴라로이드 프레임 polaroid photo frame scrapbook インスタント写真 フレーム","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 17 11 L 82 11 L 82 89 L 17 89 Z M 24 18 L 24 68 L 75 68 L 75 18 Z","role":"primary"},{"path":"M 30 79 L 67 79","role":"accent","line":true,"outline":false,"width":2},{"path":"M 79 87.92 C 70.45 82.25 67.75 75.95 72.97 73.7 C 75.85 71.81 78.1 73.25 79 75.86 C 79.9 73.25 82.15 71.81 85.03 73.7 C 90.25 75.95 87.55 82.25 79 87.92 Z","role":"blush"}],"motion":"float"},
+{"id":"decor-moon","title":"초승달","category":"감성","keywords":"초승달 crescent moon 三日月 月","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 67 13 C 25 4 7 43 26 72 C 44 97 79 84 85 63 C 61 81 25 54 41 28 Q 50 15 67 13 Z","role":"primary"},{"path":"M 73 16 L 74.95 26.05 L 85 28 L 74.95 29.95 L 73 40 L 71.05 29.95 L 61 28 L 71.05 26.05 Z","role":"secondary"},{"path":"M 86 41 L 87.14 46.86 L 93 48 L 87.14 49.14 L 86 55 L 84.86 49.14 L 79 48 L 84.86 46.86 Z","role":"accent"}],"motion":null},
+{"id":"decor-rainbow","title":"무지개","category":"감성","keywords":"무지개 rainbow pastel 虹","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 15 73 C 15 15 85 15 85 73","role":"blush","line":true,"outline":false,"width":11},{"path":"M 26 73 C 26 30 74 30 74 73","role":"yellow","line":true,"outline":false,"width":10},{"path":"M 36 73 C 36 44 64 44 64 73","role":"green","line":true,"outline":false,"width":9},{"path":"M 46 73 C 46 58 54 58 54 73","role":"primary","line":true,"outline":false,"width":8},{"path":"M 29 76 C 29 81.52 23.18 86 16 86 C 8.82 86 3 81.52 3 76 C 3 70.48 8.82 66 16 66 C 23.18 66 29 70.48 29 76 Z","role":"cream"},{"path":"M 97 76 C 97 81.52 91.18 86 84 86 C 76.82 86 71 81.52 71 76 C 71 70.48 76.82 66 84 66 C 91.18 66 97 70.48 97 76 Z","role":"cream"}],"motion":null},
+{"id":"decor-branch","title":"올리브 잎","category":"감성","keywords":"올리브 잎 olive leaf botanical オリーブ 葉","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 25 88 Q 51 46 74 13","role":"accent","line":true,"outline":false,"width":4},{"path":"M 39 65 Q 12 73 13 48 Q 35 44 39 65 Z","role":"primary"},{"path":"M 47 53 Q 59 24 81 38 Q 69 60 47 53 Z","role":"primary"},{"path":"M 54 42 Q 29 40 32 19 Q 54 21 54 42 Z","role":"primary"},{"path":"M 65 27 Q 71 7 87 9 Q 92 25 65 27 Z","role":"primary"}],"motion":null},
+{"id":"decor-lace","title":"레이스 장식","category":"감성","keywords":"레이스 장식 lace frame doily レース 飾り","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 50 10 L 58.7 17.54 L 70 15.36 L 73.76 26.24 L 84.64 30 L 82.46 41.3 L 90 50 L 82.46 58.7 L 84.64 70 L 73.76 73.76 L 70 84.64 L 58.7 82.46 L 50 90 L 41.3 82.46 L 30 84.64 L 26.24 73.76 L 15.36 70 L 17.54 58.7 L 10 50 L 17.54 41.3 L 15.36 30 L 26.24 26.24 L 30 15.36 L 41.3 17.54 Z","role":"primary"},{"path":"M 78 50 C 78 65.46 65.46 78 50 78 C 34.54 78 22 65.46 22 50 C 22 34.54 34.54 22 50 22 C 65.46 22 78 34.54 78 50 Z","role":"cream"},{"path":"M 72 50 C 72 62.15 62.15 72 50 72 C 37.85 72 28 62.15 28 50 C 28 37.85 37.85 28 50 28 C 62.15 28 72 37.85 72 50 Z","role":"secondary"},{"path":"M 85.8 50 C 85.8 51.55 84.55 52.8 83 52.8 C 81.45 52.8 80.2 51.55 80.2 50 C 80.2 48.45 81.45 47.2 83 47.2 C 84.55 47.2 85.8 48.45 85.8 50 Z","role":"cream","outline":false},{"path":"M 81.38 66.5 C 81.38 68.05 80.13 69.3 78.58 69.3 C 77.03 69.3 75.78 68.05 75.78 66.5 C 75.78 64.95 77.03 63.7 78.58 63.7 C 80.13 63.7 81.38 64.95 81.38 66.5 Z","role":"cream","outline":false},{"path":"M 69.3 78.58 C 69.3 80.13 68.05 81.38 66.5 81.38 C 64.95 81.38 63.7 80.13 63.7 78.58 C 63.7 77.03 64.95 75.78 66.5 75.78 C 68.05 75.78 69.3 77.03 69.3 78.58 Z","role":"cream","outline":false},{"path":"M 52.8 83 C 52.8 84.55 51.55 85.8 50 85.8 C 48.45 85.8 47.2 84.55 47.2 83 C 47.2 81.45 48.45 80.2 50 80.2 C 51.55 80.2 52.8 81.45 52.8 83 Z","role":"cream","outline":false},{"path":"M 36.3 78.58 C 36.3 80.13 35.05 81.38 33.5 81.38 C 31.95 81.38 30.7 80.13 30.7 78.58 C 30.7 77.03 31.95 75.78 33.5 75.78 C 35.05 75.78 36.3 77.03 36.3 78.58 Z","role":"cream","outline":false},{"path":"M 24.22 66.5 C 24.22 68.05 22.97 69.3 21.42 69.3 C 19.87 69.3 18.62 68.05 18.62 66.5 C 18.62 64.95 19.87 63.7 21.42 63.7 C 22.97 63.7 24.22 64.95 24.22 66.5 Z","role":"cream","outline":false},{"path":"M 19.8 50 C 19.8 51.55 18.55 52.8 17 52.8 C 15.45 52.8 14.2 51.55 14.2 50 C 14.2 48.45 15.45 47.2 17 47.2 C 18.55 47.2 19.8 48.45 19.8 50 Z","role":"cream","outline":false},{"path":"M 24.22 33.5 C 24.22 35.05 22.97 36.3 21.42 36.3 C 19.87 36.3 18.62 35.05 18.62 33.5 C 18.62 31.95 19.87 30.7 21.42 30.7 C 22.97 30.7 24.22 31.95 24.22 33.5 Z","role":"cream","outline":false},{"path":"M 36.3 21.42 C 36.3 22.97 35.05 24.22 33.5 24.22 C 31.95 24.22 30.7 22.97 30.7 21.42 C 30.7 19.87 31.95 18.62 33.5 18.62 C 35.05 18.62 36.3 19.87 36.3 21.42 Z","role":"cream","outline":false},{"path":"M 52.8 17 C 52.8 18.55 51.55 19.8 50 19.8 C 48.45 19.8 47.2 18.55 47.2 17 C 47.2 15.45 48.45 14.2 50 14.2 C 51.55 14.2 52.8 15.45 52.8 17 Z","role":"cream","outline":false},{"path":"M 69.3 21.42 C 69.3 22.97 68.05 24.22 66.5 24.22 C 64.95 24.22 63.7 22.97 63.7 21.42 C 63.7 19.87 64.95 18.62 66.5 18.62 C 68.05 18.62 69.3 19.87 69.3 21.42 Z","role":"cream","outline":false},{"path":"M 81.38 33.5 C 81.38 35.05 80.13 36.3 78.58 36.3 C 77.03 36.3 75.78 35.05 75.78 33.5 C 75.78 31.95 77.03 30.7 78.58 30.7 C 80.13 30.7 81.38 31.95 81.38 33.5 Z","role":"cream","outline":false}],"motion":null},
+{"id":"decor-bubble","title":"구름 장식","category":"감성","keywords":"구름 장식 cloud pastel ふわふわ 雲","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 15 64 C 3 43 24 31 34 37 C 30 12 66 8 73 34 C 92 29 98 50 85 63 Q 79 75 17 73 Z","role":"primary"},{"path":"M 38 53 C 38 55.21 36.66 57 35 57 C 33.34 57 32 55.21 32 53 C 32 50.79 33.34 49 35 49 C 36.66 49 38 50.79 38 53 Z","role":"ink","outline":false},{"path":"M 68 53 C 68 55.21 66.66 57 65 57 C 63.34 57 62 55.21 62 53 C 62 50.79 63.34 49 65 49 C 66.66 49 68 50.79 68 53 Z","role":"ink","outline":false},{"path":"M 44 59 Q 50 64 56 59","role":"ink","line":true,"outline":false,"width":2.4}],"motion":null},
+{"id":"decor-gem","title":"보석","category":"감성","keywords":"보석 gem diamond jewel 宝石 ジュエル","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 12 36 L 29 17 L 71 17 L 88 36 L 50 87 Z","role":"primary"},{"path":"M 12 36 L 88 36 M 29 17 L 40 36 L 50 87 L 60 36 L 71 17","role":"accent","line":true,"outline":false,"width":2.8},{"path":"M 83 7 L 84.63 15.37 L 93 17 L 84.63 18.63 L 83 27 L 81.37 18.63 L 73 17 L 81.37 15.37 Z","role":"secondary"}],"motion":null},
+{"id":"decor-crown","title":"왕관","category":"감성","keywords":"왕관 crown princess 王冠 クラウン","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 18 71 L 11 30 L 35 49 L 50 15 L 65 49 L 89 30 L 82 71 Z","role":"primary"},{"path":"M 21 70 L 79 70 Q 82 70 82 73 L 82 80 Q 82 83 79 83 L 21 83 Q 18 83 18 80 L 18 73 Q 18 70 21 70 Z","role":"accent"},{"path":"M 57 52 C 57 55.87 53.87 59 50 59 C 46.13 59 43 55.87 43 52 C 43 48.13 46.13 45 50 45 C 53.87 45 57 48.13 57 52 Z","role":"pink"},{"path":"M 29 56 C 29 58.21 27.21 60 25 60 C 22.79 60 21 58.21 21 56 C 21 53.79 22.79 52 25 52 C 27.21 52 29 53.79 29 56 Z","role":"secondary"},{"path":"M 79 56 C 79 58.21 77.21 60 75 60 C 72.79 60 71 58.21 71 56 C 71 53.79 72.79 52 75 52 C 77.21 52 79 53.79 79 56 Z","role":"secondary"}],"motion":null},
+{"id":"decor-rose","title":"장미","category":"감성","keywords":"장미 rose love flower バラ 薔薇","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 50 51 Q 51 70 47 90","role":"green","line":true,"outline":false,"width":5},{"path":"M 49 74 Q 22 58 21 74 Q 36 87 49 78 Z","role":"green"},{"path":"M 51 78 Q 75 58 79 75 Q 66 88 51 82 Z","role":"green"},{"path":"M 21 34 C 10 5 46 7 50 22 C 57 2 93 13 80 39 C 76 68 31 69 21 34 Z","role":"primary"},{"path":"M 36 27 C 53 12 77 31 63 44 C 47 60 27 44 36 27 Z","role":"secondary"},{"path":"M 41 30 Q 61 26 60 43","role":"accent","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"decor-label","title":"빈티지 메모","category":"감성","keywords":"빈티지 메모 vintage paper memo メモ 紙","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 21 11 L 76 11 L 86 24 L 79 89 L 14 85 L 20 68 Z","role":"primary"},{"path":"M 29 32 L 69 32 M 27 44 L 72 44 M 26 56 L 65 56 M 25 68 L 56 68","role":"accent","line":true,"outline":false,"width":2.3},{"path":"M 69 12 L 86 24 L 65 26 Z","role":"secondary"},{"path":"M 75 84.8 C 65.5 78.5 62.5 71.5 68.3 69.0 C 71.5 66.9 74.0 68.5 75 71.4 C 76.0 68.5 78.5 66.9 81.7 69.0 C 87.5 71.5 84.5 78.5 75 84.8 Z","role":"blush"}],"motion":null},
+{"id":"animal-bear","title":"곰돌이","category":"동물","keywords":"곰돌이 bear teddy くま","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 38 29 C 38 37.28 31.28 44 23 44 C 14.72 44 8 37.28 8 29 C 8 20.72 14.72 14 23 14 C 31.28 14 38 20.72 38 29 Z","role":"primary"},{"path":"M 92 29 C 92 37.28 85.28 44 77 44 C 68.72 44 62 37.28 62 29 C 62 20.72 68.72 14 77 14 C 85.28 14 92 20.72 92 29 Z","role":"primary"},{"path":"M 30 29 C 30 32.87 26.87 36 23 36 C 19.13 36 16 32.87 16 29 C 16 25.13 19.13 22 23 22 C 26.87 22 30 25.13 30 29 Z","role":"secondary"},{"path":"M 84 29 C 84 32.87 80.87 36 77 36 C 73.13 36 70 32.87 70 29 C 70 25.13 73.13 22 77 22 C 80.87 22 84 25.13 84 29 Z","role":"secondary"},{"path":"M 84 57 C 84 73.57 68.78 87 50 87 C 31.22 87 16 73.57 16 57 C 16 40.43 31.22 27 50 27 C 68.78 27 84 40.43 84 57 Z","role":"primary"},{"path":"M 40 51 C 40 53.21 38.21 55 36 55 C 33.79 55 32 53.21 32 51 C 32 48.79 33.79 47 36 47 C 38.21 47 40 48.79 40 51 Z","role":"ink","outline":false},{"path":"M 68 51 C 68 53.21 66.21 55 64 55 C 61.79 55 60 53.21 60 51 C 60 48.79 61.79 47 64 47 C 66.21 47 68 48.79 68 51 Z","role":"ink","outline":false},{"path":"M 35 63 C 35 64.66 32.76 66 30 66 C 27.24 66 25 64.66 25 63 C 25 61.34 27.24 60 30 60 C 32.76 60 35 61.34 35 63 Z","role":"blush","outline":false},{"path":"M 75 63 C 75 64.66 72.76 66 70 66 C 67.24 66 65 64.66 65 63 C 65 61.34 67.24 60 70 60 C 72.76 60 75 61.34 75 63 Z","role":"blush","outline":false},{"path":"M 57 62 C 57 64.76 53.87 67 50 67 C 46.13 67 43 64.76 43 62 C 43 59.24 46.13 57 50 57 C 53.87 57 57 59.24 57 62 Z","role":"ink","outline":false},{"path":"M 50 65 Q 45 74 40 67 M 50 65 Q 55 74 60 67","role":"ink","line":true,"outline":false,"width":2.2}],"motion":"bounce"},
+{"id":"animal-cat","title":"고양이","category":"동물","keywords":"고양이 cat kitten neko 猫 ネコ","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 18 42 L 13 13 L 41 26 Z","role":"primary"},{"path":"M 82 42 L 87 13 L 59 26 Z","role":"primary"},{"path":"M 84 57 C 84 73.57 68.78 87 50 87 C 31.22 87 16 73.57 16 57 C 16 40.43 31.22 27 50 27 C 68.78 27 84 40.43 84 57 Z","role":"primary"},{"path":"M 21 31 L 19 22 L 31 30 Z","role":"blush","outline":false},{"path":"M 79 31 L 81 22 L 69 30 Z","role":"blush","outline":false},{"path":"M 40 51 C 40 53.21 38.21 55 36 55 C 33.79 55 32 53.21 32 51 C 32 48.79 33.79 47 36 47 C 38.21 47 40 48.79 40 51 Z","role":"ink","outline":false},{"path":"M 68 51 C 68 53.21 66.21 55 64 55 C 61.79 55 60 53.21 60 51 C 60 48.79 61.79 47 64 47 C 66.21 47 68 48.79 68 51 Z","role":"ink","outline":false},{"path":"M 35 63 C 35 64.66 32.76 66 30 66 C 27.24 66 25 64.66 25 63 C 25 61.34 27.24 60 30 60 C 32.76 60 35 61.34 35 63 Z","role":"blush","outline":false},{"path":"M 75 63 C 75 64.66 72.76 66 70 66 C 67.24 66 65 64.66 65 63 C 65 61.34 67.24 60 70 60 C 72.76 60 75 61.34 75 63 Z","role":"blush","outline":false},{"path":"M 57 62 C 57 64.76 53.87 67 50 67 C 46.13 67 43 64.76 43 62 C 43 59.24 46.13 57 50 57 C 53.87 57 57 59.24 57 62 Z","role":"ink","outline":false},{"path":"M 50 65 Q 45 74 40 67 M 50 65 Q 55 74 60 67","role":"ink","line":true,"outline":false,"width":2.2}],"motion":"wiggle"},
+{"id":"animal-dog","title":"강아지","category":"동물","keywords":"강아지 dog puppy 犬 いぬ","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 33 44 C 33 58.91 27.18 71 20 71 C 12.82 71 7 58.91 7 44 C 7 29.09 12.82 17 20 17 C 27.18 17 33 29.09 33 44 Z","role":"brown"},{"path":"M 93 44 C 93 58.91 87.18 71 80 71 C 72.82 71 67 58.91 67 44 C 67 29.09 72.82 17 80 17 C 87.18 17 93 29.09 93 44 Z","role":"brown"},{"path":"M 84 57 C 84 73.57 68.78 87 50 87 C 31.22 87 16 73.57 16 57 C 16 40.43 31.22 27 50 27 C 68.78 27 84 40.43 84 57 Z","role":"primary"},{"path":"M 48 49 C 48 58.39 42.18 66 35 66 C 27.82 66 22 58.39 22 49 C 22 39.61 27.82 32 35 32 C 42.18 32 48 39.61 48 49 Z","role":"secondary","outline":false},{"path":"M 40 51 C 40 53.21 38.21 55 36 55 C 33.79 55 32 53.21 32 51 C 32 48.79 33.79 47 36 47 C 38.21 47 40 48.79 40 51 Z","role":"ink","outline":false},{"path":"M 68 51 C 68 53.21 66.21 55 64 55 C 61.79 55 60 53.21 60 51 C 60 48.79 61.79 47 64 47 C 66.21 47 68 48.79 68 51 Z","role":"ink","outline":false},{"path":"M 35 63 C 35 64.66 32.76 66 30 66 C 27.24 66 25 64.66 25 63 C 25 61.34 27.24 60 30 60 C 32.76 60 35 61.34 35 63 Z","role":"blush","outline":false},{"path":"M 75 63 C 75 64.66 72.76 66 70 66 C 67.24 66 65 64.66 65 63 C 65 61.34 67.24 60 70 60 C 72.76 60 75 61.34 75 63 Z","role":"blush","outline":false},{"path":"M 57 62 C 57 64.76 53.87 67 50 67 C 46.13 67 43 64.76 43 62 C 43 59.24 46.13 57 50 57 C 53.87 57 57 59.24 57 62 Z","role":"ink","outline":false},{"path":"M 50 65 Q 45 74 40 67 M 50 65 Q 55 74 60 67","role":"ink","line":true,"outline":false,"width":2.2}],"motion":"swing"},
+{"id":"animal-rabbit","title":"토끼","category":"동물","keywords":"토끼 rabbit bunny うさぎ","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 46 23 C 46 34.6 41.52 44 36 44 C 30.48 44 26 34.6 26 23 C 26 11.4 30.48 2 36 2 C 41.52 2 46 11.4 46 23 Z","role":"primary"},{"path":"M 74 23 C 74 34.6 69.52 44 64 44 C 58.48 44 54 34.6 54 23 C 54 11.4 58.48 2 64 2 C 69.52 2 74 11.4 74 23 Z","role":"primary"},{"path":"M 40 23 C 40 30.18 38.21 36 36 36 C 33.79 36 32 30.18 32 23 C 32 15.82 33.79 10 36 10 C 38.21 10 40 15.82 40 23 Z","role":"blush","outline":false},{"path":"M 68 23 C 68 30.18 66.21 36 64 36 C 61.79 36 60 30.18 60 23 C 60 15.82 61.79 10 64 10 C 66.21 10 68 15.82 68 23 Z","role":"blush","outline":false},{"path":"M 84 57 C 84 73.57 68.78 87 50 87 C 31.22 87 16 73.57 16 57 C 16 40.43 31.22 27 50 27 C 68.78 27 84 40.43 84 57 Z","role":"primary"},{"path":"M 40 51 C 40 53.21 38.21 55 36 55 C 33.79 55 32 53.21 32 51 C 32 48.79 33.79 47 36 47 C 38.21 47 40 48.79 40 51 Z","role":"ink","outline":false},{"path":"M 68 51 C 68 53.21 66.21 55 64 55 C 61.79 55 60 53.21 60 51 C 60 48.79 61.79 47 64 47 C 66.21 47 68 48.79 68 51 Z","role":"ink","outline":false},{"path":"M 35 63 C 35 64.66 32.76 66 30 66 C 27.24 66 25 64.66 25 63 C 25 61.34 27.24 60 30 60 C 32.76 60 35 61.34 35 63 Z","role":"blush","outline":false},{"path":"M 75 63 C 75 64.66 72.76 66 70 66 C 67.24 66 65 64.66 65 63 C 65 61.34 67.24 60 70 60 C 72.76 60 75 61.34 75 63 Z","role":"blush","outline":false},{"path":"M 57 62 C 57 64.76 53.87 67 50 67 C 46.13 67 43 64.76 43 62 C 43 59.24 46.13 57 50 57 C 53.87 57 57 59.24 57 62 Z","role":"ink","outline":false},{"path":"M 50 65 Q 45 74 40 67 M 50 65 Q 55 74 60 67","role":"ink","line":true,"outline":false,"width":2.2}],"motion":"bounce"},
+{"id":"animal-fox","title":"여우","category":"동물","keywords":"여우 fox きつね","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 16 46 L 15 12 L 43 28 Z","role":"primary"},{"path":"M 84 46 L 85 12 L 57 28 Z","role":"primary"},{"path":"M 84 57 C 84 73.57 68.78 87 50 87 C 31.22 87 16 73.57 16 57 C 16 40.43 31.22 27 50 27 C 68.78 27 84 40.43 84 57 Z","role":"primary"},{"path":"M 17 57 Q 35 49 50 69 Q 65 49 83 57 Q 77 87 50 87 Q 23 87 17 57 Z","role":"cream"},{"path":"M 40 51 C 40 53.21 38.21 55 36 55 C 33.79 55 32 53.21 32 51 C 32 48.79 33.79 47 36 47 C 38.21 47 40 48.79 40 51 Z","role":"ink","outline":false},{"path":"M 68 51 C 68 53.21 66.21 55 64 55 C 61.79 55 60 53.21 60 51 C 60 48.79 61.79 47 64 47 C 66.21 47 68 48.79 68 51 Z","role":"ink","outline":false},{"path":"M 35 63 C 35 64.66 32.76 66 30 66 C 27.24 66 25 64.66 25 63 C 25 61.34 27.24 60 30 60 C 32.76 60 35 61.34 35 63 Z","role":"blush","outline":false},{"path":"M 75 63 C 75 64.66 72.76 66 70 66 C 67.24 66 65 64.66 65 63 C 65 61.34 67.24 60 70 60 C 72.76 60 75 61.34 75 63 Z","role":"blush","outline":false},{"path":"M 57 62 C 57 64.76 53.87 67 50 67 C 46.13 67 43 64.76 43 62 C 43 59.24 46.13 57 50 57 C 53.87 57 57 59.24 57 62 Z","role":"ink","outline":false},{"path":"M 50 65 Q 45 74 40 67 M 50 65 Q 55 74 60 67","role":"ink","line":true,"outline":false,"width":2.2}],"motion":"float"},
+{"id":"animal-panda","title":"판다","category":"동물","keywords":"판다 panda パンダ","palette":["F7F2E8","F0F0F6","666A8D"],"layers":[{"path":"M 36 26 C 36 33.73 29.73 40 22 40 C 14.27 40 8 33.73 8 26 C 8 18.27 14.27 12 22 12 C 29.73 12 36 18.27 36 26 Z","role":"ink"},{"path":"M 92 26 C 92 33.73 85.73 40 78 40 C 70.27 40 64 33.73 64 26 C 64 18.27 70.27 12 78 12 C 85.73 12 92 18.27 92 26 Z","role":"ink"},{"path":"M 84 57 C 84 73.57 68.78 87 50 87 C 31.22 87 16 73.57 16 57 C 16 40.43 31.22 27 50 27 C 68.78 27 84 40.43 84 57 Z","role":"primary"},{"path":"M 47 52 C 47 59.73 41.63 66 35 66 C 28.37 66 23 59.73 23 52 C 23 44.27 28.37 38 35 38 C 41.63 38 47 44.27 47 52 Z","role":"ink"},{"path":"M 77 52 C 77 59.73 71.63 66 65 66 C 58.37 66 53 59.73 53 52 C 53 44.27 58.37 38 65 38 C 71.63 38 77 44.27 77 52 Z","role":"ink"},{"path":"M 40 51 C 40 53.21 38.21 55 36 55 C 33.79 55 32 53.21 32 51 C 32 48.79 33.79 47 36 47 C 38.21 47 40 48.79 40 51 Z","role":"white","outline":false},{"path":"M 68 51 C 68 53.21 66.21 55 64 55 C 61.79 55 60 53.21 60 51 C 60 48.79 61.79 47 64 47 C 66.21 47 68 48.79 68 51 Z","role":"white","outline":false},{"path":"M 35 63 C 35 64.66 32.76 66 30 66 C 27.24 66 25 64.66 25 63 C 25 61.34 27.24 60 30 60 C 32.76 60 35 61.34 35 63 Z","role":"blush","outline":false},{"path":"M 75 63 C 75 64.66 72.76 66 70 66 C 67.24 66 65 64.66 65 63 C 65 61.34 67.24 60 70 60 C 72.76 60 75 61.34 75 63 Z","role":"blush","outline":false},{"path":"M 57 62 C 57 64.76 53.87 67 50 67 C 46.13 67 43 64.76 43 62 C 43 59.24 46.13 57 50 57 C 53.87 57 57 59.24 57 62 Z","role":"ink","outline":false},{"path":"M 50 65 Q 45 74 40 67 M 50 65 Q 55 74 60 67","role":"ink","line":true,"outline":false,"width":2.2}],"motion":"breathe"},
+{"id":"animal-frog","title":"개구리","category":"동물","keywords":"개구리 frog カエル","palette":["B9DC77","ECF7CE","5D9C5F"],"layers":[{"path":"M 46 33 C 46 41.28 39.28 48 31 48 C 22.72 48 16 41.28 16 33 C 16 24.72 22.72 18 31 18 C 39.28 18 46 24.72 46 33 Z","role":"primary"},{"path":"M 84 33 C 84 41.28 77.28 48 69 48 C 60.72 48 54 41.28 54 33 C 54 24.72 60.72 18 69 18 C 77.28 18 84 24.72 84 33 Z","role":"primary"},{"path":"M 84 57 C 84 73.57 68.78 87 50 87 C 31.22 87 16 73.57 16 57 C 16 40.43 31.22 27 50 27 C 68.78 27 84 40.43 84 57 Z","role":"primary"},{"path":"M 39 33 C 39 37.42 35.42 41 31 41 C 26.58 41 23 37.42 23 33 C 23 28.58 26.58 25 31 25 C 35.42 25 39 28.58 39 33 Z","role":"cream"},{"path":"M 77 33 C 77 37.42 73.42 41 69 41 C 64.58 41 61 37.42 61 33 C 61 28.58 64.58 25 69 25 C 73.42 25 77 28.58 77 33 Z","role":"cream"},{"path":"M 35 34 C 35 36.21 33.21 38 31 38 C 28.79 38 27 36.21 27 34 C 27 31.79 28.79 30 31 30 C 33.21 30 35 31.79 35 34 Z","role":"ink","outline":false},{"path":"M 73 34 C 73 36.21 71.21 38 69 38 C 66.79 38 65 36.21 65 34 C 65 31.79 66.79 30 69 30 C 71.21 30 73 31.79 73 34 Z","role":"ink","outline":false},{"path":"M 35 63 C 35 64.66 32.76 66 30 66 C 27.24 66 25 64.66 25 63 C 25 61.34 27.24 60 30 60 C 32.76 60 35 61.34 35 63 Z","role":"blush","outline":false},{"path":"M 75 63 C 75 64.66 72.76 66 70 66 C 67.24 66 65 64.66 65 63 C 65 61.34 67.24 60 70 60 C 72.76 60 75 61.34 75 63 Z","role":"blush","outline":false},{"path":"M 57 62 C 57 64.76 53.87 67 50 67 C 46.13 67 43 64.76 43 62 C 43 59.24 46.13 57 50 57 C 53.87 57 57 59.24 57 62 Z","role":"ink","outline":false},{"path":"M 50 65 Q 45 74 40 67 M 50 65 Q 55 74 60 67","role":"ink","line":true,"outline":false,"width":2.2}],"motion":null},
+{"id":"animal-penguin","title":"펭귄","category":"동물","keywords":"펭귄 penguin ペンギン","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 80 50 C 80 71.54 66.57 89 50 89 C 33.43 89 20 71.54 20 50 C 20 28.46 33.43 11 50 11 C 66.57 11 80 28.46 80 50 Z","role":"primary"},{"path":"M 72 57 C 72 72.46 62.15 85 50 85 C 37.85 85 28 72.46 28 57 C 28 41.54 37.85 29 50 29 C 62.15 29 72 41.54 72 57 Z","role":"cream"},{"path":"M 43 42 C 43 44.21 41.21 46 39 46 C 36.79 46 35 44.21 35 42 C 35 39.79 36.79 38 39 38 C 41.21 38 43 39.79 43 42 Z","role":"ink","outline":false},{"path":"M 65 42 C 65 44.21 63.21 46 61 46 C 58.79 46 57 44.21 57 42 C 57 39.79 58.79 38 61 38 C 63.21 38 65 39.79 65 42 Z","role":"ink","outline":false},{"path":"M 43 48 L 57 48 L 50 57 Z","role":"yellow"},{"path":"M 48 88 C 48 91.31 42.63 94 36 94 C 29.37 94 24 91.31 24 88 C 24 84.69 29.37 82 36 82 C 42.63 82 48 84.69 48 88 Z","role":"yellow"},{"path":"M 76 88 C 76 91.31 70.63 94 64 94 C 57.37 94 52 91.31 52 88 C 52 84.69 57.37 82 64 82 C 70.63 82 76 84.69 76 88 Z","role":"yellow"},{"path":"M 24 60 C 24 69.39 20.42 77 16 77 C 11.58 77 8 69.39 8 60 C 8 50.61 11.58 43 16 43 C 20.42 43 24 50.61 24 60 Z","role":"primary"},{"path":"M 92 60 C 92 69.39 88.42 77 84 77 C 79.58 77 76 69.39 76 60 C 76 50.61 79.58 43 84 43 C 88.42 43 92 50.61 92 60 Z","role":"primary"}],"motion":null},
+{"id":"animal-chick","title":"병아리","category":"동물","keywords":"병아리 chick baby bird ひよこ","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 83 55 C 83 72.12 68.23 86 50 86 C 31.77 86 17 72.12 17 55 C 17 37.88 31.77 24 50 24 C 68.23 24 83 37.88 83 55 Z","role":"primary"},{"path":"M 42 25 Q 39 6 49 18 Q 57 5 58 25 Z","role":"primary"},{"path":"M 38 63 C 38 69.63 34.42 75 30 75 C 25.58 75 22 69.63 22 63 C 22 56.37 25.58 51 30 51 C 34.42 51 38 56.37 38 63 Z","role":"secondary"},{"path":"M 78 63 C 78 69.63 74.42 75 70 75 C 65.58 75 62 69.63 62 63 C 62 56.37 65.58 51 70 51 C 74.42 51 78 56.37 78 63 Z","role":"secondary"},{"path":"M 42.7 49 C 42.7 51.04 41.04 52.7 39 52.7 C 36.96 52.7 35.3 51.04 35.3 49 C 35.3 46.96 36.96 45.3 39 45.3 C 41.04 45.3 42.7 46.96 42.7 49 Z","role":"ink","outline":false},{"path":"M 64.7 49 C 64.7 51.04 63.04 52.7 61 52.7 C 58.96 52.7 57.3 51.04 57.3 49 C 57.3 46.96 58.96 45.3 61 45.3 C 63.04 45.3 64.7 46.96 64.7 49 Z","role":"ink","outline":false},{"path":"M 43 56 L 57 56 L 50 64 Z","role":"accent"},{"path":"M 37 86 L 37 92 M 63 86 L 63 92","role":"brown","line":true,"outline":false,"width":4}],"motion":null},
+{"id":"animal-butterfly","title":"나비","category":"동물","keywords":"나비 butterfly 蝶 ちょう","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 47 45 C 7 3 1 50 25 55 C 1 80 34 96 47 60 Z","role":"primary"},{"path":"M 53 45 C 93 3 99 50 75 55 C 99 80 66 96 53 60 Z","role":"primary"},{"path":"M 40 38 C 40 44.63 35.52 50 30 50 C 24.48 50 20 44.63 20 38 C 20 31.37 24.48 26 30 26 C 35.52 26 40 31.37 40 38 Z","role":"secondary"},{"path":"M 80 38 C 80 44.63 75.52 50 70 50 C 64.48 50 60 44.63 60 38 C 60 31.37 64.48 26 70 26 C 75.52 26 80 31.37 80 38 Z","role":"secondary"},{"path":"M 41 68 C 41 72.97 37.87 77 34 77 C 30.13 77 27 72.97 27 68 C 27 63.03 30.13 59 34 59 C 37.87 59 41 63.03 41 68 Z","role":"accent"},{"path":"M 73 68 C 73 72.97 69.87 77 66 77 C 62.13 77 59 72.97 59 68 C 59 63.03 62.13 59 66 59 C 69.87 59 73 63.03 73 68 Z","role":"accent"},{"path":"M 50 33 L 50 33 Q 54 33 54 37 L 54 71 Q 54 75 50 75 L 50 75 Q 46 75 46 71 L 46 37 Q 46 33 50 33 Z","role":"ink"},{"path":"M 48 33 Q 38 18 32 22 M 52 33 Q 62 18 68 22","role":"ink","line":true,"outline":false,"width":2}],"motion":null},
+{"id":"season-birthday","title":"생일 케이크","category":"기념일","keywords":"생일 케이크 birthday cake party 誕生日 ケーキ","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 24 49 L 76 49 Q 84 49 84 57 L 84 77 Q 84 85 76 85 L 24 85 Q 16 85 16 77 L 16 57 Q 16 49 24 49 Z","role":"primary"},{"path":"M 16 50 Q 25 39 35 51 Q 45 61 55 51 Q 65 40 75 51 L 84 49 L 84 59 Q 74 72 64 59 Q 54 48 44 59 Q 32 71 16 60 Z","role":"secondary"},{"path":"M 48 25 L 52 25 Q 55 25 55 28 L 55 46 Q 55 49 52 49 L 48 49 Q 45 49 45 46 L 45 28 Q 45 25 48 25 Z","role":"accent"},{"path":"M 50 8 Q 63 22 50 27 Q 37 22 50 8 Z","role":"yellow"},{"path":"M 19 75 L 81 75","role":"accent","line":true,"outline":false,"width":3}],"motion":"bounce"},
+{"id":"season-wedding","title":"웨딩 링","category":"기념일","keywords":"웨딩 링 wedding marriage rings 結婚 結婚式","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 64 55 C 64 69.36 52.36 81 38 81 C 23.64 81 12 69.36 12 55 C 12 40.64 23.64 29 38 29 C 52.36 29 64 40.64 64 55 Z","role":"secondary"},{"path":"M 55 55 C 55 64.39 47.39 72 38 72 C 28.61 72 21 64.39 21 55 C 21 45.61 28.61 38 38 38 C 47.39 38 55 45.61 55 55 Z","role":"cream"},{"path":"M 89 56 C 89 69.81 77.81 81 64 81 C 50.19 81 39 69.81 39 56 C 39 42.19 50.19 31 64 31 C 77.81 31 89 42.19 89 56 Z","role":"primary"},{"path":"M 80 56 C 80 64.84 72.84 72 64 72 C 55.16 72 48 64.84 48 56 C 48 47.16 55.16 40 64 40 C 72.84 40 80 47.16 80 56 Z","role":"cream"},{"path":"M 57 26 L 64 19 L 72 26 L 64 35 Z","role":"white"},{"path":"M 50 22.92 C 41.45 17.25 38.75 10.95 43.97 8.7 C 46.85 6.8100000000000005 49.1 8.25 50 10.86 C 50.9 8.25 53.15 6.8100000000000005 56.03 8.7 C 61.25 10.95 58.55 17.25 50 22.92 Z","role":"blush"}],"motion":"heartbeat"},
+{"id":"season-balloon","title":"파티 풍선","category":"기념일","keywords":"파티 풍선 balloon party celebration 風船 パーティー","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 56 34 C 56 49.46 46.15 62 34 62 C 21.85 62 12 49.46 12 34 C 12 18.54 21.85 6 34 6 C 46.15 6 56 18.54 56 34 Z","role":"primary"},{"path":"M 89 39 C 89 53.36 79.6 65 68 65 C 56.4 65 47 53.36 47 39 C 47 24.64 56.4 13 68 13 C 79.6 13 89 24.64 89 39 Z","role":"secondary"},{"path":"M 34 61 L 28 68 L 40 68 Z","role":"accent"},{"path":"M 68 64 L 62 71 L 74 71 Z","role":"accent"},{"path":"M 34 68 Q 21 82 43 91 M 68 71 Q 81 82 57 92","role":"ink","line":true,"outline":false,"width":2.2},{"path":"M 20 27 Q 19 18 27 14","role":"white","line":true,"outline":false,"width":3}],"motion":"float"},
+{"id":"season-confetti","title":"축하 폭죽","category":"기념일","keywords":"축하 폭죽 confetti party celebrate クラッカー お祝い","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 16 85 L 31 42 L 58 69 Z","role":"primary"},{"path":"M 26 60 L 46 74 M 20 72 L 34 80","role":"accent","line":true,"outline":false,"width":4},{"path":"M 65 9 L 68.7 17.9 L 78.31 18.67 L 70.99 24.95 L 73.23 34.33 L 65 29.3 L 56.77 34.33 L 59.01 24.95 L 51.69 18.67 L 61.3 17.9 Z","role":"yellow"},{"path":"M 85 40 L 86.63 48.37 L 95 50 L 86.63 51.63 L 85 60 L 83.37 51.63 L 75 50 L 83.37 48.37 Z","role":"blush"},{"path":"M 30 25 Q 50 6 57 32 M 64 54 Q 77 68 85 64 M 45 41 L 47 33","role":"green","line":true,"outline":false,"width":4}],"motion":"twinkle"},
+{"id":"season-pumpkin","title":"할로윈 호박","category":"기념일","keywords":"할로윈 호박 halloween pumpkin spooky ハロウィン かぼちゃ","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 51 10 L 53 10 Q 57 10 57 14 L 57 28 Q 57 32 53 32 L 51 32 Q 47 32 47 28 L 47 14 Q 47 10 51 10 Z","role":"green"},{"path":"M 49 53 C 49 69.02 40.05 82 29 82 C 17.95 82 9 69.02 9 53 C 9 36.98 17.95 24 29 24 C 40.05 24 49 36.98 49 53 Z","role":"primary"},{"path":"M 91 53 C 91 69.02 82.05 82 71 82 C 59.95 82 51 69.02 51 53 C 51 36.98 59.95 24 71 24 C 82.05 24 91 36.98 91 53 Z","role":"primary"},{"path":"M 72 53 C 72 70.67 62.15 85 50 85 C 37.85 85 28 70.67 28 53 C 28 35.33 37.85 21 50 21 C 62.15 21 72 35.33 72 53 Z","role":"primary"},{"path":"M 29 43 L 37 31 L 44 43 Z","role":"ink"},{"path":"M 56 43 L 63 31 L 71 43 Z","role":"ink"},{"path":"M 28 62 L 40 64 L 44 58 L 55 58 L 59 64 L 72 62 Q 50 86 28 62 Z","role":"ink"}],"motion":"wiggle"},
+{"id":"season-tree","title":"크리스마스 트리","category":"기념일","keywords":"크리스마스 트리 christmas tree holiday クリスマス ツリー","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 47 74 L 53 74 Q 56 74 56 77 L 56 86 Q 56 89 53 89 L 47 89 Q 44 89 44 86 L 44 77 Q 44 74 47 74 Z","role":"brown"},{"path":"M 50 13 L 22 51 L 34 51 L 12 78 L 88 78 L 66 51 L 78 51 Z","role":"primary"},{"path":"M 50 2 L 52.91 9 L 60.46 9.6 L 54.71 14.53 L 56.47 21.9 L 50 17.95 L 43.53 21.9 L 45.29 14.53 L 39.54 9.6 L 47.09 9 Z","role":"yellow"},{"path":"M 38 57 C 38 59.76 35.76 62 33 62 C 30.24 62 28 59.76 28 57 C 28 54.24 30.24 52 33 52 C 35.76 52 38 54.24 38 57 Z","role":"blush"},{"path":"M 69 57 C 69 59.76 66.76 62 64 62 C 61.24 62 59 59.76 59 57 C 59 54.24 61.24 52 64 52 C 66.76 52 69 54.24 69 57 Z","role":"yellow"},{"path":"M 53 71 C 53 73.76 50.76 76 48 76 C 45.24 76 43 73.76 43 71 C 43 68.24 45.24 66 48 66 C 50.76 66 53 68.24 53 71 Z","role":"blush"},{"path":"M 29 48 Q 49 59 71 44","role":"secondary","line":true,"outline":false,"width":3}],"motion":"breathe"},
+{"id":"season-snow","title":"눈 결정","category":"기념일","keywords":"눈 결정 snowflake winter 雪 結晶 冬","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 50 50 L 88 50 M 73 50 L 79.95 61.27 M 73 50 L 79.95 38.73 M 50 50 L 69 82.91 M 61.5 69.92 L 55.21 81.57 M 61.5 69.92 L 74.74 70.3 M 50 50 L 31 82.91 M 38.5 69.92 L 25.26 70.3 M 38.5 69.92 L 44.79 81.57 M 50 50 L 12 50 M 27 50 L 20.05 38.73 M 27 50 L 20.05 61.27 M 50 50 L 31 17.09 M 38.5 30.08 L 44.79 18.43 M 38.5 30.08 L 25.26 29.7 M 50 50 L 69 17.09 M 61.5 30.08 L 74.74 29.7 M 61.5 30.08 L 55.21 18.43","role":"primary","line":true,"outline":false,"width":5},{"path":"M 56 50 C 56 53.31 53.31 56 50 56 C 46.69 56 44 53.31 44 50 C 44 46.69 46.69 44 50 44 C 53.31 44 56 46.69 56 50 Z","role":"secondary"}],"motion":null},
+{"id":"season-gift","title":"선물 상자","category":"기념일","keywords":"선물 상자 gift present christmas プレゼント ギフト","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 21 41 L 79 41 Q 83 41 83 45 L 83 82 Q 83 86 79 86 L 21 86 Q 17 86 17 82 L 17 45 Q 17 41 21 41 Z","role":"primary"},{"path":"M 17 32 L 83 32 Q 88 32 88 37 L 88 44 Q 88 49 83 49 L 17 49 Q 12 49 12 44 L 12 37 Q 12 32 17 32 Z","role":"secondary"},{"path":"M 45 32 L 55 32 Q 57 32 57 34 L 57 84 Q 57 86 55 86 L 45 86 Q 43 86 43 84 L 43 34 Q 43 32 45 32 Z","role":"accent"},{"path":"M 50 31 C 28 2 11 21 27 29 Q 37 33 50 31 Z","role":"accent"},{"path":"M 50 31 C 72 2 89 21 73 29 Q 63 33 50 31 Z","role":"accent"}],"motion":null},
+{"id":"season-sakura","title":"벚꽃","category":"기념일","keywords":"벚꽃 spring cherry blossom sakura 桜 さくら 春","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 50 50 Q 61.47 40.34 81.32 36.76 Q 96 50 78.55 62.07 Q 61.47 59.66 50 50 Z","role":"primary"},{"path":"M 50 50 Q 62.74 57.93 72.27 75.69 Q 64.21 93.75 47.34 80.89 Q 44.35 63.9 50 50 Z","role":"primary"},{"path":"M 50 50 Q 46.4 64.56 32.45 79.12 Q 12.79 77.04 19.8 57.02 Q 35.04 48.93 50 50 Z","role":"primary"},{"path":"M 50 50 Q 35.04 51.07 16.88 42.3 Q 12.79 22.96 34 23.45 Q 46.4 35.44 50 50 Z","role":"primary"},{"path":"M 50 50 Q 44.35 36.1 47.08 16.13 Q 64.21 6.25 70.3 26.58 Q 62.74 42.07 50 50 Z","role":"primary"},{"path":"M 60 50 C 60 55.52 55.52 60 50 60 C 44.48 60 40 55.52 40 50 C 40 44.48 44.48 40 50 40 C 55.52 40 60 44.48 60 50 Z","role":"secondary"}],"motion":null},
+{"id":"season-autumn","title":"가을 단풍","category":"기념일","keywords":"가을 단풍 maple leaf autumn fall 紅葉 秋","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 50 10 L 59 30 L 73 19 L 70 40 L 88 38 L 76 53 L 87 66 L 60 65 L 52 83 L 46 65 L 17 66 L 30 52 L 12 38 L 30 40 L 26 19 L 41 30 Z","role":"primary"},{"path":"M 50 30 L 50 92 M 50 55 L 29 40 M 50 55 L 71 40","role":"accent","line":true,"outline":false,"width":2.4}],"motion":null},
+{"id":"creator-subscribe","title":"구독","category":"크리에이터","keywords":"구독 subscribe subscription 登録 チャンネル登録","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 26 28 L 74 28 Q 92 28 92 46 L 92 54 Q 92 72 74 72 L 26 72 Q 8 72 8 54 L 8 46 Q 8 28 26 28 Z","role":"primary"},{"path":"M 19 34 L 81 34","role":"white","line":true,"outline":false,"width":1.7},{"text":"SUBSCRIBE","box":[29,34,54,32],"role":"ink"},{"path":"M 17 41 L 17 59 L 27 50 Z","role":"white"}],"motion":"pop"},
+{"id":"creator-like","title":"좋아요 버튼","category":"크리에이터","keywords":"좋아요 버튼 like thumbs up いいね 高評価","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 28 26 L 72 26 Q 87 26 87 41 L 87 60 Q 87 75 72 75 L 28 75 Q 13 75 13 60 L 13 41 Q 13 26 28 26 Z","role":"primary"},{"path":"M 31 62.32 C 17.700000000000003 53.5 13.5 43.7 21.619999999999997 40.2 C 26.1 37.26 29.6 39.5 31 43.56 C 32.4 39.5 35.9 37.26 40.38 40.2 C 48.5 43.7 44.3 53.5 31 62.32 Z","role":"white"},{"text":"LIKE","box":[48,35,31,30],"role":"white"}],"motion":"heartbeat"},
+{"id":"creator-follow","title":"팔로우","category":"크리에이터","keywords":"팔로우 follow social media フォロー","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 12 28 L 88 28 L 80 50 L 88 72 L 12 72 L 20 50 Z","role":"primary"},{"path":"M 21 33 L 79 33 M 21 67 L 79 67","role":"white","line":true,"outline":false,"width":1.6},{"text":"FOLLOW","box":[15,34,70,32],"role":"ink"}],"motion":"bounce"},
+{"id":"creator-bell","title":"알림 벨","category":"크리에이터","keywords":"알림 벨 bell notification ベル 通知","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 50 14 C 34 14 25 29 25 47 L 18 65 Q 15 71 24 71 L 76 71 Q 85 71 82 65 L 75 47 C 75 29 66 14 50 14 Z","role":"primary"},{"path":"M 58 79 C 58 83.42 54.42 87 50 87 C 45.58 87 42 83.42 42 79 C 42 74.58 45.58 71 50 71 C 54.42 71 58 74.58 58 79 Z","role":"accent"},{"path":"M 19 24 Q 11 35 12 48 M 81 24 Q 89 35 88 48","role":"accent","line":true,"outline":false,"width":3},{"path":"M 81 22 C 81 28.08 76.08 33 70 33 C 63.92 33 59 28.08 59 22 C 59 15.92 63.92 11 70 11 C 76.08 11 81 15.92 81 22 Z","role":"blush"}],"motion":"swing"},
+{"id":"creator-comment","title":"댓글","category":"크리에이터","keywords":"댓글 comment reply コメント 返信","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 24 21 L 76 21 Q 89 21 89 35 L 89 62 Q 89 76 76 76 L 47 76 L 30 88 L 32 76 L 24 76 Q 11 76 11 62 L 11 35 Q 11 21 24 21 Z","role":"primary"},{"path":"M 39 49 C 39 51.76 36.76 54 34 54 C 31.24 54 29 51.76 29 49 C 29 46.24 31.24 44 34 44 C 36.76 44 39 46.24 39 49 Z","role":"ink","outline":false},{"path":"M 55 49 C 55 51.76 52.76 54 50 54 C 47.24 54 45 51.76 45 49 C 45 46.24 47.24 44 50 44 C 52.76 44 55 46.24 55 49 Z","role":"ink","outline":false},{"path":"M 71 49 C 71 51.76 68.76 54 66 54 C 63.24 54 61 51.76 61 49 C 61 46.24 63.24 44 66 44 C 68.76 44 71 46.24 71 49 Z","role":"ink","outline":false}],"motion":"float"},
+{"id":"creator-new","title":"NEW","category":"크리에이터","keywords":"NEW new fresh release 新作 新着","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 50 8 L 60 23 L 82 13 L 78 33 L 94 39 L 80 51 L 93 69 L 73 72 L 65 92 L 50 80 L 28 91 L 28 72 L 7 66 L 19 51 L 7 34 L 29 32 L 30 14 Z","role":"primary"},{"text":"NEW","box":[18,31,64,36],"role":"ink"}],"motion":"twinkle"},
+{"id":"creator-rec","title":"녹화 REC","category":"크리에이터","keywords":"녹화 REC record rec camera 録画 撮影","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 18 30 L 82 30 Q 91 30 91 39 L 91 61 Q 91 70 82 70 L 18 70 Q 9 70 9 61 L 9 39 Q 9 30 18 30 Z","role":"ink"},{"path":"M 33 50 C 33 54.42 29.42 58 25 58 C 20.58 58 17 54.42 17 50 C 17 45.58 20.58 42 25 42 C 29.42 42 33 45.58 33 50 Z","role":"blush"},{"text":"REC","box":[38,36,44,28],"role":"white"},{"path":"M 13 22 L 26 22 M 74 22 L 87 22 M 13 78 L 26 78 M 74 78 L 87 78","role":"primary","line":true,"outline":false,"width":4}],"motion":null},
+{"id":"creator-live","title":"라이브 LIVE","category":"크리에이터","keywords":"라이브 LIVE live live stream ライブ 配信","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 21 30 L 79 30 Q 89 30 89 40 L 89 60 Q 89 70 79 70 L 21 70 Q 11 70 11 60 L 11 40 Q 11 30 21 30 Z","role":"primary"},{"path":"M 32 50 C 32 53.87 28.87 57 25 57 C 21.13 57 18 53.87 18 50 C 18 46.13 21.13 43 25 43 C 28.87 43 32 46.13 32 50 Z","role":"blush"},{"text":"LIVE","box":[38,35,39,30],"role":"ink"},{"path":"M 16 18 Q 24 10 32 18 M 68 18 Q 76 10 84 18","role":"accent","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"creator-share","title":"공유","category":"크리에이터","keywords":"공유 share send paper plane 共有 シェア","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 9 34 L 91 12 L 69 90 L 48 62 L 28 75 L 30 51 Z","role":"primary"},{"path":"M 30 51 L 91 12 L 48 62 L 28 75 Z","role":"secondary"},{"path":"M 14 64 L 7 69 M 24 82 L 17 89","role":"accent","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"creator-play","title":"재생","category":"크리에이터","keywords":"재생 play video watch 再生 動画","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 25 21 L 75 21 Q 88 21 88 34 L 88 66 Q 88 79 75 79 L 25 79 Q 12 79 12 66 L 12 34 Q 12 21 25 21 Z","role":"primary"},{"path":"M 41 34 L 41 66 L 67 50 Z","role":"cream"},{"path":"M 79 70 L 80.46 77.54 L 88 79 L 80.46 80.46 L 79 88 L 77.54 80.46 L 70 79 L 77.54 77.54 Z","role":"accent"}],"motion":null},
+{"id":"weather-sun","title":"맑음","category":"날씨","keywords":"맑음 sun sunny sunshine 晴れ 太陽","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 72 50 C 72 62.15 62.15 72 50 72 C 37.85 72 28 62.15 28 50 C 28 37.85 37.85 28 50 28 C 62.15 28 72 37.85 72 50 Z","role":"primary"},{"path":"M 80 50 L 90 50 M 71.21 71.21 L 78.28 78.28 M 50 80 L 50 90 M 28.79 71.21 L 21.72 78.28 M 20 50 L 10 50 M 28.79 28.79 L 21.72 21.72 M 50 20 L 50 10 M 71.21 28.79 L 78.28 21.72","role":"accent","line":true,"outline":false,"width":5}],"motion":"spin"},
+{"id":"weather-rain","title":"비","category":"날씨","keywords":"비 rain rainy shower 雨 雨天","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 17 49 C 5 31 24 20 35 24 C 37 3 76 7 76 29 C 94 23 96 50 81 55 L 20 55 Z","role":"primary"},{"path":"M 30 65 L 24 79 M 49 66 L 43 84 M 68 65 L 62 79","role":"accent","line":true,"outline":false,"width":5}],"motion":"float"},
+{"id":"weather-storm","title":"뇌우","category":"날씨","keywords":"뇌우 storm thunder lightning 雷 雷雨","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 15 45 C 6 27 23 14 37 18 C 42 1 71 6 76 27 C 97 23 96 52 79 54 L 18 54 Z","role":"primary"},{"path":"M 53 42 L 32 68 L 48 68 L 43 91 L 73 59 L 55 59 Z","role":"yellow"}],"motion":"shake"},
+{"id":"weather-snow","title":"눈 오는 날","category":"날씨","keywords":"눈 오는 날 snow snowfall winter 雪 降雪","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 17 45 C 7 30 22 16 37 21 C 39 4 74 8 77 28 C 94 24 97 49 80 52 L 18 52 Z","role":"primary"},{"path":"M 31 57 L 33 63.54 L 39.66 62 L 35 67 L 39.66 72 L 33 70.46 L 31 77 L 29 70.46 L 22.34 72 L 27 67 L 22.34 62 L 29 63.54 Z","role":"secondary"},{"path":"M 63 60 L 65.6 68.5 L 74.26 66.5 L 68.2 73 L 74.26 79.5 L 65.6 77.5 L 63 86 L 60.4 77.5 L 51.74 79.5 L 57.8 73 L 51.74 66.5 L 60.4 68.5 Z","role":"primary"},{"path":"M 47 80 L 48.4 84.58 L 53.06 83.5 L 49.8 87 L 53.06 90.5 L 48.4 89.42 L 47 94 L 45.6 89.42 L 40.94 90.5 L 44.2 87 L 40.94 83.5 L 45.6 84.58 Z","role":"accent"}],"motion":null},
+{"id":"weather-wind","title":"바람","category":"날씨","keywords":"바람 wind breeze gust 風 そよ風","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 12 31 L 68 31 C 87 31 87 8 72 10 Q 62 10 62 20 M 10 51 L 84 51 M 17 69 L 58 69 C 74 69 74 90 59 89 Q 48 89 48 80","role":"primary","line":true,"outline":false,"width":7},{"path":"M 85 17 L 86.3 23.7 L 93 25 L 86.3 26.3 L 85 33 L 83.7 26.3 L 77 25 L 83.7 23.7 Z","role":"accent"}],"motion":null},
+{"id":"weather-fog","title":"안개","category":"날씨","keywords":"안개 fog mist cloudy 霧 曇り","palette":["B9BACD","F0F0F6","666A8D"],"layers":[{"path":"M 17 42 C 5 28 25 13 36 20 C 40 4 70 8 76 25 C 96 18 100 45 78 47 L 18 47 Z","role":"primary"},{"path":"M 12 59 L 88 59 M 18 70 L 82 70 M 25 82 L 75 82","role":"primary","line":true,"outline":false,"width":5}],"motion":null},
+{"id":"nature-tree","title":"나무","category":"자연","keywords":"나무 tree forest 木 森","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 47 53 L 53 53 Q 57 53 57 57 L 57 85 Q 57 89 53 89 L 47 89 Q 43 89 43 85 L 43 57 Q 43 53 47 53 Z","role":"brown"},{"path":"M 46 43 C 46 53.49 37.49 62 27 62 C 16.51 62 8 53.49 8 43 C 8 32.51 16.51 24 27 24 C 37.49 24 46 32.51 46 43 Z","role":"primary"},{"path":"M 92 43 C 92 53.49 83.49 62 73 62 C 62.51 62 54 53.49 54 43 C 54 32.51 62.51 24 73 24 C 83.49 24 92 32.51 92 43 Z","role":"primary"},{"path":"M 74 28 C 74 41.25 63.25 52 50 52 C 36.75 52 26 41.25 26 28 C 26 14.75 36.75 4 50 4 C 63.25 4 74 14.75 74 28 Z","role":"primary"},{"path":"M 50 55 L 34 43 M 50 68 L 70 47","role":"accent","line":true,"outline":false,"width":3}],"motion":"swing"},
+{"id":"nature-cactus","title":"선인장","category":"자연","keywords":"선인장 cactus plant desert サボテン","palette":["B9DC77","ECF7CE","5D9C5F"],"layers":[{"path":"M 50 12 L 50 12 Q 60 12 60 22 L 60 57 Q 60 67 50 67 L 50 67 Q 40 67 40 57 L 40 22 Q 40 12 50 12 Z","role":"primary"},{"path":"M 40 45 L 28 45 Q 20 45 20 37 L 20 24 Q 20 18 26 18 Q 32 18 32 24 L 32 34 L 40 34 Z","role":"primary"},{"path":"M 60 46 L 69 46 L 69 31 Q 69 25 75 25 Q 81 25 81 31 L 81 46 Q 81 58 69 58 L 60 58 Z","role":"primary"},{"path":"M 24 66 L 76 66 L 68 89 L 32 89 Z","role":"brown"},{"path":"M 50 18 L 50 60","role":"secondary","line":true,"outline":false,"width":2}],"motion":"wiggle"},
+{"id":"nature-wave","title":"바다 파도","category":"자연","keywords":"바다 파도 ocean wave sea 波 海","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 8 68 C 20 24 61 14 77 39 C 64 28 47 47 61 57 C 71 66 84 57 92 63 L 92 81 L 8 81 Z","role":"primary"},{"path":"M 13 69 Q 26 58 39 69 Q 52 80 64 69 Q 77 58 90 69","role":"white","line":true,"outline":false,"width":4}],"motion":"float"},
+{"id":"nature-mushroom","title":"버섯","category":"자연","keywords":"버섯 mushroom woodland きのこ","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 47 46 L 53 46 Q 60 46 60 53 L 60 79 Q 60 86 53 86 L 47 86 Q 40 86 40 79 L 40 53 Q 40 46 47 46 Z","role":"cream"},{"path":"M 14 48 C 18 8 82 8 86 48 Q 52 60 14 48 Z","role":"primary"},{"path":"M 43 33 C 43 37.42 39.42 41 35 41 C 30.58 41 27 37.42 27 33 C 27 28.58 30.58 25 35 25 C 39.42 25 43 28.58 43 33 Z","role":"secondary","outline":false},{"path":"M 73 35 C 73 40.52 68.52 45 63 45 C 57.48 45 53 40.52 53 35 C 53 29.48 57.48 25 63 25 C 68.52 25 73 29.48 73 35 Z","role":"secondary","outline":false},{"path":"M 53 20 C 53 22.76 50.76 25 48 25 C 45.24 25 43 22.76 43 20 C 43 17.24 45.24 15 48 15 C 50.76 15 53 17.24 53 20 Z","role":"white","outline":false}],"motion":null},
+{"id":"nature-leaf","title":"나뭇잎","category":"자연","keywords":"나뭇잎 leaf plant greenery 葉 リーフ","palette":["B9DC77","ECF7CE","5D9C5F"],"layers":[{"path":"M 15 82 C 8 30 48 9 87 13 C 92 61 53 90 15 82 Z","role":"primary"},{"path":"M 15 89 L 75 24 M 39 64 L 36 37 M 53 49 L 74 50","role":"accent","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"nature-waterfall","title":"폭포","category":"자연","keywords":"폭포 waterfall river 滝 川","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 10 66 L 21 22 L 47 18 L 54 37 L 81 32 L 90 68 Z","role":"brown"},{"path":"M 41 20 L 61 20 L 59 57 Q 59 71 80 75 L 82 86 L 17 86 L 19 75 Q 39 69 41 56 Z","role":"primary"},{"path":"M 48 27 L 47 63 Q 44 74 33 78","role":"white","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"sport-ball","title":"축구공","category":"운동","keywords":"축구공 soccer football ball サッカー ボール","palette":["B9BACD","F0F0F6","666A8D"],"layers":[{"path":"M 87 50 C 87 70.43 70.43 87 50 87 C 29.57 87 13 70.43 13 50 C 13 29.57 29.57 13 50 13 C 70.43 13 87 29.57 87 50 Z","role":"cream"},{"path":"M 50 32 L 68 44 L 61 64 L 39 64 L 32 44 Z","role":"primary"},{"path":"M 50 13 L 61 17 L 50 31 L 39 17 Z","role":"ink"},{"path":"M 14 37 L 25 35 L 32 44 L 20 57 L 13 52 Z","role":"ink"},{"path":"M 86 37 L 75 35 L 68 44 L 80 57 L 87 52 Z","role":"ink"},{"path":"M 39 64 L 29 78 M 61 64 L 71 78","role":"ink","line":true,"outline":false,"width":3}],"motion":"spin"},
+{"id":"sport-dumbbell","title":"덤벨","category":"운동","keywords":"덤벨 dumbbell fitness gym workout ダンベル 筋トレ","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 17 44 L 83 44 Q 87 44 87 48 L 87 52 Q 87 56 83 56 L 17 56 Q 13 56 13 52 L 13 48 Q 13 44 17 44 Z","role":"secondary"},{"path":"M 22 26 L 27 26 Q 32 26 32 31 L 32 69 Q 32 74 27 74 L 22 74 Q 17 74 17 69 L 17 31 Q 17 26 22 26 Z","role":"primary"},{"path":"M 35 33 L 38 33 Q 41 33 41 36 L 41 64 Q 41 67 38 67 L 35 67 Q 32 67 32 64 L 32 36 Q 32 33 35 33 Z","role":"accent"},{"path":"M 73 26 L 78 26 Q 83 26 83 31 L 83 69 Q 83 74 78 74 L 73 74 Q 68 74 68 69 L 68 31 Q 68 26 73 26 Z","role":"primary"},{"path":"M 62 33 L 65 33 Q 68 33 68 36 L 68 64 Q 68 67 65 67 L 62 67 Q 59 67 59 64 L 59 36 Q 59 33 62 33 Z","role":"accent"}],"motion":"bounce"},
+{"id":"sport-trophy","title":"트로피","category":"운동","keywords":"트로피 trophy winner champion トロフィー 優勝","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 24 26 L 10 26 Q 8 51 31 55 M 76 26 L 90 26 Q 92 51 69 55","role":"accent","line":true,"outline":false,"width":6},{"path":"M 26 13 L 74 13 L 70 40 Q 65 62 50 63 Q 35 62 30 40 Z","role":"primary"},{"path":"M 47 61 L 53 61 Q 55 61 55 63 L 55 76 Q 55 78 53 78 L 47 78 Q 45 78 45 76 L 45 63 Q 45 61 47 61 Z","role":"accent"},{"path":"M 29 78 L 71 78 Q 74 78 74 81 L 74 85 Q 74 88 71 88 L 29 88 Q 26 88 26 85 L 26 81 Q 26 78 29 78 Z","role":"secondary"},{"path":"M 50 22 L 53.17 29.63 L 61.41 30.29 L 55.14 35.67 L 57.05 43.71 L 50 39.4 L 42.95 43.71 L 44.86 35.67 L 38.59 30.29 L 46.83 29.63 Z","role":"cream"}],"motion":"twinkle"},
+{"id":"sport-tennis","title":"테니스","category":"운동","keywords":"테니스 tennis racket ball テニス ラケット","palette":["B9DC77","ECF7CE","5D9C5F"],"layers":[{"path":"M 83 39 C 83 55.02 70.91 68 56 68 C 41.09 68 29 55.02 29 39 C 29 22.98 41.09 10 56 10 C 70.91 10 83 22.98 83 39 Z","role":"primary"},{"path":"M 75 39 C 75 50.6 66.49 60 56 60 C 45.51 60 37 50.6 37 39 C 37 27.4 45.51 18 56 18 C 66.49 18 75 27.4 75 39 Z","role":"secondary"},{"path":"M 42 24 L 71 53 M 36 35 L 64 58 M 48 20 L 75 43 M 70 24 L 42 53 M 76 35 L 48 58","role":"accent","line":true,"outline":false,"width":1.7},{"path":"M 38 61 L 47 67 L 24 91 L 15 85 Z","role":"primary"},{"path":"M 90 78 C 90 84.08 85.08 89 79 89 C 72.92 89 68 84.08 68 78 C 68 71.92 72.92 67 79 67 C 85.08 67 90 71.92 90 78 Z","role":"yellow"},{"path":"M 73 70 Q 84 76 83 85","role":"white","line":true,"outline":false,"width":2}],"motion":null},
+{"id":"sport-shoe","title":"러닝화","category":"운동","keywords":"러닝화 running shoes sneakers ランニング シューズ","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 19 28 L 40 26 L 51 50 Q 68 60 87 61 L 91 75 Q 87 84 12 81 L 12 67 Z","role":"primary"},{"path":"M 14 74 L 88 74","role":"white","line":true,"outline":false,"width":5},{"path":"M 40 37 L 52 35 M 43 45 L 57 42 M 49 53 L 62 50","role":"secondary","line":true,"outline":false,"width":3}],"motion":null},
+{"id":"sport-medal","title":"메달","category":"운동","keywords":"메달 medal award winner メダル 賞","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 23 10 L 40 10 L 62 58 L 45 65 Z","role":"blue"},{"path":"M 77 10 L 60 10 L 38 58 L 55 65 Z","role":"accent"},{"path":"M 75 64 C 75 77.81 63.81 89 50 89 C 36.19 89 25 77.81 25 64 C 25 50.19 36.19 39 50 39 C 63.81 39 75 50.19 75 64 Z","role":"primary"},{"path":"M 68 64 C 68 73.94 59.94 82 50 82 C 40.06 82 32 73.94 32 64 C 32 54.06 40.06 46 50 46 C 59.94 46 68 54.06 68 64 Z","role":"secondary"},{"path":"M 50 52 L 53.17 59.63 L 61.41 60.29 L 55.14 65.67 L 57.05 73.71 L 50 69.4 L 42.95 73.71 L 44.86 65.67 L 38.59 60.29 L 46.83 59.63 Z","role":"yellow"}],"motion":null},
+{"id":"music-note","title":"음표","category":"음악","keywords":"음표 music note song 音符 音楽","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 38 20 L 77 12 L 77 65 Q 73 80 58 76 Q 45 69 56 60 Q 62 57 69 59 L 69 31 L 46 37 L 46 78 Q 40 93 25 88 Q 12 80 25 70 Q 30 67 38 70 Z","role":"primary"},{"path":"M 17 14 L 18.46 21.54 L 26 23 L 18.46 24.46 L 17 32 L 15.54 24.46 L 8 23 L 15.54 21.54 Z","role":"accent"}],"motion":"wiggle"},
+{"id":"music-headphone","title":"헤드폰","category":"음악","keywords":"헤드폰 headphones listening ヘッドホン","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 20 61 L 20 42 C 20 1 80 1 80 42 L 80 61","role":"primary","line":true,"outline":false,"width":10},{"path":"M 21 47 L 25 47 Q 33 47 33 55 L 33 74 Q 33 82 25 82 L 21 82 Q 13 82 13 74 L 13 55 Q 13 47 21 47 Z","role":"accent"},{"path":"M 75 47 L 79 47 Q 87 47 87 55 L 87 74 Q 87 82 79 82 L 75 82 Q 67 82 67 74 L 67 55 Q 67 47 75 47 Z","role":"accent"},{"path":"M 22 55 L 23 55 Q 27 55 27 59 L 27 70 Q 27 74 23 74 L 22 74 Q 18 74 18 70 L 18 59 Q 18 55 22 55 Z","role":"secondary"},{"path":"M 77 55 L 78 55 Q 82 55 82 59 L 82 70 Q 82 74 78 74 L 77 74 Q 73 74 73 70 L 73 59 Q 73 55 77 55 Z","role":"secondary"}],"motion":"breathe"},
+{"id":"music-mic","title":"마이크","category":"음악","keywords":"마이크 microphone singing karaoke マイク 歌","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 50 9 L 50 9 Q 65 9 65 24 L 65 43 Q 65 58 50 58 L 50 58 Q 35 58 35 43 L 35 24 Q 35 9 50 9 Z","role":"primary"},{"path":"M 26 40 L 26 48 C 26 79 74 79 74 48 L 74 40 M 50 72 L 50 88 M 32 88 L 68 88","role":"accent","line":true,"outline":false,"width":5},{"path":"M 41 24 L 59 24 M 41 33 L 59 33","role":"secondary","line":true,"outline":false,"width":2}],"motion":"bounce"},
+{"id":"music-guitar","title":"기타","category":"음악","keywords":"기타 guitar music instrument ギター","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 18 54 C 4 39 24 23 38 39 Q 47 25 61 36 Q 71 48 56 61 C 72 77 49 96 31 82 C 15 90 4 69 18 54 Z","role":"primary"},{"path":"M 46 54 L 75 13 L 83 19 L 54 61 Z","role":"accent"},{"path":"M 78 8 L 84 8 Q 89 8 89 13 L 89 27 Q 89 32 84 32 L 78 32 Q 73 32 73 27 L 73 13 Q 73 8 78 8 Z","role":"brown"},{"path":"M 51 61 C 51 67.08 46.08 72 40 72 C 33.92 72 29 67.08 29 61 C 29 54.92 33.92 50 40 50 C 46.08 50 51 54.92 51 61 Z","role":"ink"},{"path":"M 35 68 L 81 17 M 39 71 L 85 20","role":"cream","line":true,"outline":false,"width":1.8}],"motion":null},
+{"id":"music-vinyl","title":"레코드판","category":"음악","keywords":"레코드판 vinyl record disco レコード","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 88 50 C 88 70.99 70.99 88 50 88 C 29.01 88 12 70.99 12 50 C 12 29.01 29.01 12 50 12 C 70.99 12 88 29.01 88 50 Z","role":"ink"},{"path":"M 78 50 C 78 65.46 65.46 78 50 78 C 34.54 78 22 65.46 22 50 C 22 34.54 34.54 22 50 22 C 65.46 22 78 34.54 78 50 Z","role":"primary"},{"path":"M 73 50 C 73 62.7 62.7 73 50 73 C 37.3 73 27 62.7 27 50 C 27 37.3 37.3 27 50 27 C 62.7 27 73 37.3 73 50 Z","role":"ink"},{"path":"M 64 50 C 64 57.73 57.73 64 50 64 C 42.27 64 36 57.73 36 50 C 36 42.27 42.27 36 50 36 C 57.73 36 64 42.27 64 50 Z","role":"secondary"},{"path":"M 55 50 C 55 52.76 52.76 55 50 55 C 47.24 55 45 52.76 45 50 C 45 47.24 47.24 45 50 45 C 52.76 45 55 47.24 55 50 Z","role":"ink"},{"path":"M 26 37 Q 37 23 49 23 M 59 78 Q 72 72 78 58","role":"white","line":true,"outline":false,"width":2.2}],"motion":null},
+{"id":"music-wave","title":"사운드 웨이브","category":"음악","keywords":"사운드 웨이브 sound wave audio equalizer 波形 サウンド","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 12 43 L 12 57 M 25 31 L 25 69 M 38 19 L 38 81 M 51 31 L 51 69 M 64 10 L 64 90 M 77 29 L 77 71 M 90 43 L 90 57","role":"primary","line":true,"outline":false,"width":7}],"motion":null},
+{"id":"study-book","title":"책","category":"공부","keywords":"책 book reading study 本 読書 勉強","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 50 26 Q 34 11 12 20 L 12 78 Q 33 68 50 84 Q 67 68 88 78 L 88 20 Q 66 11 50 26 Z","role":"secondary"},{"path":"M 50 26 L 50 84","role":"accent","line":true,"outline":false,"width":3},{"path":"M 21 33 L 40 37 M 21 45 L 40 49 M 21 57 L 40 61 M 60 37 L 79 33 M 60 49 L 79 45 M 60 61 L 79 57","role":"primary","line":true,"outline":false,"width":2.6}],"motion":"float"},
+{"id":"study-pencil","title":"연필","category":"공부","keywords":"연필 pencil writing 鉛筆 ペン","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 18 67 L 63 16 L 83 35 L 38 86 L 12 91 Z","role":"primary"},{"path":"M 18 67 L 38 86 L 12 91 Z","role":"cream"},{"path":"M 12 91 L 15 79 L 24 88 Z","role":"ink"},{"path":"M 63 16 L 71 8 L 90 24 L 83 35 Z","role":"blush"},{"path":"M 27 75 L 72 25","role":"accent","line":true,"outline":false,"width":3}],"motion":"wiggle"},
+{"id":"study-graduation","title":"졸업","category":"공부","keywords":"졸업 graduation cap school 卒業 学校","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 6 39 L 50 17 L 94 39 L 50 61 Z","role":"primary"},{"path":"M 28 50 L 28 70 Q 50 84 72 70 L 72 50 L 50 61 Z","role":"accent"},{"path":"M 70 50 L 84 60 L 84 82","role":"yellow","line":true,"outline":false,"width":3},{"path":"M 89 85 C 89 87.76 86.76 90 84 90 C 81.24 90 79 87.76 79 85 C 79 82.24 81.24 80 84 80 C 86.76 80 89 82.24 89 85 Z","role":"yellow"}],"motion":"bounce"},
+{"id":"study-notebook","title":"노트","category":"공부","keywords":"노트 notebook assignment ノート","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 31 13 L 75 13 Q 84 13 84 22 L 84 80 Q 84 89 75 89 L 31 89 Q 22 89 22 80 L 22 22 Q 22 13 31 13 Z","role":"primary"},{"path":"M 36 20 L 71 20 Q 76 20 76 25 L 76 75 Q 76 80 71 80 L 36 80 Q 31 80 31 75 L 31 25 Q 31 20 36 20 Z","role":"secondary"},{"path":"M 15 27 L 29 27 M 15 42 L 29 42 M 15 57 L 29 57 M 15 72 L 29 72","role":"ink","line":true,"outline":false,"width":4},{"path":"M 40 40 L 66 40 M 40 51 L 66 51 M 40 62 L 58 62","role":"accent","line":true,"outline":false,"width":2.5}],"motion":null},
+{"id":"study-lightbulb","title":"아이디어 전구","category":"공부","keywords":"아이디어 전구 idea light bulb learning 電球 アイデア","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 50 10 C 20 10 16 38 32 54 Q 41 61 41 72 L 59 72 Q 59 61 68 54 C 84 38 80 10 50 10 Z","role":"primary"},{"path":"M 43 70 L 57 70 Q 61 70 61 74 L 61 78 Q 61 82 57 82 L 43 82 Q 39 82 39 78 L 39 74 Q 39 70 43 70 Z","role":"secondary"},{"path":"M 46 81 L 54 81 Q 57 81 57 84 L 57 85 Q 57 88 54 88 L 46 88 Q 43 88 43 85 L 43 84 Q 43 81 46 81 Z","role":"accent"},{"path":"M 43 68 L 43 48 L 57 48 L 57 68","role":"accent","line":true,"outline":false,"width":2.5},{"path":"M 81 11 L 82.46 18.54 L 90 20 L 82.46 21.46 L 81 29 L 79.54 21.46 L 72 20 L 79.54 18.54 Z","role":"yellow"}],"motion":null},
+{"id":"study-a-plus","title":"A+ 만점","category":"공부","keywords":"A+ 만점 a plus grade test score 満点 成績","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 25 9 L 75 9 Q 82 9 82 16 L 82 84 Q 82 91 75 91 L 25 91 Q 18 91 18 84 L 18 16 Q 18 9 25 9 Z","role":"cream"},{"path":"M 31 70 L 68 70 M 31 78 L 59 78","role":"primary","line":true,"outline":false,"width":2.5},{"text":"A+","box":[23,23,54,42],"role":"blush"},{"path":"M 79 8 L 81.91 15 L 89.46 15.6 L 83.71 20.53 L 85.47 27.9 L 79 23.95 L 72.53 27.9 L 74.29 20.53 L 68.54 15.6 L 76.09 15 Z","role":"yellow"}],"motion":null},
+{"id":"work-briefcase","title":"서류 가방","category":"비즈니스","keywords":"서류 가방 work business briefcase 仕事 ビジネス 鞄","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 42 12 L 58 12 Q 64 12 64 18 L 64 29 Q 64 35 58 35 L 42 35 Q 36 35 36 29 L 36 18 Q 36 12 42 12 Z","role":"accent"},{"path":"M 19 28 L 81 28 Q 91 28 91 38 L 91 78 Q 91 88 81 88 L 19 88 Q 9 88 9 78 L 9 38 Q 9 28 19 28 Z","role":"primary"},{"path":"M 9 49 L 91 49 L 91 38 Q 91 28 81 28 L 19 28 Q 9 28 9 38 Z","role":"secondary"},{"path":"M 47 44 L 53 44 Q 56 44 56 47 L 56 55 Q 56 58 53 58 L 47 58 Q 44 58 44 55 L 44 47 Q 44 44 47 44 Z","role":"yellow"}],"motion":"swing"},
+{"id":"work-chart","title":"성장 그래프","category":"비즈니스","keywords":"성장 그래프 growth chart business sales グラフ 成長","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 18 9 L 82 9 Q 90 9 90 17 L 90 83 Q 90 91 82 91 L 18 91 Q 10 91 10 83 L 10 17 Q 10 9 18 9 Z","role":"secondary"},{"path":"M 25 58 L 32 58 Q 35 58 35 61 L 35 78 Q 35 81 32 81 L 25 81 Q 22 81 22 78 L 22 61 Q 22 58 25 58 Z","role":"primary"},{"path":"M 46 42 L 53 42 Q 56 42 56 45 L 56 78 Q 56 81 53 81 L 46 81 Q 43 81 43 78 L 43 45 Q 43 42 46 42 Z","role":"primary"},{"path":"M 67 25 L 74 25 Q 77 25 77 28 L 77 78 Q 77 81 74 81 L 67 81 Q 64 81 64 78 L 64 28 Q 64 25 67 25 Z","role":"primary"},{"path":"M 21 45 L 42 29 L 59 32 L 79 13","role":"accent","line":true,"outline":false,"width":4},{"path":"M 69 12 L 82 9 L 80 23 Z","role":"accent"}],"motion":"pop"},
+{"id":"work-calendar","title":"일정 캘린더","category":"비즈니스","keywords":"일정 캘린더 calendar meeting schedule カレンダー 予定","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 22 19 L 78 19 Q 87 19 87 28 L 87 79 Q 87 88 78 88 L 22 88 Q 13 88 13 79 L 13 28 Q 13 19 22 19 Z","role":"secondary"},{"path":"M 20 19 L 80 19 Q 87 19 87 26 L 87 33 Q 87 40 80 40 L 20 40 Q 13 40 13 33 L 13 26 Q 13 19 20 19 Z","role":"primary"},{"path":"M 30 11 L 30 30 M 70 11 L 70 30","role":"ink","line":true,"outline":false,"width":4},{"text":"21","box":[22,42,56,39],"role":"accent"}],"motion":"bounce"},
+{"id":"work-checklist","title":"체크리스트","category":"비즈니스","keywords":"체크리스트 checklist tasks todo タスク チェックリスト","palette":["B9DC77","ECF7CE","5D9C5F"],"layers":[{"path":"M 26 16 L 74 16 Q 81 16 81 23 L 81 82 Q 81 89 74 89 L 26 89 Q 19 89 19 82 L 19 23 Q 19 16 26 16 Z","role":"secondary"},{"path":"M 40 11 L 60 11 Q 65 11 65 16 L 65 21 Q 65 26 60 26 L 40 26 Q 35 26 35 21 L 35 16 Q 35 11 40 11 Z","role":"primary"},{"path":"M 29 41 L 34 46 L 43 36 M 29 60 L 34 65 L 43 55 M 52 41 L 70 41 M 52 60 L 70 60 M 29 78 L 70 78","role":"accent","line":true,"outline":false,"width":3.5}],"motion":null},
+{"id":"work-laptop","title":"업무 노트북","category":"비즈니스","keywords":"업무 노트북 laptop work computer ノートパソコン 仕事","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 22 16 L 78 16 Q 84 16 84 22 L 84 62 Q 84 68 78 68 L 22 68 Q 16 68 16 62 L 16 22 Q 16 16 22 16 Z","role":"primary"},{"path":"M 25 22 L 75 22 Q 78 22 78 25 L 78 58 Q 78 61 75 61 L 25 61 Q 22 61 22 58 L 22 25 Q 22 22 25 22 Z","role":"secondary"},{"path":"M 16 68 L 84 68 L 94 82 L 6 82 Z","role":"primary"},{"path":"M 43 75 L 57 75","role":"accent","line":true,"outline":false,"width":3},{"path":"M 31 32 L 46 32 M 31 40 L 68 40 M 31 48 L 60 48","role":"accent","line":true,"outline":false,"width":2.4}],"motion":null},
+{"id":"work-handshake","title":"협업","category":"비즈니스","keywords":"협업 teamwork partnership agreement 協力 チーム 合意","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 9 42 L 28 28 L 50 49 L 38 71 L 21 65 Z","role":"primary"},{"path":"M 91 42 L 72 28 L 50 49 L 62 71 L 79 65 Z","role":"blue"},{"path":"M 28 28 L 42 20 L 56 26 L 72 44 L 61 62 L 49 56 L 56 68 L 47 76 L 37 68 L 30 56 Z","role":"secondary"},{"path":"M 43 36 L 56 26 M 41 59 L 49 67 M 35 65 L 43 73","role":"accent","line":true,"outline":false,"width":2.6},{"path":"M 50 3 L 51.3 9.7 L 58 11 L 51.3 12.3 L 50 19 L 48.7 12.3 L 42 11 L 48.7 9.7 Z","role":"yellow"}],"motion":null},
+{"id":"beauty-lipstick","title":"립스틱","category":"뷰티","keywords":"립스틱 lipstick cosmetics makeup 口紅 リップ","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 38 51 L 62 51 Q 68 51 68 57 L 68 83 Q 68 89 62 89 L 38 89 Q 32 89 32 83 L 32 57 Q 32 51 38 51 Z","role":"accent"},{"path":"M 40 40 L 60 40 Q 64 40 64 44 L 64 50 Q 64 54 60 54 L 40 54 Q 36 54 36 50 L 36 44 Q 36 40 40 40 Z","role":"secondary"},{"path":"M 39 40 L 39 20 Q 46 8 61 13 L 61 40 Z","role":"primary"},{"path":"M 38 59 L 38 80","role":"white","line":true,"outline":false,"width":3},{"path":"M 76 11 L 77.79 20.21 L 87 22 L 77.79 23.79 L 76 33 L 74.21 23.79 L 65 22 L 74.21 20.21 Z","role":"yellow"}],"motion":"swing"},
+{"id":"beauty-mirror","title":"손거울","category":"뷰티","keywords":"손거울 mirror vanity makeup 鏡 ミラー","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 49 58 L 51 58 Q 56 58 56 63 L 56 86 Q 56 91 51 91 L 49 91 Q 44 91 44 86 L 44 63 Q 44 58 49 58 Z","role":"accent"},{"path":"M 81 37 C 81 52.46 67.12 65 50 65 C 32.88 65 19 52.46 19 37 C 19 21.54 32.88 9 50 9 C 67.12 9 81 21.54 81 37 Z","role":"primary"},{"path":"M 74 37 C 74 48.6 63.25 58 50 58 C 36.75 58 26 48.6 26 37 C 26 25.4 36.75 16 50 16 C 63.25 16 74 25.4 74 37 Z","role":"secondary"},{"path":"M 39 22 L 29 35 M 50 20 L 33 45","role":"white","line":true,"outline":false,"width":3}],"motion":"twinkle"},
+{"id":"beauty-perfume","title":"향수","category":"뷰티","keywords":"향수 perfume fragrance 香水 フレグランス","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 46 9 L 54 9 Q 58 9 58 13 L 58 24 Q 58 28 54 28 L 46 28 Q 42 28 42 24 L 42 13 Q 42 9 46 9 Z","role":"accent"},{"path":"M 38 25 L 62 25 Q 66 25 66 29 L 66 31 Q 66 35 62 35 L 38 35 Q 34 35 34 31 L 34 29 Q 34 25 38 25 Z","role":"secondary"},{"path":"M 32 35 L 68 35 Q 81 35 81 48 L 81 77 Q 81 90 68 90 L 32 90 Q 19 90 19 77 L 19 48 Q 19 35 32 35 Z","role":"primary"},{"path":"M 33 48 L 67 48 Q 72 48 72 53 L 72 71 Q 72 76 67 76 L 33 76 Q 28 76 28 71 L 28 53 Q 28 48 33 48 Z","role":"secondary"},{"path":"M 50 70.68 C 39.55 63.75 36.25 56.05 42.63 53.3 C 46.15 50.99 48.9 52.75 50 55.94 C 51.1 52.75 53.85 50.99 57.37 53.3 C 63.75 56.05 60.45 63.75 50 70.68 Z","role":"accent"}],"motion":"float"},
+{"id":"beauty-shirt","title":"티셔츠","category":"뷰티","keywords":"티셔츠 shirt fashion clothes ootd Tシャツ ファッション","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 30 17 L 42 15 L 50 26 L 58 15 L 70 17 L 91 36 L 81 52 L 70 45 L 70 87 L 30 87 L 30 45 L 19 52 L 9 36 Z","role":"primary"},{"path":"M 50 63.56 C 38.6 56.0 35.0 47.6 41.96 44.6 C 45.8 42.08 48.8 44.0 50 47.48 C 51.2 44.0 54.2 42.08 58.04 44.6 C 65.0 47.6 61.4 56.0 50 63.56 Z","role":"secondary"}],"motion":null},
+{"id":"beauty-nail","title":"네일","category":"뷰티","keywords":"네일 nail polish manicure ネイル マニキュア","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 41 11 L 59 11 Q 64 11 64 16 L 64 40 Q 64 45 59 45 L 41 45 Q 36 45 36 40 L 36 16 Q 36 11 41 11 Z","role":"ink"},{"path":"M 30 40 L 70 40 Q 79 40 79 49 L 79 79 Q 79 88 70 88 L 30 88 Q 21 88 21 79 L 21 49 Q 21 40 30 40 Z","role":"primary"},{"path":"M 36 48 L 64 48 Q 70 48 70 54 L 70 70 Q 70 76 64 76 L 36 76 Q 30 76 30 70 L 30 54 Q 30 48 36 48 Z","role":"secondary"},{"path":"M 50 48 L 52.11 58.89 L 63 61 L 52.11 63.11 L 50 74 L 47.89 63.11 L 37 61 L 47.89 58.89 Z","role":"accent"},{"path":"M 82 13 L 83.3 19.7 L 90 21 L 83.3 22.3 L 82 29 L 80.7 22.3 L 74 21 L 80.7 19.7 Z","role":"yellow"}],"motion":null},
+{"id":"beauty-bag","title":"가방","category":"뷰티","keywords":"가방 handbag fashion purse バッグ ハンドバッグ","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 31 38 L 31 23 C 31 5 69 5 69 23 L 69 38","role":"accent","line":true,"outline":false,"width":7},{"path":"M 17 39 L 83 39 L 88 85 L 12 85 Z","role":"primary"},{"path":"M 44 48 L 56 48 Q 60 48 60 52 L 60 61 Q 60 65 56 65 L 44 65 Q 40 65 40 61 L 40 52 Q 40 48 44 48 Z","role":"secondary"},{"path":"M 54 56 C 54 58.21 52.21 60 50 60 C 47.79 60 46 58.21 46 56 C 46 53.79 47.79 52 50 52 C 52.21 52 54 53.79 54 56 Z","role":"yellow"}],"motion":null},
+{"id":"tech-gamepad","title":"게임 패드","category":"게임·테크","keywords":"게임 패드 game controller gaming ゲーム コントローラー","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 24 32 Q 50 22 76 32 C 86 37 93 77 81 82 Q 69 88 59 66 L 41 66 Q 31 88 19 82 C 7 77 14 37 24 32 Z","role":"primary"},{"path":"M 23 49 L 42 49 M 32.5 39.5 L 32.5 58.5","role":"ink","line":true,"outline":false,"width":5},{"path":"M 74 43 C 74 45.76 71.76 48 69 48 C 66.24 48 64 45.76 64 43 C 64 40.24 66.24 38 69 38 C 71.76 38 74 40.24 74 43 Z","role":"yellow"},{"path":"M 83 51 C 83 53.76 80.76 56 78 56 C 75.24 56 73 53.76 73 51 C 73 48.24 75.24 46 78 46 C 80.76 46 83 48.24 83 51 Z","role":"blush"},{"path":"M 65 51 C 65 53.76 62.76 56 60 56 C 57.24 56 55 53.76 55 51 C 55 48.24 57.24 46 60 46 C 62.76 46 65 48.24 65 51 Z","role":"green"},{"path":"M 74 59 C 74 61.76 71.76 64 69 64 C 66.24 64 64 61.76 64 59 C 64 56.24 66.24 54 69 54 C 71.76 54 74 56.24 74 59 Z","role":"blue"}],"motion":"wiggle"},
+{"id":"tech-robot","title":"로봇","category":"게임·테크","keywords":"로봇 robot ai technology ロボット AI","palette":["7BCDE1","D8F4FA","417DA5"],"layers":[{"path":"M 30 27 L 70 27 Q 83 27 83 40 L 83 72 Q 83 85 70 85 L 30 85 Q 17 85 17 72 L 17 40 Q 17 27 30 27 Z","role":"primary"},{"path":"M 33 36 L 67 36 Q 75 36 75 44 L 75 58 Q 75 66 67 66 L 33 66 Q 25 66 25 58 L 25 44 Q 25 36 33 36 Z","role":"secondary"},{"path":"M 42 49 C 42 51.76 39.76 54 37 54 C 34.24 54 32 51.76 32 49 C 32 46.24 34.24 44 37 44 C 39.76 44 42 46.24 42 49 Z","role":"ink","outline":false},{"path":"M 68 49 C 68 51.76 65.76 54 63 54 C 60.24 54 58 51.76 58 49 C 58 46.24 60.24 44 63 44 C 65.76 44 68 46.24 68 49 Z","role":"ink","outline":false},{"path":"M 40 73 L 60 73 M 50 27 L 50 15","role":"accent","line":true,"outline":false,"width":3},{"path":"M 57 13 C 57 16.87 53.87 20 50 20 C 46.13 20 43 16.87 43 13 C 43 9.13 46.13 6 50 6 C 53.87 6 57 9.13 57 13 Z","role":"accent"},{"path":"M 12 47 L 14 47 Q 17 47 17 50 L 17 61 Q 17 64 14 64 L 12 64 Q 9 64 9 61 L 9 50 Q 9 47 12 47 Z","role":"accent"},{"path":"M 86 47 L 88 47 Q 91 47 91 50 L 91 61 Q 91 64 88 64 L 86 64 Q 83 64 83 61 L 83 50 Q 83 47 86 47 Z","role":"accent"}],"motion":"bounce"},
+{"id":"tech-phone","title":"스마트폰","category":"게임·테크","keywords":"스마트폰 smartphone phone mobile スマホ 携帯","palette":["8297C6","D8E5FF","445581"],"layers":[{"path":"M 34 7 L 66 7 Q 75 7 75 16 L 75 84 Q 75 93 66 93 L 34 93 Q 25 93 25 84 L 25 16 Q 25 7 34 7 Z","role":"primary"},{"path":"M 37 15 L 63 15 Q 69 15 69 21 L 69 77 Q 69 83 63 83 L 37 83 Q 31 83 31 77 L 31 21 Q 31 15 37 15 Z","role":"secondary"},{"path":"M 45 11 L 55 11 Q 57 11 57 13 L 57 13 Q 57 15 55 15 L 45 15 Q 43 15 43 13 L 43 13 Q 43 11 45 11 Z","role":"ink","outline":false},{"path":"M 42 84 L 58 84 Q 60 84 60 86 L 60 86 Q 60 88 58 88 L 42 88 Q 40 88 40 86 L 40 86 Q 40 84 42 84 Z","role":"accent","outline":false},{"path":"M 50 61.96 C 33.85 51.25 28.75 39.35 38.61 35.1 C 44.05 31.53 48.3 34.25 50 39.18 C 51.7 34.25 55.95 31.53 61.39 35.1 C 71.25 39.35 66.15 51.25 50 61.96 Z","role":"primary"},{"path":"M 79 14 L 80.46 21.54 L 88 23 L 80.46 24.46 L 79 32 L 77.54 24.46 L 70 23 L 77.54 21.54 Z","role":"yellow"}],"motion":"pop"},
+{"id":"tech-pixel","title":"픽셀 하트","category":"게임·테크","keywords":"픽셀 하트 pixel heart game retro ピクセル ハート","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 12 27 L 25 27 L 25 15 L 43 15 L 43 27 L 57 27 L 57 15 L 75 15 L 75 27 L 88 27 L 88 56 L 75 56 L 75 69 L 63 69 L 63 81 L 50 91 L 37 81 L 37 69 L 25 69 L 25 56 L 12 56 Z","role":"primary"},{"path":"M 21 32 L 29 32 Q 29 32 29 32 L 29 42 Q 29 42 29 42 L 21 42 Q 21 42 21 42 L 21 32 Q 21 32 21 32 Z","role":"white","outline":false}],"motion":null},
+{"id":"tech-chip","title":"반도체 칩","category":"게임·테크","keywords":"반도체 칩 chip cpu processor チップ 半導体","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 33 25 L 67 25 Q 75 25 75 33 L 75 67 Q 75 75 67 75 L 33 75 Q 25 75 25 67 L 25 33 Q 25 25 33 25 Z","role":"primary"},{"path":"M 39 34 L 61 34 Q 66 34 66 39 L 66 61 Q 66 66 61 66 L 39 66 Q 34 66 34 61 L 34 39 Q 34 34 39 34 Z","role":"secondary"},{"path":"M 36 12 L 36 25 M 50 12 L 50 25 M 64 12 L 64 25 M 36 75 L 36 88 M 50 75 L 50 88 M 64 75 L 64 88 M 12 36 L 25 36 M 12 50 L 25 50 M 12 64 L 25 64 M 75 36 L 88 36 M 75 50 L 88 50 M 75 64 L 88 64","role":"accent","line":true,"outline":false,"width":4},{"text":"AI","box":[37,37,26,26],"role":"ink"}],"motion":null},
+{"id":"tech-battery","title":"배터리","category":"게임·테크","keywords":"배터리 battery energy charge バッテリー 充電","palette":["B9DC77","ECF7CE","5D9C5F"],"layers":[{"path":"M 19 30 L 77 30 Q 85 30 85 38 L 85 62 Q 85 70 77 70 L 19 70 Q 11 70 11 62 L 11 38 Q 11 30 19 30 Z","role":"secondary"},{"path":"M 88 42 L 88 42 Q 91 42 91 45 L 91 55 Q 91 58 88 58 L 88 58 Q 85 58 85 55 L 85 45 Q 85 42 88 42 Z","role":"accent"},{"path":"M 21 36 L 59 36 Q 63 36 63 40 L 63 60 Q 63 64 59 64 L 21 64 Q 17 64 17 60 L 17 40 Q 17 36 21 36 Z","role":"primary"},{"path":"M 67 37 L 58 50 L 68 50 L 64 64 L 78 47 L 68 47 Z","role":"yellow"}],"motion":null},
+{"id":"family-baby","title":"아기 얼굴","category":"가족·육아","keywords":"아기 얼굴 baby newborn parenting 赤ちゃん ベビー","palette":["F6A676","FDE4C7","D95165"],"layers":[{"path":"M 82 53 C 82 70.67 67.67 85 50 85 C 32.33 85 18 70.67 18 53 C 18 35.33 32.33 21 50 21 C 67.67 21 82 35.33 82 53 Z","role":"primary"},{"path":"M 26 55 C 26 60.52 22.87 65 19 65 C 15.13 65 12 60.52 12 55 C 12 49.48 15.13 45 19 45 C 22.87 45 26 49.48 26 55 Z","role":"primary"},{"path":"M 88 55 C 88 60.52 84.87 65 81 65 C 77.13 65 74 60.52 74 55 C 74 49.48 77.13 45 81 45 C 84.87 45 88 49.48 88 55 Z","role":"primary"},{"path":"M 48 23 Q 35 11 49 10 Q 62 7 56 20","role":"brown","line":true,"outline":false,"width":3},{"path":"M 42.5 47 C 42.5 48.93 40.93 50.5 39 50.5 C 37.07 50.5 35.5 48.93 35.5 47 C 35.5 45.07 37.07 43.5 39 43.5 C 40.93 43.5 42.5 45.07 42.5 47 Z","role":"ink","outline":false},{"path":"M 64.5 47 C 64.5 48.93 62.93 50.5 61 50.5 C 59.07 50.5 57.5 48.93 57.5 47 C 57.5 45.07 59.07 43.5 61 43.5 C 62.93 43.5 64.5 45.07 64.5 47 Z","role":"ink","outline":false},{"path":"M 37 60 C 37 61.66 34.76 63 32 63 C 29.24 63 27 61.66 27 60 C 27 58.34 29.24 57 32 57 C 34.76 57 37 58.34 37 60 Z","role":"blush","outline":false},{"path":"M 73 60 C 73 61.66 70.76 63 68 63 C 65.24 63 63 61.66 63 60 C 63 58.34 65.24 57 68 57 C 70.76 57 73 58.34 73 60 Z","role":"blush","outline":false},{"path":"M 45.5 61 L 54.5 61 Q 61 61 61 67.5 L 61 67.5 Q 61 74 54.5 74 L 45.5 74 Q 39 74 39 67.5 L 39 67.5 Q 39 61 45.5 61 Z","role":"secondary"},{"path":"M 56 67 C 56 70.31 53.31 73 50 73 C 46.69 73 44 70.31 44 67 C 44 63.69 46.69 61 50 61 C 53.31 61 56 63.69 56 67 Z","role":"accent"}],"motion":"bounce"},
+{"id":"family-bottle","title":"젖병","category":"가족·육아","keywords":"젖병 baby bottle milk feeding 哺乳瓶 ミルク","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 40 29 L 60 29 Q 72 29 72 41 L 72 75 Q 72 87 60 87 L 40 87 Q 28 87 28 75 L 28 41 Q 28 29 40 29 Z","role":"secondary"},{"path":"M 29 24 L 71 24 Q 76 24 76 29 L 76 33 Q 76 38 71 38 L 29 38 Q 24 38 24 33 L 24 29 Q 24 24 29 24 Z","role":"primary"},{"path":"M 38 24 L 44 12 Q 50 4 56 12 L 62 24 Z","role":"cream"},{"path":"M 34 47 L 45 47 M 34 57 L 41 57 M 34 67 L 45 67 M 34 77 L 41 77","role":"accent","line":true,"outline":false,"width":2.6},{"path":"M 58 66.8 C 48.5 60.5 45.5 53.5 51.3 51.0 C 54.5 48.9 57.0 50.5 58 53.4 C 59.0 50.5 61.5 48.9 64.7 51.0 C 70.5 53.5 67.5 60.5 58 66.8 Z","role":"primary"}],"motion":"swing"},
+{"id":"family-stroller","title":"유모차","category":"가족·육아","keywords":"유모차 stroller pram baby ベビーカー","palette":["B1A0E9","EDE2FF","8255C8"],"layers":[{"path":"M 18 42 C 18 14 50 6 66 25 L 66 45 Z","role":"primary"},{"path":"M 16 44 L 80 44 L 67 72 L 28 72 Z","role":"secondary"},{"path":"M 80 44 L 87 29 L 93 29","role":"accent","line":true,"outline":false,"width":5},{"path":"M 43 79 C 43 84.52 38.52 89 33 89 C 27.48 89 23 84.52 23 79 C 23 73.48 27.48 69 33 69 C 38.52 69 43 73.48 43 79 Z","role":"accent"},{"path":"M 75 79 C 75 84.52 70.52 89 65 89 C 59.48 89 55 84.52 55 79 C 55 73.48 59.48 69 65 69 C 70.52 69 75 73.48 75 79 Z","role":"accent"},{"path":"M 37 79 C 37 81.21 35.21 83 33 83 C 30.79 83 29 81.21 29 79 C 29 76.79 30.79 75 33 75 C 35.21 75 37 76.79 37 79 Z","role":"cream"},{"path":"M 69 79 C 69 81.21 67.21 83 65 83 C 62.79 83 61 81.21 61 79 C 61 76.79 62.79 75 65 75 C 67.21 75 69 76.79 69 79 Z","role":"cream"}],"motion":"float"},
+{"id":"family-family","title":"우리 가족","category":"가족·육아","keywords":"우리 가족 family parents children 家族 ファミリー","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 44 32 C 44 40.28 37.28 47 29 47 C 20.72 47 14 40.28 14 32 C 14 23.72 20.72 17 29 17 C 37.28 17 44 23.72 44 32 Z","role":"primary"},{"path":"M 86 32 C 86 40.28 79.28 47 71 47 C 62.72 47 56 40.28 56 32 C 56 23.72 62.72 17 71 17 C 79.28 17 86 23.72 86 32 Z","role":"secondary"},{"path":"M 25 48 L 33 48 Q 48 48 48 63 L 48 72 Q 48 87 33 87 L 25 87 Q 10 87 10 72 L 10 63 Q 10 48 25 48 Z","role":"primary"},{"path":"M 67 48 L 75 48 Q 90 48 90 63 L 90 72 Q 90 87 75 87 L 67 87 Q 52 87 52 72 L 52 63 Q 52 48 67 48 Z","role":"secondary"},{"path":"M 62 51 C 62 57.63 56.63 63 50 63 C 43.37 63 38 57.63 38 51 C 38 44.37 43.37 39 50 39 C 56.63 39 62 44.37 62 51 Z","role":"yellow"},{"path":"M 46 63 L 54 63 Q 65 63 65 74 L 65 76 Q 65 87 54 87 L 46 87 Q 35 87 35 76 L 35 74 Q 35 63 46 63 Z","role":"yellow"},{"path":"M 50 22.8 C 40.5 16.5 37.5 9.5 43.3 7.0 C 46.5 4.9 49.0 6.5 50 9.399999999999999 C 51.0 6.5 53.5 4.9 56.7 7.0 C 62.5 9.5 59.5 16.5 50 22.8 Z","role":"blush"}],"motion":null},
+{"id":"family-rattle","title":"딸랑이","category":"가족·육아","keywords":"딸랑이 rattle infant toy ガラガラ おもちゃ","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 50 46 L 50 46 Q 56 46 56 52 L 56 78 Q 56 84 50 84 L 50 84 Q 44 84 44 78 L 44 52 Q 44 46 50 46 Z","role":"accent"},{"path":"M 76 32 C 76 46.36 64.36 58 50 58 C 35.64 58 24 46.36 24 32 C 24 17.64 35.64 6 50 6 C 64.36 6 76 17.64 76 32 Z","role":"primary"},{"path":"M 67 32 C 67 41.39 59.39 49 50 49 C 40.61 49 33 41.39 33 32 C 33 22.61 40.61 15 50 15 C 59.39 15 67 22.61 67 32 Z","role":"secondary"},{"path":"M 50 43.44 C 37.65 35.25 33.75 26.15 41.29 22.9 C 45.45 20.17 48.7 22.25 50 26.02 C 51.3 22.25 54.55 20.17 58.71 22.9 C 66.25 26.15 62.35 35.25 50 43.44 Z","role":"accent"},{"path":"M 80 6 L 81.46 13.54 L 89 15 L 81.46 16.46 L 80 24 L 78.54 16.46 L 71 15 L 78.54 13.54 Z","role":"blush"}],"motion":null},
+{"id":"family-home","title":"사랑의 집","category":"가족·육아","keywords":"사랑의 집 home family house 家 おうち","palette":["E67789","FFDEE2","B94367"],"layers":[{"path":"M 9 44 L 50 9 L 91 44 Z","role":"primary"},{"path":"M 24 43 L 76 43 Q 80 43 80 47 L 80 82 Q 80 86 76 86 L 24 86 Q 20 86 20 82 L 20 47 Q 20 43 24 43 Z","role":"secondary"},{"path":"M 46 61 L 54 61 Q 57 61 57 64 L 57 83 Q 57 86 54 86 L 46 86 Q 43 86 43 83 L 43 64 Q 43 61 46 61 Z","role":"accent"},{"path":"M 50 53.56 C 38.6 46.0 35.0 37.6 41.96 34.6 C 45.8 32.08 48.8 34.0 50 37.48 C 51.2 34.0 54.2 32.08 58.04 34.6 C 65.0 37.6 61.4 46.0 50 53.56 Z","role":"primary"},{"path":"M 30 58 L 36 58 Q 38 58 38 60 L 38 68 Q 38 70 36 70 L 30 70 Q 28 70 28 68 L 28 60 Q 28 58 30 58 Z","role":"blue"},{"path":"M 64 58 L 70 58 Q 72 58 72 60 L 72 68 Q 72 70 70 70 L 64 70 Q 62 70 62 68 L 62 60 Q 62 58 64 58 Z","role":"blue"}],"motion":null},
+{"id":"daily-clock","title":"알람 시계","category":"생활 소품","keywords":"알람 시계 alarm clock time 目覚まし 時計","palette":["79A9EB","DDEBFF","4F73CB"],"layers":[{"path":"M 83 52 C 83 70.23 68.23 85 50 85 C 31.77 85 17 70.23 17 52 C 17 33.77 31.77 19 50 19 C 68.23 19 83 33.77 83 52 Z","role":"primary"},{"path":"M 76 52 C 76 66.36 64.36 78 50 78 C 35.64 78 24 66.36 24 52 C 24 37.64 35.64 26 50 26 C 64.36 26 76 37.64 76 52 Z","role":"secondary"},{"path":"M 50 35 L 50 53 L 65 60","role":"accent","line":true,"outline":false,"width":4},{"path":"M 36 18 C 36 21.87 30.18 25 23 25 C 15.82 25 10 21.87 10 18 C 10 14.13 15.82 11 23 11 C 30.18 11 36 14.13 36 18 Z","role":"primary"},{"path":"M 90 18 C 90 21.87 84.18 25 77 25 C 69.82 25 64 21.87 64 18 C 64 14.13 69.82 11 77 11 C 84.18 11 90 14.13 90 18 Z","role":"primary"},{"path":"M 29 81 L 23 90 M 71 81 L 77 90","role":"accent","line":true,"outline":false,"width":4}],"motion":"shake"},
+{"id":"daily-shopping","title":"쇼핑백","category":"생활 소품","keywords":"쇼핑백 shopping bag store 買い物 ショッピング","palette":["79D3B6","DDF6E9","269E8E"],"layers":[{"path":"M 31 35 L 31 24 C 31 5 69 5 69 24 L 69 35","role":"accent","line":true,"outline":false,"width":6},{"path":"M 20 33 L 80 33 L 87 88 L 13 88 Z","role":"primary"},{"path":"M 50 73.96000000000001 C 33.85 63.25 28.75 51.35 38.61 47.1 C 44.05 43.53 48.3 46.25 50 51.18 C 51.7 46.25 55.95 43.53 61.39 47.1 C 71.25 51.35 66.15 63.25 50 73.96000000000001 Z","role":"secondary"},{"path":"M 85 13 L 86.3 19.7 L 93 21 L 86.3 22.3 L 85 29 L 83.7 22.3 L 77 21 L 83.7 19.7 Z","role":"yellow"}],"motion":"swing"},
+{"id":"daily-umbrella","title":"우산","category":"생활 소품","keywords":"우산 umbrella rainy day 傘 雨","palette":["F398B8","FFE2EC","D34F83"],"layers":[{"path":"M 10 47 C 10 7 90 7 90 47 Q 78 34 66 47 Q 50 33 34 47 Q 22 34 10 47 Z","role":"primary"},{"path":"M 50 11 L 50 81 Q 50 91 40 91 Q 31 91 31 82","role":"accent","line":true,"outline":false,"width":4},{"path":"M 34 47 Q 33 22 50 15 Q 67 22 66 47","role":"secondary","line":true,"outline":false,"width":2.7}],"motion":"float"},
+{"id":"daily-key","title":"열쇠","category":"생활 소품","keywords":"열쇠 key unlock home 鍵 キー","palette":["F6CD73","FFF1CB","E68A46"],"layers":[{"path":"M 56 33 C 56 45.7 45.7 56 33 56 C 20.3 56 10 45.7 10 33 C 10 20.3 20.3 10 33 10 C 45.7 10 56 20.3 56 33 Z","role":"primary"},{"path":"M 43 33 C 43 38.52 38.52 43 33 43 C 27.48 43 23 38.52 23 33 C 23 27.48 27.48 23 33 23 C 38.52 23 43 27.48 43 33 Z","role":"secondary"},{"path":"M 49 45 L 88 75 L 79 86 L 72 80 L 65 87 L 55 79 L 62 70 L 42 55 Z","role":"primary"},{"path":"M 81 15 L 82.46 22.54 L 90 24 L 82.46 25.46 L 81 33 L 79.54 25.46 L 72 24 L 79.54 22.54 Z","role":"accent"}],"motion":null},
+{"id":"daily-plant","title":"화분","category":"생활 소품","keywords":"화분 potted plant home 観葉植物 植木鉢","palette":["B9DC77","ECF7CE","5D9C5F"],"layers":[{"path":"M 24 66 L 76 66 L 68 90 L 32 90 Z","role":"brown"},{"path":"M 50 68 L 50 19","role":"accent","line":true,"outline":false,"width":5},{"path":"M 49 46 C 25 49 10 30 15 17 C 39 16 49 30 49 46 Z","role":"primary"},{"path":"M 51 36 C 55 14 76 5 87 13 C 85 35 69 42 51 36 Z","role":"primary"},{"path":"M 50 60 C 71 38 86 43 88 56 C 75 70 61 69 50 60 Z","role":"primary"}],"motion":null},
+{"id":"daily-mail","title":"편지","category":"생활 소품","keywords":"편지 letter mail envelope 手紙 メール","palette":["D9AC8C","FFF0DC","A26C50"],"layers":[{"path":"M 19 26 L 81 26 Q 89 26 89 34 L 89 73 Q 89 81 81 81 L 19 81 Q 11 81 11 73 L 11 34 Q 11 26 19 26 Z","role":"secondary"},{"path":"M 11 26 L 89 26 L 50 59 Z","role":"primary"},{"path":"M 14 77 L 36 54 M 86 77 L 64 54","role":"accent","line":true,"outline":false,"width":2.5},{"path":"M 50 63.44 C 37.65 55.25 33.75 46.15 41.29 42.9 C 45.45 40.17 48.7 42.25 50 46.019999999999996 C 51.3 42.25 54.55 40.17 58.71 42.9 C 66.25 46.15 62.35 55.25 50 63.44 Z","role":"blush"}],"motion":null}
+]
diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index 6660cd7..eae3376 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -1065,8 +1065,9 @@ struct EditorView: View {
                     }
                 }
             }
-            .task(id: "\(textMode)-\(textTab)-\(stickerMode)-\(stickerTab)-\(animationTab)-\(stickerDraft?.gifFile ?? "")") {
-                guard animationDraftPreview || (stickerMode && stickerDraft?.gifFile?.lowercased().hasSuffix(".gif") == true) else { return }
+            .task(id: "\(textMode)-\(textTab)-\(stickerMode)-\(stickerTab)-\(animationTab)-\(stickerDraft?.gifFile ?? "")-\(stickerDraft?.stickerPackID ?? "")") {
+                let builtInMotion = stickerMode && stickerTab == "컬렉션" && stickerDraft?.hasBuiltInStickerMotion == true
+                guard animationDraftPreview || builtInMotion || (stickerMode && stickerDraft?.gifFile?.lowercased().hasSuffix(".gif") == true) else { return }
                 // 프레임 간 실제 경과 시간을 사용해 미리보기 속도가 출력과 달라지지 않게 합니다.
                 var lastTick = ProcessInfo.processInfo.systemUptime
                 while !Task.isCancelled {
@@ -1201,7 +1202,12 @@ struct EditorView: View {
                         let showsResizeHandle = showsSelection && !isAnimationPreview && item.text != nil && item.locked != true
                         let animation: OverlayAnimationState = {
                             if overlayDraftMode && editingOverlay == item.id {
-                                guard isAnimationPreview else { return OverlayAnimationState() }
+                                guard isAnimationPreview else {
+                                    if stickerMode && stickerTab == "컬렉션" && overlayDragStart == nil && overlayPinch == nil && overlayRotate == nil {
+                                        return StickerPackLibrary.motion(for: item, elapsed: textAnimationPreviewTime)
+                                    }
+                                    return OverlayAnimationState()
+                                }
                                 let part: OverlayAnimationState.PreviewPart = animationTab == "아웃" ? .exit : animationTab == "루프" ? .loop : .entrance
                                 return OverlayAnimationState.preview(for: item, elapsed: textAnimationPreviewTime, duration: project.duration, part: part)
                             }
@@ -3179,7 +3185,7 @@ struct EditorView: View {
             let file = try StickerMedia.importFile(source, into: directory)
             stickerDraftFiles.insert(file)
             selectStickerAsset { item in
-                item.sticker = nil; item.shape = nil; item.gifFile = file
+                item.sticker = nil; item.shape = nil; item.stickerPackID = nil; item.gifFile = file
             }
             stickerTab = "조절"
         } catch {
@@ -3361,19 +3367,35 @@ struct EditorView: View {
                     Button { stickerSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                         .accessibilityLabel("검색 지우기")
                 }
-            }.padding(9).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 12)
-            ScrollView(.horizontal, showsIndicators: false) {
-                HStack(spacing: 6) {
-                    ForEach(StickerCatalog.categories, id: \.self) { category in
-                        Button { stickerCategory = category } label: {
-                            Text(category).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10)
-                                .frame(minHeight: 34)
-                                .foregroundStyle(stickerCategory == category ? AppTheme.accent : AppTheme.secondaryText)
-                                .background(stickerCategory == category ? AppTheme.accent.opacity(0.15) : AppTheme.elevated,
-                                            in: Capsule())
-                        }.accessibilityAddTraits(stickerCategory == category ? .isSelected : [])
+                Menu {
+                    Picker("카테고리", selection: $stickerCategory) {
+                        ForEach(StickerCatalog.categories, id: \.self) { category in
+                            Text(category).tag(category)
+                        }
                     }
-                }.padding(.horizontal, 12)
+                } label: {
+                    Image(systemName: "line.3.horizontal.decrease.circle")
+                        .font(.system(size: 19)).foregroundStyle(AppTheme.accent)
+                        .frame(minWidth: 28, minHeight: 28)
+                }.accessibilityLabel("스티커 카테고리 선택")
+            }.padding(9).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 12)
+            ScrollViewReader { proxy in
+                ScrollView(.horizontal, showsIndicators: false) {
+                    HStack(spacing: 6) {
+                        ForEach(StickerCatalog.categories, id: \.self) { category in
+                            Button { stickerCategory = category } label: {
+                                Text(category).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10)
+                                    .frame(minHeight: 34)
+                                    .foregroundStyle(stickerCategory == category ? AppTheme.accent : AppTheme.secondaryText)
+                                    .background(stickerCategory == category ? AppTheme.accent.opacity(0.15) : AppTheme.elevated,
+                                                in: Capsule())
+                            }.accessibilityAddTraits(stickerCategory == category ? .isSelected : []).id(category)
+                        }
+                    }.padding(.horizontal, 12)
+                }
+                .onChange(of: stickerCategory) { _, category in
+                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(category, anchor: .center) }
+                }
             }
             let entries = StickerCatalog.filtered(category: stickerCategory, search: stickerSearch,
                                                   recent: stickerIDs(stickerRecent), favorites: stickerIDs(stickerFavorites))
@@ -3381,6 +3403,11 @@ struct EditorView: View {
                 Text(stickerCategory == "즐겨찾기" && stickerSearch.isEmpty ? "별 아이콘을 눌러 즐겨찾기를 추가하세요." : "표시할 스티커가 없습니다.")
                     .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).padding(18)
             } else {
+                HStack {
+                    Text("\(entries.count)개").font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText)
+                    Spacer()
+                    Text("스타일로도 검색할 수 있어요").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
+                }.padding(.horizontal, 12)
                 LazyVGrid(columns: [GridItem(.adaptive(minimum: 60, maximum: 90), spacing: 7)], spacing: 7) {
                     ForEach(entries) { entry in stickerCollectionTile(entry) }
                 }.padding(.horizontal, 12)
@@ -3398,13 +3425,19 @@ struct EditorView: View {
             } label: {
                 VStack(spacing: 2) {
                     stickerThumbnail(entry).frame(width: 44, height: 42)
+                        .overlay(alignment: .bottomLeading) {
+                            if entry.animated {
+                                Image(systemName: "play.circle.fill").font(.system(size: 11, weight: .semibold))
+                                    .foregroundStyle(AppTheme.accent).background(AppTheme.surface, in: Circle())
+                            }
+                        }
                     Text(entry.title).font(.system(size: 10, weight: selected ? .semibold : .regular))
                         .lineLimit(1)
                 }.frame(maxWidth: .infinity, minHeight: 68)
                     .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                     .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                     .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
-            }.accessibilityLabel(entry.title).accessibilityAddTraits(selected ? .isSelected : [])
+            }.accessibilityLabel(entry.title + (entry.animated ? ", 움직이는 스티커" : "")).accessibilityAddTraits(selected ? .isSelected : [])
             Button { toggleStickerFavorite(entry.id) } label: {
                 Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 12, weight: .medium))
                     .foregroundStyle(favorite ? Color.yellow : AppTheme.secondaryText)
@@ -3449,22 +3482,22 @@ struct EditorView: View {
 
     private func applyStickerColor(_ value: String?) {
         updateOverlayDraft { item in
-            guard item.shape != nil else { return }
+            guard item.supportsStickerColor else { return }
             if stickerColorTarget == "테두리" {
                 item.stickerStrokeColor = value
                 if value == "transparent" { item.stickerStrokeWidth = 0 }
-                else if item.safeStickerStrokeWidth == 0 { item.stickerStrokeWidth = 0.035 }
+                else if OverlayArtwork.stickerStrokeWidth(for: item) == 0 { item.stickerStrokeWidth = 0.035 }
             } else { item.textColor = value }
         }
     }
 
     private func stickerColorPanel(_ item: CanvasOverlay) -> some View {
         VStack(spacing: 8) {
-            if item.shape != nil {
+            if item.supportsStickerColor {
                 let border = stickerColorTarget == "테두리"
                 let color = border ? OverlayArtwork.stickerBorderColor(for: item) : OverlayArtwork.stickerFillColor(for: item)
                 let selected = OverlayArtwork.hexString(for: color) ?? "FFFFFF"
-                let transparent = color.cgColor.alpha == 0 || (border && item.safeStickerStrokeWidth == 0)
+                let transparent = color.cgColor.alpha == 0 || (border && OverlayArtwork.stickerStrokeWidth(for: item) == 0)
                 HStack(spacing: 6) {
                     textSegment("채우기", selected: !border) { stickerColorTarget = "채우기" }
                     textSegment("테두리", selected: border) { stickerColorTarget = "테두리" }
@@ -3472,8 +3505,9 @@ struct EditorView: View {
                 stickerColorControls(border: border, color: color, selected: selected, transparent: transparent)
                 stickerColorSwatches(selected: selected, transparent: transparent)
                 if border {
-                    stickerSlider("두께", value: item.safeStickerStrokeWidth * 100, bounds: 0...12, step: 0.5,
-                                  display: String(format: "%.1f%%", item.safeStickerStrokeWidth * 100)) { value in
+                    let width = OverlayArtwork.stickerStrokeWidth(for: item)
+                    stickerSlider("두께", value: width * 100, bounds: 0...12, step: 0.5,
+                                  display: String(format: "%.1f%%", width * 100)) { value in
                         updateOverlayDraft {
                             $0.stickerStrokeWidth = value / 100
                             if value > 0 && $0.stickerStrokeColor == "transparent" { $0.stickerStrokeColor = nil }
@@ -3481,7 +3515,7 @@ struct EditorView: View {
                     }
                 }
             } else {
-                Label("이모지와 가져온 이미지는 원본 색상을 유지합니다. 도형을 선택하면 색상을 변경할 수 있어요.", systemImage: "info.circle")
+                Label("이모지와 가져온 이미지는 원본 색상을 유지합니다. 도형이나 오리지널 스티커의 색상을 변경할 수 있어요.", systemImage: "info.circle")
                     .font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText).padding(16)
             }
         }
diff --git a/ios/VideoEditApp/Views/StickerPackArtwork.swift b/ios/VideoEditApp/Views/StickerPackArtwork.swift
new file mode 100644
index 0000000..af69b87
--- /dev/null
+++ b/ios/VideoEditApp/Views/StickerPackArtwork.swift
@@ -0,0 +1,205 @@
+import UIKit
+
+// SVG와 유사한 제한된 경로 명령을 Core Graphics로 변환해 확대 시 해상도에 맞게 다시 그립니다.
+@MainActor
+enum StickerPackArtwork {
+    private static var paths: [String: CGPath] = [:]
+    private static let fixed: [String: String] = [
+        "ink": "344054", "white": "FFFFFF", "cream": "FFF8EC", "blush": "E97895", "pink": "F0A1C5",
+        "yellow": "F9CD64", "green": "78C3A0", "blue": "7CA9EB", "brown": "B88868"
+    ]
+
+    private static func color(_ hex: String) -> UIColor {
+        OverlayArtwork.color(hex: hex) ?? .white
+    }
+
+    private static func mixed(_ base: UIColor, with other: UIColor, amount: CGFloat) -> UIColor {
+        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
+        var rr: CGFloat = 0, gg: CGFloat = 0, bb: CGFloat = 0, aa: CGFloat = 0
+        guard base.getRed(&r, green: &g, blue: &b, alpha: &a),
+              other.getRed(&rr, green: &gg, blue: &bb, alpha: &aa) else { return base }
+        let t = min(1, max(0, amount))
+        return UIColor(red: r + (rr-r)*t, green: g + (gg-g)*t, blue: b + (bb-b)*t, alpha: a)
+    }
+
+    static func primaryColor(_ design: StickerPackDesign) -> UIColor {
+        let base = color(design.motif.palette.first ?? "A78BFA")
+        switch design.style {
+        case .pastel, .paper: return mixed(base, with: .white, amount: 0.23)
+        case .line: return base
+        case .retro: return mixed(base, with: color("E98D58"), amount: 0.16)
+        case .glossy, .motion: return base
+        }
+    }
+
+    static func outlineColor(_ design: StickerPackDesign) -> UIColor { color(design.style.defaultOutline) }
+
+    private static func roleColor(_ layer: StickerVectorLayer, design: StickerPackDesign, item: CanvasOverlay) -> UIColor {
+        let palette = design.motif.palette
+        if layer.role == "primary" {
+            if item.textColor == "transparent" { return .clear }
+            if let hex = item.textColor { return color(hex) }
+            return primaryColor(design)
+        }
+        let hex: String
+        switch layer.role {
+        case "secondary": hex = palette.count > 1 ? palette[1] : "FFF0DC"
+        case "accent": hex = palette.count > 2 ? palette[2] : "9263C7"
+        default: hex = fixed[layer.role] ?? "344054"
+        }
+        let raw = color(hex)
+        if ["ink", "white", "cream"].contains(layer.role) { return raw }
+        switch design.style {
+        case .pastel, .paper: return mixed(raw, with: .white, amount: 0.15)
+        case .retro: return mixed(raw, with: color("DE7A42"), amount: 0.10)
+        default: return raw
+        }
+    }
+
+    private static func vectorPath(_ source: String) -> CGPath? {
+        if let path = paths[source] { return path }
+        let tokens = source.split(whereSeparator: { $0.isWhitespace })
+        let path = CGMutablePath()
+        var index = 0
+        func number() -> CGFloat? {
+            guard index < tokens.count, let value = Double(tokens[index]), value.isFinite else { return nil }
+            index += 1
+            return CGFloat(value)
+        }
+        func point() -> CGPoint? {
+            guard let x = number(), let y = number() else { return nil }
+            return CGPoint(x: x, y: y)
+        }
+        while index < tokens.count {
+            let command = tokens[index]
+            index += 1
+            switch command {
+            case "M":
+                guard let p = point() else { return nil }; path.move(to: p)
+            case "L":
+                guard let p = point() else { return nil }; path.addLine(to: p)
+            case "Q":
+                guard let c = point(), let p = point() else { return nil }; path.addQuadCurve(to: p, control: c)
+            case "C":
+                guard let a = point(), let b = point(), let p = point() else { return nil }; path.addCurve(to: p, control1: a, control2: b)
+            case "Z": path.closeSubpath()
+            default: return nil
+            }
+        }
+        paths[source] = path
+        return path
+    }
+
+    private static func stroke(_ path: CGPath, color: UIColor, width: CGFloat, in context: CGContext) {
+        guard color.cgColor.alpha > 0, width > 0 else { return }
+        context.addPath(path); context.setStrokeColor(color.cgColor)
+        context.setLineWidth(width); context.setLineCap(.round); context.setLineJoin(.round)
+        context.strokePath()
+    }
+
+    private static func fill(_ path: CGPath, color: UIColor, glossy: Bool, in context: CGContext) {
+        guard color.cgColor.alpha > 0 else { return }
+        if glossy, let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
+                                             colors: [mixed(color, with: .white, amount: 0.52).cgColor,
+                                                      color.cgColor,
+                                                      mixed(color, with: .black, amount: 0.26).cgColor] as CFArray,
+                                             locations: [0, 0.46, 1]) {
+            let box = path.boundingBoxOfPath
+            if box.height > 0 {
+                context.saveGState()
+                context.addPath(path); context.clip(using: .evenOdd)
+                context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.minY),
+                                           end: CGPoint(x: box.midX, y: box.maxY),
+                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
+                context.restoreGState()
+                return
+            }
+        }
+        context.addPath(path); context.setFillColor(color.cgColor); context.drawPath(using: .eoFill)
+    }
+
+    private static func drawText(_ value: String, in box: CGRect, color: UIColor, style: StickerPackStyle) {
+        let lines = value.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
+        guard !lines.isEmpty, box.width > 0, box.height > 0 else { return }
+        let weight: UIFont.Weight = style == .line ? .semibold : .black
+        func font(_ size: CGFloat) -> UIFont {
+            let normal = UIFont.systemFont(ofSize: size, weight: weight)
+            let preferred: UIFontDescriptor.SystemDesign = style == .retro ? .monospaced : .rounded
+            return normal.fontDescriptor.withDesign(preferred).map { UIFont(descriptor: $0, size: size) } ?? normal
+        }
+        let initial = box.height / CGFloat(lines.count) * 0.82
+        let trial = font(initial)
+        let maxWidth = max(1, lines.map { ($0 as NSString).size(withAttributes: [.font: trial]).width }.max() ?? 1)
+        let chosen = font(initial * min(1, box.width / maxWidth))
+        let lineHeight = chosen.lineHeight
+        let offset = box.midY - lineHeight * CGFloat(lines.count) / 2
+        for (i, line) in lines.enumerated() {
+            let attributes: [NSAttributedString.Key: Any] = [.font: chosen, .foregroundColor: color]
+            let width = (line as NSString).size(withAttributes: attributes).width
+            (line as NSString).draw(at: CGPoint(x: box.midX - width / 2, y: offset + CGFloat(i)*lineHeight), withAttributes: attributes)
+        }
+    }
+
+    static func draw(_ design: StickerPackDesign, item: CanvasOverlay, in rect: CGRect, context: CGContext) {
+        let edge = min(rect.width, rect.height)
+        guard edge > 0 else { return }
+        let inset: CGFloat = item.stickerShadow == true ? 0.88 : 1
+        let side = edge * inset
+        context.saveGState()
+        defer { context.restoreGState() }
+        context.translateBy(x: rect.midX - side/2, y: rect.midY - side/2)
+        context.scaleBy(x: side/100, y: side/100)
+        let style = design.style
+        let glossy = style == .glossy || style == .motion
+        let border = item.stickerStrokeColor == "transparent" ? UIColor.clear
+            : item.stickerStrokeColor.map { color($0) } ?? outlineColor(design)
+        let strokeWidth = CGFloat(item.stickerStrokeWidth == nil ? design.style.defaultStroke : item.safeStickerStrokeWidth) * 100
+        let layers = design.motif.layers
+        // 다이컷/레트로 스타일의 외곽 장식은 뒤에서 한 번만 그려 내부 레이어를 가리지 않습니다.
+        if (style == .paper || style == .retro) && item.textColor != "transparent" && border.cgColor.alpha > 0 && strokeWidth > 0 {
+            context.saveGState()
+            if style == .retro { context.translateBy(x: 2.8, y: 3.2) }
+            let back = style == .paper ? UIColor.white : color("392B42")
+            for layer in layers {
+                guard let raw = layer.path, let path = vectorPath(raw) else { continue }
+                if layer.line != true && layer.outline != false {
+                    fill(path, color: back, glossy: false, in: context)
+                    stroke(path, color: back, width: style == .paper ? 6 : 3.5, in: context)
+                } else if layer.line == true && layer.role == "primary" {
+                    stroke(path, color: back, width: CGFloat(layer.width ?? 3) + 4, in: context)
+                }
+            }
+            context.restoreGState()
+        }
+        for layer in layers {
+            var tone = roleColor(layer, design: design, item: item)
+            if let value = layer.text, let b = layer.box, b.count == 4 {
+                let box = CGRect(x: b[0], y: b[1], width: b[2], height: b[3])
+                drawText(value, in: box, color: tone, style: style)
+                continue
+            }
+            guard let raw = layer.path, let path = vectorPath(raw) else { continue }
+            if layer.line == true {
+                let originalWidth = CGFloat(layer.width ?? 3)
+                let width = style == .line ? originalWidth * 0.72 : originalWidth
+                if layer.role == "primary" && (item.stickerStrokeColor != nil || item.stickerStrokeWidth != nil) && strokeWidth > 0 {
+                    stroke(path, color: border, width: width + strokeWidth, in: context)
+                }
+                if glossy && layer.role == "primary" && tone.cgColor.alpha > 0 {
+                    stroke(path, color: mixed(tone, with: .black, amount: 0.25), width: width, in: context)
+                    stroke(path, color: mixed(tone, with: .white, amount: 0.42), width: width * 0.50, in: context)
+                } else {
+                    stroke(path, color: tone, width: width, in: context)
+                }
+                continue
+            }
+            if style == .line && item.textColor == nil && layer.outline != false && layer.role == "primary" && tone.cgColor.alpha > 0 {
+                tone = mixed(tone, with: .white, amount: 0.80)
+            }
+            fill(path, color: tone, glossy: glossy && layer.outline != false && layer.role != "ink", in: context)
+            if layer.outline != false {
+                stroke(path, color: border, width: strokeWidth, in: context)
+            }
+        }
+    }
+}
diff --git a/ios/VideoEditApp/Views/Theme.swift b/ios/VideoEditApp/Views/Theme.swift
index 51bf6f4..481e38c 100644
--- a/ios/VideoEditApp/Views/Theme.swift
+++ b/ios/VideoEditApp/Views/Theme.swift
@@ -235,7 +235,7 @@ enum OverlayArtwork {
     static func previewImage(for item: CanvasOverlay, size: CGSize, fontSize: CGFloat?, importedFrame: CGImage? = nil, frameIndex: Int? = nil) -> UIImage {
         // 배열의 디버그 표현은 개별 값의 경계를 보존합니다.
         let fields: [String?] = [
-            item.text, item.style, item.sticker, item.shape, item.gifFile,
+            item.text, item.style, item.sticker, item.shape, item.gifFile, item.stickerPackID,
             item.stickerStrokeColor, item.stickerStrokeWidth.map { String($0) },
             String(item.stickerShadow ?? false), String(item.stickerFlipX ?? false), String(item.stickerFlipY ?? false),
             frameIndex.map { String($0) },
@@ -393,14 +393,26 @@ enum OverlayArtwork {
         }
     }
 
+    @MainActor
     static func stickerFillColor(for item: CanvasOverlay) -> UIColor {
         if item.textColor == "transparent" { return .clear }
-        return item.textColor.flatMap { color(hex: $0) } ?? .white
+        if let hex = item.textColor, let selected = color(hex: hex) { return selected }
+        if let design = StickerPackLibrary.design(item.stickerPackID) { return StickerPackArtwork.primaryColor(design) }
+        return .white
     }
 
+    @MainActor
     static func stickerBorderColor(for item: CanvasOverlay) -> UIColor {
         if item.stickerStrokeColor == "transparent" { return .clear }
-        return item.stickerStrokeColor.flatMap { color(hex: $0) } ?? .black
+        if let hex = item.stickerStrokeColor, let selected = color(hex: hex) { return selected }
+        if let design = StickerPackLibrary.design(item.stickerPackID) { return StickerPackArtwork.outlineColor(design) }
+        return .black
+    }
+
+    static func stickerStrokeWidth(for item: CanvasOverlay) -> Double {
+        if item.stickerStrokeColor == "transparent" { return 0 }
+        if item.stickerStrokeWidth == nil, let design = StickerPackLibrary.design(item.stickerPackID) { return design.style.defaultStroke }
+        return item.safeStickerStrokeWidth
     }
 
     // 미리보기와 출력에서 도형 및 가져온 이미지에 같은 색상/뒤집기/그림자를 사용합니다.
@@ -425,6 +437,10 @@ enum OverlayArtwork {
             drawFitted(image, in: area)
         } else if item.gifFile != nil {
             // 파일이 아직 로드되지 않았거나 사라진 경우 다른 스티커로 대체하지 않습니다.
+        } else if let packID = item.stickerPackID {
+            if let design = StickerPackLibrary.design(packID) {
+                StickerPackArtwork.draw(design, item: item, in: rect, context: context)
+            }
         } else if let shape = item.shape {
             let path = stickerPath(shape, in: rect)
             stickerFillColor(for: item).setFill()
diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index 6b50486..c6ef898 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -190,7 +190,8 @@ final class ProjectModelTests: XCTestCase {
         XCTAssertGreaterThanOrEqual(entries.count, 80)
         XCTAssertTrue(StickerCatalog.popular.allSatisfy { id in entries.contains { $0.id == id } })
         let searched = StickerCatalog.filtered(category: "전체", search: "비행기", recent: [], favorites: [])
-        XCTAssertEqual(searched.map(\.id), ["emoji:✈️"])
+        XCTAssertTrue(searched.map(\.id).contains("emoji:✈️"))
+        XCTAssertTrue(searched.map(\.id).contains("pack:travel-plane.pastel"))
         XCTAssertEqual(StickerCatalog.filtered(category: "도형", search: "star", recent: [], favorites: []).map(\.id), ["shape:star"])
         let favorites = StickerCatalog.filtered(category: "즐겨찾기", search: "", recent: [], favorites: ["shape:heart", "emoji:🔥"])
         XCTAssertEqual(favorites.map(\.id), ["shape:heart", "emoji:🔥"])
@@ -213,6 +214,83 @@ final class ProjectModelTests: XCTestCase {
         XCTAssertEqual(item.stickerCatalogID, "emoji:❤️")
     }
 
+    func testStickerPackCountsSearchAndPersistence() throws {
+        XCTAssertEqual(StickerPackLibrary.motifs.count, 165)
+        XCTAssertEqual(StickerPackLibrary.categories.count, 20)
+        XCTAssertEqual(StickerPackLibrary.designs.filter { !$0.animated }.count, 680)
+        XCTAssertEqual(StickerPackLibrary.designs.filter(\.animated).count, 90)
+        XCTAssertEqual(StickerCatalog.entries.count, 857)
+        XCTAssertEqual(Set(StickerCatalog.entries.map(\.id)).count, 857)
+        let counts = Dictionary(grouping: StickerPackLibrary.designs, by: { $0.motif.category })
+        XCTAssertEqual(counts["감정"]?.count, 56)
+        XCTAssertEqual(counts["감성"]?.count, 66)
+        XCTAssertEqual(counts["가족·육아"]?.count, 27)
+        func search(_ text: String) -> [String] {
+            StickerCatalog.filtered(category: "전체", search: text, recent: [], favorites: []).map(\.id)
+        }
+        XCTAssertTrue(search("camera glossy").contains("pack:travel-camera.glossy"))
+        XCTAssertTrue(search("飛行機").contains("pack:travel-plane.pastel"))
+        XCTAssertTrue(search("고양이 파스텔").contains("pack:animal-cat.pastel"))
+        XCTAssertEqual(StickerCatalog.filtered(category: "움직이는", search: "", recent: [], favorites: []).count, 90)
+        let choice = try XCTUnwrap(StickerCatalog.entries.first { $0.id == "pack:animal-cat.motion" })
+        var item = CanvasOverlay(text: nil, x: 0.22, y: 0.64, visibleFrom: 2, visibleUntil: 7, gifFile: "old.gif")
+        item.animationIn = "fade"; item.animationOut = "pop"
+        let originalID = item.id
+        choice.apply(to: &item)
+        XCTAssertEqual(item.id, originalID)
+        XCTAssertEqual(item.x, 0.22)
+        XCTAssertEqual(item.visibleFrom, 2)
+        XCTAssertEqual(item.animationIn, "fade")
+        XCTAssertEqual(item.stickerPackID, "animal-cat.motion")
+        XCTAssertTrue(item.hasBuiltInStickerMotion)
+        XCTAssertTrue(item.supportsStickerColor)
+        XCTAssertNil(item.gifFile)
+        let copy = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
+        XCTAssertEqual(copy, item)
+        let originalMotion = StickerPackLibrary.motion(for: item, elapsed: 0.125)
+        XCTAssertNotEqual(originalMotion.rotation, 0)
+        let combined = OverlayAnimationState.value(for: item, time: 2.125, duration: 10)
+        XCTAssertEqual(combined.rotation, originalMotion.rotation, accuracy: 0.0001)
+        XCTAssertLessThan(combined.opacity, 1)
+        let emoji = try XCTUnwrap(StickerCatalog.entries.first { $0.id == "emoji:❤️" })
+        emoji.apply(to: &item)
+        XCTAssertNil(item.stickerPackID)
+        XCTAssertFalse(item.hasBuiltInStickerMotion)
+    }
+
+    @MainActor
+    func testStickerPackVectorArtworkAndCustomization() throws {
+        let size = CGSize(width: 144, height: 144)
+        let ids = ["reaction-smile.pastel", "reaction-smile.line", "reaction-smile.glossy", "reaction-smile.retro", "reaction-smile.paper"]
+        var images = Set<Data>()
+        for id in ids {
+            var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
+            item.stickerPackID = id
+            let preview = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
+            XCTAssertTrue(images.insert(preview).inserted, id)
+            XCTAssertEqual(preview, try XCTUnwrap(OverlayArtwork.image(for: item, size: size).pngData()))
+            item.textColor = "00FF11"; item.stickerStrokeColor = "EE00CC"; item.stickerStrokeWidth = 0.05
+            let changed = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
+            XCTAssertNotEqual(preview, changed)
+        }
+        // 각 원본 모티프를 렌더링하고 빈 투명 이미지인지 검사합니다.
+        for motif in StickerPackLibrary.motifs {
+            var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
+            item.stickerPackID = motif.id + ".pastel"
+            let artwork = OverlayArtwork.image(for: item, size: CGSize(width: 96, height: 96))
+            let cg = try XCTUnwrap(artwork.cgImage)
+            var bytes = [UInt8](repeating: 0, count: 96 * 96 * 4)
+            let visible = bytes.withUnsafeMutableBytes { buffer -> Bool in
+                guard let context = CGContext(data: buffer.baseAddress, width: 96, height: 96, bitsPerComponent: 8,
+                                              bytesPerRow: 96 * 4, space: CGColorSpaceCreateDeviceRGB(),
+                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
+                context.draw(cg, in: CGRect(x: 0, y: 0, width: 96, height: 96))
+                return stride(from: 3, to: buffer.count, by: 4).contains { buffer[$0] > 0 }
+            }
+            XCTAssertTrue(visible, motif.id)
+        }
+    }
+
     @MainActor
     func testStickerStyleSerializationAndRasterUpdates() throws {
         var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, shape: "arrow")
'''

def git(root: Path, *args: str, data: bytes | None = None):
    return subprocess.run(["git", "-C", str(root), *args], input=data,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main() -> int:
    parser = argparse.ArgumentParser(description="iOS 오리지널 스티커 팩 패치")
    parser.add_argument("--repo", type=Path, default=Path.cwd(), help="jg_edit_video 저장소 경로")
    parser.add_argument("--check", action="store_true", help="파일 수정 없이 적용 가능 여부 확인")
    parser.add_argument("--reverse", action="store_true", help="이 패치를 적용하기 전으로 되돌리기")
    parser.add_argument("--diff", action="store_true", help="전체 패치 출력")
    args = parser.parse_args()
    if args.diff:
        sys.stdout.write(PATCH)
        return 0
    root = args.repo.expanduser().resolve()
    try:
        top = git(root, "rev-parse", "--show-toplevel")
        if top.returncode != 0:
            print("Git 저장소 루트에서 실행하거나 --repo 경로를 지정하세요.", file=sys.stderr)
            return 1
        root = Path(top.stdout.decode().strip())
        required = [
            "ios/VideoEditApp.xcodeproj/project.pbxproj",
            "ios/VideoEditApp/Views/EditorView.swift",
            "ios/VideoEditApp/Models/Project.swift",
            "ios/VideoEditApp/Views/Theme.swift",
        ]
        if not all((root / path).is_file() for path in required):
            print("jg_edit_video iOS 프로젝트를 찾지 못했습니다.", file=sys.stderr)
            return 1
        data = PATCH.encode("utf-8")
        direction = ["--reverse"] if args.reverse else []
        check = git(root, "apply", "--check", "--whitespace=nowarn", *direction, "-", data=data)
        if check.returncode != 0:
            opposite = [] if args.reverse else ["--reverse"]
            already = git(root, "apply", "--check", "--whitespace=nowarn", *opposite, "-", data=data)
            if already.returncode == 0:
                print("이미 원래 상태입니다." if args.reverse else "스티커 팩 패치가 이미 적용되어 있습니다.")
                return 0
            print("패치를 적용할 수 없습니다. 기존 파일은 수정하지 않았습니다.", file=sys.stderr)
            print("기준 커밋:", BASE_COMMIT, file=sys.stderr)
            print(check.stderr.decode("utf-8", errors="replace"), file=sys.stderr)
            return 1
        if args.check:
            print("패치 복원 가능: 파일을 수정하지 않았습니다." if args.reverse else
                  "패치 적용 가능: 파일을 수정하지 않았습니다.")
            return 0
        applied = git(root, "apply", "--whitespace=nowarn", *direction, "-", data=data)
        if applied.returncode != 0:
            print(applied.stderr.decode("utf-8", errors="replace"), file=sys.stderr)
            return 1
        print("스티커 팩 패치 복원 완료." if args.reverse else
              "스티커 팩 패치 완료: 20개 테마, 정적 680종 + 모션 90종 (기존 포함 857종).")
        print("git status --short 로 변경 파일을 확인하세요.")
        return 0
    except OSError as error:
        print(f"실행 오류: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
