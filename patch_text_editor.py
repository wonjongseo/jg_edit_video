#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Edit Video iOS: 필터 편집 UI 간소화.

기준: patch_color_filter_pro.py 적용 상태.
- 누르고 비교 제거, 분할/전체 비교는 미리보기 우측 상단으로 이동.
- 내 영상/샘플 전환 제거. 실제 영상 프레임만 썸네일로 표시.
- 검색창은 돋보기를 누를 때 카테고리 행을 대체.
- 필터 강도와 적용 범위를 하단 한 행으로 통합.
- 필터/조정/내 필터의 스크롤 영역 확대.
- 기존 35:65 조절 및 렌더러, 프로젝트 데이터 유지.

저장소 루트에서 실행:
    python3 patch_color_filter_compact_ui.py --check
    python3 patch_color_filter_compact_ui.py
    python3 patch_color_filter_compact_ui.py --reverse
"""
from __future__ import annotations
import argparse
import subprocess
import sys
from pathlib import Path

BASE_COMMIT = "patch_color_filter_pro.py 적용 상태"
PATCH = r'''diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index 18181369c4954fc429c01fdd399467fe49ba0e6b..b418fa2e493f6559a26741e5420ae5276af0c261 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -1220,8 +1220,9 @@ private struct ColorFilterThumbnail: View {
                     .font(.system(size: 20)).foregroundStyle(AppTheme.secondaryText)
             }
         }.clipped()
-            .task(id: key + "|" + (source?.key ?? "sample")) {
+            .task(id: key + "|" + (source?.key ?? "pending")) {
                 image = nil; failed = false
+                guard let source else { return }
                 do {
                     let value = try await ColorFilterThumbnailCache.shared.thumbnail(key: key, grade: grade, lutURL: lutURL, source: source)
                     try Task.checkCancellation()
@@ -1410,6 +1411,7 @@ struct EditorView: View {
     @State private var colorTab = "필터"
     @State private var colorCategory = "인기"
     @State private var colorSearch = ""
+    @State private var colorSearchVisible = false
     @FocusState private var colorSearchFocused: Bool
     @State private var colorCompare = false
     @State private var colorComparePrevious = false
@@ -1424,7 +1426,6 @@ struct EditorView: View {
     @State private var colorSourceTask: Task<Void, Never>?
     @State private var colorSourceLoading = false
     @State private var colorSourceError = false
-    @AppStorage("colorUseActualFrame") private var colorUseActualFrame = true
     @AppStorage("colorRecentIDs") private var colorRecentIDs = ""
     @State private var colorAdvancedTab = false
     @State private var colorScopeSheet = false
@@ -1840,10 +1841,13 @@ struct EditorView: View {
                 colorComparisonOverlay.ignoresSafeArea()
                 overlayPreview.ignoresSafeArea()
                 VStack { Spacer(); playbackBar.padding(10).background(.black.opacity(0.7)) }.foregroundStyle(.white)
-                Button { showFullPreview = false } label: {
-                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
-                        .frame(width: 44, height: 44).background(.black.opacity(0.58), in: Circle())
-                }.accessibilityLabel("전체 화면 미리보기 닫기").padding(.top, 14).padding(.trailing, 16)
+                HStack(spacing: 6) {
+                    if colorDraft != nil { colorPreviewCompareControls }
+                    Button { showFullPreview = false } label: {
+                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
+                            .frame(width: 44, height: 44).background(.black.opacity(0.58), in: Circle())
+                    }.accessibilityLabel("전체 화면 미리보기 닫기")
+                }.padding(.top, 14).padding(.trailing, 16)
             }.preferredColorScheme(.dark)
         }
         .alert("내보내기 오류", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) { Button("확인", role: .cancel) {} } message: { Text(exportError ?? "") }
@@ -2038,7 +2042,8 @@ struct EditorView: View {
             VStack { HStack {
                 Text(project.canvas ?? "원본 비율").font(.system(size: 10, weight: .semibold, design: .monospaced))
                     .padding(7).foregroundStyle(.white).background(.black.opacity(0.6), in: Capsule())
-                Spacer()
+                Spacer(minLength: 4)
+                if colorDraft != nil { colorPreviewCompareControls }
             }; Spacer(); HStack { Spacer(); Button { showFullPreview = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14)).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle()) }.disabled(audioMode && (recorder != nil || audioBusy)).accessibilityLabel("전체 화면 미리보기") } }.padding(12)
         }.clipped().accessibilityIdentifier("editor.preview")
     }
@@ -5576,7 +5581,7 @@ struct EditorView: View {
         selectMainTimelineClip(clip)
         activeTool = "필터"
         colorDraft = ColorEditDraft(clip: clip)
-        colorCompare = false; colorTab = "필터"; colorCategory = "인기"; colorSearch = ""
+        colorCompare = false; colorTab = "필터"; colorCategory = "인기"; resetColorSearch()
         colorDraftLUTFiles = []
         colorSavedPresets = library.loadColorPresets()
         hslBand = 0; curveChannel = "master"; colorAdvancedTab = false
@@ -5611,7 +5616,7 @@ struct EditorView: View {
             try? FileManager.default.removeItem(at: library.projectFile(name, projectID: project.id))
         }
         colorDraftLUTFiles = []
-        colorDraft = nil; colorCompare = false; colorSearchFocused = false
+        colorDraft = nil; closeColorComparison(); resetColorSearch()
         colorReferenceImage = nil; colorReferenceTime = nil; colorReferenceKey = nil; colorSource = nil; colorCopyNotice = nil
         if let position = colorReturnPosition {
             playhead = min(project.duration, max(0, position.time)); timelineViewportOffset = position.offset
@@ -5731,6 +5736,73 @@ struct EditorView: View {
         }
     }
 
+    private func closeColorComparison() {
+        colorCompare = false; colorCompareFull = false
+        colorReferenceTask?.cancel(); colorReferenceTask = nil
+        colorReferenceToken = UUID()
+        colorReferenceImage = nil; colorReferenceTime = nil; colorReferenceKey = nil
+    }
+
+    private func toggleColorComparison() {
+        if colorCompare {
+            closeColorComparison()
+        } else {
+            colorCompare = true; colorCompareFull = false
+            colorCompareFraction = 0.5
+            pausePlayback()
+            loadColorReference()
+        }
+    }
+
+    // 비교 방법은 영상 위에서 선택해 필터 목록의 높이를 확보합니다.
+    private var colorPreviewCompareControls: some View {
+        HStack(spacing: 4) {
+            Button { toggleColorComparison() } label: {
+                HStack(spacing: 4) {
+                    if colorCompare && colorReferenceImage == nil {
+                        ProgressView().tint(.white).controlSize(.small)
+                    } else {
+                        Image(systemName: "rectangle.split.2x1")
+                    }
+                    Text(colorCompare ? "비교 중" : "비교").lineLimit(1)
+                }
+                .font(.system(size: 11, weight: .semibold))
+                .foregroundStyle(colorCompare ? AppTheme.accentForeground : .white)
+                .padding(.horizontal, 9).frame(height: 34)
+                .background(colorCompare ? AppTheme.accent : Color.black.opacity(0.65), in: Capsule())
+                .frame(minHeight: 44).contentShape(Rectangle())
+            }.buttonStyle(.plain)
+                .accessibilityLabel("보정 전후 비교")
+                .accessibilityAddTraits(colorCompare ? .isSelected : [])
+            if colorCompare {
+                Menu {
+                    Button {
+                        colorComparePrevious = false; loadColorReference()
+                    } label: {
+                        Label("원본", systemImage: colorComparePrevious ? "circle" : "checkmark.circle.fill")
+                    }
+                    Button {
+                        colorComparePrevious = true; loadColorReference()
+                    } label: {
+                        Label("편집 전", systemImage: colorComparePrevious ? "checkmark.circle.fill" : "circle")
+                    }
+                    Divider()
+                    Button {
+                        colorCompareFull.toggle()
+                    } label: {
+                        Label(colorCompareFull ? "분할 비교" : "전체 비교", systemImage: "rectangle.split.2x1")
+                    }
+                    Button("비교 종료", role: .cancel) { closeColorComparison() }
+                } label: {
+                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
+                        .foregroundStyle(.white).frame(width: 34, height: 34)
+                        .background(.black.opacity(0.65), in: Circle())
+                        .frame(width: 44, height: 44).contentShape(Rectangle())
+                }.accessibilityLabel("비교 방식 선택")
+            }
+        }
+    }
+
     @ViewBuilder
     private var colorComparisonOverlay: some View {
         if colorCompare, !wantsPlayback, let frame = colorReferenceImage,
@@ -5757,12 +5829,18 @@ struct EditorView: View {
                             colorCompareFull = false
                             colorCompareFraction = min(1, max(0, Double(value.location.x / max(1, w))))
                         })
-                    VStack { HStack {
-                        Text(colorComparePrevious ? "편집 전" : "원본")
+                    VStack {
                         Spacer()
-                        if !colorCompareFull { Text("현재 보정") }
-                    }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
-                        .padding(5).background(.black.opacity(0.5)); Spacer() }.allowsHitTesting(false)
+                        HStack(spacing: 6) {
+                            Text(colorComparePrevious ? "편집 전" : "원본")
+                            if !colorCompareFull {
+                                Image(systemName: "arrow.left.and.right")
+                                Text("현재 보정")
+                            }
+                        }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
+                            .padding(5).background(.black.opacity(0.65), in: Capsule())
+                            .padding(.bottom, 5)
+                    }.frame(maxWidth: .infinity).allowsHitTesting(false)
                 }.frame(width: w, height: h).position(x: geo.size.width / 2, y: geo.size.height / 2)
             }
         }
@@ -5819,44 +5897,21 @@ struct EditorView: View {
     private var colorPanel: some View {
         VStack(spacing: 0) {
             colorModeHeader
-            if colorCompare {
-                ScrollView(.horizontal, showsIndicators: false) {
-                HStack(spacing: 8) {
-                    textSegment("원본", selected: !colorComparePrevious) {
-                        colorComparePrevious = false; loadColorReference()
-                    }
-                    textSegment("편집 전", selected: colorComparePrevious) {
-                        colorComparePrevious = true; loadColorReference()
-                    }
-                    Button { colorCompareFull.toggle() } label: {
-                        Label(colorCompareFull ? "분할" : "전체 비교", systemImage: "rectangle.split.2x1")
-                            .font(.system(size: 11)).padding(7)
-                    }.buttonStyle(.bordered)
-                    Text("누르고 비교").font(.system(size: 10, weight: .semibold))
-                        .foregroundStyle(AppTheme.secondaryText).padding(7)
-                        .background(AppTheme.elevated, in: Capsule())
-                        .contentShape(Rectangle())
-                        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in colorCompareFull = true }
-                            .onEnded { _ in colorCompareFull = false })
-                        .accessibilityLabel("누르는 동안 전체 비교")
-                    if colorReferenceImage == nil { ProgressView().scaleEffect(0.65) }
-                }.padding(.horizontal, 12).padding(.bottom, 5)
-                }
-            }
-            Divider()
-            HStack(spacing: 6) {
+            HStack(spacing: 5) {
                 ForEach([("필터", "camera.filters"), ("조정", "slider.horizontal.3"), ("내 필터", "heart.text.square")], id: \.0) { title, icon in
                     fxTabButton(title, icon: icon, active: colorTab == title) {
-                        colorSearchFocused = false; colorTab = title
+                        if colorTab != title { resetColorSearch(); colorTab = title }
                     }
                 }
-            }.padding(.horizontal, 12).padding(.vertical, 7)
+            }.padding(.horizontal, 8).padding(.vertical, 3)
             if colorTab == "필터" {
                 colorFilterBrowser
             } else if colorTab == "조정" {
-                ScrollView { colorAdjustmentContent.padding(12) }
+                ScrollView { colorAdjustmentContent.padding(8) }
+                    .frame(maxHeight: .infinity)
             } else {
-                ScrollView { colorPersonalContent.padding(12) }
+                ScrollView { colorPersonalContent.padding(8) }
+                    .frame(maxHeight: .infinity)
             }
             Divider()
             colorScopeFooter
@@ -5868,16 +5923,13 @@ struct EditorView: View {
         }
         .onChange(of: wantsPlayback) { _, playing in
             if playing {
-                colorCompare = false; colorReferenceTask?.cancel(); colorReferenceImage = nil
+                closeColorComparison()
                 colorSourceTask?.cancel(); colorSourceLoading = false
             } else { loadColorThumbnailFrame() }
         }
         .onChange(of: previewLoading) { _, loading in
             if !loading && colorCompare { loadColorReference() }
         }
-        .onChange(of: colorUseActualFrame) { _, actual in
-            if actual && colorSource == nil { loadColorThumbnailFrame() }
-        }
         .sheet(isPresented: $colorScopeSheet) { colorScopePicker }
         .frame(maxWidth: .infinity, maxHeight: .infinity)
         .background(AppTheme.background)
@@ -5906,79 +5958,91 @@ struct EditorView: View {
     private var colorModeHeader: some View {
         HStack(spacing: 6) {
             Button { finishColorMode(keep: false) } label: {
-                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44)
+                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
+                    .frame(width: 44, height: 44).contentShape(Rectangle())
             }.accessibilityLabel("필터 편집 취소")
-            VStack(alignment: .leading, spacing: 3) {
-                Text("필터 및 보정").font(.system(size: 16, weight: .bold))
-                Text(colorCompare ? "보정 비교 중" : colorScopeLabel).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
-            }
+            Text("필터 및 보정").font(.system(size: 15, weight: .bold))
             Spacer(minLength: 0)
-            Button {
-                colorCompare.toggle(); colorCompareFull = false
-                if colorCompare { pausePlayback(); loadColorReference() }
-                else { colorReferenceTask?.cancel(); colorReferenceImage = nil }
-            } label: {
-                Label("비교", systemImage: "rectangle.split.2x1")
-                    .font(.system(size: 11, weight: .semibold))
-                    .padding(8).background(colorCompare ? AppTheme.accent.opacity(0.18) : AppTheme.elevated, in: Capsule())
-                    .foregroundStyle(colorCompare ? AppTheme.accent : AppTheme.secondaryText)
-            }.accessibilityLabel("보정 전후 비교").accessibilityAddTraits(colorCompare ? .isSelected : [])
             Button { finishColorMode(keep: true) } label: {
-                Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).frame(width: 44, height: 44)
-                    .foregroundStyle(AppTheme.accent)
+                Label("완료", systemImage: "checkmark").font(.system(size: 12, weight: .bold))
+                    .foregroundStyle(AppTheme.accentForeground)
+                    .padding(.horizontal, 12).frame(height: 32)
+                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
+                    .frame(minHeight: 44).contentShape(Rectangle())
             }.accessibilityLabel("필터 편집 완료")
-        }.buttonStyle(.plain).padding(.horizontal, 4).background(AppTheme.surface)
+        }.buttonStyle(.plain).padding(.horizontal, 8).background(AppTheme.surface)
     }
 
-    private var colorFilterBrowser: some View {
-        VStack(spacing: 4) {
-            HStack(spacing: 6) {
-                Text(!colorUseActualFrame ? "샘플 썸네일" : colorSourceLoading ? "프레임 준비 중" : colorSourceError ? "샘플 대체 표시" : "내 영상 썸네일")
-                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
-                Spacer()
-                Button { colorUseActualFrame = true; loadColorThumbnailFrame() } label: {
-                    Label("내 영상", systemImage: "film").font(.system(size: 11, weight: .semibold))
-                        .foregroundStyle(colorUseActualFrame ? AppTheme.accent : AppTheme.secondaryText)
-                }.buttonStyle(.plain)
-                Button { colorUseActualFrame = false } label: {
-                    Label("샘플", systemImage: "photo").font(.system(size: 11, weight: .semibold))
-                        .foregroundStyle(!colorUseActualFrame ? AppTheme.accent : AppTheme.secondaryText)
-                }.buttonStyle(.plain)
-            }.padding(.horizontal, 12).padding(.vertical, 3)
-            HStack(spacing: 6) {
-                Image(systemName: "magnifyingglass").font(.system(size: 12))
-                TextField("\(ColorFilterCatalog.entries.count)개 필터 검색", text: $colorSearch)
-                    .font(.system(size: 12)).focused($colorSearchFocused).submitLabel(.search)
-                    .onSubmit { colorSearchFocused = false }
-                if !colorSearch.isEmpty {
-                    Button { colorSearch = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
-                }
-            }.padding(8).foregroundStyle(AppTheme.secondaryText).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
-                .padding(.horizontal, 12)
-            ScrollView(.horizontal, showsIndicators: false) {
+    private func resetColorSearch() {
+        colorSearchFocused = false; colorSearchVisible = false; colorSearch = ""
+    }
+
+    private var colorFilterCategoryBar: some View {
+        HStack(spacing: 5) {
+            if colorSearchVisible {
                 HStack(spacing: 6) {
-                    ForEach(ColorFilterCatalog.categories, id: \.self) { category in
-                        Button { colorCategory = category; colorSearch = ""; colorSearchFocused = false } label: {
-                            Text(category).font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 32)
-                                .foregroundStyle(colorCategory == category ? AppTheme.accentForeground : AppTheme.secondaryText)
-                                .background(colorCategory == category ? AppTheme.accent : AppTheme.elevated, in: Capsule())
-                        }.buttonStyle(.plain)
+                    Image(systemName: "magnifyingglass").font(.system(size: 12))
+                    TextField("\(ColorFilterCatalog.entries.count)개 필터 검색", text: $colorSearch)
+                        .font(.system(size: 12)).focused($colorSearchFocused).submitLabel(.search)
+                        .onSubmit { colorSearchFocused = false }
+                    if !colorSearch.isEmpty {
+                        Button { colorSearch = "" } label: {
+                            Image(systemName: "xmark.circle.fill").frame(width: 30, height: 34)
+                        }.buttonStyle(.plain).accessibilityLabel("검색어 지우기")
                     }
-                }.padding(.horizontal, 12)
+                }.padding(.horizontal, 8).frame(height: 34)
+                    .foregroundStyle(AppTheme.secondaryText)
+                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
+                Button("닫기") { resetColorSearch() }
+                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent)
+                    .buttonStyle(.plain).frame(minWidth: 38, minHeight: 36)
+            } else {
+                ScrollView(.horizontal, showsIndicators: false) {
+                    HStack(spacing: 5) {
+                        ForEach(ColorFilterCatalog.categories, id: \.self) { category in
+                            Button { colorCategory = category; colorSearch = "" } label: {
+                                Text(category).font(.system(size: 12, weight: .medium))
+                                    .padding(.horizontal, 10).frame(height: 30)
+                                    .foregroundStyle(colorCategory == category ? AppTheme.accentForeground : AppTheme.secondaryText)
+                                    .background(colorCategory == category ? AppTheme.accent : AppTheme.elevated, in: Capsule())
+                                    .frame(minHeight: 36).contentShape(Rectangle())
+                            }.buttonStyle(.plain).accessibilityAddTraits(colorCategory == category ? .isSelected : [])
+                        }
+                    }
+                }
+                if colorSourceLoading && colorSource == nil {
+                    ProgressView().controlSize(.small).accessibilityLabel("영상 프레임 준비 중")
+                } else if colorSourceError {
+                    Button { loadColorThumbnailFrame() } label: {
+                        Image(systemName: "arrow.clockwise.circle").font(.system(size: 17))
+                            .frame(width: 32, height: 36)
+                    }.buttonStyle(.plain).foregroundStyle(AppTheme.secondaryText)
+                        .accessibilityLabel("영상 프레임 다시 불러오기")
+                }
+                Button {
+                    colorSearchVisible = true; colorSearchFocused = true
+                } label: {
+                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
+                        .frame(width: 36, height: 34)
+                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
+                }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).accessibilityLabel("필터 검색")
             }
+        }.padding(.horizontal, 8)
+    }
+
+    private var colorFilterBrowser: some View {
+        VStack(spacing: 2) {
+            colorFilterCategoryBar
             ScrollView {
-                LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 8)], spacing: 8) {
+                LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 6)], spacing: 6) {
                     colorFilterCard(nil)
                     ForEach(ColorFilterCatalog.filtered(category: colorCategory, search: colorSearch, favorites: colorFavorites, recent: recentColorFilters)) { entry in
                         colorFilterCard(entry)
                     }
-                }.padding(12)
+                }.padding(.horizontal, 8).padding(.vertical, 5)
             }.scrollDismissesKeyboard(.interactively)
-            if colorDraft?.grade.tintFilter != nil {
-                colorSlider("필터 강도", key: \.filterIntensity, normal: 1, range: 0...1, percent: true)
-                    .padding(.horizontal, 12).padding(.bottom, 5)
-            }
-        }
+                .frame(maxHeight: .infinity)
+        }.frame(maxHeight: .infinity)
     }
 
     private func colorFilterCard(_ entry: ColorFilterCatalog.Entry?) -> some View {
@@ -5989,7 +6053,7 @@ struct EditorView: View {
         return ZStack(alignment: .topTrailing) {
             Button { chooseColorFilter(id) } label: {
                 VStack(spacing: 5) {
-                    ColorFilterThumbnail(key: "builtin:" + (id ?? "original"), grade: thumbnailGrade, lutURL: nil, source: colorUseActualFrame ? colorSource : nil)
+                    ColorFilterThumbnail(key: "builtin:" + (id ?? "original"), grade: thumbnailGrade, lutURL: nil, source: colorSource)
                         .frame(height: 62)
                         .clipShape(RoundedRectangle(cornerRadius: 7))
                     Text(entry?.title ?? "필터 없음").font(.system(size: 11, weight: selected ? .bold : .medium))
@@ -6023,19 +6087,45 @@ struct EditorView: View {
         if colorCompare { loadColorReference() }
     }
 
+    private var colorStrengthControl: some View {
+        let value = colorDraft?.grade.filterIntensity ?? 1
+        return HStack(spacing: 5) {
+            VStack(alignment: .leading, spacing: 1) {
+                Text("강도").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
+                Text("\(Int((min(1, max(0, value)) * 100).rounded()))%")
+                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
+                    .foregroundStyle(AppTheme.accent)
+            }.frame(minWidth: 31, alignment: .leading)
+            Slider(value: Binding(get: { min(1, max(0, colorDraft?.grade.filterIntensity ?? 1)) },
+                                  set: { value in updateColorDraft { $0.filterIntensity = value } }),
+                   in: 0...1, onEditingChanged: { editing in
+                if !editing { scheduleColorPreview(immediate: true) }
+            }).tint(AppTheme.accent).accessibilityLabel("필터 강도")
+        }.frame(maxWidth: .infinity)
+    }
+
     private var colorScopeFooter: some View {
-        HStack {
-            Text("적용 범위").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
-            Spacer()
+        HStack(spacing: 8) {
+            if colorTab == "필터", colorDraft?.grade.tintFilter != nil {
+                colorStrengthControl
+                Divider().frame(height: 24)
+            } else {
+                Text("적용 범위").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
+                Spacer(minLength: 0)
+            }
             Menu {
                 Button("현재 클립만") { changeColorScope(all: false) }
                 Button("모든 클립") { changeColorScope(all: true) }
                 Button("클립 직접 선택") { colorScopeSheet = true }
             } label: {
                 Label(colorScopeLabel, systemImage: "chevron.up.chevron.down")
-                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent)
-            }
-        }.padding(.horizontal, 14).padding(.vertical, 12).background(AppTheme.surface)
+                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.accent)
+                    .lineLimit(1).minimumScaleFactor(0.75)
+                    .padding(.horizontal, 7).frame(minHeight: 36)
+                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
+            }.accessibilityLabel("적용 범위: " + colorScopeLabel)
+                .layoutPriority(1)
+        }.padding(.horizontal, 8).frame(minHeight: 44).background(AppTheme.surface)
     }
 
     private var colorScopePicker: some View {
@@ -6092,7 +6182,7 @@ struct EditorView: View {
     }
 
     private var colorAdjustmentContent: some View {
-        VStack(alignment: .leading, spacing: 12) {
+        VStack(alignment: .leading, spacing: 8) {
             HStack(spacing: 6) {
                 textSegment("기본", selected: !colorAdvancedTab) { colorAdvancedTab = false }
                 textSegment("고급", selected: colorAdvancedTab) { colorAdvancedTab = true }
@@ -6109,7 +6199,7 @@ struct EditorView: View {
     }
 
     private var colorBasicContent: some View {
-        VStack(alignment: .leading, spacing: 12) {
+        VStack(alignment: .leading, spacing: 8) {
             if let histogram = colorSource?.histogram {
                 Button {
                     updateColorDraft(immediate: true) {
@@ -6136,7 +6226,7 @@ struct EditorView: View {
     }
 
     private var colorAdvancedContent: some View {
-        VStack(alignment: .leading, spacing: 12) {
+        VStack(alignment: .leading, spacing: 8) {
             if let histogram = colorSource?.histogram {
                 Text("원본 프레임 RGB 히스토그램").font(.system(size: 12, weight: .semibold))
                 colorHistogramGraph(histogram)
@@ -6201,7 +6291,7 @@ struct EditorView: View {
     }
 
     private var colorHSLContent: some View {
-        VStack(alignment: .leading, spacing: 10) {
+        VStack(alignment: .leading, spacing: 8) {
             HStack {
                 Text("HSL · 색상별 보정").font(.system(size: 13, weight: .bold))
                 Spacer()
@@ -6303,7 +6393,7 @@ struct EditorView: View {
     }
 
     private var colorPersonalContent: some View {
-        VStack(alignment: .leading, spacing: 12) {
+        VStack(alignment: .leading, spacing: 8) {
             HStack(spacing: 8) {
                 Button("복사", systemImage: "doc.on.doc") { copyCurrentColor() }.buttonStyle(.bordered)
                 Button("붙여넣기", systemImage: "doc.on.clipboard") { pasteCurrentColor() }
@@ -6345,7 +6435,7 @@ struct EditorView: View {
             ForEach(colorSavedPresets) { preset in
                 HStack(spacing: 10) {
                     ColorFilterThumbnail(key: "custom:" + preset.id.uuidString, grade: preset.grade,
-                                         lutURL: library.colorPresetLUTURL(preset), source: colorUseActualFrame ? colorSource : nil)
+                                         lutURL: library.colorPresetLUTURL(preset), source: colorSource)
                         .frame(width: 98, height: 55).clipShape(RoundedRectangle(cornerRadius: 8))
                     VStack(alignment: .leading, spacing: 3) {
                         Text(preset.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
'''

def git(root: Path, *args: str, data: bytes | None = None):
    return subprocess.run(["git", "-C", str(root), *args], input=data,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main() -> int:
    parser = argparse.ArgumentParser(description="iOS 필터 편집 UI 간소화 패치")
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
            "ios/VideoEditApp/Views/EditorView.swift",
            "ios/VideoEditApp/Media/CompositionBuilder.swift",
            "ios/VideoEditApp/Models/Project.swift",
            "ios/VideoEditAppTests/ProjectModelTests.swift",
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
                print("이미 원래 상태입니다." if args.reverse else "필터 편집 UI 간소화 패치가 이미 적용되어 있습니다.")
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
        print("필터 편집 UI 간소화 패치 복원 완료." if args.reverse else
              "필터 편집 UI 간소화 패치 완료.")
        print("git status --short 로 변경 파일을 확인하세요.")
        return 0
    except OSError as error:
        print(f"실행 오류: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
